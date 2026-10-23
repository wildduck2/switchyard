---
id: pipelines-and-jobs
title: "Pipelines, stages and jobs"
summary: "A workflow is a set of jobs and a partial order over them. `needs` is the only thing that orders two jobs; everything it does not order runs at the same time, which this lesson proves with two timestamps rather than asserts. From that one idea come the three things a run can say about a job — succeeded, failed, never ran — the stage numbers `act --list` computes, the picture `act --graph` draws, the four jobs act runs when you ask for one, and the two shapes of broken `needs` that no runner will start at all."
minutes: 110
objectives:
  - "Order jobs with `needs`, and read the stage numbers `act --list` computes from that order"
  - "Draw the dependency graph with `act --graph`, and strip the colour it emits even into a pipe"
  - "Prove that two jobs in one stage overlap in time, and serialise them with `--concurrent-jobs 1`"
  - "Run a single job with `--job` and account for every other job act runs because that one needs it"
  - "Tell a failed job from a job that never ran, and read `needs.<job>.result` from a job that runs anyway"
  - "Recognise the two broken `needs` graphs act refuses to start, and get a useful message out of `actionlint`"
sources:
  - title: "Using jobs in a workflow"
    url: https://docs.github.com/en/actions/using-jobs/using-jobs-in-a-workflow
  - title: "act user guide"
    url: https://nektosact.com/
  - title: "actionlint"
    url: https://github.com/rhysd/actionlint
resources:
  - title: "Workflow syntax: jobs.<job_id>.needs"
    url: https://docs.github.com/en/actions/using-workflows/workflow-syntax-for-github-actions
    kind: docs
    note: "The reference for `needs`, `if` and the rest of a job's keys."
  - title: "Expressions: status check functions"
    url: https://docs.github.com/en/actions/learn-github-actions/expressions
    kind: docs
    note: "Where `always()`, `success()`, `failure()` and `cancelled()` are defined."
  - title: "actionlint checks"
    url: https://github.com/rhysd/actionlint/blob/main/docs/checks.md
    kind: tool
    note: "Every fault the linter can name, including the two `needs` faults in this lesson."
---

## Six jobs, and the order between them

```console runnable
$ ls -A
.env
.git
.github
.gitignore
core.txt
tools

$ cat .env
LAB=/home/learner/lab/ci-fundamentals/pipeline

$ grep -n "^  [a-z]*:\|needs:\|if:" .github/workflows/pipe.yml
4:  lint:
12:  unit:
13:    needs: lint
21:  style:
22:    needs: lint
30:  build:
31:    needs: [unit, style]
38:  publish:
39:    needs: build
40:    if: github.ref == 'refs/heads/release'
46:  report:
47:    needs: [unit, style, build]
48:    if: always()

$ sed -n "12,19p" .github/workflows/pipe.yml
  unit:
    needs: lint
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - run: 'date +%s%N > $LAB/times/unit.start; sleep 0.3; date +%s%N > $LAB/times/unit.end'
      - run: 'echo unit >> $LAB/ran.txt'
      - run: 'sh tools/unit.sh'

$ sed -n "46,52p" .github/workflows/pipe.yml
  report:
    needs: [unit, style, build]
    if: always()
    runs-on: ubuntu-latest
    steps:
      - run: 'echo report >> $LAB/ran.txt'
      - run: 'echo "unit=${{ needs.unit.result }} style=${{ needs.style.result }} build=${{ needs.build.result }}" | tee $LAB/records/report.txt'

$ cat tools/style.sh
#!/bin/sh
# Refuses a line that starts with a capital.
set -eu
if grep -n '^[A-Z]' core.txt; then
	echo "core.txt has a line that starts with a capital"
	exit 1
fi
echo "core.txt is lower case"
```

The clone holds `core.txt`, three scripts, and one workflow. `.env` is the file act reads by default, so `$LAB` is set in every step: it points at the lab directory next to the clone, which is where the jobs write what they did. Keeping the evidence outside the repository is deliberate — the working tree stays clean, so nothing a job writes can show up in a later `git status` and look like your work.

The `grep` picks out two kinds of line. Two spaces, a word, a colon is the indentation of a job id and of nothing else in this file, so it finds the six jobs: `lint`, `unit`, `style`, `build`, `publish`, `report`. Then every `needs:` and every `if:`, which together are the whole order:

- `lint` has no `needs`. Nothing has to happen before it.
- `unit` needs `lint`. So does `style`. Neither needs the other.
- `build` needs `[unit, style]` — a list, because it has two dependencies. The scalar form (`needs: lint`) and the list form mean the same thing with one entry.
- `publish` needs `build`, and carries a condition.
- `report` needs all three of `unit`, `style` and `build`, and carries a different condition.

`needs` is the only thing in a workflow that orders two jobs. There is no "stage" key to write, no numbering, no `after:`. You name dependencies and the runner works out the rest, which means the order you get is exactly the order you declared and never the order you wrote the jobs in.

The body of `unit` shows what a job is made of: `runs-on`, which hosted runner to ask for, and `steps`, run in the order written. The first step is an action — `actions/checkout@v7`, which puts the repository's files where the later steps can read them. Then three `run` steps: one that writes two timestamps around a short sleep, one that appends the job's name to `ran.txt`, and one that runs the actual check.

The order of those last two is on purpose. A job that records itself **before** it runs its check leaves a trace whether it passes or fails, and `ran.txt` can then answer "which jobs ran?" without being confused with "which jobs passed?". They are different questions, and a pipeline that cannot tell them apart is hard to debug.

`report` has no `checkout` at all, because it reads no files from the repository. What it reads is `needs.unit.result`, `needs.style.result` and `needs.build.result` — one word per dependency, which is the run's own verdict on each. `if: always()` is what gets it to run in the first place; that comes back in a moment.

`tools/style.sh` is four lines of shell with one job: if `grep` finds a line starting with a capital, print the offending line and exit 1. Nothing about CI is magic here. A check is a program that exits non-zero when it is unhappy.

## The stages `needs` builds

```console runnable
$ act --list
Stage  Job ID   Job name  Workflow name  Workflow file  Events
0      lint     lint      pipe           pipe.yml       push,pull_request
1      unit     unit      pipe           pipe.yml       push,pull_request
1      style    style     pipe           pipe.yml       push,pull_request
2      build    build     pipe           pipe.yml       push,pull_request
3      publish  publish   pipe           pipe.yml       push,pull_request
3      report   report    pipe           pipe.yml       push,pull_request

$ act --list | awk '$1 == 1 { print $2 }' | sort
style
unit
```

`act --list` reads the workflows and prints the table without running anything. Six rows, six columns:

- **Stage** — not something the file says. act computes it from `needs`: a job with no dependencies is stage 0, and any other job sits one past the latest stage of everything it needs. `lint` is 0. `unit` and `style` need only `lint`, so both are 1. `build` needs both of them and is 2. `publish` needs `build` and is 3. `report` needs `unit`, `style` and `build` — the latest of those is `build` at 2, so `report` is 3 as well. Note which end of the range decides: a job waits for the **last** of its dependencies, not the first.
- **Job ID** — the key under `jobs:`, which is what `--job` takes and what other jobs name in `needs`.
- **Job name** — what a display would show. These jobs have no `name:` key, so the id is used for both.
- **Workflow name** and **Workflow file** — `pipe` from the `name:` at the top of the file, and `pipe.yml` on disk. A repository with several workflow files gets several groups of rows here.
- **Events** — `push,pull_request`, from the `on:` line. Every job in this file answers to both triggers, and naming an event on the command line (`act pull_request --list`) lists only what that event would start.

Two rows share stage 1 and two share stage 3, and **the order of rows within a stage means nothing**. Nothing in the workflow orders `unit` against `style`, so nothing in this table does either; run it twice and the pair can come out the other way around. That is not a defect to work around, it is the table telling the truth about a partial order.

Which is why the second command does not read the table by eye. `awk` takes the rows whose first field is the stage you are asking about and prints the second field, the job id, and `sort` makes the answer a set instead of a sequence. When a check or a script needs to know what is in a stage, that is the shape of the question to ask.

## The same graph, drawn

```console runnable
$ act --graph | sed 's/\x1b\[[0-9;]*m//g'
        ╭──────╮
        │ lint │
        ╰──────╯
           ⬇
   ╭──────╮ ╭───────╮
   │ unit │ │ style │
   ╰──────╯ ╰───────╯
           ⬇
       ╭───────╮
       │ build │
       ╰───────╯
           ⬇
 ╭─────────╮ ╭────────╮
 │ publish │ │ report │
 ╰─────────╯ ╰────────╯
```

`-g, --graph` draws the same information. One row per stage, top to bottom, with the jobs of a stage side by side and an arrow between rows. The diamond is visible at a glance: `lint` fans out to two jobs, those two fan back in to `build`, and `build` fans out again.

The `sed` is not decoration. act colours this output with ANSI escape sequences and keeps doing it when the output is a pipe or a file rather than a terminal — there is no flag to turn it off, and the usual environment variables do not help. So `s/\x1b\[[0-9;]*m//g` deletes them: an escape character, an opening bracket, any run of digits and semicolons, and an `m`. Without it, a graph saved to a file is full of `[96;49m` fragments.

What the picture does not show is how many of those jobs run at once. The arrows are an order, not a schedule. Two jobs drawn side by side are *allowed* to run at the same time; whether they do is the next question.

## Running all of it

```console runnable
$ act push > ../run.log 2>&1; echo "act exited $?"
act exited 0

$ grep "Job " ../run.log | sort
[pipe/build] 🏁  Job succeeded
[pipe/lint] 🏁  Job succeeded
[pipe/report ] 🏁  Job succeeded
[pipe/style] 🏁  Job succeeded
[pipe/unit ] 🏁  Job succeeded

$ sort ../ran.txt
build
lint
report
style
unit

$ cat ../records/report.txt
unit=success style=success build=success

$ cat ../records/build.txt
4fdbc441ea7b5461
```

`act push` runs the whole workflow for a push event. It exits 0, and the log — kept in a file, because it is long — holds one verdict line per job that ran.

The `grep` finds the lines containing the word Job and `sort` puts them in a fixed order. The sort matters: jobs that run at the same time write to the same log, so the raw line order changes between runs and a capture of it would be fiction. Sorted, the five lines are a set: `lint`, `unit`, `style`, `build` and `report` all succeeded.

The odd spacing in `[pipe/unit ]` and `[pipe/report ]` is act padding the job name so the prefixes line up — to the width of the widest job id **in the same stage**, which is why `unit` is padded to the five characters of `style` and `report` to the seven of `publish`, while `lint`, alone in stage 0, is not padded at all.

`ran.txt` is the jobs' own account of themselves, sorted for the same reason: five lines, one per job that started. `publish` is not among them. Its condition was false, so it never ran — and notice that nothing in the main log says so.

`report` recorded `unit=success style=success build=success`. Those three words came from the run itself, not from the jobs; `needs.<job>.result` is how a job asks the runner what happened upstream.

And `build.txt` holds the first sixteen characters of the SHA-256 of `core.txt` — a stand-in for whatever a build produces, and a thing later jobs can point at.

## Together, or one at a time

```console runnable
$ sh tools/overlap.sh ../times
overlapped

$ act push --concurrent-jobs 1 > ../serial.log 2>&1

$ sh tools/overlap.sh ../times
one at a time

$ grep -c "Job succeeded" ../serial.log
5
```

`tools/overlap.sh` answers one question from four timestamps: did `unit` and `style` overlap in time? Two intervals overlap exactly when each one starts before the other ends, which is the condition the script tests, and it is an invariant rather than a measurement — the nanosecond values differ every run, the answer does not.

The answer is `overlapped`. Two jobs that nothing orders ran at the same time, on the same machine, in the same second.

`--concurrent-jobs 1` changes that, and the same script now says `one at a time`. act's help says the default is the number of CPUs available, so on this node several jobs of a stage run in parallel unless you say otherwise. Both ways, five jobs succeeded: serialising a pipeline changes how long it takes and nothing about what it decides.

Two consequences worth keeping:

**You cannot depend on an order you did not declare.** If `unit` and `style` both appended to the same file and something later read the first line, that pipeline would be correct most mornings and wrong on a busy afternoon. The only order you have is the one in `needs`.

**A log from a parallel run interleaves.** Lines from two jobs arrive mixed together, differently each time, which is why act prefixes every line with the job it came from and why anything that reads a run's output should filter by prefix or sort — never count on position.

## One job, and everything it needs

```console runnable
$ act push --job lint
[pipe/lint] ⭐ Run Set up job
[pipe/lint]   ✅  Success - Set up job
[pipe/lint] ⭐ Run Main actions/checkout@v7
[pipe/lint]   ✅  Success - Main actions/checkout@v7 [3.766916ms]
[pipe/lint] ⭐ Run Main rm -f $LAB/ran.txt $LAB/records/*.txt; rm -f $LAB/times/*
[pipe/lint]   ✅  Success - Main rm -f $LAB/ran.txt $LAB/records/*.txt; rm -f $LAB/times/* [2.387208ms]
[pipe/lint] ⭐ Run Main echo lint >> $LAB/ran.txt
[pipe/lint]   ✅  Success - Main echo lint >> $LAB/ran.txt [1.271959ms]
[pipe/lint] ⭐ Run Main sh tools/lint.sh
[pipe/lint]   | core.txt is tidy
[pipe/lint]   ✅  Success - Main sh tools/lint.sh [1.970083ms]
[pipe/lint] ⭐ Run Complete job
[pipe/lint] Cleaning up container for job lint
[pipe/lint]   ✅  Success - Complete job
[pipe/lint] 🏁  Job succeeded

$ act push --job build > ../one.log 2>&1

$ grep "Job " ../one.log | sort
[pipe/build] 🏁  Job succeeded
[pipe/lint] 🏁  Job succeeded
[pipe/style] 🏁  Job succeeded
[pipe/unit ] 🏁  Job succeeded

$ sort ../ran.txt
build
lint
style
unit

$ ls ../records
build.txt
```

`lint` has no dependencies, so asking for it by id runs exactly one job and the log is short enough to read line by line. It is the same shape for every job in every workflow:

- `⭐ Run Set up job` and its `✅  Success` are act's own preparation, before any step of yours.
- Then one `Run Main …` per step, in the order the file wrote them, named after the command itself — these steps have no `name:` key, so act uses what they run.
- `[3.766916ms]` and the other durations are real measurements, so they differ every run. Never match on them.
- A line that a step printed comes back prefixed with the job and a bar: `| core.txt is tidy`, which is `tools/lint.sh` reporting what it found.
- `Run Complete job` tears the job down. `Cleaning up container for job lint` is act's wording for that step whatever the job ran on, and on this node steps run directly on the machine rather than in a container — which is `-P` and the subject of the next lesson.
- `🏁  Job succeeded` is the verdict line, the one the sorted `grep` above was collecting.

`--job build` asks for a job with dependencies, and four jobs run. act will not run a job without first running what that job needs, so asking for `build` asks for `lint`, `unit` and `style` too — its whole ancestry, in order. `ran.txt` confirms the four, and `report` is not among them: nothing upstream of `build` needs `report`, and `--job` runs ancestors, never descendants.

`ls` on the records directory shows only `build.txt`. The first step of `lint` clears that directory at the start of every run, so what is left afterwards is this run's output and nothing older: `build` wrote its digest, and `report` never ran to write its line.

This is the one place where a local runner and a hosted one differ in a way worth remembering. On GitHub, re-running a single failed job does **not** re-run its dependencies — their results are already recorded from the original run, and the re-run reads them. act has no earlier run to read, so it does the only thing it can and runs them again. The jobs you get are the same; the reason you get them is not, and a later lesson in this module comes back to what local execution cannot prove.

## When a job fails

```console runnable
$ printf "alpha\nBeta\ngamma\n" > core.txt

$ act push > ../fail.log 2>&1; echo "act exited $?"
act exited 1

$ grep "Job " ../fail.log | sort
Error: Job 'style' failed
[pipe/lint] 🏁  Job succeeded
[pipe/report ] 🏁  Job succeeded
[pipe/style] 🏁  Job failed
[pipe/unit ] 🏁  Job succeeded

$ grep -E "exit status|Error:" ../fail.log
[pipe/style] exit status 1
Error: Job 'style' failed

$ sort ../ran.txt
lint
report
style
unit

$ cat ../records/report.txt
unit=success style=failure build=skipped

$ ls ../records
report.txt
```

One capital letter at the start of line two of `core.txt` is enough. `tools/style.sh` finds it and exits 1, and from there the run tells you four different things.

**act exits 1.** One failed job fails the run, which is what makes a pipeline usable as a gate: a script or a hook can test the status without parsing a word of the log.

**The verdicts split.** `style` failed; `lint`, `unit` and `report` succeeded. `unit` succeeded *because it was already running* — it is in the same stage as `style`, it started at the same moment, and nothing cancels a job that is already in flight when a sibling fails.

**Two lines carry the status.** `[pipe/style] exit status 1` is the step's own exit status, reported by the job it ran in. `Error: Job 'style' failed` is act's closing line, which the same `grep` catches because it also contains the word Job. One is the program's verdict, the other is the runner's.

**`build` is missing, not failed.** There is no `[pipe/build]` line at all, no entry in `ran.txt`, and no `build.txt` in the records. A job whose dependency failed does not run, and a job that does not run has no output and no verdict of its own. Reading a log for the absence of something is hard, which is exactly why the next point matters.

**`report` ran anyway and wrote down all three outcomes**: `unit=success style=failure build=skipped`. Three words for three states, and the third one is the vocabulary to keep. The runner's word for a job that never started is `skipped` — not `failed`, not an error, not an empty string. `records` holds `report.txt` and nothing else, which is the shortest possible proof that `build` produced nothing while `report` still had something to say.

`if: always()` is why `report` got to run at all. Without it, a job whose dependencies did not all succeed is itself skipped, and the one job you want most after a failure would be the one that stays quiet. `always()` is the plainest of the status functions — `success()`, `failure()` and `cancelled()` divide the same ground more finely, and [[github-actions]] takes them apart properly.

## The job that does not run

```console runnable
$ printf "alpha\nbeta\ngamma\n" > core.txt

$ act push --verbose 2>/dev/null | grep "Skipping job" | sed "s/\x1b\[[0-9;]*m//g"
[pipe/publish] [DEBUG] Skipping job 'publish' due to 'github.ref == 'refs/heads/release''

$ act push --verbose 2>/dev/null | grep 'using github ref' | sed 's/\x1b\[[0-9;]*m//g; s/^.*DEBUG] //' | sort -u
using github ref: refs/heads/main

$ git switch -q -c release

$ git commit -q --allow-empty -m "the release branch moves on"

$ act push --verbose 2>/dev/null | grep 'using github ref' | sed 's/\x1b\[[0-9;]*m//g; s/^.*DEBUG] //' | sort -u
using github ref: refs/heads/release

$ act push > ../release.log 2>&1; echo "act exited $?"
act exited 0

$ sort ../ran.txt
build
lint
publish
report
style
unit

$ cat ../records/publish.txt
published from refs/heads/release

$ git switch -q main

$ act push --verbose 2>/dev/null | grep 'using github ref' | sed 's/\x1b\[[0-9;]*m//g; s/^.*DEBUG] //' | sort -u
using github ref: refs/heads/main
```

With `core.txt` restored, the run is green again — and `publish` still does not appear. `--verbose` is what makes it say so: `Skipping job 'publish' due to 'github.ref == 'refs/heads/release''`, naming the job and quoting the condition it evaluated. Without `--verbose` a skipped job prints nothing whatsoever. **The quietest thing in a CI log is a job that did not run**, and more than one team has believed a deployment happened because the run was green.

So where does `github.ref` come from? There is no event file here, so act works it out from the repository, and `--verbose` prints that too: `using github ref: refs/heads/main`. The condition compares that against `refs/heads/release` and is false.

Creating the branch and giving it a commit of its own moves the answer to `refs/heads/release`, and now the whole workflow runs: six jobs in `ran.txt`, and `publish.txt` says `published from refs/heads/release` — the job interpolating `${{ github.ref }}` into its own output, so the record names the branch it shipped from. Switching back to `main` puts the answer back.

Read that mechanism exactly: act is **not** reading which branch you have checked out. It is looking for a ref that points at the commit `HEAD` names, and here each branch has its own commit, so the answer is certain. When two branches point at the same commit, act picks one of them, and it may not be the one you are on. That is a local-runner artefact and not something a hosted run can do — a hosted run is handed the ref in the event — and the cure is the one the previous lesson used: supply the event yourself with `--eventpath` instead of letting the runner guess.

One more thing about `skipped`: a job skipped by a false `if:` and a job skipped because a dependency failed both report `skipped` to anything that reads `needs.<job>.result`. The word means "did not run" and says nothing about why. A pipeline that has to tell the two apart has to record the difference itself.

## What the tools refuse

```console runnable
$ mkdir -p ../broken && cp .github/workflows/pipe.yml ../broken/cycle.yml

$ sed -i "s/^  lint:$/  lint:\n    needs: report/" ../broken/cycle.yml

$ act --list -W ../broken/cycle.yml 2>&1 | grep "^Error:"
Error: unable to build dependency graph for pipe (cycle.yml)

$ actionlint ../broken/cycle.yml
../broken/cycle.yml:4:3: cyclic dependencies in "needs" job configurations are detected. detected cycle is "lint" -> "report" -> "unit" -> "lint" [job-needs]
  |
4 |   lint:
  |   ^~~~~

$ sed "s/needs: report/needs: linr/" ../broken/cycle.yml > ../broken/typo.yml

$ actionlint ../broken/typo.yml | head -1
../broken/typo.yml:4:3: job "lint" needs job "linr" which does not exist in this workflow [job-needs]

$ act --help | grep -E "concurrent-jobs|--graph|-j, --job|-l, --list"
      --concurrent-jobs int                               Maximum number of concurrent jobs to run. Default is the number of CPUs available.
  -g, --graph                                             draw workflows
  -j, --job string                                        run a specific job ID
  -l, --list                                              list workflows
```

Both of these workflows are copies of the working one with a single edit to a `needs` line, and neither of them runs.

The first adds `needs: report` to `lint`. Now `lint` waits for `report`, which waits for `unit`, which waits for `lint`: a cycle. act prints `Error: unable to build dependency graph for pipe (cycle.yml)` and stops before any job starts. It cannot do otherwise — with a cycle there is no first job to run, so there is nothing to attempt.

The second changes that dependency to `linr`, a job that does not exist. act gives the same message, word for word except the file name. That is as much as it will tell you: the graph could not be built, and you are left to find out why.

`actionlint` is the tool for the why. On the cycle it names the path — `detected cycle is "lint" -> "report" -> "unit" -> "lint"` — with the line and column of the job it starts from and a caret under it. On the typo it says which job needs which missing job: `job "lint" needs job "linr" which does not exist in this workflow`. Both carry the check's name, `[job-needs]`, which is how you look a rule up or switch it off. And both exit non-zero, which is what lets a hook or a pipeline step use the linter as a gate rather than as advice.

The habit that follows: lint the workflow before you run it. act answers "will this pipeline do what I meant?" and needs a graph it can build first; `actionlint` answers "is this file sound?" without running anything, and it is the faster of the two by a wide margin. [[testing-in-pipelines]] makes that answer a prerequisite rather than a suggestion.

And the four options this lesson used, from act's own help: `-l, --list` to list workflows, `-g, --graph` to draw them, `-j, --job` to run one job id, and `--concurrent-jobs` to cap how many run at once, defaulting to the number of CPUs available.

The next lesson stays with one job and looks at the thing it runs on: what a runner actually is, what `-P` selects, and what a job can and cannot see of the machine underneath it.

```task
id: pipe-read-the-stages
title: Read the order out of the workflow
goal: |
  `~/lab/ci-fundamentals/stages` holds the lab: `work`, a clone whose one workflow has six jobs.

  Without running the workflow, write down the order it declares. Write four files in the lab directory, not in the clone:

  - `stages.txt`: how many stages the workflow has;
  - `second.txt`: the job ids of stage 1, one per line, sorted;
  - `last.txt`: the job ids of the last stage, one per line, sorted;
  - `needs.txt`: the line of the workflow that gives `build` its dependencies, with its leading spaces removed.
hints:
  - 'One act option lists the workflows without running anything, and its first column is the stage.'
  - 'The table has a header line; `awk "NR > 1"` skips it, and `sort -u` leaves one of each stage number.'
  - 'Two rows can share a stage, and the order they come out in is not fixed — sort the ids.'
  - '`grep -A1` prints the line after a match, which is where a job keeps its `needs`.'
checks:
  - name: Four deep
    run: 'cd /home/learner/lab/ci-fundamentals/stages && cat stages.txt'
    expect: "4"
  - name: The pair that nothing orders
    run: 'cd /home/learner/lab/ci-fundamentals/stages && paste -sd, second.txt'
    expect: "style,unit"
  - name: The two that come last
    run: 'cd /home/learner/lab/ci-fundamentals/stages && paste -sd, last.txt'
    expect: "publish,report"
  - name: Both dependencies, as the file writes them
    run: 'cd /home/learner/lab/ci-fundamentals/stages && cat needs.txt'
    expect: "needs: [unit, style]"
setup: |
  PIPE_DIR=/home/learner/lab/ci-fundamentals/stages
  @include shared/pipe-start.sh
solution: |
  P=/home/learner/lab/ci-fundamentals/stages
  cd $P/work
  act --list | awk 'NR > 1 { print $1 }' | sort -u | wc -l > $P/stages.txt
  act --list | awk '$1 == 1 { print $2 }' | sort > $P/second.txt
  act --list | awk '$1 == 3 { print $2 }' | sort > $P/last.txt
  grep -A1 "^  build:" .github/workflows/pipe.yml | tail -1 | sed "s/^ *//" > $P/needs.txt
```

```task
id: pipe-one-job-and-its-needs
title: Ask for one job, and account for the rest
goal: |
  `~/lab/ci-fundamentals/onejob` holds the same lab.

  Run only the `unit` job, then write down what that actually ran. Write three files in the lab directory:

  - `status.txt`: the exit status act returned;
  - `jobs.txt`: the sorted contents of the `ran.txt` the run produced;
  - `records.txt`: how many files are left in the lab's `records` directory afterwards.

  Leave the lab's `times` directory alone — the checks read it.
hints:
  - 'The option that runs one job takes the job id, not the job name, and act will not run a job without first running what it needs.'
  - 'Save the exit status with `echo $?` on the line after the command, before anything else overwrites it.'
  - 'The jobs write `ran.txt` in the lab directory, one line per job, in whatever order they finish.'
  - 'Counting files in a directory is `ls … | wc -l`, and the first step of the first job empties that directory at the start of every run.'
checks:
  - name: It passed
    run: 'cd /home/learner/lab/ci-fundamentals/onejob && cat status.txt'
    expect: "0"
  - name: The job, and the one it needs
    run: 'cd /home/learner/lab/ci-fundamentals/onejob && paste -sd, jobs.txt'
    expect: "lint,unit"
  - name: Nothing was recorded
    run: 'cd /home/learner/lab/ci-fundamentals/onejob && cat records.txt'
    expect: "0"
  - name: And the other half of the stage never started
    run: 'cd /home/learner/lab/ci-fundamentals/onejob && ls times | sort | paste -sd,'
    expect: "unit.end,unit.start"
setup: |
  PIPE_DIR=/home/learner/lab/ci-fundamentals/onejob
  @include shared/pipe-start.sh
solution: |
  U=/home/learner/lab/ci-fundamentals/onejob
  cd $U/work
  act push --job unit > $U/run.log 2>&1
  echo $? > $U/status.txt
  sort $U/ran.txt > $U/jobs.txt
  ls $U/records | wc -l > $U/records.txt
```

```task
id: pipe-the-failure-and-the-skip
title: Separate what failed from what never ran
goal: |
  `~/lab/ci-fundamentals/failed` holds the same lab, with one difference: line two of `core.txt` starts with a capital, which one of the checks refuses.

  Run the whole workflow and write down what the run decided. Write three files in the lab directory:

  - `status.txt`: the exit status act returned;
  - `failed.txt`: the job id act names in its closing `Error:` line, and nothing else;
  - `jobs.txt`: the sorted contents of the `ran.txt` the run produced.

  Leave `records/report.txt` where the run put it. Do not change `core.txt`.
hints:
  - 'Redirect the whole run into a file so you can read it afterwards, and keep its exit status on the next line.'
  - 'act closes a failed run with one line that names the job in quotes; `sed` can strip everything before and after the id.'
  - 'A job whose dependency failed does not run, and a job that does not run appends nothing to `ran.txt`.'
  - 'One job runs whatever happened upstream, and the three words it writes are the run''s own verdicts.'
checks:
  - name: A failed run fails the command
    run: 'cd /home/learner/lab/ci-fundamentals/failed && cat status.txt'
    expect: "1"
  - name: And it names the job
    run: 'cd /home/learner/lab/ci-fundamentals/failed && cat failed.txt'
    expect: "style"
  - name: Four jobs ran, and the fifth was not one of them
    run: 'cd /home/learner/lab/ci-fundamentals/failed && paste -sd, jobs.txt'
    expect: "lint,report,style,unit"
  - name: Three outcomes, in three words
    run: 'cd /home/learner/lab/ci-fundamentals/failed && cat records/report.txt'
    expect: "unit=success style=failure build=skipped"
setup: |
  PIPE_CAPITAL=1
  PIPE_DIR=/home/learner/lab/ci-fundamentals/failed
  @include shared/pipe-start.sh
solution: |
  F=/home/learner/lab/ci-fundamentals/failed
  cd $F/work
  act push > $F/run.log 2>&1
  echo $? > $F/status.txt
  grep "^Error: Job" $F/run.log | sed "s/.*Job .//; s/. failed//" > $F/failed.txt
  sort $F/ran.txt > $F/jobs.txt
```

```task
id: pipe-make-the-gate-open
title: Open the gate without touching the workflow
goal: |
  `~/lab/ci-fundamentals/gate` holds the same lab. One job carries a condition that is false, so it never runs.

  First record how quiet that is, then make the condition true without editing the workflow, and record the proof. Write four files in the lab directory:

  - `quiet.txt`: how many lines of an ordinary run's output mention the job that does not run;
  - `reason.txt`: the condition act gives as its reason for skipping that job, exactly as the workflow writes it;
  - `jobs.txt`: the sorted contents of the `ran.txt` produced by the run where every job ran;
  - and leave `records/publish.txt` where that run put it.
hints:
  - 'An ordinary run says nothing at all about a job it skips; one option makes act explain itself.'
  - 'The reason is printed between the last pair of quotes on the line, and act colours the line, so strip the escapes before you cut it up.'
  - 'Read the condition: it compares `github.ref` against a full ref name, and `--verbose` also prints which ref act decided it was on.'
  - 'Give the new branch a commit of its own, so there is only one ref pointing at the commit act resolves.'
checks:
  - name: A skipped job says nothing
    run: 'cd /home/learner/lab/ci-fundamentals/gate && cat quiet.txt'
    expect: "0"
  - name: Unless you ask
    run: 'cd /home/learner/lab/ci-fundamentals/gate && cat reason.txt'
    expect: "github.ref == 'refs/heads/release'"
  - name: All six of them
    run: 'cd /home/learner/lab/ci-fundamentals/gate && paste -sd, jobs.txt'
    expect: "build,lint,publish,report,style,unit"
  - name: And the job wrote down where it shipped from
    run: 'cd /home/learner/lab/ci-fundamentals/gate && cat records/publish.txt'
    expect: "published from refs/heads/release"
setup: |
  PIPE_DIR=/home/learner/lab/ci-fundamentals/gate
  @include shared/pipe-start.sh
solution: |
  G=/home/learner/lab/ci-fundamentals/gate
  cd $G/work
  act push > $G/quiet.log 2>&1
  grep -c publish $G/quiet.log > $G/quiet.txt || true
  act push --verbose 2>/dev/null | grep "Skipping job" | sed "s/\x1b\[[0-9;]*m//g; s/.*due to .//; s/.$//" > $G/reason.txt
  git switch -q -c release
  git commit -q --allow-empty -m "the release branch moves on"
  act push > $G/run.log 2>&1
  sort $G/ran.txt > $G/jobs.txt
```

```quiz
id: pipe-stage-row-order
question: "A workflow has four jobs: `a` with no `needs`, `b` and `c` which both need `a`, and `d` which needs both `b` and `c`. Two listings of it print the `b` and `c` rows in different orders. What does that tell you?"
options:
  - id: a
    text: "Nothing is wrong: `needs` is a partial order, `b` and `c` share a stage, and nothing in the workflow orders them against each other"
    correct: true
  - id: b
    text: "The listing is sorted by the order the jobs appear in the file, so one of the two listings read a stale copy"
  - id: c
    text: "Jobs are listed in the order they finished the previous run, so the orders differ because the timings did"
  - id: d
    text: "A stage can hold only one job, so the two rows sharing a stage number means the graph was built wrongly"
explanation: |
  A stage is not something the file declares; it is computed from `needs`. A job with no dependencies is stage 0, and every other job sits one past the latest stage among its dependencies — so `b` and `c` are both stage 1, and `d`, which waits for the last of them, is stage 2. Within a stage there is no order at all, because nothing in the workflow asked for one, and a listing that invented a stable order would be claiming more than the file says. The practical consequence is to read the stage column rather than the row order: `act --list | awk '$1 == 1 { print $2 }' | sort` asks what is in a stage and gets an answer that does not change between runs.
```

```quiz
id: pipe-failed-versus-skipped
question: "`style` fails. `build` needs `[unit, style]`. `report` needs `[unit, style, build]` and carries `if: always()`. What does `report` read from `needs.build.result`, and what does the runner exit?"
options:
  - id: a
    text: "`skipped`, and a non-zero status, because `build` never ran while `style` is what failed"
    correct: true
  - id: b
    text: "`failure`, and a non-zero status, because a job inherits the result of the dependency that failed"
  - id: c
    text: "`cancelled`, and a non-zero status, because the runner cancels everything downstream of a failure"
  - id: d
    text: "An empty string, and a zero status, because `always()` suppresses the failure it reports on"
explanation: |
  Three words cover every outcome, and they are not interchangeable. `success` and `failure` belong to jobs that ran and reached a verdict; `skipped` belongs to a job that never started, whether because a dependency failed or because its own `if:` was false. `build` is in the third case: no log lines, no entry in whatever the jobs record, no artefact — and `skipped`, not `failure`, when another job asks. The run itself still fails: one failed job makes the whole run non-zero, which is what lets a hook or a script gate on it without reading the log. `always()` only decides whether `report` runs at all; a job whose dependencies did not all succeed is skipped by default, which would silence the one job you most want after a failure.
```

```quiz
id: pipe-shared-file-race
question: "Two jobs in the same stage each append a line to one shared file, and a later job reads the first line of it. The pipeline gives the right answer most of the time and the wrong one occasionally. What fixes it?"
options:
  - id: a
    text: "Declare the order you actually need with `needs`, or give each job its own file — nothing orders two jobs in the same stage"
    correct: true
  - id: b
    text: "Add a short `sleep` to one of the jobs so the other one gets there first"
  - id: c
    text: "Nothing: jobs run one at a time, so the file's order is already the order the jobs are written in"
  - id: d
    text: "Set `--concurrent-jobs 1` in the workflow file, which is where a pipeline's concurrency is declared"
explanation: |
  `needs` is the only thing that orders two jobs, and everything it does not order runs at the same time — by default as many at once as there are CPUs. Two jobs that overlap in time, appending to the same file, produce whichever order won the race that day, which is why a pipeline like this is correct on a quiet morning and wrong on a busy afternoon. A `sleep` makes the race less likely without removing it, and losing races more rarely is worse than losing them loudly. `--concurrent-jobs` is a flag on the local runner for inspecting a pipeline, not a property a workflow can declare, and serialising a pipeline to paper over a missing dependency leaves the real order still undeclared. Either state the dependency or stop sharing the file.
```

```quiz
id: pipe-graph-refused
question: "A runner reports `unable to build dependency graph` for a workflow and starts nothing. Two edits can produce that: a `needs` that forms a cycle, and a `needs` naming a job that does not exist. How do you tell which you have?"
options:
  - id: a
    text: "Run `actionlint`, which names the cycle's path or the missing job, with the line and column; the runner's own message is the same either way"
    correct: true
  - id: b
    text: "Run the workflow with `--verbose`, which prints the resolved graph before refusing it"
  - id: c
    text: "Ask for one job with `--job`, which skips graph building and reports the fault from the job itself"
  - id: d
    text: "There is no difference to find: both messages mean the same fault, a `needs` entry the parser could not resolve"
explanation: |
  A runner needs a directed acyclic graph with every edge resolving to a job. A cycle leaves it with no job it may start first; a missing name leaves an edge pointing at nothing. Either way there is nothing to attempt, and the message is identical except for the file name — which is as much as a runner needs to say. A linter is built to answer the other question: it reports the cycle as a path, such as a job needing a reporting job that needs it back, or says which job needs which non-existent job, with a line, a column and the name of the check so you can look the rule up. `--verbose` adds nothing here, because the refusal happens before any job is set up, and `--job` builds the same graph to find that job's dependencies. Lint the file, then run it.
```
