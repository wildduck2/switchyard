---
id: coverage-and-reports
title: "Coverage and reports"
summary: "A suite that prints `ok` is evidence for whoever was watching. This lesson makes it leave two machine-readable reports instead — a JUnit document and a coverage report from a library that records which of its functions ran — puts a threshold on the number, and uploads both to the local artifact server with the three HTTP calls the upload action makes. The run that matters is the failing one: the suite fails, the threshold step never runs, coverage stays at a hundred per cent, and a job with `if: always()` publishes the reports anyway. Then the whole thing becomes one JSON record for a pull request, with every report named by its checksum, and a case table pins the one rule the record depends on."
minutes: 115
objectives:
  - "Instrument a library so a run can say which of its functions were exercised, and read the coverage report it produces"
  - "Write a JUnit document from a suite and read its counts and failures back with the tools a pipeline has"
  - "Keep a coverage threshold in the repository, and make a refusal name the uncovered code rather than only the number"
  - "Hand a path from one job to another with `$GITHUB_OUTPUT` and `needs.<job>.outputs`, and run two jobs on two kinds of runner"
  - "Upload an artifact with the three calls the upload action makes, and say where its address and credential come from"
  - "Explain why the reports must be published by a job with `if: always()` and what the default step condition does to a later step"
  - "Say why a hundred per cent coverage and a failing suite are not a contradiction"
  - "Write a pull request record holding the counts, the coverage against its threshold, and every report with its checksum, and verify it"
sources:
  - title: "Storing and sharing data from a workflow"
    url: https://docs.github.com/en/actions/using-workflows/storing-workflow-data-as-artifacts
  - title: "Defining outputs for jobs"
    url: https://docs.github.com/en/actions/using-jobs/defining-outputs-for-jobs
  - title: "actions/upload-artifact"
    url: https://github.com/actions/upload-artifact
  - title: "act usage: the artifact server"
    url: https://nektosact.com/usage/index.html
resources:
  - title: "JUnit XML, as the tools actually read it"
    url: https://github.com/testmoapp/junitxml
    kind: docs
    note: "The attributes and elements every reporting tool agrees on, and the many it does not."
  - title: "About self-hosted runners"
    url: https://docs.github.com/en/actions/hosting-your-own-runners/managing-self-hosted-runners/about-self-hosted-runners
    kind: docs
    note: "Why the second job in this lesson has the machine's tools and no checkout."
  - title: "jq manual"
    url: https://jqlang.github.io/jq/manual/
    kind: docs
    note: "The one tool for writing and reading the record, used here for both."
---

## A library that says which parts of it ran

```console runnable
$ sed -n "1,20p" src/lib.sh
#!/bin/sh
# The release library the suite exercises. Every function announces itself to
# the coverage recorder on its first line and is otherwise ordinary; that one
# line is all the instrumentation a report of this kind needs.
_cov() {
	[ -n "${COV_FILE:-}" ] || return 0
	echo "$1" >> "$COV_FILE"
}

release_dir() {
	_cov release_dir
	printf '%s\n' "${1:-releases}"
}

write_marker() {
	_cov write_marker
	d=$(release_dir "${2:-}")
	mkdir -p "$d"
	printf '%s\n' "$1" > "$d/current"
}

$ cat tests/t-prune.sh
#!/bin/sh
# Pruning counts what it removed and leaves the current marker alone.
set -u
. ./src/lib.sh
w=$(mktemp -d)
write_marker v3 "$w/releases"
: > "$w/releases/old-v1"
: > "$w/releases/old-v2"
n=$(prune_old "$w/releases")
left=$(read_marker "$w/releases")
rm -rf "${w:?}"
[ "$n" = 2 ] || { echo "wanted 2 pruned, got $n"; exit 1; }
[ "$left" = v3 ] || { echo "wanted v3 still current, got $left"; exit 1; }

$ /bin/ls tests fixtures
fixtures:
t-rollback.sh

tests:
t-default.sh
t-marker.sh
t-missing.sh
t-prune.sh
```

Coverage is a measurement, and like every measurement it needs something in the thing being measured. Here that something is one line per function. `_cov` appends the name it is given to the file named by `COV_FILE`, and returns immediately when that variable is unset — so the library behaves identically in a release, carries no dependency, and costs one function call. A real coverage tool does the same thing at the granularity of lines, by rewriting the source before it runs or by hooking the language's interpreter, and the reason this lab counts functions is that the mechanism is then visible in four lines instead of hidden in a framework.

The test files are ordinary scripts. Each sources the library, does its work inside a directory from `mktemp -d`, cleans up, and asserts with a message that names what it wanted and what it got — which is the whole art of a failure message, because that line is what a person reads first and often all they read. Four of them are in `tests`. A fifth, for rolling back to a kept release, is sitting in `fixtures`: written, reviewed, never wired up. That is not a contrivance; it is the single most common way a test stops protecting anything.

## The suite, and the two reports it leaves behind

```console runnable
$ sh tools/suite.sh; echo "suite exit status $?"
ok default
ok marker
ok missing
ok prune
suite: 4 tests, 0 failures
coverage: 4 of 5 functions, 80%
suite exit status 0

$ cat reports/coverage.txt
hit prune_old
hit read_marker
hit release_dir
miss rollback_to
hit write_marker
coverage: 4 of 5 functions, 80%

$ git status --porcelain | wc -l
0
```

The suite prints a line per test in the oldest format there is — `ok` and `not ok` — and then two summary lines: what it ran, and what it covered. The exit status is about the failures, not the coverage, which is the first of this lesson's separations: whether the code works and how much of it was looked at are two questions with two answers.

The coverage report is one line per function, `hit` or `miss`, then the measurement. The missed one is `rollback_to`, and the reason is the test file sitting in the wrong directory. Note what the report does not say: it does not say the rollback function is broken. It says nothing whatever about that function, which is the point of the report.

The last command is there to make a small thing explicit. `reports/` is in `.gitignore`, so writing both reports leaves the repository exactly as committed. That matters more here than it would on the hosted service: a locally bound run tests the working tree, so a run that dirtied the tree would make the next commit's evidence a claim about content no commit holds — the trap the previous module's recorder refuses to fall into.

## A report a machine reads

```console runnable
$ cat reports/junit.xml
<?xml version="1.0" encoding="UTF-8"?>
<testsuite name="suite" tests="4" failures="0">
  <testcase classname="suite" name="default"/>
  <testcase classname="suite" name="marker"/>
  <testcase classname="suite" name="missing"/>
  <testcase classname="suite" name="prune"/>
</testsuite>

$ sh tools/report.sh; echo "report exit status $?"
report: 4 tests, 0 failures
report exit status 0
```

This is JUnit XML, which is not a standard so much as a settlement: a `testsuite` element carrying the counts as attributes, and a `testcase` element per test carrying a class name and a name, with a `failure` element inside the ones that failed. Nearly every test runner in every language can emit it and nearly every CI system can read it, which is the only reason to use a format whose counts are redundant with its own children.

`tools/report.sh` reads it back the way a pipeline usually does, with `sed`: the two counts out of the `testsuite` element's attributes, then the name and message of every failure. Four tests, no failures, exit status 0 — so the report is also a gate, and anything that can read the file can apply its own rule to it without rerunning the suite. That is what a machine-readable report is for: the run happens once, and the reading of it happens wherever somebody needs an answer.

## The number, and the rule about the number

```console runnable
$ cat tools/thresholds.txt
coverage 80

$ sh tools/threshold.sh; echo "threshold exit status $?"
threshold: wanted 80%, measured 80%
threshold exit status 0

$ sed -i "s/^coverage 80/coverage 100/" tools/thresholds.txt

$ sh tools/threshold.sh; echo "threshold exit status $?"
threshold: wanted 100%, measured 80%
threshold: not covered: rollback_to
threshold exit status 1

$ git mv fixtures/t-rollback.sh tests/t-rollback.sh

$ sh tools/suite.sh | tail -2
suite: 5 tests, 0 failures
coverage: 5 of 5 functions, 100%

$ sh tools/threshold.sh; echo "threshold exit status $?"
threshold: wanted 100%, measured 100%
threshold exit status 0

$ cat reports/coverage.txt
hit prune_old
hit read_marker
hit release_dir
hit rollback_to
hit write_marker
coverage: 5 of 5 functions, 100%
```

The rule lives in `tools/thresholds.txt`, in the repository, which makes raising it a commit somebody reviews rather than a number somebody changes in a web form at four in the afternoon. The tool prints both sides of the comparison every time, because a rule that only speaks when it refuses teaches nobody what it is doing.

Ask for a hundred per cent and the refusal names `rollback_to`. That naming is the difference between a useful threshold and a hated one: a percentage says how much is missing and nothing about what to do, while a list of uncovered functions is a task. Here the task is a `git mv` — the test existed all along — and with it the suite runs five tests, every function is hit, and the threshold passes.

Thresholds of this kind work best as a ratchet: the number may go up when coverage goes up, and a commit that lowers it is a commit that has to argue for itself in review. What they cannot do is tell you whether the tests are any good, which the failing run later in this lesson demonstrates rather bluntly.

## Two jobs, two kinds of runner

```console runnable
$ cat .github/workflows/ci.yml
name: ci
on: [push, pull_request]
jobs:
  test:
    runs-on: ubuntu-latest
    outputs:
      workspace: ${{ steps.where.outputs.dir }}
    steps:
      - id: where
        name: where this ran
        run: echo "dir=$GITHUB_WORKSPACE" >> "$GITHUB_OUTPUT"
      - name: the suite
        run: sh tools/suite.sh
      - name: the coverage threshold
        run: sh tools/threshold.sh
  publish:
    needs: test
    if: always()
    runs-on: self-hosted
    steps:
      - name: upload the reports
        run: |
          W='${{ needs.test.outputs.workspace }}'
          echo "the reports are in $W"
          sh "$W/tools/upload.sh" reports "$W/reports/junit.xml" "$W/reports/coverage.txt"

$ act --list -W .github/workflows/ci.yml 2>/dev/null
Stage  Job ID   Job name  Workflow name  Workflow file  Events           
0      test     test      ci             ci.yml         push,pull_request
1      publish  publish   ci             ci.yml         push,pull_request
```

Three things in this workflow have not appeared before.

The test job declares an output. A variable set in one step's shell dies with that shell, so the way a step publishes a value is to write a `name=value` line into the file named by `$GITHUB_OUTPUT`; the step needs an `id` so that the value can be addressed, and the job's `outputs` block lifts it to the job, where another job reads it as `needs.test.outputs.workspace`. What is being passed here is the path the suite ran in, because the second job will need to find the reports.

The publish job waits for the test job with `needs`, and then overrides what `needs` would otherwise imply with `if: always()`. Without that condition a dependent job runs only if everything it needs succeeded, which for a job whose purpose is to publish reports is precisely backwards.

And the two jobs name different runners. `ubuntu-latest` is mapped to the container image, where the suite runs with nothing but a shell and the standard text tools. `self-hosted` is mapped to this machine, which has `curl` — the container does not, and in a sandbox with no network nothing can install it. On the hosted service the same split exists for the same kind of reason: a self-hosted runner is a machine somebody looks after, with whatever is installed on it, and no checkout unless the workflow asks for one, which is exactly why this job has to be told where the repository is.

`act --list` shows the consequence of `needs` rather than the order in the file: stage 0 is the test job, stage 1 is the publish job.

## The run

```console runnable
$ git status --short
R  fixtures/t-rollback.sh -> tests/t-rollback.sh
 M tools/thresholds.txt

$ git add -A; git commit -qm "wire up the rollback test, and ask for all of it"; git rev-parse --short HEAD
df5ad72

$ act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --artifact-server-path ../arts1 > ../run1.log 2>&1; echo "run exit status $?"
run exit status 0

$ grep -E "^\[[^]]+\] +(⭐|✅|❌|\| )" ../run1.log | grep -v 'Set up job'
[ci/test] ⭐ Run Main where this ran
[ci/test]   ✅  Success - Main where this ran [24.470375ms]
[ci/test] ⭐ Run Main the suite
[ci/test]   | ok default
[ci/test]   | ok marker
[ci/test]   | ok missing
[ci/test]   | ok prune
[ci/test]   | ok rollback
[ci/test]   | suite: 5 tests, 0 failures
[ci/test]   | coverage: 5 of 5 functions, 100%
[ci/test]   ✅  Success - Main the suite [42.971042ms]
[ci/test] ⭐ Run Main the coverage threshold
[ci/test]   | threshold: wanted 100%, measured 100%
[ci/test]   ✅  Success - Main the coverage threshold [21.636041ms]
[ci/test] ⭐ Run Complete job
[ci/test]   ✅  Success - Complete job
[ci/publish] ⭐ Run Main upload the reports
[ci/publish]   | the reports are in /home/learner/lab/testing-in-pipelines/reporting/work
[ci/publish]   | upload: container for reports on run 1
[ci/publish]   | upload: sent junit.xml, 333 bytes
[ci/publish]   | upload: sent coverage.txt, 112 bytes
[ci/publish]   | upload: finalised reports, 445 bytes
[ci/publish]   ✅  Success - Main upload the reports [16.147042ms]
[ci/publish] ⭐ Run Complete job
[ci/publish]   ✅  Success - Complete job

$ git status --porcelain | wc -l
0
```

The commit comes first, deliberately. A bound run reads the working tree, so committing before running is what makes the run's result a fact about the commit — the rule the previous lesson's recorder enforces by refusing a dirty tree.

Then the run, and every piece of it is visible. The first step writes the workspace path into the outputs file and says nothing. The suite prints its six lines inside the container. The threshold step compares and passes. Then the second job starts, on the machine this time, and the first thing it prints is the path it was handed: the real path of the repository on the machine, which the container also saw under that name because `--bind` gives the job the directory as it stands rather than a copy. Three upload lines follow, and the run exits 0.

The last command is the same check as before and for the same reason: after a run that wrote two reports, the repository is still exactly as committed.

## What an upload is

```console runnable
$ sed -n "/^base=/,/^url=/p" tools/upload.sh
base="${ACTIONS_RUNTIME_URL}_apis/pipelines/workflows/${GITHUB_RUN_ID}/artifacts"
auth="Authorization: Bearer ${ACTIONS_RUNTIME_TOKEN}"
c=$(curl -sS -X POST "$base?api-version=6.0-preview" -H "$auth" \
	-H "Content-Type: application/json" \
	-d "{\"Type\":\"actions_storage\",\"Name\":\"$name\"}")
url=$(printf '%s' "$c" | sed -n 's/.*"fileContainerResourceUrl":"\([^"]*\)".*/\1/p')

$ grep -n "curl -sS -X" tools/upload.sh
11:c=$(curl -sS -X POST "$base?api-version=6.0-preview" -H "$auth" \
22:	curl -sS -X PUT "$url?itemPath=$name%2F$b" -H "$auth" \
29:curl -sS -X PATCH "$base?api-version=6.0-preview&artifactName=$name" -H "$auth" \

$ find ../arts1 -type f | sort
../arts1/1/reports/coverage.txt
../arts1/1/reports/junit.xml

$ diff ../arts1/1/reports/coverage.txt reports/coverage.txt; echo "differences in the uploaded report: $?"
differences in the uploaded report: 0
```

`actions/upload-artifact` is a JavaScript program that makes three HTTP calls, and no action can be fetched in this sandbox, so `tools/upload.sh` makes them instead.

The address comes from the runner. `ACTIONS_RUNTIME_URL` is where the artifact service lives and `ACTIONS_RUNTIME_TOKEN` is the credential for it, both exported into every step; locally they point at the small server act starts because of `--artifact-server-path`, and on the hosted service they point at GitHub's. That is the whole trick of running a workflow locally: the shape of the interface is the same, so the client does not need to know which one it is talking to. Note where the credential appears — in an `Authorization` header built into a variable, and in nothing that is ever printed. A token that reaches a log has reached everybody who can read the log.

The three calls are a create, a put and a finalise. The POST asks for a container for an artifact of a given name, and the reply carries the URL to put files into. Each PUT names the path the file should have inside the artifact, with the separator percent-encoded, and declares its byte range and length, because the real service accepts a file in several blocks and this is the degenerate case of one. The PATCH closes the artifact with the total size, which is what makes it visible as a finished artifact rather than a container somebody is still filling.

What lands is a directory. Act's artifact server writes under the path it was given, in a directory named after the run — always 1 locally, because there is nothing to count up here, while the hosted run id is unique and is the identifier people later use to find the artifact. Inside it are the two files, under the artifact name, and the uploaded coverage report differs from the local one in nothing: the last command compares them and prints the status, and a `diff` that exits 0 is a `diff` that found no differences.

## A failure that has to be reported anyway

```console runnable
$ sed -i "s/n=\$((n + 1))/n=\$((n + 2))/" src/lib.sh

$ git diff --unified=0 src/lib.sh | tail -3
@@ -36 +36 @@ prune_old() {
-		n=$((n + 1))
+		n=$((n + 2))

$ git add -A; git commit -qm "a regression in the pruning count"; git rev-parse --short HEAD
2f8542b

$ act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --artifact-server-path ../arts2 > ../run2.log 2>&1; echo "run exit status $?"
run exit status 1

$ grep -E "^\[[^]]+\] +(⭐|✅|❌|\| )" ../run2.log | grep -v 'Set up job'
[ci/test] ⭐ Run Main where this ran
[ci/test]   ✅  Success - Main where this ran [19.177042ms]
[ci/test] ⭐ Run Main the suite
[ci/test]   | ok default
[ci/test]   | ok marker
[ci/test]   | ok missing
[ci/test]   | not ok prune
[ci/test]   |     wanted 2 pruned, got 4
[ci/test]   | ok rollback
[ci/test]   | suite: 5 tests, 1 failures
[ci/test]   | coverage: 5 of 5 functions, 100%
[ci/test]   ❌  Failure - Main the suite [38.52175ms]
[ci/test] ⭐ Run Complete job
[ci/test]   ✅  Success - Complete job
[ci/publish] ⭐ Run Main upload the reports
[ci/publish]   | the reports are in /home/learner/lab/testing-in-pipelines/reporting/work
[ci/publish]   | upload: container for reports on run 1
[ci/publish]   | upload: sent junit.xml, 386 bytes
[ci/publish]   | upload: sent coverage.txt, 112 bytes
[ci/publish]   | upload: finalised reports, 498 bytes
[ci/publish]   ✅  Success - Main upload the reports [13.460792ms]
[ci/publish] ⭐ Run Complete job
[ci/publish]   ✅  Success - Complete job

$ cat ../arts2/1/reports/junit.xml
<?xml version="1.0" encoding="UTF-8"?>
<testsuite name="suite" tests="5" failures="1">
  <testcase classname="suite" name="default"/>
  <testcase classname="suite" name="marker"/>
  <testcase classname="suite" name="missing"/>
  <testcase classname="suite" name="prune"><failure message="wanted 2 pruned, got 4"/></testcase>
  <testcase classname="suite" name="rollback"/>
</testsuite>

$ sh tools/report.sh ../arts2/1/reports/junit.xml; echo "report exit status $?"
report: 5 tests, 1 failures
report: failed prune: wanted 2 pruned, got 4
report exit status 1
```

One character of the library changes: the pruning counter now adds two for each file it removed. Commit it, run the workflow, and read what happens in order, because four separate things in this output are worth the price of the exercise.

The suite fails, and the failure line names the test and quotes its message — two pruned wanted, four reported. The counts become five tests and one failure.

The coverage is still a hundred per cent. Nothing about the measurement changed, because every function still ran; coverage asks which code was executed and has no opinion about whether the answers were right. A suite with full coverage and a wrong assertion is an ordinary thing, and this is why a coverage threshold is the weakest gate in the pipeline and the one most often mistaken for the strongest.

The threshold step never ran at all. A step's default condition is `success()`, so once the suite's step failed every later step in that job was skipped — the mechanics are [[github-actions]]'s subject, and the consequence here is that the one check a reader might have expected to see is silently absent from the log.

And the reports were published anyway, because `if: always()` was on the job that publishes them. That is the sentence to keep: the run you most want a report from is the run that failed, so the publishing step must not be downstream of the thing that failed. The uploaded JUnit document now carries a `failure` element with the message as an attribute, and `tools/report.sh`, pointed at the uploaded copy rather than the local one, names the failed test and exits 1 — the artifact is readable evidence on its own, which is what makes it worth uploading.

## The record for a pull request

```console runnable
$ sh tools/pr-record.sh 8 ../arts2/1
record: wrote ../pr/8.json for 2f8542b1969d38c53ec6b919307c56f1c8854b87, failure

$ cat ../pr/8.json
{
  "pull_request": 8,
  "sha": "2f8542b1969d38c53ec6b919307c56f1c8854b87",
  "suite": {
    "tests": 5,
    "failures": 1
  },
  "coverage": {
    "measured": 100,
    "threshold": 100
  },
  "reports": [
    {
      "path": "reports/coverage.txt",
      "sha256": "cff25a6bf2d724481df0a219228a7fa171acd53e35425e91b830a24580dffefa"
    },
    {
      "path": "reports/junit.xml",
      "sha256": "5a39d9fed5cf6b78050f8d537842f220a3cf842556258846d62907ac874d9bb1"
    }
  ],
  "conclusion": "failure"
}

$ sh tools/pr-read.sh ../pr/8.json; echo "read exit status $?"
verdict: pull request 8 on 2f8542b is failure, 1 failures, coverage 100% against 100%
evidence: reports/coverage.txt cff25a6bf2d7
evidence: reports/junit.xml 5a39d9fed5cf
read exit status 1
```

`tools/pr-record.sh` writes one document. It takes the pull request number and the directory the artifacts were uploaded to, and it reads four things: the counts out of the JUnit document, the measurement out of the coverage report, the threshold out of the file in the repository, and the list of uploaded files with their checksums from `sha256sum`. The conclusion is computed from two rules — no failures, and coverage at or above the threshold — and written into the record rather than left for each reader to re-derive.

The record names each report twice over, by path and by checksum, and the second of those is the one that matters. A path says where a file was; a checksum says what it was. The hosted equivalent of this document is a check run posted through the API, with the same fields under different names and the artifact kept by the service rather than named by its digest, and the reason to write it by hand once is that it makes the fields visible: a commit, a verdict, and a pointer to the evidence the verdict came from.

Reading it back gives a line a person can act on and a list of the evidence, and exits non-zero because the conclusion is a failure. The verdict quotes the abbreviated sha, and the evidence lines quote the first twelve characters of each digest, which is enough to compare two records by eye and not enough to verify anything — verification is the next section, and it uses the whole digest.

## The fix, and the evidence that matches it

```console runnable
$ sed -i "s/n=\$((n + 2))/n=\$((n + 1))/" src/lib.sh

$ git add -A; git commit -qm "count what was pruned, once each"; git rev-parse --short HEAD
aa99240

$ act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --artifact-server-path ../arts3 > ../run3.log 2>&1; echo "run exit status $?"
run exit status 0

$ grep -E "^\[[^]]+\] +(⭐|✅|❌|\| )" ../run3.log | grep -E 'suite:|coverage|threshold|upload:'
[ci/test]   | suite: 5 tests, 0 failures
[ci/test]   | coverage: 5 of 5 functions, 100%
[ci/test] ⭐ Run Main the coverage threshold
[ci/test]   | threshold: wanted 100%, measured 100%
[ci/test]   ✅  Success - Main the coverage threshold [19.051416ms]
[ci/publish]   | upload: container for reports on run 1
[ci/publish]   | upload: sent junit.xml, 333 bytes
[ci/publish]   | upload: sent coverage.txt, 112 bytes
[ci/publish]   | upload: finalised reports, 445 bytes

$ sh tools/pr-record.sh 9 ../arts3/1
record: wrote ../pr/9.json for aa992400d9025f87821054eeddff386b82bf8ce8, success

$ sh tools/pr-read.sh ../pr/9.json; echo "read exit status $?"
verdict: pull request 9 on aa99240 is success, 0 failures, coverage 100% against 100%
evidence: reports/coverage.txt cff25a6bf2d7
evidence: reports/junit.xml bfbe86a98a67
read exit status 0

$ cd ../arts3/1 && jq -r ".reports[] | \"\(.sha256)  \(.path)\"" ../../pr/9.json | sha256sum -c; cd $L/work
reports/coverage.txt: OK
reports/junit.xml: OK
```

The counter is put back, the commit is made, the run passes, and the record for this commit says success — five tests, no failures, a hundred per cent against a hundred.

The last command is the check that ties the record to the files. `jq` prints each report's digest and path from the record in the two-column form `sha256sum -c` reads, and run in the directory the artifacts were uploaded to it answers OK for both. Nothing in that check trusts the record: it recomputes the digests from the bytes on disk and compares. Which is why the coverage report's digest is the same in both records — the coverage genuinely did not change between the two runs — while the JUnit document's is not, and that is the correct behaviour for a value computed from content and nothing else.

What this record cannot do is stop anything. It is a document in a directory, and the previous lesson's `pre-receive` gate is the part that refuses. Whether a stale or edited record can be caught, and what a gate should check beyond the conclusion, is where [[delivery]] and the provenance lesson later in this module go next; [[hosted-project-workflows]] is where the same verdict appears as a check run beside a pull request, with branch protection reading it.

## Pinning the rule

```console runnable
$ cat tools/cases.txt
80 80 pass
79 80 fail
100 80 pass
0 80 fail
100 100 pass

$ sh tools/contract.sh; echo "contract exit status $?"
5 of 5 as the table says
contract exit status 0

$ sed -i "s/ -lt / -le /" tools/threshold.sh

$ sh tools/contract.sh; echo "contract exit status $?"
disagrees: 80 against 80 wanted pass got fail
disagrees: 100 against 100 wanted pass got fail
3 of 5 as the table says
contract exit status 1

$ git checkout -- tools/threshold.sh; sh tools/contract.sh
5 of 5 as the table says
```

Everything above hangs on one comparison, so the comparison gets a table. Each line of `tools/cases.txt` is a coverage number, a threshold, and the verdict the rule must reach — including both boundary cases, where the measurement exactly equals the threshold and must pass. Five of five, exit status 0.

The table can ask about reports that no run ever produced because the tool takes its two paths as arguments, defaulting to the real ones. A tool with its inputs hard-coded can only be tested by arranging the world until it produces them; a tool that takes them as arguments can be asked a question directly, and the difference is the entire reason the argument is there.

Then the edit: `-lt` becomes `-le`, which is the off-by-one that every comparison invites, and which no amount of reading the code aloud reliably catches. The suite still passes, the coverage still measures a hundred per cent, and a project whose threshold was exactly its measurement would start refusing every commit for no reason anybody could name. The table names both boundary rows, three of five agree, exit status 1. Restoring the file brings all five back.

[[ci-fundamentals]] is where the argument for reports over watching sits, and the test gate at the start of this module is where a record stops being a document and becomes a condition.
```task
id: reports-measure-and-raise
title: Find the gap the report names
goal: |
  `~/lab/testing-in-pipelines/measuring` holds the lab: a clone `work` with the library in `src/lib.sh`, four test files in `tests`, a fifth in `fixtures`, and the tools in `tools`.

  Run the suite and read the coverage report. Find the function nothing exercised, raise the threshold in `tools/thresholds.txt` to 100, and give the suite what it needs to meet it — without writing a test, because the test already exists.

  Write four files in the lab directory:

  - `before.txt`: the coverage percentage the first run measured, as a number with no per cent sign;
  - `missed.txt`: the name of the function the first report says nothing exercised;
  - `after.txt`: the percentage measured once the threshold is met;
  - `tests.txt`: how many test cases the JUnit document then holds.
hints:
  - 'The coverage report has one line per function and a summary line at the end.'
  - 'A test file that is not in the directory the suite looks in is not a test.'
  - 'Moving a tracked file is one command that keeps git informed.'
  - 'The JUnit document carries its counts as attributes of its first element, and one element per test case inside.'
checks:
  - name: The first run measured four functions in five
    run: 'cd /home/learner/lab/testing-in-pipelines/measuring && cat before.txt'
    expect: "80"
  - name: And named the one it had nothing to say about
    run: 'cd /home/learner/lab/testing-in-pipelines/measuring && cat missed.txt'
    expect: "rollback_to"
  - name: The wired-up test closed the gap
    run: 'cd /home/learner/lab/testing-in-pipelines/measuring && cat after.txt'
    expect: "100"
  - name: And the report counts five test cases
    run: 'cd /home/learner/lab/testing-in-pipelines/measuring && cat tests.txt'
    expect: "5"
setup: |
  COV_DIR=/home/learner/lab/testing-in-pipelines/measuring
  @include shared/cov-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/measuring
  cd $D/work
  sh tools/suite.sh > $D/s1.log 2>&1
  sed -n 's/^coverage: [0-9]* of [0-9]* functions, \([0-9]*\)%$/\1/p' reports/coverage.txt > $D/before.txt
  sed -n 's/^miss //p' reports/coverage.txt > $D/missed.txt
  sed -i 's/^coverage 80/coverage 100/' tools/thresholds.txt
  git mv fixtures/t-rollback.sh tests/t-rollback.sh
  sh tools/suite.sh > $D/s2.log 2>&1
  sed -n 's/^coverage: [0-9]* of [0-9]* functions, \([0-9]*\)%$/\1/p' reports/coverage.txt > $D/after.txt
  grep -c '<testcase ' reports/junit.xml > $D/tests.txt
```
```task
id: reports-publish-a-failure
title: Publish the report from the run that failed
goal: |
  `~/lab/testing-in-pipelines/wiring` holds the same lab.

  Introduce a regression: in `src/lib.sh`, make `prune_old` count two for every file it removes instead of one. Commit it, because a bound run reads the working tree.

  Then run the whole workflow with an artifact server path of `../arts` beside the clone, on the two runners the workflow names, and look at what was published.

  Write four files in the lab directory:

  - `run.txt`: the exit status of the run;
  - `uploaded.txt`: how many files are under the artifact path afterwards;
  - `failures.txt`: the failure count the uploaded JUnit document carries;
  - `covered.txt`: the coverage percentage the uploaded coverage report measured, as a number with no per cent sign.
hints:
  - 'The workflow names two runner labels, and both have to be mapped on the command line.'
  - 'The container has no network and no git, so the image, the bind and the pull flag are all still needed.'
  - 'Redirect the run output to a file and echo the status immediately afterwards.'
  - 'The artifact server writes under a directory named after the run, which is always the same number locally.'
checks:
  - name: The run failed
    run: 'cd /home/learner/lab/testing-in-pipelines/wiring && cat run.txt'
    expect: "1"
  - name: And both reports were published anyway
    run: 'cd /home/learner/lab/testing-in-pipelines/wiring && cat uploaded.txt'
    expect: "2"
  - name: The uploaded report carries the failure
    run: 'cd /home/learner/lab/testing-in-pipelines/wiring && cat failures.txt'
    expect: "1"
  - name: While the coverage it measured is untouched by it
    run: 'cd /home/learner/lab/testing-in-pipelines/wiring && cat covered.txt'
    expect: "80"
setup: |
  COV_DIR=/home/learner/lab/testing-in-pipelines/wiring
  @include shared/cov-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/wiring
  cd $D/work
  sed -i 's|n=$((n + 1))|n=$((n + 2))|' src/lib.sh
  git add -A
  git commit -qm "a regression in the pruning count"
  act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --artifact-server-path ../arts > $D/run.log 2>&1
  echo $? > $D/run.txt
  find $D/arts -type f | wc -l > $D/uploaded.txt
  sed -n 's/.*<testsuite [^>]*failures="\([0-9]*\)".*/\1/p' $D/arts/1/reports/junit.xml > $D/failures.txt
  sed -n 's/^coverage: [0-9]* of [0-9]* functions, \([0-9]*\)%$/\1/p' $D/arts/1/reports/coverage.txt > $D/covered.txt
```
```task
id: reports-record-the-verdict
title: Record two verdicts
goal: |
  `~/lab/testing-in-pipelines/publishing` holds the same lab, and the regression from the previous task is already committed: `prune_old` counts two for every file it removes.

  Run the workflow with an artifact server path of `../arts`, write the record for pull request 11 from what was uploaded, and read it back.

  Then fix the counter, commit, run again with an artifact server path of `../arts2`, and write the record for pull request 12 from that run.

  Write four files in the lab directory:

  - `first.txt`: the conclusion the record for 11 holds;
  - `second.txt`: the conclusion the record for 12 holds;
  - `sums.txt`: `yes` if every digest in the record for 12 matches the uploaded file it names, `no` otherwise;
  - `sha.txt`: `yes` if the record for 12 names the commit at the tip of the clone, `no` otherwise.
hints:
  - 'The recorder takes the pull request number and the directory the artifacts were uploaded to.'
  - 'The records are written beside the clone, in the directory the recorder prints.'
  - 'The checker that compares digests with files reads two columns, the digest and the path, and has to run where the paths resolve.'
  - 'A record holds the full sha, and the clone can be asked for its own.'
checks:
  - name: The first record is a refusal
    run: 'cd /home/learner/lab/testing-in-pipelines/publishing && cat first.txt'
    expect: "failure"
  - name: The second is not
    run: 'cd /home/learner/lab/testing-in-pipelines/publishing && cat second.txt'
    expect: "success"
  - name: Every digest in it matches the file it names
    run: 'cd /home/learner/lab/testing-in-pipelines/publishing && cat sums.txt'
    expect: "yes"
  - name: And the commit it names is the one that was tested
    run: 'cd /home/learner/lab/testing-in-pipelines/publishing && cat sha.txt'
    expect: "yes"
setup: |
  COV_DIR=/home/learner/lab/testing-in-pipelines/publishing
  @include shared/cov-start.sh
  cd /home/learner/lab/testing-in-pipelines/publishing/work
  sed -i 's|n=$((n + 1))|n=$((n + 2))|' src/lib.sh
  git add -A
  git -c user.name="J Lerner" -c user.email="jl@example.invalid" commit -qm "a regression in the pruning count"
solution: |
  D=/home/learner/lab/testing-in-pipelines/publishing
  cd $D/work
  act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --artifact-server-path ../arts > $D/run1.log 2>&1
  sh tools/pr-record.sh 11 ../arts/1 > $D/rec1.log 2>&1
  jq -r .conclusion ../pr/11.json > $D/first.txt
  sed -i 's|n=$((n + 2))|n=$((n + 1))|' src/lib.sh
  git add -A
  git commit -qm "count what was pruned, once each"
  act push -W .github/workflows/ci.yml -P ubuntu-latest=ubuntu:24.04 -P self-hosted=-self-hosted --pull=false --bind --artifact-server-path ../arts2 > $D/run2.log 2>&1
  sh tools/pr-record.sh 12 ../arts2/1 > $D/rec2.log 2>&1
  jq -r .conclusion ../pr/12.json > $D/second.txt
  if (cd $D/arts2/1 && jq -r '.reports[] | "\(.sha256)  \(.path)"' $D/pr/12.json | sha256sum -c > /dev/null 2>&1); then echo yes > $D/sums.txt; else echo no > $D/sums.txt; fi
  if [ "$(jq -r .sha $D/pr/12.json)" = "$(git rev-parse HEAD)" ]; then echo yes > $D/sha.txt; else echo no > $D/sha.txt; fi
```
```task
id: reports-pin-the-boundary
title: Pin the boundary, then break it
goal: |
  `~/lab/testing-in-pipelines/tabling` holds the same lab, with the threshold rule in `tools/threshold.sh` and its case table in `tools/cases.txt`.

  Add two rows to the table that pin the behaviour just above the boundary: a measurement of 81 against a threshold of 80 must pass, and a measurement of 80 against a threshold of 81 must fail. Run the suite of cases and make sure it agrees with the whole table.

  Then introduce the off-by-one the lesson introduces — the comparison in `tools/threshold.sh` becomes less than or equal — and run the cases again. Count the disagreements, then put the file back.

  Write four files in the lab directory:

  - `rows.txt`: how many cases the table holds after your two;
  - `broken.txt`: the exit status of the case suite with the comparison changed;
  - `caught.txt`: how many lines of disagreement it printed;
  - `restored.txt`: its exit status once the file is back as committed.
hints:
  - 'Each line of the table is three fields: the measurement, the threshold, and the verdict.'
  - 'The suite prints one line per disagreement and a summary line at the end.'
  - 'Only the rows where the two numbers are equal change their verdict when the comparison does.'
  - 'Restoring one tracked file is a checkout of that path.'
checks:
  - name: The table pins both sides of the boundary
    run: 'cd /home/learner/lab/testing-in-pipelines/tabling && cat rows.txt'
    expect: "7"
  - name: The case suite refused the changed comparison
    run: 'cd /home/learner/lab/testing-in-pipelines/tabling && cat broken.txt'
    expect: "1"
  - name: Naming both rows where the two numbers are equal
    run: 'cd /home/learner/lab/testing-in-pipelines/tabling && cat caught.txt'
    expect: "2"
  - name: And agrees again once the file is back
    run: 'cd /home/learner/lab/testing-in-pipelines/tabling && cat restored.txt'
    expect: "0"
setup: |
  COV_DIR=/home/learner/lab/testing-in-pipelines/tabling
  @include shared/cov-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/tabling
  cd $D/work
  printf '%s\n' '81 80 pass' '80 81 fail' >> tools/cases.txt
  grep -c . tools/cases.txt > $D/rows.txt
  sh tools/contract.sh > $D/c1.log 2>&1
  sed -i 's/ -lt / -le /' tools/threshold.sh
  sh tools/contract.sh > $D/c2.log 2>&1
  echo $? > $D/broken.txt
  grep -c '^disagrees: ' $D/c2.log > $D/caught.txt
  git checkout -- tools/threshold.sh
  sh tools/contract.sh > $D/c3.log 2>&1
  echo $? > $D/restored.txt
```
```quiz
id: reports-coverage-and-correctness
question: "The regression in this lesson leaves the suite with one failure and the coverage report still saying a hundred per cent. What does that pair of numbers mean?"
options:
  - id: a
    text: "Coverage says which code ran, so a wrong answer from code that ran is invisible to it; the failure count is the number about correctness"
    correct: true
  - id: b
    text: "The coverage report was written before the failing test ran, so it is stale and would have been lower"
  - id: c
    text: "A hundred per cent with a failure means the instrumentation is broken, since a failing function cannot be counted as covered"
  - id: d
    text: "The two disagree because coverage counts functions rather than lines; a line-based tool would have reported less than a hundred"
explanation: |
  Coverage is a measurement of execution, not of judgement. Every function in the library was called, so every function is covered, and the one that returned a wrong number is covered exactly as thoroughly as the ones that did not. This is the reason a coverage threshold is the weakest gate in a pipeline and the one most often treated as the strongest: it can be satisfied by tests that assert nothing at all, and raising it does not make a suite better at noticing that the code is wrong. Answer **b** misreads the order — the suite writes the coverage report after running every test, from the markers all of them left — and **c** inverts what the marker means, since a function records that it was entered and has no idea what it later returned. Answer **d** names a real difference in granularity that would change the percentage on other code, but not here: with a line-based tool the body of this library would still be fully executed, and the measurement would still be a hundred.
```
```quiz
id: reports-always-publish
question: "The publish job carries `needs: test` and `if: always()`, and the threshold step in the test job never ran during the failing run. Which explanation of those two facts is right?"
options:
  - id: a
    text: "A dependent job runs only if what it needs succeeded unless `always()` says otherwise, and a step's default condition is `success()`, so everything after the failed step in that job was skipped"
    correct: true
  - id: b
    text: "`always()` on the publish job also applies to the steps of the job it needs, which is why the threshold step was skipped rather than failed"
  - id: c
    text: "The threshold step was skipped because the coverage report was missing, and the publish job ran because uploads are never gated"
  - id: d
    text: "Both follow from the runner labels: a self-hosted job always runs, and a container job stops at its first failure"
explanation: |
  Two defaults, in two places. Inside a job, a step with no `if` carries `success()`, so once the suite's step failed the threshold step was skipped and the log simply does not contain the check a reader might have gone looking for. Between jobs, `needs` means both order and condition, so a dependent job is skipped when what it needs fails — which for a job whose whole purpose is publishing the reports is exactly backwards, and `if: always()` is how that is corrected. The run you most want the report from is the one that failed. Answer **b** invents a scope that conditions do not have: a job's `if` is about that job. Answer **c** gets the cause of the skip wrong, and the claim about uploads is the opposite of the trap people fall into, which is putting the upload in a step after the tests and then finding the artifact missing on exactly the runs that mattered. Answer **d** attributes to the runner something that is purely a property of the workflow.
```
```quiz
id: reports-what-an-upload-is
question: "`tools/upload.sh` makes three HTTP calls instead of using `actions/upload-artifact`. What does that tell you about artifacts, and where did the address and the credential come from?"
options:
  - id: a
    text: "The action is a client of an artifact service whose address and token the runner exports into every step; locally those variables point at the server act started for the artifact path"
    correct: true
  - id: b
    text: "The script talks to the Docker socket, and the action would have done the same thing through a Node library"
  - id: c
    text: "Artifacts are written straight to the directory given by the artifact path, and the three calls are a local act convention with no hosted equivalent"
  - id: d
    text: "The credential is the repository's token, which is why an upload only works inside a workflow triggered by a push"
explanation: |
  An artifact upload is a create, a put per file and a finalise against an HTTP service, and the upload action is a program that makes those calls. The runner hands every step the address in `ACTIONS_RUNTIME_URL` and a credential in `ACTIONS_RUNTIME_TOKEN`, so the client does not need to know whether it is talking to GitHub's service or the small server act starts because of `--artifact-server-path`. That sameness of shape is what makes a local run worth anything. Answer **c** describes what it looks like from outside — the files do end up in that directory — but the job never touches it: the job talks to a service, and where the service puts the bytes is its business, which is exactly why the same job works unchanged against the hosted one. Note also what the script does with the credential: it goes into a header held in a variable and is never printed, because a token in a log is a token everybody who can read the log now has.
```
```quiz
id: reports-digest-or-path
question: "The record names each report twice: once by path, once by its sha256 digest. What does the digest add?"
options:
  - id: a
    text: "A path says where a file was and a digest says what it was, so the digest is what lets anyone later check that the file they are holding is the one the verdict came from"
    correct: true
  - id: b
    text: "It makes the record unique, since two pull requests could otherwise produce identical records"
  - id: c
    text: "It lets the reports be found again if the artifact path is deleted, because the digest is the address they are stored under"
  - id: d
    text: "It proves the reports were produced by this workflow rather than written by hand"
explanation: |
  The record exists to connect a verdict to its evidence, and a path is a weak connection: directories are overwritten, artifacts expire, and a file at the same path a week later is a different file with no way to tell. A digest is computed from the content, so holding the file and the record is enough to settle whether they belong together — which is what `sha256sum -c` does in the lesson, recomputing both digests from the bytes and comparing. Note what the digest does not do. It is not an identifier you can fetch by, so **c** is wrong: this artifact store is a directory and nothing resolves digests to files. And it says nothing about where the bytes came from, so **d** is wrong too — anybody can write a report by hand and record its digest honestly. Tying evidence to the run that produced it needs something else again, which is where provenance comes in later in this module.
```
