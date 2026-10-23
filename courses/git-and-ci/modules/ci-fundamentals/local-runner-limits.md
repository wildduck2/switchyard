---
id: local-runner-limits
title: "What local execution cannot prove"
summary: "A green local run is evidence about your steps and almost nothing else. This lesson takes a workflow that uses the four things a service provides and a program on your machine cannot — a clock, trigger filters, a minted token with declared permissions, and the scheduling around a job — and measures each absence with a run: the cron that is never read, the branch filter that never filters, the token nobody issued, the concurrency group that cancels nothing, the environment with no gate, the platform that is silently skipped while the run still exits zero. It ends with the two things that are enforced, the two validators worth running first, and a record of the gap you can keep beside a pipeline."
minutes: 110
objectives:
  - "Read `--dryrun`'s help line literally, and show that it skips container creation rather than step execution"
  - "Show that a dry run against an image executes nothing, while one on the self-hosted platform runs the steps on the machine"
  - "Trigger a `schedule` workflow on demand and prove the cron field is never evaluated, then have actionlint reject it"
  - "Demonstrate that branch and path filters are ignored, and that the event name is the only selection act makes"
  - "Account for the local `GITHUB_TOKEN`, `permissions:`, `concurrency:` and `environment:` as unenforced, and for `timeout-minutes` as enforced"
  - "Produce a record of what the local runner enforces and diff it against a hosted reference shipped with the lab"
sources:
  - title: "Automatic token authentication"
    url: https://docs.github.com/en/actions/security-guides/automatic-token-authentication
  - title: "Using concurrency"
    url: https://docs.github.com/en/actions/using-jobs/using-concurrency
  - title: "act"
    url: https://github.com/nektos/act
resources:
  - title: "actionlint"
    url: https://rhysd.github.io/actionlint/
    kind: tool
    note: "A static checker that reads a workflow the way the service's parser does, including cron fields, expressions and the needs graph."
  - title: "Events that trigger workflows: schedule"
    url: https://docs.github.com/en/actions/using-workflows/events-that-trigger-workflows#schedule
    kind: docs
    note: "The cron syntax, the default-branch rule and the inactivity rule — none of which a local run applies."
  - title: "Using environments for deployment"
    url: https://docs.github.com/en/actions/deployment/targeting-different-environments/using-environments-for-deployment
    kind: docs
    note: "Protection rules, required reviewers and wait timers: the gate a local `environment:` does not have."
---

## What a dry run actually skips

```console runnable
$ act --help | grep -E "^  -n, --dryrun"
  -n, --dryrun                                            disable container creation, validates only workflow correctness

$ rm -f /var/tmp/limits-marker.txt

$ act push -W extra/writer.yml --dryrun > ../local/dry.log 2>&1; echo "exit status $?"
exit status 0

$ grep -E "DRYRUN.*(Set up job|Complete job|Job succeeded)" ../local/dry.log
*DRYRUN* [writer/writer] ⭐ Run Set up job
*DRYRUN* [writer/writer]   ✅  Success - Set up job
*DRYRUN* [writer/writer] ⭐ Run Complete job
*DRYRUN* [writer/writer]   ✅  Success - Complete job
*DRYRUN* [writer/writer] 🏁  Job succeeded

$ grep -E "^.writer.*\| " ../local/dry.log
[writer/writer]   | hostname is node1
[writer/writer]   | workspace is /home/learner/.cache/act/6de069234c1aeab6/hostexecutor
[writer/writer]   | wrote the marker

$ test -f /var/tmp/limits-marker.txt && echo "the marker is there"
the marker is there
```

Start with the flag everyone reaches for first, and read its help line a word at a time: **disable container creation, validates only workflow correctness**. It says container creation. It says nothing whatsoever about your steps.

In this lab act's default platform is `-self-hosted` — the mapping in `~/.actrc` that the runners lesson unpicked — which means jobs run directly on the machine rather than in a container. So when `--dryrun` disables container creation it disables nothing, and what happens next is in the output. Three lines carry the `*DRYRUN*` prefix: `Set up job`, `Complete job`, `Job succeeded`. Those are the job-level motions act did not perform. Three more lines carry no prefix at all, and they are the step's own output: `hostname is node1`, a workspace path, and `wrote the marker`.

The step ran. On this machine, as this user. The file it wrote to an absolute path is there afterwards — `test -f` confirms it — because nothing stood between the `date` command and the filesystem.

Two things follow, and both matter more than the flag does. The first is that `--dryrun` is not a safety net: a step that drops a table, pushes a tag, deletes a branch or sends an email will do it, and the word *dryrun* in your scrollback will not have stopped it. The second is about where the work landed. `GITHUB_WORKSPACE` is not the repository; it is `~/.cache/act/<hash>/hostexecutor`, a copy act made for the run. So a step that writes into the workspace leaves nothing in your working tree, while a step that writes to an absolute path writes exactly where it says. A local run on this platform is **less** isolated than a hosted one, not more: the sandbox you are used to is the container, and without one you are running CI scripts on your own machine with your own permissions.

## The same flag, with an image

```console runnable
$ rm -f /var/tmp/limits-marker.txt

$ act push -W extra/writer.yml --dryrun -P ubuntu-latest=ubuntu:24.04 --pull=false > ../local/dry2.log 2>&1; echo "exit status $?"
exit status 0

$ grep -E "DRYRUN.*(Start image|docker create|Main|Job succeeded)" ../local/dry2.log
*DRYRUN* [writer/writer] 🚀  Start image=ubuntu:24.04
*DRYRUN* [writer/writer]   🐳  docker create image=ubuntu:24.04 platform= entrypoint=["tail" "-f" "/dev/null"] cmd=[] network="host"
*DRYRUN* [writer/writer] ⭐ Run Main echo "hostname is $(hostname)"
*DRYRUN* [writer/writer]   ✅  Success - Main echo "hostname is $(hostname)"
*DRYRUN* [writer/writer] 🏁  Job succeeded

$ grep -cE "^.writer.*\| " ../local/dry2.log
0

$ test -f /var/tmp/limits-marker.txt || echo "no marker this time"
no marker this time
```

Now give the same dry run an image to pretend with, `-P ubuntu-latest=ubuntu:24.04 --pull=false`, and every line carries the prefix: the image it would have started, the `docker create` it would have issued, the step it would have run, the job it would have succeeded at. Count the step-output lines and the answer is `0`. The marker file is absent.

So the flag does mean what it says, in the circumstances the sentence was written for. `--dryrun` walks the plan up to the point where the container would have been and stops there, which is why nothing of yours executes — and which is also why, on the self-hosted platform, nothing of yours is stopped.

Practically: if you want a dry run that is dry, pass an image. And know what the walk is worth. It proves the file parses, the jobs resolve into stages, the matrix expands, the step names render, the `needs` edges can be satisfied. It cannot prove that a step works, because it never ran one. The validator section at the end of this lesson puts a number on that.

## The whole workflow, in one go

```console runnable
$ act push > ../local/whole.log 2>&1; echo "exit status $?"
exit status 0

$ grep -E "^.limits.*\| " ../local/whole.log
[limits/second   ]   | second started
[limits/token    ]   | secret token length 0
[limits/first    ]   | first started
[limits/token    ]   | context token length 0
[limits/gated    ]   | deploying to production
[limits/second   ]   | second finished
[limits/first    ]   | first finished

$ grep "Skipping unsupported" ../local/whole.log
[limits/elsewhere] 🚧  Skipping unsupported platform -- Try running with `-P windows-latest=...`

$ grep -c "Job succeeded" ../local/whole.log
4
```

Here is the workflow this lesson measures, run in full with no flags: five jobs, and an exit status of **0**.

Read the output lines before the status. `secret token length 0` and `context token length 0`, from the job that asked for the token. `deploying to production`, from the job attached to an environment. `first started`, `second started`, `first finished`, `second finished` — in whatever order the two jobs happened to interleave — from the two jobs that declare the same concurrency group with `cancel-in-progress: true`. And the job named `elsewhere` printed nothing at all, because of a line with a construction barrier on it: `🚧 Skipping unsupported platform`. Four jobs succeeded; the fifth was skipped; the run exited zero.

That is the whole lesson in one screen. A green local run can mean *everything passed*, or it can mean *some of this did not happen*, and the exit status does not distinguish the two. The following sections take the four cases apart one at a time, because each has a different hosted behaviour and a different way of biting you.

Note the skip in particular, because it is the worst-behaved of them. On the hosted service a job whose `runs-on` label nothing can satisfy is not skipped — it is **queued**, and the run sits in the queue until it times out, which is a failure mode local execution cannot even represent. Locally the same mistake is a line of log and a zero exit status: the easiest way there is to ship a workflow that never runs.

## The clock nobody sets

```console runnable
$ cat .github/workflows/nightly.yml
name: nightly
on:
  schedule:
    - cron: "every night at three"

jobs:
  nightly:
    runs-on: ubuntu-latest
    steps:
      - run: echo "nightly ran for event ${{ github.event_name }}"

$ act schedule --list 2>/dev/null
Stage  Job ID   Job name  Workflow name  Workflow file  Events  
0      nightly  nightly   nightly        nightly.yml    schedule

$ act schedule --job nightly 2>/dev/null | grep -E "^.nightly.*(\| |succeeded)"
[nightly/nightly]   | nightly ran for event schedule
[nightly/nightly] 🏁  Job succeeded

$ act schedule --job nightly 2>/dev/null | grep -E "^.nightly.*\| "
[nightly/nightly]   | nightly ran for event schedule

$ actionlint .github/workflows/nightly.yml; echo "actionlint exit status $?"
.github/workflows/nightly.yml:4:13: invalid CRON format "every night at three" in schedule event: expected exactly 5 fields, found 4: [every night at three] [events]
  |
4 |     - cron: "every night at three"
  |             ^~~~~~
actionlint exit status 1
```

The lab's `nightly.yml` is triggered by `schedule`, and its cron field says `every night at three`. That is not a cron expression. It is a sentence.

`act schedule --list` lists the job as if everything were fine, and names the event. `act schedule --job nightly` runs it, reporting `nightly ran for event schedule` and a succeeded job. Run it again, immediately, and it runs again. There is no waiting, no next occurrence, no "not yet": act's `schedule` is **an event name you can type**, not a timer. Nothing parses the cron field, nothing compares it against a clock, and nothing objects to a field that could never be valid.

Something does object. `actionlint` reads the same file and says `invalid CRON format "every night at three" in schedule event: expected exactly 5 fields, found 4`, with the line, the column and the rule that caught it, and exits 1.

So a scheduled workflow has three things to get right, and a local run tests none of them. The expression has to be valid — which actionlint can tell you, and act cannot. The moment has to be the one you meant — which only the service can decide, and only on the default branch, since a schedule on any other branch is simply never run. And the delivery has to actually happen, which is best-effort: the hosted queue is busiest on the hour, a scheduled run can arrive minutes late, and a repository with no activity for sixty days has its schedules disabled until somebody pushes. None of that is in the local output, and nothing in the local output hints that it is missing.

## Filters that do not filter

```console runnable
$ cat extra/filters.yml
name: filters
on:
  push:
    branches: [release]
    paths: ["docs/**"]
jobs:
  only_release:
    runs-on: ubuntu-latest
    steps:
      - run: echo "the filtered job ran"

$ git branch --show-current
main

$ git show --stat --format="%s" HEAD | head -4
a change outside the docs

 core.txt | 1 +
 1 file changed, 1 insertion(+)

$ act push -W extra/filters.yml 2>/dev/null | grep -E "^.filters.*(\| |succeeded)"
[filters/only_release]   | the filtered job ran
[filters/only_release] 🏁  Job succeeded

$ act push -W extra/filters.yml -e ../events/main-push.json 2>/dev/null | grep -E "^.filters.*\| "
[filters/only_release]   | the filtered job ran

$ act pull_request -W extra/filters.yml --list 2>/dev/null
Stage  Job ID  Job name  Workflow name  Workflow file  Events
```

`extra/filters.yml` is as specific as a trigger gets: push, but only on `branches: [release]`, and only for `paths: ["docs/**"]`. The current branch is `main`. The commit at `HEAD` changed `core.txt`, one insertion, nothing under `docs`.

`act push -W extra/filters.yml` runs the job.

Hand it an event file naming `main` — the kind of fixture the last lesson built — and it runs the job again. The filters are not consulted, before or after the payload arrives. What act does consult is the event **name**: ask `act pull_request --list` about a workflow that declares only `push` and the table comes back with nothing but its header, which is the entire extent of the selection act makes on your behalf.

This is the single most consequential gap in the list, because "why did my workflow not trigger?" is the most common Actions question there is, and a local runner cannot answer it. Worse, it cannot even fail: a workflow whose filters are wrong runs happily on your machine and never runs on the service, and the symptom is not an error but a silence — no run, no log, nothing to read. The trigger block is therefore the one part of a workflow you have to test where it will execute, and the first lesson of [[github-actions]] builds a contract checker for exactly that purpose. Until then the honest assumption about every `branches`, `paths`, `tags` and `types` filter you write is: untested.

## A token nobody issued

```console runnable
$ sed -n "/^  token:/,/^  first:/p" .github/workflows/limits.yml | head -10
  token:
    runs-on: ubuntu-latest
    permissions: {}
    steps:
      - run: |
          echo "secret token length ${#TOKEN}"
          echo "context token length ${#CTX}"
        env:
          TOKEN: ${{ secrets.GITHUB_TOKEN }}
          CTX: ${{ github.token }}

$ act push --job token 2>/dev/null | grep -E "^.limits.*\| "
[limits/token]   | secret token length 0
[limits/token]   | context token length 0

$ act push --job token -s GITHUB_TOKEN=labtoken 2>/dev/null | grep -E "^.limits.*\| "
[limits/token]   | secret token length 8
[limits/token]   | context token length 8
```

The `token` job declares `permissions: {}`, which on the service is the strongest statement available — a token with no scopes at all. It then reports the length of `secrets.GITHUB_TOKEN` and of `github.token`, which are meant to be the same value.

Locally both are `0`. No token was minted, because minting one is a thing a service does for a job it is running on its own hardware, against its own API, with its own idea of who you are.

Then pass one in: `-s GITHUB_TOKEN=labtoken`, and both lengths become 8. Both — the secret and the context — are the string you supplied, and the job read it straight through a `permissions: {}` declaration that was supposed to leave it with nothing.

So nothing about authorization is testable here. Not whether the token has the scopes the job needs; not whether your `permissions:` block is too generous; not whether a request would be refused; not whether a step that *should* be refused fails cleanly or corrupts something halfway. On the service the token is minted per job with the permissions you declared, scoped to the one repository, expired when the job ends, and rejected by the API for anything outside the declaration — four properties, none of which exist on your machine.

The division of labour that works: locally, test that your job makes the right requests in the right order, with a fake token and a stub if you need one. On the service, in a scratch repository on a branch, test that the permissions are sufficient and no more. Writing the declaration is a subject of its own, and it belongs to [[github-actions]]; the point here is that a green local run says nothing about it.

## Numbers that never move

```console runnable
$ act push -W extra/numbers.yml 2>/dev/null | grep -E "^.numbers.*\| "
[numbers/numbers]   | run_id=1
[numbers/numbers]   | run_number=1
[numbers/numbers]   | run_attempt=1
[numbers/numbers]   | server=https://github.com
[numbers/numbers]   | api=http://127.0.0.1:8099
[numbers/numbers]   | runner_name=
[numbers/numbers]   | runner_os=Linux

$ act push -W extra/numbers.yml 2>/dev/null | grep -E "^.numbers.*\| run_number="
[numbers/numbers]   | run_number=1
```

The `numbers` job prints the identifiers a run is given rather than earns. `run_id=1`, `run_number=1`, `run_attempt=1`. Run it a second time and the run number is still `1`.

Two of these deserve a closer look. `server=https://github.com` is the real service's address, reported by a run that will never contact it — the default act keeps because most workflows only use it to build links. `api=http://127.0.0.1:8099` is this machine's local stub, configured in `~/.actrc` so that nothing in a lesson reaches out to the network. One of those two values is a lie in each direction, and a workflow that reads both and expects them to agree has a bug it cannot find here. `runner_name` is empty, because no runner registered itself; `runner_os` is `Linux`, which happens to be true.

What this costs you is anything keyed on a value that increments. A version string built from the run number is constant. A cache key with the run id in it never rotates. An artifact named for the attempt never collides locally and always collides on a re-run. A deduplication check that treats the run id as unique passes every time. None of that shows up as a failure; it shows up as a local run that cannot exercise the branch you care about.

The habit worth adopting is to read these values once, in one early step, and write them into an output or `GITHUB_ENV` — so that the hosted and local behaviours differ in exactly one visible place instead of being sprinkled through twenty steps.

## What it does enforce

```console runnable
$ cat extra/slow.yml
name: slow
on: [push]
jobs:
  slow:
    runs-on: ubuntu-latest
    steps:
      - timeout-minutes: 1
        run: |
          echo "the slow step started"
          sleep 70
          echo "the slow step finished"

$ T0=$(date +%s); act push -W extra/slow.yml > ../local/slow.log 2>&1; echo "exit status $? after $(( $(date +%s) - T0 )) seconds"
exit status 1 after 60 seconds

$ grep -E "^.slow.*(\| |Failure - Main|Job failed)" ../local/slow.log
[slow/slow]   | the slow step started
[slow/slow]   ❌  Failure - Main echo "the slow step started"
[slow/slow] 🏁  Job failed
```

The list of absences is long enough to leave the wrong impression, so here is the other side of it. `extra/slow.yml` puts `timeout-minutes: 1` on a step that sleeps for seventy seconds. The step starts, and sixty seconds later it is a `❌ Failure`, the job has failed, and act's exit status is `1`.

Step timeouts are real. So is the `needs` ordering the pipelines lesson leaned on, with its stages and its skipped jobs. So are `if:` expressions, `continue-on-error`, the `GITHUB_OUTPUT` and `GITHUB_ENV` files, `working-directory`, the shell, matrix expansion, and every tool your steps call.

Which is the shape of the whole module, stated once: **local execution is a good test of what your steps do, and a bad test of what the service does around them.** Inside the step, trust the result. Outside the step — the trigger that chose it, the token it was handed, the queue it waited in, the gate it passed, the numbers it was told — verify it somewhere else.

## Two validators, and what each one sees

```console runnable
$ cat extra/graph.yml
name: graph
on: [push]
jobs:
  one:
    runs-on: ubuntu-latest
    needs: [nosuchjob]
    steps:
      - run: echo "one ran"

$ act push -W extra/graph.yml --dryrun > ../local/graph.log 2>&1; echo "act exit status $?"
act exit status 1

$ grep -v "^time=" ../local/graph.log
Error: Could not find any stages to run. View the valid jobs with `act --list`. Use `act --help` to find how to filter by Job ID/Workflow/Event Name

$ actionlint extra/graph.yml > ../local/al.log 2>&1; echo "actionlint exit status $?"
actionlint exit status 1

$ cat ../local/al.log
extra/graph.yml:4:3: job "one" needs job "nosuchjob" which does not exist in this workflow [job-needs]
  |
4 |   one:
  |   ^~~~

$ actionlint extra/cycle.yml 2>&1 | head -4
extra/cycle.yml:4:3: cyclic dependencies in "needs" job configurations are detected. detected cycle is "a" -> "b" -> "a" [job-needs]
  |
4 |   a:
  |   ^~
```

`extra/graph.yml` contains a job that needs a job which does not exist. Two tools, two answers.

`act push --dryrun` exits 1 and says `Could not find any stages to run. View the valid jobs with act --list.` Every word of that is true and none of it is useful: it is the same sentence act prints for a misspelled event, for a `--job` that does not exist, and for a workflow filtered out by its own `on:` block. Nothing names the broken edge.

`actionlint` exits 1 and says `extra/graph.yml:4:3: job "one" needs job "nosuchjob" which does not exist in this workflow [job-needs]`, with a caret under the job and the rule's name in brackets. Give it the cyclic workflow and it prints the cycle: `detected cycle is "a" -> "b" -> "a"`. act, offered the same file, prints the same unhelpful sentence as before.

So the two tools answer different questions, and there is an order to use them in. **actionlint first**: it parses the workflow the way the service's own parser does, and it knows things a runner never needs to — cron syntax, expression grammar, context and property names, event and input names, shellcheck over your `run:` blocks, the `needs` graph and its cycles. **A dry run second**: does the plan resolve into stages on this machine, with these platforms and this filtering. **A real local run third**: do the steps actually do what they claim. Anything still unknown after those three is in the list the next section prints, and the only place to learn it is the service.

## The record, side by side

```console runnable
$ cat ../hosted/record.txt
cron_evaluated=yes
filter_evaluated=yes
token_minted=yes
permissions_enforced=yes
concurrency_enforced=yes
environment_gate=yes
all_platforms_run=yes
run_number_increments=yes

$ sh ../tools/record.sh
wrote /home/learner/lab/ci-fundamentals/limits/local/record.txt

$ diff -y --width=72 ../hosted/record.txt ../local/record.txt
cron_evaluated=yes		   |	cron_evaluated=no
filter_evaluated=yes		   |	filter_evaluated=no
token_minted=yes		   |	token_minted=no
permissions_enforced=yes	   |	permissions_enforced=no
concurrency_enforced=yes	   |	concurrency_enforced=no
environment_gate=yes		   |	environment_gate=no
all_platforms_run=yes		   |	all_platforms_run=no
run_number_increments=yes	   |	run_number_increments=no
```

The lab ships `hosted/record.txt`: eight keys, written by hand, saying what the hosted service does with this same workflow. It is a reference, not a capture — nothing in this course contacts GitHub — and every line of it is in the published documentation.

`tools/record.sh` answers the same eight keys from this machine, and every answer comes from a run rather than from a belief: it triggers the scheduled job and sees whether it waits, runs the filtered workflow on the wrong branch and sees whether it executes, asks for the token twice, counts how many of the two concurrent jobs finished, looks for the environment's output and for the skipped platform, and runs the numbers job twice to compare. Eight facts, five seconds.

`diff -y` lines the two files up, and the result is the point of the lesson: eight keys, eight disagreements. The cron was not evaluated. The filters were not applied. No token was minted. The permissions were not enforced. The concurrency group cancelled nothing. The environment had no gate. One platform never ran. The run number did not move.

Not one of those is a defect in act, which is an excellent program doing a well-defined job: it runs your steps. Every item on the list is something a service provides *around* your steps, and a program on your laptop has no way to provide. Keeping a file like this beside a pipeline turns an argument into a lookup — when somebody says "it worked locally", you can show them, in eight lines, precisely what that sentence is worth.

That is the end of the fundamentals. The next module writes the parts this lesson could only measure the absence of — triggers and their filters, jobs and steps, matrices, reusable workflows, permissions and the token — and the delivery module takes on the policy that sits above them, in [[delivery]], where the gates are the point rather than the obstacle.

```task
id: limits-dryrun-is-not-dry
title: Find out what a dry run does not stop
goal: |
  `~/lab/ci-fundamentals/dryness` holds the lab: a clone `work` whose `extra/writer.yml` has one job that prints where it is running and then writes the file `/var/tmp/limits-marker.txt`.

  Dry-run that workflow twice — once as it is, and once with `ubuntu:24.04` standing in for the `ubuntu-latest` label, without pulling — making sure the marker file is gone before each attempt. Write four files in the lab directory, not in the clone:

  - `ran.txt`: the word `ran` if the step's own output appeared in the first dry run, or `skipped` if it did not;
  - `marker.txt`: `present` or `absent`, for the marker file after that first dry run;
  - `imageran.txt`: the same word as the first file, for the dry run with the image;
  - `imagemarker.txt`: `present` or `absent`, for the marker after it.
hints:
  - 'The step''s own output carries act''s bar prefix; the lines act skipped carry a different marker of its own.'
  - 'Keep each dry run in its own log file, and remove the marker file before each one.'
  - 'The label is replaced the same way the previous lesson pinned an image, with an option that also needs telling not to pull.'
  - '`test -f` answers the question about the file; `grep -c` answers the question about the log, and an answer of zero is allowed.'
checks:
  - name: A dry run on this machine runs the step
    run: 'cd /home/learner/lab/ci-fundamentals/dryness && cat ran.txt'
    expect: "ran"
  - name: So its side effects happen
    run: 'cd /home/learner/lab/ci-fundamentals/dryness && cat marker.txt'
    expect: "present"
  - name: With an image there is a container to skip
    run: 'cd /home/learner/lab/ci-fundamentals/dryness && cat imageran.txt'
    expect: "skipped"
  - name: And nothing of yours executes
    run: 'cd /home/learner/lab/ci-fundamentals/dryness && cat imagemarker.txt'
    expect: "absent"
setup: |
  LIMITS_DIR=/home/learner/lab/ci-fundamentals/dryness
  @include shared/limits-start.sh
solution: |
  D=/home/learner/lab/ci-fundamentals/dryness
  cd $D/work
  rm -f /var/tmp/limits-marker.txt
  act push -W extra/writer.yml --dryrun > $D/one.log 2>&1
  if [ "$(grep -c "| wrote the marker" $D/one.log)" = "1" ]; then echo ran > $D/ran.txt; else echo skipped > $D/ran.txt; fi
  if test -f /var/tmp/limits-marker.txt; then echo present > $D/marker.txt; else echo absent > $D/marker.txt; fi
  rm -f /var/tmp/limits-marker.txt
  act push -W extra/writer.yml --dryrun -P ubuntu-latest=ubuntu:24.04 --pull=false > $D/two.log 2>&1
  if [ "$(grep -c "| wrote the marker" $D/two.log)" = "1" ]; then echo ran > $D/imageran.txt; else echo skipped > $D/imageran.txt; fi
  if test -f /var/tmp/limits-marker.txt; then echo present > $D/imagemarker.txt; else echo absent > $D/imagemarker.txt; fi
```

```task
id: limits-the-clock
title: Show that nothing local reads a cron field
goal: |
  `~/lab/ci-fundamentals/clock` holds the same lab. Its `.github/workflows/nightly.yml` is triggered by `schedule`, and the cron field in it is a sentence rather than an expression.

  Trigger that job twice in a row, list it, and run `actionlint` over the file. Write four files in the lab directory:

  - `twice.txt`: how many times the job reported running, across the two attempts;
  - `listed.txt`: the event that act's listing shows for the job;
  - `status.txt`: actionlint's exit status for the file;
  - `fields.txt`: the number of cron fields actionlint says it found.
hints:
  - 'act takes the event name as its first argument, and `--list` works with one too.'
  - 'Put both runs in one log file by appending, and count the lines that report the job running.'
  - '`echo $?` on the line straight after a command keeps its exit status; do not put the command in a pipeline first.'
  - 'actionlint''s message names what it expected and what it found; `grep -o` with a small pattern takes just the number out.'
checks:
  - name: A scheduled job runs whenever you ask
    run: 'cd /home/learner/lab/ci-fundamentals/clock && cat twice.txt'
    expect: "2"
  - name: The listing names the event and nothing about time
    run: 'cd /home/learner/lab/ci-fundamentals/clock && cat listed.txt'
    expect: "schedule"
  - name: Something does read the field
    run: 'cd /home/learner/lab/ci-fundamentals/clock && cat status.txt'
    expect: "1"
  - name: And says exactly what is wrong with it
    run: 'cd /home/learner/lab/ci-fundamentals/clock && cat fields.txt'
    expect: "4"
setup: |
  LIMITS_DIR=/home/learner/lab/ci-fundamentals/clock
  @include shared/limits-start.sh
solution: |
  C=/home/learner/lab/ci-fundamentals/clock
  cd $C/work
  act schedule --job nightly > $C/runs.log 2>&1
  act schedule --job nightly >> $C/runs.log 2>&1
  grep -c "| nightly ran" $C/runs.log > $C/twice.txt
  act schedule --list 2>/dev/null | awk '$2 == "nightly" { print $NF }' > $C/listed.txt
  actionlint .github/workflows/nightly.yml > $C/lint.log 2>&1
  echo $? > $C/status.txt
  grep -o "found [0-9]*" $C/lint.log | cut -d" " -f2 > $C/fields.txt
```

```task
id: limits-filters-and-platforms
title: Measure how much of a trigger act actually reads
goal: |
  `~/lab/ci-fundamentals/selection` holds the same lab. Its `extra/filters.yml` accepts a push only on the `release` branch and only for paths under `docs`, and the clone is on `main` with a last commit that changed `core.txt`. Its `.github/workflows/limits.yml` has five jobs, one of which asks for a runner this machine does not have.

  Run the filtered workflow twice — plainly, and with the event file `events/main-push.json` — then list it for the `pull_request` event, then run the whole push workflow once. Write four files in the lab directory:

  - `filtered.txt`: `ran` or `skipped`, for the plain attempt;
  - `withevent.txt`: the same word for the attempt with the event file;
  - `listed.txt`: how many jobs the `pull_request` listing reports;
  - `skipped.txt`: how many jobs the full push run passed over for want of a platform.
hints:
  - 'Both attempts print the job''s own line if it ran; keep each in its own log.'
  - 'A listing has a header row whatever the answer is, so count the rows after it — and zero is a valid answer.'
  - 'The skipped job announces itself with a sentence about an unsupported platform.'
  - '`grep -c` exits non-zero when it counts nothing, which is worth allowing for.'
checks:
  - name: A branch filter does not stop a local run
    run: 'cd /home/learner/lab/ci-fundamentals/selection && cat filtered.txt'
    expect: "ran"
  - name: Nor does supplying the event it would filter on
    run: 'cd /home/learner/lab/ci-fundamentals/selection && cat withevent.txt'
    expect: "ran"
  - name: The event name is the one selection act makes
    run: 'cd /home/learner/lab/ci-fundamentals/selection && cat listed.txt'
    expect: "0"
  - name: And a job it cannot place is passed over quietly
    run: 'cd /home/learner/lab/ci-fundamentals/selection && cat skipped.txt'
    expect: "1"
setup: |
  LIMITS_DIR=/home/learner/lab/ci-fundamentals/selection
  @include shared/limits-start.sh
solution: |
  N=/home/learner/lab/ci-fundamentals/selection
  cd $N/work
  act push -W extra/filters.yml > $N/plain.log 2>&1
  act push -W extra/filters.yml -e $N/events/main-push.json > $N/withevent.log 2>&1
  if [ "$(grep -c "| the filtered job ran" $N/plain.log)" = "1" ]; then echo ran > $N/filtered.txt; else echo skipped > $N/filtered.txt; fi
  if [ "$(grep -c "| the filtered job ran" $N/withevent.log)" = "1" ]; then echo ran > $N/withevent.txt; else echo skipped > $N/withevent.txt; fi
  act pull_request -W extra/filters.yml --list 2>/dev/null | tail -n +2 | grep -c . > $N/listed.txt || true
  act push > $N/whole.log 2>&1
  grep -c "Skipping unsupported platform" $N/whole.log > $N/skipped.txt || true
```

```task
id: limits-the-gap
title: Record the gap between this machine and the service
goal: |
  `~/lab/ci-fundamentals/gap` holds the same lab, plus two more things: `hosted/record.txt`, eight keys written by hand saying what the hosted service enforces, and `tools/record.sh`, which answers the same eight keys from runs on this machine.

  Run that script and compare the two records. Write four files in the lab directory:

  - `differ.txt`: how many of the eight keys the two records disagree about;
  - `agree.txt`: how many they agree about;
  - `token.txt`: the local answer for `token_minted`, the value only;
  - `enforced.txt`: the local answer for `permissions_enforced`, the value only.
hints:
  - 'The script takes a few seconds and says where it wrote its answer.'
  - 'A plain `diff` prints one line beginning with a marker for each side; counting the lines from one side counts the keys.'
  - 'Lines the two files have in common can be counted by matching one file against the other with `grep -F -x -f`.'
  - '`cut -d= -f2` keeps the value of a `key=value` line.'
checks:
  - name: Every key disagrees
    run: 'cd /home/learner/lab/ci-fundamentals/gap && cat differ.txt'
    expect: "8"
  - name: And none agrees
    run: 'cd /home/learner/lab/ci-fundamentals/gap && cat agree.txt'
    expect: "0"
  - name: No token was minted here
    run: 'cd /home/learner/lab/ci-fundamentals/gap && cat token.txt'
    expect: "no"
  - name: And the permissions block was not enforced
    run: 'cd /home/learner/lab/ci-fundamentals/gap && cat enforced.txt'
    expect: "no"
setup: |
  LIMITS_DIR=/home/learner/lab/ci-fundamentals/gap
  @include shared/limits-start.sh
solution: |
  G=/home/learner/lab/ci-fundamentals/gap
  sh $G/tools/record.sh
  diff $G/hosted/record.txt $G/local/record.txt | grep -c "^<" > $G/differ.txt || true
  grep -F -x -f $G/hosted/record.txt $G/local/record.txt | grep -c . > $G/agree.txt || true
  grep "^token_minted=" $G/local/record.txt | cut -d= -f2 > $G/token.txt
  grep "^permissions_enforced=" $G/local/record.txt | cut -d= -f2 > $G/enforced.txt
```

```quiz
id: limits-green-and-skipped
question: "A local run of a five-job workflow exits zero. One of the five asked for `runs-on: windows-latest`, and the log holds a line about an unsupported platform. What has the green status established, and what would the hosted service have done?"
options:
  - id: a
    text: "That four jobs passed and one never ran: locally an unplaceable job is skipped and does not affect the status, while on the service it is queued until the run times out"
    correct: true
  - id: b
    text: "That all five jobs passed, since a runner that cannot be found is substituted with the default Linux image"
  - id: c
    text: "Nothing at all, because a run containing a skipped job reports a neutral status rather than success"
  - id: d
    text: "That four jobs passed and the fifth failed, which the exit status reflects as a warning rather than an error"
explanation: |
  A skipped job is the most expensive kind of silence in CI, because it looks exactly like a pass. Locally a `runs-on` label with no platform mapping produces one line of log and no effect on the exit status, so a workflow whose only real work happens on a platform you cannot run comes back green having done nothing. On the hosted service the same mistake behaves differently and no better: the job is queued, waiting for a runner that will never claim it, and the run eventually hits its timeout — a failure that arrives hours later and names a timeout rather than a typo. The practical defence is to count, not to glance: check that the number of jobs that succeeded is the number you expected, and treat the skip line as an error in anything automated. The exit status answers "did anything fail?", which is a weaker question than "did everything run?", and only the second one is what you wanted to ask.
```

```quiz
id: limits-what-dryrun-skips
question: "A step is to be checked with `act --dryrun` before anyone lets it near real data. The runner's default platform is the machine itself rather than a container image. What does the dry run do?"
options:
  - id: a
    text: "It skips container creation, which on this platform means nothing to skip, so the step executes and whatever it writes stays written"
    correct: true
  - id: b
    text: "It parses the workflow and prints the plan without executing any step, since that is what the flag is for"
  - id: c
    text: "It executes the step with every command replaced by a no-op, so nothing happens but the step's structure is exercised"
  - id: d
    text: "It refuses to run at all without an image, because a dry run is defined in terms of the container it would have created"
explanation: |
  The flag's own help says `disable container creation, validates only workflow correctness` — and the first half of that is the whole of its behaviour. Container creation is what gets skipped; the runner's step executor is not what gets skipped. On a platform mapped to an image there is a container to create, so skipping it leaves nowhere for the step to run and nothing of yours executes. On a platform mapped to the machine, there was never a container in the plan, so the dry run removes nothing and the step runs with your user's permissions, writing to any absolute path it names. Two habits follow: pass an image when you want a dry run to be dry, and never use `--dryrun` as the safety check before a step that deletes, publishes or notifies. For the question "is this workflow well formed?" a static checker is both safer and more informative; for "what would this do?", reading the step is the only honest answer.
```

```quiz
id: limits-untriggered
question: "A workflow with `on: push: branches: [release]` and a path filter runs perfectly under a local runner but has never once started on the hosted service. Why can the local runs not find the problem?"
options:
  - id: a
    text: "A local runner selects workflows by event name alone: branch, path, tag and type filters are never evaluated, so a filter that can never match still runs locally"
    correct: true
  - id: b
    text: "The filters are evaluated, but only when an event payload is supplied, and a run without one bypasses them"
  - id: c
    text: "The filters are evaluated locally against the checked-out branch, so the problem must be in the service's branch protection rather than the workflow"
  - id: d
    text: "Local runs apply the filters and report a skipped workflow, which is easy to miss among the other jobs"
explanation: |
  The only selection a local runner makes is the event's name: ask it for `pull_request` and a workflow that declares only `push` is not listed, and that is the end of its filtering. Everything inside the `on:` block — `branches`, `branches-ignore`, `paths`, `paths-ignore`, `tags`, `types` — is ignored, with or without an event payload, so a filter that could never match any real push runs happily on your machine. That makes "why did my workflow not trigger?" the one question local execution is structurally unable to answer, and it is the most common question there is. It is also the quietest failure in the system: no run means no log, no annotation and no notification, so nothing arrives to tell you anything is wrong. Trigger blocks have to be tested where they are evaluated — a scratch branch, a throwaway tag, a draft pull request — and a static checker is worth running first, since it at least catches a filter that is misspelled or malformed.
```

```quiz
id: limits-token-and-permissions
question: "A job declares `permissions: {}` and reads `secrets.GITHUB_TOKEN`. Locally the value is empty until a token is passed on the command line, after which the job reads it in full. What does that say about testing authorization locally?"
options:
  - id: a
    text: "It cannot be tested: no token is minted and `permissions:` is not enforced, so the job gets whatever you supply regardless of what it declared"
    correct: true
  - id: b
    text: "It can be tested as long as a real token with the same scopes is supplied, since the runner applies the declared permissions to whatever it is given"
  - id: c
    text: "It is tested implicitly, because a job that declares no permissions and still succeeds proves it needs none"
  - id: d
    text: "It cannot be tested locally, but a dry run reports which permissions each step would require"
explanation: |
  Minting a scoped, short-lived token is something a service does for a job running on its own hardware against its own API; a program on your machine has nothing to mint it from. So locally the token is the empty string until you pass one, and then it is exactly the string you passed — in both `secrets.GITHUB_TOKEN` and `github.token`, which are the same value — with the `permissions:` block having no effect on either. Nothing about authorization is therefore under test: not whether the declared scopes are sufficient, not whether they are too generous, not whether a forbidden request fails cleanly or half-way. On the service the token is issued per job with the permissions you declared, limited to the one repository, expired when the job ends, and refused by the API for anything outside the declaration. Split the work accordingly: locally, prove your job makes the right calls in the right order against a stub; on the service, in a scratch repository on a branch, prove the permissions are enough and no more. Supplying a real credential to a local run buys nothing and risks a great deal, since the local run has no masking guarantees you did not arrange yourself.
```
