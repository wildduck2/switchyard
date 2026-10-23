---
id: conditions-cancellation-and-debugging
title: "Conditions, cancellation and debugging"
summary: "Half of what a workflow does is decide what not to do. Every step carries a condition whether or not its author wrote one, a failure stops the steps after it unless they say otherwise, a tolerated failure counts as a success while still reporting itself as a failure, and a job can collect results from jobs that failed or never ran at all. All of that runs locally, and so do the two mechanisms that stop work: an interrupt is a real cancellation here, and a step that outstays `timeout-minutes` is killed on the minute. The one thing the runner ignores completely is `concurrency`, so this lesson ends with a state machine that replays the hosted queueing rules and a table that pins what it should answer."
minutes: 115
objectives:
  - "Name the condition every step carries when its author wrote none, and say which steps run after a failure"
  - "Tell a step's outcome from its conclusion, and say which of the two the conditions read"
  - "Tolerate a failure at step level, and name the one place the local runner disagrees with the hosted one at job level"
  - "Collect results from jobs that failed or were skipped, with `needs` and a condition that always holds"
  - "Interrupt a run and watch the cancelled branch take over from the step that was killed"
  - "Bound a step with `timeout-minutes`, and read the limit back from the duration in the log"
  - "Find a step that did not run with `act --verbose`, which names the condition and what it evaluated to"
  - "Replay the hosted queueing rules for `concurrency` locally, and pin the answers in a table"
sources:
  - title: "Workflow syntax: jobs.<job_id>.steps[*].if"
    url: https://docs.github.com/en/actions/using-workflows/workflow-syntax-for-github-actions#jobsjob_idstepsif
  - title: "Expressions"
    url: https://docs.github.com/en/actions/learn-github-actions/expressions
  - title: "Using concurrency"
    url: https://docs.github.com/en/actions/using-jobs/using-concurrency
resources:
  - title: "Workflow syntax: continue-on-error"
    url: https://docs.github.com/en/actions/using-workflows/workflow-syntax-for-github-actions#jobsjob_idcontinue-on-error
    kind: docs
    note: "The job-level form, whose effect on a run is the one thing in this lesson the local runner gets wrong."
  - title: "Contexts: the steps context"
    url: https://docs.github.com/en/actions/learn-github-actions/contexts#steps-context
    kind: docs
    note: "Where outcome and conclusion come from, and why only steps with an id appear there at all."
  - title: "act usage"
    url: https://nektosact.com/usage/index.html
    kind: docs
    note: "What the verbose flag turns on, and which parts of a workflow the local runner leaves unimplemented."
---

## Every step already has a condition

```console runnable
$ yq ".jobs.a.steps[] | .name + \" :: \" + (.if // \"nothing stated\")" .github/workflows/cond.yml
a step that works :: nothing stated
a step that fails :: nothing stated
no condition at all :: nothing stated
only on success :: success()
only on failure :: failure()
whatever happened :: always()
only when cancelled :: cancelled()
what each step came to :: always()

$ act push -W .github/workflows/cond.yml --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +(⭐|✅|❌|\| )"
[cond/a] ⭐ Run Set up job
[cond/a]   ✅  Success - Set up job
[cond/a] ⭐ Run Main a step that works
[cond/a]   | the first step ran
[cond/a]   ✅  Success - Main a step that works [2.714375ms]
[cond/a] ⭐ Run Main a step that fails
[cond/a]   | about to fail
[cond/a]   ❌  Failure - Main a step that fails [1.146208ms]
[cond/a] ⭐ Run Main only on failure
[cond/a]   | this step runs because something failed
[cond/a]   ✅  Success - Main only on failure [1.21325ms]
[cond/a] ⭐ Run Main whatever happened
[cond/a]   | this step always runs
[cond/a]   ✅  Success - Main whatever happened [1.227333ms]
[cond/a] ⭐ Run Main what each step came to
[cond/a]   | ok was success and counted as success
[cond/a]   | bad was failure and counted as failure
[cond/a]   ✅  Success - Main what each step came to [1.340375ms]
[cond/a] ⭐ Run Complete job
[cond/a]   ✅  Success - Complete job

$ act push -W .github/workflows/cond.yml --pull=false > /dev/null 2>&1; echo "run exit status $?"
run exit status 1

$ act push -W .github/workflows/cond.yml --pull=false --verbose 2>&1 | grep -E "Skipping step"
[cond/a] [DEBUG] Skipping step 'no condition at all' due to ''
[cond/a] [DEBUG] Skipping step 'only on success' due to 'success()'
[cond/a] [DEBUG] Skipping step 'only when cancelled' due to 'cancelled()'
```

`cond.yml` is eight steps and a deliberate failure in the middle. Three steps state no condition at all, four state one, and the listing shows which is which before anything runs.

Then the run, printed at step boundaries so that every step which executed is visible by name. Five of the eight ran. The failing step reports a failure and the job keeps going — but only into the steps whose condition still holds. `only on failure` runs. `whatever happened`, which says `always()`, runs. `what each step came to` runs for the same reason and prints the two values that matter: the step that worked was a success and counted as one, the step that failed was a failure and counted as one.

The three that did not run are the lesson. `only when cancelled` was never going to run in a job nobody interrupted. `only on success` says so explicitly. And `no condition at all` states nothing — which is not the same as running unconditionally. A step with no condition behaves as though it said `success()`: it runs while nothing in the job has failed, and is skipped once something has. That default is why a workflow does not grind on through twenty steps after the build broke, and it is also why a cleanup step at the end of a job does nothing on the days you need it most unless you write a condition on it.

The run's exit status is 1. A tolerated step would change that, and the next block but one is about how.

## The log is silent about what did not happen

```console runnable
$ act push -W extra/steps.yml --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +\| "
[steps/a]   | the flag is off
[steps/a]   | the ref contains main

$ act push -W extra/steps.yml --pull=false --verbose 2>&1 | grep -E "Skipping step"
[steps/a] [DEBUG] Skipping step 'the flag is on' due to 'env.FLAG == 'yes''
[steps/a] [DEBUG] Skipping step 'on a pull request' due to 'startsWith(github.event_name, 'pull')'

$ act push -W extra/jobif.yml --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +\| "
[jobif/always]   | this job has nothing to satisfy

$ act push -W extra/jobif.yml --pull=false --verbose 2>&1 | grep -E "Skipping job" | sort
[jobif/never ] [DEBUG] Skipping job 'never' due to '${{ false }}'
[jobif/onpr  ] [DEBUG] Skipping job 'onpr' due to 'github.event_name == 'pull_request''

$ act push -W extra/jobif.yml --pull=false --verbose 2>&1 | wc -l; act push -W extra/jobif.yml --pull=false 2>&1 | wc -l
193
10
```

Here is the debugging problem this lesson exists for. `extra/steps.yml` has four steps with four conditions; two of them print a line. There is nothing in the log about the other two. Not a warning, not a skipped marker, nothing — the output simply has fewer lines than the file has steps, and if you did not count you would not know.

`--verbose` is the answer, and it answers precisely: it names each skipped step and the condition it was skipped for, with the condition quoted as written. The flag environment variable comparison is false, the event does not start with the word it was asked about. Note the one for the step with no condition of its own in the previous block: the reason is quoted empty, because the author wrote nothing — the default was applied to an empty string rather than to a condition you could read.

Jobs work the same way and are worse, because a whole job going missing is easy to misread as a workflow that finished early. `extra/jobif.yml` has three jobs and only one of them produces any output. Verbose names both skips and both conditions.

The cost is the reason not to leave it on: the same run is nearly two hundred lines of debug output instead of ten. The habit worth having is two runs — the quiet one to see what happened, and a verbose one filtered to the skipping lines when what happened is less than you expected.

## A failure that does not count

```console runnable
$ yq ".jobs.a.steps[0] | [.name, .\"continue-on-error\"]" extra/soft.yml
- a failure nobody minds
- true

$ act push -W extra/soft.yml --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +(⭐|✅|❌|\| )"
[soft/a] ⭐ Run Set up job
[soft/a]   ✅  Success - Set up job
[soft/a] ⭐ Run Main a failure nobody minds
[soft/a]   | this failure is tolerated
[soft/a]   ❌  Failure - Main a failure nobody minds [1.647584ms]
[soft/a] ⭐ Run Main what the job makes of it
[soft/a]   | the job carried on
[soft/a]   | it was failure and counted as success
[soft/a]   ✅  Success - Main what the job makes of it [1.038833ms]
[soft/a] ⭐ Run Complete job
[soft/a]   ✅  Success - Complete job

$ act push -W extra/soft.yml --pull=false > /dev/null 2>&1; echo "run exit status $?"
run exit status 0

$ act push -W extra/jobsoft.yml --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +(⭐|✅|❌|\| )"
[jobsoft/soft] ⭐ Run Set up job
[jobsoft/soft]   ✅  Success - Set up job
[jobsoft/soft] ⭐ Run Main a job that fails on purpose
[jobsoft/soft]   ❌  Failure - Main a job that fails on purpose [1.778125ms]
[jobsoft/soft] ⭐ Run Complete job
[jobsoft/soft]   ✅  Success - Complete job

$ act push -W extra/jobsoft.yml --pull=false > /dev/null 2>&1; echo "run exit status $?"
run exit status 1
```

`continue-on-error: true` on a step says that its failure is not the job's failure. `extra/soft.yml` has one, and the run shows exactly what that means: the step still fails, with its red marker and its own message, and the job carries on into the next step.

The values are the interesting part. The tolerated step was a `failure` and counted as a `success` — the first is its outcome, what actually happened, and the second its conclusion, what the run made of it. Conditions read conclusions, which is why the `failure()` step at the end of that job never runs: nothing in the job concluded in a failure. And the run's exit status is 0, so a pipeline gate that only looks at the status will call this green. That combination — a red step inside a green run — is correct and surprising, and a reviewer who sees it should be sure the tolerance was intended rather than copied.

The job-level form of the same field is the one thing in this lesson the local runner gets wrong. `extra/jobsoft.yml` marks a whole job as tolerated, and locally the job fails, the run fails with it, and the job behind it never runs. The hosted service treats that field as a statement that this job's failure must not fail the workflow run; the local runner does not implement it. So the shape to avoid in a fixture is a job-level tolerance you intend to rely on, because the two runners will not agree about the run you just went green on — and the lesson's last two blocks are the pattern for anything in that category.

## Collecting results from jobs that did not run

```console runnable
$ yq ".jobs | to_entries | .[] | .key + \" needs \" + ((.value.needs // \"nothing\") | tostring) + \" when \" + (.value.if // \"nothing stated\")" .github/workflows/chain.yml
build needs nothing when nothing stated
deploy needs build when nothing stated
report needs [build, deploy] when always()

$ act push -W .github/workflows/chain.yml --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +\| "
[chain/build]   | building
[chain/report]   | build came to failure
[chain/report]   | deploy came to skipped

$ act push -W .github/workflows/chain.yml --pull=false > /dev/null 2>&1; echo "run exit status $?"
run exit status 1
```

`chain.yml` is the shape every pipeline grows: build, then deploy if the build worked, then a job that reports whatever happened. The listing shows the three jobs with what each needs and what each says about when it should run.

The build fails. The deploy is skipped and says nothing about it, which by now should be unsurprising. The report job runs anyway, because it says `always()`, and prints what each of its dependencies came to: the build came to `failure` and the deploy came to `skipped`. Those are two of the four values a job result can take, the others being `success` and `cancelled`, and a reporting job that treats anything other than `success` as a failure will tell you the deploy broke when in truth it never started.

Two details are worth keeping. A job that needs another and states no condition inherits the strict default — the dependency must have succeeded — so `always()` on the reporting job is not decoration, it is the only reason it runs at all. And the run still exits 1: a reporting job that succeeds does not rescue the run, which is what you want from a gate in [[ci-fundamentals]] and the reason this pattern is safe to adopt.

## Interrupting a run on purpose

```console runnable
$ sh ../tools/inflight.sh extra/long.yml "the long step has started"
the job is in flight

$ sh ../tools/cancel.sh
the run has been interrupted

$ grep -E "^\[[^]]+\] +(⭐|✅|❌|🏁|\| )|cancell|Reevaluate" ../run.log
[long/a] ⭐ Run Set up job
[long/a]   ✅  Success - Set up job
[long/a] ⭐ Run Main a step with time to be interrupted
[long/a]   | the long step has started
[long/a] Reevaluate condition  due to cancellation
[long/a]   ❌  Failure - Main a step with time to be interrupted [954.682334ms]
[long/a] this step has been cancelled: signal: killed
[long/a] ⭐ Run Main only when cancelled
[long/a]   | the cancelled branch ran
[long/a]   ✅  Success - Main only when cancelled [3.508625ms]
[long/a] ⭐ Run Main whatever happened
[long/a]   | the always branch ran
[long/a]   ✅  Success - Main whatever happened [2.53075ms]
[long/a] ⭐ Run Complete job
[long/a]   ✅  Success - Complete job
[long/a] 🏁  Job failed

$ sh ../tools/sweep.sh
act containers left: 0
```

Cancellation sounds like something only the hosted service can do, and it is not. The lesson starts the long workflow in the background, waits for the line that says the step is under way, and then sends it an interrupt — the same signal a terminal sends.

The runner handles it as a cancellation rather than a crash. It says it is reevaluating the conditions because of the cancellation, the running step fails after about a second of its sixty-second sleep with the message that it has been cancelled by a signal, and then the two steps that are still eligible run: the one that says `cancelled()`, which has had nothing to do in any other run in this lesson, and the one that says `always()`. That is the mechanism you need in order to trust a cleanup step on a cancelled run, and it is testable here.

Afterwards the sweep finds nothing to remove: an interrupt leaves the runner enough time to take its own containers down. The thing that does not clean up is the kill that allows no handler, which the previous lesson demonstrated — so when you want to test what a cancellation does, interrupt; when you want to test what wreckage looks like, kill.

## A step that outstays its limit

```console runnable
$ yq ".jobs.a.steps[0] | [.name, .\"timeout-minutes\"]" extra/slow.yml
- a step that outstays its limit
- 1

$ s=$SECONDS; act push -W extra/slow.yml --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +(⭐|✅|❌|\| )"; echo "seconds taken $(( SECONDS - s ))"
[slow/a] ⭐ Run Set up job
[slow/a]   ✅  Success - Set up job
[slow/a] ⭐ Run Main a step that outstays its limit
[slow/a]   | sleeping past the limit
[slow/a]   ❌  Failure - Main a step that outstays its limit [1m0.006664569s]
[slow/a] ⭐ Run Main whatever happened
[slow/a]   | the always branch ran
[slow/a]   ✅  Success - Main whatever happened [7.475459ms]
[slow/a] ⭐ Run Complete job
[slow/a]   ✅  Success - Complete job
seconds taken 60
```

`timeout-minutes` on a step is a limit the runner enforces, and the local runner enforces it too. `extra/slow.yml` gives a step one minute and a seventy-five second sleep, and the step is killed on the minute: the duration in the log reads a minute and a few thousandths of a second, the step is marked as a failure, and the step that says `always()` runs after it. The wall clock agrees — sixty seconds for the whole run.

The granularity is the catch. The field is minutes, and the smallest useful value is 1, so a timeout is a long way from a tight bound and is the wrong tool for asserting that something is fast. What it is for is the hung job: a test that waits on a port that will never open, a deploy waiting on a lock, a step that reads from a terminal nobody is typing at. Without a limit those jobs sit there until the platform's own ceiling ends them, which on the hosted service is hours. With one, the pipeline fails in a minute and the cleanup steps run.

A job-level `timeout-minutes` exists as well and bounds the whole job; the same reasoning applies, with a number that has to accommodate the slowest honest run. Setting it from the fastest one produces a pipeline that fails on a busy morning, which teaches everyone to re-run it until it passes — and a flake nobody trusts is worse than no limit at all.

## A condition the runner refuses and the linter explains

```console runnable
$ actionlint extra/badif.yml 2>&1 | grep -c "^extra"
3

$ actionlint extra/badif.yml 2>&1 | grep '^extra' | sed -n '1p' | cut -c1-108
extra/badif.yml:4:14: property "nosuchthing" is not defined in object type {action: string; action_path: str

$ actionlint extra/badif.yml 2>&1 | grep '^extra' | sed -n '2p'
extra/badif.yml:10:17: undefined function "sucess". available functions are "always", "cancelled", "case", "contains", "endswith", "failure", "format", "fromjson", "hashfiles", "join", "startswith", "success", "tojson" [expression]

$ actionlint extra/badif.yml 2>&1 | grep '^extra' | sed -n '3p'
extra/badif.yml:12:25: property "nosuchstep" is not defined in object type {} [expression]

$ act push -W extra/badif.yml --pull=false 2>&1 | grep -E "not valid" | head -1
Error: workflow is not valid. 'badif.yml': Line: 8 Column 5: Failed to match job-factory: Line: 10 Column 9: Failed to match run-step: Line: 10 Column 13: Unknown Function Call sucess
```

Conditions are expressions, and expressions have names in them that can be wrong. `extra/badif.yml` gets three of them wrong at once, and the linter reports all three.

The first is in the concurrency group: a property that does not exist on the `github` context. The error is the longest in this course and the lesson truncates it, because its body is the entire type of that context, every property it has with every type — which is unreadable as an error message and genuinely useful as a reference.

The second is a misspelled function, and the error lists all thirteen functions that exist. Worth reading once: the comparison helpers, the three status functions and the one nobody remembers, `cancelled()`, plus the conversion pair for JSON and the hashing function used for cache keys.

The third is a reference to a step id that no step has. Note the detail in the message — the steps context is reported as having no properties at all, because no step in that job declared an id, and a step without an id never appears in that context. A condition reading a step that forgot its id is a condition that silently reads nothing.

The runner, by contrast, refuses the whole file. Its error names the unknown function call and then unwinds through every rule it tried to match, which is a parser's answer rather than a reviewer's. The lesson prints the first line of it and stops. The division of labour is the one this module has settled into: run what runs, and lint what cannot be.

## The one thing the runner ignores completely

```console runnable
$ yq ".concurrency" .github/workflows/ci.yml .github/workflows/deploy.yml
group: ${{ github.workflow }}-${{ github.ref }}
cancel-in-progress: true
---
group: deploy-${{ github.ref }}
cancel-in-progress: false

$ act push -W .github/workflows/ci.yml --pull=false 2>/dev/null | grep -E "^\[[^]]+\] +\| "
[ci/test]   | superseded by the next push, on the real thing

$ act push -W .github/workflows/ci.yml --pull=false --verbose 2>&1 | grep -i concurrency | sed -E "s/^time=.[^\"]+. //"
level=debug msg="PlanExecutor concurrency: 4"

$ actionlint .github/workflows/ci.yml .github/workflows/deploy.yml; echo "linter exit status $?"
linter exit status 0
```

Two workflows here declare `concurrency`, and they declare the two shapes worth knowing. The integration workflow groups by workflow and ref with cancellation in progress, which says that an older run of the same branch is wasted work the moment a newer push arrives. The deployment workflow groups by a fixed name and a ref with cancellation off, which says that deployments queue and are never interrupted halfway.

Run either one locally and nothing about that is honoured. The job runs, the output is one line, and there is no second run to be queued behind or cancelled by because there is no service keeping a list. Searching a verbose run for the word finds exactly one line, and it is about the runner's own job parallelism rather than anything in the file. The linter is content as well: both blocks are valid, and validity is all it was asked about.

So `concurrency` is the clearest case in this course of a rule that cannot be tested where it is written. It is also the one whose failure is expensive — two deployments at once, or a cancelled release that left half its work done — which makes writing it down and reasoning about it the whole of the available defence.

## A state machine instead of a second machine

```console runnable
$ cat ../scenarios/burst.txt
# Three pushes to the same branch in quick succession, then the last one
# is allowed to finish. Runs are numbered in the order they arrive.
push main
push main
push main
finish 3

$ python3 ../tools/conc.py .github/workflows/ci.yml ../scenarios/burst.txt
run 1 starts on group ci-refs/heads/main
run 2 cancels run 1 on group ci-refs/heads/main
run 2 starts on group ci-refs/heads/main
run 3 cancels run 2 on group ci-refs/heads/main
run 3 starts on group ci-refs/heads/main
run 3 finishes on group ci-refs/heads/main
started 3 finished 1 waiting 0
cancelled: 2

$ python3 ../tools/conc.py .github/workflows/deploy.yml ../scenarios/burst.txt
run 1 starts on group deploy-refs/heads/main
run 2 waits behind run 1 on group deploy-refs/heads/main
run 3 takes the place of waiting run 2, which is cancelled
run 3 waits behind run 1 on group deploy-refs/heads/main
run 3 is not the one in progress, so nothing happens
started 1 finished 0 waiting 1
cancelled: 1

$ python3 ../tools/conc.py .github/workflows/deploy.yml ../scenarios/queue.txt
run 1 starts on group deploy-refs/heads/main
run 2 waits behind run 1 on group deploy-refs/heads/main
run 3 takes the place of waiting run 2, which is cancelled
run 3 waits behind run 1 on group deploy-refs/heads/main
run 1 finishes on group deploy-refs/heads/main
waiting run 3 starts on group deploy-refs/heads/main
run 3 finishes on group deploy-refs/heads/main
started 2 finished 2 waiting 0
cancelled: 1

$ python3 ../tools/conc.py .github/workflows/ci.yml ../scenarios/branches.txt
run 1 starts on group ci-refs/heads/main
run 2 starts on group ci-refs/heads/release
run 3 starts on group ci-refs/heads/topic
run 1 finishes on group ci-refs/heads/main
run 2 finishes on group ci-refs/heads/release
run 3 finishes on group ci-refs/heads/topic
started 3 finished 3 waiting 0
cancelled: 0
```

`tools/conc.py` is that defence. It reads a workflow's group template and its cancellation setting, replays a scenario of pushes and finishes, and prints what the hosted service would have done. The rules it implements are the documented ones and there are only three: one run per group at a time, a new run with cancellation in progress cancels the one in progress, and without it the new run waits while any run that was already waiting in that group is cancelled, because only the newest pending run is kept.

The scenario is three pushes to one branch. Under the integration workflow each push cancels the one before it: two runs cancelled, one finished, which is the behaviour you want for tests and the reason a busy branch does not accumulate a queue of stale runs. Under the deployment workflow the same three pushes produce something quite different — the first run keeps going, the second waits, the third takes the waiting one's place and the second is cancelled. One cancellation, and a run still waiting at the end.

That middle case is the one people get wrong. Turning cancellation off does not mean nothing is cancelled; it means the run in progress is protected and the queue is not. The second scenario shows what happens when the first run finishes: the waiting run starts. And the third shows the group template doing its real job — three pushes to three branches share nothing, so all three run at once. A group that leaves the ref out would have serialised them, which is sometimes what you want for a deployment and never what you want for tests.

## Pinning what cannot be run

```console runnable
$ cat ../tools/cases.txt
.github/workflows/ci.yml burst.txt 2
.github/workflows/ci.yml queue.txt 2
.github/workflows/ci.yml branches.txt 0
.github/workflows/deploy.yml burst.txt 1
.github/workflows/deploy.yml queue.txt 1
.github/workflows/deploy.yml branches.txt 0

$ sh ../tools/contract.sh; echo "suite exit status $?"
6 of 6 as the table says
suite exit status 0

$ yq -i '.concurrency."cancel-in-progress" = true' .github/workflows/deploy.yml

$ sh ../tools/contract.sh; echo "suite exit status $?"
disagrees: .github/workflows/deploy.yml on burst.txt wanted 1 got 2
disagrees: .github/workflows/deploy.yml on queue.txt wanted 1 got 2
4 of 6 as the table says
suite exit status 1

$ git checkout -- .github/workflows/deploy.yml

$ sh ../tools/contract.sh
6 of 6 as the table says
```

The table is the same device this module has used for three lessons, with one more column: a workflow, a scenario, and the number of runs the hosted service would have cancelled. Six lines, two workflows, three scenarios, and the suite agrees with all six.

Then the change that matters. Turning cancellation on for the deployment workflow is a one-word edit, it is valid, no linter objects, and it cannot be caught by running anything. The suite catches it twice over: both scenarios where the deployment queued now cancel a run that used to be protected, each is named with what was wanted and what was got, and the exit status is 1. Restoring the file restores the agreement.

That is this module's whole method, in its last lesson. Run everything that can be run — events, matrices, services, conditions, cancellation, timeouts. Lint everything that is a question about the file. And for the few rules that are neither, write down what the hosted service should do, build the smallest thing that answers the same question locally, and pin it with a table that fails when somebody changes their mind without saying so.

[[testing-in-pipelines]] takes this from habit to requirement: the record of a local run becomes something a push has to produce before a shared branch will accept it, with the integration services of the previous lesson doing real work behind it. [[delivery]] is where the conditions in this lesson decide whether something is published, and where a cancelled run that left half its work done stops being an exercise.
```task
id: conditions-after-a-failure
title: Write the five steps a failure sorts out
goal: |
  `~/lab/github-actions/conditioning` holds the lab: a clone `work` with workflows under `.github/workflows` and `extra`, scenarios in `../scenarios` and the tools in `../tools`.

  Write `extra/mine.yml`, triggered by `push`, with one job `a` on `ubuntu-latest` and five steps in this order:

  - a named step with the id `first` that prints something and succeeds;
  - a named step with the id `second` that prints something and then exits with status 2;
  - a named step with no condition of its own;
  - a named step that runs only when something has failed, printing a line of your choosing;
  - a named step that runs whatever happened, printing the outcome of `second` and what it counted as, in that order, in one line.

  Run it, keeping the whole run in a log, and run it again with the flag that reports what was skipped.

  Write four files in the lab directory:

  - `skipped.txt`: how many steps the verbose run reports as skipped;
  - `pair.txt`: the outcome of `second` and what it counted as, separated by one space;
  - `status.txt`: the exit status of the run;
  - `onfail.txt`: how many lines of output the failure-only step produced.
hints:
  - 'A step with no condition is not a step that always runs; the default is the same as the function for an unbroken job.'
  - 'The two values live in the steps context under the id you gave the step.'
  - 'The verbose flag is the only thing that reports a skipped step, one line each.'
  - 'Count output lines rather than script lines: a step without a name has its script printed in the log as well.'
checks:
  - name: One step was skipped, and it is the one that stated nothing
    run: 'cd /home/learner/lab/github-actions/conditioning && cat skipped.txt'
    expect: "1"
  - name: The failing step was a failure and counted as one
    run: 'cd /home/learner/lab/github-actions/conditioning && cat pair.txt'
    expect: "failure failure"
  - name: So the run failed
    run: 'cd /home/learner/lab/github-actions/conditioning && cat status.txt'
    expect: "1"
  - name: And the failure-only step had its turn
    run: 'cd /home/learner/lab/github-actions/conditioning && cat onfail.txt'
    expect: "1"
setup: |
  DECIDE_DIR=/home/learner/lab/github-actions/conditioning
  @include shared/decide-start.sh
solution: |
  D=/home/learner/lab/github-actions/conditioning
  cd $D/work
  cat > extra/mine.yml <<'YEOF'
  name: mine
  on: push
  jobs:
    a:
      runs-on: ubuntu-latest
      steps:
        - id: first
          name: the step that works
          run: echo "the first step ran"
        - id: second
          name: the step that fails
          run: |
            echo "about to fail"
            exit 2
        - name: no condition at all
          run: echo "this line never appears"
        - if: failure()
          name: only on failure
          run: echo "something failed, so this ran"
        - if: always()
          name: whatever happened
          run: echo "second was ${{ steps.second.outcome }} ${{ steps.second.conclusion }}"
  YEOF
  act push -W extra/mine.yml --pull=false > $D/mine.log 2>&1
  echo $? > $D/status.txt
  act push -W extra/mine.yml --pull=false --verbose 2>&1 | grep -c "Skipping step" > $D/skipped.txt
  grep -E "^\[[^]]+\] +\| second was " $D/mine.log | sed -n 's/.*second was //p' > $D/pair.txt
  grep -cE "^\[[^]]+\] +\| something failed, so this ran" $D/mine.log > $D/onfail.txt
```
```task
id: conditions-trace-a-silent-skip
title: Find out why two steps produced nothing
goal: |
  `~/lab/github-actions/tracing` holds the same lab, including `extra/steps.yml`, a workflow with four steps whose quiet run prints fewer lines than it has steps.

  Without editing that workflow, find out what happened to the steps that produced nothing. Run it quietly first, then run it with the flag that reports skipped steps, and read the conditions it quotes.

  Write four files in the lab directory:

  - `quiet.txt`: how many lines of step output the quiet run produced;
  - `skips.txt`: how many steps the verbose run reports as skipped;
  - `first.txt`: the condition the verbose run quotes for the step named `the flag is on`, exactly as it appears between the quotation marks at the end of that line;
  - `flag.txt`: the value the workflow sets for the environment variable that condition reads.
hints:
  - 'Step output lines all carry the same prefix, which is what distinguishes them from the runner`s own lines.'
  - 'Each skipped step gets one line, naming the step and then the condition after the words due to.'
  - 'The condition is the text between the last pair of quotation marks on that line, and it contains quotation marks of its own.'
  - 'The value is in the workflow`s own env block, which yq will read without running anything.'
checks:
  - name: Two of the four steps printed anything
    run: 'cd /home/learner/lab/github-actions/tracing && cat quiet.txt'
    expect: "2"
  - name: And the verbose run accounts for the other two
    run: 'cd /home/learner/lab/github-actions/tracing && cat skips.txt'
    expect: "2"
  - name: Naming the condition that was not satisfied
    run: 'cd /home/learner/lab/github-actions/tracing && cat first.txt'
    expect: "env.FLAG == 'yes'"
  - name: Which the workflow itself answers
    run: 'cd /home/learner/lab/github-actions/tracing && cat flag.txt'
    expect: "no"
setup: |
  DECIDE_DIR=/home/learner/lab/github-actions/tracing
  @include shared/decide-start.sh
solution: |
  D=/home/learner/lab/github-actions/tracing
  cd $D/work
  act push -W extra/steps.yml --pull=false 2>/dev/null | grep -cE "^\[[^]]+\] +\| " > $D/quiet.txt
  act push -W extra/steps.yml --pull=false --verbose 2>&1 | grep "Skipping step" > $D/skips.log
  grep -c "Skipping step" $D/skips.log > $D/skips.txt
  grep "the flag is on" $D/skips.log | sed -E "s/.*due to '(.*)'\$/\1/" > $D/first.txt
  yq ".env.FLAG" extra/steps.yml > $D/flag.txt
```
```task
id: conditions-cancel-a-run
title: Interrupt a run and read what took over
goal: |
  `~/lab/github-actions/stopping` holds the same lab, including `extra/long.yml`, whose first step sleeps for a minute, and the helpers `tools/inflight.sh`, `tools/cancel.sh` and `tools/sweep.sh`.

  Start that workflow in the background with the first helper, waiting for the line that says the long step has started rather than guessing at a sleep. Interrupt it with the second helper. Then read `../run.log` for what the run did about it, and sweep up afterwards.

  Write four files in the lab directory:

  - `cancelled.txt`: how many lines of output came from the step that runs only when a run is cancelled;
  - `always.txt`: how many lines of output came from the step that runs whatever happened;
  - `killed.txt`: the last word of the line in which the runner says what became of the long step;
  - `left.txt`: the number of the runner's containers the sweep reports as left over.
hints:
  - 'The helpers take the workflow and the line to wait for; the log they write is one directory above the clone.'
  - 'An interrupt is a cancellation to the runner, which is why one of those two steps has anything to say.'
  - 'The line about the long step ends with the name of the signal that stopped it.'
  - 'The sweep prints its own count at the end, which is the number this task wants.'
checks:
  - name: The cancelled branch ran
    run: 'cd /home/learner/lab/github-actions/stopping && cat cancelled.txt'
    expect: "1"
  - name: And so did the unconditional one
    run: 'cd /home/learner/lab/github-actions/stopping && cat always.txt'
    expect: "1"
  - name: The long step was stopped by a signal
    run: 'cd /home/learner/lab/github-actions/stopping && cat killed.txt'
    expect: "killed"
  - name: An interrupted run still cleans up after itself
    run: 'cd /home/learner/lab/github-actions/stopping && cat left.txt'
    expect: "0"
setup: |
  DECIDE_DIR=/home/learner/lab/github-actions/stopping
  @include shared/decide-start.sh
solution: |
  D=/home/learner/lab/github-actions/stopping
  cd $D/work
  sh ../tools/inflight.sh extra/long.yml "the long step has started" > /dev/null
  sh ../tools/cancel.sh > /dev/null
  grep -cE "^\[[^]]+\] +\| the cancelled branch ran" ../run.log > $D/cancelled.txt
  grep -cE "^\[[^]]+\] +\| the always branch ran" ../run.log > $D/always.txt
  grep "has been cancelled" ../run.log | awk '{print $NF}' > $D/killed.txt
  sh ../tools/sweep.sh | sed -n 's/^act containers left: //p' > $D/left.txt
```
```task
id: conditions-simulate-the-queue
title: Write a scenario the hosted service would answer two ways
goal: |
  `~/lab/github-actions/queueing` holds the same lab, with the two workflows that declare concurrency, the scenarios in `../scenarios`, the simulator in `../tools/conc.py` and the table in `../tools/cases.txt`.

  Write `../scenarios/mine.txt`: two pushes to `main`, then one push to `dev`, then the first run finishing. Replay it against both workflows and keep what each says.

  Then add a line per workflow to the table with the number of cancellations you saw, and run the suite.

  Write four files in the lab directory:

  - `ci.txt`: how many runs the integration workflow would have cancelled;
  - `deploy.txt`: how many runs the deployment workflow would have cancelled;
  - `summary.txt`: the counting line from the deployment replay, the one that ends with how many runs are still waiting;
  - `suite.txt`: the suite's summary line once both of your cases are in the table.
hints:
  - 'A scenario line is the word push and a branch, or the word finish and a run number; runs are numbered in the order they arrive.'
  - 'The simulator takes the workflow and then the scenario file, in that order.'
  - 'The cancellation count is the last line of each replay, and the counting line is the one before it.'
  - 'A table line is a workflow path relative to the clone, a scenario file name without its directory, and a number.'
checks:
  - name: Cancelling in progress cancels the superseded run
    run: 'cd /home/learner/lab/github-actions/queueing && cat ci.txt'
    expect: "1"
  - name: Queueing instead cancels nothing here
    run: 'cd /home/learner/lab/github-actions/queueing && cat deploy.txt'
    expect: "0"
  - name: And the waiting run got its turn when the first finished
    run: 'cd /home/learner/lab/github-actions/queueing && cat summary.txt'
    expect: "started 3 finished 1 waiting 0"
  - name: The table counts both of your cases
    run: 'cd /home/learner/lab/github-actions/queueing && cat suite.txt'
    expect: "8 of 8 as the table says"
setup: |
  DECIDE_DIR=/home/learner/lab/github-actions/queueing
  @include shared/decide-start.sh
solution: |
  D=/home/learner/lab/github-actions/queueing
  cd $D/work
  cat > ../scenarios/mine.txt <<'EOF'
  push main
  push main
  push dev
  finish 1
  EOF
  python3 ../tools/conc.py .github/workflows/ci.yml ../scenarios/mine.txt > $D/ci.log
  python3 ../tools/conc.py .github/workflows/deploy.yml ../scenarios/mine.txt > $D/deploy.log
  sed -n 's/^cancelled: //p' $D/ci.log > $D/ci.txt
  sed -n 's/^cancelled: //p' $D/deploy.log > $D/deploy.txt
  grep '^started ' $D/deploy.log > $D/summary.txt
  echo ".github/workflows/ci.yml mine.txt $(cat $D/ci.txt)" >> ../tools/cases.txt
  echo ".github/workflows/deploy.yml mine.txt $(cat $D/deploy.txt)" >> ../tools/cases.txt
  sh ../tools/contract.sh | tail -1 > $D/suite.txt
```
```quiz
id: conditions-implicit-success
question: "A job's second step fails. Its third step has no `if` at all, and it produces nothing. Why?"
options:
  - id: a
    text: "A step with no condition carries the same condition as `success()`, and the job was no longer unbroken"
    correct: true
  - id: b
    text: "Every step after a failure is skipped, whatever its condition says"
  - id: c
    text: "A step with no condition is skipped whenever any step in the job has a condition"
  - id: d
    text: "The step was not skipped; its output went to the failed step's section of the log"
explanation: |
  Writing nothing is writing `success()`. That is the default every step is given, and it is the reason the ordinary case works at all: the steps after a broken one stop by themselves, with nothing stated anywhere. The log shows the default and the explicit form behaving identically — the step that says `success()` and the step that says nothing both produce no output once a step has failed — and the verbose run quotes the condition it tested for each, an empty string for the one that stated nothing. Answer **b** is what the run looks like until you add a step that says otherwise: the same run has a `failure()` step and two `always()` steps after the failure, and all three run. The default is a condition like any other, not a rule about position.
```
```quiz
id: conditions-outcome-and-conclusion
question: "A step whose script exits non-zero carries `continue-on-error: true`. A later step prints the two values the steps context keeps for it, and the job also has a `failure()` step. What happens?"
options:
  - id: a
    text: "The outcome is a failure, what it counted as is a success, the `failure()` step never runs, and the run exits zero"
    correct: true
  - id: b
    text: "Both values are a success, because the setting rewrites what happened as well as what it counted for"
  - id: c
    text: "Both values are a failure, and only the run's exit status is changed"
  - id: d
    text: "The outcome is a failure, what it counted as is a success, and the `failure()` step runs because something did fail"
explanation: |
  Two values, two questions. The outcome is what the step's script did, and that stays a failure forever — it is how a report can say a step failed even though nobody minded. What it counted as is what the job was told, and the setting makes that a success. Everything downstream reads the second value: the job stays unbroken, so the steps with no condition keep running, `failure()` is never satisfied, and the run exits zero. Answer **b** loses the only thing worth keeping, because a setting that erased the outcome would make a tolerated failure indistinguishable from a step that worked. Answer **d** is the mistake to watch for in a real pipeline: a tolerated failure cannot trigger a failure handler, so a step that is meant to collect diagnostics has to be reached some other way, usually with `always()` and a test on the outcome itself.
```
```quiz
id: conditions-results-of-jobs-that-did-not-run
question: "A workflow has `build`, then `deploy` with `needs: build`, then `report` with `needs: [build, deploy]` and `if: always()`. The build fails. What does the report see, and what does the run exit with?"
options:
  - id: a
    text: "The build's result is a failure and the deployment's is skipped; the report runs, and the run still exits non-zero"
    correct: true
  - id: b
    text: "Both results are failures, since a job that never ran cannot be said to have succeeded"
  - id: c
    text: "The report is skipped too, because one of the jobs it needs never produced a result"
  - id: d
    text: "The report runs and the run exits zero, because the last job in the graph finished cleanly"
explanation: |
  A result is one of four words, and skipped is one of them. The deployment was never attempted, so its result is skipped rather than a failure, and distinguishing the two is the whole reason a reporting job is worth writing: one says the step ran and was wrong, the other says the graph stopped before it got there. The condition on the report is what lets it run at all — without it the report inherits the default and is skipped along with everything else behind a failure. What the report cannot do is change the verdict: a run's status comes from its jobs, the build failed, and the run exits non-zero however cleanly the report finishes. Answer **d** is the one that costs money in practice, because a reporting job that appears green at the end of the list invites the belief that the run passed.
```
```quiz
id: conditions-concurrency-is-not-local
question: "A workflow declares `concurrency` with a group and `cancel-in-progress: true`. It is run locally, twice, and both runs finish. What should be concluded?"
options:
  - id: a
    text: "Nothing: the local runner has no notion of a group, so the setting was never tested"
    correct: true
  - id: b
    text: "The setting is wrong, since the first run was not cancelled"
  - id: c
    text: "The setting works, since both runs completed without an error"
  - id: d
    text: "The setting applies only to runs started by an event, which a local run is not"
explanation: |
  Concurrency is bookkeeping the service does before a run starts, and a local runner starts whatever it is handed. Searching a verbose run for the word finds exactly one line, and it is the runner reporting how many jobs it will work on at once — a different meaning of the same word, and a trap if you are grepping for reassurance. The linter accepts the block without checking it, because the syntax is all there is to check. So this is the one part of a workflow where a green local run says nothing at all, and the honest substitute is to write the rules down and test the writing: a state machine that replays pushes and finishes against the group template, plus a table of scenarios and the number of cancellations each should produce. Then changing `cancel-in-progress` is a visible change — the table disagrees, by name and by count — instead of a line nobody can run.
```
