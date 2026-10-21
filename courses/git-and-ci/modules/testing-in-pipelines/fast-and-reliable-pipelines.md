---
id: fast-and-reliable-pipelines
title: "Fast and reliable pipelines"
summary: "A pipeline is judged by two numbers nobody writes down: how long it makes people wait, and how often it is wrong. This lesson measures the first from `act`'s own step timings, puts it in a file the project agrees to, and halves it by sharding one suite across a matrix — which immediately breaks two tests that were correct one at a time, because splitting assumes the tests do not touch each other. Then the second number: a test that fails every other run on an unchanged tree, a classifier that runs it until it says `never`, `always` or `sometimes`, a retry that is only honest if it says it retried, a quarantine list that is a debt rather than a fix, and a case table that keeps the classifier itself from lying."
minutes: 115
objectives:
  - "Read step durations out of an `act` log and total them per job, and say why the longest job is the number that matters"
  - "Keep a duration budget in the repository and make it refuse rather than print"
  - "Shard one suite across a matrix with `fail-fast: false`, and read a log two jobs are writing into at once"
  - "Explain what sharding assumes about the tests, and recognise the failure that appears only when two of them run at once"
  - "Isolate shared state per test, and tell the difference between a correctness fix and a speed fix"
  - "Demonstrate a test that gives two answers on one commit, and show the tree was unchanged between the runs"
  - "Classify a failing test over repeated runs as never, always or sometimes, and branch on the verdict"
  - "Use a retry without letting it hide what it retried, and keep a quarantine list that does not quietly grow"
sources:
  - title: "Using a matrix for your jobs"
    url: https://docs.github.com/en/actions/using-jobs/using-a-matrix-for-your-jobs
  - title: "Using conditions to control job execution"
    url: https://docs.github.com/en/actions/using-jobs/using-conditions-to-control-job-execution
  - title: "act usage"
    url: https://nektosact.com/usage/index.html
resources:
  - title: "Eradicating Non-Determinism in Tests"
    url: https://martinfowler.com/articles/nonDeterminism.html
    kind: docs
    note: "The causes, one at a time: shared state, isolation, asynchrony, time. Written in 2011 and still the map."
  - title: "Flaky Tests at Google and How We Mitigate Them"
    url: https://testing.googleblog.com/2016/05/flaky-tests-at-google-and-how-we.html
    kind: docs
    note: "What the numbers look like at a scale where a one-in-fifty flake fails every build."
  - title: "Workflow syntax: jobs.<job_id>.strategy"
    url: https://docs.github.com/en/actions/using-workflows/workflow-syntax-for-github-actions#jobsjob_idstrategy
    kind: docs
    note: "`matrix`, `fail-fast` and `max-parallel`, which are the three knobs this lesson's split has."
---

## Where a pipeline spends its time

```console runnable
$ /bin/ls tests fixtures
fixtures:
t-broken.sh
t-flaky.sh
t-marker1.sh
t-marker2.sh

tests:
t-quick1.sh
t-quick2.sh
t-quick3.sh
t-slow1.sh
t-slow2.sh

$ cat tests/t-slow2.sh
#!/bin/sh
# Waiting for a marker that arrives late, written by a background shell.
set -u
. ./src/lib.sh
w=$(mktemp -d)
mkdir -p "$w/releases"
(sleep 2; printf 'v9\n' > "$w/releases/current") &
got=$(wait_for_marker 40 "$w/releases")
wait
rm -rf "${w:?}"
[ "$got" = v9 ] || { echo "wanted v9, got $got"; exit 1; }

$ s=$(date +%s); act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > ../run1.log 2>&1; echo "run exit status $?, wall $(( $(date +%s) - s )) seconds"
run exit status 0, wall 5 seconds

$ grep -E "(Success|Failure) - Main" ../run1.log
[ci/test]   ✅  Success - Main the suite [4.209348627s]

$ python3 tools/timings.py ../run1.log
timings: ci/test        Main the suite                   4209ms
timings: ci/test        the whole job                    4209ms
timings: longest job ci/test, 4209ms
```

The suite is five test files. Three of them return immediately; the other two wait. `t-slow1.sh` asks the library to wait for a marker that is never written, so it sits out the full timeout — twenty tries, a tenth of a second apart. `t-slow2.sh` is the honest version of the same thing: a background shell writes the marker after two seconds and the test waits for it to arrive. Neither is contrived. Every real suite has a handful of tests that wait for something, and they are where the time goes.

So the run takes about four seconds, and `act` says so. When a step finishes, `act` prints a line with the job in brackets, a tick or a cross, the word `Success` or `Failure`, the step's name, and the time the step took in brackets at the end. The name is prefixed with `Main` because every step has up to three phases — `Pre`, `Main` and `Post` — and only the main phase is the step's own work; an action that sets something up and tears it down again does it in the other two.

`tools/timings.py` reads those lines and nothing else. Its first pattern anchors on the job prefix, the `Main ` that starts the step name, and the bracketed duration at the end of the line; its second pattern turns the duration into milliseconds, because `act` prints whatever Go's own formatting gives it — `4.209348627s` here, a number of `ms` for a step under a second, and a leading `1m` once one runs past a minute. Three rows come out: the step, the job's total, and the longest job. With one job and one step all three say the same number, which is the clearest possible way to see what the tool is doing before the matrix makes it interesting.

Two numbers in that output do not match, and the difference is worth naming. The wall clock says five seconds; the job says 4209 milliseconds. The missing second is everything that is not a step: `act` reading the workflow, creating the container, binding the directory into it, and tearing it down afterwards. On the hosted service that gap is larger and more variable — a runner has to be allocated before any of your steps exist. Step timings tell you where your suite spends its time; they do not tell you how long someone waits for the pipeline, and [[ci-fundamentals]] measured the part of that wait the local runner is responsible for.

## A number the project agrees to

```console runnable
$ cat tools/budgets.txt
longest 3000

$ sh tools/budget.sh ../run1.log; echo "budget exit status $?"
budget: wanted 3000 ms or less, the longest job took 4209 ms
budget: over by 1209 ms
budget exit status 1
```

The budget is one line in a file: `longest 3000`. `tools/budget.sh` pulls the wanted number out of it with `sed -n 's/^longest //p'`, pulls the measured one out of `timings.py`'s last line with a second `sed` that captures the digits before `ms`, prints both in one sentence, and — this is the only part that matters — exits 1 when the measured number is greater. A budget that prints and returns zero is a comment. A budget that refuses is a rule.

Note which number it compares. Not the sum of the jobs, which is what the service bills you for; the longest single job, which is what a person waiting on a pull request experiences. Those two numbers move in opposite directions as you split work up: twelve one-minute jobs cost twelve minutes of machine time and make somebody wait one minute, while one twelve-minute job costs the same twelve minutes and makes them wait twelve. Deciding which to optimise is a real decision, and writing the budget down is how a team makes it once instead of arguing about it per pull request.

The file is in the repository, beside the tests, under review like everything else — so raising it is a diff somebody has to approve, with a reason in the commit message. That is the whole mechanism. A threshold kept in a dashboard is a number anybody can quietly change; a threshold kept in the tree has a history.

## One suite, two shards

```console runnable
$ cat .github/workflows/split.yml
name: split
on: [push, pull_request]
jobs:
  test:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        shard: [1, 2]
    steps:
      - name: the suite
        run: sh tools/suite.sh --shard ${{ matrix.shard }}/2

$ sed -n "/^files=/,/^fi/p" tools/suite.sh
files=$(find tests -name 't-*.sh' | sort)
if [ -n "$shard" ]; then
	k=${shard%/*}
	m=${shard#*/}
	files=$(printf '%s\n' "$files" | awk -v k="$k" -v m="$m" 'NR % m == k % m')
	SHARD=$k
	export SHARD
	echo "suite: shard $k of $m"
fi

$ act --list -W .github/workflows/split.yml 2>/dev/null
Stage  Job ID  Job name  Workflow name  Workflow file  Events           
0      test    test      split          split.yml      push,pull_request

$ s=$(date +%s); act push -W .github/workflows/split.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > ../run2.log 2>&1; echo "run exit status $?, wall $(( $(date +%s) - s )) seconds"
run exit status 0, wall 3 seconds

$ grep -E "^\[[^]]+\] +\| " ../run2.log
[split/test-2]   | suite: shard 2 of 2
[split/test-2]   | ok t-quick2.sh
[split/test-1]   | suite: shard 1 of 2
[split/test-1]   | ok t-quick1.sh
[split/test-1]   | ok t-quick3.sh
[split/test-2]   | ok t-slow1.sh
[split/test-2]   | suite: 2 tests, 0 failures, 0 quarantined
[split/test-1]   | ok t-slow2.sh
[split/test-1]   | suite: 3 tests, 0 failures, 0 quarantined

$ python3 tools/timings.py ../run2.log
timings: split/test-2   Main the suite                   2103ms
timings: split/test-1   Main the suite                   2093ms
timings: split/test-2   the whole job                    2103ms
timings: split/test-1   the whole job                    2093ms
timings: longest job split/test-2, 2103ms

$ sh tools/budget.sh ../run2.log; echo "budget exit status $?"
budget: wanted 3000 ms or less, the longest job took 2103 ms
budget exit status 0
```

The workflow declares a matrix with one dimension and two values, so one job definition becomes two jobs — the same mechanism [[github-actions]] used to build one thing on several platforms, pointed at one suite instead. `fail-fast: false` is the important line. Left at its default, `true`, the first shard to fail cancels its siblings, which is a sensible saving when the matrix is "does this build on five platforms" and precisely wrong when it is "here are the tests" — a cancelled shard means the next person to look does not know whether the other half was broken too, so they run it again and wait.

`tools/suite.sh` does the splitting itself, in one line of `awk`. The test files are collected with `find` and sorted so that the order is a property of the names rather than of the filesystem, then `NR % m == k % m` keeps the ones whose position matches the shard. For two shards, shard 1 keeps the odd positions and shard 2 the even ones, because `2 % 2` is zero. The suite also exports `SHARD` and announces which shard it is, which is what makes the log readable; a shard that does not say who it is turns a matrix into a guessing game.

`act --list` shows one row. The matrix is expanded when the run starts, not when the workflow is listed, so the listing tells you about the job definition and the run tells you about the jobs. The run names them `split/test-1` and `split/test-2` — the workflow, the job, and the matrix value — and both write into the same log at the same time. That is why every extraction in this lesson anchors on the bracketed prefix: the lines arrive interleaved, and the order between two different prefixes carries no information at all. Within one prefix the order is real.

The split works. Three seconds of wall clock instead of five, each shard a little over two seconds instead of one job at four, and the budget returns zero without comment. Look at why, though: the two slow tests are at positions four and five in the sorted list, so one went to each shard. That is luck. Balance by position is balance by accident, and the moment someone renames a test the two slow ones can land together and the longest job goes back to four seconds with the budget refusing again. Suites that care about this stop sharding by position and start sharding by measured duration — the same timings this lesson already has, fed back in.

## What splitting assumes about the tests

```console runnable
$ cat fixtures/t-marker1.sh
#!/bin/sh
# Writes its own value where the whole checkout can see it, then reads it
# back. Correct on its own, and correct beside every test that leaves that
# path alone. The wait is scaffolding: when the suite is sharded it holds
# this test until its twin has started, so the race happens on every run
# instead of one run in fifty.
set -u
. ./src/lib.sh
mine=v1
if [ -n "${SHARD:-}" ]; then
	printf 'here\n' > .rv-1
	i=0
	while [ ! -f .rv-2 ] && [ "$i" -lt 30 ]; do
		i=$((i + 1))
		sleep 0.1
	done
fi
write_marker "$mine" releases
sleep 3
got=$(read_marker releases)
rm -f .rv-1
[ "$got" = "$mine" ] || { echo "wanted $mine in the shared marker, got $got"; exit 1; }

$ grep -n "mine=\|\.rv-" fixtures/t-marker1.sh fixtures/t-marker2.sh
fixtures/t-marker1.sh:9:mine=v1
fixtures/t-marker1.sh:11:	printf 'here\n' > .rv-1
fixtures/t-marker1.sh:13:	while [ ! -f .rv-2 ] && [ "$i" -lt 30 ]; do
fixtures/t-marker1.sh:21:rm -f .rv-1
fixtures/t-marker2.sh:5:mine=v2
fixtures/t-marker2.sh:7:	printf 'here\n' > .rv-2
fixtures/t-marker2.sh:9:	while [ ! -f .rv-1 ] && [ "$i" -lt 30 ]; do
fixtures/t-marker2.sh:17:rm -f .rv-2

$ cp fixtures/t-marker1.sh fixtures/t-marker2.sh tests/

$ git add -A; git commit -qm "two tests, one path"; git rev-parse --short HEAD
4ae271c

$ sh tools/suite.sh; echo "suite exit status $?"
ok t-marker1.sh
ok t-marker2.sh
ok t-quick1.sh
ok t-quick2.sh
ok t-quick3.sh
ok t-slow1.sh
ok t-slow2.sh
suite: 7 tests, 0 failures, 0 quarantined
suite exit status 0

$ act push -W .github/workflows/split.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > ../run3.log 2>&1; echo "run exit status $?"
run exit status 1

$ grep -E "^\[[^]]+\] +\| " ../run3.log
[split/test-1]   | suite: shard 1 of 2
[split/test-2]   | suite: shard 2 of 2
[split/test-1]   | ok t-marker1.sh
[split/test-2]   | not ok t-marker2.sh
[split/test-1]   | ok t-quick1.sh
[split/test-2]   |     wanted v2 in the shared marker, got v1
[split/test-1]   | ok t-quick3.sh
[split/test-2]   | ok t-quick2.sh
[split/test-2]   | ok t-slow1.sh
[split/test-2]   | suite: 3 tests, 1 failures, 0 quarantined
[split/test-1]   | ok t-slow2.sh
[split/test-1]   | suite: 4 tests, 0 failures, 0 quarantined
```

Two tests arrive. Each writes its own value where the whole checkout can see it — the relative path `releases`, inside the working directory — waits, and reads it back. Read either one on its own and there is nothing wrong with it. Run the suite the way it has been run all lesson, one test after another, and all seven pass.

Shard it and the run fails. `act` returns 1; shard 2 reports `not ok t-marker2.sh` and the message `wanted v2 in the shared marker, got v1`; shard 1 passes. The two shards are two containers, and `--bind` mounts the same directory into both at the same path, so `releases/current` is one file with two writers. Both write, both wait three seconds, both read — and they read the same thing, because the second write landed before either read. Whoever wrote first is told the file holds somebody else's value and fails.

Which one fails is not fixed. It is whichever write lost the race, and that depends on container startup, scheduling and the disk. A check that asserted `t-marker2.sh` would be asserting the result of a race, so the only honest assertions here are that the run failed and that exactly one shard reported a failure.

The `if [ -n "${SHARD:-}" ]` block in those tests is scaffolding, and the comment says so. Each test writes a file saying it has arrived and waits up to three seconds for its twin's file before touching the contended path. Without it the collision depends on the two shards starting within three seconds of each other, which they do here but need not; with it the race happens on every run. That is worth doing deliberately. The first move against a race is not to fix it but to make it reproducible, because a failure that appears one run in fifty cannot be shown to be gone.

One more thing to be clear about, since the lab is smaller than the world. On the hosted service each shard runs on its own machine with its own checkout, so two shards cannot collide through the workspace — this exact collision is an artefact of running both containers against one bound directory. The class is not. Anything outside the checkout is shared the same way: a fixed port, a database or schema name, a cache key, a fixture file in a shared bucket, a row in an account both shards authenticate to. The workspace is simply the shared resource this lab has, and it produces the failure in the shape you will meet elsewhere.

## One directory per test

```console runnable
$ sed -i -e "s|^mine=|w=\$(mktemp -d)\nmine=|" -e "s| releases| \$w/releases|g" tests/t-marker1.sh tests/t-marker2.sh

$ grep -n "mktemp\|releases" tests/t-marker1.sh tests/t-marker2.sh
tests/t-marker1.sh:9:w=$(mktemp -d)
tests/t-marker1.sh:19:write_marker "$mine" $w/releases
tests/t-marker1.sh:21:got=$(read_marker $w/releases)
tests/t-marker2.sh:5:w=$(mktemp -d)
tests/t-marker2.sh:15:write_marker "$mine" $w/releases
tests/t-marker2.sh:17:got=$(read_marker $w/releases)

$ git add -A; git commit -qm "one directory per test"; git rev-parse --short HEAD
f2f43fa

$ act push -W .github/workflows/split.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > ../run4.log 2>&1; echo "run exit status $?"
run exit status 0

$ grep -E "^\[[^]]+\] +\| suite:" ../run4.log
[split/test-1]   | suite: shard 1 of 2
[split/test-2]   | suite: shard 2 of 2
[split/test-2]   | suite: 3 tests, 0 failures, 0 quarantined
[split/test-1]   | suite: 4 tests, 0 failures, 0 quarantined

$ sh tools/budget.sh ../run4.log; echo "budget exit status $?"
budget: wanted 3000 ms or less, the longest job took 5185 ms
budget: over by 2185 ms
budget exit status 1
```

The fix is two lines of `sed` and no new concepts. Each test takes a directory of its own from `mktemp -d` and writes its marker inside that, so the path is no longer a name two tests agree on. The sharded run passes, both shards report zero failures, and `act` returns 0. Isolation is the fix for shared state, and "give it a unique name" is the cheapest form of isolation there is — the same move as `mktemp -d` in the quick tests, a random database name per test, a port the operating system chose rather than one you picked.

And the budget still refuses. 5185 milliseconds against 3000: each shard now carries one of the two three-second marker tests on top of a two-second waiter. The correctness fix changed nothing about the duration, which is exactly as it should be, and the pipeline is now honest about two different problems instead of confusing them. The next move is a speed one and it is not raising the budget — it is the sleeps. A test that waits three seconds for something it controls is a test that could wait for the thing itself, the way `wait_for_marker` polls, and the lesson earlier in this module measured what polling costs: about a tenth of a second.

## The same commit, two answers

```console runnable
$ cat fixtures/t-flaky.sh
#!/bin/sh
# A test that fails every other time it is run. A real flake is timing or
# ordering; this one counts, so that a lesson can measure it.
set -u
s=${FLAKE_STATE:-.flake-count}
n=0
[ -f "$s" ] && n=$(cat "$s")
n=$((n + 1))
echo "$n" > "$s"
if [ $((n % 2)) = 1 ]; then
	echo "the marker service was not ready on attempt $n"
	exit 1
fi

$ cp fixtures/t-flaky.sh tests/t-flaky.sh; git add -A; git commit -qm "the suite now includes the flaky test"; git rev-parse --short HEAD
403a5bd

$ sh tools/suite.sh; echo "suite exit status $?"
not ok t-flaky.sh
    the marker service was not ready on attempt 1
ok t-marker1.sh
ok t-marker2.sh
ok t-quick1.sh
ok t-quick2.sh
ok t-quick3.sh
ok t-slow1.sh
ok t-slow2.sh
suite: 8 tests, 1 failures, 0 quarantined
suite exit status 1

$ sh tools/suite.sh; echo "suite exit status $?"
ok t-flaky.sh
ok t-marker1.sh
ok t-marker2.sh
ok t-quick1.sh
ok t-quick2.sh
ok t-quick3.sh
ok t-slow1.sh
ok t-slow2.sh
suite: 8 tests, 0 failures, 0 quarantined
suite exit status 0

$ cat .flake-count; git status --porcelain | wc -l
2
0
```

`fixtures/t-flaky.sh` keeps a counter in a file and fails on odd numbers. Real flakes do not count; they lose races, read clocks, depend on the order a map iterates in, or talk to something that is usually up. This one counts so that a lesson can measure it, and the comment in the file says as much, because a fixture that pretends to be something it is not teaches the wrong lesson twice.

Put it in `tests` and run the suite twice. The first run refuses with one failure and the message about the marker service; the second passes with none. Nothing was committed in between, nothing was edited, and the last two commands prove it: the counter file holds 2, and `git status --porcelain` prints nothing at all, so the working tree is exactly the commit. Same tree, same command, two answers.

That is the definition worth keeping. A flake is not a test that fails for a bad reason — plenty of tests fail for bad reasons and fail every single time, and those are easy. A flake is a test whose result is not a function of the code. Everything downstream breaks on it: a pipeline that refuses at random teaches people to press the button again, a bisect over a flaky test walks into noise and names an innocent commit, which is the one thing the automated search in [[debugging-and-automation]] cannot defend itself against, and a required check that is wrong one run in ten is a required check nobody believes. The counter file is in `.gitignore` along with the directory the marker tests make, which is why the tree stayed clean.

## Running it until it says which it is

```console runnable
$ sh tools/classify.sh tests/t-flaky.sh 4; echo "classify exit status $?"
classify: t-flaky.sh failed 2 of 4
verdict: sometimes
classify exit status 2

$ sh tools/classify.sh fixtures/t-broken.sh 4; echo "classify exit status $?"
classify: t-broken.sh failed 4 of 4
verdict: always
classify exit status 1

$ sh tools/classify.sh tests/t-quick2.sh 4; echo "classify exit status $?"
classify: t-quick2.sh failed 0 of 4
verdict: never
classify exit status 0
```

In one run a flake and a regression are the same observation: a red test. Telling them apart needs more than one run, which is all `tools/classify.sh` does. It runs one test file `k` times, counts the failures, prints the count, and reports one of three verdicts — `never`, `always`, `sometimes` — then exits 0, 1 or 2 to match. Three statuses rather than two, because a pipeline wants to branch three ways: pass, open a bug against the code, open a bug against the test.

The three runs here are the three verdicts. The flake fails twice in four, which is its parity doing exactly what it was built to do. The broken fixture fails four times in four: it asserts that the default release directory is called `publishes` when the library says `releases`, so it is not a flake at all, it is a test that disagrees with the code every time, and the message names both sides. The quick test fails zero times in four.

`k` is a sample size, and four is a cheap one. A coin-flip flake shows itself immediately; a flake that fails one run in fifty passes four runs in a row about nine times out of ten, and declaring it `never` on that evidence is how a flake gets closed as "could not reproduce". The number is a cost decision — runs against confidence — and the honest version of the tool would say how sure it is, not just what it saw. What it must never do is report `never` and let the caller read that as a proof.

## Retrying, and what the log has to keep

```console runnable
$ sh tools/retry.sh 3 sh tests/t-flaky.sh; echo "retry exit status $?"
the marker service was not ready on attempt 7
retry: attempt 1 of 3 failed
retry: succeeded on attempt 2 of 3, after 1 failures
retry exit status 0

$ sh tools/retry.sh 3 sh fixtures/t-broken.sh; echo "retry exit status $?"
wanted publishes, got releases
retry: attempt 1 of 3 failed
wanted publishes, got releases
retry: attempt 2 of 3 failed
wanted publishes, got releases
retry: attempt 3 of 3 failed
retry: gave up after 3 attempts
retry exit status 1
```

`tools/retry.sh` runs a command until it succeeds, up to `n` times. It prints a line for every attempt that failed, and — the only interesting line in the script — when it succeeds after at least one failure it says so, naming the attempt and the number of failures before it. On the flake that line appears and the status is 0. On the broken fixture the same message appears three times, then `gave up after 3 attempts`, then status 1.

A retry is a legitimate tool for one thing: a fault in the infrastructure. A registry that timed out, an apt mirror that hiccuped, a runner that lost its network for a second — none of those are facts about the change being tested, and refusing a pull request because of one wastes a person's afternoon. Retrying a *test* is a different act, and the difference is what gets written down. If a retried success is reported as a success, the pipeline has converted a flake into a green run and destroyed the only evidence that the flake exists. Nobody will fix what they cannot see. So the rule is not "never retry"; it is that a retry leaves a trace somewhere a person looks — a line in the log at minimum, and better, a count somebody reviews weekly.

It is also worth noticing what the retry did not tell us. Three attempts on the broken fixture produced three identical failures, which is strong evidence of a reproducible problem — but the retry had to be told how many times to try, and it reports a status, not a verdict. The classifier answers the question; the retry only survives it.

## A list that is a debt

```console runnable
$ cat tools/quarantine.txt
# One test file per line. A test on this list still runs and is still
# reported; it does not decide the exit status. Every line is a debt.

$ printf '%s\n' t-flaky.sh >> tools/quarantine.txt

$ sh tools/suite.sh; echo "suite exit status $?"
flaky t-flaky.sh
    the marker service was not ready on attempt 9
ok t-marker1.sh
ok t-marker2.sh
ok t-quick1.sh
ok t-quick2.sh
ok t-quick3.sh
ok t-slow1.sh
ok t-slow2.sh
suite: 8 tests, 0 failures, 1 quarantined
suite exit status 0

$ cp fixtures/t-broken.sh tests/t-broken.sh

$ sh tools/suite.sh; echo "suite exit status $?"
not ok t-broken.sh
    wanted publishes, got releases
ok t-flaky.sh
ok t-marker1.sh
ok t-marker2.sh
ok t-quick1.sh
ok t-quick2.sh
ok t-quick3.sh
ok t-slow1.sh
ok t-slow2.sh
suite: 9 tests, 1 failures, 0 quarantined
suite exit status 1

$ rm tests/t-broken.sh
```

Quarantine is the compromise everybody eventually makes. `tools/quarantine.txt` is a list of test file names, and the suite treats a failure from a listed test differently: it prints `flaky` instead of `not ok`, indents the message under it exactly as before, counts it in a separate column, and leaves it out of the number the exit status is made from. With the flake listed, the suite reports eight tests, zero failures and one quarantined, and returns 0 — so the pipeline stops refusing at random, and the failure is still in the log where it can be read.

Then a genuinely broken test arrives and the suite refuses again: nine tests, one failure, zero quarantined, status 1. The list protects exactly what is on it and nothing else, which is the property that makes it usable at all. Look closely at the counts in that second run, too: the flake is reported as a plain `ok` and the quarantined column is zero, because that column counts quarantined *failures* rather than listed tests. The flake happened to pass that time — its counter was even — and a quarantined test that passes is just a test that passed.

What makes this dangerous is that it works. The list removes the pain that would otherwise force the fix, and a list with no owner and no date grows until the suite is a formality. The file's own comment is the discipline: every line is a debt. In practice that means a name, a date and an issue per line, a review of the list on a schedule, and a hard rule that nothing joins it without a reproduction — because a test quarantined before anyone has shown what makes it fail is not a known flake, it is a failure nobody looked at.

## The table that pins the classifier

```console runnable
$ cat tools/cases.txt
tests/t-quick1.sh 4 never
fixtures/t-broken.sh 4 always
fixtures/t-flaky.sh 4 sometimes

$ sh tools/contract.sh; echo "contract exit status $?"
3 of 3 as the table says
contract exit status 0

$ sed -i "s/-eq \"\$k\"/-ge 1/" tools/classify.sh

$ sh tools/contract.sh; echo "contract exit status $?"
disagrees: fixtures/t-flaky.sh over 4 runs wanted sometimes got always
2 of 3 as the table says
contract exit status 1

$ git checkout -- tools/classify.sh; sh tools/contract.sh
3 of 3 as the table says
```

Everything in this lesson's second half rests on the classifier. If it mislabels, a flake gets filed against the code or a regression gets quarantined, and both are worse than the red test they came from — so the classifier gets tests of its own. `tools/cases.txt` holds three rows: a test file, how many runs to give it, and the verdict the classifier must reach. `tools/contract.sh` runs each row and compares, and it does one careful thing first: it points `FLAKE_STATE` at a fresh temporary file, so the flake's counter starts from zero every time the table runs. Without that, the table's answer would depend on how many times the rest of the lesson had already run the flake, which is a case suite that measures the order of the lesson instead of the rule.

Then the rule gets broken on purpose. In the classifier, `[ "$fails" -eq "$k" ]` becomes `[ "$fails" -ge 1 ]`, so anything that ever fails is reported as `always`. The quick test still says `never` and the broken fixture still says `always` — both rows pass, and a case table made only of those two rows would have reported three of three and let the change through. The row that catches it is the flake's, the one that distinguishes `sometimes` from `always`, and the output names it: wanted sometimes, got always, two of three. Restoring the file from the index puts the table back to three of three.

This is the second time in this module that a case table has earned its place on exactly one row — the previous lesson's was the row where the measured coverage equals the threshold. The pattern is the same and worth stating plainly: the rows that catch real changes are the ones at the boundaries between outcomes, and the rows in the middle of each outcome are the ones that make a table look thorough.

Taken together, the two halves of this lesson are two different questions a pipeline gets asked. How long did it take has an answer you can measure from the log and write into a file that refuses. Was it right has no single-run answer at all, and the machinery for it — repeated runs, a verdict, a retry that confesses, a list that is a debt, a table over the classifier — exists because the only way to know whether a result is about the code is to get the result more than once. The next lesson keeps the clock pointed at the same problem from the other side: not running the tests faster, but running fewer of them, chosen by what the change actually touched — and [[delivery]] inherits both numbers, because a release pipeline is judged by the same two.
```task
id: fast-measure-and-budget
title: Measure the pipeline, then halve it
goal: |
  `~/lab/testing-in-pipelines/clocking` holds the lab: a clone `work` with five test files in `tests`, two workflows in `.github/workflows` — `ci.yml` with one job and `split.yml` with a two-shard matrix — and the measuring tools in `tools`.

  Run both workflows with `act`, bound to the working tree, and measure them with `tools/timings.py` and `tools/budget.sh`.

  Write four files in the lab directory:

  - `onebudget.txt`: the exit status of `tools/budget.sh` on the one-job run;
  - `splitjobs.txt`: how many jobs `tools/timings.py` reports a total for in the sharded run;
  - `splitbudget.txt`: the exit status of `tools/budget.sh` on the sharded run;
  - `faster.txt`: `yes` if the sharded run's longest job was shorter than the one-job run's, `no` otherwise.
hints:
  - 'The container has no network, so the image has to be mapped on the command line and the pull suppressed.'
  - 'Redirect each run to its own log file and echo the status immediately afterwards; the budget tool reads a log, not a run.'
  - 'The timings tool prints one total line per job, and the words it uses for a total are always the same.'
  - 'The last line of the timings output ends in the longest job''s milliseconds, which is the number to compare.'
checks:
  - name: The one job is over the budget
    run: 'cd /home/learner/lab/testing-in-pipelines/clocking && cat onebudget.txt'
    expect: "1"
  - name: The matrix ran as two jobs
    run: 'cd /home/learner/lab/testing-in-pipelines/clocking && cat splitjobs.txt'
    expect: "2"
  - name: And the sharded run is inside the budget
    run: 'cd /home/learner/lab/testing-in-pipelines/clocking && cat splitbudget.txt'
    expect: "0"
  - name: Because the longest job got shorter
    run: 'cd /home/learner/lab/testing-in-pipelines/clocking && cat faster.txt'
    expect: "yes"
setup: |
  FAST_DIR=/home/learner/lab/testing-in-pipelines/clocking
  @include shared/fast-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/clocking
  cd $D/work
  act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > $D/one.log 2>&1
  act push -W .github/workflows/split.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > $D/split.log 2>&1
  sh tools/budget.sh $D/one.log > $D/b1.txt 2>&1
  echo $? > $D/onebudget.txt
  sh tools/budget.sh $D/split.log > $D/b2.txt 2>&1
  echo $? > $D/splitbudget.txt
  python3 tools/timings.py $D/split.log | grep -c 'the whole job' > $D/splitjobs.txt
  one=$(python3 tools/timings.py $D/one.log | sed -n 's/^timings: longest job [^,]*, \([0-9]*\)ms$/\1/p')
  two=$(python3 tools/timings.py $D/split.log | sed -n 's/^timings: longest job [^,]*, \([0-9]*\)ms$/\1/p')
  if [ "$two" -lt "$one" ]; then echo yes > $D/faster.txt; else echo no > $D/faster.txt; fi
```
```task
id: fast-make-the-split-safe
title: Make the split safe for the tests you have
goal: |
  `~/lab/testing-in-pipelines/sharding` holds the same lab. Two test files are waiting in `fixtures`: `t-marker1.sh` and `t-marker2.sh`, each writing its own value to the same path inside the checkout and reading it back.

  Put both in `tests` and commit them, because a bound run tests the working tree and the shards share it. Run the suite once with no sharding, then run the two-shard workflow. Then give each of the two tests a directory of its own from `mktemp -d`, commit that, and run the workflow again.

  Write four files in the lab directory:

  - `sequential.txt`: the exit status of `sh tools/suite.sh` with no sharding, before any fix;
  - `before.txt`: the exit status of the sharded run before the fix;
  - `shards.txt`: how many shards reported at least one failure in that run;
  - `after.txt`: the exit status of the sharded run after the fix.
hints:
  - 'One test at a time, nothing is racing, so the suite is the control for the experiment.'
  - 'Each shard prints its own summary line, prefixed with its job name; a summary with a failure count other than zero is the one to count.'
  - 'Which shard loses the race is not fixed, so count the shards that failed rather than naming one.'
  - 'The fix is a directory per test: take one with `mktemp -d` and put the marker path inside it.'
checks:
  - name: One test at a time, both pass
    run: 'cd /home/learner/lab/testing-in-pipelines/sharding && cat sequential.txt'
    expect: "0"
  - name: Two at once, the run fails
    run: 'cd /home/learner/lab/testing-in-pipelines/sharding && cat before.txt'
    expect: "1"
  - name: And exactly one shard is the one that failed
    run: 'cd /home/learner/lab/testing-in-pipelines/sharding && cat shards.txt'
    expect: "1"
  - name: A directory each, and the matrix is green
    run: 'cd /home/learner/lab/testing-in-pipelines/sharding && cat after.txt'
    expect: "0"
setup: |
  FAST_DIR=/home/learner/lab/testing-in-pipelines/sharding
  @include shared/fast-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/sharding
  cd $D/work
  cp fixtures/t-marker1.sh fixtures/t-marker2.sh tests/
  git add -A
  git commit -qm "two tests, one path"
  sh tools/suite.sh > $D/seq.log 2>&1
  echo $? > $D/sequential.txt
  act push -W .github/workflows/split.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > $D/before.log 2>&1
  echo $? > $D/before.txt
  grep -cE '^\[[^]]+\] +\| suite: [0-9]+ tests, [1-9]' $D/before.log > $D/shards.txt
  sed -i -e 's|^mine=|w=$(mktemp -d)\nmine=|' -e 's| releases| $w/releases|g' tests/t-marker1.sh tests/t-marker2.sh
  git add -A
  git commit -qm "one directory per test"
  act push -W .github/workflows/split.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > $D/after.log 2>&1
  echo $? > $D/after.txt
```
```task
id: fast-tell-a-flake-from-a-regression
title: Tell a flake from a regression
goal: |
  `~/lab/testing-in-pipelines/classifying` holds the same lab. `fixtures` has two failing tests in it: `t-flaky.sh`, which fails every other time it runs, and `t-broken.sh`, which fails every time.

  Use `tools/classify.sh` to give each of `tests/t-quick1.sh`, `fixtures/t-flaky.sh` and `fixtures/t-broken.sh` six runs, in that order, and `tools/retry.sh` to run each failing one up to three times.

  Write four files in the lab directory:

  - `verdicts.txt`: the three verdicts, one per line, in the order the tests are named above;
  - `statuses.txt`: the three exit statuses of `tools/classify.sh`, one per line, in the same order;
  - `retried.txt`: the exit status of `tools/retry.sh` running the flaky test up to three times;
  - `gaveup.txt`: the last line `tools/retry.sh` printed when it ran the broken test up to three times.
hints:
  - 'The classifier prints the verdict on its own line, prefixed with one word and a colon.'
  - 'Capture the exit status immediately after each run, before anything else overwrites it.'
  - 'Three attempts are always enough for a test that fails every other time.'
  - 'The last line of a run is what `tail -n 1` gives you.'
checks:
  - name: Never, sometimes, always
    run: 'cd /home/learner/lab/testing-in-pipelines/classifying && paste -sd" " verdicts.txt'
    expect: "never sometimes always"
  - name: And the three statuses that match them
    run: 'cd /home/learner/lab/testing-in-pipelines/classifying && paste -sd" " statuses.txt'
    expect: "0 2 1"
  - name: A retry gets past the flake
    run: 'cd /home/learner/lab/testing-in-pipelines/classifying && cat retried.txt'
    expect: "0"
  - name: And gives up on the regression
    run: 'cd /home/learner/lab/testing-in-pipelines/classifying && cat gaveup.txt'
    expect: "retry: gave up after 3 attempts"
setup: |
  FAST_DIR=/home/learner/lab/testing-in-pipelines/classifying
  @include shared/fast-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/classifying
  cd $D/work
  : > $D/verdicts.txt
  : > $D/statuses.txt
  for t in tests/t-quick1.sh fixtures/t-flaky.sh fixtures/t-broken.sh; do
      sh tools/classify.sh "$t" 6 > $D/c.log 2>&1
      echo $? >> $D/statuses.txt
      sed -n 's/^verdict: //p' $D/c.log >> $D/verdicts.txt
  done
  sh tools/retry.sh 3 sh fixtures/t-flaky.sh > $D/r1.log 2>&1
  echo $? > $D/retried.txt
  sh tools/retry.sh 3 sh fixtures/t-broken.sh > $D/r2.log 2>&1
  tail -n 1 $D/r2.log > $D/gaveup.txt
```
```task
id: fast-quarantine-and-the-table
title: Quarantine one test, and keep the classifier honest
goal: |
  `~/lab/testing-in-pipelines/quarantining` holds the same lab, with the flaky test already copied into `tests` as `t-flaky.sh`.

  Put it on the quarantine list in `tools/quarantine.txt` and run the suite twice, so that it meets both of the flake's answers. Then copy `fixtures/t-broken.sh` into `tests` and run the suite once more. Finally, run the case suite over the classifier, change `tools/classify.sh` so that a test that fails at all is reported as failing always, and run the case suite again before restoring the file from the index.

  Write four files in the lab directory:

  - `runs.txt`: how many of the two quarantined runs refused;
  - `broken.txt`: the exit status of the suite with the broken test in `tests`;
  - `disagreed.txt`: the test file `tools/contract.sh` named when the classifier was changed;
  - `restored.txt`: the count line `tools/contract.sh` printed once the classifier was back.
hints:
  - 'The list holds one file name per line, and comments start with a hash.'
  - 'A quarantined failure is reported, counted in its own column, and left out of the exit status.'
  - 'The comparison that decides the `always` verdict is the one to change, and the index still has the original.'
  - 'The case suite prints one line per row that disagrees, naming the file and both verdicts.'
checks:
  - name: Neither quarantined run refused
    run: 'cd /home/learner/lab/testing-in-pipelines/quarantining && cat runs.txt'
    expect: "0"
  - name: The broken test is not on the list, so the suite refuses
    run: 'cd /home/learner/lab/testing-in-pipelines/quarantining && cat broken.txt'
    expect: "1"
  - name: The case suite caught the changed classifier
    run: 'cd /home/learner/lab/testing-in-pipelines/quarantining && cat disagreed.txt'
    expect: "fixtures/t-flaky.sh"
  - name: And agrees again once the file is back
    run: 'cd /home/learner/lab/testing-in-pipelines/quarantining && cat restored.txt'
    expect: "3 of 3 as the table says"
setup: |
  FAST_DIR=/home/learner/lab/testing-in-pipelines/quarantining
  @include shared/fast-start.sh
  cp fixtures/t-flaky.sh tests/t-flaky.sh
  git add -A
  git commit -qm "the suite now includes the flaky test"
solution: |
  D=/home/learner/lab/testing-in-pipelines/quarantining
  cd $D/work
  printf '%s\n' t-flaky.sh >> tools/quarantine.txt
  n=0
  sh tools/suite.sh > $D/q1.log 2>&1 || n=$((n + 1))
  sh tools/suite.sh > $D/q2.log 2>&1 || n=$((n + 1))
  echo $n > $D/runs.txt
  cp fixtures/t-broken.sh tests/t-broken.sh
  sh tools/suite.sh > $D/q3.log 2>&1
  echo $? > $D/broken.txt
  rm tests/t-broken.sh
  sed -i 's/-eq "$k"/-ge 1/' tools/classify.sh
  sh tools/contract.sh > $D/c1.log 2>&1
  sed -n 's/^disagrees: \([^ ]*\) .*$/\1/p' $D/c1.log > $D/disagreed.txt
  git checkout -- tools/classify.sh
  sh tools/contract.sh > $D/c2.log 2>&1
  grep 'as the table says' $D/c2.log > $D/restored.txt
```
```quiz
id: fast-what-the-budget-compares
question: "The budget compares the longest single job in a run against a number in a file, rather than the total of all the jobs. Why that number?"
options:
  - id: a
    text: "Jobs run at the same time, so the pipeline's duration is its longest path — which is what somebody waiting on a pull request actually experiences"
    correct: true
  - id: b
    text: "The total is unavailable locally, because `act` prints a duration per step and never adds them up"
  - id: c
    text: "The longest job is the only one whose timing is accurate; shorter jobs are dominated by container startup and cannot be compared"
  - id: d
    text: "Because a matrix job's siblings are cancelled when one of them is slowest, so the total would count work that never finished"
explanation: |
  Two different numbers come out of the same run, and they move in opposite directions when you split work up. The total of the jobs is machine time — what the service bills, and what a budget about cost would measure. The longest job is wall clock, and that is what a person waiting for a green tick lives through: twelve one-minute shards cost twelve minutes and make them wait one. A project has to decide which of the two it is defending, and putting the number in a file under review is how it decides once. Answer **b** is wrong on the facts, since adding the per-step durations is exactly what the timings tool does and it prints a total per job. Answer **c** inverts the real caveat: short jobs are dominated by startup, which is why the step timings in this lesson are smaller than the wall clock, but that affects every job equally and is a reason to distrust small numbers rather than to prefer the largest one. Answer **d** describes `fail-fast`, which cancels siblings when one *fails* and has nothing to do with duration — and which this lesson's matrix switches off.
```
```quiz
id: fast-why-one-at-a-time-passed
question: "The two marker tests pass when the suite runs them one after another and one of them fails when the suite is sharded across two jobs. What does that tell you, and what should the check assert?"
options:
  - id: a
    text: "They share a path in the checkout, which both shards have mounted, so the failure is about two tests running at once rather than about the code; a check can assert that the run failed and that one shard did, but not which one"
    correct: true
  - id: b
    text: "Sharding runs each test twice, once per shard, so the second copy overwrote the first; the check should assert that the test appears twice in the log"
  - id: c
    text: "The failing shard was given the slower half of the suite and timed out; the check should assert the shard's duration stayed under the budget"
  - id: d
    text: "The matrix sets `fail-fast: false`, which allows a shard to continue after a failure and leaves the marker in an inconsistent state; the check should assert the flag is set"
explanation: |
  Each test writes its own value to one relative path and reads it back, which is correct for as long as it is the only thing writing there. `--bind` mounts the same directory into both containers at the same path, so the two shards are two writers of one file: both write, both wait, both read the value that landed second, and whoever wrote first is told the file holds somebody else's value. The result is a pipeline that is correctly refusing — something *is* wrong — while pointing at a test that is not. Which shard loses is decided by startup and scheduling, so naming one in an assertion is asserting the outcome of a race; the stable facts are the exit status and the number of shards that failed. Answer **b** misreads sharding, which sends each test to exactly one shard — the reason this lab needs two tests rather than one. Answer **c** invents a timeout nothing reported. Answer **d** has the flag's purpose backwards: `fail-fast: false` keeps the other shard running so you learn whether it was broken too, and it neither causes nor hides this collision.
```
```quiz
id: fast-retry-or-regression
question: "A step fails and then passes on its second attempt. What has the retry established, and what still has to happen?"
options:
  - id: a
    text: "That the failure was not reproducible on this attempt, nothing more; the retry has to say that it retried, and the classifier over repeated runs is what separates a flake from a regression"
    correct: true
  - id: b
    text: "That the first failure was an infrastructure fault, since a code regression cannot pass on a retry; nothing more is needed once the step is green"
  - id: c
    text: "That the test is flaky, which the retry has now worked around; the right follow-up is to add it to the quarantine list so the retry is no longer needed"
  - id: d
    text: "Nothing at all, because a retried step's status is discarded and the job reports the first result"
explanation: |
  A retry is a legitimate answer to a fault in the infrastructure — a registry timeout, a mirror hiccup, a lost second of network — because none of those are facts about the change under test. It is not an answer to a test that is wrong, and the two look identical from inside a single attempt. What makes the difference is evidence across runs, which is what the classifier produces: never, always, or sometimes, from `k` attempts. The one thing a retry must not do is stay quiet. A retried success reported as a plain success has converted a flake into a green run and destroyed the only trace that anything happened, and nobody fixes what they cannot see — so the script in this lesson names the attempt it succeeded on and how many failures came first. Answer **b** draws a conclusion the single observation does not support: a genuine regression under a race can pass sometimes too. Answer **c** reaches for quarantine before the flake has been reproduced, which is the habit that turns the list into a graveyard; the reproduction comes first. Answer **d** is simply not how a retry works here, or in any runner.
```
```quiz
id: fast-what-quarantine-changes
question: "A test file's name is added to `tools/quarantine.txt`. What changes about the suite, and what does not?"
options:
  - id: a
    text: "A failure from that one file is still run, still printed and still counted in its own column, but is left out of the number the exit status comes from; nothing else is covered, and the line is a debt until somebody removes it"
    correct: true
  - id: b
    text: "The file is skipped, so the suite is faster and its output no longer mentions the test at all"
  - id: c
    text: "Every intermittent failure stops deciding the exit status, because the list turns on a mode in which only reproducible failures count"
  - id: d
    text: "The failure is recorded as a warning that a later job can fail on, so the gate is deferred rather than removed"
explanation: |
  Quarantine is narrow on purpose. The listed test runs exactly as before, its failure is printed with its message under a different word, and it is counted in a column of its own; what it loses is its vote on the exit status. Everything not on the list keeps its vote, which is what the second run in the lesson shows: a genuinely broken test arrives and the suite refuses, list or no list. Two things are worth holding on to. The count is of quarantined *failures*, not of listed files, so a quarantined test that happens to pass is reported as an ordinary pass. And the mechanism works, which is the danger — it removes the pain that would otherwise force the fix, so a line with no owner, no date and no reproduction behind it will sit there until the suite means nothing. Answer **b** describes skipping, which also loses the message and the evidence. Answer **c** credits the suite with a judgement it cannot make in one run; only the classifier, over several, can say which failures are intermittent. Answer **d** describes a deferred gate, which is a reasonable design and not this one.
```
