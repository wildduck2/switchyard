---
id: jobs-steps-and-actions
title: "Jobs, steps and actions"
summary: "Inside a job, the unit of work is a step, and the only ways a step can hand anything to the next one are four files the runner gives it: `GITHUB_OUTPUT`, `GITHUB_ENV`, `GITHUB_PATH` and `GITHUB_STEP_SUMMARY`. This lesson writes all four, reads them back through the `steps` and `env` contexts, promotes a step's output to a job output and collects it in a second job through `needs`, and reads out what the `github`, `runner` and `job` contexts actually contain on this runner. It also finds the thing that trips every first workflow: the workspace a step stands in is empty, because a checkout is a step you have to write — and because it is empty, a local action referred to as a path cannot be found until the runner is given the repository to work in."
minutes: 115
objectives:
  - "Write a job's steps with `name`, `id`, multi-line `run`, `working-directory` and `shell`, and read act's log against them"
  - "Explain why `GITHUB_WORKSPACE` is empty and what a hosted runner does about it"
  - "Pass values between steps with `GITHUB_OUTPUT`, including a multi-line value, and read them through the `steps` context"
  - "Set environment variables with `GITHUB_ENV` and say why the writing step cannot see them"
  - "Add a directory to the path and append to the job summary with `GITHUB_PATH` and `GITHUB_STEP_SUMMARY`"
  - "Read the `github`, `runner`, `env` and `job` contexts, and name the three places `env:` can be declared"
  - "Promote step outputs to job outputs and collect them in a dependent job through `needs`"
  - "Run one job with `act --job`, and explain why its dependencies run too"
  - "Write a local composite action with inputs and outputs, and run it by giving the runner an image and a bind mount"
sources:
  - title: "Workflow commands for GitHub Actions"
    url: https://docs.github.com/en/actions/using-workflows/workflow-commands-for-github-actions
  - title: "Contexts"
    url: https://docs.github.com/en/actions/learn-github-actions/contexts
  - title: "Creating a composite action"
    url: https://docs.github.com/en/actions/creating-actions/creating-a-composite-action
resources:
  - title: "Metadata syntax for GitHub Actions"
    url: https://docs.github.com/en/actions/creating-actions/metadata-syntax-for-github-actions
    kind: docs
    note: "Every field an `action.yml` may carry, including the `inputs` and `outputs` this lesson declares."
  - title: "Defining outputs for jobs"
    url: https://docs.github.com/en/actions/using-jobs/defining-outputs-for-jobs
    kind: docs
    note: "The job-level `outputs:` map, its size limit, and what it does with a secret."
  - title: "act"
    url: https://github.com/nektos/act
    kind: tool
    note: "The runner used here, including the platform mapping and the bind option this lesson needs for a local action."
---

## A job is a list of steps

```console runnable
$ yq ".jobs.walk.steps" .github/workflows/shapes.yml | head -12
- name: a step with a name
  run: echo "one"
- run: echo "two"
- id: third
  name: a step with an id as well
  run: echo "three in the job ${{ github.job }}"
- name: a step of several lines
  run: |
    echo "four"
    echo "five"
- name: make somewhere to stand
  run: mkdir -p inner

$ act push -W .github/workflows/shapes.yml 2>/dev/null | grep -E "Run Main|\| "
[shapes/walk] ⭐ Run Main a step with a name
[shapes/walk]   | one
[shapes/walk] ⭐ Run Main echo "two"
[shapes/walk]   | two
[shapes/walk] ⭐ Run Main a step with an id as well
[shapes/walk]   | three in the job walk
[shapes/walk] ⭐ Run Main a step of several lines
[shapes/walk]   | four
[shapes/walk]   | five
[shapes/walk] ⭐ Run Main make somewhere to stand
[shapes/walk] ⭐ Run Main a step that stands somewhere else
[shapes/walk]   | six in the directory inner
[shapes/walk] ⭐ Run Main a step with another shell
[shapes/walk]   | seven from the shell /usr/bin/dash
```

A job holds `steps:`, and a step is one of two things: a `run:`, which is a shell script, or a `uses:`, which calls an action. The first half of this lesson is about `run:`; the second half is about `uses:`.

`yq` prints the seven steps of the `walk` job, and act's log lines pair with them one for one, which makes the whole vocabulary legible at once.

`name:` is the label. Give a step one and act's `Run Main` line shows it; leave it out, as the second step does, and the label becomes the command itself — `Run Main echo "two"`. On the hosted service the same rule decides what the log's collapsible section is called, which is reason enough to name any step whose command is longer than a few words.

`id:` is how other steps refer to this one. The third step has both an `id` and a `name`, and they do different jobs: the name is for a person reading the log, the id is for an expression reading the step's outputs. An id is only needed when something refers to it, and it has to be unique within the job.

`run:` with a `|` is a multi-line script, and it is **one** step, not several — the fourth step prints `four` and `five` from a single shell. That matters for everything that follows: variables, directories and shell options set in one line of a `run:` block survive to the next line of the *same* block and die at the end of it.

`working-directory:` runs the step somewhere else. The lab's fifth step makes a directory and the sixth stands in it, printing `six in the directory inner`. Two steps are needed because the path has to exist when the step starts; a `working-directory` naming a directory that is not there fails the step before the script runs.

`shell:` chooses the interpreter. The default on Linux is `bash`; the last step asks for `sh`, and reading the link in `/proc` for its own process shows what that actually is on this machine — `/usr/bin/dash`. The difference is not academic: `dash` has no arrays, no `[[`, and no `pipefail`, so a script that works under the default shell can fail under `sh` for reasons that have nothing to do with your workflow.

## The workspace is empty, and that is correct

```console runnable
$ act push -W .github/workflows/workspace.yml 2>/dev/null | grep -E "\| " | sed -E "s|/home/learner/.cache/act/[0-9a-f]+/|~/.cache/act/<hash>/|"
[workspace/look]   | the step runs in ~/.cache/act/<hash>/hostexecutor
[workspace/look]   | GITHUB_WORKSPACE is ~/.cache/act/<hash>/hostexecutor
[workspace/look]   | the workspace holds []
[workspace/look]   | the repository is at fatal: not a git repository (or any of the parent directories): .git

$ act push -W extra/noread.yml > ../noread.log 2>&1; echo "exit status $?"
exit status 1

$ grep -E "cat:|Failure - Main|Job failed" ../noread.log | sed -E "s/ \[[0-9.]+m?s\]//"
[noread/read]   | cat: src/app.js: No such file or directory
[noread/read]   ❌  Failure - Main read a file out of the repository
[noread/read] 🏁  Job failed
```

Here is the first surprise, and it is a surprise about GitHub rather than about this sandbox.

A step runs in `GITHUB_WORKSPACE`, and the first command shows what is in it: nothing. `ls -A` prints an empty list, and asking git for a repository root there says `fatal: not a git repository`. The second command proves the consequence — a workflow whose step is `cat src/app.js` fails with `cat: src/app.js: No such file or directory`, act marks the step `❌ Failure` and the job `🏁 Job failed`, and the run exits 1.

The reason is that **a runner does not check out your repository**. It starts with an empty workspace and a token, and the checkout is a step you write, conventionally the first one: `uses: actions/checkout@v4`. Forget it and your tests have nothing to test; every "why can it not find my files?" question about a first workflow is this. The lesson generalises: the workspace is not your repository, it is a directory the runner cleans between jobs, and anything you want in it has to be put there by a step — checked out, downloaded as an artifact, or written.

This sandbox cannot run `actions/checkout`, because that action is fetched from GitHub and nothing here reaches GitHub. Its local stand-in is `--bind`, which is covered at the end of this lesson: instead of checking the repository out, it gives the runner the directory you are standing in. The two are not the same thing, and the difference is worth keeping straight — a bind mount shows the runner your working tree, including the files you have not committed, while a checkout produces exactly the commit the event names. [[ci-fundamentals]] is where the general form of that distinction lives.

## Passing a value to the next step

```console runnable
$ yq ".jobs.pass.steps[0].run" .github/workflows/outputs.yml | head -8
echo "fruit=plum" >> $GITHUB_OUTPUT
{
  echo "note<<ENDNOTE"
  echo "the first line"
  echo "the second line"
  echo "ENDNOTE"
} >> $GITHUB_OUTPUT
echo "the file is $GITHUB_OUTPUT"

$ act push -W .github/workflows/outputs.yml 2>/dev/null | grep -E "\| " | sed -E "s|/home/learner/.cache/act/[0-9a-f]+/|~/.cache/act/<hash>/|"
[outputs/pass]   | the file is ~/.cache/act/<hash>/act/workflow/outputcmd.txt
[outputs/pass]   | fruit is plum
[outputs/pass]   | note is the first line
[outputs/pass]   | the second line
[outputs/pass]   | missing is []
```

A step cannot hand a variable to the next step, because each step is its own shell. What it can do is write to a file, and `GITHUB_OUTPUT` is the file for named values.

The mechanism is deliberately dull: `echo "fruit=plum" >> $GITHUB_OUTPUT`, where the left of the first `=` is the name and everything after it is the value. The runner reads the file when the step ends and makes the pairs available as `steps.<id>.outputs.<name>`, which is why the writing step needs an `id`. Printing the variable shows the file act chose, `~/.cache/act/<hash>/act/workflow/outputcmd.txt`; on a hosted runner it is a path under the runner's temporary directory. Either way it is a real file you append to, not a command you call — the older `::set-output` syntax it replaced was a magic line printed on standard output, which made every value that happened to look like one into an injection.

A value with newlines in it cannot be a single `name=value` line, so there is a second form, and the lab's first step uses it:

```text
note<<ENDNOTE
the first line
the second line
ENDNOTE
```

The name, then `<<`, then a delimiter of your choosing; the lines that follow are the value; a line holding only the delimiter ends it. Reading `steps.write.outputs.note` back prints both lines. Pick a delimiter that cannot appear in the value — a random string if the value comes from somewhere you do not control — because a value containing your delimiter ends the block early and the rest of it is parsed as more output.

The last step asks for `steps.write.outputs.nothing`, which was never written, and gets `[]` — the empty string. This is the single most important thing to know about expressions: **a missing value is not an error**. No warning, no failure, just emptiness substituted into your command, which then does something unintended with a flag that lost its argument. If a value matters, check it with an `if:` before using it rather than trusting that it is there.

## Setting a variable for the steps after this one

```console runnable
$ act push -W .github/workflows/envfile.yml 2>/dev/null | grep -E "\| "
[envfile/carry]   | the same step sees [nothing]
[envfile/carry]   | the next step sees [violet] and [violet]
```

`GITHUB_ENV` is the same idea for environment variables rather than named outputs, with one trap that the lab demonstrates in two lines.

The first step appends `COLOUR=violet` to the file and then reads `$COLOUR` — and sees `[nothing]`. The next step reads it and sees `[violet]`, both as the shell variable `$COLOUR` and through the expression `${{ env.COLOUR }}`. The reason is the same as before: the runner reads the file **after** the step finishes and applies it to the steps that follow. A step cannot see its own writes, because the variable does not exist until the step is over.

So if a step needs a value it just computed, use a plain shell variable — it is in the same script — and use `GITHUB_ENV` only for values that have to cross a step boundary. The multi-line delimiter form works here too, with the same warning about choosing a delimiter.

The choice between `GITHUB_ENV` and `GITHUB_OUTPUT` comes down to how far the value travels and how explicit you want to be. An environment variable is visible to every later step in the job, including ones that did not ask for it and actions you did not write; an output is addressed by step id and only appears where something names it. For anything sensitive, or anything whose origin you want to be readable, prefer the output.

## Two more files the runner reads

```console runnable
$ act push -W .github/workflows/pathsum.yml 2>/dev/null | grep -E "\| " | sed -E "s|/home/learner/.cache/act/[0-9a-f]+/|~/.cache/act/<hash>/|"
[pathsum/add]   | the program ran
[pathsum/add]   | the summary file is ~/.cache/act/<hash>/act/workflow/SUMMARY.md
[pathsum/add]   | the summary now holds 2 lines
```

Two more files follow the same pattern, and the lab writes both.

`GITHUB_PATH` takes one directory per line and prepends it to `PATH` for the following steps. The lab's first step builds a two-line program in `~/stepsbin`, makes it executable, and appends the directory; the next step runs `mytool` by name and prints `the program ran`. This is how a workflow installs a tool and then uses it without hard-coding the path, and it has the same boundary as `GITHUB_ENV` — the step that writes the path cannot use it.

`GITHUB_STEP_SUMMARY` is a file whose contents become the run's summary page, rendered as Markdown. The lab prints where it is and appends two lines, then counts the file: `the summary now holds 2 lines`. The important part is that it is **append-only by convention and cumulative across steps** — every step adds to the same file, so a job can build up a table as it goes. Locally it is a file you can read, at `~/.cache/act/<hash>/act/workflow/SUMMARY.md`, which makes it a convenient place to put the few numbers you would otherwise go hunting for in a log. On the hosted service the same file becomes the panel at the top of the run, which is the right home for a test count, a coverage figure or a link to a deployment.

There is a size limit on the summary, a megabyte per step, and exceeding it drops the content with a warning rather than failing the job. Write a summary, not a log.

## What a step knows about where it is

```console runnable
$ yq ".env, .jobs.look.env, .jobs.look.steps[0].env" .github/workflows/ctx.yml
SCOPE: workflow
GREETING: hello
SCOPE: job
SCOPE: step

$ act push -W .github/workflows/ctx.yml 2>/dev/null | grep -E "\| "
[ctx/look]   | github.job is look
[ctx/look]   | github.workflow is ctx
[ctx/look]   | github.event_name is push
[ctx/look]   | github.actor is nektos/act
[ctx/look]   | github.repository is nektos/act
[ctx/look]   | runner.os is Linux
[ctx/look]   | runner.arch is arm64
[ctx/look]   | env.GREETING is hello
[ctx/look]   | env.SCOPE is step
[ctx/look]   | job.status is success
```

Expressions read from **contexts**, which are maps the runner fills in. The lab's `ctx.yml` reads ten values out of four of them, and several answers are worth having in your head.

`github.job` is the job's id in the file, `look`. `github.workflow` is the workflow's `name:`, `ctx`. `github.event_name` is the event that caused the run, `push`.

`github.actor` and `github.repository` are both `nektos/act` here, which is the runner's own stand-in: nothing local knows who you are or what the repository is called, so it answers with its own name. On the service those are the person who triggered the run and the `owner/name` of the repository, and a workflow that builds an image tag or a URL out of them is the common reason a local run produces something that looks wrong but is not.

`runner.os` is `Linux` and `runner.arch` is `arm64` — read from the machine, which is why this one is honest locally. `job.status` is `success` while the job is still running, because it describes the job so far; it becomes interesting only in a step that runs after a failure, which is a later lesson's subject.

The `env` context is the interesting one, because the lab declares `SCOPE` three times — once at the top of the file, once on the job, once on the step — and the step sees `step`. Environment variables are merged with **the narrowest declaration winning**: step, then job, then workflow. `GREETING`, declared only at the top, is visible everywhere. Use the workflow level for things every job needs, the job level for a job's own configuration, and the step level sparingly, because a variable declared on a step is invisible from anywhere else and easy to miss when reading.

## A job hands a value to another job

```console runnable
$ yq ".jobs.pick.outputs" .github/workflows/chain.yml
fruit: ${{ steps.p.outputs.fruit }}
count: ${{ steps.p.outputs.count }}

$ act push -W .github/workflows/chain.yml 2>/dev/null | grep -E "\| |Job succeeded"
[chain/pick]   | pick chose plum
[chain/pick] 🏁  Job succeeded
[chain/use ]   | use got plum times 3
[chain/use ]   | the result of pick was success
[chain/use ] 🏁  Job succeeded
```

Steps pass values through files; jobs pass them through the job's `outputs:` map, because jobs may run on different machines and share nothing at all.

The `pick` job declares two outputs, each an expression reading one of its own step's outputs: `fruit: ${{ steps.p.outputs.fruit }}`. So a value travels in two hops — the step writes to `GITHUB_OUTPUT`, the job's `outputs:` map lifts it from the `steps` context to the job level — and both hops have to be written or the value arrives empty.

The `use` job declares `needs: pick`, and the whole chain shows up in the log: `pick chose plum`, then `use got plum times 3`. `needs:` does two things at once, and conflating them causes confusion later: it **orders** the jobs, and it **grants access** to their outputs. A job that does not declare `needs:` cannot read another job's outputs even if that job has already finished.

`needs.pick.result` is the other half of the context, and prints `success`. The values are `success`, `failure`, `cancelled` and `skipped`, and reading it is how a job reacts to what happened upstream rather than merely waiting for it. Doing anything with that requires `if:`, which is a later lesson in this module.

Two limits are worth knowing before you lean on job outputs. They are strings, and there is a total size limit of a megabyte for a job's outputs, so a large artefact goes in an artifact and not here. And outputs from a **skipped** job are empty rather than absent, which combines with the missing-value rule above into a quiet failure — if an output might not have been produced, check it.

## Running one job

```console runnable
$ act push -W .github/workflows/chain.yml --list 2>/dev/null
Stage  Job ID  Job name  Workflow name  Workflow file  Events
0      pick    pick      chain          chain.yml      push  
1      use     use       chain          chain.yml      push  

$ act push -W .github/workflows/chain.yml --job use 2>/dev/null | grep -E "Job succeeded"
[chain/pick] 🏁  Job succeeded
[chain/use ] 🏁  Job succeeded
```

`act --list` prints the plan: a `Stage` column, the job id, the job name, the workflow and the event. The two jobs are in stages 0 and 1, which is the dependency graph rendered as rows — `use` cannot be in stage 0 because it needs `pick`.

`act push --job use` then does something worth noticing: **both** jobs succeed. The flag selects which job you want, and the runner still has to satisfy its `needs:` to produce the outputs that job reads, so it runs the dependency first. That is the opposite of the previous module's experience with `--job` on an independent job, where exactly one job ran, and the difference is the graph, not the flag.

The practical use is iteration. When a workflow has eight jobs and you are fixing the last one, `--job` runs that job and the minimum necessary to get there, instead of everything. What it cannot do is skip the dependency and feed its outputs in by hand — there is no flag for that, and the workaround is to give the output a default in an expression so the job can be exercised alone.

Repeated use of the flag does not accumulate, incidentally: two `--job` options mean the second one, not both. To run two particular jobs, run the workflow and let the graph sort it out.

## An action you wrote, in your own repository

```console runnable
$ yq ".runs.using, .inputs.who.required, .outputs.said.value" .github/actions/greet/action.yml
composite
true
${{ steps.say.outputs.line }}

$ act push -W .github/workflows/uses.yml > ../host.log 2>&1; echo "exit status $?"
exit status 1

$ grep -E "failed to read .action.yml|Job failed" ../host.log | sed -E "s|/home/learner/.cache/act/[0-9a-f]+/|~/.cache/act/<hash>/|"
[uses/call] failed to read 'action.yml' from action 'call the local action' with path '' of step: lstat ~/.cache/act/<hash>/hostexecutor/.github/actions/greet/action.yml: no such file or directory
[uses/call] 🏁  Job failed

$ act push -W .github/workflows/uses.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > ../bound.log 2>&1; echo "exit status $?"
exit status 0

$ grep -E "^.uses/call." ../bound.log | grep -E "\| |Job succeeded"
[uses/call]   | hello node1
[uses/call]   | the action is finished
[uses/call]   | HELLO NODE1
[uses/call]   | the action is finished
[uses/call]   | quietly it said hello node1
[uses/call]   | loudly it said HELLO NODE1
[uses/call] 🏁  Job succeeded
```

A `uses:` step calls an action, and the simplest action to understand is one in your own repository, referred to by path: `uses: ./.github/actions/greet`. The directory holds an `action.yml`, which is a small contract. `yq` prints the three fields that define it.

`runs.using` is `composite`, meaning the action is itself a list of steps. The alternatives are `node20`, for an action written in JavaScript, and `docker`, for one that runs in a container built from a Dockerfile; composite is the one that needs no toolchain and no build, which makes it the right first choice for anything you would otherwise copy between workflows.

`inputs` declares what callers may pass. `who` is `required: true` with no default, so a caller must supply it; `loudly` has `default: "no"`, so it may be left out. Inside the action the values are read as `${{ inputs.who }}` — a different context from the workflow's `env`, and not the same thing as the `inputs` context of a dispatch trigger.

`outputs.said.value` is `${{ steps.say.outputs.line }}`, which is the same lifting you saw with job outputs: a step inside the action writes to `GITHUB_OUTPUT`, and the action's `outputs:` map raises it to the action's own interface. The caller then reads `steps.<id>.outputs.said` and never needs to know the action's internal step ids.

Now run it, and the first attempt fails. `act push -W .github/workflows/uses.yml` exits 1 with `failed to read 'action.yml' from action 'call the local action' with path '': lstat ~/.cache/act/<hash>/hostexecutor/.github/actions/greet/action.yml: no such file or directory`. Read the path: the runner looked for your action **inside the workspace**, and the workspace is the empty directory from the second section of this lesson. A path-based `uses:` is resolved relative to the workspace, so an empty workspace has no local actions in it. On the service the same thing happens if the checkout step is missing, with the same message.

Add two options and it works. `-P ubuntu-latest=ubuntu:24.04` maps the `runs-on` label to a real image instead of this machine, and `--bind` mounts the directory you are standing in as the workspace rather than copying files into it. Now the workspace is your repository: the action is found, both calls run, and the log shows the action's two steps twice over — `hello node1`, `the action is finished`, then `HELLO NODE1` and `the action is finished` again — followed by the caller reading both outputs, `quietly it said hello node1` and `loudly it said HELLO NODE1`. Exit status 0.

That is the shape of every local-action session in this sandbox: an image for the platform, `--bind` for the workspace. It is slower than running on the machine, because there is a container to create, and it is the only way a path-based `uses:` can resolve. Note what `--bind` implies, though — the container writes into your working tree, as root, so a step that creates a file leaves one behind that you may need to remove. Treat a bound run as a run against your real directory, because it is.

## A record of what this runner supports

```console runnable
$ cat ../tools/record.sh | sed -n "/^act push -W .github.workflows.uses.yml -P/,+1p"
act push -W .github/workflows/uses.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > "$L/uses-image.log" 2>&1
if grep -q "quietly it said hello node1" "$L/uses-image.log"; then b=yes; else b=no; fi

$ sh ../tools/record.sh
step-outputs yes
env-file yes
path-file yes
step-summary yes
job-outputs yes
repository-files no
local-action-here no
local-action-bound yes
```

`tools/record.sh` runs every workflow in the lab and writes one line per feature, each answer taken from a run rather than from a document. The script's last pair of lines is the interesting one: the image-and-bind invocation, and the grep that decides whether it worked.

The record it writes is the honest summary of this lesson:

`step-outputs`, `env-file`, `path-file`, `step-summary` and `job-outputs` are all `yes` — every file-based mechanism in this lesson behaves locally exactly as it does on the service, which is what makes them worth practising here.

`repository-files` is `no`, because the workspace is empty and no checkout is possible.

`local-action-here` is `no` and `local-action-bound` is `yes`, which is the one real difference between this runner and a hosted one, and now a recorded fact rather than a thing you have to remember.

Keep a file like this in any repository where people run workflows locally. It costs one script, it answers "can I test this here?" without an argument, and when a tool changes under you the script's answer changes with it. The next lesson multiplies a job across a matrix of inputs, which is the first feature where the difference between what runs locally and what runs on the service is about the machines rather than the files — and [[delivery]] is where these outputs eventually turn into something published.

```task
id: steps-carry-a-value
title: Hand two values to the next step
goal: |
  `~/lab/github-actions/carrying` holds the lab: a clone `work` with nine workflows, a local action, and an `extra` directory for workflows of your own.

  Write `extra/carry.yml`, triggered by `push`, with one job on `ubuntu-latest` and two steps. The first step needs an `id`, and writes two outputs to the file named by `GITHUB_OUTPUT`: `fruit`, whose value is `plum`, and `names`, a two-line value holding `alice` and `bob`, written with the delimiter form. The second step prints three lines using the `steps` context: the fruit, how many lines the names value has, and the value of an output that was never written, wrapped in brackets so an empty one is still visible.

  Run it, and write four files in the lab directory, not in the clone:

  - `fruit.txt`: the fruit the second step printed;
  - `count.txt`: the number of lines it counted in the names value;
  - `missing.txt`: the bracketed text it printed for the output that does not exist;
  - `status.txt`: act's exit status for the run.
hints:
  - 'A multi-line output is the name, then two less-than signs, then a delimiter of your choosing; the lines that follow are the value, and a line holding only the delimiter ends it.'
  - 'Counting lines inside a step is a command substitution around printf and wc; the expression expands before the shell sees it, so the two-line value arrives as two lines.'
  - 'act echoes the script of each step as well as its output, so a plain grep for your wording matches twice; anchor on the bar that prefixes act output lines first, then cut.'
  - 'An output that was never written is the empty string rather than an error, which is why the brackets are needed to see anything at all.'
checks:
  - name: The first output arrives
    run: 'cd /home/learner/lab/github-actions/carrying && cat fruit.txt'
    expect: "plum"
  - name: The multi-line one arrives whole
    run: 'cd /home/learner/lab/github-actions/carrying && cat count.txt'
    expect: "2"
  - name: And one that was never written is empty
    run: 'cd /home/learner/lab/github-actions/carrying && cat missing.txt'
    expect: "[]"
  - name: The run succeeded all the same
    run: 'cd /home/learner/lab/github-actions/carrying && cat status.txt'
    expect: "0"
setup: |
  STEPS_DIR=/home/learner/lab/github-actions/carrying
  @include shared/steps-start.sh
solution: |
  D=/home/learner/lab/github-actions/carrying
  cd $D/work
  cat > extra/carry.yml <<'YEOF'
  name: carry
  on: push
  jobs:
    carry:
      runs-on: ubuntu-latest
      steps:
        - id: make
          run: |
            echo "fruit=plum" >> $GITHUB_OUTPUT
            {
              echo "names<<ENDNAMES"
              echo "alice"
              echo "bob"
              echo "ENDNAMES"
            } >> $GITHUB_OUTPUT
        - run: |
            echo "fruit is ${{ steps.make.outputs.fruit }}"
            echo "count is $(printf '%s\n' "${{ steps.make.outputs.names }}" | wc -l)"
            echo "missing is [${{ steps.make.outputs.nothing }}]"
  YEOF
  act push -W extra/carry.yml > $D/carry.log 2>&1
  echo $? > $D/status.txt
  say() { grep -E '^\[[^]]+\] +\| ' "$1" | sed -n "s/.*$2//p"; }
  say $D/carry.log "fruit is " > $D/fruit.txt
  say $D/carry.log "count is " > $D/count.txt
  say $D/carry.log "missing is " > $D/missing.txt
```
```task
id: steps-path-boundary
title: Install a program and find out when you can use it
goal: |
  `~/lab/github-actions/tooling` holds the same lab.

  Write `extra/tooling.yml`, triggered by `push`, with one job on `ubuntu-latest` and three steps.

  The first step makes a directory under the home directory, writes a two-line shell program into it that prints how many arguments it was given, makes it executable, and appends the directory to the file named by `GITHUB_PATH`. Still in that first step, call the program by name and print what came back — falling back to the words `not yet` if the call fails.

  The second step calls the program by name again, with two arguments, and prints what it said. The third step appends one line to the file named by `GITHUB_STEP_SUMMARY` and prints how many lines that file holds.

  Write four files in the lab directory:

  - `same.txt`: what the first step printed;
  - `later.txt`: what the second step printed;
  - `summary.txt`: the number of lines the third step counted;
  - `status.txt`: act's exit status.
hints:
  - 'The runner reads the path file after the step ends, so the step that writes it is the one step that cannot use what it added.'
  - 'A command substitution with a fallback is the call, two pipes, then echo of the words you want when it fails.'
  - 'The summary file is appended to, not overwritten, and it already exists when the job starts.'
  - 'Anchor your extraction on the bar that prefixes act output lines, because act echoes each step script as well as running it.'
checks:
  - name: The step that added the directory cannot use it
    run: 'cd /home/learner/lab/github-actions/tooling && cat same.txt'
    expect: "not yet"
  - name: The next step can
    run: 'cd /home/learner/lab/github-actions/tooling && cat later.txt'
    expect: "the tool counted 2"
  - name: The summary took the line
    run: 'cd /home/learner/lab/github-actions/tooling && cat summary.txt'
    expect: "1"
  - name: And nothing failed
    run: 'cd /home/learner/lab/github-actions/tooling && cat status.txt'
    expect: "0"
setup: |
  STEPS_DIR=/home/learner/lab/github-actions/tooling
  @include shared/steps-start.sh
solution: |
  D=/home/learner/lab/github-actions/tooling
  cd $D/work
  cat > extra/tooling.yml <<'YEOF'
  name: tooling
  on: push
  jobs:
    tool:
      runs-on: ubuntu-latest
      steps:
        - run: |
            mkdir -p $HOME/toolbin
            printf '%s\n' '#!/bin/sh' 'echo the tool counted $#' > $HOME/toolbin/counter
            chmod +x $HOME/toolbin/counter
            echo "$HOME/toolbin" >> $GITHUB_PATH
            echo "the same step says $(counter a b 2>/dev/null || echo not yet)"
        - run: echo "the later step says $(counter a b)"
        - run: |
            echo "one line of summary" >> $GITHUB_STEP_SUMMARY
            echo "the summary holds $(wc -l < $GITHUB_STEP_SUMMARY) lines"
  YEOF
  act push -W extra/tooling.yml > $D/tooling.log 2>&1
  echo $? > $D/status.txt
  say() { grep -E '^\[[^]]+\] +\| ' "$1" | sed -n "s/.*$2//p"; }
  say $D/tooling.log "the same step says " > $D/same.txt
  say $D/tooling.log "the later step says " > $D/later.txt
  grep -E '^\[[^]]+\] +\| ' $D/tooling.log | sed -n 's/.*the summary holds \([0-9]*\) lines/\1/p' > $D/summary.txt
```
```task
id: steps-two-jobs
title: Carry a number into a second job
goal: |
  `~/lab/github-actions/handing` holds the same lab.

  Write `extra/handing.yml`, triggered by `push`, with two jobs on `ubuntu-latest`. The first, `measure`, has a step with an `id` that writes the output `size` with the value `7`, and declares a job-level output of its own that lifts it out of the `steps` context. The second, `report`, declares that it needs the first, and has two steps: one printing the size it received, one printing the first job's result.

  Run the whole workflow, list it, then run only the second job. Write four files in the lab directory:

  - `value.txt`: the size the second job printed;
  - `result.txt`: the result it printed for the first job;
  - `stages.txt`: how many distinct stages the listing shows;
  - `onejob.txt`: how many jobs succeeded when you asked for the second one alone.
hints:
  - 'A step writes to the output file; the job then needs an outputs map of its own whose value is an expression reading that step by its id.'
  - 'The listing has a header line and a stage column; count the distinct values below the header.'
  - 'Asking for one job still satisfies what it needs, because the outputs it reads have to come from somewhere.'
  - 'Counting the jobs that finished is a grep for the line act prints when a job succeeds.'
checks:
  - name: The number crossed the job boundary
    run: 'cd /home/learner/lab/github-actions/handing && cat value.txt'
    expect: "7"
  - name: And so did the upstream result
    run: 'cd /home/learner/lab/github-actions/handing && cat result.txt'
    expect: "success"
  - name: The dependency put them in two stages
    run: 'cd /home/learner/lab/github-actions/handing && cat stages.txt'
    expect: "2"
  - name: So asking for one job ran two
    run: 'cd /home/learner/lab/github-actions/handing && cat onejob.txt'
    expect: "2"
setup: |
  STEPS_DIR=/home/learner/lab/github-actions/handing
  @include shared/steps-start.sh
solution: |
  D=/home/learner/lab/github-actions/handing
  cd $D/work
  cat > extra/handing.yml <<'YEOF'
  name: handing
  on: push
  jobs:
    measure:
      runs-on: ubuntu-latest
      outputs:
        size: ${{ steps.m.outputs.size }}
      steps:
        - id: m
          run: echo "size=7" >> $GITHUB_OUTPUT
    report:
      needs: measure
      runs-on: ubuntu-latest
      steps:
        - run: echo "the size was ${{ needs.measure.outputs.size }}"
        - run: echo "the result was ${{ needs.measure.result }}"
  YEOF
  act push -W extra/handing.yml > $D/all.log 2>&1
  say() { grep -E '^\[[^]]+\] +\| ' "$1" | sed -n "s/.*$2//p"; }
  say $D/all.log "the size was " > $D/value.txt
  say $D/all.log "the result was " > $D/result.txt
  act push -W extra/handing.yml --list 2>/dev/null | awk 'NR > 1 && NF { print $1 }' | sort -u | wc -l > $D/stages.txt
  act push -W extra/handing.yml --job report > $D/one.log 2>&1
  grep -c "Job succeeded" $D/one.log > $D/onejob.txt
```
```task
id: steps-local-action
title: Write an action and make the runner find it
goal: |
  `~/lab/github-actions/ownaction` holds the same lab.

  Write a composite action of your own at `.github/actions/shout/action.yml`. It takes one required input, `word`, and declares one output, `shouted`, whose value comes from a step inside the action that writes the word in capitals to the output file. Then write `extra/shouting.yml`, triggered by `push`, whose single job calls the action with the word `plum` and prints the output it got back.

  Run that workflow twice: once as it is, and once with `ubuntu:24.04` standing in for the `ubuntu-latest` label, without pulling, and with the working directory bound as the workspace. Write four files in the lab directory:

  - `hostexit.txt`: act's exit status for the first run;
  - `boundexit.txt`: its exit status for the second;
  - `said.txt`: the capitalised word the workflow printed in the run that worked;
  - `why.txt`: how many lines of the first run's log report that the action file could not be read.
hints:
  - 'An action referred to by a path is looked for inside the workspace, and the workspace on this runner is empty.'
  - 'The option that maps a label to an image is the same one the previous module used to pin a platform, and it wants telling not to pull.'
  - 'The second option mounts the directory you are standing in as the workspace instead of copying files into it.'
  - 'tr with two ranges turns a lower-case word into an upper-case one.'
checks:
  - name: The runner cannot find a local action in an empty workspace
    run: 'cd /home/learner/lab/github-actions/ownaction && cat hostexit.txt'
    expect: "1"
  - name: It can when the workspace is your directory
    run: 'cd /home/learner/lab/github-actions/ownaction && cat boundexit.txt'
    expect: "0"
  - name: And the action hands its output back
    run: 'cd /home/learner/lab/github-actions/ownaction && cat said.txt'
    expect: "PLUM"
  - name: The first failure said which file was missing
    run: 'cd /home/learner/lab/github-actions/ownaction && cat why.txt'
    expect: "1"
setup: |
  STEPS_DIR=/home/learner/lab/github-actions/ownaction
  @include shared/steps-start.sh
solution: |
  D=/home/learner/lab/github-actions/ownaction
  cd $D/work
  mkdir -p .github/actions/shout
  cat > .github/actions/shout/action.yml <<'YEOF'
  name: shout
  description: shout a word back
  inputs:
    word:
      description: the word to shout
      required: true
  outputs:
    shouted:
      description: the word in capitals
      value: ${{ steps.up.outputs.loud }}
  runs:
    using: composite
    steps:
      - id: up
        shell: bash
        run: echo "loud=$(echo '${{ inputs.word }}' | tr 'a-z' 'A-Z')" >> $GITHUB_OUTPUT
  YEOF
  cat > extra/shouting.yml <<'YEOF'
  name: shouting
  on: push
  jobs:
    call:
      runs-on: ubuntu-latest
      steps:
        - id: s
          uses: ./.github/actions/shout
          with:
            word: plum
        - run: echo "it shouted ${{ steps.s.outputs.shouted }}"
  YEOF
  act push -W extra/shouting.yml > $D/host.log 2>&1
  echo $? > $D/hostexit.txt
  act push -W extra/shouting.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > $D/bound.log 2>&1
  echo $? > $D/boundexit.txt
  say() { grep -E '^\[[^]]+\] +\| ' "$1" | sed -n "s/.*$2//p"; }
  say $D/bound.log "it shouted " > $D/said.txt
  grep -c "failed to read 'action.yml'" $D/host.log > $D/why.txt
```

```quiz
id: steps-same-step-env
question: "A step appends `TOKEN_NAME=release` to the file named by `GITHUB_ENV` and, three lines later in the same `run:` block, prints the variable. The print comes out empty. Why?"
options:
  - id: a
    text: "The runner applies the file after the step finishes, so the variable exists for later steps and not for this one"
    correct: true
  - id: b
    text: "An append needs a newline before it, and without one the first variable in the file is lost"
  - id: c
    text: "The variable has to be declared in an `env:` block before the file can set it"
  - id: d
    text: "Variables written to that file are only readable through the `env` context, never as shell variables"
explanation: |
  The environment file is a message to the runner, not a change to the running shell. The step appends lines; the runner reads the file when the step ends and applies the variables to every step that follows. So the writing step is the one step in the job that cannot see what it wrote — and the fix is almost always to stop trying: a value a step needs for itself is a plain shell variable, in the same script, costing nothing. Write to the file only for values that must cross a step boundary, and remember that once they do cross they are visible to everything after them, including actions you did not write. Two details go with this. A value with newlines needs the delimiter form, name then two less-than signs then a delimiter, exactly as with step outputs, and a delimiter that could appear inside the value is an injection waiting to happen. And a variable set this way can be read both as a shell variable and through the `env` context in a later step; the two are the same value, and the difference is only when the substitution happens — the context is substituted into your script before the shell sees it, the shell variable while it runs.
```
```quiz
id: steps-empty-workspace
question: "A first workflow has one job whose only step runs the project's test command. It fails with a message about the file not existing, and the repository plainly contains it. What is missing?"
options:
  - id: a
    text: "A checkout step: a runner starts with an empty workspace and puts nothing in it until a step does"
    correct: true
  - id: b
    text: "A `working-directory` on the step, since the job starts in the runner's home directory rather than the repository"
  - id: c
    text: "Permission for the job to read the repository, which `permissions: contents: read` grants"
  - id: d
    text: "The `fetch-depth` setting, because the default shallow checkout omits files that have not changed recently"
explanation: |
  A runner is a clean machine with a workspace directory and a token, and your repository is not in it. Checking out is a step you write, conventionally the first one — `uses: actions/checkout@v4` — and leaving it out gives exactly this failure: the step runs, in a real shell, in an empty directory, and the command cannot find what it is looking for. This is the single most common mistake in a first workflow, and the reason it is confusing is that every example you have read includes the checkout without drawing attention to it. The useful generalisation is that the workspace is not your repository; it is scratch space the runner cleans between jobs. Everything in it was put there by a step, whether checked out, downloaded as an artifact from an earlier job, or written. The same rule explains a failure that looks unrelated: an action referred to by a path, like `uses: ./.github/actions/thing`, is resolved inside the workspace, so without a checkout the runner reports that it cannot read the action's `action.yml` — the action is in your repository, and the repository is not there yet.
```
```quiz
id: steps-missing-output
question: "A step reads `${{ steps.build.outputs.tag }}` into a command, but that step never wrote `tag` because an earlier branch of its script was taken. What does the run do?"
options:
  - id: a
    text: "It substitutes the empty string and runs the command with a flag missing its value"
    correct: true
  - id: b
    text: "It fails the step with an error naming the output that does not exist"
  - id: c
    text: "It leaves the expression in place as text, so the command receives the braces literally"
  - id: d
    text: "It skips the step, since a step whose expressions cannot be resolved is treated as not applicable"
explanation: |
  Expressions do not fail on a missing value. An output that was never written, a context key that does not exist, a job output from a job that was skipped — all of them become the empty string, which is then substituted into your command before the shell sees it. What happens next depends entirely on the command: a tag flag with no argument may consume the next word, a path may become the current directory, a comparison may quietly succeed. Nothing in the log says a value was missing, because as far as the runner is concerned nothing went wrong. The habit worth building is to treat any value that might not have been produced as needing a check — an `if:` on the step that guards against the empty string, or a line of shell at the top of the script that fails loudly when the variable is empty. The second habit is to make the producing step unconditional where you can: a step that writes its output on every path, even as an empty marker you then test for, is far easier to reason about than one whose outputs depend on which branch of its own script ran.
```
```quiz
id: steps-job-outputs-hops
question: "A job writes `version=2.1` to its step's output file, and a dependent job reads `needs.build.outputs.version` and gets nothing. The dependency is declared and the first job succeeded. What was left out?"
options:
  - id: a
    text: "The first job's own `outputs:` map, which has to lift the step's output to the job level"
    correct: true
  - id: b
    text: "An `id` on the step, without which the value is written but cannot be addressed at all"
  - id: c
    text: "The `needs` context has to be listed in the second job's `env:` before its values can be read"
  - id: d
    text: "Job outputs are only available to jobs in the next stage, so a third job is needed in between"
explanation: |
  A value travels between jobs in two hops, and only the first one is obvious. The step writes `name=value` to the file named by `GITHUB_OUTPUT`, which makes it available as `steps.<id>.outputs.<name>` **inside that job**. Crossing the job boundary needs the job's own `outputs:` map, each entry an expression reading the step context: `version: ${{ steps.build.outputs.version }}`. Miss that map and the dependent job reads an output that was never declared, which — by the rule that expressions do not fail — is the empty string rather than an error. The step does also need an `id`, since the map has to name it, so an answer that stops there is not wrong so much as incomplete; the thing missing in this case is the lifting. Two limits are worth remembering once it works. Job outputs are strings with a total size limit of about a megabyte, so anything larger belongs in an artifact. And the outputs of a skipped job are empty rather than absent, which is the same quiet failure in a different disguise — if a job might be skipped, the job that reads it should check what it got.
```
