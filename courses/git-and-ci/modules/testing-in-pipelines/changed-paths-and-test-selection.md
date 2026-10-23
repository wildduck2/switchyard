---
id: changed-paths-and-test-selection
title: "Changed paths and test selection"
summary: "Running every test on every change stops being affordable long before a project stops growing, so pipelines start choosing. This lesson builds the choice out of two parts that can both be inspected: the paths a branch changed, measured from the point it forked rather than from wherever the other branch has got to, and a manifest that maps a path to the tests it puts at risk. Then it wires the two into a workflow where one job decides and another runs what was decided — and spends the rest of its time on the three ways the arrangement goes wrong: a path no rule knows, a required check that is skipped and therefore never reports, and a shallow clone with no fork point to measure from."
minutes: 115
objectives:
  - "Explain why `git diff main HEAD` and `git diff --merge-base main HEAD` disagree, and which of them answers what a branch changed"
  - "Read a path-to-test manifest, including the order its rules are matched in and the three keywords it uses"
  - "Map a branch's changed paths to a selection, and see a change to a shared module fan out to its dependents"
  - "Say why an unmatched path has to select everything, and what that costs"
  - "Pass a selection from one job to another with `$GITHUB_OUTPUT` and `needs`, and run it on a runner that has the tools it needs"
  - "Keep the checks that must run whatever changed outside the selection entirely"
  - "Recognise the required check that never reports because its job was skipped, and fix it without weakening the gate"
  - "Diagnose a shallow checkout with no merge base, and repair it with an explicit refspec or by deepening"
sources:
  - title: "git-diff"
    url: https://git-scm.com/docs/git-diff
  - title: "Defining outputs for jobs"
    url: https://docs.github.com/en/actions/using-jobs/defining-outputs-for-jobs
  - title: "About protected branches: required status checks"
    url: https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches#require-status-checks-before-merging
resources:
  - title: "git-merge-base"
    url: https://git-scm.com/docs/git-merge-base
    kind: docs
    note: "What a fork point is, and the difference between the merge base and `--fork-point`."
  - title: "Bazel: test target selection"
    url: https://bazel.build/query/quickstart
    kind: docs
    note: "What selection looks like when the dependency graph is derived from the build rather than written by hand."
  - title: "actions/checkout: fetch-depth"
    url: https://github.com/actions/checkout#usage
    kind: docs
    note: "The one input behind most of the missing-merge-base failures in the world."
---

## Three modules, three tests, and a file that joins them

```console runnable
$ /bin/ls src tests tools docs
docs:
guide.md

src:
cli.sh
core.sh
report.sh

tests:
t-cli.sh
t-core.sh
t-report.sh

tools:
cases.txt
changed.sh
contract.sh
deps.txt
globals.sh
select.sh
suite.sh

$ cat tools/deps.txt
# One rule per line: a path pattern, then what a change to a matching path
# selects. The first matching rule wins, so the specific patterns come
# first. ALL is every test, NONE is no test, SELF is the changed file
# itself. A path no rule matches selects every test.
docs/*		NONE
*.md		NONE
src/core.sh	tests/t-core.sh tests/t-report.sh tests/t-cli.sh
src/report.sh	tests/t-report.sh
src/cli.sh	tests/t-cli.sh
tests/t-*.sh	SELF
tools/*		ALL
.github/*	ALL

$ sh tools/suite.sh; echo "suite exit status $?"
ok t-cli.sh
ok t-core.sh
ok t-report.sh
suite: 3 tests, 0 failures
suite exit status 0

$ sh tools/globals.sh; echo "globals exit status $?"
globals: every script parses
globals: every source file says what runs it
globals: 2 checks, 0 failures
globals exit status 0
```

The project is deliberately small enough to hold in one thought. `src/core.sh` is the shared part: where releases live and what the marker inside one is called. `src/report.sh` and `src/cli.sh` both source it, and each has a test of its own; `src/core.sh` has one too. Three modules, three tests, and a dependency that runs one way.

`tools/deps.txt` is the manifest, and it is worth reading slowly because everything else in the lesson is a consequence of it. Each line is a path pattern and then what a change to a matching path selects. Three of the patterns name a module and list tests: a change to `src/report.sh` selects its own test, a change to `src/cli.sh` selects its own, and a change to `src/core.sh` selects all three — because both of the others source it, so a change there can break a test that never mentions the file. That fan-out is the only interesting thing a manifest knows, and it is the thing a list of "tests for this directory" cannot express.

Three keywords do the rest. `ALL` is every test, used for `tools/*` and `.github/*`, because a change to the tooling or the workflow changes how everything runs — including the selector itself, which must not be allowed to decide that a change to the selector needs no tests. `NONE` is no test, used for `docs/*` and `*.md`. `SELF` means the changed file itself, which is what a change to a test file selects. And rule order matters: the first matching rule wins, so the specific patterns come before the general ones. A manifest whose general rules come first is a manifest whose specific rules are decoration.

`tools/globals.sh` is the other half of the arrangement, and it is not part of the selection at all. It parses every script and checks that every source file declares its interpreter, and it will run on every change in this lesson whatever the selector decides. Keeping those checks outside the selection is the first rule of making one: a selector is allowed to decide which tests are worth running, and is not allowed to decide whether the project still parses.

## What a branch changed, and what it did not

```console runnable
$ git checkout -q -b feat; git rev-parse --abbrev-ref HEAD
feat

$ printf "# the summary will get a short form\n" >> src/report.sh; git commit -qam "a note in the report"; git rev-parse --short HEAD
ba3525f

$ git checkout -q main

$ printf "# releases may move under a root\n" >> src/core.sh; git commit -qam "a note in the shared part"; git rev-parse --short HEAD
23543b7

$ git checkout -q feat

$ git log --oneline --graph --all
* ba3525f a note in the report
| * 23543b7 a note in the shared part
|/  
* 780ef37 the project, its tests and the manifest that joins them

$ git diff --name-only main HEAD
src/core.sh
src/report.sh

$ git diff --name-only main...HEAD
src/report.sh

$ git diff --name-only --merge-base main HEAD
src/report.sh

$ git log -1 --format="%h %s" $(git merge-base main HEAD)
780ef37 the project, its tests and the manifest that joins them
```

A branch forks and both sides move. `feat` changes `src/report.sh`; `main` then changes `src/core.sh`. The graph shows the shape: two commits on top of one shared ancestor, which is what every pull request looks like after a few hours.

Now the three diffs, which are the heart of this lesson. `git diff --name-only main HEAD` lists two files, and one of them — `src/core.sh` — the branch never touched. That form compares two commits, the tip of `main` against the tip of the branch, and a comparison of two tips includes everything that has happened on *either* side. Feed it to the selector and a change to a documentation file runs the whole suite as soon as somebody else touches a shared module, which is how a team concludes that selection does not work.

`git diff --name-only main...HEAD` lists one file, and `git diff --name-only --merge-base main HEAD` lists the same one. These two are the same operation: both compare the merge base — the commit the two branches last had in common — against the branch tip, and that comparison is the definition of "what this branch changed". The three-dot form is the older spelling and the shorter one; `--merge-base` is the explicit spelling, and in a script it is the one to prefer, because a reader who has not internalised the difference between two dots and three will read `--merge-base` correctly on the first try. The last command names the shared ancestor outright, so there is no mystery about what the comparison is against: it is the project's first commit, the point both branches grew from. The whole of [[inspecting-history]] is about reading history like this; the only new thing here is that a machine is doing the reading.

## From paths to tests

```console runnable
$ sh tools/changed.sh main HEAD
src/report.sh

$ sh tools/changed.sh main HEAD | sh tools/select.sh
select: src/report.sh selects tests/t-report.sh
run tests/t-report.sh
select: 1 of 3 tests
```

`tools/changed.sh` is three lines around the diff — a base, a head defaulting to `HEAD`, and `--merge-base` between them — and `tools/select.sh` reads its output on standard input. That split is deliberate. The thing that talks to git and the thing that applies the rules are separate programs, so the rules can be tested without constructing a repository for every case, which is what the table at the end of this lesson relies on. The diff itself is the same one [[monorepo-operations]] uses to pick build roots, where the things being selected are whole repositories rather than three files.

The selection for this branch is one test. Note what the output is made of: a line per changed path saying what it selected, then a `run` line per test, then a count. The reason lines are the part people forget to print, and they are the difference between a pipeline a developer trusts and one they work around. "One of three tests ran" invites the question *why*, and if the only way to answer it is to read the manifest and the diff by hand, the next person to be surprised will simply stop believing the selection and run everything locally.

## A change to the shared part

```console runnable
$ printf "# the marker name belongs in one place\n" >> src/core.sh; git commit -qam "a note in the shared part, on the branch"; git rev-parse --short HEAD
f3c937e

$ sh tools/changed.sh main HEAD
src/core.sh
src/report.sh

$ sh tools/changed.sh main HEAD | sh tools/select.sh
select: src/core.sh selects tests/t-core.sh tests/t-report.sh tests/t-cli.sh
select: src/report.sh selects tests/t-report.sh
run tests/t-cli.sh
run tests/t-core.sh
run tests/t-report.sh
select: 3 of 3 tests
```

A second commit on the branch touches `src/core.sh`, so the branch has now changed two paths. The selection becomes three of three tests: `src/core.sh` selects all three through its rule, `src/report.sh` selects one, and the union is everything. Two things in that are worth naming.

The first is that a selection is a union over paths, not a decision per path, and the duplicates have to go. `tests/t-report.sh` was selected twice — once by each path — and `sort -u` in the selector is what keeps it from being run twice. A selector that runs a test once per reason wastes exactly the time it was built to save.

The second is a limit, and it is the honest objection to all of this. The selector works on paths, so it cannot tell a comment from a rewrite: the commit here appended a comment to `src/core.sh` and the full suite was selected, just as it would have been for a change that reversed the meaning of every function. Deriving the selection from content — which symbols moved, which of them each test actually reaches — is what a build system with a real dependency graph does, and it is a different and much larger machine. A path manifest is the version a project can write in an afternoon and keep honest by hand, and the price is that it is coarse in the safe direction.

## The change that selects nothing

```console runnable
$ git checkout -q -b docs-only main

$ printf "\nThe marker is a file, and the file holds one line.\n" >> docs/guide.md; git commit -qam "a sentence about the marker"; git rev-parse --short HEAD
5c41ddc

$ sh tools/changed.sh main HEAD
docs/guide.md

$ sh tools/changed.sh main HEAD | sh tools/select.sh
select: docs/guide.md selects nothing
select: 0 of 3 tests

$ sh tools/globals.sh; echo "globals exit status $?"
globals: every script parses
globals: every source file says what runs it
globals: 2 checks, 0 failures
globals exit status 0
```

A branch that only touches `docs/guide.md` selects nothing: zero of three tests. This is the case the whole exercise is for, and it is also where two mistakes live.

The first is thinking that zero tests means nothing should run, which the last command answers. `tools/globals.sh` is outside the selection and passes here as it does everywhere; the project still has to parse. Pick the global checks carefully, though — anything in that set runs on every change forever, so the set wants to be small, fast, and about facts that are true of the whole tree rather than of any module.

The second mistake is subtler and the workflow sections below are about it: a pipeline that correctly decides to run no tests still has to *report* that it decided. Zero tests run and zero tests reported are not the same thing, and the difference is the gap a merge slips through.

## The path no rule knows

```console runnable
$ git checkout -q -b tooling main

$ printf "check:\n\tsh tools/suite.sh\n" > Makefile; git add Makefile; git commit -qm "a makefile nobody told the manifest about"; git rev-parse --short HEAD
a7b4cae

$ sh tools/changed.sh main HEAD | sh tools/select.sh
select: Makefile matches no rule, so every test runs
run tests/t-cli.sh
run tests/t-core.sh
run tests/t-report.sh
select: 3 of 3 tests

$ grep -n "tools/\|github" tools/deps.txt
11:tools/*		ALL
12:.github/*	ALL
```

A `Makefile` appears at the top of the tree. No rule matches it, and the selector says so in as many words and selects every test.

That direction is the one decision in the selector that matters more than the rest of it put together, so it is worth being explicit about why. A selector can be wrong in two directions. Select too much and the cost is machine time and a slower pipeline — annoying, visible, self-correcting, because somebody will come and look at the budget from the last lesson. Select too little and the cost is a change that merged with the tests that would have caught it never run, and nothing in the system will tell anyone: the pipeline was green, the required checks reported, the evidence says the change was tested. The two errors are not symmetrical, and a manifest maintained by hand is *guaranteed* to lag the tree, because every new file is unknown until somebody adds a rule for it.

A reasonable alternative is to make an unmatched path fail the run, which turns "nobody added a rule" into a loud error rather than a quiet full suite. That is a defensible choice for a repository with a stable shape, and a miserable one for a repository where files appear daily, since every new file then blocks every pull request until the manifest is updated. What is not defensible is selecting nothing, which is the one option that converts an incomplete manifest into untested merges.

## The job that decides, and the job that cannot be skipped

```console runnable
$ cat .github/workflows/ci.yml
name: ci
on: [push, pull_request]
jobs:
  select:
    runs-on: self-hosted
    outputs:
      tests: ${{ steps.pick.outputs.tests }}
      count: ${{ steps.pick.outputs.count }}
    steps:
      - id: pick
        name: the selection
        run: |
          cd "$REPO"
          sh tools/changed.sh "${BASE:-main}" HEAD > ../changed.txt
          sh tools/select.sh < ../changed.txt > ../selected.txt
          cat ../selected.txt
          t=$(sed -n 's/^run //p' ../selected.txt | tr '\n' ' ')
          echo "tests=$t" >> "$GITHUB_OUTPUT"
          sed -n 's/^run //p' ../selected.txt | wc -l | tr -d ' ' | sed 's/^/count=/' >> "$GITHUB_OUTPUT"
  test:
    needs: select
    runs-on: ubuntu-latest
    steps:
      - name: the selected tests
        run: sh tools/suite.sh --only "${{ needs.select.outputs.tests }}"
  globals:
    runs-on: self-hosted
    steps:
      - name: the checks that always run
        run: cd "$REPO" && sh tools/globals.sh

$ git checkout -q docs-only

$ act push -W .github/workflows/ci.yml -P self-hosted=-self-hosted -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --env REPO=/home/learner/lab/testing-in-pipelines/selecting/work --env BASE=main > ../w1.log 2>&1; echo "run exit status $?"
run exit status 0

$ grep -E "^\[ci/[^]]+\] +\| " ../w1.log
[ci/globals]   | globals: every script parses
[ci/globals]   | globals: every source file says what runs it
[ci/globals]   | globals: 2 checks, 0 failures
[ci/select ]   | select: docs/guide.md selects nothing
[ci/select ]   | select: 0 of 3 tests
[ci/test   ]   | suite: nothing was selected, so nothing ran

$ grep -E "Job (succeeded|failed)" ../w1.log
[ci/globals] 🏁  Job succeeded
[ci/select ] 🏁  Job succeeded
[ci/test   ] 🏁  Job succeeded
```

Three jobs. The first, `select`, runs on `self-hosted`, which here means the machine rather than a container — and that choice is forced by something concrete: the container image in this lab has no git in it, and the selection is a question only git can answer. The step changes into the repository, writes the changed paths and the selection into two files beside it, prints the selection so the log has it, and then puts the test list and its count into `$GITHUB_OUTPUT`. Writing those two files outside the working directory keeps the tree exactly as committed, which matters here because the next job tests that tree.

The second, `test`, runs in the container with the repository bound into it, and consumes the selection with `needs.select.outputs.tests`. The third, `globals`, runs on the machine, declares no `needs`, and is therefore in the first wave alongside `select` rather than waiting for it. That is the whole structure, and it is the same `needs`-and-outputs plumbing [[github-actions]] introduced, used for a different purpose: not to order work, but to hand one job's decision to another.

Run it on the documentation branch and all three jobs succeed. The `select` job reports zero of three tests; the `test` job runs and prints that nothing was selected; the `globals` job does its two checks. The `test` job is the detail to hold on to: it ran, and it passed, having done nothing. The `--only` argument to the suite is given an empty list and the suite says so in a sentence rather than treating "no list" as "everything" — which is exactly what it would do if nobody had thought about the empty case, and what a plain `sh tools/suite.sh "$TESTS"` would do with an unquoted empty variable.

## The same workflow on a branch that touched code

```console runnable
$ git checkout -q feat

$ act push -W .github/workflows/ci.yml -P self-hosted=-self-hosted -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --env REPO=/home/learner/lab/testing-in-pipelines/selecting/work --env BASE=main > ../w2.log 2>&1; echo "run exit status $?"
run exit status 0

$ grep -E "^\[ci/[^]]+\] +\| " ../w2.log
[ci/globals]   | globals: every script parses
[ci/globals]   | globals: every source file says what runs it
[ci/globals]   | globals: 2 checks, 0 failures
[ci/select ]   | select: src/core.sh selects tests/t-core.sh tests/t-report.sh tests/t-cli.sh
[ci/select ]   | select: src/report.sh selects tests/t-report.sh
[ci/select ]   | run tests/t-cli.sh
[ci/select ]   | run tests/t-core.sh
[ci/select ]   | run tests/t-report.sh
[ci/select ]   | select: 3 of 3 tests
[ci/test   ]   | ok t-cli.sh
[ci/test   ]   | ok t-core.sh
[ci/test   ]   | ok t-report.sh
[ci/test   ]   | suite: 3 tests, 0 failures

$ grep -E "set-output" ../w2.log
[ci/select ]   ⚙  ::set-output:: tests=tests/t-cli.sh tests/t-core.sh tests/t-report.sh 
[ci/select ]   ⚙  ::set-output:: count=3
```

The same three jobs on the feature branch, and now the selection has content: two changed paths, three tests, all of them run in the container and all of them pass. The last command shows the handover itself — `act` echoes the output commands as the step issues them, so `tests` and `count` are visible in the log as the values the next job will receive. Seeing them is useful out of proportion to how simple they are, because an output that arrives empty is the most common way this arrangement fails, and an empty value looks identical to a missing one from inside the consuming job.

Note also what the test job did *not* need: git, a checkout, or any knowledge of branches. It was handed a list of file paths and ran them. A job that consumes a decision should be as dumb as this one — every piece of reasoning that lives in the job that runs the tests is reasoning that cannot be tested anywhere else.

## The check that never reported

```console runnable
$ sed -n "/^  test:/,/^  globals:/p" .github/workflows/skip.yml
  test:
    needs: select
    if: needs.select.outputs.count != '0'
    runs-on: ubuntu-latest
    steps:
      - name: the selected tests
        run: sh tools/suite.sh --only "${{ needs.select.outputs.tests }}"
  globals:

$ git checkout -q docs-only

$ act push -W .github/workflows/skip.yml -P self-hosted=-self-hosted -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --env REPO=/home/learner/lab/testing-in-pipelines/selecting/work --env BASE=main > ../w3.log 2>&1; echo "run exit status $?"
run exit status 0

$ grep -cE "^\[skip/test" ../w3.log; echo "grep exit status $?"
0
grep exit status 1

$ grep -E "^\[skip/[^]]+\] +\| |Job (succeeded|failed)" ../w3.log
[skip/globals]   | globals: every script parses
[skip/globals]   | globals: every source file says what runs it
[skip/globals]   | globals: 2 checks, 0 failures
[skip/globals] 🏁  Job succeeded
[skip/select ] 🏁  Job succeeded

$ act --list -W .github/workflows/skip.yml 2>/dev/null
Stage  Job ID   Job name  Workflow name  Workflow file  Events           
0      globals  globals   skip           skip.yml       push,pull_request
0      select   select    skip           skip.yml       push,pull_request
1      test     test      skip           skip.yml       push,pull_request
```

Here is the same workflow with one line added: the test job carries `if: needs.select.outputs.count != '0'`, which looks like an obvious economy. No tests selected, so do not start the job.

Run it on the documentation branch and the run succeeds — and the test job is not in the log at all. The count is zero lines, `grep` returns 1 because it found nothing, and the only jobs that reported are `select` and `globals`. `act --list` confirms the job exists and is in the second wave; it simply never ran.

On this machine that is a curiosity. On a hosted repository with a branch protection rule requiring the `test` check, it is a pull request that can never merge: a skipped job produces no status, the rule waits for a status that will never arrive, and the pull request sits there with a spinner while everyone argues about whether the rule is broken. Teams discover this on a documentation change, which is both the most common case and the one where a blocked merge is most annoying.

There are two honest fixes and the lesson has already shown the better one. Make the job always run and let it decide, in one line, that there is nothing to do — which is what the previous workflow does, and why the suite has a sentence for the empty list. The alternative is to keep the condition and add a second job with the same name that reports success when the first is skipped, which is a pattern real repositories do use and which nobody enjoys explaining. The rule underneath is worth remembering whenever a condition is added to a job: a required check must report on every run, and a condition on the job is the easiest way to accidentally promise a status you do not deliver.

## A clone with no fork point

```console runnable
$ git checkout -q feat

$ cd /home/learner/lab/testing-in-pipelines/selecting; rm -rf clone; git clone -q --depth 1 --branch feat file:///home/learner/lab/testing-in-pipelines/selecting/work clone; cd clone; git log --oneline
f3c937e a note in the shared part, on the branch

$ git for-each-ref --format="%(refname)"
refs/heads/feat
refs/remotes/origin/feat

$ git config get remote.origin.fetch
+refs/heads/feat:refs/remotes/origin/feat

$ sh tools/changed.sh origin/main HEAD; echo "changed exit status $?"
fatal: ambiguous argument 'origin/main': unknown revision or path not in the working tree.
Use '--' to separate paths from revisions, like this:
'git <command> [<revision>...] -- [<file>...]'
changed exit status 128

$ git fetch --depth 1 origin main:refs/remotes/origin/main
From file:///home/learner/lab/testing-in-pipelines/selecting/work
 * [new branch]      main       -> origin/main

$ sh tools/changed.sh origin/main HEAD; echo "changed exit status $?"
fatal: no merge base found
changed exit status 128

$ git rev-parse --is-shallow-repository
true

$ git fetch -q --unshallow origin; git rev-parse --is-shallow-repository
false

$ sh tools/changed.sh origin/main HEAD; echo "changed exit status $?"
src/core.sh
src/report.sh
changed exit status 0

$ sh tools/changed.sh origin/main HEAD | sh tools/select.sh
select: src/core.sh selects tests/t-core.sh tests/t-report.sh tests/t-cli.sh
select: src/report.sh selects tests/t-report.sh
run tests/t-cli.sh
run tests/t-core.sh
run tests/t-report.sh
select: 3 of 3 tests
```

Everything above assumed the repository has the commit the two branches share. A pipeline's checkout very often does not.

The clone here is `--depth 1 --branch feat`, which is roughly what a fast checkout gives you: one commit, one branch, and a fetch refspec that mentions that branch and nothing else. Ask the selector for the changed paths and git refuses on the first argument — `origin/main` is not a revision it has, because the single-branch refspec never fetched it. That is the first failure, and it is loud, which is a mercy.

Fetch the base with an explicit refspec — `origin main:refs/remotes/origin/main` — and the ref appears, and the diff fails differently: `fatal: no merge base found`. Both sides are now one commit deep, and one commit from each branch does not include the commit they share, so there is no base to measure from. `git rev-parse --is-shallow-repository` says `true`, which is the question to ask whenever a diff against a base behaves strangely in a pipeline.

`--unshallow` fetches the rest of the history, the repository stops being shallow, and the same command that failed twice now prints the branch's two changed paths and feeds the selector as it did at the start. On a hosted runner the equivalents are the checkout action's `fetch-depth: 0`, or a targeted `git fetch --deepen` large enough to reach the fork point. Which to choose is a real trade — the cost of fetching history against the cost of not being able to measure a diff — and [[sparse-and-partial]] takes the depth flags, `--deepen` and `--unshallow` apart on their own, away from any pipeline. What is not a trade is doing neither and letting a selector run against a base it cannot see — because the failure modes are a hard error if you are lucky and an empty diff if you are not, and an empty diff selects nothing.

## The table over the selector

```console runnable
$ cd /home/learner/lab/testing-in-pipelines/selecting/work; cat tools/cases.txt
docs/guide.md none
src/report.sh t-report.sh
src/cli.sh t-cli.sh
src/core.sh t-cli.sh,t-core.sh,t-report.sh
tests/t-cli.sh t-cli.sh
Makefile t-cli.sh,t-core.sh,t-report.sh

$ sh tools/contract.sh; echo "contract exit status $?"
6 of 6 as the table says
contract exit status 0

$ sed -i "/matches no rule/{n;d}" tools/select.sh

$ sed -n "/matches no rule/,+1p" tools/select.sh
		echo "select: $p matches no rule, so every test runs"
	elif [ "$targets" = ALL ]; then

$ sh tools/contract.sh; echo "contract exit status $?"
disagrees: Makefile wanted t-cli.sh,t-core.sh,t-report.sh got none
5 of 6 as the table says
contract exit status 1

$ git checkout -- tools/select.sh; sh tools/contract.sh
6 of 6 as the table says

$ git status --porcelain | wc -l
0
```

The selector decides what runs, so it gets a table of its own. Each row of `tools/cases.txt` is a changed path and the test basenames it must select, joined with commas, or the word `none`. Six rows: a documentation file, each of the three modules, a test file, and the `Makefile` no rule matches. `tools/contract.sh` pipes each path into the selector, normalises what comes back, and compares. Six of six.

Then the one change worth defending against. A single `sed` deletes the line that adds every test to the selection when no rule matched, leaving the message in place and the behaviour reversed — which is exactly what a careless edit looks like, and the diff of such an edit is one deleted line that reads like a tidy-up. Five of six rows still agree. The row that catches it is the `Makefile` row, and the output names it: wanted three tests, got none. Restoring the file from the index brings the table back to six, and the working tree is unchanged at the end.

The row that earned its place is again the one at the boundary, as it was for the coverage threshold and the flake classifier earlier in this module: the rows about known paths all still passed, because the bug was only ever about the paths nobody had thought of. A case table is worth what its awkward rows are worth.

Everything selected in this lesson was a test that needs nothing but a shell. The next lesson takes on the other kind — the tests that cannot say anything until something else is running and ready, and the readiness, failure and cleanup that come with having to start it first.
```task
id: paths-measure-from-the-fork-point
title: Measure the branch, not the other branch
goal: |
  `~/lab/testing-in-pipelines/picking` holds the lab: a clone `work` with three modules in `src`, a test each in `tests`, the manifest in `tools/deps.txt` and the selection tools beside it. A branch `feat` is checked out, with one commit changing `src/report.sh`; `main` has moved on since the fork with a commit of its own changing `src/core.sh`.

  Compare the two ways of asking what the branch changed, then run the selection the honest one produces.

  Write four files in the lab directory:

  - `twodot.txt`: how many paths `git diff --name-only main HEAD` lists;
  - `base.txt`: how many paths `tools/changed.sh main HEAD` lists;
  - `chose.txt`: the last line the selector printed for that branch;
  - `fork.txt`: the subject line of the commit the two branches share.
hints:
  - 'Two commits named on a `git diff` command line are two tips, and a comparison of two tips includes what either side did.'
  - 'The selection tool reads the changed paths on standard input.'
  - 'The selector ends its output with a count.'
  - 'One command names the shared commit, and `git log -1` can print any commit''s subject.'
checks:
  - name: Two tips, two paths
    run: 'cd /home/learner/lab/testing-in-pipelines/picking && cat twodot.txt'
    expect: "2"
  - name: The fork point, one path
    run: 'cd /home/learner/lab/testing-in-pipelines/picking && cat base.txt'
    expect: "1"
  - name: And one test selected
    run: 'cd /home/learner/lab/testing-in-pipelines/picking && cat chose.txt'
    expect: "select: 1 of 3 tests"
  - name: Measured from the commit both branches hold
    run: 'cd /home/learner/lab/testing-in-pipelines/picking && cat fork.txt'
    expect: "the project, its tests and the manifest that joins them"
setup: |
  SELECT_DIR=/home/learner/lab/testing-in-pipelines/picking
  @include shared/select-start.sh
  git checkout -q -b feat
  printf '# the summary will get a short form\n' >> src/report.sh
  git commit -qam "a note in the report"
  git checkout -q main
  printf '# releases may move under a root\n' >> src/core.sh
  git commit -qam "a note in the shared part"
  git checkout -q feat
solution: |
  D=/home/learner/lab/testing-in-pipelines/picking
  cd $D/work
  git diff --name-only main HEAD | wc -l | tr -d ' ' > $D/twodot.txt
  sh tools/changed.sh main HEAD | wc -l | tr -d ' ' > $D/base.txt
  sh tools/changed.sh main HEAD | sh tools/select.sh | tail -n 1 > $D/chose.txt
  git log -1 --format=%s $(git merge-base main HEAD) > $D/fork.txt
```
```task
id: paths-fan-out-and-fail-safe
title: The fan-out, and the path nobody declared
goal: |
  `~/lab/testing-in-pipelines/fanning` holds the same lab, on `main`, with nothing yet diverged.

  Make three branches from `main`, one commit each, and record what each one selects:

  - one that appends a comment line to `src/core.sh`;
  - one that appends a line to `docs/guide.md`;
  - one that adds a new top-level file called `Makefile`.

  Also record what a change to `src/cli.sh` alone selects.

  Write four files in the lab directory:

  - `shared.txt`: how many tests a change to `src/core.sh` selects;
  - `cli.txt`: how many tests a change to `src/cli.sh` selects;
  - `docs.txt`: how many tests the documentation change selects;
  - `unknown.txt`: the line the selector printed about the `Makefile`.
hints:
  - 'The count is in the selector''s last line, which ends in the number of tests it chose.'
  - 'Each branch starts from `main`, so each selection is about one path.'
  - 'A new file has to be added before a commit can hold it.'
  - 'The selector says what each path selected, and says it in a sentence when no rule matched.'
checks:
  - name: The shared module fans out to every test
    run: 'cd /home/learner/lab/testing-in-pipelines/fanning && cat shared.txt'
    expect: "3"
  - name: A module with one dependent selects one
    run: 'cd /home/learner/lab/testing-in-pipelines/fanning && cat cli.txt'
    expect: "1"
  - name: The documentation change selects none
    run: 'cd /home/learner/lab/testing-in-pipelines/fanning && cat docs.txt'
    expect: "0"
  - name: And the undeclared path selects everything
    run: 'cd /home/learner/lab/testing-in-pipelines/fanning && cat unknown.txt'
    expect: "select: Makefile matches no rule, so every test runs"
setup: |
  SELECT_DIR=/home/learner/lab/testing-in-pipelines/fanning
  @include shared/select-start.sh
solution: |
  D=/home/learner/lab/testing-in-pipelines/fanning
  cd $D/work
  count() { sh tools/changed.sh main HEAD | sh tools/select.sh | sed -n 's/^select: \([0-9]*\) of .*/\1/p'; }
  git checkout -q -b core-change main
  printf '# the marker name belongs in one place\n' >> src/core.sh
  git commit -qam "a note in the shared part"
  count > $D/shared.txt
  git checkout -q -b cli-change main
  printf '# the dispatcher will learn another name\n' >> src/cli.sh
  git commit -qam "a note in the dispatcher"
  count > $D/cli.txt
  git checkout -q -b docs-change main
  printf 'The marker is a file, and the file holds one line.\n' >> docs/guide.md
  git commit -qam "a sentence about the marker"
  count > $D/docs.txt
  git checkout -q -b tooling main
  printf 'check:\n\tsh tools/suite.sh\n' > Makefile
  git add Makefile
  git commit -qm "a makefile nobody told the manifest about"
  sh tools/changed.sh main HEAD | sh tools/select.sh | grep 'matches no rule' > $D/unknown.txt
```
```task
id: paths-fetch-the-base
title: Give a shallow checkout a fork point
goal: |
  `~/lab/testing-in-pipelines/fetching` holds the same lab with the same divergence as the first task: `feat` is checked out with one commit of its own, and `main` has a commit of its own since the fork.

  Make a shallow clone of the branch beside the repository — `git clone --depth 1 --branch feat file://<the work directory> clone` — and work inside it. Ask it for the branch's changed paths against `origin/main`, repair what is missing one step at a time, and ask again.

  Write four files in the lab directory:

  - `missing.txt`: the exit status of `tools/changed.sh origin/main HEAD` in the fresh clone;
  - `nobase.txt`: the message the same command printed once `origin/main` had been fetched at depth 1;
  - `shallow.txt`: what `git rev-parse --is-shallow-repository` says once the diff works;
  - `paths.txt`: how many paths the working command lists.
hints:
  - 'The clone''s fetch refspec mentions one branch, so fetching another by name alone leaves no remote-tracking ref behind.'
  - 'A refspec has two halves separated by a colon, and the second half is the ref to create.'
  - 'One commit from each of two branches does not include the commit they share.'
  - 'One fetch option asks for the whole of the history that was left behind.'
checks:
  - name: The base ref is not even there
    run: 'cd /home/learner/lab/testing-in-pipelines/fetching && cat missing.txt'
    expect: "128"
  - name: Fetched, and still nothing to measure from
    run: 'cd /home/learner/lab/testing-in-pipelines/fetching && cat nobase.txt'
    expect: "fatal: no merge base found"
  - name: The repaired clone holds its whole history
    run: 'cd /home/learner/lab/testing-in-pipelines/fetching && cat shallow.txt'
    expect: "false"
  - name: And the branch changed two paths
    run: 'cd /home/learner/lab/testing-in-pipelines/fetching && cat paths.txt'
    expect: "2"
setup: |
  SELECT_DIR=/home/learner/lab/testing-in-pipelines/fetching
  @include shared/select-start.sh
  git checkout -q -b feat
  printf '# the summary will get a short form\n' >> src/report.sh
  git commit -qam "a note in the report"
  printf '# the marker name belongs in one place\n' >> src/core.sh
  git commit -qam "a note in the shared part, on the branch"
  git checkout -q main
  printf '# releases may move under a root\n' >> src/core.sh
  git commit -qam "a note in the shared part"
  git checkout -q feat
solution: |
  D=/home/learner/lab/testing-in-pipelines/fetching
  cd $D
  rm -rf clone
  git clone -q --depth 1 --branch feat file://$D/work clone
  cd clone
  sh tools/changed.sh origin/main HEAD > $D/m1.log 2>&1
  echo $? > $D/missing.txt
  git fetch --depth 1 origin main:refs/remotes/origin/main > $D/f1.log 2>&1
  sh tools/changed.sh origin/main HEAD > $D/m2.log 2>&1
  cat $D/m2.log > $D/nobase.txt
  git fetch -q --unshallow origin
  git rev-parse --is-shallow-repository > $D/shallow.txt
  sh tools/changed.sh origin/main HEAD | wc -l | tr -d ' ' > $D/paths.txt
```
```task
id: paths-require-what-runs
title: Keep the check that has nothing to do
goal: |
  `~/lab/testing-in-pipelines/requiring` holds the same lab with a branch `docs-only` checked out, one commit on it changing `docs/guide.md` and nothing else. Two workflows are in `.github/workflows`: `ci.yml`, whose test job always runs, and `skip.yml`, whose test job carries a condition on the selected count.

  Run both with `act`, bound to the working tree, with the machine and the container both mapped and the repository path in the environment the workflows expect.

  Write four files in the lab directory:

  - `nothing.txt`: the line the test job printed in the `ci` run, without its log prefix;
  - `absent.txt`: how many lines of the `skip` run's log belong to its test job;
  - `jobs.txt`: how many jobs reported success in the `skip` run;
  - `status.txt`: the exit status of the `skip` run.
hints:
  - 'The select job runs on the machine because the container has no git; both runner labels have to be mapped.'
  - 'The workflows read the repository path out of the environment, which `act` can be told to set.'
  - 'Every line a job logs carries its name in brackets at the start.'
  - 'A job that never ran logs nothing at all, which is the whole point of the exercise.'
checks:
  - name: The test job ran and had nothing to do
    run: 'cd /home/learner/lab/testing-in-pipelines/requiring && cat nothing.txt'
    expect: "suite: nothing was selected, so nothing ran"
  - name: With the condition, it never ran
    run: 'cd /home/learner/lab/testing-in-pipelines/requiring && cat absent.txt'
    expect: "0"
  - name: So two jobs reported instead of three
    run: 'cd /home/learner/lab/testing-in-pipelines/requiring && cat jobs.txt'
    expect: "2"
  - name: And the run passed, which is the dangerous part
    run: 'cd /home/learner/lab/testing-in-pipelines/requiring && cat status.txt'
    expect: "0"
setup: |
  SELECT_DIR=/home/learner/lab/testing-in-pipelines/requiring
  @include shared/select-start.sh
  git checkout -q -b docs-only
  printf 'The marker is a file, and the file holds one line.\n' >> docs/guide.md
  git commit -qam "a sentence about the marker"
solution: |
  D=/home/learner/lab/testing-in-pipelines/requiring
  cd $D/work
  act push -W .github/workflows/ci.yml -P self-hosted=-self-hosted -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --env REPO=$D/work --env BASE=main > $D/ci.log 2>&1
  act push -W .github/workflows/skip.yml -P self-hosted=-self-hosted -P ubuntu-latest=ubuntu:24.04 --pull=false --bind --env REPO=$D/work --env BASE=main > $D/skip.log 2>&1
  echo $? > $D/status.txt
  grep -E '^\[ci/test[^]]*\] +\| ' $D/ci.log | sed 's/^[^|]*| //' > $D/nothing.txt
  grep -cE '^\[skip/test' $D/skip.log > $D/absent.txt || true
  grep -c 'Job succeeded' $D/skip.log > $D/jobs.txt
```
```quiz
id: paths-why-the-merge-base
question: "`git diff --name-only main HEAD` listed `src/core.sh`, which the branch never touched, while `git diff --name-only --merge-base main HEAD` did not. What is the difference between the two questions?"
options:
  - id: a
    text: "The first compares two tips, so it reports what either side did since they parted; the second compares the commit they share against the branch tip, which is what the branch itself changed"
    correct: true
  - id: b
    text: "The first compares the working tree and the second compares commits, so uncommitted edits on the branch account for the extra path"
  - id: c
    text: "The first follows merges into `main` and the second ignores them, so the extra path came from a commit that was merged rather than pushed"
  - id: d
    text: "They ask the same question, and `--merge-base` is an optimisation that stops at the first common commit instead of walking both histories"
explanation: |
  Two commit names on a `git diff` command line mean "show me the difference between these two trees", and nothing about that is scoped to a branch's own work: if `main` has gained a commit since the fork, that commit's files appear in the output, labelled as if the branch had changed them. `--merge-base main HEAD` — the same thing as the three-dot `main...HEAD` for diff — compares the commit the two branches last shared against the branch tip, which is the definition of what the branch changed. Feed the first form to a selector and the selection grows whenever anybody else pushes, which is how teams conclude that test selection is not worth it. Answer **b** describes the difference between `git diff` with no arguments and `git diff <commit>`; both forms here name commits. Answer **c** invents a difference in merge handling that neither form has. Answer **d** has it backwards: the merge base is extra work, not less, and the two answers differ in content rather than in speed.
```
```quiz
id: paths-the-unmatched-default
question: "The `Makefile` matched no rule in the manifest, and the selector ran every test. Why is that the right default, and what does it cost?"
options:
  - id: a
    text: "Selecting too much costs machine time that somebody will notice; selecting too little means a change merges with the tests that would have caught it never run, and nothing reports that — and a hand-written manifest always lags the tree"
    correct: true
  - id: b
    text: "It is a safety net for the first run only; once the manifest has a rule for every existing path, an unmatched path can safely select nothing"
  - id: c
    text: "Running everything is faster than computing a selection for an unknown path, so the default is about the selector's own cost"
  - id: d
    text: "An unmatched path means the manifest is invalid, so the selector is running every test as a way of reporting that error"
explanation: |
  The two ways of being wrong are not symmetrical. Over-selecting wastes a pipeline's time, which is visible, annoying and self-correcting, because somebody will go and look at the duration budget. Under-selecting produces a green pipeline for a change nothing relevant tested, and there is no signal anywhere: the required checks reported, the log looks ordinary, and the evidence says the change was covered. Since a manifest is written by hand and every new file is unknown until somebody adds a rule, the unmatched case is not an edge case — it is Tuesday. Answer **b** describes a steady state that never arrives. Answer **c** invents a cost that does not exist; matching a path against a few patterns is free. Answer **d** names a genuinely defensible alternative — refuse the run and make the missing rule a loud error — but that is not what this selector does, and it has its own price: in a repository where files appear daily, every new file blocks every pull request until the manifest catches up.
```
```quiz
id: paths-the-check-that-never-reported
question: "With `if: needs.select.outputs.count != '0'` on the test job, a documentation-only change produced a successful run in which the test job appears nowhere in the log. Why is that worse than a slower pipeline?"
options:
  - id: a
    text: "A skipped job reports no status, so a branch protection rule that requires that check waits for a result it will never get; the fix is to run the job and let it decide there is nothing to do"
    correct: true
  - id: b
    text: "The job failed silently, and the run only looks successful because the failure of a conditional job is not propagated"
  - id: c
    text: "`needs` made the test job inherit the select job's status, so the check reported success without running anything, which is a false green"
  - id: d
    text: "It is only a local artefact: `act` does not implement job conditions, so on the hosted service the job would have run and reported normally"
explanation: |
  Skipping is not failing and it is not passing either — it is the absence of a result, and that is exactly what a required status check cannot cope with. The rule is waiting for a check named `test` to report; the job that would have reported it never started; the pull request sits with a spinner, and the first explanation anybody reaches for is that the protection rule is broken. The cure is the shape the other workflow already has: let the job run, hand it an empty list, and let it say in one sentence that there was nothing to run. That is a reported success about a real decision. Answer **b** misreads a skip as a hidden failure. Answer **c** describes a different and also undesirable design, but it is not what happened: there is no status for the test job at all, which is why the log has no lines for it. Answer **d** is wrong on the facts — the condition was evaluated and honoured locally — and in any case a trap that only shows up on the hosted service would be a reason to test it locally, not to ignore it.
```
```quiz
id: paths-shallow-and-the-base
question: "In a `--depth 1 --branch feat` clone, the diff against `origin/main` first failed with an unknown revision and then, after a depth-1 fetch of `main`, with `fatal: no merge base found`. What do those two failures say?"
options:
  - id: a
    text: "A single-branch shallow clone has neither the base's ref nor the commit the two branches share, and a merge base has to exist locally — so the history has to be deepened or fetched in full before any diff against a base can work"
    correct: true
  - id: b
    text: "The second failure is about the refspec rather than the history: `refs/remotes/origin/main` is not a ref `git diff` accepts, and the short name `main` would have worked"
  - id: c
    text: "A shallow clone cannot compute any diff, because `git diff` needs the full object store for both trees it compares"
  - id: d
    text: "The base branch had been rewritten, so the two histories were genuinely unrelated and deepening only hid a real problem"
explanation: |
  The two failures are two different missing things. First the ref: a clone made with `--branch feat` has a fetch refspec that mentions only that branch, so `origin/main` was never created and git correctly says it has no such revision — fetching with an explicit `main:refs/remotes/origin/main` is what puts it there. Then the history: with one commit from each branch, the commit they share is not in the repository, and a merge base is a commit that has to be present to be found. `--unshallow` (or a `--deepen` large enough, or `fetch-depth: 0` in the checkout action) brings it back and the same command works. The reason to recognise both quickly is that the symptom is sometimes much quieter than this: a selector that resolves its base to something unexpected can produce an empty diff, and an empty diff selects nothing. Answer **b** is wrong — the full ref name is perfectly acceptable to `git diff`, and the short name without the ref would have failed the same way as before. Answer **c** overstates the limitation: a shallow clone diffs its own commits happily. Answer **d** describes a real situation with the same message, which is why the useful next question is always whether the repository is shallow.
```
