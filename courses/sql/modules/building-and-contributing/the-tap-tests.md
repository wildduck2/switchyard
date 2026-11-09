---
id: the-tap-tests
title: "The TAP tests"
objective: "Write and run TAP tests, read the project's own, and say what they cover that the SQL suite cannot."
objectives:
  - "Write TAP tests of your own and run them under prove: a pass, a failure, a plan, a skip, a TODO and a bail out."
  - "Read the project's two hundred and sixty two scripts: where they are, what they assert, and how they are planned."
  - "Read the harness: Cluster.pm, Utils.pm, the log it writes, and the prove_check recipe that make uses."
  - "Say exactly why this node cannot run them, and what a packaged build that did run them shipped instead."
---

The previous lesson read the regression suite, and the whole of it was one
shape: a file of SQL, a file of the output that SQL is supposed to produce,
and a C program that runs the one and compares it with the other. That shape
is why the suite is cheap and why it covers so much. It is also why there are
whole classes of question it cannot ask, and the reason is not a missing
feature but the shape itself. Every test in that suite is one session talking
to one server over one connection, and the test is the text that came back.

So the suite cannot kill a server and check that it comes up again, because a
test is a session and a session whose server died has nothing to compare. It
cannot start a second server, make it a standby of the first, and check that a
row written on one arrives on the other, because that is two servers and the
suite knows about one. It cannot run `pg_dump`, read what it wrote, restore it
into a new cluster and compare, because `pg_dump` is a program rather than a
statement. It cannot check that `pg_ctl --help` exits zero, because `pg_ctl`
never connects at all.

Those are not exotic cases. They are most of what the programs in `src/bin`
do, and all of what replication is, and the project tests them: there is a
second suite for exactly this, and it is bigger in scripts than the regression
suite is in tests. Its tests are Perl programs, they print a protocol called
TAP, and the program that runs them is `prove`, which comes with Perl itself.

This lesson writes TAP tests of its own first, because the protocol is small
enough to learn in ten minutes and everything afterwards is easier once you
have seen a `not ok` you caused on purpose. Then it reads the project's two
hundred and sixty two scripts: where they are, what they assert, what the
module behind them gives you, and how `make` runs them. And then it answers a
question this node forces: the suite cannot run here, because one Perl module
is missing, and tracing exactly why is worth more than running it would be.

## The lab

A folder, the tarball from two lessons ago already unpacked beside it, and no
cluster at all - nothing in this lesson starts one, because the thing that
would start one is the module that will not load.

```console runnable
$ cd /home/learner/lab/tp && rm -rf /home/learner/lab/tp/mine try && mkdir -p /home/learner/lab/tp/mine/t && du -sm . | expand -t 8 && ls -l postgresql-18.6.tar.gz | awk "{print \$5, \$9}" && pg_config --version && prove --version
184     .
29598283 postgresql-18.6.tar.gz
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
TAP::Harness v3.48 and Perl v5.40.1
```

A hundred and eighty four megabytes is the tree plus the twenty nine megabyte
archive it came out of. `pg_config --version` is the packaged server on this
node and `prove --version` is the harness: `TAP::Harness v3.48 and Perl
v5.40.1`. Both of those come from Perl's own distribution, not from
PostgreSQL. That is the first thing worth holding on to. The project did not
write a test framework for this; it wrote tests for one that already existed
on every machine that has Perl.

## A test of your own

TAP is Test Anything Protocol, and it is a line format. A test program prints
one line per check, each beginning `ok` or `not ok` followed by a number, and
somewhere it prints a plan, which is the range of numbers it intends to
produce. Anything else it prints beginning with `#` is a comment. That is
nearly the whole protocol.

Perl's `Test::More` writes those lines for you. Three functions do most of the
work: `ok` takes a truth value, `is` takes two values and compares them, and
`like` takes a value and a regular expression.

```console runnable
$ cd /home/learner/lab/tp/mine && printf "%s\n" "use strict;" "use warnings;" "use Test::More;" "" "ok(1 + 1 == 2, \"arithmetic still works\");"  "is(length(\"postgres\"), 8, \"eight letters\");"  "like(\"18.6\", qr/^18\\./, \"a major release of eighteen\");" "" "done_testing();" > t/001_demo.pl && awk "{printf \"%4d  %s\n\", NR, \$0}" t/001_demo.pl
   1  use strict;
   2  use warnings;
   3  use Test::More;
   4  
   5  ok(1 + 1 == 2, "arithmetic still works");
   6  is(length("postgres"), 8, "eight letters");
   7  like("18.6", qr/^18\./, "a major release of eighteen");
   8  
   9  done_testing();
```

Nine lines. `use strict` and `use warnings` are Perl hygiene and every script
in the project has them. `use Test::More` brings in the functions.
`done_testing()` at the end is the plan, printed last, once the program knows
how many checks it ran.

Run it with nothing but Perl:

```console runnable
$ cd /home/learner/lab/tp/mine && perl t/001_demo.pl; echo "[exit $?]"
ok 1 - arithmetic still works
ok 2 - eight letters
ok 3 - a major release of eighteen
1..3
[exit 0]
```

Three `ok` lines, each numbered, each with the name we gave it after a dash.
Then `1..3`, which is the plan: this program intended to produce three
results, numbered one to three. Exit status nought. No framework ran this -
it is a Perl program that printed five lines, and the five lines happen to be
a valid TAP stream.

Now the same file under `prove`:

```console runnable
$ cd /home/learner/lab/tp/mine && prove t/001_demo.pl > p1.log 2>&1; echo "[exit $?]"; sed -E "s/[0-9]+ wallclock.*/nnn wallclock/; s/([0-9]+\.[0-9]+)/n.nn/g" p1.log
[exit 0]
t/001_demo.pl .. ok
All tests successful.
Files=1, Tests=3,  nnn wallclock
Result: PASS
```

`prove` ran the script, read its TAP, and reported. The exit status is still
nought. `Files=1, Tests=3` is the count it parsed, the timings are replaced
here with `nnn` and `n.nn` because they differ every run, and `Result: PASS`
is the verdict. Notice what it did not print: the three `ok` lines. The
harness swallows the detail and reports a summary, which is what you want when
there are two hundred and sixty two files.

The detail is one flag away:

```console runnable
$ cd /home/learner/lab/tp/mine && prove -v t/001_demo.pl 2>&1 | sed -E "s/[0-9]+ wallclock.*/nnn wallclock/; s/([0-9]+\.[0-9]+)/n.nn/g"
t/001_demo.pl .. 
ok 1 - arithmetic still works
ok 2 - eight letters
ok 3 - a major release of eighteen
1..3
ok
All tests successful.
Files=1, Tests=3,  nnn wallclock
Result: PASS
```

`prove -v` passes the script's own output through. This is the view you want
when one script is failing and you are reading it rather than counting it.

## A failure

A test suite is only worth the failures it reports, so the next thing to write
is a test that fails on purpose.

```console runnable
$ cd /home/learner/lab/tp/mine && printf "%s\n" "use strict;" "use warnings;" "use Test::More;" "" "ok(1, \"the first one passes\");"  "is(2 + 2, 5, \"this is the one that fails\");"  "ok(1, \"and the third one passes too\");" "" "done_testing();" > t/002_fail.pl && perl t/002_fail.pl; echo "[exit $?]"
ok 1 - the first one passes
not ok 2 - this is the one that fails
#   Failed test 'this is the one that fails'
#   at t/002_fail.pl line 6.
#          got: '4'
#     expected: '5'
ok 3 - and the third one passes too
1..3
# Looks like you failed 1 test of 3.
[exit 1]
```

`is(2 + 2, 5)` is the second of three checks. Perl prints `not ok 2`, then
four comment lines saying which test failed, at which line of which file, what
it got and what it expected. Those comment lines are diagnostics - they begin
with `#`, so a TAP reader ignores them, and a person reading the log needs
them. The last one, `# Looks like you failed 1 test of 3.`, is `Test::More`
counting at exit. And the exit status is 1: `Test::More` makes the process fail
when any check failed, which is how a harness that only looked at exit status
would still get the right answer.

Under `prove`:

```console runnable
$ cd /home/learner/lab/tp/mine && prove t/002_fail.pl > p2.log 2>&1; echo "[exit $?]"; sed -E "s/[0-9]+ wallclock.*/nnn wallclock/; s/([0-9]+\.[0-9]+)/n.nn/g" p2.log
[exit 1]

#   Failed test 'this is the one that fails'
#   at t/002_fail.pl line 6.
#          got: '4'
#     expected: '5'
# Looks like you failed 1 test of 3.
t/002_fail.pl .. 
Dubious, test returned 1 (wstat 256, 0x100)
Failed 1/3 subtests 

Test Summary Report
-------------------
t/002_fail.pl (Wstat: 256 (exited 1) Tests: 3 Failed: 1)
  Failed test:  2
  Non-zero exit status: 1
Files=1, Tests=3,  nnn wallclock
Result: FAIL
```

The diagnostics come out, because `prove` passes a script's standard error
through even when it is swallowing its standard output. Then
`Dubious, test returned 1` and `Failed 1/3 subtests`, then a summary report
naming the file, its wait status twice, which test failed, and that the exit
status was non-zero. `Result: FAIL`, and `prove` itself exits 1.

The phrase `Wstat: 256 (exited 1)` is the raw wait status from `waitpid` with
its decoded form beside it. 256 is 1 shifted left by eight, which is how a
Unix exit status is packed. The harness prints both because a script that was
killed by a signal rather than exiting carries that in the same word, and the
difference matters when you are reading a crash.

## The plan, three ways

The plan - the `1..N` line - can come at the end, as `done_testing` puts it,
or at the start, if you know the count in advance.

```console runnable
$ cd /home/learner/lab/tp/mine && printf "%s\n" "use strict;" "use warnings;" "use Test::More tests => 2;" "" "ok(1, \"declared in advance\");"  "ok(1, \"and the second\");" > t/003_plan.pl && perl t/003_plan.pl
1..2
ok 1 - declared in advance
ok 2 - and the second
```

`use Test::More tests => 2` prints `1..2` before anything else. A plan up
front is stronger: if the script dies after one check, the harness sees a plan
of two and one result and reports the shortfall, which a trailing
`done_testing` could never do because it would never run. The cost is that the
number has to be right, and a count that has to be edited every time a check
is added is a count that will be wrong.

The third way is to declare that the script will not run at all.

```console runnable
$ cd /home/learner/lab/tp/mine && printf "%s\n" "use strict;" "use warnings;" "use Test::More;" "" "if (!\$ENV{PG_TEST_EXTRA}) {"  "    plan skip_all => \"needs PG_TEST_EXTRA\";" "}" "" "ok(1, \"never reached here\");" "done_testing();" > t/004_skip.pl && perl t/004_skip.pl; echo "[exit $?]"
1..0 # SKIP needs PG_TEST_EXTRA
[exit 0]
```

`plan skip_all` prints `1..0 # SKIP` and the reason, and the script exits
nought. Not a failure: a test that correctly determined it had nothing to do.
This is how every optional suite in the project behaves when its dependency is
absent, and the condition here - an environment variable called
`PG_TEST_EXTRA` - is the real one, which a later section comes back to.

All three together:

```console runnable
$ cd /home/learner/lab/tp/mine && prove t/001_demo.pl t/003_plan.pl t/004_skip.pl 2>&1 | sed -E "s/[0-9]+ wallclock.*/nnn wallclock/; s/([0-9]+\.[0-9]+)/n.nn/g"
t/001_demo.pl .. ok
t/003_plan.pl .. ok
t/004_skip.pl .. skipped: needs PG_TEST_EXTRA
All tests successful.
Files=3, Tests=5,  nnn wallclock
Result: PASS
```

`prove` reports three files and five tests. The skipped file is named with its
reason rather than counted, and the run still passes. A harness that treated
a skip as a failure would make every optional dependency mandatory.

## The rest of the protocol

Four more things a TAP stream can say, and all four are in the project's
scripts.

```console runnable
$ cd /home/learner/lab/tp/mine && printf "%s\n" "use strict;" "use warnings;" "use Test::More;" "" "note(\"a note is addressed to whoever reads the log\");" "diag(\"a diagnostic is addressed to whoever reads the failure\");" "" "TODO: {" "    local \$TODO = \"not implemented yet\";" "    ok(0, \"this failure is expected\");" "}" "" "SKIP: {" "    skip \"nothing to check on this platform\", 1;" "    ok(0, \"never run\");" "}" "" "done_testing();" > t/005_proto.pl && perl t/005_proto.pl 2>/dev/null; echo "[exit $?]"
# a note is addressed to whoever reads the log
not ok 1 - this failure is expected # TODO not implemented yet
#   Failed (TODO) test 'this failure is expected'
#   at t/005_proto.pl line 10.
ok 2 # skip nothing to check on this platform
1..2
[exit 0]
```

`note` printed `# a note is addressed to whoever reads the log`. The `TODO`
block printed `not ok 1` with `# TODO not implemented yet` appended - a
directive. A `not ok` with a TODO directive is an expected failure: the
harness counts it, reports it, and does not fail the run. That is the
mechanism for a test written before the fix it tests for. The `SKIP` block
printed `ok 2 # skip nothing to check on this platform` - a single check
skipped rather than the whole file, which is what you want when one of twenty
checks needs something the others do not.

And the exit status is nought, although a `not ok` was printed. The TODO
directive is the whole reason.

What is not in that output is the diagnostic, because `diag` writes to standard
error:

```console runnable
$ cd /home/learner/lab/tp/mine && perl t/005_proto.pl 2>&1 1>/dev/null
# a diagnostic is addressed to whoever reads the failure
```

That is the split worth knowing. `note` goes to standard output and so becomes
part of the TAP stream, where the harness files it under the test it followed.
`diag` goes to standard error and so bypasses the stream entirely, which is
why it reaches your terminal even when the harness is swallowing everything
else. A message you want in the log goes through `note`; a message you want
the person running the suite to see right now goes through `diag`.

Under the harness:

```console runnable
$ cd /home/learner/lab/tp/mine && prove t/005_proto.pl 2>&1 | sed -E "s/[0-9]+ wallclock.*/nnn wallclock/; s/([0-9]+\.[0-9]+)/n.nn/g"
# a diagnostic is addressed to whoever reads the failure
t/005_proto.pl .. ok
All tests successful.
Files=1, Tests=2,  nnn wallclock
Result: PASS
```

The diagnostic is on the terminal, the note is not, the TODO failure did not
fail the run, and `prove` says `All tests successful`. Two tests, because the
TODO failure and the skip are both results.

## A bail out

There is one more thing a test can say, and it is the strongest: that
continuing is pointless.

```console runnable
$ cd /home/learner/lab/tp/mine && printf "%s\n" "use strict;" "use warnings;" "use Test::More;" "" "ok(1, \"the first check passes\");" "" "BAIL_OUT(\"the server would not start\");" "" "ok(1, \"never reached\");" "done_testing();" > t/006_bail.pl && perl t/006_bail.pl; echo "[exit $?]"
ok 1 - the first check passes
Bail out!  the server would not start
[exit 255]
```

`BAIL_OUT` prints `Bail out!` and the reason, and exits 255. The third check
never ran and `done_testing` never printed a plan.

The previous lesson met this line from the other direction: `pg_regress`
prints `Bail out!` when a test has no expected file at all, rather than
reporting it as `not ok`. Here is what a harness does with it.

```console runnable
$ cd /home/learner/lab/tp/mine && prove t/006_bail.pl > p3.log 2>&1; echo "[exit $?]"; sed -E "s/[0-9]+ wallclock.*/nnn wallclock/; s/([0-9]+\.[0-9]+)/n.nn/g" p3.log
[exit 255]
Bailout called.  Further testing stopped:  the server would not start
t/006_bail.pl .. 
Dubious, test returned 255 (wstat 65280, 0xff00)
All 1 subtests passed 

Test run interrupted!

Test Summary Report
-------------------
t/006_bail.pl (Wstat: 65280 (exited 255) Tests: 1 Failed: 0)
  Non-zero exit status: 255
  Parse errors: No plan found in TAP output
Files=1, Tests=1,  nnn wallclock
Result: FAIL
FAILED--Further testing stopped: the server would not start
```

`Bailout called. Further testing stopped`, and then - the useful part -
`Parse errors: No plan found in TAP output`. The harness noticed both that the
script bailed and that its stream was incomplete. And the last line,
`FAILED--Further testing stopped`, means `prove` abandoned the whole run, not
just this file. With three hundred files queued behind it, that is the
difference between one failure and three hundred.

So the vocabulary is: `ok` and `not ok` for results, `1..N` for the plan, `#`
for a comment, `# TODO` and `# skip` for directives, and `Bail out!` for give
up. Six things. Everything in the rest of this lesson is built out of those.

## A test that uses the project's own harness

The project ships Perl modules of its own, and the packaged install on this
node has them. One of them needs nothing but core Perl, so a test of our own
can use it:

```console runnable
$ cd /home/learner/lab/tp/mine && printf "%s\n" "use strict;" "use warnings;" "use Test::More;" "use PostgreSQL::Version;" "" "my \$v = PostgreSQL::Version->new(\"18.6\");" "is(\"\$v\", \"18.6\", \"it stringifies back\");" "ok(\$v > 17, \"newer than seventeen\");" "ok(\$v < \"18.7\", \"older than the next minor\");" "is(\$v->major, \"18\", \"the major release\");" "" "done_testing();" > t/007_version.pl && prove -I /usr/lib/postgresql/18/lib/pgxs/src/test/perl -v t/007_version.pl 2>&1 | sed -E "s/[0-9]+ wallclock.*/nnn wallclock/; s/([0-9]+\.[0-9]+)/n.nn/g"
t/007_version.pl .. 
ok 1 - it stringifies back
ok 2 - newer than seventeen
ok 3 - older than the next minor
ok 4 - the major release
1..4
ok
All tests successful.
Files=1, Tests=4,  nnn wallclock
Result: PASS
```

`PostgreSQL::Version` makes a version number into an object you can compare
with the ordinary operators, and the four checks pass: it stringifies back to
`18.6`, it is greater than 17, it is less than `18.7`, and its `major` is 18.
`prove -I` put the installed module directory on the include path, which is
exactly what the project's own makefiles do.

Why a module for this at all? Because PostgreSQL version numbers do not sort
as strings and did not always have the same shape: before version ten they had
three parts, so `9.6` is older than `10` although `"9.6" gt "10"` is true in
Perl. A suite that runs the same script against several server versions - which
`pg_upgrade`'s tests do - needs the comparison to be right, so the comparison
is a module with an overloaded operator rather than a convention everybody
remembers.

## The suite you already met speaks it too

Before leaving the protocol: the program from the previous lesson prints TAP,
and it does so deliberately.

```console runnable
$ grep -n "TAP\|^#define \(plan\|note\|diag\|bail_out\|test_status\)" /home/learner/lab/tp/postgresql-18.6/src/test/regress/pg_regress.c | sed -n 1,12p | expand -t 8 | cut -c1-96
74: * older pre-TAP output format.
84:typedef enum TAPtype
94:} TAPtype;
150:static void emit_tap_output(TAPtype type, const char *fmt,...) pg_attribute_printf(2, 3);
151:static void emit_tap_output_v(TAPtype type, const char *fmt, va_list argp) pg_attribute_prin
158: * Convenience macros for printing TAP output with a more shorthand syntax
161:#define plan(x)                             emit_tap_output(PLAN, "1..%i", (x))
162:#define note(...)                   emit_tap_output(NOTE, __VA_ARGS__)
163:#define note_detail(...)    emit_tap_output(NOTE_DETAIL, __VA_ARGS__)
164:#define diag(...)                   emit_tap_output(DIAG, __VA_ARGS__)
165:#define note_end()                  emit_tap_output(NOTE_END, "\n");
272: * is human readable while still TAP compliant. Tests run in parallel are
```

`pg_regress.c` has a `TAPtype` enum, a function called `emit_tap_output`, and
a block of macros. And one comment at line 74 says `older pre-TAP output
format`, which dates the change: the suite's output was reshaped into TAP
rather than having been TAP from the start.

```console runnable
$ sed -n "150,178p" /home/learner/lab/tp/postgresql-18.6/src/test/regress/pg_regress.c | expand -t 8 | cut -c1-96
static void emit_tap_output(TAPtype type, const char *fmt,...) pg_attribute_printf(2, 3);
static void emit_tap_output_v(TAPtype type, const char *fmt, va_list argp) pg_attribute_printf(2

static StringInfo psql_start_command(void);
static void psql_add_command(StringInfo buf, const char *query,...) pg_attribute_printf(2, 3);
static void psql_end_command(StringInfo buf, const char *database);

/*
 * Convenience macros for printing TAP output with a more shorthand syntax
 * aimed at making the code more readable.
 */
#define plan(x)                         emit_tap_output(PLAN, "1..%i", (x))
#define note(...)                       emit_tap_output(NOTE, __VA_ARGS__)
#define note_detail(...)        emit_tap_output(NOTE_DETAIL, __VA_ARGS__)
#define diag(...)                       emit_tap_output(DIAG, __VA_ARGS__)
#define note_end()                      emit_tap_output(NOTE_END, "\n");
#define bail_noatexit(...)      bail_out(true, __VA_ARGS__)
#define bail(...)                       bail_out(false, __VA_ARGS__)

/*
 * allow core files if possible.
 */
#if defined(HAVE_GETRLIMIT)
static void
unlimit_core_size(void)
{
        struct rlimit lim;

        getrlimit(RLIMIT_CORE, &lim);
```

`#define plan(x) emit_tap_output(PLAN, "1..%i", (x))`. The C program's `plan`
macro prints the same `1..N` line our Perl script printed, and `note`, `diag`
and `bail` are the other four. So the two suites of the previous lesson and
this one report in one format, which is why a single continuous integration
run can consume both. The reason the regression suite is not run by `prove` is
not the protocol - it is that `pg_regress` needs to create a temporary
instance and schedule two hundred and thirty one tests in parallel groups,
which `prove` has no idea how to do.

## Two hundred and sixty two scripts

Now the project's own. The convention is a directory called `t` holding files
numbered and suffixed `.pl`.

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && printf "t directories %s\n" "$(find . -type d -name t | grep -c '')" && printf "scripts under a t dir %s\n" "$(find . -path '*/t/*.pl' | grep -c '')" && printf "files named dot t %s\n" "$(find . -name '*.t' | grep -c '')"
t directories 64
scripts under a t dir 262
files named dot t 0
```

Sixty four `t` directories and two hundred and sixty two scripts. And nought
files named `*.t`, which is worth a sentence because `*.t` is the Perl
convention and `prove` looks for it by default. The project uses `.pl`
instead, which means every invocation has to name the files - and the makefile
does, with `t/*.pl` at the end of its `prove` line, as a later section shows.

Where they are:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && find . -path "*/t/*.pl" | sed -E "s|^\./||; s|/t/[^/]+\$||" | sort | uniq -c | sort -rn | head -14
     50 src/test/recovery
     36 src/test/subscription
     13 src/bin/scripts
     12 src/bin/pg_combinebackup
     10 src/bin/pg_verifybackup
     10 src/bin/pg_rewind
      9 src/test/modules/test_misc
      7 src/test/authentication
      6 src/interfaces/libpq
      6 src/bin/pg_upgrade
      6 src/bin/pg_dump
      6 contrib/amcheck
      5 src/bin/pg_basebackup
      5 src/bin/pg_amcheck
```

`src/test/recovery` with fifty is the biggest by a long way, then
`src/test/subscription` with thirty six: crash recovery and replication,
which is the half of the server the regression suite structurally cannot
reach. Then `src/bin/scripts` with thirteen and a tail of directories with
between five and twelve, almost all of them under `src/bin`, which is one
suite per command line program.

Rolled up:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && find . -path "*/t/*.pl" | sed -E "s|^\./||" | cut -d/ -f1-2 | sort | uniq -c | sort -rn
    142 src/test
     91 src/bin
      9 src/interfaces
      6 contrib/amcheck
      2 contrib/pg_visibility
      1 src/tools
      1 contrib/vacuumlo
      1 contrib/test_decoding
      1 contrib/sepgsql
      1 contrib/postgres_fdw
      1 contrib/pg_stat_statements
      1 contrib/pg_prewarm
      1 contrib/oid2name
      1 contrib/dblink
      1 contrib/bloom
      1 contrib/basebackup_to_shell
      1 contrib/auto_explain
```

A hundred and forty two under `src/test`, ninety one under `src/bin`, nine
under `src/interfaces`, one under `src/tools` and the rest scattered across
seventeen contrib modules. The split is the point: more than a third of these
tests are not about the server at all, they are about the programs that come
with it, and there is no other suite that tests those.

## What they assert

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && find . -path "*/t/*.pl" | sort > /tmp/tp-all.txt && for F in "ok(" "is(" "like(" "safe_psql(" "->psql(" "poll_query_until(" "command_ok(" "command_checks_all(" "program_help_ok("; do printf "%-22s %6s calls in %4s scripts\n" "$F" "$(xargs -a /tmp/tp-all.txt grep -hoF -e "$F" | grep -c '')" "$(xargs -a /tmp/tp-all.txt grep -lF -e "$F" | grep -c '')"; done
ok(                       981 calls in  170 scripts
is(                       995 calls in  155 scripts
like(                     610 calls in  103 scripts
safe_psql(               3118 calls in  196 scripts
->psql(                   325 calls in   66 scripts
poll_query_until(         152 calls in   67 scripts
command_ok(               238 calls in   62 scripts
command_checks_all(        83 calls in   19 scripts
program_help_ok(           37 calls in   34 scripts
```

`safe_psql` dominates with three thousand one hundred and eighteen calls
across a hundred and ninety six scripts, which is more than `ok`, `is` and
`like` put together. That is not an assertion at all - it runs SQL on a node
and returns the output - and its position in this list is the shape of a TAP
test: mostly orchestration, with the assertions as the thin part at the end of
each step. `ok` and `is` are nearly tied at about a thousand each, `like` has
six hundred and ten, `->psql` with three hundred and twenty five is the
variant that returns a status rather than dying on failure, and
`poll_query_until` with a hundred and fifty two is the one that waits.

Then the `command_` family, which is assertions about programs rather than
about SQL: `command_ok` runs a command line and checks it succeeded, two
hundred and thirty eight times; `command_checks_all` checks exit status,
standard output and standard error in one call, eighty three times; and
`program_help_ok` appears in thirty four scripts, which is nearly one per
program.

How they plan:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && printf "with done_testing %s  with an up-front plan %s  with skip_all %s\n" "$(xargs -a /tmp/tp-all.txt grep -lF -e done_testing | grep -c '')" "$(xargs -a /tmp/tp-all.txt grep -lF -e "Test::More tests" | grep -c '')" "$(xargs -a /tmp/tp-all.txt grep -lF -e skip_all | grep -c '')" && printf "the one with neither: %s\n" "$(xargs -a /tmp/tp-all.txt grep -LF -e done_testing)" && for F in "note(" "diag(" "TODO" "BAIL_OUT"; do printf "%-10s %4s scripts\n" "$F" "$(xargs -a /tmp/tp-all.txt grep -lF -e "$F" | grep -c '')"; done
with done_testing 261  with an up-front plan 0  with skip_all 49
the one with neither: ./src/interfaces/libpq-oauth/t/001_oauth.pl
note(         5 scripts
diag(         4 scripts
TODO          5 scripts
BAIL_OUT     16 scripts
```

Two hundred and sixty one of the two hundred and sixty two call
`done_testing`, and nought use an up-front plan. The project made that choice
across the whole suite: a test that orchestrates servers does not know its
count in advance, because a step that skips changes it. Forty nine of them
can skip the whole file. And the protocol's remaining features are rare -
`note` in five scripts, `diag` in four, `TODO` in five - with one exception:
sixteen scripts can bail out, which is what you do when the cluster you needed
would not start.

The one script that does not call `done_testing` is worth looking at:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && wc -l src/interfaces/libpq-oauth/t/001_oauth.pl && sed -n "16,24p" src/interfaces/libpq-oauth/t/001_oauth.pl | expand -t 4
24 src/interfaces/libpq-oauth/t/001_oauth.pl
# there's still the matter of logging.
my $builder = Test::More->builder;
my $out = $builder->output;
my $err = $builder->failure_output;

IPC::Run::run ['oauth_tests'],
  '>' => (IPC::Run::new_chunker, sub { $out->print($_[0]) }),
  '2>' => (IPC::Run::new_chunker, sub { $err->print($_[0]) })
  or die "oauth_tests returned $?";
```

Twenty four lines, and the comment says it defers entirely to a C executable
called `oauth_tests`. It takes `Test::More`'s own output handles and hands
them to that program's standard output and standard error. So the `ok` lines
and the plan are printed by the C program, and the Perl script exists only to
route them through the harness's logging. It is the same arrangement as
`pg_regress`, one level down: a C test emitting TAP, wrapped so that a Perl
harness can collect it.

The other division that matters:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && grep -rl --include="*.pl" "use PostgreSQL::Test::Cluster" src contrib | sort > /tmp/tp-c.txt && grep -rl --include="*.pl" "use PostgreSQL::Test::Utils" src contrib | sort > /tmp/tp-u.txt && printf "use Cluster %s  use Utils %s  Utils and not Cluster %s  sum %s\n" "$(grep -c '' /tmp/tp-c.txt)" "$(grep -c '' /tmp/tp-u.txt)" "$(comm -13 /tmp/tp-c.txt /tmp/tp-u.txt | grep -c '')" "$(( $(grep -c '' /tmp/tp-c.txt) + $(comm -13 /tmp/tp-c.txt /tmp/tp-u.txt | grep -c '') ))" && comm -13 /tmp/tp-c.txt /tmp/tp-u.txt | sed "s|src/||" | head -6 | paste -sd" " -
use Cluster 229  use Utils 253  Utils and not Cluster 33  sum 262
contrib/oid2name/t/001_basic.pl contrib/vacuumlo/t/001_basic.pl bin/pg_amcheck/t/001_basic.pl bin/pg_archivecleanup/t/010_pg_archivecleanup.pl bin/pg_checksums/t/001_basic.pl bin/pg_combinebackup/t/001_basic.pl
```

Two hundred and twenty nine scripts use `PostgreSQL::Test::Cluster`, and
thirty three use `PostgreSQL::Test::Utils` without it. Those two numbers add
to two hundred and sixty two exactly, so every script is one or the other.
That is the real taxonomy of this suite: a script that needs a running server
it built itself, or a script that only needs to run a program and look at what
it printed. The thirty three are almost all named `001_basic.pl`, and the next
sections read one of each.

## The recovery suite

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && ls src/test/recovery/t | paste -sd" " - | fold -w 94
001_stream_rep.pl 002_archiving.pl 003_recovery_targets.pl 004_timeline_switch.pl 005_replay_d
elay.pl 006_logical_decoding.pl 007_sync_rep.pl 008_fsm_truncation.pl 009_twophase.pl 010_logi
cal_decoding_timelines.pl 012_subtransactions.pl 013_crash_restart.pl 014_unlogged_reinit.pl 0
15_promotion_pages.pl 016_min_consistency.pl 017_shm.pl 018_wal_optimize.pl 019_replslot_limit
.pl 020_archive_status.pl 021_row_visibility.pl 022_crash_temp_files.pl 023_pitr_prepared_xact
.pl 024_archive_recovery.pl 025_stuck_on_old_timeline.pl 026_overwrite_contrecord.pl 027_strea
m_regress.pl 028_pitr_timelines.pl 029_stats_restart.pl 030_stats_cleanup_replica.pl 031_recov
ery_conflict.pl 032_relfilenode_reuse.pl 033_replay_tsp_drops.pl 034_create_database.pl 035_st
andby_logical_decoding.pl 036_truncated_dropped.pl 037_invalid_database.pl 038_save_logical_sl
ots_shutdown.pl 039_end_of_wal.pl 040_standby_failover_slots_sync.pl 041_checkpoint_at_promote
.pl 042_low_level_backup.pl 043_no_contrecord_switch.pl 044_invalidate_inactive_slots.pl 045_a
rchive_restartpoint.pl 046_checkpoint_logical_slot.pl 047_checkpoint_physical_slot.pl 048_vacu
um_horizon_floor.pl 053_standby_login_event_trigger.pl 054_unlogged_sequence_promotion.pl 055_
cascade_reconnect.pl cp_history_files
```

Fifty scripts and one file that is not a script. The numbering is the reading:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && ls src/test/recovery/t | grep -oE "^[0-9]{3}" | sort -n > /tmp/tp-have.txt && seq -f "%03g" 1 55 > /tmp/tp-want.txt && printf "numbered scripts %s  highest %s  not a test %s\n" "$(grep -c '' /tmp/tp-have.txt)" "$(tail -1 /tmp/tp-have.txt)" "$(ls src/test/recovery/t | grep -vc '^[0-9]')" && printf "missing numbers: %s\n" "$(comm -13 /tmp/tp-have.txt /tmp/tp-want.txt | paste -sd' ' -)"
numbered scripts 50  highest 055  not a test 1
missing numbers: 011 049 050 051 052
```

Fifty numbered scripts, the highest numbered 055, and five numbers missing -
011, 049, 050, 051 and 052. A number is allocated when a test is written and
never reused when one is removed, so the gaps are the history of the suite
visible in a directory listing. The one entry that is not a test is
`cp_history_files`, a shell script the archiving tests use as their archive
command.

What some of them do, from their own first comment:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && for F in 013_crash_restart 017_shm 026_overwrite_contrecord 039_end_of_wal 042_low_level_backup; do printf "%-28s %s\n" "$F" "$(grep "^# " src/test/recovery/t/$F.pl | grep -v Copyright | head -1 | sed "s/^# *//" | cut -c1-58)"; done
013_crash_restart            Tests restarts of postgres due to crashes of a subprocess.
017_shm                      Tests of pg_shmem.h functions
026_overwrite_contrecord     Tests for already-propagated WAL segments ending in incomp
039_end_of_wal               Test detecting end-of-WAL conditions.  This test suite gen
042_low_level_backup         Test low-level backup method by using pg_backup_start() an
```

Crashes of a subprocess, the shared memory functions, WAL segments ending in
an incomplete record, detecting the end of WAL, and the low level backup
method. Not one of those is expressible as a SQL script compared against
expected output, and all five are things that break.

## The one that runs the other suite

One script in that directory deserves its own section, because it joins this
lesson to the previous one.

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && sed -n "1,15p" src/test/recovery/t/027_stream_regress.pl | expand -t 4

# Copyright (c) 2024-2025, PostgreSQL Global Development Group

# Run the standard regression tests with streaming replication
use strict;
use warnings FATAL => 'all';
use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;
use File::Basename;

# Initialize primary node
my $node_primary = PostgreSQL::Test::Cluster->new('primary');
$node_primary->init(allows_streaming => 1);
```

`027_stream_regress.pl` - run the standard regression tests with streaming
replication. It builds a primary with `allows_streaming`, raises
`max_connections`, and turns on `pg_stat_statements`.

And then:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && sed -n "66,95p" src/test/recovery/t/027_stream_regress.pl | expand -t 4 | cut -c1-96
my $dlpath = dirname($ENV{REGRESS_SHLIB});
my $outputdir = $PostgreSQL::Test::Utils::tmp_check;

# Run the regression tests against the primary.
my $extra_opts = $ENV{EXTRA_REGRESS_OPTS} || "";
my $rc =
  system($ENV{PG_REGRESS}
      . " $extra_opts "
      . "--dlpath=\"$dlpath\" "
      . "--bindir= "
      . "--host="
      . $node_primary->host . " "
      . "--port="
      . $node_primary->port . " "
      . "--schedule=../regress/parallel_schedule "
      . "--max-concurrent-tests=20 "
      . "--inputdir=../regress "
      . "--outputdir=\"$outputdir\"");
if ($rc != 0)
{
    # Dump out the regression diffs file, if there is one
    my $diffs = "$outputdir/regression.diffs";
    if (-e $diffs)
    {
        print "=== dumping $diffs ===\n";
        print slurp_file($diffs);
        print "=== EOF ===\n";
    }
}
is($rc, 0, 'regression tests pass');
```

It builds a `pg_regress` command line by hand - the schedule from
`../regress/parallel_schedule`, the input directory from `../regress`,
`--max-concurrent-tests=20`, the host and port of the node it just created -
runs it with `system`, and if the status is non-zero prints the
`regression.diffs` file into the log. The last line is the whole test:
`is($rc, 0, 'regression tests pass')`.

So the two hundred and thirty one tests of the previous lesson are, from
here, a single `ok` line. That is the composition that makes both suites
worth having: `pg_regress` knows how to run a lot of SQL against one server,
`Cluster.pm` knows how to build a primary and a standby, and this script is
twelve lines of glue that gets the first run against the second. The thing it
is actually testing is not any individual SQL answer - it is that replaying
everything the regression suite does, through the WAL, onto a standby, leaves a
server that gives the same answers.

## One script in full

The simplest of the thirty three, in its entirety:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && wc -l contrib/vacuumlo/t/001_basic.pl && cat contrib/vacuumlo/t/001_basic.pl | expand -t 4
14 contrib/vacuumlo/t/001_basic.pl

# Copyright (c) 2021-2025, PostgreSQL Global Development Group

use strict;
use warnings FATAL => 'all';

use PostgreSQL::Test::Utils;
use Test::More;

program_help_ok('vacuumlo');
program_version_ok('vacuumlo');
program_options_handling_ok('vacuumlo');

done_testing();
```

Fourteen lines, three of them checks, and no server anywhere. `program_help_ok`
runs `vacuumlo --help`, `program_version_ok` runs `vacuumlo --version`, and
`program_options_handling_ok` runs it with an option that does not exist. That
is the floor every command line program in this project is held to, and the
reason it is a file rather than a convention is that a program which fails it
is broken in a way nobody would notice.

What one of those three actually does:

```console runnable
$ grep -n -A8 "^sub program_help_ok" /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/Utils.pm | expand -t 4 | cut -c1-96
927:sub program_help_ok
928-{
929-    local $Test::Builder::Level = $Test::Builder::Level + 1;
930-    my ($cmd) = @_;
931-    my ($stdout, $stderr);
932-    print("# Running: $cmd --help\n");
933-    my $result = IPC::Run::run [ $cmd, '--help' ],
934-      '>' => \$stdout,
935-      '2>' => \$stderr;
```

It bumps `$Test::Builder::Level` so the failure is reported at the caller's
line rather than inside the helper, prints a `# Running:` note, and then calls
`IPC::Run::run` with the command and capturing handles. Remember that call -
it is the reason nothing in this suite will run on this node.

## One that needs a cluster

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && sed -n 1,24p src/bin/pg_ctl/t/001_start_stop.pl | expand -t 4 | cut -c1-96

# Copyright (c) 2021-2025, PostgreSQL Global Development Group

use strict;
use warnings FATAL => 'all';

use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

my $tempdir = PostgreSQL::Test::Utils::tempdir;
my $tempdir_short = PostgreSQL::Test::Utils::tempdir_short;

program_help_ok('pg_ctl');
program_version_ok('pg_ctl');
program_options_handling_ok('pg_ctl');

command_exit_is([ 'pg_ctl', 'start', '--pgdata' => "$tempdir/nonexistent" ],
    1, 'pg_ctl start with nonexistent directory');

command_ok(
    [
        'pg_ctl', 'initdb',
        '--pgdata' => "$tempdir/data",
```

`pg_ctl`'s own suite starts with the same three program checks, then
`command_exit_is` on `pg_ctl start` against a directory that does not exist,
expecting 1, then `command_ok` on `pg_ctl initdb`. `tempdir` and
`tempdir_short` come from `Utils`: a temporary directory that is cleaned up
when the script ends, and a short one because a Unix socket path has a length
limit that a long temporary path will exceed.

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && printf "lines %s  Cluster calls %s  command helpers %s\n" "$(grep -c '' src/bin/pg_ctl/t/001_start_stop.pl)" "$(grep -c 'PostgreSQL::Test::Cluster' src/bin/pg_ctl/t/001_start_stop.pl)" "$(grep -cE 'command_(ok|fails|exit_is|like)' src/bin/pg_ctl/t/001_start_stop.pl)"
lines 120  Cluster calls 2  command helpers 10
```

A hundred and twenty lines, two mentions of `Cluster`, and ten of the
`command_` helpers. This is a program test that happens to need a data
directory, which is why it is in the Cluster half by one line.

## Cluster.pm

```console runnable
$ wc -l /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/Cluster.pm && printf "subs %s  documented methods %s\n" "$(grep -c '^sub ' /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/Cluster.pm)" "$(grep -c '^=item \$node->' /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/Cluster.pm)" && grep -n "^use " /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/Cluster.pm | expand -t 8
3885 /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/Cluster.pm
subs 93  documented methods 74
96:use strict;
97:use warnings FATAL => 'all';
99:use Carp;
100:use Config;
101:use Fcntl qw(:mode :flock :seek :DEFAULT);
102:use File::Basename;
103:use File::Path qw(rmtree mkpath);
104:use File::Spec;
105:use File::stat qw(stat);
106:use File::Temp ();
107:use IO::Socket::INET;
108:use IPC::Run;
109:use PostgreSQL::Version;
110:use PostgreSQL::Test::RecursiveCopy;
111:use Socket;
112:use Test::More;
113:use PostgreSQL::Test::Utils          ();
114:use PostgreSQL::Test::BackgroundPsql ();
115:use Text::ParseWords                 qw(shellwords);
116:use Time::HiRes                      qw(usleep);
117:use Scalar::Util                     qw(blessed);
3851:use parent -norequire, qw(PostgreSQL::Test::Cluster);
3879:use parent -norequire, qw(PostgreSQL::Test::Cluster::V_11);
```

Three thousand eight hundred and eighty five lines, ninety three subroutines,
seventy four documented methods. The `use` list is the dependency sheet, and
two entries on it decide this lesson: `IPC::Run` at line 108, and
`PostgreSQL::Version` at 109. The two `use parent` lines at the bottom are
subclasses for older server versions, which is how one script tests an upgrade
from 11 to 18.

The methods, filtered to the ones that name what this suite is for:

```console runnable
$ grep "^=item .node->" /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/Cluster.pm | sed "s/^=item .node->//" | grep -E "^(init|start|stop|restart|reload|kill9|promote|psql|safe_psql|poll_query_until|wait_for_catchup|corrupt_page_checksum|write_wal|backup|init_from_backup)\(" | paste -sd" " - | fold -w 94
init(...) backup(backup_name) init_from_backup(root_node, backup_name, %params) start(%params)
 => success_or_failure kill9() stop(mode) reload() restart() promote() safe_psql($dbname, $sql
) => stdout psql($dbname, $sql, %params) => psql_retval poll_query_until($dbname, $query [, $e
xpected ]) write_wal($tli, $lsn, $segment_size, $data) wait_for_catchup(standby_name, mode, ta
rget_lsn) corrupt_page_checksum(self, file, page_offset)
```

`init`, `start`, `stop`, `restart`, `reload`, `promote`, `backup`,
`init_from_backup`, `kill9`, `psql`, `safe_psql`, `poll_query_until`,
`wait_for_catchup`, `write_wal`, `corrupt_page_checksum`. Read that list as a
statement about what the regression suite cannot do, because not one of those
is reachable from a SQL script. Three of them are worth saying out loud:
`kill9` kills a postmaster with signal 9, `write_wal` writes arbitrary bytes
into a WAL segment, and `corrupt_page_checksum` damages a page on disk on
purpose.

```console runnable
$ grep -n -A6 "^=item \$node->kill9()" /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/Cluster.pm | expand -t 4
1167:=item $node->kill9()
1168-
1169-Send SIGKILL (signal 9) to the postmaster.
1170-
1171-Note: if the node is already known stopped, this does nothing.
1172-However, if we think it's running and it's not, it's important for
1173-this to fail.  Otherwise, tests might fail to detect server crashes.
```

And the note under `kill9` is a small lesson in testing: if the node is already
known stopped this does nothing, but if we think it is running and it is not,
it is important for this to fail - otherwise tests might fail to detect server
crashes. A helper that silently succeeded when the server was already dead
would turn a crash into a pass.

## A node, a port, a timeout and a log

Three details of how a script gets a server to itself.

```console runnable
$ grep -n -A8 "^=item PostgreSQL::Test::Cluster->new" /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/Cluster.pm | expand -t 4 | cut -c1-96 && grep -n "timeout_default\|PG_TEST_TIMEOUT_DEFAULT" /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/Utils.pm | head -4 | expand -t 8 | cut -c1-96
1528:=item PostgreSQL::Test::Cluster->new(node_name, %params)
1529-
1530-Build a new object of class C<PostgreSQL::Test::Cluster> (or of a subclass, if you have
1531-one), assigning a free port number.  Remembers the node, to prevent its port
1532-number from being reused for another node, and to ensure that it gets
1533-shut down when the test script exits.
1534-
1535-=over
1536-
102:our ($windows_os, $is_msys2, $use_unix_sockets, $timeout_default,
172:    $timeout_default = $ENV{PG_TEST_TIMEOUT_DEFAULT};
173:    $timeout_default = 180
174:      if not defined $timeout_default or $timeout_default eq '';
```

`Cluster->new` assigns a free port number, remembers the node so the port is
not reused by another node in the same script, and arranges for it to be shut
down when the script exits. That is the answer to how sixty four directories
of tests run in parallel without colliding: each node picks a port at run time
and the module tracks them. And `Utils` reads `PG_TEST_TIMEOUT_DEFAULT` from
the environment, defaulting to 180 seconds, which is the timeout on every wait
in the suite - a loaded machine raises it rather than losing to spurious
failures.

Where the output goes:

```console runnable
$ grep -n "log_path\|test_logfile\|SimpleTee" /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/Utils.pm | sed -n 1,8p | expand -t 8 | cut -c1-96 && sed -n "4,17p" /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/SimpleTee.pm | expand -t 4
60:use PostgreSQL::Test::SimpleTee;
103:    $tmp_check, $log_path, $test_logfile);
211:    $log_path = $ENV{TESTLOGDIR} ? "$ENV{TESTLOGDIR}" : "log";
214:    mkdir $log_path;
217:    $test_logfile = basename($0);
218:    $test_logfile =~ s/\.[^.]+$//;
219:    $test_logfile = "$log_path/regress_log_$test_logfile";
220:    open my $testlog, '>', $test_logfile
# A simple 'tee' implementation, using perl tie.
#
# Whenever you print to the handle, it gets forwarded to a list of
# handles. The list of output filehandles is passed to the constructor.
#
# This is similar to IO::Tee, but only used for output. Only the PRINT
# method is currently implemented; that's all we need. We don't want to
# depend on IO::Tee just for this.

# The package is enhanced to add timestamp and elapsed time decorations to
# the log file traces sent through this interface from Test::More functions
# (ok, is, note, diag etc.). Elapsed time is shown as the time since the last
# log trace.
```

`Utils` reads `TESTLOGDIR` from the environment or falls back to `log`, makes
that directory, takes the script's own base name, strips the extension, and
opens `log/regress_log_<name>`. Then it ties standard output and standard
error to `SimpleTee`, whose header explains itself: a tee using Perl's `tie`,
forwarding every print to a list of handles, enhanced to add a timestamp and
an elapsed time to the log file traces. So every `ok`, `is`, `note` and `diag`
in the suite goes to two places at once - the stream the harness reads, and a
timestamped log file named after the script. That is why the project's own
README says to look in `tmp_check/log` when a test fails rather than at the
terminal.

How often the dangerous methods are actually used:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && for M in kill9 promote corrupt_page_checksum write_wal init_from_backup wait_for_catchup background_psql; do printf "%-24s %s scripts\n" "->$M" "$(grep -rl -- "->$M(" --include="*.pl" src contrib 2>/dev/null | grep -c '')"; done
->kill9                  1 scripts
->promote                1 scripts
->corrupt_page_checksum  3 scripts
->write_wal              3 scripts
->init_from_backup       58 scripts
->wait_for_catchup       60 scripts
->background_psql        28 scripts
```

`kill9` in one script, `promote` in one, `corrupt_page_checksum` in three,
`write_wal` in three - and then `init_from_backup` in fifty eight,
`wait_for_catchup` in sixty, `background_psql` in twenty eight. The rare ones
are the ones people quote and the common ones are the suite's real work:
make a backup, make a node from it, wait for it to catch up, and hold a
session open while something else happens.

## What the package ships

The previous lesson found that the packaged install ships the harness and not
the tests. Here is the Perl half of it.

```console runnable
$ ls /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/ /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/*.pm | sed "s|/usr/lib/postgresql/18/lib/pgxs/src/test/perl/||" | paste -sd" " - | fold -w 94 && printf "modules that use IPC::Run: %s\n" "$(grep -l "IPC::Run" /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/*.pm /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/*.pm | sed "s|.*/||" | paste -sd' ' -)"
PostgreSQL/Version.pm  PostgreSQL/Test/: AdjustDump.pm AdjustUpgrade.pm BackgroundPsql.pm Clus
ter.pm Kerberos.pm RecursiveCopy.pm SimpleTee.pm Utils.pm
modules that use IPC::Run: BackgroundPsql.pm Cluster.pm Utils.pm
```

Nine modules under the packaged `pgxs` directory: `Version` beside a `Test`
directory holding `AdjustDump`, `AdjustUpgrade`, `BackgroundPsql`, `Cluster`,
`Kerberos`, `RecursiveCopy`, `SimpleTee` and `Utils`. Three of them use
`IPC::Run`, which is the fact the next section turns on.

```console runnable
$ for M in PostgreSQL::Version PostgreSQL::Test::SimpleTee PostgreSQL::Test::RecursiveCopy PostgreSQL::Test::AdjustDump PostgreSQL::Test::AdjustUpgrade PostgreSQL::Test::Utils PostgreSQL::Test::Cluster PostgreSQL::Test::BackgroundPsql PostgreSQL::Test::Kerberos; do if perl -I/usr/lib/postgresql/18/lib/pgxs/src/test/perl -M$M -e 1 > /tmp/tp-m.log 2>&1; then printf "%-38s loads\n" "$M"; else printf "%-38s fails: %s\n" "$M" "$(head -1 /tmp/tp-m.log | sed -E "s/ in @INC.*//")"; fi; done
PostgreSQL::Version                    loads
PostgreSQL::Test::SimpleTee            loads
PostgreSQL::Test::RecursiveCopy        loads
PostgreSQL::Test::AdjustDump           loads
PostgreSQL::Test::AdjustUpgrade        loads
PostgreSQL::Test::Utils                fails: Can't locate IPC/Run.pm
PostgreSQL::Test::Cluster              fails: Can't locate IPC/Run.pm
PostgreSQL::Test::BackgroundPsql       fails: Can't locate IPC/Run.pm
PostgreSQL::Test::Kerberos             fails: Can't locate IPC/Run.pm
```

Five of the nine load on this node and four do not, and the four are exactly
the three that use `IPC::Run` plus `Kerberos`, which uses `Utils`. The error
is the same every time: `Can't locate IPC/Run.pm`. So the harness is installed
and half of it is inert.

What the project says about its own harness, from the tree rather than the
website:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && sed -n "1,24p" src/test/perl/README | expand -t 4
Perl-based TAP tests
====================

src/test/perl/ contains shared infrastructure that's used by Perl-based tests
across the source tree, particularly tests in src/bin and src/test. It's used
to drive tests for backup and restore, replication, etc - anything that can't
really be expressed using pg_regress or the isolation test framework.

The tests are invoked via perl's 'prove' command, wrapped in PostgreSQL
makefiles to handle instance setup etc. See the $(prove_check) and
$(prove_installcheck) targets in Makefile.global. By default every test in the
t/ subdirectory is run. Individual test(s) can be run instead by passing
something like PROVE_TESTS="t/001_testname.pl t/002_othertestname.pl" to make.

By default, to keep the noise low during runs, we do not set any flags via
PROVE_FLAGS, but this can be done on the 'make' command line if desired, eg:

make check-world PROVE_FLAGS='--verbose'

When a test fails, the terminal output from 'prove' is usually not sufficient
to diagnose the problem.  Look into the log files that are left under
tmp_check/log/ to get more info.  Files named 'regress_log_XXX' are log
output from the perl test scripts themselves, and should be examined first.
Other files are postmaster logs, and may be helpful as additional data.
```

Shared infrastructure used by Perl based tests across the source tree,
particularly in `src/bin` and `src/test`, to drive tests for backup and
restore, replication, and - the phrase that matters - anything that can't
really be expressed using `pg_regress` or the isolation test framework. Then
the three operational facts: tests are invoked through `prove` wrapped in
makefiles, `PROVE_TESTS` runs a subset, and when a test fails the terminal
output from `prove` is usually not sufficient so look at
`tmp_check/log/regress_log_XXX` first.

And the helper vocabulary those tests are written in:

```console runnable
$ printf "documented items %s\n" "$(grep -c "^=item" /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/Utils.pm)" && grep "^=item" /usr/lib/postgresql/18/lib/pgxs/src/test/perl/PostgreSQL/Test/Utils.pm | sed "s/^=item //" | grep -E "^(command|program)_" | paste -sd" " - | fold -w 94
documented items 39
command_ok(cmd, test_name) command_fails(cmd, test_name) command_exit_is(cmd, expected, test_n
ame) program_help_ok(cmd) program_version_ok(cmd) program_options_handling_ok(cmd) command_lik
e(cmd, expected_stdout, test_name) command_like_safe(cmd, expected_stdout, test_name) command_
fails_like(cmd, expected_stderr, test_name) command_ok_or_fails_like(cmd, expected_stdout, exp
ected_stderr, test_name) command_checks_all(cmd, ret, out, err, test_name)
```

Thirty nine documented items in `Utils`, eleven of them the `command_` and
`program_` family: `command_ok`, `command_fails`, `command_exit_is`,
`program_help_ok`, `program_version_ok`, `program_options_handling_ok`,
`command_like`, `command_like_safe`, `command_fails_like`,
`command_ok_or_fails_like`, and `command_checks_all`. Every one of them runs a
program and asserts something about how it ended. That list is the interface a
test of a command line program is written against, and there is nothing like
it anywhere in the regression suite.

## Why this node cannot run them

The suite is in the tree, the harness is installed, `prove` works, and our own
tests ran. So the obvious next step is to configure a build with the suite
turned on:

```console runnable
$ mkdir -p /home/learner/lab/tp/try && cd /home/learner/lab/tp/try && /home/learner/lab/tp/postgresql-18.6/configure --enable-tap-tests > conf.log 2>&1; echo "[exit $?]"; printf "checking lines %s\n" "$(grep -c '^checking' conf.log)"; tail -3 conf.log | cut -c1-200
[exit 1]
checking lines 320
checking for Perl modules required for TAP tests... Can't locate IPC/Run.pm in @INC (you may need to install the IPC::Run module) (@INC entries checked: /etc/perl /usr/local/lib/aarch64-linux-gnu/perl
BEGIN failed--compilation aborted at /home/learner/lab/tp/postgresql-18.6/config/check_modules.pl line 14.
configure: error: Additional Perl modules are required to run TAP tests
```

Exit 1, after three hundred and twenty checks. The last three lines say it:
`checking for Perl modules required for TAP tests...` followed by
`Can't locate IPC/Run.pm`, `BEGIN failed--compilation aborted at
config/check_modules.pl line 14`, and `configure: error: Additional Perl
modules are required to run TAP tests`.

```console runnable
$ cd /home/learner/lab/tp/try && grep -n "Perl modules" conf.log | cut -c1-96 && ls -1 && printf "source tree configured: %s\n" "$(if [ -f /home/learner/lab/tp/postgresql-18.6/src/Makefile.global ]; then echo yes; else echo no; fi)"
65:checking whether to build Perl modules... no
324:checking for Perl modules required for TAP tests... Can't locate IPC/Run.pm in @INC (you may
326:configure: error: Additional Perl modules are required to run TAP tests
conf.log
config.log
source tree configured: no
```

Two files left in the directory it ran in, and the source tree is still not
configured, because `configure` writes only where it was run - the same
property the build lesson used, and the reason a failed attempt costs nothing.
There is also a second `Perl modules` line, at 65: `checking whether to build
Perl modules... no`. Two different questions with similar names - whether to
build PL/Perl, and whether the Perl modules needed to run the tests are
present - and only the second one is fatal.

The option and the script behind it:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && grep -n "enable-tap-tests" configure | head -2 | expand -t 8 | cut -c1-96 && echo "--- and the script it runs" && grep -n "" config/check_modules.pl | expand -t 4
1554:  --enable-tap-tests      enable TAP tests (requires Perl and IPC::Run)
3646:# Check whether --enable-tap-tests was given.
--- and the script it runs
1:
2:# Copyright (c) 2024-2025, PostgreSQL Global Development Group
3:
4:#
5:# Verify that required Perl modules are available,
6:# in at least the required minimum versions.
7:# (The required minimum versions are all quite ancient now,
8:# but specify them anyway for documentation's sake.)
9:#
10:use strict;
11:use warnings FATAL => 'all';
12:use Config;
13:
14:use IPC::Run 0.79;
15:
16:# Test::More and Time::HiRes are supposed to be part of core Perl,
17:# but some distros omit them in a minimal installation.
18:use Test::More 0.98;
19:use Time::HiRes 1.52;
20:
21:# While here, we might as well report exactly what versions we found.
22:diag("IPC::Run::VERSION: $IPC::Run::VERSION");
23:diag("Test::More::VERSION: $Test::More::VERSION");
24:diag("Time::HiRes::VERSION: $Time::HiRes::VERSION");
25:
26:# Check that if prove is using msys perl it is for an msys target
27:ok( ($ENV{__CONFIG_HOST_OS__} || "") eq 'msys',
28: "Msys perl used for correct target") if $Config{osname} eq 'msys';
29:ok(1);
30:done_testing();
```

The help text says it outright: `enable TAP tests (requires Perl and
IPC::Run)`. And `config/check_modules.pl` is thirty lines that `use IPC::Run
0.79`, `use Test::More 0.98` and `use Time::HiRes 1.52`, report the three
versions through `diag`, and end with `ok(1)` and `done_testing()`.

Which is the joke worth noticing: the script that checks whether this build can
run TAP tests is itself a TAP test. It fails at line 14, on the `use`, before
it can print a single result - so `configure` does not get a `not ok`, it gets
a Perl compilation error, which is why the message you see is four lines of
Perl noise with the answer on the first one.

The manual says the same thing in a sentence:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && sed -n "830,870p" doc/src/sgml/regress.sgml | sed "s/<[^>]*>//g" | expand -t 4 | grep -v "^[ ]*$" | head -18
   TAP Tests
    Various tests, particularly the client program tests
    under src/bin, use the Perl TAP tools and are run
    using the Perl testing program prove.  You can pass
    command-line options to prove by setting
    the make variable PROVE_FLAGS, for example:
make -C src/bin check PROVE_FLAGS='--timer'
    See the manual page of prove for more information.
    The make variable PROVE_TESTS
    can be used to define a whitespace-separated list of paths relative
    to the Makefile invoking prove
    to run the specified subset of tests instead of the default
    t/*.pl.  For example:
make check PROVE_TESTS='t/001_test1.pl t/003_test3.pl'
    The TAP tests require the Perl module IPC::Run.
    This module is available from
    CPAN
    or an operating system package.
```

`PROVE_FLAGS` passes options to `prove`, `PROVE_TESTS` selects a subset
instead of the default `t/*.pl`, and `The TAP tests require the Perl module
IPC::Run`, available from CPAN or an operating system package. On this node it
is neither, and the image has no package lists at all, so there is nothing to
install it from. That is the end of the road, and it is the honest end: the
rest of this lesson reads the suite rather than running it.

`IPC::Run` matters this much because of what the suite does. Every helper in
the `command_` family starts a program, feeds it input, collects its standard
output and its standard error separately, and waits for it. `Cluster.pm` holds
psql sessions open in the background and pumps data into them. None of that is
what Perl's own `system` or backticks give you - they give you an exit status
or a lump of combined output - so the suite needs a process control library,
and that library is the dependency.

## What make does with prove

The suite is run by `make`, and the recipe is one definition:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && sed -n "/^define prove_check/,/^endef/p" src/Makefile.global.in | expand -t 8 | cut -c1-110
define prove_check
echo "# +++ tap check in $(subdir) +++" && \
rm -rf '$(CURDIR)'/tmp_check && \
$(MKDIR_P) '$(CURDIR)'/tmp_check && \
cd $(srcdir) && \
   TESTLOGDIR='$(CURDIR)/tmp_check/log' \
   TESTDATADIR='$(CURDIR)/tmp_check' \
   $(with_temp_install) \
   PGPORT='6$(DEF_PGPORT)' top_builddir='$(CURDIR)/$(top_builddir)' \
   PG_REGRESS='$(CURDIR)/$(top_builddir)/src/test/regress/pg_regress' \
   share_contrib_dir='$(abs_top_builddir)/tmp_install$(datadir)/$(datamoduledir)' \
   $(PROVE) $(PG_PROVE_FLAGS) $(PROVE_FLAGS) $(if $(PROVE_TESTS),$(PROVE_TESTS),t/*.pl)
endef
```

Thirteen lines. It announces itself with `# +++ tap check in <subdir> +++`,
removes and recreates `tmp_check`, changes to the source directory, and then
sets environment variables for the run: `TESTLOGDIR` and `TESTDATADIR` -
which are the two variables `Utils` read in an earlier section - then
`with_temp_install`, which is the same temporary install the regression suite
uses, then `PGPORT`, `top_builddir`, `PG_REGRESS` and `share_contrib_dir`.
Then it runs `prove`.

`PG_REGRESS` is the one to notice: the TAP machinery hands every script the
path to `pg_regress`, which is how `027_stream_regress.pl` had a program to
invoke.

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && grep -n "^PROVE = \|^PG_PROVE_FLAGS\|^PROVE_FLAGS" src/Makefile.global.in | expand -t 8 && grep -n "default_port=5432" configure.ac | head -1 && printf "so the TAP port is 6 followed by the default port\n"
454:PROVE = @PROVE@
457:PG_PROVE_FLAGS = -I $(top_srcdir)/src/test/perl/ -I $(srcdir)
459:PROVE_FLAGS =
159:             [default_port=5432])
so the TAP port is 6 followed by the default port
```

`PROVE` is filled in by `configure`. `PG_PROVE_FLAGS` puts two directories on
the include path - `src/test/perl`, which is where the modules live, and the
test's own directory. `PROVE_FLAGS` is empty by default, which the README
already explained: keep the noise low, and let the person running it ask for
more.

And `PGPORT='6$(DEF_PGPORT)'`, with `default_port=5432` from `configure.ac`,
is a port by string concatenation: 6 followed by 5432 is 65432. Compare that
with the regression suite's temporary port from the previous lesson, which was
computed by masking the version number into the top of the range and came out
at 65318. Two suites, two schemes, both arriving near the top of the port
range so that neither collides with a real server.

The other target:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && sed -n "/^define prove_check/,/^endef/p" src/Makefile.global.in > /tmp/tp-a.txt && sed -n "/^define prove_installcheck/,/^endef/p" src/Makefile.global.in | sed -n "1,/^endef/p" > /tmp/tp-b.txt && diff /tmp/tp-a.txt /tmp/tp-b.txt | expand -t 8 | cut -c1-110; true
1,2c1,2
< define prove_check
< echo "# +++ tap check in $(subdir) +++" && \
---
> define prove_installcheck
> echo "# +++ tap install-check in $(subdir) +++" && \
8c8
<    $(with_temp_install) \
---
>    PATH="$(bindir):$(CURDIR):$$PATH" \
11c11
<    share_contrib_dir='$(abs_top_builddir)/tmp_install$(datadir)/$(datamoduledir)' \
---
>    share_contrib_dir='$(DESTDIR)$(datadir)/$(datamoduledir)' \
```

Four lines differ, and they are the whole difference between the two. The
announcement says `install-check` instead of `check`. The temporary install is
replaced by putting `$(bindir)` on the PATH, so the tests run against the
server that is already installed. And `share_contrib_dir` points at the real
installed directory instead of the one inside `tmp_install`. Everything else -
the log directory, the port, `PG_REGRESS`, the flags - is identical. The same
pattern as `check` against `installcheck` in the previous lesson, and for the
same reason: a developer tests what they built, a packager tests what they
installed.

## The suites that are not run by default

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && grep -n "PG_TEST_EXTRA" src/Makefile.global.in | expand -t 8 && sed -n "255,266p" doc/src/sgml/regress.sgml | sed "s/<[^>]*>//g" | expand -t 4 | grep -v "^[ ]*$"
662:# Store any configure-time setting for PG_TEST_EXTRA, but let environment
668:PG_TEST_EXTRA ?= @PG_TEST_EXTRA@
669:export PG_TEST_EXTRA
   Some test suites are not run by default, either because they are not secure
   to run on a multiuser system, because they require special software or
   because they are resource intensive.  You can decide which test suites to
   run additionally by setting the make or environment
   variable PG_TEST_EXTRA to a whitespace-separated list,
   for example:
make check-world PG_TEST_EXTRA='kerberos ldap ssl load_balance libpq_encryption'
   The following values are currently supported:
```

`PG_TEST_EXTRA` is read from the environment, with a `?=` so a configure time
setting is a default the environment can override, and it is exported so every
script sees it. The manual's reason is three clauses: not secure to run on a
multiuser system, requires special software, or resource intensive.

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && printf "the supported values: %s\n" "$(sed -n "263,375p" doc/src/sgml/regress.sgml | sed "s/<[^>]*>//g" | grep -E "^ +[a-z_]+ *$" | sed -E "s/^ +//; s/ +$//" | paste -sd" " -)" && xargs -a /tmp/tp-all.txt grep -hF -e skip_all | sed -E "s/^[[:space:]]+//" | sort | uniq -c | sort -rn | head -6 | expand -t 4
the supported values: kerberos ldap libpq_encryption load_balance oauth regress_dump_restore sepgsql ssl wal_consistency_checking xid_wraparound
     24 plan skip_all =>
     11 plan skip_all => 'Injection points not supported by this build';
      9 plan skip_all => 'Extension injection_points not installed';
      4 plan skip_all => 'OpenSSL not supported by this build';
      4 plan skip_all => "test xid_wraparound not enabled in PG_TEST_EXTRA";
      3 plan skip_all => 'LDAP not supported by this build';
```

Ten values: `kerberos`, `ldap`, `libpq_encryption`, `load_balance`, `oauth`,
`regress_dump_restore`, `sepgsql`, `ssl`, `wal_consistency_checking` and
`xid_wraparound`. And then the `skip_all` lines of the suite itself, which is
how a script finds out it cannot run: twenty four of them compute the reason
rather than writing it inline, eleven say `Injection points not supported by
this build`, nine say `Extension injection_points not installed`, four say
`OpenSSL not supported by this build`, four say
`test xid_wraparound not enabled in PG_TEST_EXTRA` and three say `LDAP not
supported by this build`.

Read those together and the design is clear. A suite that needs a Kerberos
server cannot be run by default, because setting one up is not something a
build should do to your machine. A suite that needs a feature this build does
not have skips itself by asking the server. And the mechanism for both is the
same `plan skip_all` our own ten line script used.

## The build that did run them

One last reading, and it is the surprise of the lesson.

```console runnable
$ pg_config --configure | tr " " "\n" | grep -iE "tap|prove" && printf "TAP scripts installed on this node: %s\n" "$(find /usr -path '*/t/*.pl' 2>/dev/null | grep -c '')" && ls /usr/lib/postgresql/18/lib/pgxs/src/test/perl/.. | paste -sd" " -
'PROVE=/usr/bin/prove'
'--enable-tap-tests'
TAP scripts installed on this node: 0
isolation perl regress
```

The packaged server on this node was built with `--enable-tap-tests`, and
`PROVE=/usr/bin/prove` was recorded beside it. So the machine that built this
package had `IPC::Run`, ran these tests, and shipped the result to a machine
that cannot. Then: nought TAP scripts installed anywhere under `/usr`, and the
installed `src/test` directory holds three entries - `isolation`, `perl` and
`regress` - which are the harnesses with none of the tests.

That is the complete answer to where the suite went. The tests ran at build
time, on the packager's machine, as a gate on the package you installed. They
are not shipped because nobody would run them against a packaged server, and
the thing that is shipped is the machinery an out of tree extension needs to
write tests of its own in the same style.

How many places invoke it:

```console runnable
$ cd /home/learner/lab/tp/postgresql-18.6 && printf "makefiles that call prove_check: %s\n" "$(grep -rl --include="Makefile*" prove_check . | grep -c '')" && grep -rl --include="Makefile*" prove_check . | sed "s|^\./||" | sort | head -8 | paste -sd" " - | fold -w 94 && grep -n "check-world\|installcheck-world" GNUmakefile.in | expand -t 8 | cut -c1-110
makefiles that call prove_check: 34
src/Makefile.global.in src/bin/initdb/Makefile src/bin/pg_amcheck/Makefile src/bin/pg_archivec
leanup/Makefile src/bin/pg_basebackup/Makefile src/bin/pg_checksums/Makefile src/bin/pg_combin
ebackup/Makefile src/bin/pg_config/Makefile
71:$(call recurse,check-world,src/test src/pl src/interfaces contrib src/bin src/tools/pg_bsd_indent,check)
74:$(call recurse,installcheck-world,src/test src/pl src/interfaces contrib src/bin,installcheck)
137:.PHONY: dist distcheck docs install-docs world check-world install-world installcheck-world headerscheck c
```

Thirty four makefiles mention `prove_check`: one is the definition in
`Makefile.global.in` and the other thirty three are the directories that have
a `t` directory and want it run. And the two `recurse` lines at the top of
`GNUmakefile.in` are how one command reaches all of them - `check-world`
recursing into `src/test`, `src/pl`, `src/interfaces`, `contrib`, `src/bin`
and `src/tools/pg_bsd_indent` with the `check` target, and `installcheck-world`
doing the same with `installcheck`. The difference between `make check` and
`make check-world` is those two lines: the first runs the regression suite in
one directory, the second runs every suite in the tree, both kinds.

## The other two engines

```console runnable
$ for P2 in mysql-test-run.pl mysqltest mysqlcheck mysqlslap; do printf "%-20s %s\n" "$P2" "$(command -v $P2 || echo MISSING)"; done && printf "mysql test packages installed %s\n" "$(dpkg -l 2>/dev/null | grep -c "mysql.*test")"
mysql-test-run.pl    MISSING
mysqltest            MISSING
mysqlcheck           /usr/bin/mysqlcheck
mysqlslap            /usr/bin/mysqlslap
mysql test packages installed 0
```

The other server engine has a developer test suite, and this image installs
none of it: neither `mysql-test-run.pl` - its equivalent of `prove_check`, a
Perl program too - nor `mysqltest`, its equivalent of `pg_regress`, and nought
packages whose names suggest tests. What it does install is `mysqlcheck` and
`mysqlslap`, which check and load stored data rather than testing the engine's
behaviour.

```console runnable
$ printf "compile options %s  mentioning a test %s  mentioning debug %s\n" "$(sqlite3 :memory: 'pragma compile_options' | grep -c '')" "$(sqlite3 :memory: 'pragma compile_options' | grep -i -c test)" "$(sqlite3 :memory: 'pragma compile_options' | grep -i -c debug)"
compile options 59  mentioning a test 0  mentioning debug 0
```

The file based engine reports fifty nine compile options and nought of them
mention a test or a debug build, which is the same answer the previous lesson
got: that engine's own test suite is famously large and entirely outside the
amalgamation it ships.

```console runnable
$ for P3 in pg_amcheck pg_checksums pg_verifybackup pg_waldump; do printf "%-18s %s\n" "$P3" "$(command -v $P3 > /dev/null && echo present || echo MISSING)"; done
pg_amcheck         present
pg_checksums       present
pg_verifybackup    present
pg_waldump         present
```

And this server installs four programs of that other kind: `pg_amcheck`,
`pg_checksums`, `pg_verifybackup` and `pg_waldump`. All four inspect data or
WAL rather than testing the server, and `pg_amcheck` and `pg_verifybackup` each
have a TAP suite of their own in the tree - which is the loop closing, because
a program whose job is to check your data is exactly the kind of program whose
own correctness has to be tested by starting a server, damaging something on
purpose and seeing whether it noticed.

Which is the whole argument of this lesson in one sentence. The regression
suite asks what a server answers. The TAP suite asks what happens when you
kill it, restart it, back it up, corrupt a page, run its programs against the
result and compare two servers with each other. Those are different questions
and they need different machinery, and the machinery for the second is a
protocol made of six line formats, a harness that came with Perl, and three
thousand eight hundred lines of Perl that knows how to build a cluster.

## Clearing up

```console runnable
$ cd /home/learner/lab/tp && rm -rf /home/learner/lab/tp/mine try && printf "left in the lab: %s\n" "$(ls | paste -sd' ' -)" && pgrep -c -x postgres
left in the lab: postgresql-18.6 postgresql-18.6.tar.gz
9
```

The two scratch directories are gone, the tree and the tarball are left for the
next lesson, and the course cluster's nine processes were never touched -
nothing in this lesson started a server, because the module that starts one
would not load.

```quiz
id: q-tp-todo-exit
question: A script printed `not ok 1 - this failure is expected # TODO not implemented yet` and then `1..2`, and the process exited with status nought while `prove` said `All tests successful`. What makes a `not ok` line harmless here?
options:
  - text: The TODO directive, which marks the failure as expected so the harness counts it without failing the run
    correct: true
    explain: A directive is the text after a `#` on a result line. `# TODO` tells the harness this check is known to fail, so it is reported and not counted against the run - which is how a test written before the fix it tests for can be committed. The `# skip` directive on the second line works the same way for a check that was not run at all.
  - text: The fact that only one of the two checks failed, which is under the harness's failure threshold
    why: There is no threshold. The failing test in the earlier section was one of three and the run failed, with `Result` reading `FAIL` and exit status 1.
  - text: The trailing `1..2` plan, which declares the run complete whatever the results were
    why: The plan says how many results to expect, not whether they passed. The three-check failure printed its plan too and still failed.
  - text: The `prove` summary, which only reports a failure when the script's exit status is non-zero
    why: Inverted. The exit status was nought because the TODO directive made `Test::More` treat the failure as expected, so the directive is the cause and the status is the consequence.
```

```quiz
id: q-tp-note-diag
question: One script called both `note` and `diag`. Reading its standard output alone showed the note and not the diagnostic, and running it under `prove` showed the diagnostic on the terminal and not the note. What is the difference between the two functions?
options:
  - text: Standard output for `note`, which joins the TAP stream, and standard error for `diag`, which bypasses the harness and reaches the terminal
    correct: true
    explain: Both print a `#` comment, so a TAP reader ignores either. The stream they print to is what decides who sees them. The harness swallows standard output and summarises it, and passes standard error straight through - so a message for the log goes through `note` and a message for the person running the suite right now goes through `diag`.
  - text: The note is only printed when the harness is run with `-v`, and the diagnostic is printed always
    why: The note appeared in the plain `perl` run with no harness and no flags at all. What `-v` changes is whether `prove` relays standard output, not whether the script writes it.
  - text: The note attaches to the preceding result and the diagnostic attaches to the following one
    why: Neither attaches to anything. They are comment lines in the order they were printed, and `Test::More` does not associate them with a result number.
  - text: The diagnostic fails the test it is called from and the note does not
    why: Neither changes any result. The run that printed the diagnostic reported `All tests successful` and exited nought.
```

```quiz
id: q-tp-bail
question: A script printed `ok 1`, then `Bail out!  the server would not start`, and exited 255. `prove` reported a parse error naming `No plan found in TAP output`, and then `FAILED--Further testing stopped`. What did the bail out achieve that a `not ok` would not?
options:
  - text: It abandoned the whole run rather than this one file, because it says that continuing is pointless rather than that one check was wrong
    correct: true
    explain: The line `FAILED--Further testing stopped` is `prove` giving up on every file still queued. A `not ok` records one wrong answer and the harness moves to the next file, which is right when the next file can still run and wrong when the thing that failed was the cluster every later file needs. The parse error is the second half of the message - the stream ended with no plan, so the harness knows it was cut short rather than finished.
  - text: It reported a failure that the exit status alone would have hidden
    why: The exit status was 255, which a harness reading nothing but status would have called a failure. The bail out is about scope, not visibility.
  - text: It made the harness re-run the file to confirm the failure
    why: Nothing in the output is a second attempt, and `prove` has no retry behaviour. `Files=1, Tests=1` is one run of one file.
  - text: It suppressed the diagnostics so the log would show only the reason
    why: A bail out prints its reason and nothing else because the script stopped, not because anything was suppressed. The three-check failure printed four diagnostic lines and no bail out.
```

```quiz
id: q-tp-done-testing
question: Of the two hundred and sixty two scripts, two hundred and sixty one call `done_testing` and nought declare an up-front plan with `use Test::More tests => N`. Why would a suite of this kind choose the trailing plan everywhere?
options:
  - text: Because a script that orchestrates servers cannot know its result count in advance, since a step that skips changes it
    correct: true
    explain: Forty nine of these scripts can skip the whole file and many skip individual checks on a feature this build lacks, so the number of results depends on what the machine has. An up-front plan would have to be edited for every added check and would be wrong on any machine that skipped one. The trailing plan is computed from what actually ran.
  - text: Because an up-front plan is not valid TAP and the harness would reject it
    why: It is valid, and the lesson ran one - `use Test::More tests => 2` printed `1..2` first and `prove` accepted it. The project chose not to use it rather than being unable to.
  - text: Because `done_testing` reports a shortfall when the script dies early and an up-front plan cannot
    why: Backwards. An up-front plan is the stronger of the two for exactly that case, because a script that dies after one of two declared results leaves the shortfall visible, while a trailing `done_testing` never runs at all.
  - text: Because the harness counts files rather than results, so the plan line is only a formality
    why: It counts both - `Files=3, Tests=5` in one run here. A missing or wrong plan is a parse error, as the bail out showed.
```

```quiz
id: q-tp-oauth-script
question: One of the two hundred and sixty two scripts has no `done_testing` and no `plan`. It is twenty four lines long, it takes `Test::More`'s own output handles, and it hands them to the standard output and standard error of a C program called `oauth_tests`. Where do its `ok` lines and its plan come from?
options:
  - text: From the C program, which prints TAP itself, with the Perl script existing only to route that output through the harness's logging
    correct: true
    explain: The script's own comment says it defers entirely to the executable. Because the handles it passes are the ones `Test::More` would print to, everything the C program writes is tied to the same log file and the same stream the harness reads. It is the same arrangement as `pg_regress`, which has its own `plan` and `note` macros, one level down.
  - text: From `prove`, which synthesises a plan for any script that produced results without one
    why: It synthesises nothing. A stream with no plan is the parse error the bail out produced - `No plan found in TAP output`.
  - text: From `Test::More`, which plans automatically when a script exits without calling `done_testing`
    why: Then the other two hundred and sixty one calls would be unnecessary. A script that exits with no plan and no `done_testing` produces an incomplete stream.
  - text: From the makefile, which appends a plan line after each script's output
    why: The makefile sets environment variables and runs `prove`. Nothing in `prove_check` edits a script's output.
```

```quiz
id: q-tp-cluster-utils
question: Two hundred and twenty nine of the scripts use `PostgreSQL::Test::Cluster` and thirty three use `PostgreSQL::Test::Utils` without it, and those two numbers add to two hundred and sixty two exactly. What does that split tell you about the suite?
options:
  - text: Every script is either one that builds and runs a server of its own, or one that only runs a program and checks what it printed
    correct: true
    explain: There is no third kind and no script that uses neither. `Cluster` is what gives you `init`, `start`, `safe_psql` and `wait_for_catchup`; `Utils` alone gives you the `command_` and `program_` helpers. The thirty three are mostly named `001_basic.pl` and assert that a program's `--help`, `--version` and bad-option handling work.
  - text: Thirty three of the scripts are broken, because a test with no cluster cannot test a database
    why: They test the command line programs, which is a third of what this suite exists for. `vacuumlo`'s whole suite is fourteen lines and needs no server because `--help` needs no server.
  - text: Two hundred and twenty nine scripts cannot run without a server already running on the node
    why: The opposite - `Cluster` builds its own server on a port it allocated, which is why these tests can run in parallel. A test that needed an existing server would be an `installcheck` test.
  - text: The thirty three are the ones gated behind `PG_TEST_EXTRA`
    why: Different division. Forty nine scripts can skip themselves and their reasons are mostly missing build features, not the absence of a cluster.
```

```quiz
id: q-tp-check-modules
question: Running `configure --enable-tap-tests` exited 1 with `Can't locate IPC/Run.pm` and `BEGIN failed--compilation aborted at config/check_modules.pl line 14`, rather than with a `not ok` line. What does that shape of failure tell you about the check?
options:
  - text: The check is itself a TAP test, and it died on its `use` line before it could produce a single result
    correct: true
    explain: The script `config/check_modules.pl` is thirty lines that `use IPC::Run 0.79`, `use Test::More 0.98` and `use Time::HiRes 1.52`, report the versions through `diag`, and end with `ok(1)` and `done_testing()`. A `use` is compiled before anything runs, so a missing module is a compilation error - which is why the answer arrives as four lines of Perl noise with the useful part on the first one.
  - text: The `configure` script does not understand TAP, so it discards any result lines and reports only the exit status
    why: There were no result lines to discard. The script never reached `ok(1)`.
  - text: The module is present but too old, and a version check is reported as an error rather than a failure
    why: The message is `Can't locate IPC/Run.pm`, which is absence. A version that was present and too old would name the version it found.
  - text: The failure came from `prove`, which `configure` runs to validate the harness
    why: The `configure` script ran `perl` on the script directly. `prove` is only recorded as a path, which the packaged build's own configure line shows as `PROVE=/usr/bin/prove`.
```

```quiz
id: q-tp-packaged-tap
question: The packaged server on this node reports `--enable-tap-tests` and `PROVE=/usr/bin/prove` in its configure line, and yet there are nought TAP scripts installed anywhere under `/usr` and `IPC::Run` is not present. What do those three facts say together?
options:
  - text: The tests ran on the packager's machine as a gate on the package, and only the harness was shipped, because nobody runs these tests against a packaged server
    correct: true
    explain: The build machine had `IPC::Run` or `configure` would have refused exactly as it did here. What the package ships under `pgxs` is `isolation`, `perl` and `regress` - the harnesses with none of the tests - which is there so an out of tree extension can test itself in the same style. The previous lesson found the same split for the regression suite.
  - text: The package is broken, because a build that enabled the tests should have installed them
    why: Nothing installs the tests, by design. `make install` has no rule that copies `t` directories, and the previous lesson found nought expected files installed either.
  - text: The option was enabled by mistake and had no effect on the build
    why: It had the effect of running the suite at build time, which is the whole reason a packager enables it. It is also the one option `configure` will refuse outright when its dependency is missing.
  - text: The tests are installed but under a path the search did not cover
    why: The search covered all of `/usr` for any `t/*.pl`, and the installed `src/test` directory holds exactly three entries, none of them a `t` directory.
```

```quiz
id: q-tp-stream-regress
question: The script `027_stream_regress.pl` builds a primary with streaming enabled, assembles a `pg_regress` command line naming `../regress/parallel_schedule`, runs it with `system`, and ends with `is($rc, 0, 'regression tests pass')`. What is that single `ok` line actually asserting?
options:
  - text: That replaying everything the regression suite does, through the WAL onto a standby, leaves a server that still gives the same answers
    correct: true
    explain: The schedule it names is the previous lesson's two hundred and thirty one tests, so one result here stands for all of them, and the value of the script is not any individual answer but that the whole workload survived replication. It is twelve lines of glue - `pg_regress` knows how to run a lot of SQL against one server, `Cluster.pm` knows how to build a primary and a standby, and the test gets the first run against the second.
  - text: That `pg_regress` can be invoked from Perl
    why: That is the mechanism, not the subject. If invocation were the point the script would not need a standby, extra `max_connections`, or `pg_stat_statements` turned on.
  - text: That the regression suite passes, which the regression suite already establishes on its own
    why: A plain `make check` runs it against one ordinary server. This runs it against a primary configured for streaming, with a standby consuming the WAL, and checks the catalogues afterwards.
  - text: That the standby answered the queries, since the tests were pointed at it
    why: The command line names the primary's host and port. The standby's part is to replay what the run produced, which the script checks after the suite returns.
```

## What to remember

- TAP is six line formats and nothing else: `ok` and `not ok` with a number, a
  `1..N` plan, a `#` comment, the `# TODO` and `# skip` directives, and
  `Bail out!`. The harness is `prove`, which comes with Perl - the project did
  not write a test framework, it wrote tests for one that was already there.
- A plan can come last, from `done_testing()`, or first, from
  `use Test::More tests => N`. Two hundred and sixty one of the project's two
  hundred and sixty two scripts use the first and nought use the second,
  because a script that orchestrates servers does not know its count until it
  has run.
- `note` goes to standard output and into the TAP stream; `diag` goes to
  standard error and straight to your terminal. That is why the diagnostics of
  a failing test reach you while its `ok` lines do not.
- A `not ok` with a `# TODO` directive does not fail the run, and a `# skip`
  directive marks one check as not run. `plan skip_all` does the same for a
  whole file and still exits nought - which is how every optional suite in the
  project behaves when its dependency is absent.
- `Bail out!` abandons the whole run, not just the file. It is what you print
  when the cluster every later file needs would not start, and `prove` reports
  it as `Further testing stopped` plus a parse error for the missing plan.
- Two hundred and sixty two scripts live in sixty four `t` directories, named
  `*.pl` rather than the `*.t` that `prove` looks for by default - which is why
  the makefile's `prove` line ends with `t/*.pl`. Fifty of them are in
  `src/test/recovery` and ninety one are under `src/bin`.
- Two hundred and twenty nine use `PostgreSQL::Test::Cluster` and thirty three
  use `PostgreSQL::Test::Utils` without it, which is two hundred and sixty two
  exactly. Every script is either one that builds a server of its own or one
  that runs a program and checks what it printed.
- `safe_psql` is called three thousand one hundred and eighteen times, more
  than `ok`, `is` and `like` together. A TAP test is mostly orchestration with
  the assertions as the thin part at the end of each step.
- `Cluster.pm` is three thousand eight hundred and eighty five lines and
  seventy four documented methods, and the list is a statement about what the
  SQL suite cannot do: `kill9`, `promote`, `write_wal`,
  `corrupt_page_checksum`, `init_from_backup`, `wait_for_catchup`. Every node
  it makes allocates its own free port and is shut down when the script exits.
- Every `ok`, `is`, `note` and `diag` goes to two places at once, because
  `Utils` ties both streams to `SimpleTee`. The second place is
  `tmp_check/log/regress_log_<script>`, with timestamps, and the project's own
  README says to read it first when something fails.
- `make check` in a directory with a `t` directory expands to `prove_check`,
  which sets `TESTLOGDIR`, `TESTDATADIR`, `PG_REGRESS` and
  `PGPORT='6$(DEF_PGPORT)'` - port 65432 - and then runs `prove`.
  `prove_installcheck` differs in four lines: it puts `$(bindir)` on the PATH
  instead of making a temporary install.
- The whole suite needs one Perl module, `IPC::Run`, because every helper that
  runs a program needs its standard output and standard error separately.
  Without it `configure --enable-tap-tests` exits 1, and the failure arrives as
  a Perl compilation error because `config/check_modules.pl` is itself a TAP
  test that dies on its `use` line.
- The packaged server on this node was built with `--enable-tap-tests` and
  ships nought test scripts. The tests ran on the packager's machine as a gate;
  what is installed is the harness, so an out of tree extension can test itself
  the same way.

## Practical tasks

```task
id: p-tp-tap-of-your-own
title: "TAP tests of your own"
folder: /home/learner/lab/tp-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/tp-t1
  rm -rf $W
  mkdir -p $W
goal: |
  Nothing to download for this one and nothing to build: `prove` and `Test::More`
  came with Perl, and the project's own Perl modules are installed under
  `/usr/lib/postgresql/18/lib/pgxs/src/test/perl`. Write TAP tests of your own in a `t`
  directory beside this folder's files, and read every part of the protocol out of what
  they print.
  
  Write four files in this folder.
  
  In `own.txt`: which harness and which Perl you have; then a three assertion test of your
  own, numbered line by line; what it prints when `perl` runs it and what it exits with;
  what `prove` exits with and the four lines it says; and the same run with the detail
  turned on.
  
  In `fail.txt`: a three assertion test whose middle assertion fails, what `perl` prints
  and exits with, and then what `prove` exits with and reports - the dubious line, the
  summary report, which test failed and the result.
  
  In `plan.txt`: a test that declares its plan up front; a test that skips itself for want
  of an environment variable, and what it exits with; all three of your passing files under
  one `prove`; then the rest of the protocol in one file - a note, a diagnostic, a TODO
  block and a SKIP block - with what reached standard output, what reached standard error,
  and what the harness made of the whole thing.
  
  In `bail.txt`: a test that bails out, what it prints and exits with, and everything
  `prove` says about a file that stopped early; then a test that uses `PostgreSQL::Version`
  from the installed modules, run with the module path added, with its exit status and its
  verbose output.
hints:
  - 'A plan can come before the assertions or after them: `use Test::More tests => 2;` is the first form and `done_testing();` is the second.'
  - 'A diagnostic does not travel in the TAP stream, so redirect standard output and standard error separately to find out which of the two lines goes where.'
  - 'The wallclock seconds in a summary line differ between runs, so filter them with `sed` before saving the output - the same goes for the CPU times beside them.'
  - '`prove -I <dir>` adds a directory to the module search path, which is how a test outside the tree finds the project modules the package installed.'
solution: |
  cd /home/learner/lab/tp-t1
  W=/home/learner/lab/tp-t1
  P=/usr/lib/postgresql/18/lib/pgxs/src/test/perl
  F='s/[0-9]+ wallclock.*/nnn wallclock/; s/([0-9]+\.[0-9]+)/n.nn/g'
  mkdir -p $W/t
  cd $W
  echo "=== the harness" > $W/own.txt
  prove --version >> $W/own.txt
  printf "%s\n" "use strict;" "use warnings;" "use Test::More;" "" "ok(1 + 1 == 2, \"arithmetic still works\");" "is(length(\"postgres\"), 8, \"eight letters\");" "like(\"18.6\", qr/^18\\./, \"a major release of eighteen\");" "" "done_testing();" > $W/t/001_demo.pl
  awk "{printf \"%4d  %s\n\", NR, \$0}" t/001_demo.pl >> $W/own.txt
  echo "--- perl on its own" >> $W/own.txt
  perl t/001_demo.pl >> $W/own.txt 2>&1
  printf "[exit %s]\n" "$?" >> $W/own.txt
  echo "--- under prove" >> $W/own.txt
  prove t/001_demo.pl > $W/p.log 2>&1
  printf "[exit %s]\n" "$?" >> $W/own.txt
  sed -E "$F" $W/p.log >> $W/own.txt
  echo "--- and with the detail" >> $W/own.txt
  prove -v t/001_demo.pl > $W/p.log 2>&1
  sed -E "$F" $W/p.log >> $W/own.txt
  
  echo "=== a failure" > $W/fail.txt
  printf "%s\n" "use strict;" "use warnings;" "use Test::More;" "" "ok(1, \"the first one passes\");" "is(2 + 2, 5, \"this is the one that fails\");" "ok(1, \"and the third one passes too\");" "" "done_testing();" > $W/t/002_fail.pl
  perl t/002_fail.pl >> $W/fail.txt 2>&1
  printf "[exit %s]\n" "$?" >> $W/fail.txt
  echo "--- under prove" >> $W/fail.txt
  prove t/002_fail.pl > $W/p.log 2>&1
  printf "[exit %s]\n" "$?" >> $W/fail.txt
  sed -E "$F" $W/p.log >> $W/fail.txt
  
  echo "=== a plan up front" > $W/plan.txt
  printf "%s\n" "use strict;" "use warnings;" "use Test::More tests => 2;" "" "ok(1, \"declared in advance\");" "ok(1, \"and the second\");" > $W/t/003_plan.pl
  perl t/003_plan.pl >> $W/plan.txt 2>&1
  echo "--- a file that skips itself" >> $W/plan.txt
  printf "%s\n" "use strict;" "use warnings;" "use Test::More;" "" "if (not \$ENV{PG_TEST_EXTRA}) {" "    plan skip_all => \"needs PG_TEST_EXTRA\";" "}" "" "ok(1, \"never reached here\");" "done_testing();" > $W/t/004_skip.pl
  perl t/004_skip.pl >> $W/plan.txt 2>&1
  printf "[exit %s]\n" "$?" >> $W/plan.txt
  echo "--- all three together" >> $W/plan.txt
  prove t/001_demo.pl t/003_plan.pl t/004_skip.pl > $W/p.log 2>&1
  sed -E "$F" $W/p.log >> $W/plan.txt
  echo "--- the directives" >> $W/plan.txt
  printf "%s\n" "use strict;" "use warnings;" "use Test::More;" "" "note(\"a note is addressed to whoever reads the log\");" "diag(\"a diagnostic is addressed to whoever reads the failure\");" "" "TODO: {" "    local \$TODO = \"not implemented yet\";" "    ok(0, \"this failure is expected\");" "}" "" "SKIP: {" "    skip \"nothing to check on this platform\", 1;" "    ok(0, \"never run\");" "}" "" "done_testing();" > $W/t/005_proto.pl
  perl t/005_proto.pl 2>/dev/null >> $W/plan.txt
  printf "[exit %s]\n" "$?" >> $W/plan.txt
  echo "--- what went to standard error" >> $W/plan.txt
  perl t/005_proto.pl 2>> $W/plan.txt 1>/dev/null
  echo "--- and under the harness" >> $W/plan.txt
  prove t/005_proto.pl > $W/p.log 2>&1
  sed -E "$F" $W/p.log >> $W/plan.txt
  
  echo "=== a bail out" > $W/bail.txt
  printf "%s\n" "use strict;" "use warnings;" "use Test::More;" "" "ok(1, \"the first check passes\");" "" "BAIL_OUT(\"the server would not start\");" "" "ok(1, \"never reached\");" "done_testing();" > $W/t/006_bail.pl
  perl t/006_bail.pl >> $W/bail.txt 2>&1
  printf "[exit %s]\n" "$?" >> $W/bail.txt
  echo "--- under prove" >> $W/bail.txt
  prove t/006_bail.pl > $W/p.log 2>&1
  printf "[exit %s]\n" "$?" >> $W/bail.txt
  sed -E "$F" $W/p.log >> $W/bail.txt
  echo "--- a test that uses the project's own module" >> $W/bail.txt
  printf "%s\n" "use strict;" "use warnings;" "use Test::More;" "use PostgreSQL::Version;" "" "my \$v = PostgreSQL::Version->new(\"18.6\");" "is(\"\$v\", \"18.6\", \"it stringifies back\");" "ok(\$v > 17, \"newer than seventeen\");" "ok(\$v < \"18.7\", \"older than the next minor\");" "is(\$v->major, \"18\", \"the major release\");" "" "done_testing();" > $W/t/007_version.pl
  prove -I $P -v t/007_version.pl > $W/p.log 2>&1
  printf "[exit %s]\n" "$?" >> $W/bail.txt
  sed -E "$F" $W/p.log >> $W/bail.txt
  sed -i -E 's/[[:space:]]+$//' $W/*.txt
  rm -f $W/p.log
checks:
  - name: "a test of your own"
    run: cd /home/learner/lab/tp-t1 && test -s own.txt && cat own.txt
    expect: |
      === the harness
      TAP::Harness v3.48 and Perl v5.40.1
         1  use strict;
         2  use warnings;
         3  use Test::More;
         4
         5  ok(1 + 1 == 2, "arithmetic still works");
         6  is(length("postgres"), 8, "eight letters");
         7  like("18.6", qr/^18\./, "a major release of eighteen");
         8
         9  done_testing();
      --- perl on its own
      ok 1 - arithmetic still works
      ok 2 - eight letters
      ok 3 - a major release of eighteen
      1..3
      [exit 0]
      --- under prove
      [exit 0]
      t/001_demo.pl .. ok
      All tests successful.
      Files=1, Tests=3,  nnn wallclock
      Result: PASS
      --- and with the detail
      t/001_demo.pl ..
      ok 1 - arithmetic still works
      ok 2 - eight letters
      ok 3 - a major release of eighteen
      1..3
      ok
      All tests successful.
      Files=1, Tests=3,  nnn wallclock
      Result: PASS
  - name: "a failure"
    run: cd /home/learner/lab/tp-t1 && test -s fail.txt && cat fail.txt
    expect: |
      === a failure
      ok 1 - the first one passes
      not ok 2 - this is the one that fails
      #   Failed test 'this is the one that fails'
      #   at t/002_fail.pl line 6.
      #          got: '4'
      #     expected: '5'
      ok 3 - and the third one passes too
      1..3
      # Looks like you failed 1 test of 3.
      [exit 1]
      --- under prove
      [exit 1]
      
      #   Failed test 'this is the one that fails'
      #   at t/002_fail.pl line 6.
      #          got: '4'
      #     expected: '5'
      # Looks like you failed 1 test of 3.
      t/002_fail.pl ..
      Dubious, test returned 1 (wstat 256, 0x100)
      Failed 1/3 subtests
      
      Test Summary Report
      -------------------
      t/002_fail.pl (Wstat: 256 (exited 1) Tests: 3 Failed: 1)
        Failed test:  2
        Non-zero exit status: 1
      Files=1, Tests=3,  nnn wallclock
      Result: FAIL
  - name: "the plan, and the rest of the protocol"
    run: cd /home/learner/lab/tp-t1 && test -s plan.txt && cat plan.txt
    expect: |
      === a plan up front
      1..2
      ok 1 - declared in advance
      ok 2 - and the second
      --- a file that skips itself
      1..0 # SKIP needs PG_TEST_EXTRA
      [exit 0]
      --- all three together
      t/001_demo.pl .. ok
      t/003_plan.pl .. ok
      t/004_skip.pl .. skipped: needs PG_TEST_EXTRA
      All tests successful.
      Files=3, Tests=5,  nnn wallclock
      Result: PASS
      --- the directives
      # a note is addressed to whoever reads the log
      not ok 1 - this failure is expected # TODO not implemented yet
      #   Failed (TODO) test 'this failure is expected'
      #   at t/005_proto.pl line 10.
      ok 2 # skip nothing to check on this platform
      1..2
      [exit 0]
      --- what went to standard error
      # a diagnostic is addressed to whoever reads the failure
      --- and under the harness
      # a diagnostic is addressed to whoever reads the failure
      t/005_proto.pl .. ok
      All tests successful.
      Files=1, Tests=2,  nnn wallclock
      Result: PASS
  - name: "a bail out, and the project modules"
    run: cd /home/learner/lab/tp-t1 && test -s bail.txt && cat bail.txt
    expect: |
      === a bail out
      ok 1 - the first check passes
      Bail out!  the server would not start
      [exit 255]
      --- under prove
      [exit 255]
      Bailout called.  Further testing stopped:  the server would not start
      t/006_bail.pl ..
      Dubious, test returned 255 (wstat 65280, 0xff00)
      All 1 subtests passed
      
      Test run interrupted!
      
      Test Summary Report
      -------------------
      t/006_bail.pl (Wstat: 65280 (exited 255) Tests: 1 Failed: 0)
        Non-zero exit status: 255
        Parse errors: No plan found in TAP output
      Files=1, Tests=1,  nnn wallclock
      Result: FAIL
      FAILED--Further testing stopped: the server would not start
      --- a test that uses the project's own module
      [exit 0]
      t/007_version.pl ..
      ok 1 - it stringifies back
      ok 2 - newer than seventeen
      ok 3 - older than the next minor
      ok 4 - the major release
      1..4
      ok
      All tests successful.
      Files=1, Tests=4,  nnn wallclock
      Result: PASS
```

```task
id: p-tp-the-tap-suite-in-the-tree
title: "The TAP suite in the tree"
folder: /home/learner/lab/tp-t2
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/tp-src
  W=/home/learner/lab/tp-t2
  mkdir -p $S
  if [ ! -s $S/postgresql-18.6.tar.gz ]; then
    if [ -s /home/learner/lab/tp/postgresql-18.6.tar.gz ]; then
      cp /home/learner/lab/tp/postgresql-18.6.tar.gz $S/
    else
      cd $S && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz
    fi
  fi
  rm -rf $W
  mkdir -p $W
  cd $W
  tar xf $S/postgresql-18.6.tar.gz
goal: |
  A source tree straight out of the tarball is unpacked in this folder, at
  `postgresql-18.6`. None of it is built and none of it needs to be - every count below is
  of the tree as the project published it. Find all two hundred and sixty two TAP scripts,
  measure what they assert and how they plan, and read three of them.
  
  Write four files in this folder.
  
  In `counts.txt`: how many `t` directories there are, how many scripts sit under one, and
  how many files in the whole tree are named with the extension the harness defaults to;
  then the twelve directories holding the most scripts, and the same list rolled up to the
  first two components of each path.
  
  In `assert.txt`: nine assertion and helper functions, each with how many calls it has and
  how many scripts use it; then how the scripts plan - `done_testing`, an up-front plan and
  `skip_all` - and four parts of the protocol that are much rarer; then the one script with
  no plan of its own, its line count and the eight lines that explain why; then how many
  scripts load the cluster module and how many load only the utilities module, whether the
  two add up to the whole suite, and six of the second kind.
  
  In `recovery.txt`: how many scripts the recovery suite holds and how many of its files
  are not scripts at all, the highest number in it and every gap in the numbering; then the
  first comment line of five of them; then the shortest script in the tree, whole.
  
  In `stream.txt`: the first fifteen lines of the script that runs the regression suite
  against a standby; the thirty lines that build the command and check what it returned;
  and the lines of `pg_regress.c` that define the same protocol words in C.
hints:
  - 'Writing the list of every script to a file once lets `xargs -a` hand it to `grep` for each count, which is far quicker than a recursive grep per pattern.'
  - '`grep -c` counts matching lines while `grep -o` prints every match, so a function called twice on one line is one line and two matches.'
  - 'Comparing the sorted list of scripts that load the cluster module with the sorted list that load the utilities module tells you which ones test a program without ever starting a server; `comm -13` prints the second list only.'
  - 'The numbering of a suite is a sequence with gaps: generate the full range with `seq -f "%03g"` and let `comm` say which numbers are not there.'
solution: |
  cd /home/learner/lab/tp-t2
  W=/home/learner/lab/tp-t2
  T=$W/postgresql-18.6
  cd $T
  find . -path "*/t/*.pl" | sort > $W/all.txt
  echo "=== how many and where" > $W/counts.txt
  printf "t directories %s  scripts under one %s  files named dot t %s\n" "$(find . -type d -name t | grep -c '')" "$(grep -c '' $W/all.txt)" "$(find . -name '*.t' | grep -c '')" >> $W/counts.txt
  echo "--- by directory" >> $W/counts.txt
  sed -E "s|^\./||; s|/t/[^/]+$||" $W/all.txt | sort | uniq -c | sort -rn | head -12 >> $W/counts.txt
  echo "--- rolled up" >> $W/counts.txt
  sed -E "s|^\./||" $W/all.txt | cut -d/ -f1-2 | sort | uniq -c | sort -rn >> $W/counts.txt
  
  echo "=== what they assert" > $W/assert.txt
  for F in "ok(" "is(" "like(" "safe_psql(" "->psql(" "poll_query_until(" "command_ok(" "command_checks_all(" "program_help_ok("; do
    printf "%-22s %6s calls in %4s scripts\n" "$F" "$(xargs -a $W/all.txt grep -hoF -e "$F" | grep -c '')" "$(xargs -a $W/all.txt grep -lF -e "$F" | grep -c '')" >> $W/assert.txt
  done
  echo "--- how they plan" >> $W/assert.txt
  printf "done_testing %s  up-front plan %s  skip_all %s\n" "$(xargs -a $W/all.txt grep -lF -e done_testing | grep -c '')" "$(xargs -a $W/all.txt grep -lF -e "Test::More tests" | grep -c '')" "$(xargs -a $W/all.txt grep -lF -e skip_all | grep -c '')" >> $W/assert.txt
  for F in "note(" "diag(" "TODO" "BAIL_OUT"; do
    printf "%-10s %4s scripts\n" "$F" "$(xargs -a $W/all.txt grep -lF -e "$F" | grep -c '')" >> $W/assert.txt
  done
  echo "--- the one with no plan of its own" >> $W/assert.txt
  printf "%s\n" "$(xargs -a $W/all.txt grep -LF -e done_testing)" >> $W/assert.txt
  wc -l src/interfaces/libpq-oauth/t/001_oauth.pl >> $W/assert.txt
  sed -n "17,24p" src/interfaces/libpq-oauth/t/001_oauth.pl | expand -t 4 >> $W/assert.txt
  echo "--- a server of its own, or only a program" >> $W/assert.txt
  grep -rl --include="*.pl" "use PostgreSQL::Test::Cluster" src contrib | sort > $W/c.txt
  grep -rl --include="*.pl" "use PostgreSQL::Test::Utils" src contrib | sort > $W/u.txt
  printf "Cluster %s  Utils %s  Utils and not Cluster %s  sum %s\n" "$(grep -c '' $W/c.txt)" "$(grep -c '' $W/u.txt)" "$(comm -13 $W/c.txt $W/u.txt | grep -c '')" "$(( $(grep -c '' $W/c.txt) + $(comm -13 $W/c.txt $W/u.txt | grep -c '') ))" >> $W/assert.txt
  comm -13 $W/c.txt $W/u.txt | sed "s|^src/||" | head -6 | paste -sd" " - >> $W/assert.txt
  
  echo "=== the recovery suite" > $W/recovery.txt
  printf "scripts %s  not a script %s\n" "$(ls src/test/recovery/t | grep -c '^[0-9]')" "$(ls src/test/recovery/t | grep -vc '^[0-9]')" >> $W/recovery.txt
  ls src/test/recovery/t | grep -oE "^[0-9]{3}" | sort -n > $W/have.txt
  seq -f "%03g" 1 55 > $W/want.txt
  printf "highest %s  missing %s\n" "$(tail -1 $W/have.txt)" "$(comm -13 $W/have.txt $W/want.txt | paste -sd' ' -)" >> $W/recovery.txt
  echo "--- what five of them are for" >> $W/recovery.txt
  for N in 013_crash_restart 017_shm 026_overwrite_contrecord 039_end_of_wal 042_low_level_backup; do
    printf "%-28s %s\n" "$N" "$(grep "^# " src/test/recovery/t/$N.pl | grep -v Copyright | head -1 | sed "s/^# *//" | cut -c1-54)" >> $W/recovery.txt
  done
  echo "--- the simplest script in the tree" >> $W/recovery.txt
  wc -l contrib/vacuumlo/t/001_basic.pl >> $W/recovery.txt
  expand -t 4 contrib/vacuumlo/t/001_basic.pl >> $W/recovery.txt
  
  echo "=== the one that runs the other suite" > $W/stream.txt
  sed -n "1,15p" src/test/recovery/t/027_stream_regress.pl | expand -t 4 >> $W/stream.txt
  echo "--- the command it builds" >> $W/stream.txt
  sed -n "66,95p" src/test/recovery/t/027_stream_regress.pl | expand -t 4 | cut -c1-96 >> $W/stream.txt
  echo "--- and the protocol the C program prints" >> $W/stream.txt
  grep -n "^#define \(plan\|note\|diag\|bail\)" src/test/regress/pg_regress.c | expand -t 8 | cut -c1-80 >> $W/stream.txt
  sed -i -E 's/[[:space:]]+$//' $W/*.txt
  rm -f $W/all.txt $W/c.txt $W/u.txt $W/have.txt $W/want.txt
checks:
  - name: "how many, and where"
    run: cd /home/learner/lab/tp-t2 && test -s counts.txt && cat counts.txt
    expect: |
      === how many and where
      t directories 64  scripts under one 262  files named dot t 0
      --- by directory
           50 src/test/recovery
           36 src/test/subscription
           13 src/bin/scripts
           12 src/bin/pg_combinebackup
           10 src/bin/pg_verifybackup
           10 src/bin/pg_rewind
            9 src/test/modules/test_misc
            7 src/test/authentication
            6 src/interfaces/libpq
            6 src/bin/pg_upgrade
            6 src/bin/pg_dump
            6 contrib/amcheck
      --- rolled up
          142 src/test
           91 src/bin
            9 src/interfaces
            6 contrib/amcheck
            2 contrib/pg_visibility
            1 src/tools
            1 contrib/vacuumlo
            1 contrib/test_decoding
            1 contrib/sepgsql
            1 contrib/postgres_fdw
            1 contrib/pg_stat_statements
            1 contrib/pg_prewarm
            1 contrib/oid2name
            1 contrib/dblink
            1 contrib/bloom
            1 contrib/basebackup_to_shell
            1 contrib/auto_explain
  - name: "what they assert"
    run: cd /home/learner/lab/tp-t2 && test -s assert.txt && cat assert.txt
    expect: |
      === what they assert
      ok(                       981 calls in  170 scripts
      is(                       995 calls in  155 scripts
      like(                     610 calls in  103 scripts
      safe_psql(               3118 calls in  196 scripts
      ->psql(                   325 calls in   66 scripts
      poll_query_until(         152 calls in   67 scripts
      command_ok(               238 calls in   62 scripts
      command_checks_all(        83 calls in   19 scripts
      program_help_ok(           37 calls in   34 scripts
      --- how they plan
      done_testing 261  up-front plan 0  skip_all 49
      note(         5 scripts
      diag(         4 scripts
      TODO          5 scripts
      BAIL_OUT     16 scripts
      --- the one with no plan of its own
      ./src/interfaces/libpq-oauth/t/001_oauth.pl
      24 src/interfaces/libpq-oauth/t/001_oauth.pl
      my $builder = Test::More->builder;
      my $out = $builder->output;
      my $err = $builder->failure_output;
      
      IPC::Run::run ['oauth_tests'],
        '>' => (IPC::Run::new_chunker, sub { $out->print($_[0]) }),
        '2>' => (IPC::Run::new_chunker, sub { $err->print($_[0]) })
        or die "oauth_tests returned $?";
      --- a server of its own, or only a program
      Cluster 229  Utils 253  Utils and not Cluster 33  sum 262
      contrib/oid2name/t/001_basic.pl contrib/vacuumlo/t/001_basic.pl bin/pg_amcheck/t/001_basic.pl bin/pg_archivecleanup/t/010_pg_archivecleanup.pl bin/pg_checksums/t/001_basic.pl bin/pg_combinebackup/t/001_basic.pl
  - name: "the recovery suite"
    run: cd /home/learner/lab/tp-t2 && test -s recovery.txt && cat recovery.txt
    expect: |
      === the recovery suite
      scripts 50  not a script 1
      highest 055  missing 011 049 050 051 052
      --- what five of them are for
      013_crash_restart            Tests restarts of postgres due to crashes of a subproc
      017_shm                      Tests of pg_shmem.h functions
      026_overwrite_contrecord     Tests for already-propagated WAL segments ending in in
      039_end_of_wal               Test detecting end-of-WAL conditions.  This test suite
      042_low_level_backup         Test low-level backup method by using pg_backup_start(
      --- the simplest script in the tree
      14 contrib/vacuumlo/t/001_basic.pl
      
      # Copyright (c) 2021-2025, PostgreSQL Global Development Group
      
      use strict;
      use warnings FATAL => 'all';
      
      use PostgreSQL::Test::Utils;
      use Test::More;
      
      program_help_ok('vacuumlo');
      program_version_ok('vacuumlo');
      program_options_handling_ok('vacuumlo');
      
      done_testing();
  - name: "the one that runs the other suite"
    run: cd /home/learner/lab/tp-t2 && test -s stream.txt && cat stream.txt
    expect: |
      === the one that runs the other suite
      
      # Copyright (c) 2024-2025, PostgreSQL Global Development Group
      
      # Run the standard regression tests with streaming replication
      use strict;
      use warnings FATAL => 'all';
      use PostgreSQL::Test::Cluster;
      use PostgreSQL::Test::Utils;
      use Test::More;
      use File::Basename;
      
      # Initialize primary node
      my $node_primary = PostgreSQL::Test::Cluster->new('primary');
      $node_primary->init(allows_streaming => 1);
      
      --- the command it builds
      my $dlpath = dirname($ENV{REGRESS_SHLIB});
      my $outputdir = $PostgreSQL::Test::Utils::tmp_check;
      
      # Run the regression tests against the primary.
      my $extra_opts = $ENV{EXTRA_REGRESS_OPTS} || "";
      my $rc =
        system($ENV{PG_REGRESS}
            . " $extra_opts "
            . "--dlpath=\"$dlpath\" "
            . "--bindir= "
            . "--host="
            . $node_primary->host . " "
            . "--port="
            . $node_primary->port . " "
            . "--schedule=../regress/parallel_schedule "
            . "--max-concurrent-tests=20 "
            . "--inputdir=../regress "
            . "--outputdir=\"$outputdir\"");
      if ($rc != 0)
      {
          # Dump out the regression diffs file, if there is one
          my $diffs = "$outputdir/regression.diffs";
          if (-e $diffs)
          {
              print "=== dumping $diffs ===\n";
              print slurp_file($diffs);
              print "=== EOF ===\n";
          }
      }
      is($rc, 0, 'regression tests pass');
      --- and the protocol the C program prints
      161:#define plan(x)                             emit_tap_output(PLAN, "1..%i", (
      162:#define note(...)                   emit_tap_output(NOTE, __VA_ARGS__)
      163:#define note_detail(...)    emit_tap_output(NOTE_DETAIL, __VA_ARGS__)
      164:#define diag(...)                   emit_tap_output(DIAG, __VA_ARGS__)
      165:#define note_end()                  emit_tap_output(NOTE_END, "\n");
      166:#define bail_noatexit(...)  bail_out(true, __VA_ARGS__)
      167:#define bail(...)                   bail_out(false, __VA_ARGS__)
```

```task
id: p-tp-the-harness-and-the-refusal
title: "The harness, and why it will not run here"
folder: /home/learner/lab/tp-t3
timeout: 300
setup: |
  set -e
  S=/home/learner/lab/tp-src
  W=/home/learner/lab/tp-t3
  mkdir -p $S
  if [ ! -s $S/postgresql-18.6.tar.gz ]; then
    if [ -s /home/learner/lab/tp/postgresql-18.6.tar.gz ]; then
      cp /home/learner/lab/tp/postgresql-18.6.tar.gz $S/
    else
      cd $S && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz
    fi
  fi
  rm -rf $W
  mkdir -p $W
  cd $W
  tar xf $S/postgresql-18.6.tar.gz
goal: |
  The same tree is unpacked in this folder, at `postgresql-18.6`. Read the harness
  the package installed, establish exactly why none of the tree's TAP tests can run on this
  machine, read what `make` does on a machine where they can, and ask the other two engines
  the same question.
  
  Write four files in this folder.
  
  In `harness.txt`: every Perl module under the installed test directory and which of them
  use the module that drives a subprocess; then which of the nine load here and what the
  others say; then the cluster module's line, sub and documented-method counts, fifteen of
  its methods by name, and what it says about the one that sends a signal; then how many
  scripts in the tree use seven of those methods, and the documented helpers of the
  utilities module.
  
  In `refusal.txt`: what `configure --enable-tap-tests` exits with when run in a directory
  of its own, how many checks it got through, its last three lines, what it left behind and
  whether the tree beside it is configured afterwards; then the option's own help text; then
  the twenty lines of the script configure runs to decide; then what the manual says about
  which installation the tests run against.
  
  In `make.txt`: the `prove_check` recipe out of the makefile input, the three variables
  that carry the flags, and the line the test port is derived from; then the diff against
  the install-check form of the same recipe; then the lines that carry `PG_TEST_EXTRA` and
  every value it accepts; then how many makefiles in the tree call the recipe, and the two
  lines that recurse through the tree to run everything.
  
  In `engines.txt`: the options this packaged build was configured with that mention the
  tests, how many TAP scripts are installed anywhere under `/usr`, and which test
  directories are; then the first eight lines of the project's own README for the harness;
  then whether the other server engine's test runner and its driver are installed, how many
  compile options the file based engine has and how many of them mention a test, and which
  four data checking programs this installation has.
hints:
  - 'A `configure` run writes only into the directory it is run from, so running it in a scratch directory inside this folder leaves the tree beside it exactly as it was.'
  - 'The refusal names one Perl module. `perl -M<module> -e 1` is the cheapest way to ask whether any given one is installed, and its first line of complaint is the answer.'
  - 'The recipe lives in `src/Makefile.global.in` rather than in a makefile, because nothing here has been configured - `sed -n "/^define prove_check/,/^endef/p"` prints it.'
  - 'The values `PG_TEST_EXTRA` accepts are a list in the manual chapter on the tests, not in the makefile that exports the variable.'
solution: |
  cd /home/learner/lab/tp-t3
  W=/home/learner/lab/tp-t3
  T=$W/postgresql-18.6
  P=/usr/lib/postgresql/18/lib/pgxs/src/test/perl
  echo "=== what the package ships" > $W/harness.txt
  ls $P/PostgreSQL/*.pm $P/PostgreSQL/Test/*.pm | sed "s|$P/||" | paste -sd" " - | fold -w 94 >> $W/harness.txt
  printf "modules that use IPC::Run: %s\n" "$(grep -l "IPC::Run" $P/PostgreSQL/*.pm $P/PostgreSQL/Test/*.pm | sed "s|.*/||" | paste -sd' ' -)" >> $W/harness.txt
  echo "--- which of them load here" >> $W/harness.txt
  for M in PostgreSQL::Version PostgreSQL::Test::SimpleTee PostgreSQL::Test::RecursiveCopy PostgreSQL::Test::AdjustDump PostgreSQL::Test::AdjustUpgrade PostgreSQL::Test::Utils PostgreSQL::Test::Cluster PostgreSQL::Test::BackgroundPsql PostgreSQL::Test::Kerberos; do
    if perl -I$P -M$M -e 1 > $W/m.log 2>&1; then printf "%-38s loads\n" "$M" >> $W/harness.txt; else printf "%-38s fails: %s\n" "$M" "$(head -1 $W/m.log | sed -E 's/ in @INC.*//')" >> $W/harness.txt; fi
  done
  echo "--- Cluster.pm" >> $W/harness.txt
  printf "lines %s  subs %s  documented methods %s\n" "$(grep -c '' $P/PostgreSQL/Test/Cluster.pm)" "$(grep -c '^sub ' $P/PostgreSQL/Test/Cluster.pm)" "$(grep -c '^=item .node->' $P/PostgreSQL/Test/Cluster.pm)" >> $W/harness.txt
  grep "^=item .node->" $P/PostgreSQL/Test/Cluster.pm | sed "s/^=item .node->//" | grep -E "^(init|start|stop|restart|reload|kill9|promote|psql|safe_psql|poll_query_until|wait_for_catchup|corrupt_page_checksum|write_wal|backup|init_from_backup)\(" | paste -sd" " - | fold -w 94 >> $W/harness.txt
  grep -A5 "^=item .node->kill9()" $P/PostgreSQL/Test/Cluster.pm | expand -t 4 >> $W/harness.txt
  echo "--- how often each is used" >> $W/harness.txt
  cd $T
  for M in kill9 promote corrupt_page_checksum write_wal init_from_backup wait_for_catchup background_psql; do
    printf "%-24s %s scripts\n" "->$M" "$(grep -rl --include="*.pl" -e "->$M(" src contrib | grep -c '')" >> $W/harness.txt
  done
  echo "--- and the helpers a program test is written in" >> $W/harness.txt
  printf "documented items in Utils %s\n" "$(grep -c '^=item' $P/PostgreSQL/Test/Utils.pm)" >> $W/harness.txt
  grep "^=item" $P/PostgreSQL/Test/Utils.pm | sed "s/^=item //" | grep -E "^(command|program)_" | paste -sd" " - | fold -w 94 >> $W/harness.txt
  
  echo "=== the refusal" > $W/refusal.txt
  mkdir -p $W/try
  cd $W/try
  $T/configure --enable-tap-tests > conf.log 2>&1
  printf "[exit %s]  checking lines %s\n" "$?" "$(grep -c '^checking' conf.log)" >> $W/refusal.txt
  tail -3 conf.log | sed "s|$T/||" | cut -c1-150 >> $W/refusal.txt
  printf "left behind: %s  source tree configured: %s\n" "$(ls | paste -sd' ' -)" "$(if [ -f $T/src/Makefile.global ]; then echo yes; else echo no; fi)" >> $W/refusal.txt
  echo "--- what the option says it needs" >> $W/refusal.txt
  grep "enable-tap-tests" $T/configure | head -1 | expand -t 8 >> $W/refusal.txt
  echo "--- and the script configure runs" >> $W/refusal.txt
  grep -n "" $T/config/check_modules.pl | sed -n "10,30p" | expand -t 4 >> $W/refusal.txt
  echo "--- what the manual says" >> $W/refusal.txt
  sed -n "830,870p" $T/doc/src/sgml/regress.sgml | sed "s/<[^>]*>//g" | expand -t 4 | grep -v "^[ ]*$" | tail -5 >> $W/refusal.txt
  
  echo "=== what make does with prove" > $W/make.txt
  cd $T
  sed -n "/^define prove_check/,/^endef/p" src/Makefile.global.in | expand -t 8 | cut -c1-110 >> $W/make.txt
  echo "--- the flags and the port" >> $W/make.txt
  grep -n "^PROVE = \|^PG_PROVE_FLAGS\|^PROVE_FLAGS" src/Makefile.global.in | expand -t 8 >> $W/make.txt
  grep -n "default_port=5432" configure.ac | head -1 >> $W/make.txt
  echo "--- against the install-check form" >> $W/make.txt
  sed -n "/^define prove_check/,/^endef/p" src/Makefile.global.in > $W/a.txt
  sed -n "/^define prove_installcheck/,/^endef/p" src/Makefile.global.in | sed -n "1,/^endef/p" > $W/b.txt
  diff $W/a.txt $W/b.txt | expand -t 8 | cut -c1-110 >> $W/make.txt
  echo "--- the suites that are not run by default" >> $W/make.txt
  grep -n "PG_TEST_EXTRA" src/Makefile.global.in | expand -t 8 >> $W/make.txt
  printf "the supported values: %s\n" "$(sed -n '263,375p' doc/src/sgml/regress.sgml | sed 's/<[^>]*>//g' | grep -E '^ +[a-z_]+ *$' | sed -E 's/^ +//; s/ +$//' | paste -sd' ' -)" >> $W/make.txt
  echo "--- and who calls it" >> $W/make.txt
  printf "makefiles that call prove_check %s\n" "$(grep -rl --include='Makefile*' prove_check . | grep -c '')" >> $W/make.txt
  grep -n "check-world\|installcheck-world" GNUmakefile.in | head -2 | expand -t 8 | cut -c1-110 >> $W/make.txt
  
  echo "=== the build that did run them" > $W/engines.txt
  pg_config --configure | tr " " "\n" | grep -iE "tap|prove" >> $W/engines.txt
  printf "TAP scripts installed under /usr: %s\n" "$(find /usr -path '*/t/*.pl' 2>/dev/null | grep -c '')" >> $W/engines.txt
  printf "installed test directories: %s\n" "$(ls $P/.. | paste -sd' ' -)" >> $W/engines.txt
  echo "--- what the project says about its own harness" >> $W/engines.txt
  sed -n "1,8p" $T/src/test/perl/README | expand -t 4 >> $W/engines.txt
  echo "--- the other two engines" >> $W/engines.txt
  for N in mysql-test-run.pl mysqltest mysqlcheck mysqlslap; do
    printf "%-20s %s\n" "$N" "$(command -v $N || echo MISSING)" >> $W/engines.txt
  done
  printf "compile options of the file based engine %s  mentioning a test %s\n" "$(sqlite3 :memory: 'pragma compile_options' | grep -c '')" "$(sqlite3 :memory: 'pragma compile_options' | grep -i -c test)" >> $W/engines.txt
  for N in pg_amcheck pg_checksums pg_verifybackup pg_waldump; do
    printf "%-18s %s\n" "$N" "$(command -v $N > /dev/null && echo present || echo MISSING)" >> $W/engines.txt
  done
  sed -i -E 's/[[:space:]]+$//' $W/*.txt
  rm -rf $W/try $W/a.txt $W/b.txt $W/m.log
checks:
  - name: "the shipped harness"
    run: cd /home/learner/lab/tp-t3 && test -s harness.txt && cat harness.txt
    expect: |
      === what the package ships
      PostgreSQL/Test/AdjustDump.pm PostgreSQL/Test/AdjustUpgrade.pm PostgreSQL/Test/BackgroundPsql.
      pm PostgreSQL/Test/Cluster.pm PostgreSQL/Test/Kerberos.pm PostgreSQL/Test/RecursiveCopy.pm Pos
      tgreSQL/Test/SimpleTee.pm PostgreSQL/Test/Utils.pm PostgreSQL/Version.pm
      modules that use IPC::Run: BackgroundPsql.pm Cluster.pm Utils.pm
      --- which of them load here
      PostgreSQL::Version                    loads
      PostgreSQL::Test::SimpleTee            loads
      PostgreSQL::Test::RecursiveCopy        loads
      PostgreSQL::Test::AdjustDump           loads
      PostgreSQL::Test::AdjustUpgrade        loads
      PostgreSQL::Test::Utils                fails: Can't locate IPC/Run.pm
      PostgreSQL::Test::Cluster              fails: Can't locate IPC/Run.pm
      PostgreSQL::Test::BackgroundPsql       fails: Can't locate IPC/Run.pm
      PostgreSQL::Test::Kerberos             fails: Can't locate IPC/Run.pm
      --- Cluster.pm
      lines 3885  subs 93  documented methods 74
      init(...) backup(backup_name) init_from_backup(root_node, backup_name, %params) start(%params)
       => success_or_failure kill9() stop(mode) reload() restart() promote() safe_psql($dbname, $sql
      ) => stdout psql($dbname, $sql, %params) => psql_retval poll_query_until($dbname, $query [, $e
      xpected ]) write_wal($tli, $lsn, $segment_size, $data) wait_for_catchup(standby_name, mode, ta
      rget_lsn) corrupt_page_checksum(self, file, page_offset)
      =item $node->kill9()
      
      Send SIGKILL (signal 9) to the postmaster.
      
      Note: if the node is already known stopped, this does nothing.
      However, if we think it's running and it's not, it's important for
      --- how often each is used
      ->kill9                  0 scripts
      ->promote                0 scripts
      ->corrupt_page_checksum  2 scripts
      ->write_wal              2 scripts
      ->init_from_backup       56 scripts
      ->wait_for_catchup       58 scripts
      ->background_psql        26 scripts
      --- and the helpers a program test is written in
      documented items in Utils 39
      command_ok(cmd, test_name) command_fails(cmd, test_name) command_exit_is(cmd, expected, test_n
      ame) program_help_ok(cmd) program_version_ok(cmd) program_options_handling_ok(cmd) command_lik
      e(cmd, expected_stdout, test_name) command_like_safe(cmd, expected_stdout, test_name) command_
      fails_like(cmd, expected_stderr, test_name) command_ok_or_fails_like(cmd, expected_stdout, exp
      ected_stderr, test_name) command_checks_all(cmd, ret, out, err, test_name)
  - name: "why it will not run here"
    run: cd /home/learner/lab/tp-t3 && test -s refusal.txt && cat refusal.txt
    expect: |
      === the refusal
      [exit 1]  checking lines 320
      checking for Perl modules required for TAP tests... Can't locate IPC/Run.pm in @INC (you may need to install the IPC::Run module) (@INC entries checke
      BEGIN failed--compilation aborted at config/check_modules.pl line 14.
      configure: error: Additional Perl modules are required to run TAP tests
      left behind: conf.log config.log  source tree configured: no
      --- what the option says it needs
        --enable-tap-tests      enable TAP tests (requires Perl and IPC::Run)
      --- and the script configure runs
      10:use strict;
      11:use warnings FATAL => 'all';
      12:use Config;
      13:
      14:use IPC::Run 0.79;
      15:
      16:# Test::More and Time::HiRes are supposed to be part of core Perl,
      17:# but some distros omit them in a minimal installation.
      18:use Test::More 0.98;
      19:use Time::HiRes 1.52;
      20:
      21:# While here, we might as well report exactly what versions we found.
      22:diag("IPC::Run::VERSION: $IPC::Run::VERSION");
      23:diag("Test::More::VERSION: $Test::More::VERSION");
      24:diag("Time::HiRes::VERSION: $Time::HiRes::VERSION");
      25:
      26:# Check that if prove is using msys perl it is for an msys target
      27:ok( ($ENV{__CONFIG_HOST_OS__} || "") eq 'msys',
      28: "Msys perl used for correct target") if $Config{osname} eq 'msys';
      29:ok(1);
      30:done_testing();
      --- what the manual says
          Generically speaking, the TAP tests will test the executables in a
          previously-installed installation tree if you say make
          installcheck, or will build a new local installation tree from
          current sources if you say make check.  In either
          case they will initialize a local instance (data directory) and
  - name: "what make does with prove"
    run: cd /home/learner/lab/tp-t3 && test -s make.txt && cat make.txt
    expect: |
      === what make does with prove
      define prove_check
      echo "# +++ tap check in $(subdir) +++" && \
      rm -rf '$(CURDIR)'/tmp_check && \
      $(MKDIR_P) '$(CURDIR)'/tmp_check && \
      cd $(srcdir) && \
         TESTLOGDIR='$(CURDIR)/tmp_check/log' \
         TESTDATADIR='$(CURDIR)/tmp_check' \
         $(with_temp_install) \
         PGPORT='6$(DEF_PGPORT)' top_builddir='$(CURDIR)/$(top_builddir)' \
         PG_REGRESS='$(CURDIR)/$(top_builddir)/src/test/regress/pg_regress' \
         share_contrib_dir='$(abs_top_builddir)/tmp_install$(datadir)/$(datamoduledir)' \
         $(PROVE) $(PG_PROVE_FLAGS) $(PROVE_FLAGS) $(if $(PROVE_TESTS),$(PROVE_TESTS),t/*.pl)
      endef
      --- the flags and the port
      454:PROVE = @PROVE@
      457:PG_PROVE_FLAGS = -I $(top_srcdir)/src/test/perl/ -I $(srcdir)
      459:PROVE_FLAGS =
      159:             [default_port=5432])
      --- against the install-check form
      1,2c1,2
      < define prove_check
      < echo "# +++ tap check in $(subdir) +++" && \
      ---
      > define prove_installcheck
      > echo "# +++ tap install-check in $(subdir) +++" && \
      8c8
      <    $(with_temp_install) \
      ---
      >    PATH="$(bindir):$(CURDIR):$$PATH" \
      11c11
      <    share_contrib_dir='$(abs_top_builddir)/tmp_install$(datadir)/$(datamoduledir)' \
      ---
      >    share_contrib_dir='$(DESTDIR)$(datadir)/$(datamoduledir)' \
      --- the suites that are not run by default
      662:# Store any configure-time setting for PG_TEST_EXTRA, but let environment
      668:PG_TEST_EXTRA ?= @PG_TEST_EXTRA@
      669:export PG_TEST_EXTRA
      the supported values: kerberos ldap libpq_encryption load_balance oauth regress_dump_restore sepgsql ssl wal_consistency_checking xid_wraparound
      --- and who calls it
      makefiles that call prove_check 34
      71:$(call recurse,check-world,src/test src/pl src/interfaces contrib src/bin src/tools/pg_bsd_indent,check)
      74:$(call recurse,installcheck-world,src/test src/pl src/interfaces contrib src/bin,installcheck)
  - name: "the build that did run them, and the other engines"
    run: cd /home/learner/lab/tp-t3 && test -s engines.txt && cat engines.txt
    expect: |
      === the build that did run them
      'PROVE=/usr/bin/prove'
      '--enable-tap-tests'
      TAP scripts installed under /usr: 0
      installed test directories: isolation perl regress
      --- what the project says about its own harness
      Perl-based TAP tests
      ====================
      
      src/test/perl/ contains shared infrastructure that's used by Perl-based tests
      across the source tree, particularly tests in src/bin and src/test. It's used
      to drive tests for backup and restore, replication, etc - anything that can't
      really be expressed using pg_regress or the isolation test framework.
      
      --- the other two engines
      mysql-test-run.pl    MISSING
      mysqltest            MISSING
      mysqlcheck           /usr/bin/mysqlcheck
      mysqlslap            /usr/bin/mysqlslap
      compile options of the file based engine 59  mentioning a test 0
      pg_amcheck         present
      pg_checksums       present
      pg_verifybackup    present
      pg_waldump         present
```
