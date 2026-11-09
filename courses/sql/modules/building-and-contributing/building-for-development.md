---
id: building-for-development
title: "Building for development"
objective: "Build with assertions and debug symbols, install into a private prefix, and run that server."
objectives:
  - "Check what a build needs on this machine, and read what configure says when a dependency is absent."
  - "Configure for development work, and read the header and the makefile configure wrote."
  - "Build and install into a private prefix, and say what the two development options cost."
  - "Run your own server beside the packaged one, and tell the two builds apart from a client."
---
The last lesson read the tree. It never compiled a line of it. That gap is the whole of
this lesson, and it is wider than it looks, because the tree you downloaded will not build
until a program called `configure` has run, and what `configure` writes depends on the
machine it runs on. The same tarball produces a different build on every host, and that is
by design.

There is a second reason to build it yourself, and it is the reason this lesson exists in
the middle of a module about contributing rather than at the start of one about operating.
A packaged server is built for production: optimised, stripped of its debug symbols, with
its internal consistency checks compiled out. A development build is the opposite. It
carries debugging symbols so a debugger and a backtrace can name the function you are
standing in, and it carries assertions - nearly nine thousand of them in the backend
alone - that test for conditions the code believes cannot happen, and crash the backend
when one does. Those two options, `--enable-debug` and `--enable-cassert`, are what the
project asks for in a bug report, and they are the two this lesson turns on.

The build then goes into a prefix of its own, under your home directory, where it cannot
touch the packaged server and does not need root to install. That is the shape every
PostgreSQL developer works in: a tree, a prefix, a cluster, a port, and the packaged
server still running beside it.

## The lab

A folder, the same tarball the last lesson read, and no cluster yet - the cluster at the
end of this lesson will be made by the binaries you are about to compile.

```console runnable
$ cd /home/learner/lab && rm -rf bd && mkdir bd && cd bd && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz && tar xf postgresql-18.6.tar.gz && du -sm postgresql-18.6.tar.gz postgresql-18.6 | expand -t 8
29      postgresql-18.6.tar.gz
155     postgresql-18.6
```

Twenty nine megabytes of archive becomes a hundred and fifty five megabytes of tree, which
is the figure the last lesson measured. Nothing is configured and nothing is built.

## What a build needs

Three kinds of thing have to be here before `configure` will finish. A C compiler and
`make`, which is obvious. Two parser generators, `bison` and `flex`, and a Perl
interpreter, which is not obvious at all, and is a consequence of the last lesson's
reading: this tree generates code, and the generators are part of the toolchain rather
than part of the build. And then one library per optional feature, each of which
`configure` tests for and refuses to guess about.

```console runnable
$ for C in cc gcc make bison flex perl pkg-config meson ninja ccache gdb; do printf "%-12s %s\n" "$C" "$(command -v $C || echo MISSING)"; done
cc           /usr/bin/cc
gcc          /usr/bin/gcc
make         /usr/bin/make
bison        /usr/bin/bison
flex         /usr/bin/flex
perl         /usr/bin/perl
pkg-config   /usr/bin/pkg-config
meson        MISSING
ninja        MISSING
ccache       MISSING
gdb          MISSING
```

Seven of the eleven are here and four are not, and the four say something. `meson` and
`ninja` are the second build system the last lesson found checked into the tree; without
them, the autoconf path is the only one available on this node, which is why this lesson
uses it. `ccache` would cache compiler output between builds, which is what makes a
developer's second build seconds rather than minutes. `gdb` is the debugger that
`--enable-debug` exists to feed, and its absence is the reason this lesson reads debug
symbols with `readelf` and gets its backtrace out of the server's own log instead.

```console runnable
$ gcc --version | head -1; make --version | head -1; bison --version | head -1; flex --version; perl -e "print qq(perl $]\n)"
gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0
GNU Make 4.4.1
bison (GNU Bison) 3.8.2
flex 2.6.4
perl 5.040001
```

The versions matter in one specific way. The last lesson read a comment at the top of
`configure` naming the autoconf that generated it; the project pins that version, and
regenerating `configure` with a different one produces thousands of lines of difference
that are not changes. `bison` and `flex` have the same property for `gram.y` and `scan.l`,
and Perl's version decides whether the catalogue generation scripts run at all. These five
programs are the build, and a report that a build failed starts with these five lines.

```console runnable
$ for H in readline/readline.h zlib.h openssl/ssl.h unicode/ucnv.h libxml/parser.h lz4.h zstd.h ldap.h security/pam_appl.h krb5.h systemd/sd-daemon.h selinux/selinux.h; do if [ -f /usr/include/$H ] || [ -f /usr/include/libxml2/$H ]; then R=present; else R=absent; fi; printf "%-26s %s\n" "$H" "$R"; done
readline/readline.h        present
zlib.h                     present
openssl/ssl.h              present
unicode/ucnv.h             present
libxml/parser.h            present
lz4.h                      absent
zstd.h                     absent
ldap.h                     absent
security/pam_appl.h        absent
krb5.h                     absent
systemd/sd-daemon.h        absent
selinux/selinux.h          absent
```

Twelve headers, one per optional feature, and the split is this node's capability list.
`readline` is what gives `psql` its line editing and history; `zlib` is what `pg_dump -Fc`
compresses with; `openssl` is TLS; ICU is the collation provider that PostgreSQL 16 and
later require; `libxml` is the `xml` data type. Those five are here. The seven that are
not are each a feature this build cannot have: LZ4 and Zstandard compression for WAL and
for `pg_dump`, LDAP and PAM and Kerberos authentication, journal logging, and SELinux
labels.

The reading that matters is that a present header is not the same as an enabled feature.
`configure` turns on readline, zlib and ICU by default and turns everything else off until
you ask, which you will see in the header it writes a few sections from now.

## The options configure offers

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && H=$(./configure --help); for P in --enable --disable --with- --without-; do printf "%-12s %s\n" "$P" "$(printf "%s\n" "$H" | grep -c "^  $P")"; done
--enable     10
--disable    5
--with-      37
--without-   4
```

Fifty six options in four families. The `--enable` and `--disable` pair switch build
features that need no library - assertions, debug symbols, dependency tracking, the TAP
tests, coverage instrumentation. The `--with` and `--without` pair switch features that
need something external, which is why there are thirty seven of them and only ten of the
others: nearly everything interesting is a library.

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && ./configure --help | grep -E "^  (--prefix|--enable-debug|--enable-cassert|--enable-depend|--enable-tap-tests|--enable-injection-points|--enable-coverage|--enable-profiling)" | sed "s/   */ /g" | cut -c1-100
 --prefix=PREFIX install architecture-independent files in PREFIX
 --enable-debug build with debugging symbols (-g)
 --enable-profiling build with profiling enabled
 --enable-coverage build with coverage testing instrumentation
 --enable-tap-tests enable TAP tests (requires Perl and IPC::Run)
 --enable-injection-points
 --enable-depend turn on automatic dependency tracking
 --enable-cassert enable assertion checks (for debugging)
```

These eight are the ones a developer reads, and they divide into two groups. The first two
are this lesson: `--enable-debug` is `-g`, and `--enable-cassert` is the assertions.
`--enable-depend` is the one most development builds also turn on and this lesson
deliberately does not, for a reason you will see later. `--enable-tap-tests` is the next
lesson but one. `--enable-injection-points` lets a test force a specific internal state;
`--enable-coverage` and `--enable-profiling` instrument the binary for `gcov` and `gprof`.
And `--prefix` is where the install will go, which for a development build is somewhere
you own.

Note what is not in the list: there is no `--enable-optimization`. Optimisation is on by
default at `-O2` whether or not you ask for debug symbols, which is a point the manual
makes later in this lesson and which surprises people who expect a debug build to be
unoptimised.

## What a missing dependency looks like

Before configuring the tree properly, it is worth seeing `configure` refuse, because the
refusal is the single most common thing that goes wrong in a first build and because the
shape of it is not obvious. This runs it in a directory of its own and asks for LZ4, whose
header the survey above found absent.

```console runnable
$ cd /home/learner/lab/bd && mkdir bad && cd bad && ../postgresql-18.6/configure --prefix=/home/learner/lab/bd/inst --with-lz4 > out.log 2>&1; echo "exit $?"; grep -c "^checking" out.log; tail -10 out.log
exit 1
79
configure: error: Package requirements (liblz4) were not met:

Package 'liblz4' not found

Consider adjusting the PKG_CONFIG_PATH environment variable if you
installed software in a non-standard prefix.

Alternatively, you may set the environment variables LZ4_CFLAGS
and LZ4_LIBS to avoid the need to call pkg-config.
See the pkg-config man page for more details.
```

Three things to read. The exit status is 1 and nothing was written to the source tree. The
seventy nine `checking` lines are how far it got before stopping, which is about a quarter
of the way: `configure` tests in a fixed order and stops at the first unmet requirement,
so a tree with three missing libraries takes three runs to find them all. And the error
itself is four separate messages - the refusal, the `pkg-config` failure under it, and two
suggestions - of which only the first line is the answer to "what is missing".

```console runnable
$ cd /home/learner/lab/bd/bad && ls && wc -l < config.log && grep -c "^configure:" config.log; test -f /home/learner/lab/bd/postgresql-18.6/src/include/pg_config.h && echo "the tree is configured" || echo "the tree is not configured"
config.log
out.log
1438
321
the tree is not configured
```

The directory holds two files, one of which is the redirected output and the other is
`config.log`: fourteen hundred lines, of which three hundred and twenty one are
`configure`'s own trace. That file is the answer to every "why did `configure` decide
that" question, because for every test it records the C program it compiled, the command
line it used and the compiler's exact complaint. A missing header is easy; a library that
is present but unusable is not, and `config.log` is where that is visible and nowhere else.

The last line is the point of running it here: the source tree is still not configured.
`configure` writes only into the directory it is run from, so a failed attempt costs you
nothing, and a second attempt from a clean directory is the normal way to work.

## configure

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && ./configure --prefix=/home/learner/lab/bd/inst --enable-debug --enable-cassert > ../conf.log 2>&1; echo "exit $?"; grep -c "^checking" ../conf.log; tail -3 ../conf.log
exit 0
320
config.status: linking src/backend/port/sysv_shmem.c to src/backend/port/pg_shmem.c
config.status: linking src/include/port/linux.h to src/include/pg_config_os.h
config.status: linking src/makefiles/Makefile.linux to src/Makefile.port
```

Four seconds and three hundred and twenty `checking` lines. The last three lines are not
checks at all but `config.status` reporting symbolic links, and they are worth reading
because they are the platform decision made concrete: `sysv_shmem.c` becomes
`pg_shmem.c`, `port/linux.h` becomes `pg_config_os.h`, and `Makefile.linux` becomes
`Makefile.port`. On a different operating system those three links point at three
different files, and that - rather than a forest of `#ifdef` - is how the tree carries its
portability.

## What configure wrote

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && for F in config.status GNUmakefile src/Makefile.global src/Makefile.port src/include/pg_config.h src/include/pg_config_os.h src/backend/port/pg_shmem.c; do printf "%-40s %7s lines\n" "$F" "$(wc -l < $F)"; done; printf "%-40s %7s lines\n" config.log "$(wc -l < config.log)"
config.status                               1358 lines
GNUmakefile                                  137 lines
src/Makefile.global                         1139 lines
src/Makefile.port                              8 lines
src/include/pg_config.h                      824 lines
src/include/pg_config_os.h                    22 lines
src/backend/port/pg_shmem.c                  991 lines
config.log                                  8072 lines
```

Eight files, and every one of them is a build product rather than source. `config.status`
is a generated script of thirteen hundred lines that can replay the whole configuration;
`GNUmakefile` is the top-level makefile, generated from the `GNUmakefile.in` the last
lesson read; `src/Makefile.global` is eleven hundred lines of every variable the build
needs; `pg_config.h` is the C header that tells the source what this machine has; and the
last three are the symbolic links from the section above, which `wc` follows.

`config.log` is eight thousand lines for a successful run, which is twice what the failed
one wrote because it got five times as far.

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && ./config.status --version | sed -n 1,3p
PostgreSQL config.status 18.6
configured by ./configure, generated by GNU Autoconf 2.69,
  with options "'--prefix=/home/learner/lab/bd/inst' '--enable-debug' '--enable-cassert'"
```

`config.status --version` is the cheapest way to answer "how was this tree configured",
and the third line is the whole answer: the three options, quoted exactly as they were
given. A tree you came back to after a month, or one a colleague configured, will tell you
this in one command.

## The header for this machine

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && H=src/include/pg_config.h; printf "lines %s\ndefines %s\nundefs %s\n" "$(wc -l < $H)" "$(grep -c "^#define" $H)" "$(grep -c "^/\* #undef" $H)"; grep "^#define PG_VERSION_STR" $H | fold -s -w 100
lines 824
defines 141
undefs 107
#define PG_VERSION_STR "PostgreSQL 18.6 on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 
15.2.0-16ubuntu1) 15.2.0, 64-bit"
```

Eight hundred and twenty four lines holding two hundred and forty eight decisions: a
hundred and forty one things this machine has, and a hundred and seven it has not. The
commented-out form is deliberate - a `#undef` wrapped in a comment is what autoconf writes
for a failed test, so the file reads as a complete list of every question asked, with the
answers in place.

`PG_VERSION_STR` is the string `select version()` returns, assembled here at configure
time out of the version, the host triple and the compiler's own version string. It is
baked into the binary, which is why the next-to-last section of this lesson can tell two
builds apart by asking the server for it.

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && grep -E "^#define (USE_ASSERT_CHECKING|USE_ICU|HAVE_LIBZ|HAVE_LIBREADLINE|BLCKSZ|XLOG_BLCKSZ|RELSEG_SIZE|SIZEOF_VOID_P|PG_VERSION_NUM) " src/include/pg_config.h; echo --; grep -E "^/\* #undef (USE_OPENSSL|USE_LZ4|USE_ZSTD|USE_LDAP|USE_PAM|ENABLE_GSS|USE_SYSTEMD|USE_SELINUX|HAVE_LIBXSLT) " src/include/pg_config.h; echo --; grep "^#define CONFIGURE_ARGS" src/include/pg_config.h
#define BLCKSZ 8192
#define HAVE_LIBREADLINE 1
#define HAVE_LIBZ 1
#define PG_VERSION_NUM 180006
#define RELSEG_SIZE 131072
#define SIZEOF_VOID_P 8
#define USE_ASSERT_CHECKING 1
#define USE_ICU 1
#define XLOG_BLCKSZ 8192
--
/* #undef ENABLE_GSS */
/* #undef HAVE_LIBXSLT */
/* #undef USE_LDAP */
/* #undef USE_LZ4 */
/* #undef USE_OPENSSL */
/* #undef USE_PAM */
/* #undef USE_SYSTEMD */
/* #undef USE_ZSTD */
--
#define CONFIGURE_ARGS " '--prefix=/home/learner/lab/bd/inst' '--enable-debug' '--enable-cassert'"
```

Nine defines, eight undefs and one more. `USE_ASSERT_CHECKING` is `--enable-cassert`
arriving in the source, and it is the only one of the nine that this lesson asked for;
the rest are what `configure` found. `USE_ICU` is on because ICU is required. `HAVE_LIBZ`
and `HAVE_LIBREADLINE` are on because the headers were there and those two are on by
default. `BLCKSZ` and `XLOG_BLCKSZ` are the eight kilobyte page and WAL block sizes,
`RELSEG_SIZE` is a hundred and thirty one thousand and seventy two pages, which is the one
gigabyte segment a table file is split at, and `SIZEOF_VOID_P` is 8 for a 64-bit build.
Those four are compile-time constants that a cluster's on-disk format depends on, which is
why a server built with a different `BLCKSZ` cannot read another one's files.

The eight undefs are the features this build does not have, and `USE_OPENSSL` is the one
to notice: the OpenSSL headers are installed on this node, and the build still has no TLS,
because `--with-ssl=openssl` was not asked for. Nothing failed and nothing warned. A
default build is a small build.

`CONFIGURE_ARGS` is the third place the options are recorded, and the one that ends up
inside the binary: it is what `pg_config --configure` prints, including for a server
somebody else built.

## The makefile for this machine

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && M=src/Makefile.global; wc -l < $M; grep -E "^(VERSION|host_tuple|vpath_build|enable_injection_points) " $M; grep -E "^(prefix|bindir|libdir|includedir) :=" $M | head -4; grep -E "^(BISON|FLEX|PERL) " $M | head -3
1139
VERSION = 18.6
vpath_build = no
enable_injection_points = no
host_tuple = aarch64-unknown-linux-gnu
prefix := /home/learner/lab/bd/inst
bindir := ${exec_prefix}/bin
libdir := ${exec_prefix}/lib
includedir := ${prefix}/include
BISON = /usr/bin/bison
FLEX = /usr/bin/flex
```

The other half of what `configure` wrote. `VERSION` and `host_tuple` are the release and
the platform triple. `vpath_build = no` says this is an in-tree build, which will matter
twice: once near the end of this lesson, and once in a way that will surprise you.
`enable_injection_points = no` is one of the few options recorded here by name rather than
in the header.

The four `:=` lines are where `make install` will put things, derived from the one
`--prefix` that was given. `BISON` and `FLEX` are the absolute paths `configure` resolved,
baked in so a later change to your `PATH` cannot quietly change which generator builds the
grammar. The grep asked for a third tool, `PERL`, and got nothing - that line exists, but
it is written with tabs around its `=` rather than spaces, so the pattern misses it. A
makefile is whitespace-significant, and this is the cheap way to be reminded of it.

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && grep -E "^(CC|CFLAGS|CPPFLAGS|CFLAGS_SL) = " src/Makefile.global | fold -s -w 120
CPPFLAGS =  -D_GNU_SOURCE 
CC = gcc
CFLAGS = -Wall -Wmissing-prototypes -Wpointer-arith -Wdeclaration-after-statement -Werror=vla -Wendif-labels 
-Wmissing-format-attribute -Wimplicit-fallthrough=3 -Wcast-function-type -Wshadow=compatible-local -Wformat-security 
-Wmissing-variable-declarations -fno-strict-aliasing -fwrapv -fexcess-precision=standard -Wno-format-truncation 
-Wno-stringop-truncation -g -O2
CFLAGS_SL = -fPIC
```

The flags, and the last two words of `CFLAGS` are the whole of `--enable-debug`: `-g -O2`.
Everything before them is the project's own warning policy, which is worth reading once
because it is a design document in one line. `-Wmissing-prototypes` and
`-Wmissing-variable-declarations` force every global to be declared in a header.
`-Wdeclaration-after-statement` keeps declarations at the top of a block, which is a style
rule enforced by the compiler. `-Werror=vla` turns variable-length arrays into an error
outright. `-fwrapv` makes signed integer overflow wrap rather than be undefined, and
`-fno-strict-aliasing` turns off an optimisation that the standard permits and that this
codebase does not want. `-fexcess-precision=standard` keeps floating point from being
computed wider than its type on platforms that would.

`-O2` is there with `-g`, which is the point made earlier: a debug build of PostgreSQL is
an optimised build with symbols, not an unoptimised one. The consequence shows up in a
debugger, where an optimised frame can report a variable as having been optimised out.

## What is still not there

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && for F in src/include/pg_config.h src/backend/parser/gram.c src/backend/parser/scan.c src/include/catalog/pg_proc_d.h src/include/utils/errcodes.h src/include/utils/fmgroids.h src/backend/utils/fmgrtab.c src/include/parser/kwlist.h src/backend/catalog/genbki.pl; do if [ -f $F ]; then printf "%-44s present\n" "$F"; else printf "%-44s absent\n" "$F"; fi; done
src/include/pg_config.h                      present
src/backend/parser/gram.c                    absent
src/backend/parser/scan.c                    absent
src/include/catalog/pg_proc_d.h              absent
src/include/utils/errcodes.h                 absent
src/include/utils/fmgroids.h                 absent
src/backend/utils/fmgrtab.c                  absent
src/include/parser/kwlist.h                  present
src/backend/catalog/genbki.pl                present
```

This is the last lesson's reading, repeated now that `configure` has run, and the middle of
the list has not moved. `pg_config.h` has appeared, because `configure` writes it. Six
files are still absent, and every one of them is generated during `make`: the parser's C
and the lexer's C from `gram.y` and `scan.l`, the catalogue header with the OID macros in
it, the error code header, the function OID header and the function table - those last
four written by Perl scripts out of the catalogue data files and the error code list.

The two at the bottom are the control: `kwlist.h` is the hand-maintained keyword list, and
`genbki.pl` is the Perl script that generates the catalogue headers. Source and generator
are present; everything they produce is not. That is the line between what the project
maintains and what your machine contributes, and `make` is what crosses it.

## make

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && make -j4 > ../make.log 2>&1; echo "exit $?"; tail -2 ../make.log
exit 0
make[2]: Leaving directory '/home/learner/lab/bd/postgresql-18.6/src/test/perl'
make[1]: Leaving directory '/home/learner/lab/bd/postgresql-18.6/src'
```

One command, four parallel jobs, and the longest step in the lesson: on this four-core
node it runs for three to five minutes depending on what else the machine is doing, and on
a developer's laptop it is less. The exit status is what matters, and the last two lines
are `make` leaving the directories it entered, which is what the end of a successful
recursive build looks like.

The output went to a file because there is a great deal of it and because the interesting
part is not the compiler's chatter but what the tree looks like afterwards.

That length is worth one more sentence, because it is why the last two tasks of this
lesson share one tree beside them: their prepare step builds it for as long as it is
given and the first `make` you run finishes whatever is left. A `make` that is cut off
leaves a tree the next `make` picks up, because the list of objects in a directory is
written only once every object in it is built - and the two lines above are what `make`
prints at the end whether it had the whole tree to compile or nothing at all.

## The files that were not in the tarball

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && for F in src/include/pg_config.h src/backend/parser/gram.c src/backend/parser/scan.c src/include/catalog/pg_proc_d.h src/include/utils/errcodes.h src/include/utils/fmgroids.h src/backend/utils/fmgrtab.c src/include/parser/kwlist.h src/backend/catalog/genbki.pl; do printf "%-44s %7s lines\n" "$F" "$(wc -l < $F)"; done; printf "%-44s %7s lines\n" src/backend/parser/gram.y "$(wc -l < src/backend/parser/gram.y)"
src/include/pg_config.h                          824 lines
src/backend/parser/gram.c                      54771 lines
src/backend/parser/scan.c                      11816 lines
src/include/catalog/pg_proc_d.h                  108 lines
src/include/utils/errcodes.h                     356 lines
src/include/utils/fmgroids.h                    3430 lines
src/backend/utils/fmgrtab.c                     9567 lines
src/include/parser/kwlist.h                      521 lines
src/backend/catalog/genbki.pl                   1197 lines
src/backend/parser/gram.y                      19728 lines
```

The same nine paths, all present, with their sizes. Two of them are the reading.

`gram.y` is nineteen thousand seven hundred and twenty eight lines of grammar, and the
`gram.c` that `bison` wrote from it is fifty four thousand seven hundred and seventy one -
nearly three times the size, because a table-driven parser is mostly tables. `scan.c` is
eleven thousand eight hundred and sixteen lines from a fifteen hundred line `scan.l`, for
the same reason.

The other four are the catalogue arriving as C. `pg_proc_d.h` is a hundred and eight lines
of OID macros, generated from the twelve and a half thousand line `pg_proc.dat` the last
lesson counted; `fmgroids.h` is three thousand four hundred and thirty lines of one macro
per built-in function; and `fmgrtab.c` is nine thousand five hundred and sixty seven lines
of the table that maps a function OID to a C function pointer. That file is how
`pg_proc.prosrc` turns into a call at run time, and it is generated, which is why the last
lesson could follow a function name into the source with one `grep`.

## What the build left in the tree

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && find . -name '*.o' | wc -l; find . -name '*.o' -printf '%s\n' | awk '{s+=$1} END {printf "%d MB of object files\n", s/1048576}'; find . -name '*.so' | wc -l; find . -name '*.a' | wc -l; ls -l src/backend/postgres | awk '{print $5, $9}'
1302
154 MB of object files
33
12
53255528 src/backend/postgres
```

Thirteen hundred and two object files holding a hundred and fifty four megabytes, thirty
three shared objects, twelve static archives, and one server binary of fifty three
megabytes. Hold on to that last number: the packaged server on this node is a fifth of the
size, and the difference is the subject of a later section.

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && find . -name '*.o' -printf '%s %p\n' | sort -rn | head -5 | awk '{printf "%7.1f MB  %s\n", $1/1048576, $2}'
    1.8 MB  ./src/backend/commands/tablecmds.o
    1.7 MB  ./src/backend/parser/gram.o
    1.5 MB  ./src/backend/nodes/outfuncs.o
    1.5 MB  ./src/bin/pg_dump/pg_dump.o
    1.4 MB  ./src/backend/nodes/readfuncs.o
```

The five biggest objects are a map of where the complexity is. `tablecmds.c` is every
`ALTER TABLE` subcommand. `gram.o` is the parser tables from the section above.
`outfuncs.o` and `readfuncs.o` are the generated serialisers that turn a plan tree into
text and back, which is how a plan is passed to a parallel worker and how
`debug_print_plan` prints one. `pg_dump.o` is one program that is bigger than most of the
server's subsystems, which is reasonable once you have read what `pg_dump` has to know.

## What it did not build

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && find contrib -name '*.o' | wc -l; find doc -name '*.html' | wc -l; sed -n 11p GNUmakefile.in; sed -n 16p GNUmakefile.in; sed -n 21p GNUmakefile.in
0
0
$(call recurse,all install,src config)
$(call recurse,world,doc src config contrib,all)
$(call recurse,world-bin,src config contrib,all)
```

No contrib objects and no built manual, and the reason is three lines of the top-level
makefile. Line 11 is the default target, and it recurses into exactly two directories:
`src` and `config`. Line 16 defines `world`, which adds `doc` and `contrib`. Line 21
defines `world-bin`, which adds `contrib` but not the manual.

So `make` builds the server, the client library and the programs, and nothing else. A
developer who needs an extension from `contrib` runs `make world-bin`, and one who needs
the manual runs `make world` and waits a good deal longer. This is also the explanation
for a difference you will see three sections from now between the programs this build
installs and the ones the packaged build installs.

## One file, compiled again

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && touch src/backend/utils/adt/misc.c; make -C src/backend/utils/adt misc.o 2>&1 | sed -n 2p | fold -s -w 120
gcc -Wall -Wmissing-prototypes -Wpointer-arith -Wdeclaration-after-statement -Werror=vla -Wendif-labels 
-Wmissing-format-attribute -Wimplicit-fallthrough=3 -Wcast-function-type -Wshadow=compatible-local -Wformat-security 
-Wmissing-variable-declarations -fno-strict-aliasing -fwrapv -fexcess-precision=standard -Wno-format-truncation 
-Wno-stringop-truncation -g -O2 -I. -I. -I../../../../src/include -D_GNU_SOURCE      -c -o misc.o misc.c
```

This is the loop a developer actually lives in: edit one file, rebuild the one directory,
restart the server. `touch` stands in for the edit, and `make` in one directory recompiles
one object - a second's work rather than the whole build again.

The command line it echoes is the same `CFLAGS` from `Makefile.global` plus four include
paths and `-c -o misc.o misc.c`. Keep this line: when a patch does not compile, the
difference between your invocation and this one is usually the answer, and when a compiler
warning needs reproducing, this is the command to reproduce it with.

There is one thing this loop will not do, and it is the consequence of leaving
`--enable-depend` off. Without it there are no dependency files, so editing a header does
not rebuild the objects that include it, and `make` will cheerfully link a binary from
objects compiled against two different versions of a struct. The symptom is a server that
crashes in ways that make no sense. Every development configure line should have
`--enable-depend` on it; this lesson left it off so that the sentence has somewhere to
stand.

## What an assertion is

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && grep -n -B3 -A6 "define Assert(condition)" src/include/c.h | expand -t 4 | cut -c1-84
841- */
842-#ifndef USE_ASSERT_CHECKING
843-
844:#define Assert(condition)   ((void)true)
845-#define AssertMacro(condition)  ((void)true)
846-
847-#elif defined(FRONTEND)
848-
849-#include <assert.h>
850-#define Assert(p) assert(p)
--
856- * Assert
857- *      Generates a fatal exception if the given condition is false.
858- */
859:#define Assert(condition) \
860-    do { \
861-        if (!(condition)) \
862-            ExceptionalCondition(#condition, __FILE__, __LINE__); \
863-    } while (0)
864-
865-/*
```

One macro, three definitions, and which one you get is decided at compile time. When
`USE_ASSERT_CHECKING` is not defined, `Assert` expands to `((void)true)`, which is
nothing: the condition is not evaluated and the compiler removes it entirely. In a
frontend program it becomes the C library's own `assert`. And in the server, with
assertions enabled, it expands to the real thing - a test, and a call to
`ExceptionalCondition` with the condition as a string, the file name and the line number.

That function does not raise an error. It logs the failed condition and aborts the
process, which the postmaster sees as a crashed backend and responds to by restarting the
whole cluster. An assertion failure is a crash, deliberately, because the condition that
failed was one the code believed impossible, and continuing would mean running on state
the author never reasoned about.

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && printf 'assert calls in the backend %s\nassert calls under src       %s\nbackend files with one       %s\n' "$(grep -r --include='*.c' 'Assert(' src/backend | wc -l)" "$(grep -r --include='*.c' 'Assert(' src | wc -l)" "$(grep -rl --include='*.c' 'Assert(' src/backend | wc -l)"
assert calls in the backend 8799
assert calls under src       9661
backend files with one       600
```

Eight thousand seven hundred and ninety nine of them in the backend, spread over six
hundred files, and nine thousand six hundred and sixty one under `src` altogether - which
is better than fourteen per file that has any. In the packaged server
every one of those expanded to nothing. In the server this lesson is about to run, every
one of them is a test that runs.

## What the manual says about the two options

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && sed -n 1561,1620p doc/src/sgml/installation.sgml | sed "s/<[^>]*>//g" | sed "s/^ *//" | grep -v "^$" | cut -c1-92
--enable-debug
Compiles all programs and libraries with debugging symbols.
This means that you can run the programs in a debugger
to analyze problems. This enlarges the size of the installed
executables considerably, and on non-GCC compilers it usually
also disables compiler optimization, causing slowdowns. However,
having the symbols available is extremely helpful for dealing
with any problems that might arise.  Currently, this option is
recommended for production installations only if you use GCC.
But you should always have it on if you are doing development work
or running a beta version.
--enable-cassert
Enables assertion checks in the server, which test for
many cannot happen conditions.  This is invaluable for
code development purposes, but the tests can slow down the
server significantly.
Also, having the tests turned on won't necessarily enhance the
stability of your server!  The assertion checks are not categorized
for severity, and so what might be a relatively harmless bug will
still lead to server restarts if it triggers an assertion
failure.  This option is not recommended for production use, but
you should have it on for development work or when running a beta
version.
--enable-tap-tests
Enable tests using the Perl TAP tools.  This requires a Perl
installation and the Perl module IPC::Run.
See  for more information.
--enable-depend
Enables automatic dependency tracking.  With this option, the
makefiles are set up so that all affected object files will
be rebuilt when any header file is changed.  This is useful
if you are doing development work, but is just wasted overhead
if you intend only to compile once and install.  At present,
this option only works with GCC.
```

The project's own words, read out of the tree rather than off the website, and four
paragraphs worth having in front of you.

On `--enable-debug`: it "enlarges the size of the installed executables considerably",
which is the fifty three megabytes against eleven; and on a non-GCC compiler it "usually
also disables compiler optimization", which is why the `-O2` that survived here is worth
noticing. The recommendation is explicit: always on for development work or a beta.

On `--enable-cassert`: "the tests can slow down the server significantly", and then the
sentence that is the whole of the trade - "having the tests turned on won't necessarily
enhance the stability of your server", because what might have been a harmless bug "will
still lead to server restarts if it triggers an assertion failure". That is the same point
as the section above, in the manual's own voice: an assert build is less stable on
purpose, which is exactly what you want while you are the one reading the crash.

The two extra entries are the next lessons' business. `--enable-tap-tests` needs Perl's
`IPC::Run`, which is the only build dependency in this list that is a Perl module rather
than a library. `--enable-depend` is the one from the section above, described here as
"just wasted overhead if you intend only to compile once and install" - which is precisely
what a packager does, and precisely what you are not doing.

## make install

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && make install > ../install.log 2>&1; echo "exit $?"; cd /home/learner/lab/bd/inst && du -sm . | cut -f1; for D in bin lib include share; do printf "%-9s %5s files\n" "$D" "$(find $D -type f | wc -l)"; done
exit 0
97
bin          35 files
lib          55 files
include     915 files
share       650 files
```

Just over a second, because everything was already built and installing is copying. The
prefix holds ninety seven megabytes in four directories, and the shape of them is worth
reading.

Thirty five programs in `bin`. Fifty five files in `lib`, which is the shared libraries,
the static archives, and the loadable modules for the procedural languages. Nine hundred
and fifteen files in `include` - the client headers plus the whole server interface, which
is what an extension compiles against. Six hundred and fifty in `share`, which is the
`.sql` scripts and control files of the extensions that ship in the core tree, the sample
configuration files `initdb` copies, the time zone database and the character set
conversion tables.

## The programs, against the packaged ones

```console runnable
$ cd /home/learner/lab/bd && ls /home/learner/lab/bd/inst/bin > ours.txt; ls /usr/lib/postgresql/18/bin > theirs.txt; printf "ours %s\ntheirs %s\n" "$(wc -l < ours.txt)" "$(wc -l < theirs.txt)"; echo "--- only in ours"; comm -23 ours.txt theirs.txt | tr "\n" " "; echo; echo "--- only in theirs"; comm -13 ours.txt theirs.txt | tr "\n" " "; echo
ours 35
theirs 38
--- only in ours
ecpg 
--- only in theirs
oid2name pg_bsd_indent pgindent vacuumlo 
```

Thirty five against thirty eight, and the difference in both directions is the reading.

Our build installs one program the packaged one does not: `ecpg`. The last lesson looked
for the embedded SQL preprocessor on this node, found it absent, found its ninety six C
files in the tree, and concluded that the absence was a packaging decision. Here is the
proof: a plain `make install` of the same tarball installs it. Nothing was enabled to get
it; Ubuntu ships it in a separate package nobody installed.

The packaged build installs four that ours does not, and they are exactly the four that
the section about what `make` did not build predicts. `oid2name` and `vacuumlo` are
contrib programs, which `make all` does not touch. `pgindent` and `pg_bsd_indent` are from
`src/tools`, which it does not touch either. All four would arrive with `make world-bin`.

## The library and the headers the last lesson could not find

```console runnable
$ cd /home/learner/lab/bd/inst && ls lib | grep -c .; ls lib | grep -E "^libecpg|^libpgtypes" | tr "\n" " "; echo; for H in sqlca.h ecpglib.h ecpgtype.h pgtypes_numeric.h pgtypes_date.h; do printf "%-20s %s\n" "$H" "$([ -f include/$H ] && echo present || echo absent)"; done
23
libecpg.a libecpg.so libecpg.so.6 libecpg.so.6.18 libecpg_compat.a libecpg_compat.so libecpg_compat.so.3 libecpg_compat.so.3.18 libpgtypes.a libpgtypes.so libpgtypes.so.3 libpgtypes.so.3.18 
sqlca.h              present
ecpglib.h            present
ecpgtype.h           present
pgtypes_numeric.h    present
pgtypes_date.h       present
```

Twelve files under `lib` whose names begin with `libecpg` or `libpgtypes`, and five headers
that were absent on this node an hour ago. The last lesson listed those five as a map of
the embedded SQL interface - the communication area, the runtime library's header, the
type descriptions and the two numeric and date types C has no equivalent for - and said
they were missing because the preprocessor's package was not installed. They are here now,
from the same tarball, with no option asked for.

This is the most useful thing a private build gives you that no amount of reading gives
you: when a package does not ship a thing, the tree will tell you whether it exists, and a
build will give it to you.

## Two pg_configs

```console runnable
$ /home/learner/lab/bd/inst/bin/pg_config --configure; printf "the packaged one used %s words, %s of them --with\n" "$(pg_config --configure | wc -w)" "$(pg_config --configure | tr " " "\n" | grep -c "^.--with")"; /home/learner/lab/bd/inst/bin/pg_config --version; pg_config --version
 '--prefix=/home/learner/lab/bd/inst' '--enable-debug' '--enable-cassert'
the packaged one used 98 words, 23 of them --with
PostgreSQL 18.6
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

The same command against two installations. Ours answers with the three options it was
given. The packaged one answers with ninety eight words, twenty three of them a `--with`,
which is the figure the last lesson's task measured from the other side.

The versions are the other half. Ours says `PostgreSQL 18.6` and nothing else; the packaged
one says `PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)`, because `configure --with-extra-version`
appends a packager's string. That parenthesis is the single quickest way to tell a
distribution build from one somebody made, and it travels all the way to `select version()`.

## What the debug symbols cost

```console runnable
$ for B in /home/learner/lab/bd/inst/bin/postgres /usr/lib/postgresql/18/bin/postgres; do printf "%s\n  %9s bytes\n" "$B" "$(stat -c %s $B)"; file -b $B | sed "s/BuildID\[sha1\]=[0-9a-f]*/BuildID[sha1]=HASH/" | fold -s -w 96 | sed "s/^/  /"; printf "  debug sections: %s\n" "$(readelf -S -W $B | grep -c "\.debug_")"; printf "  symbols %s, dynamic symbols %s\n" "$(nm -a $B 2>/dev/null | wc -l)" "$(nm -D $B 2>/dev/null | wc -l)"; done
/home/learner/lab/bd/inst/bin/postgres
   53255528 bytes
  ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter 
  /lib/ld-linux-aarch64.so.1, BuildID[sha1]=HASH, for GNU/Linux 3.7.0, with debug_info, not 
  stripped
  debug sections: 8
  symbols 24024, dynamic symbols 11510
/usr/lib/postgresql/18/bin/postgres
   11651376 bytes
  ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter 
  /lib/ld-linux-aarch64.so.1, BuildID[sha1]=HASH, for GNU/Linux 3.7.0, stripped
  debug sections: 0
  symbols 0, dynamic symbols 11758
```

Fifty three megabytes against eleven and a half. The same source, the same compiler, the
same optimisation level, and four and a half times the size.

`file` names the difference twice. Ours is "with debug_info, not stripped"; theirs is
"stripped". And the section count is where it lives: eight `.debug_` sections in ours -
the DWARF tables for types, line numbers, variable locations and address ranges - and none
at all in theirs.

The symbol counts are the part worth being careful about. Ours has twenty four thousand
symbols in its full table; the packaged one has none, because stripping removes that table
entirely. But both have about eleven and a half thousand *dynamic* symbols, because the
dynamic table is what the loader needs and stripping cannot touch it. So a backtrace from
the packaged server can still name an exported function, and what `--enable-debug` adds is
not the names but the file, the line and the variables - everything a debugger needs to
tell you not just where you are but what you were holding.

## initdb, with your own binaries

```console runnable
$ cd /home/learner/lab/bd && /home/learner/lab/bd/inst/bin/initdb -D data --no-sync -U learner > initdb.log 2>&1; echo "exit $?"; grep -c . initdb.log; head -2 initdb.log; grep -E "^(creating|selecting|initializing|syncing|performing)" initdb.log | wc -l; tail -4 initdb.log | grep .
exit 0
21
The files belonging to this database system will be owned by user "learner".
This user must also own the server process.
8
Success. You can now start the database server using:
    /home/learner/lab/bd/inst/bin/pg_ctl -D data -l logfile start
```

Twenty one lines of report and eight steps, from your own `initdb` rather than the packaged
one, writing a cluster into a directory beside the tree. This is the same `initdb` the
course cluster was made with, built from the same release, and it had to run before the
server could start because a data directory holds a copy of the catalogue and the
catalogue is built from the files the last lesson read.

`--no-sync` is here because this is a throwaway cluster: it tells `initdb` not to wait for
the new files to reach the disk, which is a few seconds saved and exactly what you must
not do for a cluster you intend to keep.

The last two lines are `initdb` telling you how to start what it just made - with a
`pg_ctl` path that is your prefix, not the system one.

## Starting it

```console runnable
$ cd /home/learner/lab/bd && /home/learner/lab/bd/inst/bin/pg_ctl -D data -l server.log -o "-p 5486 -k /home/learner/lab/bd" start | tail -1; /home/learner/lab/bd/inst/bin/pg_isready -p 5486 -h /home/learner/lab/bd
server started
/home/learner/lab/bd:5486 - accepting connections
```

Two arguments make this a private server. `-p 5486` is a port of its own, so the packaged
cluster on 5432 is untouched. And `-k` moves the Unix socket into the lab folder, which
matters more than the port: without it the server would try to put its socket in
`/var/run/postgresql`, where the packaged cluster's socket lives and where this account
cannot write. Every client command after this names both.

`pg_isready` is the one-line check, and it prints the socket directory and the port it
asked, followed by the answer.

## Which build am I talking to

```console runnable
$ /home/learner/lab/bd/inst/bin/psql -p 5486 -h /home/learner/lab/bd -d postgres -At -c "select version()" | fold -s -w 100; psql -At -c "select version()" | fold -s -w 100
PostgreSQL 18.6 on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 
64-bit
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc 
(Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
```

Two servers, the same version, and two different strings. Ours is `PostgreSQL 18.6 on
aarch64-unknown-linux-gnu, compiled by gcc ...`. The packaged one has
`(Ubuntu 18.6-0ubuntu0.26.04.1)` wedged in after the version, which is the extra version
string from the section above arriving at the client.

That parenthesis is the first thing to look at in a bug report. It says the reporter is
running a distribution build, which means the configure line is the packager's and not the
reporter's, and that whatever they are seeing has to be reproduced against a build like
theirs rather than against `master`.

## Assertions on, assertions off

```console runnable
$ /home/learner/lab/bd/inst/bin/psql -p 5486 -h /home/learner/lab/bd -d postgres -At -c "show debug_assertions"; psql -At -c "show debug_assertions"; /home/learner/lab/bd/inst/bin/psql -p 5486 -h /home/learner/lab/bd -d postgres -At -c "select count(*) from pg_settings" ; psql -At -c "select count(*) from pg_settings"; /home/learner/lab/bd/inst/bin/psql -p 5486 -h /home/learner/lab/bd -d postgres -At -c "show ssl" -c "show ssl_library"; psql -At -c "show ssl" -c "show ssl_library"
on
off
402
399
off

on
OpenSSL
```

`debug_assertions` is a read-only setting whose only job is to report whether this build
has them, and it is the cheapest possible answer to "is this an assert build": `on` for
ours, `off` for the packaged one.

The settings count is the surprise. Four hundred and two against three hundred and ninety
nine. A build option did not just change what the code does, it changed how many
parameters the server has.

The last four lines are the other direction. Our server says `ssl` is `off` and its
`ssl_library` is the empty string: there is no TLS in this build at all, because
`--with-ssl` was not given. The packaged one says `on` and `OpenSSL`. A development build
that cannot accept an encrypted connection is perfectly normal and perfectly useless for
reproducing a TLS bug, which is the kind of thing to notice before spending an afternoon.

## The three settings only one of them has

```console runnable
$ cd /home/learner/lab/bd && /home/learner/lab/bd/inst/bin/psql -p 5486 -h /home/learner/lab/bd -d postgres -At -c "select name from pg_settings order by name" > mine.txt; psql -At -c "select name from pg_settings order by name" > packaged.txt; comm -23 mine.txt packaged.txt; echo "--- the other way"; comm -13 mine.txt packaged.txt | wc -l
debug_copy_parse_plan_trees
debug_raw_expression_coverage_test
debug_write_read_parse_plan_trees
--- the other way
0
```

Three settings exist in our build and not in the packaged one, and nothing exists the other
way round. All three are declared inside `#ifdef USE_ASSERT_CHECKING` in the server's
source, so a build without assertions does not have them at all - not set to a default,
not hidden, absent from `pg_settings`.

What they do explains why they are gated. `debug_copy_parse_plan_trees` copies every parse
and plan tree and uses the copy, which tests that the copy functions are complete.
`debug_write_read_parse_plan_trees` writes every tree out and reads it back, which tests
the generated serialisers from the big-objects section above. And
`debug_raw_expression_coverage_test` walks every raw expression tree to check that the
walker handles every node type. Each one is a self-test that would be far too expensive to
ship, and the buildfarm runs animals with them turned on, which is how a missing case in
`copyfuncs.c` is found before anybody's plan quietly loses a field.

## A backtrace out of your own build

```console runnable
$ cd /home/learner/lab/bd && /home/learner/lab/bd/inst/bin/psql -p 5486 -h /home/learner/lab/bd -d postgres -At -c "set backtrace_functions = 'int4div'" -c "select 1/0" 2>&1 | head -2; grep -c BACKTRACE server.log; grep -A12 BACKTRACE server.log | sed -n 2,13p | sed "s/^[[:space:]]*//; s/\[0x[0-9a-f]*\]/[0xADDR]/" | cut -c1-96
SET
ERROR:  division by zero
1
postgres: learner postgres [local] SELECT(int4div+0xd4) [0xADDR]
postgres: learner postgres [local] SELECT(+0x323898) [0xADDR]
postgres: learner postgres [local] SELECT(evaluate_expr+0x98) [0xADDR]
postgres: learner postgres [local] SELECT(+0x441ab0) [0xADDR]
postgres: learner postgres [local] SELECT(+0x442594) [0xADDR]
postgres: learner postgres [local] SELECT(expression_tree_mutator_impl+0xb4) [0xADDR]
postgres: learner postgres [local] SELECT(expression_tree_mutator_impl+0x814) [0xADDR]
postgres: learner postgres [local] SELECT(eval_const_expressions+0x4c) [0xADDR]
postgres: learner postgres [local] SELECT(+0x4229d0) [0xADDR]
postgres: learner postgres [local] SELECT(subquery_planner+0x320) [0xADDR]
postgres: learner postgres [local] SELECT(standard_planner+0xf0) [0xADDR]
postgres: learner postgres [local] SELECT(planner+0x40) [0xADDR]
```

`backtrace_functions` takes a list of C function names, and when an error is raised inside
one of them the server writes a backtrace to its log. This sets it to `int4div`, the C
function behind integer division, and then divides by zero.

The client sees an ordinary error. The log holds twelve frames under it, and reading them
rewards the trouble twice over.

The first thing is where the error came from. `int4div` is at the top, as asked, but the
frames under it are `evaluate_expr`, `expression_tree_mutator_impl` twice,
`eval_const_expressions`, `subquery_planner`, `standard_planner`, `planner` - this division
was never executed. The planner folded the constant expression `1/0` at plan time and the
error came out of constant folding. A backtrace answers questions that no amount of
reading the error message can.

The second thing is the gaps. Eight frames are named and four are a bare offset like
`+0x323898`, and the difference is not random: the named ones are functions the dynamic
symbol table exports, and the unnamed ones are `static` functions, which are not in that
table. So a backtrace in the server's log names what it can from the dynamic table and
nothing else, which is why the real use of a debug build is a debugger reading the DWARF
sections - with those, every one of those offsets becomes a file and a line number.

That is also the honest answer to what `--enable-debug` bought here: the addresses are
masked in this listing because they move with every start, and the offsets into the binary
are what you would hand to `addr2line` with the unstripped binary beside it.

## A second build directory

```console runnable
$ cd /home/learner/lab/bd && mkdir build2 && cd build2 && ../postgresql-18.6/configure --prefix=/home/learner/lab/bd/inst2 --enable-debug --enable-cassert > out.log 2>&1; echo "exit $?"; ls | tr "\n" " "; echo; grep "^vpath_build" src/Makefile.global; make -C src/common 2>&1 | sed -n 2p; find . -name "*.o" | wc -l; find /home/learner/lab/bd/postgresql-18.6/src/common -name "*.o" | wc -l
exit 0
GNUmakefile Makefile config config.log config.status contrib doc out.log src 
vpath_build = yes
make -C ../../src/backend generated-headers
0
141
```

`configure` can be run from a directory that is not the source tree, and PostgreSQL
supports this properly: everything that was in the tree after `configure` the first time
is here instead, the source tree got nothing, and `Makefile.global` records
`vpath_build = yes` where the in-tree build recorded `no`. Two configurations of one
tarball, one with assertions and one without, is the ordinary way to keep both builds
available.

And then the trap, which is why this section is here rather than in a list of options. The
build in this directory compiled nothing: zero objects here, a hundred and forty one still
in the source tree. `make` searches the vpath for targets as well as for sources, so it
found the objects the in-tree build had already left in `src/common`, decided they were up
to date, and did no work at all. The second line of its output is it recursing to make the
generated headers - the only thing it found to do.

The rule that follows is simple and the project's manual states it: an out-of-tree build
needs a clean source tree. If you have ever built in the tree, `make distclean` there first.
Mixing the two gives you a build directory that silently links another configuration's
objects.

## What clean takes away

```console runnable
$ cd /home/learner/lab/bd/postgresql-18.6 && find src/common -name '*.o' | wc -l; make -C src/common clean > /dev/null 2>&1; find src/common -name '*.o' | wc -l; make -C src/common > /dev/null 2>&1; find src/common -name '*.o' | wc -l; grep -n -E '^(clean|distclean):' GNUmakefile.in src/Makefile
141
0
141
GNUmakefile.in:49:clean:
GNUmakefile.in:56:distclean:
src/Makefile:62:clean:
src/Makefile:68:distclean:
```

Three counts around one `make clean` in one directory: a hundred and forty one objects,
none, and a hundred and forty one again a few seconds later. `clean` removes what `make`
built and nothing else, and it is per-directory, which is the fast way back after a change
that confused the build.

The targets are four lines of two makefiles. `clean` in the top-level `GNUmakefile.in`
recurses into `doc`, `contrib`, `src` and `config` and then removes the temporary install
tree the test suites use. `distclean` does the same and then removes what `configure`
wrote - `Makefile.global`, `pg_config.h`, `config.status` - taking the tree back to the
state the tarball arrived in. There is a third, `maintainer-clean`, which also deletes the
generated files that ship in the tarball, such as `configure` itself, and it is for people
who can regenerate them.

Which one you want is decided by what you changed. A C file needs nothing. A header needs
`clean` in the absence of `--enable-depend`. A different configure option needs
`distclean`, and running `configure` again without it is the single most common way to get
a build that is half one configuration and half another.

## The other two engines

```console runnable
$ mysql learner -e "select @@version, @@version_compile_os, @@version_compile_machine" | expand -t 4; mysql learner -e "select @@version_comment"; for C in cmake g++ mysql_config; do printf "%-14s %s\n" "$C" "$(command -v $C || echo MISSING)"; done; sqlite3 :memory: "select sqlite_source_id()"; sqlite3 :memory: "pragma compile_options" | grep -c .; sqlite3 :memory: "pragma compile_options" | grep -E "THREADSAFE|MAX_VARIABLE|ENABLE_FTS5|OMIT"
@@version   @@version_compile_os    @@version_compile_machine
8.4.11-0ubuntu0.26.04.1 Linux   aarch64
@@version_comment
(Ubuntu)
cmake          MISSING
g++            MISSING
mysql_config   MISSING
2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1
59
ENABLE_FTS5
MAX_VARIABLE_NUMBER=250000
THREADSAFE=1
```

The same question asked of the other two, and the answers are as different as the
engines are.

MySQL's server reports the operating system and the machine it was compiled for as two
settings, and `version_comment` as a third - `(Ubuntu)`, which is that engine's equivalent
of the parenthesis in our version string. What it does not have is anything like
`pg_config`: there is no record of the configure line in the server, because the build is
driven by CMake and the equivalent information lives in the build directory, not in the
product. And building it here is not an option: `cmake`, `g++` and `mysql_config` are all
absent, where `gcc` and `make` were enough for this entire lesson.

SQLite answers with something neither of the others has. `sqlite_source_id()` returns the
date and the identifier of the source check-in the library was built from, as a value you
can select, so the engine carries its own provenance in a way you can query. And
`pragma compile_options` lists fifty nine switches it was compiled with, which is the
closest thing to `pg_config --configure` in the three - except that it is a list of macros
rather than a command line, because there was no configure step: building SQLite is one
compiler invocation over one generated C file.

Three of those fifty nine are worth naming. `THREADSAFE=1` is the compile-time decision the
driver lesson's `threadsafety` attribute reported at run time. `ENABLE_FTS5` is a whole
feature - full text search - that a build can simply not have, which is the same kind of
fact as our server having no TLS. And `MAX_VARIABLE_NUMBER=250000` is a limit set at
compile time rather than configured at run time, so the answer to "how many parameters can
one statement have" is in this list and nowhere else. The equivalent facts for our server
are spread across `pg_config --configure`, `pg_settings` and `pg_config.h`; here they are
one query.

## Clearing up

```console runnable
$ cd /home/learner/lab/bd && /home/learner/lab/bd/inst/bin/pg_ctl -D data -m fast stop | tail -1; cd /home/learner/lab && rm -rf bd && ls /home/learner/lab | wc -l; ps -eo pid,args | grep "[p]ostgres" | wc -l
server stopped
0
9
```

The server is stopped with `-m fast`, which disconnects clients and shuts down cleanly,
and then the whole folder goes - tree, objects, prefix, cluster and both build directories,
about four hundred megabytes. The course cluster's nine processes are untouched; nothing in
this lesson went near them.

```quiz
id: q-bd-configure-refusal
question: Running `configure --with-lz4` exited 1 after seventy nine checks with "Package requirements (liblz4) were not met", and a check of the source tree afterwards said it was not configured. What does that tell you about when a build's dependencies are settled?
options:
  - text: They are settled at configure time, and a configure that refuses writes nothing into the source tree
    correct: true
    explain: Each `--with-` option makes `configure` look for a header and a library, and it stops at the first one it cannot find rather than letting `make` fail hours later. This attempt ran in a directory of its own, so the only things it left behind were its own `config.log` and the tree was still unconfigured - which is why a failed configure costs you nothing.
  - text: They are settled at compile time, and this failure came from `gcc` being unable to find `lz4.h`
    why: No compilation happened at all. `configure` exited after seventy nine of its three hundred and twenty checks, before a single object file was built.
  - text: They are settled at install time, so the same tree would have built and only failed on `make install`
    why: The refusal was immediate and the tree was never configured. There was nothing to build and nothing to install.
  - text: They are settled at run time, since PostgreSQL loads compression libraries on demand
    why: A `--with-` option compiles support in. `pg_config.h` records the answer as a `#define`, and a build without it has no code for that library at all.
```
```quiz
id: q-bd-what-configure-wrote
question: The last lesson found `src/include/pg_config.h` absent from the tarball. After `configure` it is present, eight hundred and twenty four lines holding a hundred and forty one defines and a hundred and seven commented-out undefs. What is that file?
options:
  - text: The record of every answer `configure` found on this machine, which is why it cannot ship in the tarball
    correct: true
    explain: It holds `PG_VERSION_STR` with this machine's compiler in it, `SIZEOF_VOID_P 8`, `HAVE_LIBREADLINE`, `USE_ASSERT_CHECKING` because this configure asked for it, and `/* #undef USE_OPENSSL */` because it did not. A hundred and seven of those undefs are things this machine either lacks or was not asked for. A tarball cannot know any of it.
  - text: A copy of the project's default build settings, which `make` then overrides from the command line
    why: There are no defaults in it. Every line is an answer to a test `configure` ran, and `make` never overrides it - it includes it.
  - text: The list of files `configure` is going to generate, read later by `make` to decide what to build
    why: That role belongs to `config.status` and `Makefile.global`. This header is C, included by nearly every file in the server.
  - text: A machine-independent header that the tarball omits only to keep the download small
    why: It is the opposite of machine-independent. It names this machine's compiler, its pointer size and the libraries found on it.
```
```quiz
id: q-bd-cassert-settings
question: Our assert build reports four hundred and two rows in `pg_settings` and the packaged build reports three hundred and ninety nine, with `debug_copy_parse_plan_trees`, `debug_write_read_parse_plan_trees` and `debug_raw_expression_coverage_test` present only in ours. What happened?
options:
  - text: Those three settings are declared inside `#ifdef USE_ASSERT_CHECKING`, so a build without assertions does not have them at all
    correct: true
    explain: They are not set to a default and not hidden - they are absent, which is why `comm` finds them in one list and not the other. Each one turns on a self-test that is far too expensive to ship, such as copying every plan tree and using the copy to prove the copy functions are complete. The buildfarm runs animals with them on.
  - text: The packaged build has them but marks them internal, so `pg_settings` does not list them
    why: There is no such marking. `pg_settings` lists every parameter the server has, and a count of three hundred and ninety nine against four hundred and two is three parameters that do not exist.
  - text: Our build is newer, so it has three settings the packaged 18.6 has not got yet
    why: Both are 18.6 from the same tarball. The only difference is the configure options.
  - text: They appeared because `--enable-debug` was also given, so debug symbols add debug settings
    why: The `--enable-debug` option only passes `-g` to the compiler. All three names are gated on `USE_ASSERT_CHECKING`, which comes from `--enable-cassert`.
```
```quiz
id: q-bd-four-missing-programs
question: Our `make install` put thirty five programs in `bin` and the packaged build has thirty eight, with `oid2name`, `vacuumlo`, `pgindent` and `pg_bsd_indent` only in theirs. Why are those four missing from ours?
options:
  - text: Because the default `make` target recurses into `src` and `config` only, and those four live in `contrib` and `src/tools`
    correct: true
    explain: Line 11 of `GNUmakefile.in` is the default target and it names exactly two directories. `world` adds `doc` and `contrib`, and `world-bin` adds `contrib` without the manual. The build also produced nought contrib object files and nought built HTML pages, which is the same fact measured a different way. All four programs arrive with `make world-bin`.
  - text: Because they need options this configure did not pass, such as `--with-extra-tools`
    why: There is no such option. They are built by a different make target, not enabled by a configure flag.
  - text: Because they are Ubuntu's own additions and are not in the upstream tree at all
    why: All four are in the tarball the lab downloaded. Two are under `contrib` and two under `src/tools`.
  - text: Because `make install` installs only what the server needs at run time, and those four are development tools
    why: What `make install` installs is everything `make` built. The reason they are absent is that `make` never built them.
```
```quiz
id: q-bd-ecpg-arrived
question: The last lesson found `ecpg` not installed on this node, found its ninety six C files in the tarball, and concluded the absence was a packaging decision. This lesson's plain `make install` produced `ecpg`, twelve `libecpg` and `libpgtypes` files, and all five headers that lesson listed as missing. What has been established?
options:
  - text: That the conclusion was right, since nothing had to be enabled to get any of it
    correct: true
    explain: No configure option asked for the preprocessor. It is part of what `make` builds by default, which means Ubuntu built it and chose to ship it in a package nobody installed. This is the general lesson of a private build - when a package does not ship a thing, the tree tells you whether it exists and a build hands it to you.
  - text: That `--enable-debug` and `--enable-cassert` also turn on embedded SQL support
    why: Neither option has anything to do with it. A configure with no options at all would have produced the same files.
  - text: That the packaged build is broken, since it should have installed them
    why: It is a packaging choice, not a defect. Ubuntu splits the preprocessor and its runtime into separate packages because almost nobody uses embedded SQL.
  - text: That the node's `apt` repositories were missing the relevant package, which the tarball works around
    why: The package exists in the distribution. It simply is not installed on this image.
```
```quiz
id: q-bd-debug-cost
question: Our `postgres` is 53,255,528 bytes with eight `.debug_` sections, 24,024 symbols and 11,510 dynamic symbols. The packaged one is 11,651,376 bytes, stripped, with nought debug sections, nought symbols and 11,758 dynamic symbols. Why does the stripped binary still have more dynamic symbols than ours?
options:
  - text: Because the dynamic symbol table is needed to run, so stripping cannot touch it, and the packaged build has more features compiled in
    correct: true
    explain: Stripping removes the symbol table and the DWARF debug sections, which exist for debuggers and not for the loader. The dynamic table is what the loader resolves calls through, so it survives. The packaged build has a couple of hundred more entries in it because it was configured with TLS, LDAP, GSSAPI and the rest, and ours was configured with none of them.
  - text: Because stripping replaces the full symbol table with a larger dynamic one
    why: Stripping removes; it never adds. The two tables are separate things and the dynamic one was the same size before and after.
  - text: Because our build's debug sections hold the dynamic symbols, so they are counted there instead
    why: Debug sections hold file names, line numbers and variable layouts. Dynamic symbols are in `.dynsym`, which both binaries have.
  - text: Because `--enable-debug` reduces the number of exported symbols to keep the binary loadable
    why: It changes no symbol visibility at all. It passes `-g` so the compiler emits DWARF, which is what the forty one megabyte difference is.
```
```quiz
id: q-bd-vpath-nothing
question: A second `configure` in a directory of its own recorded `vpath_build = yes` and put all its own build files there. Then `make -C src/common` in that directory produced nought object files, while a hundred and forty one sat in the source tree. What went wrong?
options:
  - text: Nothing in the configuration - `make` searches the vpath for targets as well as sources, so it found the already-built objects in the source tree and did no work
    correct: true
    explain: An out-of-tree build is a real feature and this one was set up correctly. The trap is that the source tree had already been built in place, and `VPATH` makes `make` consider those objects as satisfying the targets. The rule is that an out-of-tree build needs a clean source tree, so run `make distclean` in the tree first. Otherwise you get a build directory that silently links another configuration's objects.
  - text: The second `configure` failed, which is why there was nothing to build
    why: It exited 0 and wrote `GNUmakefile`, `Makefile`, `config.status`, `src` and the rest into that directory, and `Makefile.global` recorded `vpath_build = yes`.
  - text: PostgreSQL does not support building outside the source tree, so the second directory was never going to work
    why: It supports it properly, and the project's own manual documents it. The requirement is a clean source tree.
  - text: The command `make -C src/common` is the wrong invocation out of tree, and only a top-level `make` works
    why: A per-directory make is fine out of tree. The same invocation in a tree that had been cleaned would have compiled all hundred and forty one files.
```
```quiz
id: q-bd-backtrace-offsets
question: With `backtrace_functions` set to `int4div`, the log showed twelve frames of which eight are named, such as `evaluate_expr` and `subquery_planner`, and four are a bare offset like `+0x323898`. What separates the two kinds?
options:
  - text: The named ones are in the binary's dynamic symbol table and the unnamed ones are `static` functions, which are not
    correct: true
    explain: The backtrace is produced by the C library walking the stack and looking each address up in the dynamic table, so it names what it can from there and prints an offset for everything else. Turning those offsets into names needs the symbol table or the DWARF sections, which is the real argument for `--enable-debug` - `addr2line` against the unstripped binary gives a file and a line for each.
  - text: The named ones were compiled with `--enable-debug` and the unnamed ones were not
    why: Every file in this build got the same flags. The difference is linkage, not compilation.
  - text: The unnamed ones are in shared libraries, which the backtrace cannot resolve
    why: All twelve frames are in the `postgres` binary itself, as the prefix on each line shows.
  - text: The unnamed ones are frames the optimizer inlined, so they have no function to name
    why: An inlined function leaves no frame at all. These four have frames and addresses - what they lack is an entry in the table the backtrace reads.
```
```quiz
id: q-bd-assert-macro
question: The header `src/include/c.h` defines `Assert` three times - as `((void)true)` when `USE_ASSERT_CHECKING` is not set, as the C library's `assert` in frontend code, and as a call to `ExceptionalCondition` otherwise. What does the first of those three mean for the 8,799 `Assert(` calls in the backend?
options:
  - text: In a build without `--enable-cassert` they compile to nothing, so they cost the shipped server neither a branch nor a byte
    correct: true
    explain: This is what lets the project write assertions as freely as it does - six hundred backend files hold at least one, and nine thousand six hundred and sixty one calls sit under `src`. In a production build the preprocessor replaces each with a cast of `true` that the compiler discards. In our build each becomes a test that calls `ExceptionalCondition` with the condition text, the file and the line.
  - text: They are compiled in either way and only the error handler differs, which is why an assert build is slower
    why: With the macro expanding to `((void)true)` there is no test left to run. The slowdown of an assert build comes from the tests existing at all.
  - text: They are checked but silently ignored, so a failed assertion in production is written to the log and execution continues
    why: Nothing is checked and nothing is logged. In an assert build a failure is deliberately fatal, which the manual warns about - a harmless bug can still restart the server.
  - text: They are moved into the frontend variant, which uses the C library's `assert` and respects `NDEBUG`
    why: The frontend branch applies to client programs, not to the backend. Which of the three definitions you get is decided by `USE_ASSERT_CHECKING` and `FRONTEND`, not by `NDEBUG`.
```

## What to remember

- Three tools build this server on this machine - `gcc`, `make` and `perl` - with `bison`
  and `flex` for the grammar. There is no `meson`, no `ninja`, no `ccache` and no `gdb`
  here, and none of them was needed.
- `configure` settles every dependency before anything is compiled. A `--with-` option
  whose header is absent refuses immediately, and a configure that refuses writes nothing
  into the source tree - so run a doubtful one in a directory of its own and it costs you
  nothing.
- Three hundred and twenty checks produce six files the tarball does not hold, of which
  `src/include/pg_config.h` is the one to read. Its hundred and forty one defines and
  hundred and seven undefs are the complete record of what this machine can do and what
  this configure asked for.
- A default configure is a small build. `USE_OPENSSL`, `USE_LDAP`, `ENABLE_GSS`,
  `USE_LZ4`, `USE_ZSTD`, `USE_PAM` and `USE_SYSTEMD` are all undefined, which means this
  server cannot accept an encrypted connection. The packaged build passed ninety eight
  words to `configure` and twenty three of them were `--with` options.
- The two options for development work are `--enable-debug`, which adds `-g`, and
  `--enable-cassert`, which defines `USE_ASSERT_CHECKING`. Together they turn an eleven
  megabyte binary into a fifty three megabyte one with eight DWARF sections, and the
  manual says plainly to have both on for development and neither in production.
- `make -j4` takes a few minutes here and produces thirteen hundred object files, a hundred
  and fifty four megabytes of them. The default target recurses into `src` and `config`
  only, so `contrib` and the manual are not built - those are `make world-bin` and
  `make world`.
- `make install` into a private prefix takes about a second and ninety seven megabytes,
  and gives you `ecpg` and the embedded SQL libraries and headers that the packaged build
  does not ship. The four programs it does not give you - `oid2name`, `vacuumlo`,
  `pgindent`, `pg_bsd_indent` - are exactly the ones outside `src` and `config`.
- Your own server runs beside the packaged one with two arguments, a port of its own and
  `-k` to put the socket somewhere you can write. `select version()` then tells the two
  apart, and the packaged one carries `(Ubuntu 18.6-...)` in the middle of the string.
- `show debug_assertions` is the cheapest answer to which kind of build you are talking
  to. An assert build also has three settings a normal build does not have at all, because
  they are declared inside `#ifdef USE_ASSERT_CHECKING`.
- `Assert` has three definitions in `src/include/c.h`, and in a build without
  `--enable-cassert` it expands to `((void)true)`. That is why the backend can hold eight
  thousand seven hundred and ninety nine of them at no cost to a shipped server.
- `backtrace_functions` gives you a stack trace in the log without a debugger, and it
  names the functions in the dynamic symbol table and prints a bare offset for the
  `static` ones. For the rest you need `addr2line` against the unstripped binary.
- An out-of-tree build works and is worth using for two configurations of one tree, but it
  needs a clean source tree. `make` searches the vpath for targets too, so a tree that was
  built in place makes the second build silently find the first one's objects.

## Practical tasks

```task
id: p-bd-what-a-build-needs
title: "What a build needs, and what configure wrote"
folder: /home/learner/lab/bd-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/bd-t1
  mkdir -p $W
  cd $W
  if [ ! -s postgresql-18.6.tar.gz ]; then curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz; fi
  if [ ! -d postgresql-18.6 ]; then tar xf postgresql-18.6.tar.gz; fi
goal: |
  The source tree is already unpacked in this folder. Check what the machine has, watch
  `configure` refuse a dependency it cannot find, then configure the tree for development
  and read what that wrote.
  
  Write four files in this folder.
  
  In `deps.txt`: whether each of eleven build tools is on the path, the versions of five of
  them, and whether each of twelve optional-feature headers is present.
  
  In `refusal.txt`: what `configure --with-lz4` exits with, how many checks it got through,
  the last ten lines of its output, what it left in its own directory, how many lines its
  `config.log` holds, and whether the source tree is configured afterwards.
  
  In `options.txt`: how many options `configure --help` offers under each of four prefixes,
  then the eight a developer reads; then the real configure's exit, its check count and its
  last three lines, the options read back out of `config.status`, and the line counts of the
  seven files it wrote plus `config.log`.
  
  In `header.txt`: `pg_config.h` line, define and undef counts with its version string; nine
  defines this machine has; eight undefs it has not, and `CONFIGURE_ARGS`; then
  `Makefile.global` with its line count, four of its settings, four of its paths, two
  tools and four compiler variables; then nine paths with present or absent.
hints:
  - 'Run the configure that is meant to fail from a directory of its own, and the source tree never learns it happened.'
  - 'Every line configure prints as it works starts with `checking`, so `grep -c` over its log is the count of tests it ran.'
  - 'An option that was not asked for appears in the header as a commented-out undef rather than being missing, so grep for the comment form.'
  - 'The configure step ends by linking three platform files into place, which is what its last three lines are reporting.'
solution: |
  cd /home/learner/lab/bd-t1
  W=/home/learner/lab/bd-t1
  echo "=== the programs a build needs" > deps.txt
  for C in cc gcc make bison flex perl pkg-config meson ninja ccache gdb; do printf "%-12s %s\n" "$C" "$(command -v $C || echo MISSING)" >> deps.txt; done
  echo "--- and the versions of five of them" >> deps.txt
  gcc --version | head -1 >> deps.txt
  make --version | head -1 >> deps.txt
  bison --version | head -1 >> deps.txt
  flex --version >> deps.txt
  perl -e 'print "perl $]\n"' >> deps.txt
  echo "--- one header per optional feature" >> deps.txt
  for H in readline/readline.h zlib.h openssl/ssl.h unicode/ucnv.h libxml/parser.h lz4.h zstd.h ldap.h security/pam_appl.h krb5.h systemd/sd-daemon.h selinux/selinux.h; do if [ -f /usr/include/$H ] || [ -f /usr/include/libxml2/$H ]; then R=present; else R=absent; fi; printf "%-26s %s\n" "$H" "$R" >> deps.txt; done
  mkdir -p $W/bad
  cd $W/bad
  echo "=== what a missing dependency looks like" > $W/refusal.txt
  ../postgresql-18.6/configure --prefix=$W/inst --with-lz4 > out.log 2>&1
  echo "exit $?" >> $W/refusal.txt
  echo "checks it got through $(grep -c '^checking' out.log)" >> $W/refusal.txt
  tail -10 out.log >> $W/refusal.txt
  echo "--- what it left behind" >> $W/refusal.txt
  ls >> $W/refusal.txt
  echo "config.log lines $(wc -l < config.log)" >> $W/refusal.txt
  if [ -f $W/postgresql-18.6/src/include/pg_config.h ]; then echo "the tree is configured" >> $W/refusal.txt; else echo "the tree is not configured" >> $W/refusal.txt; fi
  cd $W/postgresql-18.6
  echo "=== the options configure offers" > $W/options.txt
  H=$(./configure --help)
  for P in --enable --disable --with- --without-; do printf "%-12s %s\n" "$P" "$(printf '%s\n' "$H" | grep -c "^  $P")" >> $W/options.txt; done
  echo "--- the eight a developer reads" >> $W/options.txt
  ./configure --help | grep -E "^  (--prefix|--enable-debug|--enable-cassert|--enable-depend|--enable-tap-tests|--enable-injection-points|--enable-coverage|--enable-profiling)" | sed "s/   */ /g" | cut -c1-100 >> $W/options.txt
  echo "--- and the one this task uses" >> $W/options.txt
  ./configure --prefix=$W/inst --enable-debug --enable-cassert > $W/conf.log 2>&1
  echo "exit $?" >> $W/options.txt
  echo "checks it got through $(grep -c '^checking' $W/conf.log)" >> $W/options.txt
  tail -3 $W/conf.log >> $W/options.txt
  echo "--- the options read back" >> $W/options.txt
  ./config.status --version | sed -n 1,3p >> $W/options.txt
  echo "--- what configure wrote" >> $W/options.txt
  for F in config.status GNUmakefile src/Makefile.global src/Makefile.port src/include/pg_config.h src/include/pg_config_os.h src/backend/port/pg_shmem.c; do printf "%-40s %7s lines\n" "$F" "$(wc -l < $F)" >> $W/options.txt; done
  printf "%-40s %7s lines\n" config.log "$(wc -l < config.log)" >> $W/options.txt
  echo "=== the header configure wrote" > $W/header.txt
  P=src/include/pg_config.h
  printf "lines %s\ndefines %s\nundefs %s\n" "$(wc -l < $P)" "$(grep -c '^#define' $P)" "$(grep -c '^/\* #undef' $P)" >> $W/header.txt
  grep "^#define PG_VERSION_STR" $P | fold -s -w 100 >> $W/header.txt
  echo "--- what this machine has" >> $W/header.txt
  grep -E "^#define (USE_ASSERT_CHECKING|USE_ICU|HAVE_LIBZ|HAVE_LIBREADLINE|BLCKSZ|XLOG_BLCKSZ|RELSEG_SIZE|SIZEOF_VOID_P|PG_VERSION_NUM) " $P >> $W/header.txt
  echo "--- and what it has not" >> $W/header.txt
  grep -E "^/\* #undef (USE_OPENSSL|USE_LZ4|USE_ZSTD|USE_LDAP|USE_PAM|ENABLE_GSS|USE_SYSTEMD|HAVE_LIBXSLT) " $P >> $W/header.txt
  grep "^#define CONFIGURE_ARGS" $P >> $W/header.txt
  echo "--- and the makefile beside it" >> $W/header.txt
  M=src/Makefile.global
  echo "lines $(wc -l < $M)" >> $W/header.txt
  grep -E "^(VERSION|host_tuple|vpath_build|enable_injection_points) " $M >> $W/header.txt
  grep -E "^(prefix|bindir|libdir|includedir) :=" $M | head -4 >> $W/header.txt
  grep -E "^(BISON|FLEX) " $M | head -2 >> $W/header.txt
  grep -E "^(CC|CFLAGS|CPPFLAGS|CFLAGS_SL) = " $M | fold -s -w 120 >> $W/header.txt
  echo "--- and what is still not there" >> $W/header.txt
  for F in src/include/pg_config.h src/backend/parser/gram.c src/backend/parser/scan.c src/include/catalog/pg_proc_d.h src/include/utils/errcodes.h src/include/utils/fmgroids.h src/backend/utils/fmgrtab.c src/include/parser/kwlist.h src/backend/catalog/genbki.pl; do if [ -f $F ]; then printf "%-44s present\n" "$F" >> $W/header.txt; else printf "%-44s absent\n" "$F" >> $W/header.txt; fi; done
  cd $W
  ls -1 deps.txt refusal.txt options.txt header.txt
checks:
  - name: "the tools and the headers"
    run: cd /home/learner/lab/bd-t1 && test -s deps.txt && cat deps.txt
    expect: |
      === the programs a build needs
      cc           /usr/bin/cc
      gcc          /usr/bin/gcc
      make         /usr/bin/make
      bison        /usr/bin/bison
      flex         /usr/bin/flex
      perl         /usr/bin/perl
      pkg-config   /usr/bin/pkg-config
      meson        MISSING
      ninja        MISSING
      ccache       MISSING
      gdb          MISSING
      --- and the versions of five of them
      gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0
      GNU Make 4.4.1
      bison (GNU Bison) 3.8.2
      flex 2.6.4
      perl 5.040001
      --- one header per optional feature
      readline/readline.h        present
      zlib.h                     present
      openssl/ssl.h              present
      unicode/ucnv.h             present
      libxml/parser.h            present
      lz4.h                      absent
      zstd.h                     absent
      ldap.h                     absent
      security/pam_appl.h        absent
      krb5.h                     absent
      systemd/sd-daemon.h        absent
      selinux/selinux.h          absent
  - name: "a dependency that is not there"
    run: cd /home/learner/lab/bd-t1 && test -s refusal.txt && cat refusal.txt
    expect: |
      === what a missing dependency looks like
      exit 1
      checks it got through 79
      configure: error: Package requirements (liblz4) were not met:
      
      Package 'liblz4' not found
      
      Consider adjusting the PKG_CONFIG_PATH environment variable if you
      installed software in a non-standard prefix.
      
      Alternatively, you may set the environment variables LZ4_CFLAGS
      and LZ4_LIBS to avoid the need to call pkg-config.
      See the pkg-config man page for more details.
      --- what it left behind
      config.log
      out.log
      config.log lines 1438
      the tree is not configured
  - name: "the options, and the configure"
    run: cd /home/learner/lab/bd-t1 && test -s options.txt && cat options.txt
    expect: |
      === the options configure offers
      --enable     10
      --disable    5
      --with-      37
      --without-   4
      --- the eight a developer reads
       --prefix=PREFIX install architecture-independent files in PREFIX
       --enable-debug build with debugging symbols (-g)
       --enable-profiling build with profiling enabled
       --enable-coverage build with coverage testing instrumentation
       --enable-tap-tests enable TAP tests (requires Perl and IPC::Run)
       --enable-injection-points
       --enable-depend turn on automatic dependency tracking
       --enable-cassert enable assertion checks (for debugging)
      --- and the one this task uses
      exit 0
      checks it got through 320
      config.status: linking src/backend/port/sysv_shmem.c to src/backend/port/pg_shmem.c
      config.status: linking src/include/port/linux.h to src/include/pg_config_os.h
      config.status: linking src/makefiles/Makefile.linux to src/Makefile.port
      --- the options read back
      PostgreSQL config.status 18.6
      configured by ./configure, generated by GNU Autoconf 2.69,
        with options "'--prefix=/home/learner/lab/bd-t1/inst' '--enable-debug' '--enable-cassert'"
      --- what configure wrote
      config.status                               1358 lines
      GNUmakefile                                  137 lines
      src/Makefile.global                         1139 lines
      src/Makefile.port                              8 lines
      src/include/pg_config.h                      824 lines
      src/include/pg_config_os.h                    22 lines
      src/backend/port/pg_shmem.c                  991 lines
      config.log                                  8072 lines
  - name: "the header and the makefile"
    run: cd /home/learner/lab/bd-t1 && test -s header.txt && cat header.txt
    expect: |
      === the header configure wrote
      lines 824
      defines 141
      undefs 107
      #define PG_VERSION_STR "PostgreSQL 18.6 on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 
      15.2.0-16ubuntu1) 15.2.0, 64-bit"
      --- what this machine has
      #define BLCKSZ 8192
      #define HAVE_LIBREADLINE 1
      #define HAVE_LIBZ 1
      #define PG_VERSION_NUM 180006
      #define RELSEG_SIZE 131072
      #define SIZEOF_VOID_P 8
      #define USE_ASSERT_CHECKING 1
      #define USE_ICU 1
      #define XLOG_BLCKSZ 8192
      --- and what it has not
      /* #undef ENABLE_GSS */
      /* #undef HAVE_LIBXSLT */
      /* #undef USE_LDAP */
      /* #undef USE_LZ4 */
      /* #undef USE_OPENSSL */
      /* #undef USE_PAM */
      /* #undef USE_SYSTEMD */
      /* #undef USE_ZSTD */
      #define CONFIGURE_ARGS " '--prefix=/home/learner/lab/bd-t1/inst' '--enable-debug' '--enable-cassert'"
      --- and the makefile beside it
      lines 1139
      VERSION = 18.6
      vpath_build = no
      enable_injection_points = no
      host_tuple = aarch64-unknown-linux-gnu
      prefix := /home/learner/lab/bd-t1/inst
      bindir := ${exec_prefix}/bin
      libdir := ${exec_prefix}/lib
      includedir := ${prefix}/include
      BISON = /usr/bin/bison
      FLEX = /usr/bin/flex
      CPPFLAGS =  -D_GNU_SOURCE 
      CC = gcc
      CFLAGS = -Wall -Wmissing-prototypes -Wpointer-arith -Wdeclaration-after-statement -Werror=vla -Wendif-labels 
      -Wmissing-format-attribute -Wimplicit-fallthrough=3 -Wcast-function-type -Wshadow=compatible-local -Wformat-security 
      -Wmissing-variable-declarations -fno-strict-aliasing -fwrapv -fexcess-precision=standard -Wno-format-truncation 
      -Wno-stringop-truncation -g -O2
      CFLAGS_SL = -fPIC
      --- and what is still not there
      src/include/pg_config.h                      present
      src/backend/parser/gram.c                    absent
      src/backend/parser/scan.c                    absent
      src/include/catalog/pg_proc_d.h              absent
      src/include/utils/errcodes.h                 absent
      src/include/utils/fmgroids.h                 absent
      src/backend/utils/fmgrtab.c                  absent
      src/include/parser/kwlist.h                  present
      src/backend/catalog/genbki.pl                present
```

```task
id: p-bd-make-and-make-install
title: "make, make install, and what the options cost"
folder: /home/learner/lab/bd-t2
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/bd-build
  mkdir -p $S /home/learner/lab/bd-t2
  cd $S
  if [ ! -s postgresql-18.6.tar.gz ]; then curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz; fi
  if [ ! -d postgresql-18.6 ]; then tar xf postgresql-18.6.tar.gz; fi
  cd postgresql-18.6
  if [ ! -f src/Makefile.global ]; then ./configure --prefix=$S/inst --enable-debug --enable-cassert > $S/conf.log 2>&1; fi
  if [ ! -x src/backend/postgres ]; then timeout 230 make -j4 > $S/prebuild.log 2>&1 || true; fi
goal: |
  The source tree is unpacked at `/home/learner/lab/bd-build/postgresql-18.6`, already
  configured with `--enable-debug` and `--enable-cassert`, and the prepare step has built as
  much of it as it had time for. Run the build to the end, install it into
  `/home/learner/lab/bd-build/inst`, and measure what the two options cost.
  
  Write four files in this folder.
  
  In `build.txt`: what `make -j4` exits with and its last two lines; the line counts of the
  seven files that were not in the tarball plus the grammar they came from; and the compile
  line for one file touched and rebuilt on its own.
  
  In `tree.txt`: how many object files the build left and how many megabytes they are, the
  shared object and static archive counts, the server binary's size, the five biggest
  objects; then how many contrib objects and built manual pages there are, and the three
  lines of `GNUmakefile.in` that explain it.
  
  In `install.txt`: what `make install` exits with, how many megabytes it installed and how
  many files landed in each of four directories; both `bin` listings compared in both
  directions; the `libecpg` and `libpgtypes` files and five headers; then both
  `pg_config --configure` answers and both `pg_config --version` answers.
  
  In `debug.txt`: for each of the two `postgres` binaries its size in bytes, what `file`
  says about it, how many debug sections it has and its two symbol counts; then the `Assert`
  definitions out of `src/include/c.h`, how many assertions the tree holds, and what the
  manual says about four of the configure options.
hints:
  - 'Send the build output to a log rather than to the terminal, because the order of lines from four parallel jobs is not reproducible, and the last two lines are the same whether it had work to do or not.'
  - 'To see one compile line on its own, touch a single C file and ask make for just that object.'
  - 'The debug sections are the ones whose names begin with `.debug_`, and `readelf -S -W` lists them.'
  - 'The manual is SGML, so stripping everything between angle brackets turns a passage of it into readable text.'
solution: |
  cd /home/learner/lab/bd-t2
  W=/home/learner/lab/bd-t2
  S=/home/learner/lab/bd-build
  cd $S/postgresql-18.6
  echo "=== the build" > $W/build.txt
  make -j4 > $W/make.log 2>&1
  echo "exit $?" >> $W/build.txt
  tail -2 $W/make.log >> $W/build.txt
  echo "--- the files that were not in the tarball" >> $W/build.txt
  for F in src/include/pg_config.h src/backend/parser/gram.c src/backend/parser/scan.c src/include/catalog/pg_proc_d.h src/include/utils/errcodes.h src/include/utils/fmgroids.h src/backend/utils/fmgrtab.c; do printf "%-44s %7s lines\n" "$F" "$(wc -l < $F)" >> $W/build.txt; done
  printf "%-44s %7s lines\n" src/backend/parser/gram.y "$(wc -l < src/backend/parser/gram.y)" >> $W/build.txt
  echo "--- one file compiled again" >> $W/build.txt
  touch src/backend/utils/adt/misc.c
  make -C src/backend/utils/adt misc.o 2>&1 | sed -n 2p | fold -s -w 120 >> $W/build.txt
  echo "=== what the build left in the tree" > $W/tree.txt
  echo "object files $(find . -name '*.o' | grep -c '')" >> $W/tree.txt
  find . -name '*.o' -printf '%s\n' | awk '{s+=$1} END {printf "%d MB of object files\n", s/1048576}' >> $W/tree.txt
  echo "shared objects $(find . -name '*.so' | grep -c '')" >> $W/tree.txt
  echo "static archives $(find . -name '*.a' | grep -c '')" >> $W/tree.txt
  ls -l src/backend/postgres | awk '{print $5, $9}' >> $W/tree.txt
  echo "--- the five biggest objects" >> $W/tree.txt
  find . -name '*.o' -printf '%s %p\n' | sort -rn | head -5 | awk '{printf "%7.1f MB  %s\n", $1/1048576, $2}' >> $W/tree.txt
  echo "--- and what it did not build" >> $W/tree.txt
  echo "contrib objects $(find contrib -name '*.o' | grep -c '')" >> $W/tree.txt
  echo "built manual pages $(find doc -name '*.html' | grep -c '')" >> $W/tree.txt
  sed -n 11p GNUmakefile.in >> $W/tree.txt
  sed -n 16p GNUmakefile.in >> $W/tree.txt
  sed -n 21p GNUmakefile.in >> $W/tree.txt
  echo "=== the install" > $W/install.txt
  make install > $W/install.log 2>&1
  echo "exit $?" >> $W/install.txt
  cd $S/inst
  echo "megabytes $(du -sm . | cut -f1)" >> $W/install.txt
  for D in bin lib include share; do printf "%-9s %5s files\n" "$D" "$(find $D -type f | grep -c '')" >> $W/install.txt; done
  echo "--- the programs, against the packaged ones" >> $W/install.txt
  ls $S/inst/bin > $W/ours.txt
  ls /usr/lib/postgresql/18/bin > $W/theirs.txt
  printf "ours %s\ntheirs %s\n" "$(grep -c '' $W/ours.txt)" "$(grep -c '' $W/theirs.txt)" >> $W/install.txt
  echo "only in ours: $(comm -23 $W/ours.txt $W/theirs.txt | tr '\n' ' ')" >> $W/install.txt
  echo "only in theirs: $(comm -13 $W/ours.txt $W/theirs.txt | tr '\n' ' ')" >> $W/install.txt
  echo "--- the libraries and the headers" >> $W/install.txt
  echo "files under lib $(ls lib | grep -c '')" >> $W/install.txt
  ls lib | grep -E '^libecpg|^libpgtypes' | tr '\n' ' ' >> $W/install.txt
  echo "" >> $W/install.txt
  for H in sqlca.h ecpglib.h ecpgtype.h pgtypes_numeric.h pgtypes_date.h; do printf "%-20s %s\n" "$H" "$(if [ -f include/$H ]; then echo present; else echo absent; fi)" >> $W/install.txt; done
  echo "--- the two pg_configs" >> $W/install.txt
  $S/inst/bin/pg_config --configure >> $W/install.txt
  printf "the packaged one used %s words, %s of them --with\n" "$(pg_config --configure | wc -w)" "$(pg_config --configure | tr ' ' '\n' | grep -c '^.--with')" >> $W/install.txt
  $S/inst/bin/pg_config --version >> $W/install.txt
  pg_config --version >> $W/install.txt
  echo "=== what the debug build is carrying" > $W/debug.txt
  for B in $S/inst/bin/postgres /usr/lib/postgresql/18/bin/postgres; do printf "%s\n  %9s bytes\n" "$B" "$(stat -c %s $B)" >> $W/debug.txt; file -b $B | sed 's/BuildID\[sha1\]=[0-9a-f]*/BuildID[sha1]=HASH/' | fold -s -w 96 | sed 's/^/  /' >> $W/debug.txt; printf "  debug sections: %s\n" "$(readelf -S -W $B | grep -c '\.debug_')" >> $W/debug.txt; printf "  symbols %s, dynamic symbols %s\n" "$(nm -a $B 2>/dev/null | grep -c '')" "$(nm -D $B 2>/dev/null | grep -c '')" >> $W/debug.txt; done
  cd $S/postgresql-18.6
  echo "--- what an assertion is" >> $W/debug.txt
  grep -n -B3 -A6 'define Assert(condition)' src/include/c.h | expand -t 4 | cut -c1-84 >> $W/debug.txt
  echo "--- and how many there are" >> $W/debug.txt
  printf "assert calls in the backend %s\nassert calls under src       %s\nbackend files with one       %s\n" "$(grep -r --include='*.c' 'Assert(' src/backend | grep -c '')" "$(grep -r --include='*.c' 'Assert(' src | grep -c '')" "$(grep -rl --include='*.c' 'Assert(' src/backend | grep -c '')" >> $W/debug.txt
  echo "--- what the manual says about the two options" >> $W/debug.txt
  sed -n 1561,1620p doc/src/sgml/installation.sgml | sed 's/<[^>]*>//g' | sed 's/^ *//' | grep -v '^$' | cut -c1-92 >> $W/debug.txt
  cd $W
  ls -1 build.txt tree.txt install.txt debug.txt
checks:
  - name: "the build"
    run: cd /home/learner/lab/bd-t2 && test -s build.txt && cat build.txt
    expect: |
      === the build
      exit 0
      make[2]: Leaving directory '/home/learner/lab/bd-build/postgresql-18.6/src/test/perl'
      make[1]: Leaving directory '/home/learner/lab/bd-build/postgresql-18.6/src'
      --- the files that were not in the tarball
      src/include/pg_config.h                          824 lines
      src/backend/parser/gram.c                      54771 lines
      src/backend/parser/scan.c                      11816 lines
      src/include/catalog/pg_proc_d.h                  108 lines
      src/include/utils/errcodes.h                     356 lines
      src/include/utils/fmgroids.h                    3430 lines
      src/backend/utils/fmgrtab.c                     9567 lines
      src/backend/parser/gram.y                      19728 lines
      --- one file compiled again
      gcc -Wall -Wmissing-prototypes -Wpointer-arith -Wdeclaration-after-statement -Werror=vla -Wendif-labels 
      -Wmissing-format-attribute -Wimplicit-fallthrough=3 -Wcast-function-type -Wshadow=compatible-local -Wformat-security 
      -Wmissing-variable-declarations -fno-strict-aliasing -fwrapv -fexcess-precision=standard -Wno-format-truncation 
      -Wno-stringop-truncation -g -O2 -I. -I. -I../../../../src/include -D_GNU_SOURCE      -c -o misc.o misc.c
  - name: "what it left in the tree"
    run: cd /home/learner/lab/bd-t2 && test -s tree.txt && cat tree.txt
    expect: |
      === what the build left in the tree
      object files 1302
      154 MB of object files
      shared objects 33
      static archives 12
      53255944 src/backend/postgres
      --- the five biggest objects
          1.8 MB  ./src/backend/commands/tablecmds.o
          1.7 MB  ./src/backend/parser/gram.o
          1.5 MB  ./src/backend/nodes/outfuncs.o
          1.5 MB  ./src/bin/pg_dump/pg_dump.o
          1.4 MB  ./src/backend/nodes/readfuncs.o
      --- and what it did not build
      contrib objects 0
      built manual pages 0
      $(call recurse,all install,src config)
      $(call recurse,world,doc src config contrib,all)
      $(call recurse,world-bin,src config contrib,all)
  - name: "the install, against the packaged one"
    run: cd /home/learner/lab/bd-t2 && test -s install.txt && cat install.txt
    expect: |
      === the install
      exit 0
      megabytes 97
      bin          35 files
      lib          55 files
      include     915 files
      share       650 files
      --- the programs, against the packaged ones
      ours 35
      theirs 38
      only in ours: ecpg 
      only in theirs: oid2name pg_bsd_indent pgindent vacuumlo 
      --- the libraries and the headers
      files under lib 23
      libecpg.a libecpg.so libecpg.so.6 libecpg.so.6.18 libecpg_compat.a libecpg_compat.so libecpg_compat.so.3 libecpg_compat.so.3.18 libpgtypes.a libpgtypes.so libpgtypes.so.3 libpgtypes.so.3.18 
      sqlca.h              present
      ecpglib.h            present
      ecpgtype.h           present
      pgtypes_numeric.h    present
      pgtypes_date.h       present
      --- the two pg_configs
       '--prefix=/home/learner/lab/bd-build/inst' '--enable-debug' '--enable-cassert'
      the packaged one used 98 words, 23 of them --with
      PostgreSQL 18.6
      PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
  - name: "what debug and cassert cost"
    run: cd /home/learner/lab/bd-t2 && test -s debug.txt && cat debug.txt
    expect: |
      === what the debug build is carrying
      /home/learner/lab/bd-build/inst/bin/postgres
         53255944 bytes
        ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter 
        /lib/ld-linux-aarch64.so.1, BuildID[sha1]=HASH, for GNU/Linux 3.7.0, with debug_info, not 
        stripped
        debug sections: 8
        symbols 24024, dynamic symbols 11510
      /usr/lib/postgresql/18/bin/postgres
         11651376 bytes
        ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter 
        /lib/ld-linux-aarch64.so.1, BuildID[sha1]=HASH, for GNU/Linux 3.7.0, stripped
        debug sections: 0
        symbols 0, dynamic symbols 11758
      --- what an assertion is
      841- */
      842-#ifndef USE_ASSERT_CHECKING
      843-
      844:#define Assert(condition)   ((void)true)
      845-#define AssertMacro(condition)  ((void)true)
      846-
      847-#elif defined(FRONTEND)
      848-
      849-#include <assert.h>
      850-#define Assert(p) assert(p)
      --
      856- * Assert
      857- *      Generates a fatal exception if the given condition is false.
      858- */
      859:#define Assert(condition) \
      860-    do { \
      861-        if (!(condition)) \
      862-            ExceptionalCondition(#condition, __FILE__, __LINE__); \
      863-    } while (0)
      864-
      865-/*
      --- and how many there are
      assert calls in the backend 8799
      assert calls under src       9661
      backend files with one       600
      --- what the manual says about the two options
      --enable-debug
      Compiles all programs and libraries with debugging symbols.
      This means that you can run the programs in a debugger
      to analyze problems. This enlarges the size of the installed
      executables considerably, and on non-GCC compilers it usually
      also disables compiler optimization, causing slowdowns. However,
      having the symbols available is extremely helpful for dealing
      with any problems that might arise.  Currently, this option is
      recommended for production installations only if you use GCC.
      But you should always have it on if you are doing development work
      or running a beta version.
      --enable-cassert
      Enables assertion checks in the server, which test for
      many cannot happen conditions.  This is invaluable for
      code development purposes, but the tests can slow down the
      server significantly.
      Also, having the tests turned on won't necessarily enhance the
      stability of your server!  The assertion checks are not categorized
      for severity, and so what might be a relatively harmless bug will
      still lead to server restarts if it triggers an assertion
      failure.  This option is not recommended for production use, but
      you should have it on for development work or when running a beta
      version.
      --enable-tap-tests
      Enable tests using the Perl TAP tools.  This requires a Perl
      installation and the Perl module IPC::Run.
      See  for more information.
      --enable-depend
      Enables automatic dependency tracking.  With this option, the
      makefiles are set up so that all affected object files will
      be rebuilt when any header file is changed.  This is useful
      if you are doing development work, but is just wasted overhead
      if you intend only to compile once and install.  At present,
      this option only works with GCC.
```

```task
id: p-bd-running-your-own-build
title: "Running your own build"
folder: /home/learner/lab/bd-t3
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/bd-build
  mkdir -p $S /home/learner/lab/bd-t3
  cd $S
  if [ ! -s postgresql-18.6.tar.gz ]; then curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz; fi
  if [ ! -d postgresql-18.6 ]; then tar xf postgresql-18.6.tar.gz; fi
  cd postgresql-18.6
  if [ ! -f src/Makefile.global ]; then ./configure --prefix=$S/inst --enable-debug --enable-cassert > $S/conf.log 2>&1; fi
  if [ ! -x src/backend/postgres ]; then timeout 230 make -j4 > $S/prebuild.log 2>&1 || true; fi
  if [ -x src/backend/postgres ] && [ ! -x $S/inst/bin/postgres ]; then make install > $S/preinstall.log 2>&1; fi
goal: |
  The tree at `/home/learner/lab/bd-build/postgresql-18.6` is the one the previous task
  built and installed into `/home/learner/lab/bd-build/inst`. Begin by finishing whatever is
  left of it with one `make` and one `make install`, both quick here, then make a cluster of
  your own in this folder with that `initdb`, start that server beside the packaged one, and
  prove which build you are talking to.
  
  Write four files in this folder.
  
  In `run.txt`: what `initdb` exits with, how many lines it reported, its first two lines,
  how many steps it printed and its closing lines; then what starting it answers and what
  `pg_isready` answers.
  
  In `which.txt`: both `version()` strings; both `debug_assertions`; both `pg_settings`
  counts with the names only yours has and a count the other way; then both `ssl` and
  `ssl_library` readings.
  
  In `trace.txt`: what setting `backtrace_functions` to `int4div` and then dividing by zero
  prints, how many backtraces the log holds, and twelve frames of one with the absolute
  addresses masked.
  
  In `others.txt`: what a second configure in a directory of its own exits with, what it put
  there, what `vpath_build` says, what one `make` in it printed and how many objects exist
  there and in the tree; then the object counts around one `make clean` and the `clean` and
  `distclean` target lines of two makefiles; then the other server engine's three build
  settings and its version comment, whether three of its build tools are present, and the
  file based engine's source id, compile option count and three of those options.
hints:
  - 'Give the server a port of its own and a socket directory of its own, because the packaged socket directory is not writable by this account.'
  - 'Both lists of setting names have to be sorted before `comm` can compare them, which `order by name` already does.'
  - 'A `SET` takes a literal rather than an expression, so the function name goes in quotes exactly as written.'
  - 'A build directory outside the tree will find the objects an earlier in-tree build left, so count them in both places before believing the build did nothing.'
solution: |
  cd /home/learner/lab/bd-t3
  W=/home/learner/lab/bd-t3
  S=/home/learner/lab/bd-build
  cd $S/postgresql-18.6
  make -j4 > $W/make.log 2>&1
  make install > $W/install.log 2>&1
  cd $W
  echo "=== the server you built" > run.txt
  $S/inst/bin/initdb -D $W/data --no-sync -U learner > initdb.log 2>&1
  echo "exit $?" >> run.txt
  echo "lines of report $(grep -c '' initdb.log)" >> run.txt
  head -2 initdb.log >> run.txt
  echo "steps it printed $(grep -E '^(creating|selecting|initializing|syncing|performing)' initdb.log | grep -c '')" >> run.txt
  tail -4 initdb.log | grep . >> run.txt
  echo "--- started on its own port" >> run.txt
  $S/inst/bin/pg_ctl -D $W/data -l $W/server.log -o "-p 5489 -k $W" start | tail -1 >> run.txt
  $S/inst/bin/pg_isready -p 5489 -h $W >> run.txt
  echo "=== which build am I talking to" > which.txt
  $S/inst/bin/psql -p 5489 -h $W -d postgres -At -c "select version()" | fold -s -w 100 >> which.txt
  psql -At -c "select version()" | fold -s -w 100 >> which.txt
  echo "--- assertions" >> which.txt
  $S/inst/bin/psql -p 5489 -h $W -d postgres -At -c "show debug_assertions" >> which.txt
  psql -At -c "show debug_assertions" >> which.txt
  echo "--- settings each one offers" >> which.txt
  $S/inst/bin/psql -p 5489 -h $W -d postgres -At -c "select count(*) from pg_settings" >> which.txt
  psql -At -c "select count(*) from pg_settings" >> which.txt
  $S/inst/bin/psql -p 5489 -h $W -d postgres -At -c "select name from pg_settings order by name" > mine.txt
  psql -At -c "select name from pg_settings order by name" > packaged.txt
  echo "only mine: $(comm -23 mine.txt packaged.txt | tr '\n' ' ')" >> which.txt
  echo "only the packaged one's: $(comm -13 mine.txt packaged.txt | grep -c '')" >> which.txt
  echo "--- and one thing the default build left out" >> which.txt
  $S/inst/bin/psql -p 5489 -h $W -d postgres -At -c "show ssl" -c "show ssl_library" >> which.txt
  psql -At -c "show ssl" -c "show ssl_library" >> which.txt
  echo "=== a backtrace out of your own build" > trace.txt
  $S/inst/bin/psql -p 5489 -h $W -d postgres -At -c "set backtrace_functions = 'int4div'" -c "select 1/0" 2>&1 | head -2 >> trace.txt
  echo "backtraces logged $(grep -c BACKTRACE $W/server.log)" >> trace.txt
  grep -A12 BACKTRACE $W/server.log | sed -n 2,13p | sed 's/^[[:space:]]*//; s/\[0x[0-9a-f]*\]/[0xADDR]/' | cut -c1-96 >> trace.txt
  echo "=== a second build directory from the same tree" > others.txt
  mkdir -p $W/build2
  cd $W/build2
  $S/postgresql-18.6/configure --prefix=$W/inst2 --enable-debug --enable-cassert > out.log 2>&1
  echo "exit $?" >> $W/others.txt
  ls | tr '\n' ' ' >> $W/others.txt
  echo "" >> $W/others.txt
  grep '^vpath_build' src/Makefile.global >> $W/others.txt
  make -C src/common 2>&1 | sed -n 2p >> $W/others.txt
  echo "objects here $(find . -name '*.o' | grep -c '')" >> $W/others.txt
  echo "objects in the tree $(find $S/postgresql-18.6/src/common -name '*.o' | grep -c '')" >> $W/others.txt
  echo "--- and what clean takes away" >> $W/others.txt
  cd $S/postgresql-18.6
  echo "objects in src/common $(find src/common -name '*.o' | grep -c '')" >> $W/others.txt
  make -C src/common clean > /dev/null 2>&1
  echo "after clean $(find src/common -name '*.o' | grep -c '')" >> $W/others.txt
  make -C src/common > /dev/null 2>&1
  echo "after make $(find src/common -name '*.o' | grep -c '')" >> $W/others.txt
  grep -n -E '^(clean|distclean):' GNUmakefile.in src/Makefile >> $W/others.txt
  echo "--- how the other two engines answer the same question" >> $W/others.txt
  mysql learner -e "select @@version, @@version_compile_os, @@version_compile_machine" | expand -t 4 >> $W/others.txt
  mysql learner -e "select @@version_comment" >> $W/others.txt
  for C in cmake g++ mysql_config; do printf "%-14s %s\n" "$C" "$(command -v $C || echo MISSING)" >> $W/others.txt; done
  sqlite3 :memory: "select sqlite_source_id()" >> $W/others.txt
  echo "compile options $(sqlite3 :memory: 'pragma compile_options' | grep -c '')" >> $W/others.txt
  sqlite3 :memory: "pragma compile_options" | grep -E "THREADSAFE|MAX_VARIABLE|ENABLE_FTS5" >> $W/others.txt
  cd $W
  $S/inst/bin/pg_ctl -D $W/data -m fast stop | tail -1
  ls -1 run.txt which.txt trace.txt others.txt
checks:
  - name: "initdb and a server of your own"
    run: cd /home/learner/lab/bd-t3 && test -s run.txt && cat run.txt
    expect: |
      === the server you built
      exit 0
      lines of report 29
      The files belonging to this database system will be owned by user "learner".
      This user must also own the server process.
      steps it printed 8
      Success. You can now start the database server using:
          /home/learner/lab/bd-build/inst/bin/pg_ctl -D /home/learner/lab/bd-t3/data -l logfile start
      --- started on its own port
      server started
      /home/learner/lab/bd-t3:5489 - accepting connections
  - name: "which build am I talking to"
    run: cd /home/learner/lab/bd-t3 && test -s which.txt && cat which.txt
    expect: |
      === which build am I talking to
      PostgreSQL 18.6 on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 
      64-bit
      PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc 
      (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
      --- assertions
      on
      off
      --- settings each one offers
      402
      399
      only mine: debug_copy_parse_plan_trees debug_raw_expression_coverage_test debug_write_read_parse_plan_trees 
      only the packaged one's: 0
      --- and one thing the default build left out
      off
      
      on
      OpenSSL
  - name: "a backtrace out of your own build"
    run: cd /home/learner/lab/bd-t3 && test -s trace.txt && cat trace.txt
    expect: |
      === a backtrace out of your own build
      SET
      ERROR:  division by zero
      backtraces logged 1
      postgres: learner postgres [local] SELECT(int4div+0xd4) [0xADDR]
      postgres: learner postgres [local] SELECT(+0x323898) [0xADDR]
      postgres: learner postgres [local] SELECT(evaluate_expr+0x98) [0xADDR]
      postgres: learner postgres [local] SELECT(+0x441ab0) [0xADDR]
      postgres: learner postgres [local] SELECT(+0x442594) [0xADDR]
      postgres: learner postgres [local] SELECT(expression_tree_mutator_impl+0xb4) [0xADDR]
      postgres: learner postgres [local] SELECT(expression_tree_mutator_impl+0x814) [0xADDR]
      postgres: learner postgres [local] SELECT(eval_const_expressions+0x4c) [0xADDR]
      postgres: learner postgres [local] SELECT(+0x4229d0) [0xADDR]
      postgres: learner postgres [local] SELECT(subquery_planner+0x320) [0xADDR]
      postgres: learner postgres [local] SELECT(standard_planner+0xf0) [0xADDR]
      postgres: learner postgres [local] SELECT(planner+0x40) [0xADDR]
  - name: "a second build, clean, and the other engines"
    run: cd /home/learner/lab/bd-t3 && test -s others.txt && cat others.txt
    expect: |
      === a second build directory from the same tree
      exit 0
      GNUmakefile Makefile config config.log config.status contrib doc out.log src 
      vpath_build = yes
      make -C ../../src/backend generated-headers
      objects here 0
      objects in the tree 141
      --- and what clean takes away
      objects in src/common 141
      after clean 0
      after make 141
      GNUmakefile.in:49:clean:
      GNUmakefile.in:56:distclean:
      src/Makefile:62:clean:
      src/Makefile:68:distclean:
      --- how the other two engines answer the same question
      @@version   @@version_compile_os    @@version_compile_machine
      8.4.11-0ubuntu0.26.04.1 Linux   aarch64
      @@version_comment
      (Ubuntu)
      cmake          MISSING
      g++            MISSING
      mysql_config   MISSING
      2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1
      compile options 59
      ENABLE_FTS5
      MAX_VARIABLE_NUMBER=250000
      THREADSAFE=1
```
