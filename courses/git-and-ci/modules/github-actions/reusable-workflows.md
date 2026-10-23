---
id: reusable-workflows
title: "Reusable workflows and composite actions"
summary: "Two things factor duplication out of a pipeline, and they are not interchangeable: a composite action packages steps behind typed-looking string inputs and lifted outputs, and a reusable workflow packages whole jobs behind `on: workflow_call` with typed inputs, declared outputs and declared secrets. This lesson builds both locally, calls them, watches an output travel four hops to `needs.call.outputs`, and finds the asymmetry that matters in this sandbox — a reusable-workflow reference resolves without a checkout while a path-based action does not. Then it measures what the runner refuses to check: a missing required input, a missing required secret and a `run` step with no shell all run green, so `actionlint` and a checker over the metadata are what actually hold the contract."
minutes: 115
objectives:
  - "Write a composite action with a required input, a default and an output, and read that output from the calling job"
  - "Explain why every `run` step in a composite action has to name a `shell`, and why an action input is always a string"
  - "Declare a callable workflow with typed inputs, declared outputs and required secrets"
  - "Call a local reusable workflow with `with:` and `secrets:`, and read its result through `needs.<job>.outputs`"
  - "Say why a path-based action reference needs a checkout where a reusable-workflow reference does not"
  - "Pass secrets by name and with `secrets: inherit`, and say what each hands over"
  - "Name the contract violations this runner executes green, and which of them `actionlint` catches"
  - "Point `act --workflows` at a file or a directory, and predict what duplicate job ids and one invalid file do"
sources:
  - title: "Reusing workflows"
    url: https://docs.github.com/en/actions/using-workflows/reusing-workflows
  - title: "Creating a composite action"
    url: https://docs.github.com/en/actions/creating-actions/creating-a-composite-action
  - title: "Metadata syntax for GitHub Actions"
    url: https://docs.github.com/en/actions/creating-actions/metadata-syntax-for-github-actions
resources:
  - title: "Workflow syntax: jobs.<job_id>.uses"
    url: https://docs.github.com/en/actions/using-workflows/workflow-syntax-for-github-actions#jobsjob_iduses
    kind: docs
    note: "The exact list of keys a calling job may have, which is shorter than most people expect."
  - title: "actionlint checks"
    url: https://github.com/rhysd/actionlint/blob/main/docs/checks.md
    kind: docs
    note: "Which of the rules in this lesson the linter already knows, under the names it prints in brackets."
  - title: "act: usage"
    url: https://nektosact.com/usage/index.html
    kind: tool
    note: "How the runner finds workflows, and what it does with a directory that contains a file it cannot parse."
---

## Two ways to stop repeating yourself

By the time a repository has a dozen workflows, the same five steps appear in all of them: check out, set up a toolchain, restore a cache, run a build, upload a report. There are two ways to say those five steps once, and choosing between them is the whole of this lesson.

A **composite action** factors out *steps*. It is a directory with an `action.yml` in it, and a job that says `uses:` runs its steps as if they had been written inline — in the same job, on the same runner, in the same workspace.

A **reusable workflow** factors out *jobs*. It is a workflow file with `on: workflow_call`, and a calling job that says `uses:` does not run steps at all; it hands the whole job over, and the called workflow's jobs run as jobs of their own.

So the question is not which is newer or nicer. It is whether the thing you are factoring out is a sequence inside one job, or a job — along with its `runs-on`, its services, its own matrix and its own outputs.

## A composite action

```console runnable
$ cat .github/actions/pack/action.yml
name: pack
description: Builds one line out of a name and a count.
inputs:
  who:
    description: who the line is about
    required: true
  times:
    description: how many of them
    required: false
    default: "1"
outputs:
  line:
    description: the line this action built
    value: ${{ steps.make.outputs.line }}
runs:
  using: composite
  steps:
    - id: make
      shell: bash
      run: |
        out="hello ${{ inputs.who }} x${{ inputs.times }}"
        echo "line=$out" >> "$GITHUB_OUTPUT"
        echo "composite step one made $out"
    - shell: bash
      run: echo "composite step two reads ${{ steps.make.outputs.line }}"

$ act push -W .github/workflows/useaction.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind 2>/dev/null | grep -E '^.useaction/go. +\| '
[useaction/go]   | composite step one made hello world x3
[useaction/go]   | composite step two reads hello world x3
[useaction/go]   | the job got [hello world x3]

$ act push -W .github/workflows/nested.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind 2>/dev/null | grep -E '^.nested/go. +\| '
[nested/go]   | inner says from-outer
[nested/go]   | outer done
```

`action.yml` is metadata, not a workflow: `inputs`, `outputs`, and a `runs` block that says `using: composite` and lists steps. Four details in that file do the work.

`inputs` declares `who` as `required: true` and `times` with `default: "1"`, and the steps read them as `inputs.who` and `inputs.times`. There is no `type` here — more on that below.

Every `run` step names a `shell`. In a workflow that key is optional, because the job has a default; in a composite action it is mandatory, and a step without it is rejected by GitHub. Nothing about the error message makes this obvious the first time, so it is worth memorising: in an action, every script step says which shell runs it.

The output travels in two hops, exactly as a job output does. The step writes `line=…` to the file named by `GITHUB_OUTPUT`, which makes it `steps.make.outputs.line` inside the action; then the action's own `outputs:` block lifts it with `value: ${{ steps.make.outputs.line }}`. The calling job reads it as `steps.p.outputs.line` — the id of the step that used the action, not the id of the step inside it. Miss the `outputs:` block and the caller gets the empty string, with no error anywhere.

And a composite action can use another local action: `outer` has a step that says `uses: ./.github/actions/inner`, and the run prints `inner says from-outer` before `outer done`. Composition works, with the documented nesting limit of ten.

## Why one of them needs a checkout and the other does not

```console runnable
$ act push -W .github/workflows/useaction.yml 2>&1 | grep -E "Failure - Main|failed to read .action.yml." | sed -E "s|/home/learner/.cache/act/[0-9a-f]+/|~/.cache/act/<hash>/|" | head -2
[useaction/go]   ❌  Failure - Main ./.github/actions/pack [20.125µs]
[useaction/go] failed to read 'action.yml' from action './.github/actions/pack' with path '' of step: lstat ~/.cache/act/<hash>/hostexecutor/.github/actions/pack/action.yml: no such file or directory

$ act push -W .github/workflows/caller.yml --secret-file ../secrets.env 2>/dev/null | grep -E "Job succeeded"
[call/called/build] 🏁  Job succeeded
[caller/after] 🏁  Job succeeded
```

Run the same workflow on this sandbox's default executor and the action reference fails: `failed to read 'action.yml' from action './.github/actions/pack'`, looking inside the job's workspace, which — as the previous lesson established — is empty until a step puts something in it. A path-based `uses:` is resolved **in the workspace**, so on a hosted runner it needs `actions/checkout` to have run first, and in this sandbox it needs an image and `--bind` so that the workspace is the repository.

The reusable workflow is different. `caller.yml` runs with no image, no `--bind` and no checkout, and both jobs succeed. A `uses: ./.github/workflows/called.yml` is resolved by the runner **before any job starts**, out of the repository at the ref that triggered the run — which is why the file has to be committed, why a branch that has not got it cannot call it, and why no checkout is involved.

Keep the asymmetry in mind when a local run fails: an action reference that cannot be read is almost always a missing checkout, and a workflow reference that cannot be read is almost always a path or a ref.

## Declaring a callable workflow

```console runnable
$ yq ".on.workflow_call.inputs" .github/workflows/called.yml
target:
  description: where this build is for
  required: true
  type: string
loud:
  description: whether to shout about it
  required: false
  type: boolean
  default: false
count:
  description: how many times
  required: false
  type: number
  default: 2

$ yq ".on.workflow_call.secrets, .on.workflow_call.outputs" .github/workflows/called.yml
deploy_token:
  description: the token the deploy would use
  required: true
report:
  description: what the build says it did
  value: ${{ jobs.build.outputs.report }}

$ act workflow_call -W .github/workflows/called.yml --list 2>/dev/null
Stage  Job ID  Job name  Workflow name  Workflow file  Events       
0      build   build     called         called.yml     workflow_call

$ act push -W .github/workflows/called.yml --list 2>/dev/null
Stage  Job ID  Job name  Workflow name  Workflow file  Events

$ act push -W .github/workflows/called.yml --secret-file ../secrets.env 2>&1 | tail -1
Error: Could not find any stages to run. View the valid jobs with `act --list`. Use `act --help` to find how to filter by Job ID/Workflow/Event Name
```

`on: workflow_call` takes three blocks, and this is the one place in Actions where inputs are genuinely typed. `target` is `type: string` and `required: true`; `loud` is `type: boolean` with `default: false`; `count` is `type: number` with `default: 2`. The other two blocks are the contract's other halves: `outputs`, each with a `value:` expression reading a job output, and `secrets`, each declared by name and optionally `required`.

The event name matters for running it. `act workflow_call --list` shows the job, with `workflow_call` in the events column. Ask for the same file under `push` and the table is empty, and a run of it reports `Could not find any stages to run` — the runner filters by event name even though, as lesson one of this module showed, it ignores the filters inside the event. A callable workflow is not triggered by anything; something calls it. So the way to exercise one locally is through a caller, which is the next block.

## Calling it

```console runnable
$ cat .github/workflows/caller.yml
name: caller
on: push
jobs:
  call:
    uses: ./.github/workflows/called.yml
    with:
      target: staging
      loud: true
      count: 5
    secrets:
      deploy_token: ${{ secrets.LAB_DEPLOY }}
  after:
    runs-on: ubuntu-latest
    needs: call
    steps:
      - run: echo "the report was [${{ needs.call.outputs.report }}]"

$ act push -W .github/workflows/caller.yml --list 2>/dev/null
Stage  Job ID  Job name  Workflow name  Workflow file  Events
0      call    call      caller         caller.yml     push  
1      after   after     caller         caller.yml     push  

$ act push -W .github/workflows/caller.yml --secret-file ../secrets.env 2>/dev/null | grep -E " \| "
[call/called/build]   | target is [staging]
[call/called/build]   | loud is true
[call/called/build]   | count is 5
[call/called/build]   | secret length 8
[caller/after]   | the report was [built staging]
```

A calling job is a short list: `uses`, `with`, `secrets`, and optionally `name`, `needs`, `if` and `permissions`. No `runs-on`, because the called workflow's jobs bring their own, and no `steps`, because the job is not running steps.

Two things in the output are worth reading slowly. The log prefix is `call/called/build` — the calling job, the called workflow, the job inside it — and `caller/after` for the ordinary job that follows. And `--list` shows two rows, `call` in stage 0 and `after` in stage 1: the plan is the caller's, and the called workflow's jobs are not in it. A reusable workflow that contains five jobs is still one node in its caller's graph.

The output makes four hops: the step writes `report=built staging` to `GITHUB_OUTPUT`; the called job lifts it in its `outputs:` map; the called workflow lifts that in `on.workflow_call.outputs` with `value: ${{ jobs.build.outputs.report }}`; and the caller reads `needs.call.outputs.report`. Any hop you leave out produces the empty string rather than an error, so when a value arrives empty, count the hops.

## Defaults, and passing secrets

```console runnable
$ yq ".jobs.call" .github/workflows/defaults.yml
uses: ./.github/workflows/called.yml
with:
  target: dev
secrets:
  deploy_token: ${{ secrets.LAB_DEPLOY }}

$ act push -W .github/workflows/defaults.yml --secret-file ../secrets.env 2>/dev/null | grep -E " \| "
[call/called/build]   | target is [dev]
[call/called/build]   | loud is false
[call/called/build]   | count is 2
[call/called/build]   | secret length 8

$ yq ".jobs.call.secrets" .github/workflows/inherit.yml
inherit

$ act push -W .github/workflows/inherit.yml --secret-file ../secrets.env 2>/dev/null | grep -E " \| "
[call/called/build]   | target is [prod]
[call/called/build]   | loud is false
[call/called/build]   | count is 2
[call/called/build]   | secret length 7
```

`defaults.yml` passes only `target`, and the run prints `loud is false` and `count is 2` — the declared defaults, applied by the runner. Notice that both arrive in the log as text. The types in `workflow_call.inputs` are checked at the boundary; they do not survive into a shell, where everything is a string anyway.

`inherit.yml` replaces the `secrets:` map with the single word `inherit`. The secret file in this lab holds two entries — one called `LAB_DEPLOY` and one called `deploy_token` — and the lengths in the two runs say which value arrived: eight characters when the caller mapped `deploy_token: ${{ secrets.LAB_DEPLOY }}` explicitly, seven when `inherit` matched the caller's own `deploy_token` by name. That is the whole mechanism: `inherit` passes the caller's secret context through, and matching happens on the name.

It is also the reason to think before writing it. An explicit map is a list of exactly what this call may use, and reviewing a workflow means reading that list; `inherit` hands over the calling workflow's secrets as a set, which is fine for a called workflow in the same repository and is a much larger promise when the callee lives somewhere else.

## What the runner does not check

```console runnable
$ act push -W extra/noinput.yml --secret-file ../secrets.env 2>/dev/null | grep -E " \| |Job succeeded"
[call/called/build]   | target is []
[call/called/build]   | loud is false
[call/called/build]   | count is 2
[call/called/build]   | secret length 8
[call/called/build] 🏁  Job succeeded

$ act push -W extra/nosecret.yml --secret-file ../secrets.env 2>/dev/null | grep -E " \| |Job succeeded"
[call/called/build]   | target is [dev]
[call/called/build]   | loud is false
[call/called/build]   | count is 2
[call/called/build]   | secret length 0
[call/called/build] 🏁  Job succeeded

$ act push -W extra/usenoshell.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind 2>/dev/null | grep -E ' \| |Job succeeded'
[usenoshell/go]   | this step never says which shell runs it
[usenoshell/go] 🏁  Job succeeded

$ act push -W extra/usetyped.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind 2>/dev/null | grep -E '^.usetyped/go. +\| '
[usetyped/go]   | flag is [false] and the negation is [false]
[usetyped/go]   | flag is [true] and the negation is [false]
```

Three defects, three green runs.

`extra/noinput.yml` omits `target`, which the called workflow declares as required. The run succeeds and prints `target is []` — the expression resolved to the empty string, as expressions always do, and the build happily built nothing. On GitHub this is an error before any job starts.

`extra/nosecret.yml` omits the required secret. The run succeeds and prints `secret length 0`. A step that used that token to authenticate would have failed later, somewhere less obvious, with a message about credentials rather than about the call.

`extra/usenoshell.yml` uses a composite action whose only step has no `shell:`. GitHub rejects the action; this runner guesses a shell and prints the line.

Then the input types. `extra/typed/action.yml` declares `type: boolean` on an input and gives it `default: false`, and the run prints `flag is [false] and the negation is [false]` — and prints the same negation when the caller passes `true`. Action inputs are strings: `type` is not part of the action metadata schema, the word `false` arrives as a four-character string, and a non-empty string is truthy, so negating it is false either way. The rule that follows is worth keeping: in a composite action, compare an input to a string — `if: inputs.flag == 'true'` — and never rely on its truthiness. Typed inputs exist in `workflow_call`, and nowhere else.

What a green local run of a call therefore proves is that the steps work. It does not prove that the call is well formed, and the three runs above are the demonstration.

## What the linter does check

```console runnable
$ actionlint extra/noinput.yml 2>&1 | head -1
extra/noinput.yml:5:11: input "target" is required by "./.github/workflows/called.yml" reusable workflow [workflow-call]

$ actionlint extra/nosecret.yml 2>&1 | head -1
extra/nosecret.yml:5:11: secret "deploy_token" is required by "./.github/workflows/called.yml" reusable workflow [workflow-call]

$ actionlint extra/extrainput.yml 2>&1 | head -1
extra/extrainput.yml:8:7: input "nosuch" is not defined in "./.github/workflows/called.yml" reusable workflow. defined inputs are "count", "loud", "target" [workflow-call]

$ actionlint extra/wrongout.yml 2>&1 | head -1
extra/wrongout.yml:14:30: property "reprot" is not defined in object type {report: string} [expression]

$ actionlint broken/both.yml 2>&1 | head -1
broken/both.yml:8:5: when a reusable workflow is called with "uses", "steps" is not available. only following keys are allowed: "name", "uses", "with", "secrets", "needs", "if", and "permissions" in job "call" [syntax-check]

$ actionlint extra/noshell/action.yml 2>&1 | head -1
extra/noshell/action.yml:1:1: "jobs" section is missing in workflow [syntax-check]
```

`actionlint` reads local reusable workflows and compares the call against the callee, which covers most of what the runner skipped: the missing required input, the missing required secret, an input the callee does not declare — with the defined names listed — a typo in an output property, reported against the object type `{report: string}`, and the shape rule, which names every key a calling job may have.

The last line is the limit. Point it at an `action.yml` and it reports that the `jobs` section is missing, because it lints workflows and an action is not one. So the composite-action rules — a shell on every script step, an `outputs` value that names a step that exists, an input pretending to have a type — have no linter here. That is the gap the next block fills.

## A checker for the rest

```console runnable
$ python3 ../tools/reuse.py action .github/actions/pack; echo "exit status $?"
problems: 0
exit status 0

$ python3 ../tools/reuse.py action extra/noshell; echo "exit status $?"
shell: step 1 of extra/noshell/action.yml runs a script with no shell
problems: 1
exit status 1

$ python3 ../tools/reuse.py action extra/typed
input: flag names a type, and an action input is always a string
problems: 1

$ python3 ../tools/reuse.py workflow .github/workflows/caller.yml
problems: 0

$ python3 ../tools/reuse.py workflow extra/noinput.yml
input: call does not pass target which ./.github/workflows/called.yml requires
problems: 1

$ python3 ../tools/reuse.py workflow extra/wrongout.yml
output: ./.github/workflows/called.yml does not declare reprot, which a later job reads
problems: 1

$ python3 ../tools/reuse.py workflow broken/both.yml
secret: call does not pass deploy_token which ./.github/workflows/called.yml requires
shape: call calls a workflow, so it cannot have steps or runs-on
problems: 2
```

`tools/reuse.py` has two modes. `action` reads an `action.yml`: every composite `run` step must name a shell, every `uses: ./…` inside it must point at a directory that has an `action.yml`, every declared output's `value` must reference a step id the action actually has, and an input that names a `type` is reported, since that key does nothing. `workflow` reads a workflow: for every job that calls a local workflow it checks that the file exists and is callable, that every required input and secret is supplied, that nothing undeclared is passed, that the job has no `steps` or `runs-on`, and that every `needs.<job>.outputs.<name>` the file reads is a name the callee declares.

Both print one line per problem and a `problems:` count, and exit 1 when the count is not zero — the shape that makes a tool usable from a pipeline. On `broken/both.yml` it finds two problems, because that file has the shape error *and* a missing secret, which is a fair description of a file nobody has ever run.

A checker like this is twenty minutes of work and it closes the gap between what you can run locally and what the hosted service enforces. Where the linter already covers a rule, let it; where it does not, the alternative to your own check is finding out on the hosted runner.

## Pointing the runner at files

```console runnable
$ act push -W .github/workflows/ --list 2>&1 | grep -v level=info
Stage  Job ID  Job name  Workflow name  Workflow file   Events
0      call    call      caller         caller.yml      push  
0      call    call      defaults       defaults.yml    push  
0      call    call      inherit        inherit.yml     push  
0      call    call      matrixcall     matrixcall.yml  push  
0      go      go        nested         nested.yml      push  
0      go      go        useaction      useaction.yml   push  
1      after   after     caller         caller.yml      push  

Detected multiple jobs with the same job name, use `-W` to specify the path to the specific workflow.

$ act push -W broken/ --list 2>&1 | grep -v level=info | head -3
Error: workflow is not valid. 'both.yml': Line: 5 Column 5: Failed to match job-factory: Line: 5 Column 5: Unknown Property uses
Line: 6 Column 5: Unknown Property with
Line: 5 Column 5: Failed to match workflow-job: Line: 8 Column 5: Unknown Property steps
```

`--workflows` takes a file or a directory. A directory loads everything in it: seven rows here, with `call`, `call`, `call`, `call`, `go` and `go` in stage 0 and `after` in stage 1, and a warning that several jobs share a name. That warning matters because `--job` takes a job id, so with duplicates it can no longer mean one thing — the fix is the one the warning gives, a `-W` naming the single file.

And one file the runner cannot parse refuses the whole directory: `broken/both.yml` has `uses` and `steps` in one job, and the schema error names the properties it could not match rather than the file's intent. That is why this lab keeps its one invalid file in a directory of its own. In a real repository you do not get that choice, which is a good argument for `actionlint` in a hook: it reports the file and the reason, where the runner reports a schema mismatch and then runs nothing at all.

## A contract you can run

```console runnable
$ cat ../tools/cases.txt
workflow .github/workflows/caller.yml 0
workflow .github/workflows/defaults.yml 0
workflow .github/workflows/inherit.yml 0
workflow extra/noinput.yml 1
workflow extra/nosecret.yml 1
workflow extra/extrainput.yml 1
workflow extra/wrongout.yml 1
action .github/actions/pack 0
action .github/actions/outer 0
action extra/noshell 1
action extra/typed 1

$ sh ../tools/contract.sh; echo "suite exit status $?"
11 of 11 as the table says
suite exit status 0

$ yq -i 'del(.jobs.call.with.target)' .github/workflows/defaults.yml

$ sh ../tools/contract.sh; echo "suite exit status $?"
disagrees: workflow .github/workflows/defaults.yml wanted 0 got 1
10 of 11 as the table says
suite exit status 1

$ git checkout -- .github/workflows/defaults.yml

$ sh ../tools/contract.sh
11 of 11 as the table says
```

`tools/cases.txt` pins a problem count per file, and the zeroes carry as much weight as the ones: `caller.yml 0` says this call is complete, and the line fails the moment it is not. Eleven of eleven, exit status 0.

Then the drift: `yq -i 'del(.jobs.call.with.target)'` removes one input from one caller — the kind of edit that happens when a required input is renamed and one call site is missed. The suite names the file, says `wanted 0 got 1`, reports ten of eleven and exits 1. `git checkout` restores it.

Run that suite in the hook from [[ci-fundamentals]] and a broken call never reaches a runner at all, which is the best place to catch it: the arithmetic of a contract check is cheap, and the alternative is a queued job that fails after the thing it was supposed to deploy has already been tagged.

The next lesson turns the same scrutiny on permissions and on the references themselves: what a workflow is allowed to do with the token it is given, and why an action pinned to a tag is a different promise from one pinned to a commit. [[testing-in-pipelines]] then puts these pieces to work, where the reusable workflow that runs the suite is called by every repository that has to pass it.

```task
id: reuse-compose-an-action
title: Package three steps behind one input
goal: |
  `~/lab/github-actions/packing` holds the lab: a clone `work` with workflows, local actions under `.github/actions`, an `extra` directory, and `../tools` holding the reuse checker.

  Write a composite action in `.github/actions/stamp`. It takes `label`, which is required, and `mark`, which is optional and defaults to a single hyphen. Its first step has an id and builds `label` followed by `mark` into a step output called `stamp`; its second step prints the word `inner` and that same output, read back out of the first step. The action declares an output `stamp` whose value is the first step's.

  Then write `extra/usestamp.yml`, triggered by `push`, with one job on `ubuntu-latest` that uses the action twice — once with `label` set to `one` and nothing else, once with `label` set to `two` and `mark` set to a plus sign — and a final step printing the word `stamps` followed by both outputs.

  Run it, remembering what this runner needs before a path-based action can be read at all. Write four files in the lab directory:

  - `stamps.txt`: the final step's two stamps, as it printed them;
  - `inner.txt`: what the action's second step printed on the first of the two uses;
  - `status.txt`: the run's exit status;
  - `problems.txt`: how many problems the checker reports for the action.
hints:
  - 'A path-based action is resolved inside the workspace, so the run needs an image and the bind flag, exactly as in the lesson.'
  - 'Every run step in a composite action names a shell, and the step that builds the output needs an id so the output block and the second step can name it.'
  - 'Give each use of the action its own step id, because the caller reads the output as the id of the step that used it.'
  - 'Anchor your extraction grep on the bar that prefixes runner output, since the log also echoes each script.'
checks:
  - name: Both uses produced a stamp the job could read
    run: 'cd /home/learner/lab/github-actions/packing && cat stamps.txt'
    expect: "one- two+"
  - name: The default mark was applied to the first one
    run: 'cd /home/learner/lab/github-actions/packing && cat inner.txt'
    expect: "one-"
  - name: And the run succeeded
    run: 'cd /home/learner/lab/github-actions/packing && cat status.txt'
    expect: "0"
  - name: The checker approves the action metadata
    run: 'cd /home/learner/lab/github-actions/packing && cat problems.txt'
    expect: "0"
setup: |
  REUSE_DIR=/home/learner/lab/github-actions/packing
  @include shared/reuse-start.sh
solution: |
  D=/home/learner/lab/github-actions/packing
  cd $D/work
  mkdir -p .github/actions/stamp
  cat > .github/actions/stamp/action.yml <<'YEOF'
  name: stamp
  description: Builds a stamp out of a label and a mark.
  inputs:
    label:
      description: the label to stamp
      required: true
    mark:
      description: what to put after it
      required: false
      default: "-"
  outputs:
    stamp:
      description: the finished stamp
      value: ${{ steps.make.outputs.stamp }}
  runs:
    using: composite
    steps:
      - id: make
        shell: bash
        run: echo "stamp=${{ inputs.label }}${{ inputs.mark }}" >> "$GITHUB_OUTPUT"
      - shell: bash
        run: echo "inner ${{ steps.make.outputs.stamp }}"
  YEOF
  cat > extra/usestamp.yml <<'YEOF'
  name: usestamp
  on: push
  jobs:
    go:
      runs-on: ubuntu-latest
      steps:
        - id: one
          uses: ./.github/actions/stamp
          with:
            label: one
        - id: two
          uses: ./.github/actions/stamp
          with:
            label: two
            mark: "+"
        - run: echo "stamps ${{ steps.one.outputs.stamp }} ${{ steps.two.outputs.stamp }}"
  YEOF
  act push -W extra/usestamp.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > $D/run.log 2>&1
  echo $? > $D/status.txt
  say() { grep -E '^\[[^]]+\] +\| ' "$1" | sed -n "s/.*$2//p"; }
  say $D/run.log "stamps " > $D/stamps.txt
  say $D/run.log "inner " | head -1 > $D/inner.txt
  python3 ../tools/reuse.py action .github/actions/stamp | sed -n 's/^problems: //p' > $D/problems.txt
```
```task
id: reuse-call-a-workflow
title: Hand a whole job over and read what came back
goal: |
  `~/lab/github-actions/callingit` holds the same lab.

  Write a callable workflow at `.github/workflows/sized.yml`. Its `workflow_call` trigger declares an input `name`, a required string; an input `size`, an optional number defaulting to 3; an output `summary`; and a secret `pass_token`, required. Its one job has an id of its own and a step that prints the size, prints the length of the secret it was given, and writes a step output `summary` reading `ready`, the name, and the size joined by an `x`. The job lifts that step output, and the workflow lifts the job's.

  Then write `.github/workflows/callsized.yml`, triggered by `push`, with a job `go` that calls the first workflow passing only `name` set to `alpha` and the secret from `secrets.LAB_DEPLOY`, and a second job `after` that depends on it and prints the summary it got in brackets. Run it with the lab's secret file.

  Write four files in the lab directory:

  - `summary.txt`: the summary the second job printed, without its brackets;
  - `length.txt`: the secret length the called job reported;
  - `rows.txt`: how many job rows the runner lists for the caller;
  - `problems.txt`: how many problems the checker reports for the caller.
hints:
  - 'A reusable workflow has to live in the workflows directory, and a calling job has no runs-on and no steps.'
  - 'The secret file is one directory above the clone, and the runner needs it named with its own flag.'
  - 'Count only the table rows that begin with a stage number, not the header.'
  - 'The value makes four hops: step output, job outputs, workflow_call outputs, then the needs context.'
checks:
  - name: The default size was applied and the summary made every hop
    run: 'cd /home/learner/lab/github-actions/callingit && cat summary.txt'
    expect: "ready alpha x3"
  - name: The secret arrived in the called workflow
    run: 'cd /home/learner/lab/github-actions/callingit && cat length.txt'
    expect: "8"
  - name: The callee's jobs are not in the caller's plan
    run: 'cd /home/learner/lab/github-actions/callingit && cat rows.txt'
    expect: "2"
  - name: And the call is complete
    run: 'cd /home/learner/lab/github-actions/callingit && cat problems.txt'
    expect: "0"
setup: |
  REUSE_DIR=/home/learner/lab/github-actions/callingit
  @include shared/reuse-start.sh
solution: |
  D=/home/learner/lab/github-actions/callingit
  cd $D/work
  cat > .github/workflows/sized.yml <<'YEOF'
  name: sized
  on:
    workflow_call:
      inputs:
        name:
          description: what is being made
          required: true
          type: string
        size:
          description: how big
          required: false
          type: number
          default: 3
      outputs:
        summary:
          description: what was made
          value: ${{ jobs.make.outputs.summary }}
      secrets:
        pass_token:
          description: the token this would need
          required: true
  jobs:
    make:
      runs-on: ubuntu-latest
      outputs:
        summary: ${{ steps.s.outputs.summary }}
      steps:
        - id: s
          run: |
            echo "size is ${{ inputs.size }}"
            echo "secret length ${#PT}"
            echo "summary=ready ${{ inputs.name }} x${{ inputs.size }}" >> "$GITHUB_OUTPUT"
          env:
            PT: ${{ secrets.pass_token }}
  YEOF
  cat > .github/workflows/callsized.yml <<'YEOF'
  name: callsized
  on: push
  jobs:
    go:
      uses: ./.github/workflows/sized.yml
      with:
        name: alpha
      secrets:
        pass_token: ${{ secrets.LAB_DEPLOY }}
    after:
      runs-on: ubuntu-latest
      needs: go
      steps:
        - run: echo "summary [${{ needs.go.outputs.summary }}]"
  YEOF
  act push -W .github/workflows/callsized.yml --secret-file ../secrets.env > $D/run.log 2>&1
  say() { grep -E '^\[[^]]+\] +\| ' "$1" | sed -n "s/.*$2//p"; }
  say $D/run.log "summary \[" | sed 's/\]$//' > $D/summary.txt
  say $D/run.log "secret length " > $D/length.txt
  act push -W .github/workflows/callsized.yml --list 2>/dev/null | grep -cE '^[0-9]' > $D/rows.txt
  python3 ../tools/reuse.py workflow .github/workflows/callsized.yml | sed -n 's/^problems: //p' > $D/problems.txt
```
```task
id: reuse-measure-the-gap
title: Measure what runs green and what still catches it
goal: |
  `~/lab/github-actions/catching` holds the same lab. `extra/noinput.yml` calls the lab's callable workflow without the input it requires, and `extra/noshell` is a composite action whose one step never says which shell runs it.

  Run the first file and record the runner's exit status. Then run the workflow linter on the same file and record its exit status. Then run the checker on the composite action and record how many problems it finds; add the missing line to that action and run the checker again.

  Write four files in the lab directory:

  - `greenstatus.txt`: the runner's exit status on the call that omits a required input;
  - `lintstatus.txt`: the linter's exit status on the same file;
  - `shellproblems.txt`: the checker's problem count for the action before your fix;
  - `fixed.txt`: its problem count afterwards.
hints:
  - 'Redirect the run to a log and echo the status on the next line, because a pipeline would report the status of the last command in it.'
  - 'The lab has a secret file one directory up; the point of this task is the input, not the secret.'
  - 'The checker takes a kind and a path, and the kind for a composite action is not the same as the kind for a workflow.'
  - 'A yq assignment can add the missing key to the first step of the action without rewriting the file.'
checks:
  - name: The runner executes an incomplete call and calls it a success
    run: 'cd /home/learner/lab/github-actions/catching && cat greenstatus.txt'
    expect: "0"
  - name: The linter does not
    run: 'cd /home/learner/lab/github-actions/catching && cat lintstatus.txt'
    expect: "1"
  - name: A composite step with no shell is one problem
    run: 'cd /home/learner/lab/github-actions/catching && cat shellproblems.txt'
    expect: "1"
  - name: And none once the shell is named
    run: 'cd /home/learner/lab/github-actions/catching && cat fixed.txt'
    expect: "0"
setup: |
  REUSE_DIR=/home/learner/lab/github-actions/catching
  @include shared/reuse-start.sh
solution: |
  D=/home/learner/lab/github-actions/catching
  cd $D/work
  act push -W extra/noinput.yml --secret-file ../secrets.env > $D/green.log 2>&1
  echo $? > $D/greenstatus.txt
  actionlint extra/noinput.yml > $D/lint.txt 2>&1
  echo $? > $D/lintstatus.txt
  python3 ../tools/reuse.py action extra/noshell | sed -n 's/^problems: //p' > $D/shellproblems.txt
  yq -i '.runs.steps[0].shell = "bash"' extra/noshell/action.yml
  python3 ../tools/reuse.py action extra/noshell | sed -n 's/^problems: //p' > $D/fixed.txt
```
```task
id: reuse-pin-the-contract
title: Pin two more files and then drop a secret
goal: |
  `~/lab/github-actions/pinning` holds the same lab. `tools/cases.txt` names a kind, a path and the number of problems the checker should find there, and `tools/contract.sh` checks every line.

  Two files in the repository are not in the table: the workflow that calls the callable one from inside a matrix, and the one in `broken` that gives a calling job steps it is not allowed to have. Work out each one's problem count yourself, add both to the end of the table — the matrix one first — and run the suite.

  Then take the `secrets` block off the lab's own caller, run the suite again to see what it says, and put the file back.

  Write four files in the lab directory:

  - `total.txt`: the total the suite reported with your two lines in and the caller untouched;
  - `status.txt`: the suite's exit status at that point;
  - `drift.txt`: the wanted and the got numbers from the disagreement, as two numbers on one line;
  - `restored.txt`: the suite's last line after you put the caller back.
hints:
  - 'Run the checker on each of the two files before writing its number down, and read every line it prints — one of them has more than one problem.'
  - 'The paths in the table are relative to the clone, and the kind for both of these files is the workflow kind.'
  - 'A yq deletion takes the whole secrets block off the calling job in one expression.'
  - 'A sed substitution can pull both numbers out of the disagreement line at once.'
checks:
  - name: Thirteen files are pinned
    run: 'cd /home/learner/lab/github-actions/pinning && cat total.txt'
    expect: "13"
  - name: And all thirteen agree
    run: 'cd /home/learner/lab/github-actions/pinning && cat status.txt'
    expect: "0"
  - name: Dropping the secrets block is caught with both numbers
    run: 'cd /home/learner/lab/github-actions/pinning && cat drift.txt'
    expect: "0 1"
  - name: Putting it back makes the suite green again
    run: 'cd /home/learner/lab/github-actions/pinning && cat restored.txt'
    expect: "13 of 13 as the table says"
setup: |
  REUSE_DIR=/home/learner/lab/github-actions/pinning
  @include shared/reuse-start.sh
solution: |
  D=/home/learner/lab/github-actions/pinning
  cd $D/work
  cat >> ../tools/cases.txt <<'CEOF'
  workflow .github/workflows/matrixcall.yml 0
  workflow broken/both.yml 2
  CEOF
  sh ../tools/contract.sh > $D/first.txt 2>&1
  echo $? > $D/status.txt
  sed -n 's/^\([0-9]*\) of .*/\1/p' $D/first.txt > $D/total.txt
  yq -i 'del(.jobs.call.secrets)' .github/workflows/caller.yml
  sh ../tools/contract.sh > $D/drifted.txt 2>&1
  sed -n 's/.*wanted \([0-9]*\) got \([0-9]*\)/\1 \2/p' $D/drifted.txt > $D/drift.txt
  git checkout -- .github/workflows/caller.yml
  sh ../tools/contract.sh > $D/again.txt 2>&1
  tail -1 $D/again.txt > $D/restored.txt
```
```quiz
id: reuse-steps-or-jobs
question: "Five repositories each build on `ubuntu-latest` and then publish from a second job that runs on a self-hosted runner and needs a database service. You want to write that pair once. Composite action or reusable workflow?"
options:
  - id: a
    text: "A reusable workflow, because a composite action's steps run inside the calling job and cannot bring their own runner or services"
    correct: true
  - id: b
    text: "A composite action, since it is the lighter of the two and can declare `runs-on` for its own steps"
  - id: c
    text: "Either one; the difference is only in where the file lives and how it is referenced"
  - id: d
    text: "Neither — a `services` block can only be written in the workflow that triggers, so this has to stay duplicated"
explanation: |
  A composite action is a sequence of steps the calling job splices in. It has no `runs-on`, no `services`, no `strategy`, no `permissions` and no outputs at the job level, because it is not a job: it runs on the machine the caller is already on, in the caller's workspace, with the caller's environment. That makes it the right tool for the five tedious steps every job repeats, and the wrong tool for anything that needs a machine of its own. A reusable workflow is the other shape — a whole workflow file with `on: workflow_call`, containing jobs that bring their own runner labels, services, matrices and permissions — and a calling job hands the work over rather than performing it, which is why that job may have `uses`, `with`, `secrets`, `name`, `needs`, `if` and `permissions`, and nothing else. The practical test is one question: does the thing you are factoring out need to decide where it runs? If yes it is a job, and jobs are packaged as workflows. The two also compose — a reusable workflow's jobs are free to use composite actions for their repeated steps — and that is usually what a mature repository ends up with.
```
```quiz
id: reuse-action-inputs-are-strings
question: "A composite action declares an input `verbose` with `default: false`, and a step inside it is guarded by `if: ${{ inputs.verbose }}`. The caller never passes the input. Does the step run?"
options:
  - id: a
    text: "Yes: the default arrives as the four-character string `false`, and a non-empty string is truthy"
    correct: true
  - id: b
    text: "No: the default is the boolean false, so the condition is false and the step is skipped"
  - id: c
    text: "No: an input the caller did not pass is absent rather than defaulted, and an absent value is falsy"
  - id: d
    text: "Yes, but only because the condition is missing a comparison; with `== true` it would be skipped"
explanation: |
  Action inputs are strings. The metadata schema for an action has `description`, `required`, `default` and `deprecationMessage` for each input, and no `type` — write one and it is ignored, which is itself worth flagging in review because it reads as though it does something. So `default: false` is the text `false`, and in an expression any non-empty string is truthy, which makes the guard pass exactly when you expected it to fail. The habit is to compare: `if: inputs.verbose == 'true'`, with the caller passing the word, and the same care anywhere an input reaches a shell, where it is text again whatever you believed it was. Answer **d** is close to right about the fix and wrong about the mechanism — `inputs.verbose == true` compares a string against a boolean, which Actions resolves by coercing, so the reliable comparison is against the string. Typed inputs do exist, in exactly one place: `on.workflow_call.inputs` and `on.workflow_dispatch.inputs` take `type: string`, `boolean`, `number` or `choice`, and the runner validates and converts at that boundary. If a value's type has to be trusted, pass it across a workflow call, not into an action.
```
```quiz
id: reuse-resolution-differs
question: "In the same workflow, a job uses `./.github/actions/pack` and another job uses `./.github/workflows/called.yml`. With no checkout step anywhere, which reference can the runner resolve?"
options:
  - id: a
    text: "The workflow reference: it is read from the repository before any job starts, while the action is looked for in the job's workspace"
    correct: true
  - id: b
    text: "The action reference: an action is fetched by the service, and a reusable workflow is read out of the checked-out tree"
  - id: c
    text: "Both, since both are paths inside the repository the run was triggered for"
  - id: d
    text: "Neither, because a path-based reference of any kind requires a checkout"
explanation: |
  The two paths look alike and are resolved by different things at different times. A `uses: ./…` on a *step* is an action reference, resolved on the runner, inside that job's workspace — and a workspace starts empty, so without `actions/checkout` the job fails with a message about not being able to read `action.yml` at a path under the runner's work directory. A `uses: ./…` on a *job* is a reusable-workflow reference, resolved while the run is being planned, from the repository at the ref that triggered it; no runner and no workspace are involved, which is why it works with no checkout, why the file must be committed and pushed to be callable, and why a branch that lacks it cannot call it. Two consequences follow. A called workflow's jobs each start with their own empty workspace, so each one still needs its own checkout — being called does not inherit anything. And locally, the two failures have different fixes: a workflow reference that cannot be read is a wrong path or ref, while an action reference that cannot be read is a missing checkout, which in this sandbox means running with an image and `--bind` so the workspace is the repository.
```
```quiz
id: reuse-who-enforces
question: "A caller omits an input the called workflow declares as required, and a composite action's `run` step has no `shell`. Run locally, both are green. Where does each defect actually get caught?"
options:
  - id: a
    text: "The call is caught by `actionlint`, which compares the call against the callee; the action is caught by nothing standard, because the linter does not read action metadata"
    correct: true
  - id: b
    text: "Both are caught by `actionlint`, which lints every YAML file under `.github`"
  - id: c
    text: "Both are caught by the runner as soon as the job starts, so a green local run means neither defect is present"
  - id: d
    text: "Neither can be caught before pushing, since only the hosted service holds the schemas"
explanation: |
  The local runner enforces almost none of the call contract: a missing required input resolves to the empty string, a missing required secret resolves to the empty string, and a composite step without a shell is given one. All three run green, and on the hosted service the first two fail the run before a job starts and the third is rejected as invalid metadata — which is the worst possible division of labour, because the fast feedback is the lenient one. `actionlint` closes most of it. It follows a local `uses: ./.github/workflows/…`, reads the callee's `workflow_call` block, and reports a required input or secret that is not passed, an input that is not declared, a `needs.<job>.outputs.<name>` that the callee does not produce, and a calling job carrying keys it may not have. What it does not do is read an `action.yml`: pointed at one it complains that the `jobs` section is missing, because to a workflow linter an action is a malformed workflow. So composite-action rules — a shell on every script step, an output whose value names a step that exists, an input pretending to have a type — need a check of your own, which is a short script over the metadata and is the only local enforcement those rules will get.
```
