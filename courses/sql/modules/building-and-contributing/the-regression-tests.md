---
id: the-regression-tests
title: "The regression tests"
objective: "Run the suite from the tree, read a failure diff, and say what a variant expected file is for."
objectives:
  - "Read the suite in the tree: the schedule, the other suites beside it, and the mechanism in C."
  - "Run the suite, then one test on its own, and add a test of your own."
  - "Read what a failure writes: the diff, the summary, and the directory it leaves behind."
  - "Say what a variant expected file is for, and run the suite against a server you already have."
---
The last lesson built the server. It never asked whether the server it built was correct.
That question has an answer in this tree, and the answer is bigger than the server: the
single largest directory in the whole of PostgreSQL is not the backend and not the manual,
it is `src/test`, and the last lesson measured it at sixteen hundred and forty files.

This lesson is about the part of it you will meet first and most often. The regression
suite is two hundred and thirty three SQL scripts, each with a file holding the output it
is supposed to produce, and a C program of two thousand six hundred and
seventy lines that runs them against a server and compares what came back with what was expected, textually, line by
line. That last word is the whole design, and everything surprising about the suite
follows from it. A test is a pair of files. A pass is two files being equal. A failure is a
diff.

Which means the suite has one property that no other kind of test framework has: any
difference at all is a failure, including a difference that is perfectly correct. A machine
whose locale sorts capital letters differently, a build with no OpenSSL, a query with no
`ORDER BY` whose rows came back in another order - each produces output that is right and
unequal. The project's answer to that is not to make the comparison cleverer. It is to
enumerate the legitimate differences in advance, as extra expected files, and the lesson
reads all thirty one of them.

## The lab

The tree from the last lesson, built and with assertions on. No cluster of our own yet -
`make check` makes one, runs the suite in it, and throws it away.

```console runnable
$ cd /home/learner/lab/rt-build && (test -d data && inst/bin/pg_ctl -D data -m fast stop > /dev/null 2>&1; true) && rm -rf data && cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && rm -rf results tmp_check log regression.diffs regression.out sql/labtest.sql expected/labtest_[0-9].out && rm -rf /home/learner/lab/rt-build/postgresql-18.6/src/test/isolation/output_iso && cd /home/learner/lab/rt-build/postgresql-18.6 && du -sm . | expand -t 8 && ls -l src/backend/postgres | awk "{print \$5, \$9}" && grep -E "^#define (PG_VERSION|USE_ASSERT_CHECKING) " src/include/pg_config.h
547     .
53255944 src/backend/postgres
#define PG_VERSION "18.6"
#define USE_ASSERT_CHECKING 1
```

Five hundred and forty seven megabytes of tree with its object files, a fifty three megabyte
server binary, release 18.6, and `USE_ASSERT_CHECKING` defined, which is `--enable-cassert`
arriving in the source. Every assertion in the backend is live in the server the suite is
about to run, which is exactly how you want to run a test suite and is why the build farm
does it.

## The suite, as files

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && ls | tr "\n" " " && echo && printf "sql %s  expected %s  data %s\n" "$(ls sql | grep -c "")" "$(ls expected | grep -c "")" "$(ls data | grep -c "")" && du -sm sql expected data | expand -t 8
GNUmakefile Makefile README data expected meson.build parallel_schedule pg_regress pg_regress.c pg_regress.h pg_regress.o pg_regress_main.c pg_regress_main.o regress.c regress.o regress.so regressplans.sh resultmap sql 
sql 233  expected 265  data 18
5       sql
11      expected
2       data
```

Nineteen entries, and the shape of them is the whole suite. `sql` holds two hundred and
thirty three input scripts and five megabytes. `expected` holds two hundred and sixty five
output files and eleven megabytes - more files than there are inputs, which is the first
thing to explain and the subject of a section of its own. `data` holds eighteen files that
are not tests at all but the data the tests load, two megabytes of it, which is where the
`tenk1` table and its ten thousand rows come from.

`pg_regress.c` and `pg_regress_main.c` compile to `pg_regress`, the driver. `regress.c`
compiles to `regress.so`, which is not the driver but a loadable module of C functions that
some tests call, because a few things can only be tested from C. `parallel_schedule` is the
order the tests run in. `resultmap` is two lines and gets a section of its own. And
`regressplans.sh` is a small script that runs the whole suite several times with different
planner settings forced off, which is how you check that a plan shape change did not break
an answer - and its own comment says what a difference between two of those runs means,
since it may be a bug in one plan type or may be a test whose result is not fully
determinate.

Five of the nineteen entries were not in the tarball: `pg_regress` itself, the three object
files, and `regress.so`. This tree is built, which is why they are here. A tree straight
out of the tarball has fourteen entries, and the first task at the end of the lesson reads
one.

## The schedule

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && printf "lines %s  test lines %s  test names %s  comments %s  blank %s\n" "$(grep -c "" parallel_schedule)" "$(grep -c "^test:" parallel_schedule)" "$(grep "^test:" parallel_schedule | sed "s/^test://" | wc -w)" "$(grep -c "^#" parallel_schedule)" "$(grep -c "^$" parallel_schedule)" && grep -n "^test:" parallel_schedule | head -3 | cut -c1-110 && grep -n "^test:" parallel_schedule | tail -2
lines 147  test lines 28  test names 231  comments 94  blank 25
12:test: test_setup
17:test: boolean char name varchar text int2 int4 int8 oid float4 float8 bit numeric txid uuid enum money rang
24:test: strings md5 numerology point lseg line box path polygon circle date time timetz timestamp timestamptz
143:test: fast_default
147:test: tablespace
```

One hundred and forty seven lines, of which ninety four are comments and twenty five are
blank, which leaves twenty eight that say anything. Those twenty eight lines name two
hundred and thirty one tests. The arithmetic is the design: a `test:` line naming several
tests is an instruction to run those tests concurrently, in one group, and a line naming
one test is an instruction to run it by itself.

So line 12 runs `test_setup` alone, because every other test depends on the tables it
creates. Line 17 runs twenty tests at once - the data type tests, which cannot interfere
with each other because each one works on its own table. And the last two lines run
`fast_default` and then `tablespace` alone, at the end, because a tablespace is a cluster
wide object and a test that creates one cannot share a server with anything.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && sed -n 1,11p parallel_schedule
# ----------
# src/test/regress/parallel_schedule
#
# Most test scripts can be run after running just test_setup and possibly
# create_index.  Exceptions to this rule are documented below.
#
# By convention, we put no more than twenty tests in any one parallel group;
# this limits the number of connections needed to run the tests.
# ----------

# required setup steps
```

The header says the rule out loud, and it is a rule about resources rather than about
correctness: no more than twenty tests in a group, because each test is a `psql`
connection and a group of fifty would need fifty backends at once. Twenty is the number,
and the `--max-concurrent-tests=20` that `make check` passes is the same number arriving
from the makefile.

## Every test, against the schedule

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && ls sql | sed "s/\.sql$//" | sort > /tmp/rt-all.txt && grep "^test:" parallel_schedule | sed "s/^test://" | tr " " "\n" | grep . | sort > /tmp/rt-sched.txt && printf "files %s  scheduled %s\n" "$(grep -c "" /tmp/rt-all.txt)" "$(grep -c "" /tmp/rt-sched.txt)" && printf "in the tree, not in the schedule: %s\n" "$(comm -23 /tmp/rt-all.txt /tmp/rt-sched.txt | tr "\n" " ")" && printf "in the schedule, no file:        %s\n" "$(comm -13 /tmp/rt-all.txt /tmp/rt-sched.txt | tr "\n" " ")"
files 233  scheduled 231
in the tree, not in the schedule: numeric_big reindex_catalog 
in the schedule, no file:        
```

Two hundred and thirty three scripts and two hundred and thirty one scheduled names, and
the two that are in the tree and not in the schedule are the interesting part.

Nothing is in the schedule without a file, which is worth checking rather than assuming:
a typo in that file would give you a test that is silently never run. But two files are in
the tree and not in the schedule, and both of them say why.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && grep -n -B1 "numeric_big" GNUmakefile | expand -t 8 && cd /home/learner/lab/rt-build/postgresql-18.6 && sed -n 482,492p doc/src/sgml/regress.sgml | sed "s/<[^>]*>//g" | grep -v "^[ ]*$"
118-bigtest: all
119:    $(pg_regress_installcheck) $(REGRESS_OPTS) --schedule=$(srcdir)/parallel_schedule --max-connections=1 numeric_big
--
121-bigcheck: all | temp-install
122:    $(pg_regress_check) $(REGRESS_OPTS) --schedule=$(srcdir)/parallel_schedule $(MAXCONNOPT) numeric_big
   Extra Tests
    The core regression test suite contains a few test files that are not
    run by default, because they might be platform-dependent or take a
    very long time to run.  You can run these or other extra test
    files by setting the variable EXTRA_TESTS.  For
    example, to run the numeric_big test:
make check EXTRA_TESTS=numeric_big
```

`numeric_big` is a test of arbitrary precision arithmetic with numbers thousands of digits
long, and the manual's own `Extra Tests` section explains the category: the suite contains
a few test files that are not run by default, because they might be platform-dependent or
take a very long time to run, and `EXTRA_TESTS` is how you ask for them. The regress
makefile has two targets whose entire purpose is to append this one name to the schedule -
`bigtest` for an installed server and `bigcheck` for a temporary instance - which is as
clear a statement as you could want that the test is wanted and is expensive.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && sed -n 1,18p sql/reindex_catalog.sql
--
-- Check that system tables can be reindexed.
--
-- Note that this test currently is not included in the default
-- schedules, as currently reindexing catalog tables can cause
-- deadlocks:
--
-- * The lock upgrade between the ShareLock acquired for the reindex
--   and RowExclusiveLock needed for pg_class/pg_index locks can
--   trigger deadlocks.
--
-- * The uniqueness checks performed when reindexing a unique/primary
--   key index possibly need to wait for the transaction of a
--   about-to-deleted row in pg_class to commit. That can cause
--   deadlocks because, in contrast to user tables, locks on catalog
--   tables are routinely released before commit - therefore the lock
--   held for reindexing doesn't guarantee that no running transaction
--   performed modifications in the table underlying the index.
```

And `reindex_catalog` says it in its own header comment, in more detail than the manual
would. It is not in the default schedules because reindexing catalog tables can cause
deadlocks, and then two bullet points of exactly how: the lock upgrade between the
`ShareLock` taken for the reindex and the `RowExclusiveLock` needed for `pg_class` and
`pg_index`, and the uniqueness check that may have to wait for a transaction that is about
to delete a `pg_class` row, which can deadlock because locks on catalog tables are
routinely released before commit rather than at it.

That is a test that documents a limitation of the server by being unable to run beside
anything else. Both tests are still runnable, and a later section runs both.

## The suites beside it

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test && ls | tr "\n" " " && echo && for D in authentication examples icu isolation kerberos ldap locale mb modules perl postmaster recovery regress ssl subscription; do printf "%-15s %5s files\n" "$D" "$(find $D -type f | grep -c "")"; done
Makefile README authentication examples icu isolation kerberos ldap locale mb meson.build modules perl postmaster recovery regress ssl subscription 
authentication     11 files
examples           10 files
icu                 5 files
isolation         276 files
kerberos            5 files
ldap                8 files
locale             56 files
mb                 20 files
modules           513 files
perl               12 files
postmaster          8 files
recovery           55 files
regress           533 files
ssl                99 files
subscription       40 files
```

Seventeen entries under `src/test`, and the regression suite is one of them. The file
counts are the map.

`modules` is the biggest at five hundred and thirteen files, and it is not a suite but a
collection of small extensions that exist only so that something can be tested from C:
`test_shm_mq` for the shared memory queue, `injection_points` for making a backend stop at
a named place, `worker_spi` for background workers. `isolation` is two hundred and seventy six files and
is the suite for concurrent behaviour, which the regression suite structurally cannot test
because its tests are each one session. `ssl` is ninety nine files, `locale` fifty six,
`recovery` fifty five, `subscription` forty.

Then the small ones, and their size is the point: `authentication` is eleven files,
`kerberos` five, `ldap` eight, `icu` five. Each is one way of proving who you are or one
external library, each needs a server configured in a particular way, and each is therefore
its own suite rather than a test in somebody else's.

## What the manual says about comparison

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6 && wc -l doc/src/sgml/regress.sgml && grep -c "<sect" doc/src/sgml/regress.sgml && sed -n 497,790p doc/src/sgml/regress.sgml | grep "<title>" | sed "s/.*<title>//; s|</title>.*||; s/<[^>]*>//g"
993 doc/src/sgml/regress.sgml
22
Test Evaluation
Error Message Differences
Locale Differences
Date and Time Differences
Floating-Point Differences
Row Ordering Differences
Insufficient Stack Depth
The random Test
Configuration Parameters
Variant Comparison Files
```

Nine hundred and ninety three lines, and ten section titles that between them are the whole
problem this lesson is about. Six of the ten are kinds of legitimate difference: error
messages, locale, date and time, floating point, row ordering, and stack depth. One is a
test that is deliberately allowed to fail occasionally - `random` - and one is the
mechanism, `Variant Comparison Files`.

Those titles are worth reading as a list of the things a textual comparison cannot
accommodate. A test run on a machine whose `LANG` sorts `A` after `a` produces different
output. A test that prints a float with seventeen digits produces different output on a
platform that rounds the last one differently. A test that selects without ordering is
allowed by SQL to return rows in any order. None of these is a bug, and the suite has to
pass on all of them.

## What `make check` actually is

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && (grep -n -A3 "^check:" GNUmakefile && grep -n -A3 "^check-tests:" GNUmakefile && grep -n -A3 "^installcheck:" GNUmakefile) | expand -t 8
97:check: all
98-     $(pg_regress_check) $(REGRESS_OPTS) --schedule=$(srcdir)/parallel_schedule $(MAXCONNOPT) $(EXTRA_TESTS)
99-
100-check-tests: all | temp-install
100:check-tests: all | temp-install
101-    $(pg_regress_check) $(REGRESS_OPTS) $(MAXCONNOPT) $(TESTS) $(EXTRA_TESTS)
102-
103-installcheck: all
103:installcheck: all
104-    $(pg_regress_installcheck) $(REGRESS_OPTS) --schedule=$(srcdir)/parallel_schedule --max-connections=1 $(EXTRA_TESTS)
105-
106-installcheck-parallel: all
```

Three targets, each one line of recipe, and the differences between them are the three ways
you will run the suite.

`check` depends on `all` and runs the driver with `--schedule=parallel_schedule`: the whole
suite, in order, in a cluster the driver makes. `check-tests` depends on `all` and on
`temp-install` and passes `$(TESTS)` instead of a schedule, which is how you run one test
or three by name. `installcheck` depends only on `all` and passes the schedule with
`--max-connections=1`, and the variable it calls is a different one.

The `| temp-install` on line 100 is an order-only prerequisite - the bar is make's syntax
for "this must have happened first, but do not rebuild me if it is newer than I am". It is
there on `check-tests` and not on `check` because `check`'s recipe contains the temp
install itself.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6 && grep -n -A9 "^pg_regress_check" src/Makefile.global | cut -c1-96
705:pg_regress_check = \
706-    echo "\# +++ regress check in $(subdir) +++" && \
707-    $(with_temp_install) \
708-    $(top_builddir)/src/test/regress/pg_regress \
709-    --temp-instance=./tmp_check \
710-    --inputdir=$(srcdir) \
711-    --bindir= \
712-    $(TEMP_CONF) \
713-    $(pg_regress_locale_flags) $(EXTRA_REGRESS_OPTS)
714-pg_regress_installcheck = \
```

Ten lines, and this is the recipe all three targets share. It echoes a banner, then expands
`$(with_temp_install)`, then runs `src/test/regress/pg_regress` with four fixed arguments.

`--temp-instance=./tmp_check` is the one that matters: it tells the driver to initialise a
cluster in that directory, start it, use it, and - if nothing failed - delete it.
`--inputdir=$(srcdir)` is where `sql` and `expected` are. `--bindir=` is empty on purpose,
and empty means "use `PATH`", which is how the temp install's binaries get used instead of
the system ones. `$(TEMP_CONF)` is where a suite that needs a non-default setting puts it.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6 && grep -n -A12 "^temp-install:" src/Makefile.global | expand -t 8 | cut -c1-96
434:temp-install: | submake-generated-headers
435-ifndef NO_TEMP_INSTALL
436-ifneq ($(abs_top_builddir),)
437-ifeq ($(MAKELEVEL),0)
438-    rm -rf '$(abs_top_builddir)'/tmp_install
439-    $(MKDIR_P) '$(abs_top_builddir)'/tmp_install/log
440-    $(MAKE) -C '$(top_builddir)' DESTDIR='$(abs_top_builddir)'/tmp_install install >'$(abs_t
441-    $(MAKE) -j1 $(if $(CHECKPREP_TOP),-C $(CHECKPREP_TOP),) checkprep >>'$(abs_top_builddir)
442-
443-    $(with_temp_install) initdb --auth trust --no-sync --no-instructions --lc-messages=C --n
444-endif
445-endif
446-endif
```

And here is `temp-install`, the rule that makes the previous line work, wrapped in three
conditionals. The first is the one to remember: `ifndef NO_TEMP_INSTALL`. Setting that
variable makes the entire rule expand to nothing. On this node a repeat run of one test
costs about two and a half seconds with the rule and about a third of a second without it,
so nearly all of that time is the reinstall and almost none of it is the test. The lesson
uses the variable from here on.

What the rule does is five steps. It removes `tmp_install` and recreates its `log`
directory. It runs `make install` with `DESTDIR` pointing at `tmp_install`, which gives a
complete installation of this build inside the build tree. It runs `checkprep`, which
installs the test modules the suite needs. And then the line that is easy to miss: it runs
`initdb` once, into `tmp_install/initdb-template`. That template is why the run you are
about to see says it is *copying* a template rather than initialising a cluster - `initdb`
runs once per build, and every test cluster afterwards is a directory copy, which is several
seconds saved per invocation.

## The run

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6 && make check > /home/learner/lab/rt-build/check.log 2>&1; echo "exit $?"; grep -c "" /home/learner/lab/rt-build/check.log
exit 0
290
```

Exit zero and two hundred and ninety lines. That is the whole suite: two hundred and
thirty one tests against a server this command built, initialised, started, used and
deleted.

```console runnable
$ cd /home/learner/lab/rt-build && sed -n "/+++ regress check/,/^ok 1 /p" check.log | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms\$/ nnn ms/"
echo "# +++ regress check in src/test/regress +++" && PATH="/home/learner/lab/rt-build/postgresql-18.6/tmp_install/home/learner/lab/rt-build/inst/bin:/home/learner/lab/rt-build/postgresql-18.6/src/test/regress:$PATH" LD_LIBRARY_PATH="/home/learner/lab/rt-build/postgresql-18.6/tmp_install/home/learner/lab/rt-build/inst/lib" INITDB_TEMPLATE='/home/learner/lab/rt-build/postgresql-18.6'/tmp_install/initdb-template  ../../../src/test/regress/pg_regress --temp-instance=./tmp_check --inputdir=. --bindir=     --dlpath=. --max-concurrent-tests=20  --schedule=./parallel_schedule  
# +++ regress check in src/test/regress +++
# initializing database system by copying initdb template
# using temp instance on port 65318 with PID NNNN
ok 1         - test_setup nnn ms
```

The first four lines are worth taking apart. The first is the command line itself, echoed
by make, and it shows what `$(with_temp_install)` expanded to: a `PATH` with
`tmp_install`'s `bin` first and the regress directory second, an `LD_LIBRARY_PATH` pointing
at `tmp_install`'s `lib`, and `INITDB_TEMPLATE` pointing at the template the previous
section described. That is the whole mechanism for making a build test itself rather than
the installed server.

Then the banner. Then `# initializing database system by copying initdb template`, which is
the template being used. Then `# using temp instance on port 65318 with PID NNNN` - and
that port is not a constant anybody chose. It is computed in `pg_regress.c` as
`0xC000 | (PG_VERSION_NUM & 0x3FFF)`: the top two bits set, and the version number in the
rest. For 18.6, `PG_VERSION_NUM` is 180006, and the arithmetic comes out at 65318. Two
different major versions therefore pick two different ports and can run their suites at the
same time, and two runs of the *same* version cannot - which is deliberate, because they
would also fight over `tmp_check`.

```console runnable
$ cd /home/learner/lab/rt-build && tail -3 check.log
1..231
# All 231 tests passed.
make[1]: Leaving directory '/home/learner/lab/rt-build/postgresql-18.6/src/test/regress'
```

And the last three lines: a TAP plan line saying how many tests there were, the summary,
and make leaving the directory. `1..231` and `# All 231 tests passed.` are the two lines a
script should read, and the exit status is the one a human should read.

```console runnable
$ cd /home/learner/lab/rt-build && printf "parallel groups %s  tests in a group %s  tests alone %s\n" "$(grep -c "parallel group" check.log)" "$(grep -c "^ok .* + " check.log)" "$(grep -c "^ok .* - " check.log)" && grep -oE "parallel group \([0-9]+ tests\)" check.log | grep -oE "[0-9]+" | paste -sd" " -
parallel groups 19  tests in a group 222  tests alone 9
20 20 16 6 7 5 16 20 20 2 19 8 2 17 9 18 13 2 2
```

Nineteen parallel groups, two hundred and twenty two tests that ran in a group, nine that
ran alone. Nineteen plus nine is twenty eight, which is the number of `test:` lines in the
schedule, and two hundred and twenty two plus nine is two hundred and thirty one, which is
the number of tests. The schedule's arithmetic, read back out of the output.

The group sizes are the second line: twenty, twenty, sixteen, six, seven, five, sixteen,
twenty, twenty, two, nineteen, eight, two, seventeen, nine, eighteen, thirteen, two, two.
Nothing exceeds twenty, which is the rule from the schedule's own header.

```console runnable
$ cd /home/learner/lab/rt-build && grep -E "^ok " check.log | sed -n 1,8p | sed -E "s/ +[0-9]+ ms$//" && echo "..." && grep -E "^ok " check.log | tail -3 | sed -E "s/ +[0-9]+ ms$//"
ok 1         - test_setup
ok 2         + boolean
ok 3         + char
ok 4         + name
ok 5         + varchar
ok 6         + text
ok 7         + int2
ok 8         + int4
...
ok 229       - event_trigger_login
ok 230       - fast_default
ok 231       - tablespace
```

And this is where the marker on each line earns its place. `ok 1 - test_setup` has a minus;
`ok 2 + boolean` has a plus. The plus means the test ran concurrently with others in a
parallel group, the minus means it ran on its own. Nine lines carry a minus, and
`test_setup` is the first of them because everything else needs its tables.

The last three are the tail of the schedule: `event_trigger_login`, `fast_default`,
`tablespace`, each alone.

```console runnable
$ cd /home/learner/lab/rt-build && grep -m1 "parallel group" check.log | sed "s/.*tests)://" | tr " " "\n" | grep . | sort | paste -sd" " -
bit boolean char enum float4 float8 int2 int4 int8 money name numeric oid pg_lsn rangetypes regproc text txid uuid varchar
```

The first group's twenty names, sorted - and they have to be sorted to be worth printing,
because the driver prints them in the order they finished, which is a different order every
run. These twenty are the data type tests: the three integer widths, two floats, the three
string types, `numeric`, `uuid`, `money`, `enum`, `bit`, `rangetypes`, `oid`, `pg_lsn`,
`txid`, `regproc`. Twenty tests, twenty connections, one group.

## What the run left behind

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && printf "results %s  expected %s\n" "$(ls results | grep -c "")" "$(ls expected | grep -c "")" && ls log | paste -sd" " - && printf "initdb.log %s bytes\n" "$(stat -c %s log/initdb.log)" && grep -c "ready to accept connections" log/postmaster.log && printf "tmp_check %s  regression.diffs %s\n" "$(if [ -d tmp_check ]; then echo present; else echo absent; fi)" "$(if [ -f regression.diffs ]; then echo present; else echo absent; fi)"
results 240  expected 265
initdb.log postmaster.log
initdb.log 0 bytes
1
tmp_check absent  regression.diffs absent
```

Two hundred and forty results against two hundred and sixty five expected files, and
neither number is the test count. Two hundred and thirty one of the results are the tests;
the other nine are files the tests wrote themselves - `copytest.csv`, `lotest.txt`,
`psql-output1`, `onek.data` and the like - because `results` doubles as the scratch
directory a test writes into. And `expected` is larger than both because it holds the
variants.

The `log` directory holds two files. `initdb.log` is zero bytes, because `initdb` did not
run - the template was copied. `postmaster.log` holds the test server's entire log, with
exactly one `ready to accept connections` in it, which is the one server that served all
two hundred and thirty one tests.

And `tmp_check` is gone, along with `regression.diffs`. That is the part worth understanding
rather than noticing.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && grep -n -B7 "rmtree(temp_instance, true)" pg_regress.c | sed -n 9,22p | expand -t 4 | cut -c1-86
--
2625-   /*
2626-    * If there were no errors, remove the temp instance immediately to
2627-    * conserve disk space.  (If there were errors, we leave the instance in
2628-    * place for possible manual investigation.)
2629-    */
2630-   if (temp_instance && fail_count == 0)
2631-   {
2632:       if (!rmtree(temp_instance, true))
```

Five lines of comment and one `if`, and they are the rule: the temporary instance is
removed immediately *if there were no errors*, and left in place if there were, for manual
investigation. So the state of your directory after a run tells you what happened before
you read a line of output. A `tmp_check` sitting there means something failed and the
cluster that failed it is still on disk, with its data directory and its log, and you can
start it by hand and look.

## One test, on its own

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6 && NO_TEMP_INSTALL=1 make check-tests TESTS=int4 > /home/learner/lab/rt-build/t1.log 2>&1; echo "exit $?"; sed -n "/+++ regress check/,\$p" /home/learner/lab/rt-build/t1.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms\$/ nnn ms/"
exit 2
# +++ regress check in src/test/regress +++
# initializing database system by copying initdb template
# using temp instance on port 65318 with PID NNNN
not ok 1     - int4 nnn ms
1..1
# 1 of 1 tests failed.
# The differences that caused some tests to fail can be viewed in the file "/home/learner/lab/rt-build/postgresql-18.6/src/test/regress/regression.diffs".
# A copy of the test summary that you see above is saved in the file "/home/learner/lab/rt-build/postgresql-18.6/src/test/regress/regression.out".
```

`TESTS=int4` with no schedule, and `NO_TEMP_INSTALL=1` because the temporary installation
from the last run is still there. Exit two, and `not ok 1 - int4`.

The exit status is worth separating from the result. `pg_regress` exits 0 when everything
passed, 1 when a test failed, and 2 when the tests could not be run - but what we see here
is make's exit status, and make reports 2 for any failed recipe. The driver's own verdict
is the `not ok` line and the `# 1 of 1 tests failed.` line.

Then two lines naming two files, `regression.diffs` and `regression.out`, which is where
the driver puts the detail. Those two paths are the answer to "the suite failed, now what".

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && sed -n 4,12p regression.diffs | cut -c1-80
@@ -4,47 +4,41 @@
 -- int4_tbl was already created and filled in test_setup.sql.
 -- Here we just try to insert bad values.
 INSERT INTO INT4_TBL(f1) VALUES ('34.5');
-ERROR:  invalid input syntax for type integer: "34.5"
+ERROR:  relation "int4_tbl" does not exist
 LINE 1: INSERT INTO INT4_TBL(f1) VALUES ('34.5');
-                                         ^
+                    ^
```

And the diff says what happened, in one line: the expected file says
`ERROR: invalid input syntax for type integer: "34.5"`, and the run produced
`ERROR: relation "int4_tbl" does not exist`.

`int4` does not create its table. `test_setup` does, and the schedule runs `test_setup`
first for exactly this reason. A test in this suite is not independent and is not meant to
be: the suite is a sequence, the first test builds the fixtures, and the comment at the top
of the expected file says so - `int4_tbl was already created and filled in test_setup.sql`.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6 && NO_TEMP_INSTALL=1 make check-tests TESTS="test_setup int4" > /home/learner/lab/rt-build/t2.log 2>&1; echo "exit $?"; sed -n "/+++ regress check/,\$p" /home/learner/lab/rt-build/t2.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms\$/ nnn ms/"
exit 0
# +++ regress check in src/test/regress +++
# initializing database system by copying initdb template
# using temp instance on port 65318 with PID NNNN
ok 1         - test_setup nnn ms
ok 2         - int4 nnn ms
1..2
# All 2 tests passed.
```

Two names instead of one, and both pass. This is the shape of the development loop: you
change something in `src/backend/utils/adt/int.c`, you run `make` in that directory, and
you run `NO_TEMP_INSTALL=1 make check-tests TESTS="test_setup int4"` - no reinstall, two
tests, a verdict in well under a second.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6 && NO_TEMP_INSTALL=1 make check-tests TESTS="test_setup numeric numeric_big" > /home/learner/lab/rt-build/t3.log 2>&1; echo "exit $?"; sed -n "/+++ regress check/,\$p" /home/learner/lab/rt-build/t3.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms\$/ nnn ms/"; wc -l src/test/regress/sql/numeric_big.sql src/test/regress/expected/numeric_big.out | tail -3
exit 0
# +++ regress check in src/test/regress +++
# initializing database system by copying initdb template
# using temp instance on port 65318 with PID NNNN
ok 1         - test_setup nnn ms
ok 2         - numeric nnn ms
ok 3         - numeric_big nnn ms
1..3
# All 3 tests passed.
  1366 src/test/regress/sql/numeric_big.sql
  2082 src/test/regress/expected/numeric_big.out
  3448 total
```

And the two tests that are in the tree and not in the schedule, run the same way. Both
pass. `numeric_big`'s input is one thousand three hundred and sixty six lines and its
expected output is two thousand and eighty two, which is the test that was left out of the
schedule for taking too long, run here in a few seconds because nothing else is competing
for the four cores.

So the two tests the schedule leaves out are one `TESTS=` away, which is the same thing
`make check EXTRA_TESTS=numeric_big` does from the other direction - and that is also the
mechanism for a test that is not in the suite at all.

## A test of your own

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && printf "%s\n" "-- a test of our own" "CREATE TABLE lab_t (a int, b text);" "INSERT INTO lab_t VALUES (1, 'one'), (2, 'two');" "SELECT a, b FROM lab_t ORDER BY a;" "SELECT count(*) FROM lab_t;" "DROP TABLE lab_t;" > sql/labtest.sql && cat sql/labtest.sql && rm -f expected/labtest.out && ls expected | grep -c "^labtest"
-- a test of our own
CREATE TABLE lab_t (a int, b text);
INSERT INTO lab_t VALUES (1, 'one'), (2, 'two');
SELECT a, b FROM lab_t ORDER BY a;
SELECT count(*) FROM lab_t;
DROP TABLE lab_t;
0
```

Six lines: a comment, a `CREATE TABLE`, an `INSERT` of two rows, two `SELECT`s and a
`DROP`. Written into `sql/`, with nothing in `expected/`.

That is deliberately the wrong way round, because the first thing to learn about adding a
test is what the suite does when the expected file is missing.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6 && NO_TEMP_INSTALL=1 make check-tests TESTS=labtest > /home/learner/lab/rt-build/t4.log 2>&1; echo "exit $?"; sed -n "/+++ regress check/,\$p" /home/learner/lab/rt-build/t4.log | grep -vE "^echo|^make" | sed -E "s|^diff: |diff: |; s/with PID [0-9]+/with PID NNNN/" | cut -c1-100
exit 2
# +++ regress check in src/test/regress +++
# initializing database system by copying initdb template
# using temp instance on port 65318 with PID NNNN
diff: /home/learner/lab/rt-build/postgresql-18.6/src/test/regress/expected/labtest.out: No such file
# diff command failed with status 512: diff  "/home/learner/lab/rt-build/postgresql-18.6/src/test/re
Bail out!make[1]: *** [GNUmakefile:101: check-tests] Error 2
```

Not a failure. `Bail out!`

The driver ran the test, got output, and then tried to diff it against a file that does not
exist. `diff` said `No such file`, the driver reported `diff command failed with status
512`, and then it bailed - which in TAP means the run was abandoned rather than failed.
There is no `not ok` line and no `1..1` plan, because a missing expected file is not a
test result, it is a broken test.

Worth knowing because the two look alike at a glance and mean different things. A `not ok`
means your code is wrong or your expected file is. A `Bail out!` means the suite could not
form an opinion.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && cat results/labtest.out
-- a test of our own
CREATE TABLE lab_t (a int, b text);
INSERT INTO lab_t VALUES (1, 'one'), (2, 'two');
SELECT a, b FROM lab_t ORDER BY a;
 a |  b  
---+-----
 1 | one
 2 | two
(2 rows)

SELECT count(*) FROM lab_t;
 count 
-------
     2
(1 row)

DROP TABLE lab_t;
```

But it did write what it got. `results/labtest.out` holds the full session: every statement
echoed, and under each `SELECT` the rows as `psql` renders them, with the column header,
the dashes, the rows and the `(2 rows)` count. That is what an expected file is - not a
description of the right answer but a transcript of a run somebody decided was right.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && cp results/labtest.out expected/labtest.out && cd /home/learner/lab/rt-build/postgresql-18.6 && NO_TEMP_INSTALL=1 make check-tests TESTS=labtest > /home/learner/lab/rt-build/t5.log 2>&1; echo "exit $?"; sed -n "/+++ regress check/,\$p" /home/learner/lab/rt-build/t5.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms\$/ nnn ms/"
exit 0
# +++ regress check in src/test/regress +++
# initializing database system by copying initdb template
# using temp instance on port 65318 with PID NNNN
ok 1         - labtest nnn ms
1..1
# All 1 tests passed.
```

Which is how you make one. Copy the results file over to `expected/`, run again, `ok 1 -
labtest`. The loop for a new test is: write the SQL, run it, read what came out, and if it
is right, that *is* the expected file.

The honesty of this is worth sitting with, because it cuts both ways. It means a test can be
added in two minutes. It also means that if you accept output you have not read, you have
pinned a bug in place and the suite will defend it.

## A failure, in full

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && sed -i "s/ 2 | two/ 2 | deux/" expected/labtest.out && cd /home/learner/lab/rt-build/postgresql-18.6 && NO_TEMP_INSTALL=1 make check-tests TESTS=labtest > /home/learner/lab/rt-build/t6.log 2>&1; echo "exit $?"; sed -n "/+++ regress check/,\$p" /home/learner/lab/rt-build/t6.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms\$/ nnn ms/" | cut -c1-96
exit 2
# +++ regress check in src/test/regress +++
# initializing database system by copying initdb template
# using temp instance on port 65318 with PID NNNN
not ok 1     - labtest nnn ms
1..1
# 1 of 1 tests failed.
# The differences that caused some tests to fail can be viewed in the file "/home/learner/lab/rt
# A copy of the test summary that you see above is saved in the file "/home/learner/lab/rt-build
```

One word of the expected file changed - `two` to `deux` - and the run fails. Exit two,
`not ok 1 - labtest`, `# 1 of 1 tests failed.`, and the two file names.

This is the single most common thing you will see while working on this code, so it is
worth reading everything it produced rather than only the verdict.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && sed -E "s/\t[0-9]{4}-.*//" regression.diffs | sed "s|/home/learner/lab/rt-build/postgresql-18.6/src/test/regress/||g"
diff -U3 expected/labtest.out results/labtest.out
--- expected/labtest.out
+++ results/labtest.out
@@ -5,7 +5,7 @@
  a |  b  
 ---+-----
  1 | one
- 2 | deux
+ 2 | two
 (2 rows)
 
 SELECT count(*) FROM lab_t;
```

`regression.diffs` is the first file, and its first line is not part of the diff: it is the
diff *command*, written by the driver, naming the options it used and the two files it
compared. Then a unified diff with three lines of context either side, one `-` line for the
expected text and one `+` line for what the run produced.

Note which way round those are. The expected file is the `-` side and your results are the
`+` side, which is the opposite of what a patch usually means. Read it as "to get from what
I expected to what I got, change this".

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && cat regression.out | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms$/ nnn ms/" | sed "s|/home/learner/lab/rt-build/postgresql-18.6/src/test/regress/||g" | cut -c1-96
# initializing database system by copying initdb template
# using temp instance on port 65318 with PID NNNN
not ok 1     - labtest nnn ms
1..1
# 1 of 1 tests failed.
# The differences that caused some tests to fail can be viewed in the file "regression.diffs".
# A copy of the test summary that you see above is saved in the file "regression.out".
```

`regression.out` is the second file, and it is the summary again, byte for byte what was
printed on the terminal. It exists because a suite run under a build farm or a CI job may
have its terminal output interleaved with four other things, and a file is not interleaved.
Two artefacts, then: the diffs for a human, the summary for a log collector.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && printf "tmp_check %s\n" "$(if [ -d tmp_check ]; then echo present; else echo absent; fi)" && find tmp_check -maxdepth 2 | sed -n 1,6p && du -sm tmp_check | expand -t 8
tmp_check present
tmp_check
tmp_check/data
tmp_check/data/pg_hba.conf
tmp_check/data/pg_snapshots
tmp_check/data/pg_dynshmem
tmp_check/data/PG_VERSION
47      tmp_check
```

And the third artefact is the one nobody mentions: the cluster. `tmp_check` is present
now, forty seven megabytes, with a complete data directory in it. The failed run left it
exactly where the comment in `pg_regress.c` said it would, and you can start that server
by hand with `pg_ctl -D tmp_check/data` and look at the table the test created - or at
whatever is left of it.

Forty seven megabytes per failed run, and `make check` does not clean up before it starts,
which is worth knowing on a small disk.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && cd /home/learner/lab/rt-build/postgresql-18.6 && PG_REGRESS_DIFF_OPTS=-c NO_TEMP_INSTALL=1 make check-tests TESTS=labtest > /home/learner/lab/rt-build/t7.log 2>&1; echo "exit $?"; cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && sed -E "s/\t[0-9]{4}-.*//" regression.diffs | sed "s|/home/learner/lab/rt-build/postgresql-18.6/src/test/regress/||g" | head -12
exit 2
diff -c expected/labtest.out results/labtest.out
*** expected/labtest.out
--- results/labtest.out
***************
*** 5,11 ****
   a |  b  
  ---+-----
   1 | one
!  2 | deux
  (2 rows)
  
  SELECT count(*) FROM lab_t;
```

The diff format is not fixed either. `PG_REGRESS_DIFF_OPTS=-c` in the environment and the
same failure comes out as a context diff: `***` and `---` file markers, a `***************`
separator, a line range, and the differing line marked with `!` rather than appearing twice.

The default is `-U3`, and the variable is read straight into the string the driver passes
to `diff`, so anything `diff` accepts works - `-u8` for more context, `-y` for side by
side, `--ignore-all-space` when you are chasing whitespace. The first line of
`regression.diffs` always tells you which options produced the file you are reading.

## Two expected files, both correct

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && cp results/labtest.out expected/labtest_1.out && cd /home/learner/lab/rt-build/postgresql-18.6 && NO_TEMP_INSTALL=1 make check-tests TESTS=labtest > /home/learner/lab/rt-build/t8.log 2>&1; echo "exit $?"; sed -n "/+++ regress check/,\$p" /home/learner/lab/rt-build/t8.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms\$/ nnn ms/"; cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && diff expected/labtest.out expected/labtest_1.out | head -4
exit 0
# +++ regress check in src/test/regress +++
# initializing database system by copying initdb template
# using temp instance on port 65318 with PID NNNN
ok 1         - labtest nnn ms
1..1
# All 1 tests passed.
8c8
<  2 | deux
---
>  2 | two
```

Now the mechanism the whole lesson has been circling. Copy the real output to
`expected/labtest_1.out` and leave the broken `expected/labtest.out` in place. The run
passes.

`ok 1 - labtest`, and nothing in the output says a variant was used. The driver compared
against `labtest.out`, got a diff, then tried `labtest_1.out`, got no diff, and declared
the test passed. The diff of the two expected files is the single line that differs between
them.

That is what a variant comparison file is: a second answer that is also correct. Not a
fallback for a flaky test, and not a way of ignoring a difference - an enumerated
alternative, checked into the tree, that somebody decided is a legitimate output on some
machine.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && sed -i "s/ 1 | one/ 1 | un/" expected/labtest.out && sed -i "s/^     2$/     9/" expected/labtest_1.out && printf "plain diff against labtest.out   %s lines\nplain diff against labtest_1.out %s lines\n" "$(diff expected/labtest.out results/labtest.out | grep -c "")" "$(diff expected/labtest_1.out results/labtest.out | grep -c "")" && cd /home/learner/lab/rt-build/postgresql-18.6 && NO_TEMP_INSTALL=1 make check-tests TESTS=labtest > /home/learner/lab/rt-build/t9.log 2>&1; echo "exit $?"; cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && head -1 regression.diffs | sed "s|/home/learner/lab/rt-build/postgresql-18.6/src/test/regress/||g"
plain diff against labtest.out   6 lines
plain diff against labtest_1.out 4 lines
exit 2
diff -U3 expected/labtest_1.out results/labtest.out
```

And here is the rule when *several* are wrong, which is the part that is genuinely
non-obvious. Break both files, in different places, so that neither matches: the plain diff
against `labtest.out` is six lines and the diff against `labtest_1.out` is four.

The run fails, and the first line of `regression.diffs` names `labtest_1.out`. Not the
primary file, not the first one tried - the one whose diff was *shortest*.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && sed -n 1340,1342p pg_regress.c && sed -n 1365,1368p pg_regress.c | expand -t 4 && sed -n 1453,1459p pg_regress.c | expand -t 4 | cut -c1-86
static char *
get_alternative_expectfile(const char *expectfile, int i)
{
    *last_dot = '\0';
    snprintf(s, ssize, "%s_%d.%s", tmp, i, last_dot + 1);
    free(tmp);
    return s;
    /* There may be secondary comparison files that match better */
    best_line_count = file_line_count(diff);
    strcpy(best_expect_file, expectfile);

    for (i = 0; i <= 9; i++)
    {
        char       *alt_expectfile;
```

Which is in the source, and reads exactly as described. `get_alternative_expectfile` builds
the name: take the expected file's path, cut it at the last dot, and `snprintf` it back
together as `name_N.ext`. So the variants of `labtest.out` are `labtest_0.out` through
`labtest_9.out`, and that underscore-digit convention is not a naming style, it is this one
`snprintf`.

Then the loop. The driver diffs against the primary expected file first, records that
diff's line count as `best_line_count` and the file as `best_expect_file`, and then runs
`for (i = 0; i <= 9; i++)`. Ten variants, tried in order, zero to nine.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && sed -n 1482,1489p pg_regress.c | expand -t 4 | cut -c1-86 && sed -n 1524,1531p pg_regress.c | expand -t 4 | cut -c1-86
        l = file_line_count(diff);
        if (l < best_line_count)
        {
            /* This diff was a better match than the last one */
            best_line_count = l;
            strlcpy(best_expect_file, alt_expectfile, sizeof(best_expect_file));
        }
        free(alt_expectfile);
    /* Write diff header */
    difffile = fopen(difffilename, "a");
    if (difffile)
    {
        fprintf(difffile,
                "diff %s %s %s\n",
                pretty_diff_opts, best_expect_file, resultsfile);
        fclose(difffile);
```

For each one it counts the diff's lines, and `if (l < best_line_count)` it keeps that file
instead. The comment says it in the project's own words: *this diff was a better match than
the last one*.

So the failure you are shown is the closest of up to eleven comparisons, and the diff
header names which file it chose. That is a kindness rather than a rule - when four
expected files exist because four platforms disagree, the shortest diff is almost always
the one for your platform, and so the diff you read is about your actual problem rather
than about being on Linux.

One more thing hides in the same function: an exact match returns immediately. The loop
only runs its full course when nothing matched, which means the variant mechanism costs one
`diff` in the passing case and eleven in the failing one.

## The thirty one variants in the tree

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && rm -f expected/labtest_1.out && cp results/labtest.out expected/labtest.out && printf "sql %s  expected %s  difference %s\n" "$(ls sql | grep -vc "^labtest")" "$(ls expected | grep -vc "^labtest")" "$(( $(ls expected | grep -vc "^labtest") - $(ls sql | grep -vc "^labtest") ))" && printf "numbered variants %s\n" "$(ls expected | grep -cE "_[0-9]\.out$")" && ls expected | grep -E "_[0-9]\.out$" | paste -sd" " -
sql 233  expected 265  difference 32
numbered variants 31
char_1.out char_2.out collate.icu.utf8_1.out collate.linux.utf8_1.out collate.utf8_1.out collate.windows.win1252_1.out compression_1.out copyencoding_1.out encoding_1.out euc_kr_1.out infinite_recurse_1.out json_encoding_1.out json_encoding_2.out jsonpath_encoding_1.out jsonpath_encoding_2.out largeobject_1.out md5_1.out md5_2.out numa_1.out password_1.out password_2.out prepared_xacts_1.out select_having_1.out select_having_2.out select_implicit_1.out select_implicit_2.out unicode_1.out varchar_1.out varchar_2.out xml_1.out xmlmap_1.out
```

Back to the real suite, with our own test cleaned out of the counts. Two hundred and thirty
three inputs, two hundred and sixty five expected files, a difference of thirty two. Thirty
one of those are numbered variants, and the names are a tour of every reason a correct run
can differ from another correct run.

Four `collate.*` files and `unicode_1.out` and `encoding_1.out` and three `*_encoding_*`
files are locale and encoding. `md5_1.out` and `md5_2.out` and `password_1.out` and
`password_2.out` are cryptography policy. `char_1.out` and `varchar_1.out` and
`varchar_2.out` are collation again. `select_having_1.out` and `select_implicit_1.out` are
row ordering. `infinite_recurse_1.out` is stack depth, `largeobject_1.out` is a build
option, `numa_1.out` is a kernel feature, `xml_1.out` and `xmlmap_1.out` are whether the
build has libxml, `compression_1.out` is whether it has LZ4, `prepared_xacts_1.out` is a
non-default setting, and `copyencoding_1.out` is encoding once more.

Three of these are worth opening.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && diff expected/password.out expected/password_1.out | head -8 && echo "--- and the second one" && diff expected/password.out expected/password_2.out | sed -n 5,6p
17,19c17
< WARNING:  setting an MD5-encrypted password
< DETAIL:  MD5 password support is deprecated and will be removed in a future release of PostgreSQL.
< HINT:  Refer to the PostgreSQL documentation for details about migrating to another password type.
---
> ERROR:  password encryption failed: unsupported
22,24c20
< WARNING:  setting an MD5-encrypted password
--- and the second one
---
> ERROR:  password encryption failed: disabled for FIPS
```

`password_1.out` and `password_2.out` are the FIPS case. The primary expected file has the
server accepting an MD5 password with a deprecation warning, three lines of it. The first
variant has the same statement failing with `password encryption failed: unsupported`, and
the second with `password encryption failed: disabled for FIPS`.

Both of those are a correct PostgreSQL on a machine whose OpenSSL has been built or
configured to refuse MD5 entirely. There are two of them because two different OpenSSL
versions word the refusal differently. Nothing about the server is wrong in any of the
three cases, and no amount of making the comparison smarter would let one file cover them.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && diff expected/char.out expected/char_1.out | head -10
67d66
<  A
72c71
< (5 rows)
---
> (4 rows)
80d78
<  A
85c83
< (6 rows)
```

`char_1.out` is the collation case, and it is one of the cleanest examples of why this
suite needs variants at all. The diff is rows appearing and disappearing and the row count
changing from five to four: a character comparison that includes a row on one collation and
excludes it on another, because `'A'` relative to `'a'` is a collation decision.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && diff expected/select_having.out expected/select_having_1.out; echo "--- and _2"; diff expected/select_having.out expected/select_having_2.out; true
48d47
<  XXXX     |   0
49a49
>  XXXX     |   0
--- and _2
29d28
<  3 | BBBB    
30a30
>  3 | BBBB    
48d47
<  XXXX     |   0
49a49
>  XXXX     |   0
```

And `select_having_1.out` and `select_having_2.out` are the row ordering case, which is the
subtlest of the three because nothing is different at all. Look at the diff: line 48 is
deleted and line 49 is added, and the content of both is `XXXX | 0`. The same row, one
position later. The `_2` variant has a second instance of the same thing, `3 | BBBB` moved
by one line.

A `SELECT` with a `GROUP BY` and no `ORDER BY` is allowed by the standard to return rows in
any order, and this server will return them in whatever order the plan it chose happened to
produce. A different plan, a different number of parallel workers, a different amount of
`work_mem` - and the same correct query returns the same correct rows in a different
order. The project's answer
is these two files, and the manual's `Row Ordering Differences` section is about exactly
this.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && ls expected | grep -vE "_[0-9]\.out$" | grep -- "-" && cat resultmap && grep -n "host_platform = " pg_regress.c | expand -t 8 && grep -n "^host_tuple" ../../Makefile.global
float4-misrounded-input.out
float4:out:.*-.*-cygwin.*=float4-misrounded-input.out
float4:out:.*-.*-mingw.*=float4-misrounded-input.out
52:char    *host_platform = HOST_TUPLE;
564:host_tuple = aarch64-unknown-linux-gnu
```

And the last of the thirty two files is the one that is not numbered:
`float4-misrounded-input.out`, picked by a different mechanism altogether.

`resultmap` is two lines, and the format is `test:out:pattern=file`. The pattern is a
regular expression, and it is matched against the platform string - `host_platform` in
`pg_regress.c`, which is the macro `HOST_TUPLE`, which is `host_tuple` in
`Makefile.global`, which on this machine is `aarch64-unknown-linux-gnu` and is what
`configure` worked out when it ran.

So those two lines say: on Cygwin and on MinGW, use `float4-misrounded-input.out` for the
`float4` test instead of `float4.out`. Which is a different kind of statement from a
numbered variant. A numbered variant says "any of these outputs is acceptable, we will take
whichever matches". A `resultmap` line says "on this platform the answer is that one".
Platform-keyed rather than content-keyed, and that is why only two tests use it.

## The driver's own interface

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && ./pg_regress --help | sed -n 1,30p
PostgreSQL regression test driver

Usage:
  pg_regress [OPTION]... [EXTRA-TEST]...

Options:
      --bindir=BINPATH          use BINPATH for programs that are run;
                                if empty, use PATH from the environment
      --config-auth=DATADIR     update authentication settings for DATADIR
      --create-role=ROLE        create the specified role before testing
      --dbname=DB               use database DB (default "regression")
      --debug                   turn on debug mode in programs that are run
      --dlpath=DIR              look for dynamic libraries in DIR
      --encoding=ENCODING       use ENCODING as the encoding
      --expecteddir=DIR         take expected files from DIR (default ".")
  -h, --help                    show this help, then exit
      --inputdir=DIR            take input files from DIR (default ".")
      --launcher=CMD            use CMD as launcher of psql
      --load-extension=EXT      load the named extension before running the
                                tests; can appear multiple times
      --max-connections=N       maximum number of concurrent connections
                                (default is 0, meaning unlimited)
      --max-concurrent-tests=N  maximum number of concurrent tests in schedule
                                (default is 0, meaning unlimited)
      --outputdir=DIR           place output files in DIR (default ".")
      --schedule=FILE           use test ordering schedule from FILE
                                (can be used multiple times to concatenate)
      --temp-instance=DIR       create a temporary instance in DIR
      --use-existing            use an existing installation
  -V, --version                 output version information, then exit
```

Twenty two options, and the shape of the list says what the program is. There is no option
for a test's name, because tests are positional arguments. There is no option for an
expected file, because the name of the test decides it. `--inputdir` and `--expecteddir`
and `--outputdir` are the three directories, and they are separate because an out-of-tree
extension's tests live somewhere other than its expected files.

`--load-extension` is how a test gets an extension loaded before it runs, and may be given
several times. `--launcher=CMD` wraps every `psql` invocation, which is how the suite gets
run under a wrapper such as a memory checker. `--max-connections=N` caps concurrency regardless of what the schedule
says, and `--max-concurrent-tests=N` is the one `make check` sets to twenty.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && ./pg_regress --help | sed -n 31,48p

Options for "temp-instance" mode:
      --no-locale               use C locale
      --port=PORT               start postmaster on PORT
      --temp-config=FILE        append contents of FILE to temporary config

Options for using an existing installation:
      --host=HOST               use postmaster running on HOST
      --port=PORT               use postmaster running at PORT
      --user=USER               connect as USER

The exit status is 0 if all tests passed, 1 if some tests failed, and 2
if the tests could not be run for some reason.

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

Then the two blocks that are the real division in this program. `temp-instance` mode takes
`--no-locale`, `--port` and `--temp-config`: the driver is making the server, so it decides
its locale, its port and its configuration. Existing-installation mode takes `--host`,
`--port` and `--user`: the server is somebody else's and all the driver can do is connect.

And then the sentence to remember, in the program's own words: the exit status is 0 if all
tests passed, 1 if some tests failed, and 2 if the tests could not be run for some reason.
Three states, not two. A CI job that treats anything non-zero as "tests failed" will report
a failing test when what actually happened was that the server would not start.

## The isolation suite

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6 && make -C src/test/isolation check > /home/learner/lab/rt-build/iso.log 2>&1; echo "exit $?"; grep -E "^(1\.\.|# All|not ok)" /home/learner/lab/rt-build/iso.log; cd /home/learner/lab/rt-build/postgresql-18.6/src/test/isolation && printf "specs %s  expected %s  schedule lines %s\n" "$(ls specs | grep -c "")" "$(ls expected | grep -c "")" "$(grep -c "^test:" isolation_schedule)"
exit 0
1..122
# All 122 tests passed.
specs 124  expected 133  schedule lines 122
```

A different suite, one command, and it passes: one hundred and twenty two tests.

The counts underneath say what kind of thing it is. One hundred and twenty four spec files,
one hundred and thirty three expected files - nine more, which is the variant mechanism
again, in a suite that has the same textual comparison and the same problem. One hundred
and twenty two schedule lines for one hundred and twenty four specs, so this schedule is
one test per line: nothing here runs concurrently with anything else, because every test
here *is* a concurrency test and two of them sharing a server would interfere.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6/src/test/isolation && sed -n 1,22p specs/read-only-anomaly.spec | expand -t 4
# The example from the paper "A read-only transaction anomaly under snapshot
# isolation"[1].
#
# Here we use snapshot isolation (REPEATABLE READ), so that s3 sees a state of
# afairs that is not consistent with any serial ordering of s1 and s2.
#
# [1] http://www.cs.umb.edu/~poneil/ROAnom.pdf

setup
{
    CREATE TABLE bank_account (id TEXT PRIMARY KEY, balance DECIMAL NOT NULL);
    INSERT INTO bank_account (id, balance) VALUES ('X', 0), ('Y', 0);
}

teardown
{
    DROP TABLE bank_account;
}

session s1
setup       { BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ; }
step s1ry   { SELECT balance FROM bank_account WHERE id = 'Y'; }
```

And one spec shows why a separate suite exists. This is the read-only transaction anomaly
from the paper its own comment links, and the file has a structure the regression suite has no way to express:
a `setup` block, a `teardown` block, and then a `session` per concurrent connection, each
with its own setup and its own named `step`s.

Below what is shown here the file names three sessions and their steps, and its last line
is a `permutation` giving the exact interleaving to run -
`s2rx s2ry s1ry s1wy s1c s3r s2wx s2c s3c` - which is the anomaly reproduced step by step.
A spec with no `permutation` line has every permutation of its steps generated and run
instead, which is how a spec of nine steps becomes a few hundred tests of one file.

One session cannot write any of that, which is the whole reason `src/test/isolation` is a
suite of its own rather than four more scripts in `sql/`.

## Against a server you already have

```console runnable
$ cd /home/learner/lab/rt-build && cd /home/learner/lab/rt-build/postgresql-18.6 && make install > /home/learner/lab/rt-build/inst.log 2>&1 && echo "install exit $?" && /home/learner/lab/rt-build/inst/bin/initdb -D /home/learner/lab/rt-build/data --no-sync -U learner > /home/learner/lab/rt-build/initdb.log 2>&1 && echo "initdb exit $?" && /home/learner/lab/rt-build/inst/bin/pg_ctl -D /home/learner/lab/rt-build/data -l /home/learner/lab/rt-build/server.log -o "-p 5491 -k /home/learner/lab/rt-build" start | tail -1 && /home/learner/lab/rt-build/inst/bin/psql -p 5491 -h /home/learner/lab/rt-build -d postgres -At -c "select datname from pg_database order by 1" | paste -sd" " -
install exit 0
initdb exit 0
server started
postgres template0 template1
```

The other way to run the suite. Install the build into its prefix, make a cluster with its
`initdb`, start it on a port of its own with its socket in a directory this account can
write - the same four steps as the last lesson - and it comes up with the three databases
a new cluster has.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6 && PGPORT=5491 PGHOST=/home/learner/lab/rt-build make installcheck-tests TESTS="test_setup int4 numeric" > /home/learner/lab/rt-build/ic.log 2>&1; echo "exit $?"; sed -n "/+++ regress install-check/,\$p" /home/learner/lab/rt-build/ic.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms\$/ nnn ms/"
exit 0
# +++ regress install-check in src/test/regress +++
# using postmaster on /home/learner/lab/rt-build, port 5491
ok 1         - test_setup nnn ms
ok 2         - int4 nnn ms
ok 3         - numeric nnn ms
1..3
# All 3 tests passed.
```

And then `installcheck-tests` with `PGPORT` and `PGHOST` in the environment. Three tests,
all passing, and the header is the difference: `# using postmaster on
/home/learner/lab/rt-build, port 5491`. No temp instance, no initdb template, no
`tmp_check`. The suite ran against a server that was already there.

```console runnable
$ cd /home/learner/lab/rt-build && inst/bin/psql -p 5491 -h /home/learner/lab/rt-build -d postgres -At -c "select datname from pg_database order by 1" | tr "\n" " " && echo && inst/bin/psql -p 5491 -h /home/learner/lab/rt-build -d regression -At -c "select count(*) from pg_class where relnamespace = 'public'::regnamespace" && inst/bin/psql -p 5491 -h /home/learner/lab/rt-build -d regression -At -c "select relname from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r' order by 1" | paste -sd" " -
postgres regression template0 template1 
39
char_tbl emp float8_tbl ihighway int2_tbl int4_tbl int8_tbl num_data num_exp_add num_exp_div num_exp_ln num_exp_log10 num_exp_mul num_exp_power_10_ln num_exp_sqrt num_exp_sub num_input_test num_result num_typemod_test onek onek2 person point_tbl road shighway stud_emp student tenk1 tenk2 text_tbl varchar_tbl
```

Which is the thing to be careful about, and the evidence is right here. The cluster now has
a fourth database called `regression`, holding thirty nine relations in `public`, thirty one
of them ordinary tables - `onek`, `tenk1`, `tenk2`, `int4_tbl`, `num_exp_add` and the rest.
`installcheck` created that database, left it there, and will drop and recreate it next
time.

So `installcheck` is for testing an installation you built, on a cluster you do not mind
losing. The manual says it plainly and so does this output: a `regression` database appears,
and anything already in it goes. Point it at a production server and you have a production
server with a `regression` database in it and a suite's worth of statements in its log.

What it buys is the one thing `check` cannot give you: the suite running against the server
as installed, with the configuration file you actually use, through the socket you actually
use.

```console runnable
$ cd /home/learner/lab/rt-build/postgresql-18.6 && grep -n "check-world" GNUmakefile.in | head -2 && printf "makefiles with a check target %s\n" "$(grep -rln "^check:" --include=Makefile --include=GNUmakefile . | grep -c "")" && grep -rln "^check:" --include=Makefile --include=GNUmakefile . | sed "s|^\./||" | sort | sed -n 1,8p
71:$(call recurse,check-world,src/test src/pl src/interfaces contrib src/bin src/tools/pg_bsd_indent,check)
74:$(call recurse,installcheck-world,src/test src/pl src/interfaces contrib src/bin,installcheck)
makefiles with a check target 46
doc/src/sgml/Makefile
src/backend/storage/lmgr/Makefile
src/bin/initdb/Makefile
src/bin/pg_amcheck/Makefile
src/bin/pg_archivecleanup/Makefile
src/bin/pg_basebackup/Makefile
src/bin/pg_checksums/Makefile
src/bin/pg_combinebackup/Makefile
```

And above both of them sits `check-world`, which is one line of the top level makefile
recursing into six directories: `src/test`, `src/pl`, `src/interfaces`, `contrib`,
`src/bin` and the indent tool. That is every suite in the tree, and the reason it is one
line is that forty six makefiles in the tree define a `check` target of their own. Every
command line program has one, `src/backend/storage/lmgr` has one, and so does the manual's
makefile - which checks that the SGML is valid rather than that the server works.

So a full `make check-world` is forty six suites, and what people call "the tests" is one
of them.

## What the package ships

```console runnable
$ find /usr/lib/postgresql/18/lib/pgxs/src/test -type f | sort | sed "s|/usr/lib/postgresql/18/lib/pgxs/||" && /usr/lib/postgresql/18/lib/pgxs/src/test/regress/pg_regress --version && printf "expected files installed %s\n" "$(find /usr/lib/postgresql /usr/share/postgresql -name "*.out" | grep -c "")" && ls -l /usr/lib/postgresql/18/lib/regress.so | awk "{print \$5, \$9}"
src/test/isolation/isolationtester
src/test/isolation/pg_isolation_regress
src/test/perl/PostgreSQL/Test/AdjustDump.pm
src/test/perl/PostgreSQL/Test/AdjustUpgrade.pm
src/test/perl/PostgreSQL/Test/BackgroundPsql.pm
src/test/perl/PostgreSQL/Test/Cluster.pm
src/test/perl/PostgreSQL/Test/Kerberos.pm
src/test/perl/PostgreSQL/Test/RecursiveCopy.pm
src/test/perl/PostgreSQL/Test/SimpleTee.pm
src/test/perl/PostgreSQL/Test/Utils.pm
src/test/perl/PostgreSQL/Version.pm
src/test/regress/pg_regress
pg_regress (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
expected files installed 0
67704 /usr/lib/postgresql/18/lib/regress.so
```

Twelve files under `pgxs`, and reading them is the end of the lesson's argument.

Three are programs: `pg_regress`, `pg_isolation_regress`, `isolationtester`. Nine are Perl
modules, eight of them under `PostgreSQL/Test/` - `Cluster.pm`, `Utils.pm`,
`BackgroundPsql.pm`, `RecursiveCopy.pm`, `SimpleTee.pm`, `Kerberos.pm`, `AdjustDump.pm`,
`AdjustUpgrade.pm` - plus `PostgreSQL/Version.pm`. The packaged `pg_regress` reports
`18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)`, the same packager's string the last lesson found in
`version()`.

And then the number that explains all of it: the count of expected files installed anywhere
on this machine is zero. The harness is installed. The suite is not.

Which is not an accident and not an oversight. The harness under `pgxs` is there for
out-of-tree extensions: an extension's makefile includes `pgxs`, sets `REGRESS` to its own
test names, and `make installcheck` runs this `pg_regress` against a running server with
the extension's own `sql` and `expected` directories. `Cluster.pm` is there for the same
reason - it is what an extension's TAP tests use to start and stop a server. The server's
own two hundred and thirty three tests test the server, and nobody installing a package
needs them.

`regress.so` is installed too, sixty seven kilobytes of it, because a few of the suite's
tests call into it and `checkprep` has to be able to install it.

```console runnable
$ mkdir -p /home/learner/lab/rt-build/ext/sql /home/learner/lab/rt-build/ext/expected && cp /home/learner/lab/rt-build/postgresql-18.6/src/test/regress/sql/labtest.sql /home/learner/lab/rt-build/ext/sql/ && cp /home/learner/lab/rt-build/postgresql-18.6/src/test/regress/results/labtest.out /home/learner/lab/rt-build/ext/expected/ && cd /home/learner/lab/rt-build/ext && /usr/lib/postgresql/18/lib/pgxs/src/test/regress/pg_regress --inputdir=. --expecteddir=. --bindir=/usr/lib/postgresql/18/bin --host=/home/learner/lab/rt-build --port=5491 --dbname=labregress labtest > run.log 2>&1; echo "exit $?"; sed -E "s/ +[0-9]+ ms\$/ nnn ms/" run.log
exit 0
# using postmaster on /home/learner/lab/rt-build, port 5491
ok 1         - labtest nnn ms
1..1
# All 1 tests passed.
```

So the packaged harness runs our own test with no tree at all. A directory with `sql` and
`expected` in it, `--inputdir` and `--expecteddir` pointing at it, `--bindir` at the
packaged `bin`, and `--host` and `--port` at the server we started. `ok 1 - labtest`.

That is precisely the shape an extension's `make installcheck` takes, done by hand, and it
is the reason the twelve files are installed.

## How the other two engines answer the same question

```console runnable
$ for C in mysqlcheck mysqltest mysql_upgrade mysql-test-run.pl; do printf "%-20s %s\n" "$C" "$(command -v $C || echo MISSING)"; done && printf "files of the two server packages that mention a test %s\n" "$(dpkg -L mysql-server mysql-server-core 2>/dev/null | grep -i -c test)" && mysql learner -e "create table rt_t (a int primary key, b text); insert into rt_t values (1, 'one'), (2, 'two'); check table rt_t; drop table rt_t" | expand -t 4
mysqlcheck           /usr/bin/mysqlcheck
mysqltest            MISSING
mysql_upgrade        MISSING
mysql-test-run.pl    MISSING
files of the two server packages that mention a test 0
Table   Op  Msg_type    Msg_text
learner.rt_t    check   status  OK
```

MySQL ships `mysqlcheck`, which is a different kind of thing entirely - a client that tells
the server to check its own tables. `mysqltest`, `mysql_upgrade` and `mysql-test-run.pl`
are all absent, and no file of either installed server package mentions a test, which means
that engine's developer suite is a separate package nobody installed here. Its equivalent
of this lesson's subject exists and is large, and it is not on this machine.

What is here is `check table`, which answers `status OK` for a table we create and drop -
an integrity check on the data, not a test of the server's behaviour.

```console runnable
$ sqlite3 :memory: "create table t (a int); insert into t values (1), (2); pragma integrity_check; pragma quick_check; select count(*) from t" && printf "files of the two sqlite packages that mention a test %s\n" "$(dpkg -L sqlite3 libsqlite3-0 2>/dev/null | grep -i -c test)" && printf "compile options mentioning a test %s of %s\n" "$(sqlite3 :memory: 'pragma compile_options' | grep -i -c test)" "$(sqlite3 :memory: 'pragma compile_options' | grep -c "")"
ok
ok
2
files of the two sqlite packages that mention a test 0
compile options mentioning a test 0 of 59
```

SQLite answers the same way and more strongly: `pragma integrity_check` and
`pragma quick_check` both say `ok`. No test files shipped, and none of its fifty nine
compile options mentions a test.

Which is a fact about that project rather than a gap. SQLite's test suite is famous for
being larger than the library by two orders of magnitude and for having full branch
coverage, and almost all of it is in a separate repository that the shipped amalgamation
does not contain. You get the engine; you do not get its tests.

```console runnable
$ for C in pg_amcheck pg_checksums pg_verifybackup; do printf "%-18s %s\n" "$C" "$(command -v $C > /dev/null && echo present || echo MISSING)"; done && /usr/lib/postgresql/18/bin/pg_amcheck --version
pg_amcheck         present
pg_checksums       present
pg_verifybackup    present
pg_amcheck (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

And what PostgreSQL does install for an operator rather than a developer is these three.
`pg_amcheck` verifies that a table's heap and its B-tree indexes agree with each other.
`pg_checksums` verifies or enables data page checksums. `pg_verifybackup` checks a base
backup against the manifest `pg_basebackup` wrote.

That is the right distinction to leave this lesson with. The regression suite answers "does
this build of the server behave as the project intends" and is a developer's tool that
lives in the tree. These three answer "is the data on this disk intact" and are an
operator's tools that live in the package. Both are called checking, and they check
different things.

## Clearing up

```console runnable
$ cd /home/learner/lab/rt-build && inst/bin/pg_ctl -D /home/learner/lab/rt-build/data -m fast stop | tail -1 && cd /home/learner/lab/rt-build/postgresql-18.6/src/test/regress && rm -rf results tmp_check log regression.diffs regression.out sql/labtest.sql expected/labtest_[0-9].out expected/labtest.out && rm -rf /home/learner/lab/rt-build/data /home/learner/lab/rt-build/ext /home/learner/lab/rt-build/postgresql-18.6/src/test/isolation/output_iso && printf "left in the suite: %s\n" "$(ls | tr "\n" " ")" && pgrep -c -x postgres
server stopped
left in the suite: GNUmakefile Makefile README data expected meson.build parallel_schedule pg_regress pg_regress.c pg_regress.h pg_regress.o pg_regress_main.c pg_regress_main.o regress.c regress.o regress.so regressplans.sh resultmap sql 
9
```

The server stopped, our test and everything the runs wrote removed, the suite directory back
to the nineteen entries it started with, and the course cluster's nine processes untouched -
nothing in this lesson went near them. The tree stays for the next lesson, which uses the
same build for the other suite.

```quiz
id: q-rt-plus-and-minus
question: A full run printed two hundred and thirty one `ok` lines, two hundred and twenty two of them with a `+` after the number and nine with a `-`, and nineteen `# parallel group` lines above them. What does the marker on an `ok` line tell you?
options:
  - text: Whether that test ran concurrently with others in a parallel group, or alone
    correct: true
    explain: The schedule's twenty eight `test:` lines are nineteen lines naming several tests and nine naming one. A line with several names becomes a parallel group, and every test in it gets a `+`; a line with one name runs by itself and gets a `-`. Nineteen plus nine is twenty eight, and two hundred and twenty two plus nine is two hundred and thirty one.
  - text: Whether the test passed on the first expected file or on a variant
    why: A variant match is invisible in the summary line. The only place an alternative expected file shows up is the header of a diff, and only when nothing matched at all.
  - text: Whether the test is in the schedule or was named with `EXTRA_TESTS`
    why: An extra test is run after the schedule and still gets a marker. The nine `-` lines here are scheduled tests - `test_setup` is the first of them.
  - text: Whether the test changed the database or only read from it
    why: Nothing in the output says that. A test that creates tables and a test that only selects both print the same line.
```
```quiz
id: q-rt-int4-alone
question: Running `make check-tests TESTS=int4` failed, and the diff showed the expected file saying that the input syntax for type integer was invalid, where the run instead reported that relation "int4_tbl" does not exist. Why?
options:
  - text: The tests are ordered and depend on one another, and `int4` needs the tables that `test_setup` creates
    correct: true
    explain: The diff even includes the test file's own comment - `int4_tbl was already created and filled in test_setup.sql`. The suite is one sequence against one database, not a set of independent cases, so naming a subset means naming everything that subset relies on. `TESTS="test_setup int4"` passes.
  - text: The temporary instance was not created, so there was no server to run against
    why: There was a server - the output names the port it was listening on. The failure is a missing table, which only a running server can report.
  - text: The `int4` test needs a variant expected file that this platform does not have
    why: The difference is a missing relation, not a platform difference. No variant of `int4` exists, and none would help.
  - text: The `check-tests` target always fails for a single test and needs at least two
    why: A `TESTS=labtest` run on a self-contained test passes on its own. The count is not the problem - the dependency is.
```
```quiz
id: q-rt-no-expected
question: A new `sql/labtest.sql` was added with no expected file, and the run printed that diff could not find `expected/labtest.out`, then `# diff command failed with status 512`, then `Bail out!`. How should that be read?
options:
  - text: As the harness being unable to run the comparison at all, which is not the same as a test failing
    correct: true
    explain: pg_regress ran the test and wrote `results/labtest.out`, then had nothing to compare it against. It bails rather than reporting `not ok`, because a missing expected file is a broken test, not a wrong answer. The result file it left behind is what you copy into `expected/` to accept the output.
  - text: As a test failure, the same as any other `not ok` line
    why: No `not ok` line was printed and no diff was written. A failure gives you a count and a diffs file - this gives you neither.
  - text: As the test file itself being malformed, since pg_regress parses it before running
    why: pg_regress does not parse the SQL. It feeds the file to psql and compares the output, and the output here was produced correctly.
  - text: As a missing variant expected file, which the `_1` mechanism would have supplied
    why: The numbered variants are tried only when the main expected file exists and differs. With no main file there is nothing to vary from.
```
```quiz
id: q-rt-variant-purpose
question: The suite holds two hundred and thirty three `sql` files and two hundred and sixty five `expected` files. Thirty one of the extra thirty two are named with a `_1` or `_2` suffix, and three of them differ from their main file by an unsupported MD5 password, by one missing row, and by two rows in a different order. What are they for?
options:
  - text: Alternative correct answers for the same test, for differences a build or a locale legitimately produces
    correct: true
    explain: The suite compares output as text, so every legitimate difference has to be written down in advance. `password_1.out` is for an OpenSSL with no MD5 and `password_2.out` for one in FIPS mode, `char_1.out` is for a locale that sorts differently, and `select_having_1.out` and `_2.out` are for two other row orders. The manual devotes eight subsections to the kinds of difference that are not bugs.
  - text: Older copies of the expected output, kept so a test can be run against a previous release
    why: Nothing in the suite selects by version. All of them are tried against the current run, and any exact match passes.
  - text: The expected output for the test when it runs inside a parallel group rather than alone
    why: The group has no effect on a test's output. The variants here differ by crypto support, collation and sort order.
  - text: Fragments that pg_regress concatenates to build the full expected file
    why: Each one is a complete expected file. The code diffs the result against each in turn and stops at the first exact match.
```
```quiz
id: q-rt-best-match
question: With both `expected/labtest.out` and `expected/labtest_1.out` wrong - six lines of plain diff against one, four against the other - the reported diff's first line named `labtest_1.out`. What chose it?
options:
  - text: The shortest plain diff, measured in lines, because the code keeps the best match as it tries each file
    correct: true
    explain: The `results_differ` function diffs the result against the main expected file, then against `_0` through `_9`, returning at once on any exact match. When none matches it keeps `best_line_count` and `best_expect_file`, and only then runs the diff again with `-U3` to write the file you read. So the diff you are shown is against whichever expected file was closest, which is the most useful one to look at.
  - text: The highest numbered variant present, since later variants are more specific
    why: The numbers carry no priority. A `_1` that was further away than the main file would not have been reported.
  - text: The variant whose name matched the platform through `resultmap`
    why: The `resultmap` file holds two lines here, both for Windows toolchains, and this machine is `aarch64-unknown-linux-gnu`. Neither matched.
  - text: Alphabetical order among the files that differ
    why: Nothing sorts the candidates. The loop runs in numeric order and the winner is the one with the fewest differing lines.
```
```quiz
id: q-rt-temp-port
question: Every temporary instance in this lesson listened on port 65318, run after run, and the source says the port is "calculated from the version number". Why pick a port that way?
options:
  - text: So that two different major versions testing at once cannot collide, while the same version is deterministic
    correct: true
    explain: The line is `port = 0xC000 | (PG_VERSION_NUM & 0x3FFF)`, which for 180006 gives 65318. Every 18.x tree gets that port and an 17.x tree gets a different one, so two checkouts can run their suites side by side. On Unix the private socket directory already prevents interference - the comment says the derived port is there for systems without one.
  - text: So that a developer can connect to the test instance at a port they can memorise
    why: The instance is gone before you could connect - it is removed as soon as the run passes.
  - text: Because 65318 is the only port above the privileged range that initdb will accept
    why: initdb accepts any port. The number here comes from arithmetic on the version, not from a restriction.
  - text: To keep the suite from reaching a production server by accident
    why: That protection comes from the temporary instance and its own socket directory. The port would not stop a connection to a server that happened to be on it.
```
```quiz
id: q-rt-tmp-check-gone
question: After a green `make check` the `results` directory held two hundred and forty two files and `log` held two, but `tmp_check` was gone. After a failing run it was present, with a `data` directory inside it. What is that difference?
options:
  - text: Deliberate - the code removes the temporary instance when nothing failed, and leaves it for investigation when something did
    correct: true
    explain: The comment in `pg_regress.c` says it plainly - remove the temp instance immediately to conserve disk space if there were no errors, and leave it in place for possible manual investigation if there were. So a red run leaves you a cluster you can start and query, and a green run leaves a few hundred kilobytes of result files instead of a few hundred megabytes of data directory.
  - text: An accident of the parallel groups, which delete the instance when they finish in a particular order
    why: The groups do not touch the instance. The removal happens once, after the whole schedule, under one condition.
  - text: The failing run never created an instance, so there was nothing to remove
    why: It created one and reported the port it was on. The instance is what produced the wrong output.
  - text: Make cleans `tmp_check` on success as part of its own rules
    why: No makefile rule removes it. The removal is in pg_regress itself, which is why it depends on the failure count.
```
```quiz
id: q-rt-check-vs-installcheck
question: A `make check` run printed `# using temp instance on port 65318`, while `make installcheck-tests` printed `# using postmaster on /home/learner/lab/rt-t3, port 5492` and left a `regression` database behind holding thirty nine relations. What is the difference between the two targets?
options:
  - text: One builds a throwaway cluster of its own, the other runs against a server you already have
    correct: true
    explain: The `check` target installs the tree into `tmp_install`, initialises a cluster in `tmp_check`, starts it, runs the tests and throws it away. `installcheck` assumes an installed server is running and reachable through `PGHOST` and `PGPORT`, creates a `regression` database on it and leaves it there. The second tests the thing you actually installed - and is why you never point it at a server whose data matters.
  - text: One runs the parallel schedule and the other runs the tests serially
    why: Both run the same schedule, and the installcheck variant can run it in parallel too. The difference is which server the tests are sent to.
  - text: One compares against the expected files and the other only checks for errors
    why: The comparison is identical. Both call the same pg_regress with the same expected directory.
  - text: One needs the tree built and the other does not
    why: Both depend on `all`. The installcheck target still needs pg_regress itself, which is built from the tree.
```
```quiz
id: q-rt-packaged-harness
question: The installed packages ship `pg_regress`, `pg_isolation_regress`, `isolationtester` and nine Perl modules under `pgxs`, and zero expected files - `find` over the whole installation for a file ending in `.out` returns none. Who is that for?
options:
  - text: Extensions built out of tree, which get the harness and bring their own tests
    correct: true
    explain: An extension's makefile includes `pgxs`, sets `REGRESS` to its own test names, and `make installcheck` runs the packaged pg_regress against a running server with the extension's own `sql` and `expected` directories. That is exactly what the lesson did by hand - the packaged binary, this node's own `labtest.sql`, and its own expected file. The server's suite is in the tarball because it tests the server, and nobody installing a package needs it.
  - text: The distribution's own build, which runs the suite at package build time and leaves the harness behind
    why: It does run the suite at build time, but the harness under `pgxs` is installed on purpose, with the headers and the makefile an out-of-tree extension includes.
  - text: An administrator checking an installed server, which is what `make installcheck` is for
    why: An `installcheck` needs the suite's expected files, and none are installed. For an installed server the package gives you `pg_amcheck` instead.
  - text: Nothing in particular - it is a packaging accident, since the files are useless without the tests
    why: The Perl modules beside them include `PostgreSQL/Test/Cluster.pm`, which is what an extension's own TAP tests use. The set is deliberate.
```

## What to remember

- The regression suite is a pair of files per test: `sql/<name>.sql` and
  `expected/<name>.out`. A pass is the two being textually equal, which is why every
  legitimate platform difference has to be enumerated in advance.
- `parallel_schedule` has twenty eight `test:` lines naming two hundred and thirty one
  tests. A line with several names is one parallel group, capped at twenty - which the
  schedule's own header states and `--max-concurrent-tests=20` enforces; a line with one
  name runs alone. That is what the `+` and `-` in the output mean.
- `make check` builds a complete installation in `tmp_install`, initialises one
  `initdb-template`, then copies it to make the cluster in `tmp_check`, on port
  `0xC000 | (PG_VERSION_NUM & 0x3FFF)` - 65318 for 18.6.
- `NO_TEMP_INSTALL=1 make check-tests TESTS="test_setup int4"` is the development loop. The
  variable skips the temporary installation, which is about two seconds of every iteration
  on this node and nearly all of a one-test run, and `test_setup` is in the list because
  the tests share fixtures.
- A green run deletes `tmp_check`; a red run keeps it, with its data directory and its log,
  for you to start by hand. Forty seven megabytes per failure.
- A failure writes `regression.diffs` and `regression.out`. The first line of the diffs file
  is the `diff` command itself, the expected file is the `-` side, and
  `PG_REGRESS_DIFF_OPTS` chooses the format.
- A missing expected file gives `Bail out!` rather than `not ok`. The run was abandoned, not
  failed, and `results/<name>.out` still holds what the test produced - which is how you
  make the expected file in the first place.
- A variant expected file is `<name>_0.out` through `<name>_9.out`, built by one `snprintf`
  in `get_alternative_expectfile`. An exact match wins immediately; when nothing matches,
  the driver reports the file whose diff had the fewest lines.
- The thirty one variants in the tree are locale, encoding, FIPS, stack depth, build options
  and row ordering. `resultmap` is the other mechanism: a regular expression against
  `host_tuple` picking one expected file for one platform.
- `installcheck` runs the same tests against a server you already have, and creates a
  `regression` database on it. `check` is for the build; `installcheck` is for the
  installation; neither is for a server whose data matters.
- The packaged install ships the harness - `pg_regress`, `pg_isolation_regress`,
  `isolationtester` and nine Perl modules under `pgxs` - and zero expected files. That set
  is for out-of-tree extensions, not for testing the server you installed.

## Practical tasks

```task
id: p-rt-the-suite-in-the-tree
title: "The suite in the tree"
folder: /home/learner/lab/rt-t1
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/rt-build
  W=/home/learner/lab/rt-t1
  mkdir -p $S $W
  cd $S
  if [ ! -s postgresql-18.6.tar.gz ]; then curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz; fi
  cd $W
  rm -rf postgresql-18.6
  tar xf $S/postgresql-18.6.tar.gz
goal: |
  A source tree straight out of the tarball is already unpacked in this folder, at
  `postgresql-18.6`. Nothing here needs it configured or built, and that is the point - every
  count below is of the tarball as it arrives. Find out what the suite is, what the schedule
  does with it, what suites sit beside it, and how one C file decides whether a test passed.
  
  Write four files in this folder.
  
  In `suite.txt`: what the regress directory holds, the `sql`, `expected` and `data` counts
  with their megabytes; then the schedule's line, `test:` line, test name and comment
  counts, its first two `test:` lines and its last; then the files against the schedule, and
  the names in one and not the other, both ways.
  
  In `others.txt`: every entry under `src/test` and the file count of fourteen of them; then
  the manual chapter's line count, how many section tags it has, and the titles of the
  sections that describe a test's three parts.
  
  In `variants.txt`: the `sql` and `expected` counts and the difference, how many expected
  files are numbered variants and what they are, and the named ones; then `resultmap`, the
  two lines that say what the name on its left is matched against; then one diff apiece for
  the three reasons a variant exists.
  
  In `mech.txt`: the line counts of the three C files, the function that builds a variant's
  name and the line that formats it; the loop that tries the variants and the lines that
  keep the shortest diff; then the line that writes the diff's header, and what the program
  says its exit status means.
hints:
  - 'A schedule line that names several tests becomes one parallel group, so the test names are words rather than lines and `wc -w` counts them.'
  - 'Sorting both lists - the test names from the schedule and the base names of the sql files - lets `comm` say which names are in one and not the other.'
  - 'The platform pattern a resultmap line is matched against is substituted by configure, so read it from the makefile input rather than from a makefile this tree has not got yet.'
  - 'The three reasons a variant exists are visible in three diffs: one where the two files differ in an error message, one in a locale-dependent ordering, and one in the order of rows a query with no `ORDER BY` returned.'
solution: |
  cd /home/learner/lab/rt-t1
  W=/home/learner/lab/rt-t1
  S=/home/learner/lab/rt-t1
  R=$S/postgresql-18.6/src/test/regress
  cd $R
  echo "=== the suite in the tree" > $W/suite.txt
  ls | paste -sd" " - >> $W/suite.txt
  printf "sql %s  expected %s  data %s\n" "$(ls sql | grep -c '')" "$(ls expected | grep -c '')" "$(ls data | grep -c '')" >> $W/suite.txt
  du -sm sql expected data | expand -t 8 >> $W/suite.txt
  echo "--- the schedule" >> $W/suite.txt
  printf "lines %s  test lines %s  test names %s  comments %s\n" "$(grep -c '' parallel_schedule)" "$(grep -c '^test:' parallel_schedule)" "$(grep '^test:' parallel_schedule | sed 's/^test://' | wc -w)" "$(grep -c '^#' parallel_schedule)" >> $W/suite.txt
  grep -n "^test:" parallel_schedule | head -2 | cut -c1-110 >> $W/suite.txt
  grep -n "^test:" parallel_schedule | tail -1 >> $W/suite.txt
  echo "--- what is not in it" >> $W/suite.txt
  ls sql | sed "s/\.sql$//" | sort > $W/all.txt
  grep "^test:" parallel_schedule | sed "s/^test://" | tr " " "\n" | grep . | sort > $W/sched.txt
  printf "files %s  scheduled %s\n" "$(grep -c '' $W/all.txt)" "$(grep -c '' $W/sched.txt)" >> $W/suite.txt
  printf "in the tree, not in the schedule: %s\n" "$(comm -23 $W/all.txt $W/sched.txt | paste -sd' ' -)" >> $W/suite.txt
  printf "in the schedule, no file:         %s\n" "$(comm -13 $W/all.txt $W/sched.txt | paste -sd' ' -)" | sed -E "s/[[:space:]]+$//" >> $W/suite.txt
  echo "=== the other suites beside it" > $W/others.txt
  cd $S/postgresql-18.6/src/test
  ls | paste -sd" " - >> $W/others.txt
  for D in authentication examples icu isolation kerberos ldap locale mb modules perl postmaster recovery regress ssl subscription; do printf "%-15s %5s files\n" "$D" "$(find $D -type f | grep -c '')" >> $W/others.txt; done
  echo "--- the manual chapter" >> $W/others.txt
  cd $S/postgresql-18.6
  wc -l doc/src/sgml/regress.sgml >> $W/others.txt
  printf "sect tags %s\n" "$(grep -c '<sect' doc/src/sgml/regress.sgml)" >> $W/others.txt
  sed -n 497,790p doc/src/sgml/regress.sgml | grep "<title>" | sed "s/.*<title>//; s|</title>.*||; s/<[^>]*>//g" >> $W/others.txt
  echo "=== the variant expected files" > $W/variants.txt
  cd $R
  printf "sql %s  expected %s  difference %s\n" "$(ls sql | grep -c '')" "$(ls expected | grep -c '')" "$(( $(ls expected | grep -c '') - $(ls sql | grep -c '') ))" >> $W/variants.txt
  printf "numbered variants %s\n" "$(ls expected | grep -cE '_[0-9]\.out$')" >> $W/variants.txt
  ls expected | grep -E "_[0-9]\.out$" | paste -sd" " - >> $W/variants.txt
  printf "named variants: %s\n" "$(ls expected | grep -vE '_[0-9]\.out$' | grep -- '-' | paste -sd' ' -)" >> $W/variants.txt
  echo "--- resultmap" >> $W/variants.txt
  cat resultmap >> $W/variants.txt
  grep -n "host_platform = " pg_regress.c | expand -t 8 >> $W/variants.txt
  grep -n "host_tuple = " $S/postgresql-18.6/src/Makefile.global.in >> $W/variants.txt
  echo "--- three reasons a variant exists" >> $W/variants.txt
  diff expected/password.out expected/password_1.out | sed -n 1,6p >> $W/variants.txt
  diff expected/char.out expected/char_1.out | sed -n 1,4p >> $W/variants.txt
  diff expected/select_having.out expected/select_having_1.out >> $W/variants.txt
  echo "=== the mechanism in C" > $W/mech.txt
  wc -l pg_regress.c pg_regress_main.c regress.c | tail -4 >> $W/mech.txt
  sed -n 1340,1342p pg_regress.c >> $W/mech.txt
  sed -n 1365,1368p pg_regress.c | expand -t 4 >> $W/mech.txt
  sed -n 1453,1459p pg_regress.c | expand -t 4 | cut -c1-86 >> $W/mech.txt
  sed -n 1482,1489p pg_regress.c | expand -t 4 | cut -c1-86 >> $W/mech.txt
  sed -n 1524,1530p pg_regress.c | expand -t 4 | cut -c1-86 >> $W/mech.txt
  echo "--- and what it exits with" >> $W/mech.txt
  grep -n -A1 "The exit status is" pg_regress.c | expand -t 8 >> $W/mech.txt
  cd $W
  ls -1 suite.txt others.txt variants.txt mech.txt
checks:
  - name: "the suite and the schedule"
    run: cd /home/learner/lab/rt-t1 && test -s suite.txt && cat suite.txt
    expect: |
      === the suite in the tree
      GNUmakefile Makefile README data expected meson.build parallel_schedule pg_regress.c pg_regress.h pg_regress_main.c regress.c regressplans.sh resultmap sql
      sql 233  expected 265  data 18
      5       sql
      11      expected
      2       data
      --- the schedule
      lines 147  test lines 28  test names 231  comments 94
      12:test: test_setup
      17:test: boolean char name varchar text int2 int4 int8 oid float4 float8 bit numeric txid uuid enum money rang
      147:test: tablespace
      --- what is not in it
      files 233  scheduled 231
      in the tree, not in the schedule: numeric_big reindex_catalog
      in the schedule, no file:
  - name: "the other suites, and the manual"
    run: cd /home/learner/lab/rt-t1 && test -s others.txt && cat others.txt
    expect: |
      === the other suites beside it
      Makefile README authentication examples icu isolation kerberos ldap locale mb meson.build modules perl postmaster recovery regress ssl subscription
      authentication     11 files
      examples           10 files
      icu                 5 files
      isolation         267 files
      kerberos            5 files
      ldap                8 files
      locale             56 files
      mb                 20 files
      modules           513 files
      perl               12 files
      postmaster          8 files
      recovery           55 files
      regress           528 files
      ssl                99 files
      subscription       40 files
      --- the manual chapter
      993 doc/src/sgml/regress.sgml
      sect tags 22
      Test Evaluation
      Error Message Differences
      Locale Differences
      Date and Time Differences
      Floating-Point Differences
      Row Ordering Differences
      Insufficient Stack Depth
      The random Test
      Configuration Parameters
      Variant Comparison Files
  - name: "the variant expected files"
    run: cd /home/learner/lab/rt-t1 && test -s variants.txt && cat variants.txt
    expect: |
      === the variant expected files
      sql 233  expected 265  difference 32
      numbered variants 31
      char_1.out char_2.out collate.icu.utf8_1.out collate.linux.utf8_1.out collate.utf8_1.out collate.windows.win1252_1.out compression_1.out copyencoding_1.out encoding_1.out euc_kr_1.out infinite_recurse_1.out json_encoding_1.out json_encoding_2.out jsonpath_encoding_1.out jsonpath_encoding_2.out largeobject_1.out md5_1.out md5_2.out numa_1.out password_1.out password_2.out prepared_xacts_1.out select_having_1.out select_having_2.out select_implicit_1.out select_implicit_2.out unicode_1.out varchar_1.out varchar_2.out xml_1.out xmlmap_1.out
      named variants: float4-misrounded-input.out
      --- resultmap
      float4:out:.*-.*-cygwin.*=float4-misrounded-input.out
      float4:out:.*-.*-mingw.*=float4-misrounded-input.out
      52:char    *host_platform = HOST_TUPLE;
      564:host_tuple = @host@
      --- three reasons a variant exists
      17,19c17
      < WARNING:  setting an MD5-encrypted password
      < DETAIL:  MD5 password support is deprecated and will be removed in a future release of PostgreSQL.
      < HINT:  Refer to the PostgreSQL documentation for details about migrating to another password type.
      ---
      > ERROR:  password encryption failed: unsupported
      67d66
      <  A
      72c71
      < (5 rows)
      48d47
      <  XXXX     |   0
      49a49
      >  XXXX     |   0
  - name: "the mechanism in C"
    run: cd /home/learner/lab/rt-t1 && test -s mech.txt && cat mech.txt
    expect: |
      === the mechanism in C
        2670 pg_regress.c
         117 pg_regress_main.c
        1235 regress.c
        4022 total
      static char *
      get_alternative_expectfile(const char *expectfile, int i)
      {
          *last_dot = '\0';
          snprintf(s, ssize, "%s_%d.%s", tmp, i, last_dot + 1);
          free(tmp);
          return s;
          /* There may be secondary comparison files that match better */
          best_line_count = file_line_count(diff);
          strcpy(best_expect_file, expectfile);
      
          for (i = 0; i <= 9; i++)
          {
              char       *alt_expectfile;
              l = file_line_count(diff);
              if (l < best_line_count)
              {
                  /* This diff was a better match than the last one */
                  best_line_count = l;
                  strlcpy(best_expect_file, alt_expectfile, sizeof(best_expect_file));
              }
              free(alt_expectfile);
          /* Write diff header */
          difffile = fopen(difffilename, "a");
          if (difffile)
          {
              fprintf(difffile,
                      "diff %s %s %s\n",
                      pretty_diff_opts, best_expect_file, resultsfile);
      --- and what it exits with
      2061:   printf(_("The exit status is 0 if all tests passed, 1 if some tests failed, and 2\n"));
      2062-   printf(_("if the tests could not be run for some reason.\n"));
```

```task
id: p-rt-running-the-suite
title: "Running the suite, and a test of your own"
folder: /home/learner/lab/rt-t2
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/rt-build
  W=/home/learner/lab/rt-t2
  test -d $W/data && $S/inst/bin/pg_ctl -D $W/data -m fast stop > /dev/null 2>&1
  mkdir -p $S $W
  cd $S
  if [ ! -s postgresql-18.6.tar.gz ]; then curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz; fi
  if [ ! -d postgresql-18.6 ]; then tar xf postgresql-18.6.tar.gz; fi
  cd postgresql-18.6
  if [ ! -f src/Makefile.global ]; then ./configure --prefix=$S/inst --enable-debug --enable-cassert > $S/conf.log 2>&1; fi
  if [ ! -x src/backend/postgres ]; then timeout 230 make -j4 > $S/prebuild.log 2>&1 || true; fi
goal: |
  The tree at `/home/learner/lab/rt-build/postgresql-18.6` is configured with
  `--enable-debug` and `--enable-cassert`, and the prepare step has built as much of it as it
  had time for. Finish the build, run the whole suite, then run one test on its own, and
  finally add a test of your own and watch what the suite does with it.
  
  Write four files in this folder.
  
  In `build.txt`: what `make -j4` exits with and its last two lines; then the `check` and
  `check-tests` targets of the regress makefile, the recipe both of them call, and the
  temp-install rule it depends on.
  
  In `run.txt`: what `make check` exits with and how many lines it printed, its header down
  to the first `ok` line, its last three lines, how many parallel groups there were and how
  many tests ran in a group against how many ran alone, and the size of every group; then
  what the run left in the directory - the `results` and `expected` counts, what is in `log`,
  and whether `tmp_check` is still there.
  
  In `one.txt`: what one test on its own exits with, what it printed, and the first lines of
  the diff it wrote; then the same test with the one it depends on, and then the two tests
  that are in the tree and not in the schedule, with their line counts.
  
  In `own.txt`: a six line test of your own; then what the suite says about it with no
  expected file, what it wrote instead, and what it says once that output is accepted.
hints:
  - 'Send the build output to a log rather than to the terminal, and read its last two lines: they are the same whether make had work to do or not.'
  - 'A repeat run does not need the temporary installation built again, and the makefile has a variable that skips it - which is nearly all of the cost of a one-test run.'
  - 'A test that creates nothing cannot select from it, so a test that fails on its own may need the one test the suite always runs first.'
  - 'A test with no expected file does not fail a comparison - there is nothing to compare against - so read what the harness says rather than looking for a diff.'
solution: |
  cd /home/learner/lab/rt-t2
  W=/home/learner/lab/rt-t2
  S=/home/learner/lab/rt-build
  R=$S/postgresql-18.6/src/test/regress
  cd $R
  rm -rf results tmp_check log regression.diffs regression.out sql/labtest.sql expected/labtest.out expected/labtest_1.out
  cd $S/postgresql-18.6
  echo "=== the build" > $W/build.txt
  make -j4 > $W/make.log 2>&1
  echo "exit $?" >> $W/build.txt
  tail -2 $W/make.log >> $W/build.txt
  echo "--- what make check is" >> $W/build.txt
  grep -n -A2 "^check:" src/test/regress/GNUmakefile | expand -t 8 >> $W/build.txt
  grep -n -A2 "^check-tests:" src/test/regress/GNUmakefile | expand -t 8 >> $W/build.txt
  grep -n -A9 "^pg_regress_check" src/Makefile.global | cut -c1-96 >> $W/build.txt
  grep -n -A6 "^temp-install:" src/Makefile.global | expand -t 8 | cut -c1-96 >> $W/build.txt
  echo "=== the run" > $W/run.txt
  make check > $W/check.log 2>&1
  echo "exit $?" >> $W/run.txt
  printf "lines of output %s\n" "$(grep -c '' $W/check.log)" >> $W/run.txt
  sed -n "/+++ regress check/,/^ok 1 /p" $W/check.log | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms$/ nnn ms/" >> $W/run.txt
  tail -3 $W/check.log >> $W/run.txt
  printf "parallel groups %s  tests in a group %s  tests alone %s\n" "$(grep -c 'parallel group' $W/check.log)" "$(grep -c '^ok .* + ' $W/check.log)" "$(grep -c '^ok .* - ' $W/check.log)" >> $W/run.txt
  grep -oE "parallel group \([0-9]+ tests\)" $W/check.log | grep -oE "[0-9]+" | paste -sd" " - >> $W/run.txt
  echo "--- what the run left" >> $W/run.txt
  cd $R
  printf "results %s  expected %s\n" "$(ls results | grep -c '')" "$(ls expected | grep -c '')" >> $W/run.txt
  ls log | paste -sd" " - >> $W/run.txt
  printf "initdb.log %s bytes\n" "$(stat -c %s log/initdb.log)" >> $W/run.txt
  printf "ready lines in postmaster.log %s\n" "$(grep -c 'ready to accept connections' log/postmaster.log)" >> $W/run.txt
  printf "tmp_check %s\n" "$(if [ -d tmp_check ]; then echo present; else echo absent; fi)" >> $W/run.txt
  echo "=== one test on its own" > $W/one.txt
  cd $S/postgresql-18.6
  NO_TEMP_INSTALL=1 make check-tests TESTS=int4 > $W/one.log 2>&1
  echo "exit $?" >> $W/one.txt
  sed -n "/+++ regress check/,\$p" $W/one.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms$/ nnn ms/" | cut -c1-96 >> $W/one.txt
  sed -n 4,10p $R/regression.diffs | cut -c1-78 >> $W/one.txt
  echo "--- with what it needs" >> $W/one.txt
  NO_TEMP_INSTALL=1 make check-tests TESTS="test_setup int4" > $W/two.log 2>&1
  echo "exit $?" >> $W/one.txt
  sed -n "/+++ regress check/,\$p" $W/two.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms$/ nnn ms/" >> $W/one.txt
  echo "--- the two tests outside the schedule" >> $W/one.txt
  NO_TEMP_INSTALL=1 make check-tests TESTS="test_setup numeric numeric_big" > $W/three.log 2>&1
  echo "exit $?" >> $W/one.txt
  sed -n "/+++ regress check/,\$p" $W/three.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms$/ nnn ms/" >> $W/one.txt
  wc -l $R/sql/numeric_big.sql $R/expected/numeric_big.out | tail -3 | sed "s|$R/||" >> $W/one.txt
  echo "=== a test of your own" > $W/own.txt
  cd $R
  printf "%s\n" "-- a test of our own" "CREATE TABLE lab_t (a int, b text);" "INSERT INTO lab_t VALUES (1, 'one'), (2, 'two');" "SELECT a, b FROM lab_t ORDER BY a;" "SELECT count(*) FROM lab_t;" "DROP TABLE lab_t;" > sql/labtest.sql
  cat sql/labtest.sql >> $W/own.txt
  echo "--- with no expected file" >> $W/own.txt
  cd $S/postgresql-18.6
  NO_TEMP_INSTALL=1 make check-tests TESTS=labtest > $W/own1.log 2>&1
  echo "exit $?" >> $W/own.txt
  sed -n "/+++ regress check/,\$p" $W/own1.log | grep -vE "^echo|^make" | sed -E "s/with PID [0-9]+/with PID NNNN/" | cut -c1-96 >> $W/own.txt
  echo "--- what it wrote instead" >> $W/own.txt
  cat $R/results/labtest.out >> $W/own.txt
  echo "--- accepted" >> $W/own.txt
  cp $R/results/labtest.out $R/expected/labtest.out
  NO_TEMP_INSTALL=1 make check-tests TESTS=labtest > $W/own2.log 2>&1
  echo "exit $?" >> $W/own.txt
  sed -n "/+++ regress check/,\$p" $W/own2.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms$/ nnn ms/" >> $W/own.txt
  cd $W
  ls -1 build.txt run.txt one.txt own.txt
checks:
  - name: "the build, and what check is"
    run: cd /home/learner/lab/rt-t2 && test -s build.txt && cat build.txt
    expect: |
      === the build
      exit 0
      make[2]: Leaving directory '/home/learner/lab/rt-build/postgresql-18.6/src/test/perl'
      make[1]: Leaving directory '/home/learner/lab/rt-build/postgresql-18.6/src'
      --- what make check is
      97:check: all
      98-     $(pg_regress_check) $(REGRESS_OPTS) --schedule=$(srcdir)/parallel_schedule $(MAXCONNOPT) $(EXTRA_TESTS)
      99-
      100:check-tests: all | temp-install
      101-    $(pg_regress_check) $(REGRESS_OPTS) $(MAXCONNOPT) $(TESTS) $(EXTRA_TESTS)
      102-
      705:pg_regress_check = \
      706-    echo "\# +++ regress check in $(subdir) +++" && \
      707-    $(with_temp_install) \
      708-    $(top_builddir)/src/test/regress/pg_regress \
      709-    --temp-instance=./tmp_check \
      710-    --inputdir=$(srcdir) \
      711-    --bindir= \
      712-    $(TEMP_CONF) \
      713-    $(pg_regress_locale_flags) $(EXTRA_REGRESS_OPTS)
      714-pg_regress_installcheck = \
      434:temp-install: | submake-generated-headers
      435-ifndef NO_TEMP_INSTALL
      436-ifneq ($(abs_top_builddir),)
      437-ifeq ($(MAKELEVEL),0)
      438-    rm -rf '$(abs_top_builddir)'/tmp_install
      439-    $(MKDIR_P) '$(abs_top_builddir)'/tmp_install/log
      440-    $(MAKE) -C '$(top_builddir)' DESTDIR='$(abs_top_builddir)'/tmp_install install >'$(abs_t
  - name: "the run"
    run: cd /home/learner/lab/rt-t2 && test -s run.txt && cat run.txt
    expect: |
      === the run
      exit 0
      lines of output 290
      echo "# +++ regress check in src/test/regress +++" && PATH="/home/learner/lab/rt-build/postgresql-18.6/tmp_install/home/learner/lab/rt-build/inst/bin:/home/learner/lab/rt-build/postgresql-18.6/src/test/regress:$PATH" LD_LIBRARY_PATH="/home/learner/lab/rt-build/postgresql-18.6/tmp_install/home/learner/lab/rt-build/inst/lib" INITDB_TEMPLATE='/home/learner/lab/rt-build/postgresql-18.6'/tmp_install/initdb-template  ../../../src/test/regress/pg_regress --temp-instance=./tmp_check --inputdir=. --bindir=     --dlpath=. --max-concurrent-tests=20  --schedule=./parallel_schedule  
      # +++ regress check in src/test/regress +++
      # initializing database system by copying initdb template
      # using temp instance on port 65318 with PID NNNN
      ok 1         - test_setup nnn ms
      1..231
      # All 231 tests passed.
      make[1]: Leaving directory '/home/learner/lab/rt-build/postgresql-18.6/src/test/regress'
      parallel groups 19  tests in a group 222  tests alone 9
      20 20 16 6 7 5 16 20 20 2 19 8 2 17 9 18 13 2 2
      --- what the run left
      results 240  expected 265
      initdb.log postmaster.log
      initdb.log 0 bytes
      ready lines in postmaster.log 1
      tmp_check absent
  - name: "one test on its own"
    run: cd /home/learner/lab/rt-t2 && test -s one.txt && cat one.txt
    expect: |
      === one test on its own
      exit 2
      # +++ regress check in src/test/regress +++
      # initializing database system by copying initdb template
      # using temp instance on port 65318 with PID NNNN
      not ok 1     - int4 nnn ms
      1..1
      # 1 of 1 tests failed.
      # The differences that caused some tests to fail can be viewed in the file "/home/learner/lab/rt
      # A copy of the test summary that you see above is saved in the file "/home/learner/lab/rt-build
      @@ -4,47 +4,41 @@
       -- int4_tbl was already created and filled in test_setup.sql.
       -- Here we just try to insert bad values.
       INSERT INTO INT4_TBL(f1) VALUES ('34.5');
      -ERROR:  invalid input syntax for type integer: "34.5"
      +ERROR:  relation "int4_tbl" does not exist
       LINE 1: INSERT INTO INT4_TBL(f1) VALUES ('34.5');
      --- with what it needs
      exit 0
      # +++ regress check in src/test/regress +++
      # initializing database system by copying initdb template
      # using temp instance on port 65318 with PID NNNN
      ok 1         - test_setup nnn ms
      ok 2         - int4 nnn ms
      1..2
      # All 2 tests passed.
      --- the two tests outside the schedule
      exit 0
      # +++ regress check in src/test/regress +++
      # initializing database system by copying initdb template
      # using temp instance on port 65318 with PID NNNN
      ok 1         - test_setup nnn ms
      ok 2         - numeric nnn ms
      ok 3         - numeric_big nnn ms
      1..3
      # All 3 tests passed.
        1366 sql/numeric_big.sql
        2082 expected/numeric_big.out
        3448 total
  - name: "a test of your own"
    run: cd /home/learner/lab/rt-t2 && test -s own.txt && cat own.txt
    expect: |
      === a test of your own
      -- a test of our own
      CREATE TABLE lab_t (a int, b text);
      INSERT INTO lab_t VALUES (1, 'one'), (2, 'two');
      SELECT a, b FROM lab_t ORDER BY a;
      SELECT count(*) FROM lab_t;
      DROP TABLE lab_t;
      --- with no expected file
      exit 2
      # +++ regress check in src/test/regress +++
      # initializing database system by copying initdb template
      # using temp instance on port 65318 with PID NNNN
      diff: /home/learner/lab/rt-build/postgresql-18.6/src/test/regress/expected/labtest.out: No such 
      # diff command failed with status 512: diff  "/home/learner/lab/rt-build/postgresql-18.6/src/tes
      Bail out!make[1]: *** [GNUmakefile:101: check-tests] Error 2
      --- what it wrote instead
      -- a test of our own
      CREATE TABLE lab_t (a int, b text);
      INSERT INTO lab_t VALUES (1, 'one'), (2, 'two');
      SELECT a, b FROM lab_t ORDER BY a;
       a |  b  
      ---+-----
       1 | one
       2 | two
      (2 rows)
      
      SELECT count(*) FROM lab_t;
       count 
      -------
           2
      (1 row)
      
      DROP TABLE lab_t;
      --- accepted
      exit 0
      # +++ regress check in src/test/regress +++
      # initializing database system by copying initdb template
      # using temp instance on port 65318 with PID NNNN
      ok 1         - labtest nnn ms
      1..1
      # All 1 tests passed.
```

```task
id: p-rt-a-failure-and-a-variant
title: "A failure, a variant, and installcheck"
folder: /home/learner/lab/rt-t3
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/rt-build
  W=/home/learner/lab/rt-t3
  test -d $W/data && $S/inst/bin/pg_ctl -D $W/data -m fast stop > /dev/null 2>&1
  mkdir -p $S $W
  cd $S
  if [ ! -s postgresql-18.6.tar.gz ]; then curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz; fi
  if [ ! -d postgresql-18.6 ]; then tar xf postgresql-18.6.tar.gz; fi
  cd postgresql-18.6
  if [ ! -f src/Makefile.global ]; then ./configure --prefix=$S/inst --enable-debug --enable-cassert > $S/conf.log 2>&1; fi
  if [ ! -x src/backend/postgres ]; then timeout 230 make -j4 > $S/prebuild.log 2>&1 || true; fi
goal: |
  The tree at `/home/learner/lab/rt-build/postgresql-18.6` is the one the last task built,
  and the prepare step has built as much of it as it had time for. Begin by finishing it,
  installing it into `/home/learner/lab/rt-build/inst`, and seeding a test of your own with
  its own expected file. Then break that expected file on purpose and read everything the
  failure writes, add a variant beside it, and finally run the suite against a server you
  started yourself.
  
  Write four files in this folder.
  
  In `diff.txt`: what a run whose expected file is wrong exits with and what it printed; the
  diff it wrote, the summary it saved, and whether the run left its cluster behind; then the
  same failure in another diff format.
  
  In `variant.txt`: what the run says once a second expected file matches, and how the two
  differ; then, with both of them wrong, the line count of each plain diff and which of the
  two the harness reported.
  
  In `iso.txt`: what the isolation suite exits with and its three summary lines, its spec,
  expected and schedule counts, and the first lines of one spec; then every file of the test
  harness the packaged install ships, that `pg_regress`'s version, and how many expected
  files are installed anywhere.
  
  In `others.txt`: what `initdb` and the start exit with and the databases that server has;
  then what `installcheck-tests` with three test names exits with and printed, the databases
  afterwards, and how many relations the database it left holds; then the packaged
  `pg_regress` run against your own test in a directory of its own; then how the other two
  engines answer the same question, and which three checking programs this installation
  has.
hints:
  - 'A green run deletes the cluster it made; a red one keeps it, which is the whole point of keeping it.'
  - 'The diff format is not hardcoded - an environment variable the harness reads decides it, which is how you get a context diff out of the same failure.'
  - 'When several expected files are all wrong, the harness reports the one whose diff is shortest, so count the lines of each diff by hand before looking at which one it chose.'
  - 'An installcheck needs a running server, so give yours a port and a socket directory of its own and point the two environment variables the target reads at it.'
solution: |
  cd /home/learner/lab/rt-t3
  W=/home/learner/lab/rt-t3
  S=/home/learner/lab/rt-build
  R=$S/postgresql-18.6/src/test/regress
  test -d $W/data && $S/inst/bin/pg_ctl -D $W/data -m fast stop > /dev/null 2>&1
  rm -rf $W/data $W/ext
  cd $R
  rm -rf results tmp_check log regression.diffs regression.out sql/labtest.sql expected/labtest.out expected/labtest_1.out
  printf "%s\n" "-- a test of our own" "CREATE TABLE lab_t (a int, b text);" "INSERT INTO lab_t VALUES (1, 'one'), (2, 'two');" "SELECT a, b FROM lab_t ORDER BY a;" "SELECT count(*) FROM lab_t;" "DROP TABLE lab_t;" > sql/labtest.sql
  cd $S/postgresql-18.6
  make -j4 > $W/make.log 2>&1
  make install > $W/install.log 2>&1
  NO_TEMP_INSTALL=1 make check-tests TESTS=labtest > $W/seed.log 2>&1
  cp $R/results/labtest.out $R/expected/labtest.out
  echo "=== a test that fails" > $W/diff.txt
  cd $R
  sed -i "s/ 2 | two/ 2 | deux/" expected/labtest.out
  cd $S/postgresql-18.6
  NO_TEMP_INSTALL=1 make check-tests TESTS=labtest > $W/f1.log 2>&1
  echo "exit $?" >> $W/diff.txt
  sed -n "/+++ regress check/,\$p" $W/f1.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms$/ nnn ms/" | sed "s|$R/||g" >> $W/diff.txt
  echo "--- the diff it wrote" >> $W/diff.txt
  sed -E "s/\t[0-9]{4}-.*//" $R/regression.diffs | sed "s|$R/||g" >> $W/diff.txt
  echo "--- the summary it saved" >> $W/diff.txt
  sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms$/ nnn ms/" $R/regression.out | sed "s|$R/||g" | cut -c1-96 >> $W/diff.txt
  echo "--- what a failure leaves behind" >> $W/diff.txt
  printf "tmp_check %s\n" "$(if [ -d $R/tmp_check ]; then echo present; else echo absent; fi)" >> $W/diff.txt
  find $R/tmp_check -maxdepth 2 | sed "s|$R/||" | sed -n 1,5p >> $W/diff.txt
  echo "--- the same failure in another diff format" >> $W/diff.txt
  PG_REGRESS_DIFF_OPTS=-c NO_TEMP_INSTALL=1 make check-tests TESTS=labtest > $W/f2.log 2>&1
  echo "exit $?" >> $W/diff.txt
  sed -E "s/\t[0-9]{4}-.*//" $R/regression.diffs | sed "s|$R/||g" | sed -n 1,8p >> $W/diff.txt
  echo "=== a variant expected file" > $W/variant.txt
  cp $R/results/labtest.out $R/expected/labtest_1.out
  NO_TEMP_INSTALL=1 make check-tests TESTS=labtest > $W/v1.log 2>&1
  echo "exit $?" >> $W/variant.txt
  sed -n "/+++ regress check/,\$p" $W/v1.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/with PID [0-9]+/with PID NNNN/; s/ +[0-9]+ ms$/ nnn ms/" >> $W/variant.txt
  diff $R/expected/labtest.out $R/expected/labtest_1.out | sed -n 1,4p >> $W/variant.txt
  echo "--- both of them wrong" >> $W/variant.txt
  cd $R
  sed -i "s/ 1 | one/ 1 | un/" expected/labtest.out
  sed -i "s/^     2$/     9/" expected/labtest_1.out
  printf "plain diff against labtest.out   %s lines\n" "$(diff expected/labtest.out results/labtest.out | grep -c '')" >> $W/variant.txt
  printf "plain diff against labtest_1.out %s lines\n" "$(diff expected/labtest_1.out results/labtest.out | grep -c '')" >> $W/variant.txt
  cd $S/postgresql-18.6
  NO_TEMP_INSTALL=1 make check-tests TESTS=labtest > $W/v2.log 2>&1
  echo "exit $?" >> $W/variant.txt
  head -1 $R/regression.diffs | sed "s|$R/||g" >> $W/variant.txt
  echo "=== the isolation suite" > $W/iso.txt
  make -C src/test/isolation check > $W/iso.log 2>&1
  echo "exit $?" >> $W/iso.txt
  grep -E "^(1\.\.|# All|not ok)" $W/iso.log >> $W/iso.txt
  cd $S/postgresql-18.6/src/test/isolation
  printf "specs %s  expected %s  schedule lines %s\n" "$(ls specs | grep -c '')" "$(ls expected | grep -c '')" "$(grep -c '^test:' isolation_schedule)" >> $W/iso.txt
  sed -n 1,14p specs/read-only-anomaly.spec | expand -t 4 >> $W/iso.txt
  echo "--- the harness the package ships" >> $W/iso.txt
  find /usr/lib/postgresql/18/lib/pgxs/src/test -type f | sort | sed "s|/usr/lib/postgresql/18/lib/pgxs/||" >> $W/iso.txt
  /usr/lib/postgresql/18/lib/pgxs/src/test/regress/pg_regress --version >> $W/iso.txt
  printf "expected files installed %s\n" "$(find /usr/lib/postgresql /usr/share/postgresql -name '*.out' | grep -c '')" >> $W/iso.txt
  echo "=== a server of your own, and installcheck" > $W/others.txt
  $S/inst/bin/initdb -D $W/data --no-sync -U learner > $W/initdb.log 2>&1
  echo "initdb exit $?" >> $W/others.txt
  $S/inst/bin/pg_ctl -D $W/data -l $W/server.log -o "-p 5492 -k $W" start | tail -1 >> $W/others.txt
  $S/inst/bin/psql -p 5492 -h $W -d postgres -At -c "select datname from pg_database order by 1" | paste -sd" " - >> $W/others.txt
  cd $S/postgresql-18.6
  PGPORT=5492 PGHOST=$W make installcheck-tests TESTS="test_setup int4 numeric" > $W/ic.log 2>&1
  echo "exit $?" >> $W/others.txt
  sed -n "/+++ regress install-check/,\$p" $W/ic.log | grep -E "^(ok|not ok|1\.\.|# )" | sed -E "s/ +[0-9]+ ms$/ nnn ms/" | sed "s|$W|WORKDIR|" >> $W/others.txt
  $S/inst/bin/psql -p 5492 -h $W -d postgres -At -c "select datname from pg_database order by 1" | paste -sd" " - >> $W/others.txt
  $S/inst/bin/psql -p 5492 -h $W -d regression -At -c "select count(*) from pg_class where relnamespace = 'public'::regnamespace" >> $W/others.txt
  echo "--- the packaged harness on your own test" >> $W/others.txt
  mkdir -p $W/ext/sql $W/ext/expected
  cp $R/sql/labtest.sql $W/ext/sql/
  cp $R/results/labtest.out $W/ext/expected/
  cd $W/ext
  /usr/lib/postgresql/18/lib/pgxs/src/test/regress/pg_regress --inputdir=. --expecteddir=. --bindir=/usr/lib/postgresql/18/bin --host=$W --port=5492 --dbname=labregress labtest > run.log 2>&1
  echo "exit $?" >> $W/others.txt
  sed -E "s/ +[0-9]+ ms$/ nnn ms/" run.log >> $W/others.txt
  echo "--- how the other two engines answer the same question" >> $W/others.txt
  for C in mysqlcheck mysqltest mysql-test-run.pl; do printf "%-20s %s\n" "$C" "$(command -v $C || echo MISSING)" >> $W/others.txt; done
  mysql learner -e "create table rt_t (a int primary key, b text); insert into rt_t values (1, 'one'), (2, 'two'); check table rt_t; drop table rt_t" | expand -t 4 >> $W/others.txt
  sqlite3 :memory: "create table t (a int); insert into t values (1), (2); pragma integrity_check; pragma quick_check" >> $W/others.txt
  printf "sqlite compile options mentioning a test %s of %s\n" "$(sqlite3 :memory: 'pragma compile_options' | grep -i -c test)" "$(sqlite3 :memory: 'pragma compile_options' | grep -c '')" >> $W/others.txt
  for C in pg_amcheck pg_checksums pg_verifybackup; do printf "%-18s %s\n" "$C" "$(command -v $C > /dev/null && echo present || echo MISSING)" >> $W/others.txt; done
  cd $W
  $S/inst/bin/pg_ctl -D $W/data -m fast stop | tail -1
  ls -1 diff.txt variant.txt iso.txt others.txt
checks:
  - name: "a test that fails"
    run: cd /home/learner/lab/rt-t3 && test -s diff.txt && cat diff.txt
    expect: |
      === a test that fails
      exit 2
      # +++ regress check in src/test/regress +++
      # initializing database system by copying initdb template
      # using temp instance on port 65318 with PID NNNN
      not ok 1     - labtest nnn ms
      1..1
      # 1 of 1 tests failed.
      # The differences that caused some tests to fail can be viewed in the file "regression.diffs".
      # A copy of the test summary that you see above is saved in the file "regression.out".
      --- the diff it wrote
      diff -U3 expected/labtest.out results/labtest.out
      --- expected/labtest.out
      +++ results/labtest.out
      @@ -5,7 +5,7 @@
        a |  b  
       ---+-----
        1 | one
      - 2 | deux
      + 2 | two
       (2 rows)
       
       SELECT count(*) FROM lab_t;
      --- the summary it saved
      # initializing database system by copying initdb template
      # using temp instance on port 65318 with PID NNNN
      not ok 1     - labtest nnn ms
      1..1
      # 1 of 1 tests failed.
      # The differences that caused some tests to fail can be viewed in the file "regression.diffs".
      # A copy of the test summary that you see above is saved in the file "regression.out".
      --- what a failure leaves behind
      tmp_check present
      tmp_check
      tmp_check/data
      tmp_check/data/pg_hba.conf
      tmp_check/data/pg_snapshots
      tmp_check/data/pg_dynshmem
      --- the same failure in another diff format
      exit 2
      diff -c expected/labtest.out results/labtest.out
      *** expected/labtest.out
      --- results/labtest.out
      ***************
      *** 5,11 ****
         a |  b  
        ---+-----
         1 | one
  - name: "a variant expected file"
    run: cd /home/learner/lab/rt-t3 && test -s variant.txt && cat variant.txt
    expect: |
      === a variant expected file
      exit 0
      # +++ regress check in src/test/regress +++
      # initializing database system by copying initdb template
      # using temp instance on port 65318 with PID NNNN
      ok 1         - labtest nnn ms
      1..1
      # All 1 tests passed.
      8c8
      <  2 | deux
      ---
      >  2 | two
      --- both of them wrong
      plain diff against labtest.out   6 lines
      plain diff against labtest_1.out 4 lines
      exit 2
      diff -U3 expected/labtest_1.out results/labtest.out
  - name: "the isolation suite, and the packaged harness"
    run: cd /home/learner/lab/rt-t3 && test -s iso.txt && cat iso.txt
    expect: |
      === the isolation suite
      exit 0
      1..122
      # All 122 tests passed.
      specs 124  expected 133  schedule lines 122
      # The example from the paper "A read-only transaction anomaly under snapshot
      # isolation"[1].
      #
      # Here we use snapshot isolation (REPEATABLE READ), so that s3 sees a state of
      # afairs that is not consistent with any serial ordering of s1 and s2.
      #
      # [1] http://www.cs.umb.edu/~poneil/ROAnom.pdf
      
      setup
      {
          CREATE TABLE bank_account (id TEXT PRIMARY KEY, balance DECIMAL NOT NULL);
          INSERT INTO bank_account (id, balance) VALUES ('X', 0), ('Y', 0);
      }
      
      --- the harness the package ships
      src/test/isolation/isolationtester
      src/test/isolation/pg_isolation_regress
      src/test/perl/PostgreSQL/Test/AdjustDump.pm
      src/test/perl/PostgreSQL/Test/AdjustUpgrade.pm
      src/test/perl/PostgreSQL/Test/BackgroundPsql.pm
      src/test/perl/PostgreSQL/Test/Cluster.pm
      src/test/perl/PostgreSQL/Test/Kerberos.pm
      src/test/perl/PostgreSQL/Test/RecursiveCopy.pm
      src/test/perl/PostgreSQL/Test/SimpleTee.pm
      src/test/perl/PostgreSQL/Test/Utils.pm
      src/test/perl/PostgreSQL/Version.pm
      src/test/regress/pg_regress
      pg_regress (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
      expected files installed 0
  - name: "a server of your own, and installcheck"
    run: cd /home/learner/lab/rt-t3 && test -s others.txt && cat others.txt
    expect: |
      === a server of your own, and installcheck
      initdb exit 0
      server started
      postgres template0 template1
      exit 0
      # +++ regress install-check in src/test/regress +++
      # using postmaster on WORKDIR, port 5492
      ok 1         - test_setup nnn ms
      ok 2         - int4 nnn ms
      ok 3         - numeric nnn ms
      1..3
      # All 3 tests passed.
      postgres regression template0 template1
      39
      --- the packaged harness on your own test
      exit 0
      # using postmaster on /home/learner/lab/rt-t3, port 5492
      ok 1         - labtest nnn ms
      1..1
      # All 1 tests passed.
      --- how the other two engines answer the same question
      mysqlcheck           /usr/bin/mysqlcheck
      mysqltest            MISSING
      mysql-test-run.pl    MISSING
      Table   Op  Msg_type    Msg_text
      learner.rt_t    check   status  OK
      ok
      ok
      sqlite compile options mentioning a test 0 of 59
      pg_amcheck         present
      pg_checksums       present
      pg_verifybackup    present
```
