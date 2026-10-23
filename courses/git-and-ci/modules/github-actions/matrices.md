---
id: matrices
title: "Matrices"
summary: "A `strategy.matrix` turns one job into many, and the expansion is pure arithmetic on the workflow file: a cartesian product, then `exclude`, then `include` — which either adds keys to the combinations it matches or appends a combination of its own. This lesson runs the product, trims it, reads the three things `include` does, selects a single variant with `act --matrix`, and finds the two parts a local runner will not answer for: the scheduling policies `fail-fast` and `max-parallel`, and any variant whose runner label is not Linux. For those it ships a supplied expander and schema check, so a matrix spanning Windows and macOS is verified by arithmetic rather than by a claim that it ran."
minutes: 115
objectives:
  - "Declare a matrix over several keys and say how many variants it produces"
  - "Trim a product with `exclude`, and explain why `exclude` cannot remove what `include` adds"
  - "Use `include` for its three distinct effects: adding keys to matching combinations, appending a new combination, and both at once"
  - "Read a matrix job's variant names in a log, and explain why `act --list` shows one row for it"
  - "Select one variant with `act --matrix`, including more than one axis at a time"
  - "Name what `fail-fast` and `max-parallel` promise, and what a local run can and cannot show about them"
  - "Check a matrix against a schema of allowed runner labels and required keys without running it"
  - "Run an expansion contract so a widened axis is caught the moment somebody widens it"
sources:
  - title: "Using a matrix for your jobs"
    url: https://docs.github.com/en/actions/using-jobs/using-a-matrix-for-your-jobs
  - title: "Workflow syntax: jobs.<job_id>.strategy"
    url: https://docs.github.com/en/actions/using-workflows/workflow-syntax-for-github-actions#jobsjob_idstrategy
  - title: "Choosing the runner for a job"
    url: https://docs.github.com/en/actions/using-jobs/choosing-the-runner-for-a-job
resources:
  - title: "GitHub-hosted runners"
    url: https://docs.github.com/en/actions/using-github-hosted-runners/about-github-hosted-runners
    kind: docs
    note: "Which labels exist, what is installed on each, and the minute multipliers that make a careless matrix expensive."
  - title: "Monitoring and troubleshooting self-hosted runners"
    url: https://docs.github.com/en/actions/hosting-your-own-runners/monitoring-and-troubleshooting-self-hosted-runners
    kind: docs
    note: "What happens to a job whose label no runner claims, which is where an unspellable matrix axis ends up."
  - title: "yq"
    url: https://mikefarah.gitbook.io/yq/
    kind: tool
    note: "Reads the strategy block the supplied expander works from, and edits one in the drift demonstration."
---

## One job, several times

```console runnable
$ yq ".jobs.build.strategy.matrix" .github/workflows/basic.yml
node: [20, 22]
target: [debug, release]

$ act push -W .github/workflows/basic.yml 2>/dev/null | grep -E "^.basic/build[^]]*. +\| " | sed -E "s/^\[[^]]*\] +\| //" | sort
node 20 target debug
node 20 target release
node 22 target debug
node 22 target release

$ act push -W .github/workflows/basic.yml 2>/dev/null | sed -n "s/^\(.basic.build[^]]*.\).*/\1/p" | sort -u
[basic/build-1]
[basic/build-2]
[basic/build-3]
[basic/build-4]
```

`strategy.matrix` is a map of keys to lists, and the job runs once for every combination of their values. The lab's `basic` job declares `node: [20, 22]` and `target: [debug, release]`, which is two times two, and the log shows four runs printing the four pairs.

The arithmetic is worth saying out loud because it is where matrices get out of hand: the number of variants is the **product** of the axis lengths, not their sum. Three operating systems, four language versions and two build types is twenty-four jobs, and if each takes ten minutes you have bought four hours of runner time with eleven lines of YAML. Hosted minutes are also multiplied by platform — a macOS variant costs ten times a Linux one, Windows twice — so the bill is not the product either, it is the weighted product.

The second command shows how act names the variants: `[basic/build-1]` through `[basic/build-4]`. The job id in the file is `build`, and each variant gets a suffix. On the hosted service the naming is more helpful, `build (20, debug)`, built from the matrix values; you can set it yourself with `name:` on the job and an expression, which is worth doing for any matrix whose variants are not obvious from a number.

Note that the output lines had to be sorted to be readable here. Variants run in parallel and finish in whatever order they finish, so a matrix job's log is interleaved and nothing about the ordering is promised.

## Taking combinations out

```console runnable
$ yq ".jobs.build.strategy.matrix.exclude, .jobs.build.strategy.matrix.include" .github/workflows/trimmed.yml
- node: 20
  target: release
- node: 24
  target: release
  flavour: fresh

$ python3 ../tools/matrix.py expand .github/workflows/trimmed.yml build
variant: node=20 target=debug
variant: node=22 target=debug
variant: node=22 target=release
variant: flavour=fresh node=24 target=release
variants: 4
fail-fast: true
max-parallel: unset

$ act push -W .github/workflows/trimmed.yml 2>/dev/null | grep -E "^.trimmed/build[^]]*. +\| " | sed -E "s/^\[[^]]*\] +\| //" | sort
node 20 target debug flavour []
node 22 target debug flavour []
node 22 target release flavour []
node 24 target release flavour [fresh]
```

`exclude` is a list of partial combinations, and any variant matching all the keys one of them names is dropped. The lab's `trimmed` job excludes `{node: 20, target: release}` — one specific pair out of the four — and includes a combination of its own.

The expander prints the result, and act's own run agrees with it line for line: `node 20 target debug`, `node 22 target debug`, `node 22 target release`, and `node 24 target release` with `flavour` set to `fresh`. Four variants again, but not the same four.

The order of operations is the part to remember: the product is built, then `exclude` is applied, then `include`. So **`exclude` cannot remove anything `include` adds** — if you exclude `{node: 24}` and then include a combination with `node: 24`, you get the included one. That is not a bug to work around; it is the mechanism by which a specific combination can be pulled back in after a broad exclusion, and reading a strategy block in that order is how you work out what will actually run.

A partial exclude is a broad instrument. `exclude: [{target: release}]` removes every release variant on every node, which is sometimes what you want and sometimes an axis you have accidentally collapsed. If an exclusion is meant to name one combination, name all its keys.

## The three things `include` does

```console runnable
$ yq ".jobs.b.strategy.matrix.include" .github/workflows/five.yml
- fruit: plum
  note: both-plums
- fruit: fig
  size: huge
- size: small
  tag: every-small

$ python3 ../tools/matrix.py expand .github/workflows/five.yml b | head -6
variant: fruit=plum note=both-plums size=small tag=every-small
variant: fruit=plum note=both-plums size=big
variant: fruit=pear size=small tag=every-small
variant: fruit=pear size=big
variant: fruit=fig size=huge
variants: 5

$ act push -W .github/workflows/five.yml 2>/dev/null | grep -E "^.five/b[^]]*. +\| " | sed -E "s/^\[[^]]*\] +\| //" | sort
v fig huge note=[] tag=[]
v pear big note=[] tag=[]
v pear small note=[] tag=[every-small]
v plum big note=[both-plums] tag=[]
v plum small note=[both-plums] tag=[every-small]
```

`include` is the one part of a matrix that surprises people, because it does different things depending on what it names. The lab's `five` job has a product of two fruits and two sizes — four combinations — and three include entries. The expansion is five variants, and reading them against the entries shows all three behaviours.

`{fruit: plum, note: both-plums}` names `fruit`, which is a matrix key, and `note`, which is not. There are two combinations with `fruit: plum`, so it **adds the extra key to both of them** and creates nothing. This is how you give one axis value an extra parameter — an extra flag for the old compiler, a longer timeout for the slow platform — without breaking the axis into its own dimension.

`{fruit: fig, size: huge}` names only matrix keys, and no existing combination has `fruit: fig`, so it **appends a new combination**. Note what the appended variant does *not* have: no `note` and no `tag`, because it did not exist when the first entry was applied and does not match the third.

`{size: small, tag: every-small}` adds `tag` to both small combinations — the second behaviour again, on a different axis. The `plum`/`small` variant therefore ends up with both `note` and `tag`, which is the two behaviours composing.

act's own run confirms the expansion exactly, including the empty brackets where a variant has no `note` or no `tag`. That last detail is the missing-value rule from the previous lesson doing its work inside a matrix: a key that exists on some variants and not others is the empty string where it is absent, with no warning, so a step reading `matrix.flavour` has to tolerate emptiness or guard against it.

## Why the listing shows one row

```console runnable
$ act push -W .github/workflows/basic.yml --list 2>/dev/null
Stage  Job ID  Job name  Workflow name  Workflow file  Events
0      build   build     basic          basic.yml      push  

$ python3 ../tools/matrix.py expand .github/workflows/basic.yml build | tail -3
variants: 4
fail-fast: true
max-parallel: unset
```

`act --list` prints one row for the `build` job, and the matrix is nowhere in it. The listing reports the workflow's **jobs**, and `build` is one job however many times it runs; the expansion happens when the job is executed, not when the plan is printed.

That makes the listing a bad way to estimate what a workflow costs, and the expander is the good way: it prints the variant count, and the two scheduling settings beside it — `fail-fast: true` because that is the default when the key is absent, and `max-parallel: unset`. Those three numbers are what you want before merging a matrix, and all three come from arithmetic on the file.

The same gap exists on the hosted service in a different form. The run's page shows the variants once they exist, which is after the workflow has been accepted and the jobs queued — so "how many jobs will this create?" is a question you want answered before the push, and the only way to answer it before the push is to expand the matrix yourself.

## Running one variant

```console runnable
$ act push -W .github/workflows/basic.yml --matrix node:22 2>/dev/null | grep -E "\| " | sed -E "s/^\[[^]]*\] +\| //" | sort
node 22 target debug
node 22 target release

$ act push -W .github/workflows/basic.yml --matrix node:22 --matrix target:release 2>/dev/null | grep -E "\| " | sed -E "s/^\[[^]]*\] +\| //" | sort
node 22 target release
```

`act --matrix node:22` restricts the run to the variants whose `node` is `22`, which is two of the four. Pass the flag twice, `--matrix node:22 --matrix target:release`, and it restricts on both axes, leaving one.

This flag accumulates, which is worth contrasting with `--job` from the previous module: repeated `--job` takes the last value, repeated `--matrix` intersects. The practical effect is that a twenty-four variant matrix can be debugged one variant at a time without editing the workflow, which is the main reason to reach for a local runner on a matrix at all.

What the flag cannot do is invent a variant. `--matrix node:26` on this file selects nothing, because the expansion contains no such value, and a run that selects nothing is a run that does nothing — reporting success, as the previous module's lesson on the limits of local execution would predict. Check the value against the expansion before concluding that a variant passes.

## What the scheduling keys promise

```console runnable
$ yq ".jobs.try.strategy" .github/workflows/nofail.yml
fail-fast: false
matrix:
  n: [1, 2, 3]

$ act push -W .github/workflows/nofail.yml > ../nofail.log 2>&1; echo "exit status $?"
exit status 1

$ grep -cE "^.nofail/try[^]]*. +\| starting" ../nofail.log
3

$ grep -E "^.nofail/try[^]]*. +\| " ../nofail.log | sed -E "s/^\[[^]]*\] +\| //" | sort
starting 1
starting 2
starting 3
```

`fail-fast` and `max-parallel` are not part of the expansion; they are policy about how the variants are **scheduled**, and that is a different kind of thing to test.

`fail-fast: true`, the default, means that when one variant fails the service cancels the variants still running and does not start the ones still queued. `fail-fast: false` means every variant runs to its own conclusion whatever its siblings do. The lab's `nofail` job declares `false` and fails its second variant on purpose.

What the local run establishes: all three variants produced their `starting` line — the count is `3` — and the run exited 1. So the work was not cut short, and the failure was reported. That is the observable half.

What it does not establish is the cancellation behaviour, and the honest reason is that there is nothing here to cancel. These jobs take milliseconds; a policy about interrupting work in flight cannot be demonstrated on work that is already finished. Nor are the per-variant statuses a local runner reports under a failing matrix something to lean on: the accounting of which siblings were stopped is exactly the part this runner approximates. Read `fail-fast` as a declaration whose effect appears on the service, and test what you can test — that the variants you expect exist, and that a failing one fails the run.

`max-parallel` is the other half of the same policy, and the lab's `ordered` job sets it to `1`.

```console runnable
$ yq ".jobs.b.strategy" .github/workflows/ordered.yml
max-parallel: 1
matrix:
  n: [1, 2, 3]

$ act push -W .github/workflows/ordered.yml 2>/dev/null | grep -E "\| " | sed -E "s/^\[[^]]*\] +\| //"
variant 1
variant 2
variant 3
```

With one variant at a time the output is in declaration order — `variant 1`, `variant 2`, `variant 3` — and no sorting was needed to read it, which is itself the demonstration. The reason to set it is rarely speed: it is a shared resource that cannot take the concurrency, a rate limit on something the job talks to, or a database that one variant at a time can own. The reason not to set it is that it makes a matrix take as long as the sum of its parts rather than its slowest part.

## A label this machine cannot claim

```console runnable
$ yq ".jobs | keys" .github/workflows/three.yml
- linux
- windows
- mac

$ act push -W .github/workflows/three.yml > ../three.log 2>&1; echo "exit status $?"
exit status 0

$ grep -E "Skipping unsupported|\| " ../three.log | sed -E "s/(Skipping unsupported platform).*/\1/" | sort
[three/linux  ]   | linux ran
[three/mac    ] 🚧  Skipping unsupported platform
[three/windows] 🚧  Skipping unsupported platform
```

Here is the limit that matters most for matrices, shown with three jobs rather than a matrix so that the behaviour is unambiguous. `three.yml` has one job on each of `ubuntu-latest`, `windows-latest` and `macos-latest`. The Linux job runs and prints `linux ran`; the other two report `🚧 Skipping unsupported platform`; the run exits **0**.

Read that exit status again. A workflow whose macOS and Windows jobs did not run at all reports success, because a skipped job does not fail anything. If your matrix spans three platforms and you test it here, two thirds of it is silently absent and the green status says nothing about it. The previous module proved the general form of this with a single job; a matrix multiplies the exposure.

There is a second reason not to write a platform matrix and run it locally, and it is worth knowing rather than discovering: when `runs-on` is the expression `${{ matrix.os }}`, this runner's resolution of the label and its evaluation of the expression race each other, and repeated runs of the same unchanged file give different tallies of skipped, succeeded and failed. An observation that changes between runs is not evidence. So the rule for this sandbox is simple: run matrices over versions, targets and flags, where `runs-on` is a literal label; check matrices over platforms by expanding them.

## Checking a matrix without running it

```console runnable
$ cat ../tools/schema.yml | sed -n "/^labels:/,\$p"
labels:
  - ubuntu-latest
  - ubuntu-24.04
  - windows-latest
  - macos-latest
runnable:
  - ubuntu-latest
  - ubuntu-24.04
required:
  - node
max-variants: 12

$ python3 ../tools/matrix.py check .github/workflows/platforms.yml build ../tools/schema.yml; echo "check exit status $?"
declared: 5 variants
runnable here: 2 of 5
problems: 0
check exit status 0

$ python3 ../tools/matrix.py check extra/badlabel.yml build ../tools/schema.yml > ../bad.txt 2>&1; echo "check exit status $?"
check exit status 1

$ cat ../bad.txt
label: ubuntu-18.04 is not one of ubuntu-latest ubuntu-24.04 windows-latest macos-latest
declared: 2 variants
runnable here: 1 of 2
problems: 1

$ python3 ../tools/matrix.py check extra/nokey.yml build ../tools/schema.yml | head -2
keys: os=ubuntu-latest has no node
keys: os=windows-latest has no node
```

`tools/schema.yml` says what a matrix in this repository is allowed to be: the `labels` the project is prepared to pay for, the `runnable` subset this machine can execute, the keys every variant is `required` to have, and a ceiling on the variant count.

`matrix.py check` expands the matrix and applies all four rules. On `platforms.yml` — three operating systems by two node versions, minus one excluded pair — it reports `declared: 5 variants` and `runnable here: 2 of 5`, with no problems and exit status 0. That pair of numbers is the whole point of this lesson's method: the matrix is verified, and the report says plainly how much of it this machine could have run. Nothing claims the macOS variant passed; the claim is that it is well formed, which is a smaller and true statement.

The other two files show the rules biting. `extra/badlabel.yml` uses `ubuntu-18.04`, a label the hosted service retired, and the check names it against the allowed list, reports one problem and exits 1 — a misspelled or retired label is otherwise one of the quietest failures there is, since the job simply queues until the run times out. `extra/nokey.yml` has an `include` entry that appends a combination without the `node` key the schema requires, and the check names both variants that lack it, which is the appended-combination behaviour from earlier in this lesson turning into a real defect.

A schema like this is cheap and worth having wherever matrices are more than two lines long. It catches a label nobody can claim, a variant missing a parameter its steps will read as empty, and a product that has quietly grown past what you meant to spend.

## An expansion you can run

```console runnable
$ cat ../tools/cases.txt
basic.yml build 4
trimmed.yml build 4
five.yml b 5
nofail.yml try 3
ordered.yml b 3
platforms.yml build 5

$ sh ../tools/contract.sh
6 of 6 as the table says

$ yq -i '.jobs.build.strategy.matrix.node += [26]' .github/workflows/basic.yml

$ sh ../tools/contract.sh; echo "suite exit status $?"
disagrees: basic.yml build wanted 4 got 6
5 of 6 as the table says
suite exit status 1

$ git checkout -- .github/workflows/basic.yml

$ sh ../tools/contract.sh
6 of 6 as the table says
```

`tools/cases.txt` names a workflow, a job and the number of variants its matrix should produce. `tools/contract.sh` expands each one and compares. Six of six, exit status 0.

Then widen an axis the way a well-meaning change does: `yq -i '.jobs.build.strategy.matrix.node += [26]'` adds one value to one list in one file. The suite names the file, says `wanted 4 got 6`, reports five of six and exits 1. `git checkout` puts it back.

Six variants instead of four is a fifty per cent increase in the cost of that job, bought by a one-line edit that looks like nothing in a diff. That is exactly the change a reviewer waves through, and exactly the one a number in a table catches. Keep the table beside the workflows, add a line when you add a matrix, and run it in the pipeline — expansion is arithmetic, so the check costs a second and cannot be flaky.

The next lesson takes the other route out of duplication: instead of running one job many times, it factors the job itself into a reusable workflow or a composite action that several repositories can call. [[testing-in-pipelines]] is where a matrix eventually earns its keep, running the same suite across the versions you promise to support, and [[delivery]] is where the platform axis turns into the artefacts you publish.

```task
id: matrix-count-the-product
title: Work out how many jobs you just asked for
goal: |
  `~/lab/github-actions/counting` holds the lab: a clone `work` with seven workflows, an `extra` directory, and `../tools` holding the expander and a schema.

  Write `extra/mine.yml`, triggered by `push`, with one job `build` on the literal label `ubuntu-latest`. Give it a matrix of two axes — `lang` with the values `a`, `b` and `c`, and `mode` with `fast` and `slow` — then take out the combination of `c` with `slow`, and add one combination of its own: `lang` `d` with `mode` `slow` and an extra key `note` whose value is `new`. The job's one step prints the language, the mode, and the note in brackets.

  Expand it with the supplied tool, then run it. Write four files in the lab directory, not in the clone:

  - `count.txt`: the number of variants the expander reports;
  - `actcount.txt`: how many output lines the run produced;
  - `extra.txt`: the note the one variant that has one printed;
  - `names.txt`: how many distinct variant names act used in the log.
hints:
  - 'The number of variants is the product of the axis lengths, then one fewer for the excluded pair, then one more for the added combination.'
  - 'An exclude entry that names both keys removes one combination; naming only one key would remove a whole row.'
  - 'Anchor your counting grep on the bar that prefixes act output lines, because act echoes each step script as well as running it.'
  - 'act suffixes a matrix job name with a number per variant; cut each log line down to the bracketed name and count the distinct ones.'
checks:
  - name: The expansion is the product, trimmed and extended
    run: 'cd /home/learner/lab/github-actions/counting && cat count.txt'
    expect: "6"
  - name: And the runner agrees with it
    run: 'cd /home/learner/lab/github-actions/counting && cat actcount.txt'
    expect: "6"
  - name: The added combination carries its extra key
    run: 'cd /home/learner/lab/github-actions/counting && cat extra.txt'
    expect: "new"
  - name: One name per variant
    run: 'cd /home/learner/lab/github-actions/counting && cat names.txt'
    expect: "6"
setup: |
  MATRIX_DIR=/home/learner/lab/github-actions/counting
  @include shared/matrix-start.sh
solution: |
  D=/home/learner/lab/github-actions/counting
  cd $D/work
  cat > extra/mine.yml <<'YEOF'
  name: mine
  on: push
  jobs:
    build:
      runs-on: ubuntu-latest
      strategy:
        matrix:
          lang: [a, b, c]
          mode: [fast, slow]
          exclude:
            - lang: c
              mode: slow
          include:
            - lang: d
              mode: slow
              note: new
      steps:
        - run: echo "lang ${{ matrix.lang }} mode ${{ matrix.mode }} note [${{ matrix.note }}]"
  YEOF
  python3 ../tools/matrix.py expand extra/mine.yml build | sed -n 's/^variants: //p' > $D/count.txt
  act push -W extra/mine.yml > $D/run.log 2>&1
  grep -cE '^\[mine/build[^]]*\] +\| ' $D/run.log > $D/actcount.txt
  grep -E '^\[mine/build[^]]*\] +\| ' $D/run.log | sed -n 's/.*note \[\(.\{1,\}\)\]/\1/p' > $D/extra.txt
  sed -n 's/^\(\[mine.build[^]]*\]\).*/\1/p' $D/run.log | sort -u | wc -l > $D/names.txt
```
```task
id: matrix-include-both-ways
title: Watch include do its two different jobs
goal: |
  `~/lab/github-actions/including` holds the same lab.

  Write `extra/steps.yml`, triggered by `push`, with one job `build` on `ubuntu-latest` whose matrix has `fruit` with `plum` and `pear`, `size` with `small` and `big`, and an exclusion of `pear` with `big`. The one step prints the fruit, the size and a `note` in brackets.

  Expand it and record the count. Then add an include entry naming only the key `fruit` with the value `plum` plus an extra key `note` whose value is `ripe`, and expand again. Then add a second include entry naming `fruit` `fig` and `size` `huge`, and expand once more.

  Write four files in the lab directory:

  - `before.txt`: the count before any include;
  - `afterkeys.txt`: the count after the first include entry;
  - `has.txt`: how many variants carry the note after that first entry;
  - `afterappend.txt`: the count after the second entry.
hints:
  - 'An include entry whose matrix keys match existing combinations adds its extra keys to them and creates nothing, so one of these counts does not change.'
  - 'An include entry that matches no existing combination is appended whole, which is the count that does change.'
  - 'Set the first include with the yq assignment form and add the second with the plus-equals form, so the first survives.'
  - 'The expander prints one variant line per combination with the keys sorted, so counting the lines that mention the note answers how many carry it.'
checks:
  - name: The product, trimmed
    run: 'cd /home/learner/lab/github-actions/including && cat before.txt'
    expect: "3"
  - name: Adding a key to matching combinations adds no variants
    run: 'cd /home/learner/lab/github-actions/including && cat afterkeys.txt'
    expect: "3"
  - name: But it reaches every combination it matched
    run: 'cd /home/learner/lab/github-actions/including && cat has.txt'
    expect: "2"
  - name: An entry that matches nothing is appended
    run: 'cd /home/learner/lab/github-actions/including && cat afterappend.txt'
    expect: "4"
setup: |
  MATRIX_DIR=/home/learner/lab/github-actions/including
  @include shared/matrix-start.sh
solution: |
  D=/home/learner/lab/github-actions/including
  cd $D/work
  cat > extra/steps.yml <<'YEOF'
  name: steps
  on: push
  jobs:
    build:
      runs-on: ubuntu-latest
      strategy:
        matrix:
          fruit: [plum, pear]
          size: [small, big]
          exclude:
            - fruit: pear
              size: big
      steps:
        - run: echo "v ${{ matrix.fruit }} ${{ matrix.size }} note [${{ matrix.note }}]"
  YEOF
  E="python3 ../tools/matrix.py expand extra/steps.yml build"
  $E | sed -n 's/^variants: //p' > $D/before.txt
  yq -i '.jobs.build.strategy.matrix.include = [{"fruit": "plum", "note": "ripe"}]' extra/steps.yml
  $E | sed -n 's/^variants: //p' > $D/afterkeys.txt
  $E | grep -c 'note=ripe' > $D/has.txt
  yq -i '.jobs.build.strategy.matrix.include += [{"fruit": "fig", "size": "huge"}]' extra/steps.yml
  $E | sed -n 's/^variants: //p' > $D/afterappend.txt
```
```task
id: matrix-schema-check
title: Reject a label no runner will claim
goal: |
  `~/lab/github-actions/checking` holds the same lab. Its `extra/badlabel.yml` has a matrix over two runner labels, one of which the hosted service retired years ago, and `../tools/schema.yml` lists the labels this repository allows.

  Check that workflow against the schema and record what it says. Then fix the matrix so both labels are ones the schema allows — keeping two of them, so the variant count does not change — and check it again.

  Write four files in the lab directory:

  - `problems.txt`: the number of problems the first check reported;
  - `exit1.txt`: the first check's exit status;
  - `problems2.txt`: the number after your fix;
  - `runnable.txt`: the runnable figure the second check reported, exactly as it printed it.
hints:
  - 'The schema lists four allowed labels and two that this machine can run; pick your replacement from the ones that are both.'
  - 'Replace the whole list with the yq assignment form rather than editing one entry.'
  - 'The exit status belongs to the check, so echo it on the line straight after and do not put the check in a pipeline first.'
  - 'The runnable line names two numbers joined by a word; copy the whole thing rather than cutting out a digit.'
checks:
  - name: The retired label is one problem
    run: 'cd /home/learner/lab/github-actions/checking && cat problems.txt'
    expect: "1"
  - name: So the check fails
    run: 'cd /home/learner/lab/github-actions/checking && cat exit1.txt'
    expect: "1"
  - name: With both labels allowed there are none
    run: 'cd /home/learner/lab/github-actions/checking && cat problems2.txt'
    expect: "0"
  - name: And now every variant could run here
    run: 'cd /home/learner/lab/github-actions/checking && cat runnable.txt'
    expect: "2 of 2"
setup: |
  MATRIX_DIR=/home/learner/lab/github-actions/checking
  @include shared/matrix-start.sh
solution: |
  D=/home/learner/lab/github-actions/checking
  cd $D/work
  python3 ../tools/matrix.py check extra/badlabel.yml build ../tools/schema.yml > $D/first.txt 2>&1
  echo $? > $D/exit1.txt
  sed -n 's/^problems: //p' $D/first.txt > $D/problems.txt
  yq -i '.jobs.build.strategy.matrix.os = ["ubuntu-latest", "ubuntu-24.04"]' extra/badlabel.yml
  python3 ../tools/matrix.py check extra/badlabel.yml build ../tools/schema.yml > $D/second.txt 2>&1
  sed -n 's/^problems: //p' $D/second.txt > $D/problems2.txt
  sed -n 's/^runnable here: //p' $D/second.txt > $D/runnable.txt
```
```task
id: matrix-contract-line
title: Pin two more expansions and then break one
goal: |
  `~/lab/github-actions/tabling` holds the same lab. `tools/cases.txt` names six workflows, their jobs and the number of variants each should expand to, and `tools/contract.sh` checks every line.

  Two workflows in `extra` are not in the table. Work out how many variants each expands to, add both to the end of the table — the misspelled-label one first — and run the suite. Then widen an axis somewhere else: add one more value to the list in the workflow that limits itself to one variant at a time, run the suite again to see what it says, and put the file back.

  Write four files in the lab directory:

  - `total.txt`: the total the suite reported once your two lines were in and before you widened anything;
  - `status.txt`: the suite's exit status at that point;
  - `drift.txt`: the wanted and the got numbers from the disagreement, as two numbers on one line;
  - `restored.txt`: the suite's last line after you put the file back.
hints:
  - 'The suite looks in the workflows directory first and then in extra, so a line names the file without a directory.'
  - 'Expand each of the two files yourself before writing its number down; a guess makes the suite fail and tells you nothing about which line was wrong.'
  - 'The workflow that runs one variant at a time is the one with a max-parallel of one.'
  - 'A sed substitution can pull both numbers out of the disagreement line in one go.'
checks:
  - name: Eight expansions are pinned
    run: 'cd /home/learner/lab/github-actions/tabling && cat total.txt'
    expect: "8"
  - name: And all eight agree
    run: 'cd /home/learner/lab/github-actions/tabling && cat status.txt'
    expect: "0"
  - name: Widening an axis is caught with both numbers
    run: 'cd /home/learner/lab/github-actions/tabling && cat drift.txt'
    expect: "3 4"
  - name: Putting the file back makes it green again
    run: 'cd /home/learner/lab/github-actions/tabling && cat restored.txt'
    expect: "8 of 8 as the table says"
setup: |
  MATRIX_DIR=/home/learner/lab/github-actions/tabling
  @include shared/matrix-start.sh
solution: |
  D=/home/learner/lab/github-actions/tabling
  cd $D/work
  cat >> ../tools/cases.txt <<'CEOF'
  badlabel.yml build 2
  nokey.yml build 2
  CEOF
  sh ../tools/contract.sh > $D/first.txt 2>&1
  echo $? > $D/status.txt
  sed -n 's/^\([0-9]*\) of .*/\1/p' $D/first.txt > $D/total.txt
  yq -i '.jobs.b.strategy.matrix.n += [4]' .github/workflows/ordered.yml
  sh ../tools/contract.sh > $D/drifted.txt 2>&1
  sed -n 's/.*wanted \([0-9]*\) got \([0-9]*\)/\1 \2/p' $D/drifted.txt > $D/drift.txt
  git checkout -- .github/workflows/ordered.yml
  sh ../tools/contract.sh > $D/again.txt 2>&1
  tail -1 $D/again.txt > $D/restored.txt
```
```quiz
id: matrix-product-is-multiplication
question: "A job's matrix has three axes: `os` with 3 values, `node` with 4, and `flavour` with 2. Someone adds one more value to `node`. How many jobs does the push now start, and how many did the one edit add?"
options:
  - id: a
    text: "30 jobs, 6 more than before, because the new value is multiplied by every combination of the other two axes"
    correct: true
  - id: b
    text: "25 jobs, one more than before, since adding a value adds a variant"
  - id: c
    text: "30 jobs, but the 6 new ones only run when the other axes are at their first values"
  - id: d
    text: "9 jobs either way, because the axes are matched position by position rather than multiplied"
explanation: |
  The expansion is the cartesian product, so the count is the product of the axis lengths: three times four times two is twenty-four, and three times five times two is thirty. The edit added one line to one list and six jobs to every push, and that is the arithmetic worth having in your head before you type the line, because nothing in the file or the review warns you — a matrix is the one place in a workflow where a one-word change multiplies the bill. The other wrong answers are each a real misconception. Adding a value does not add a variant; it adds a variant for every combination of everything else. The axes are not zipped together position by position: there is no shortest-axis rule, and an axis with one value is not special, it simply multiplies by one. And every variant is a full, independent job — its own runner, its own empty workspace, its own checkout — so thirty variants is thirty machines started and thirty minutes of billing per minute of work, not one job looping thirty times. The ceiling the hosted service enforces is 256 variants per job, which sounds generous until you notice it is only four axes of four values each.
```
```quiz
id: matrix-include-three-behaviours
question: "A matrix has `fruit` with `plum` and `pear`, and `size` with `small` and `big`. An `include` entry reads `fruit: plum` with `note: ripe`. How many variants are there afterwards, and which carry the note?"
options:
  - id: a
    text: "Still four, with the note added to the two variants whose `fruit` is already `plum`"
    correct: true
  - id: b
    text: "Five, because an include entry always appends one more variant to the list"
  - id: c
    text: "Two, because naming `fruit: plum` restricts the matrix to the combinations that match"
  - id: d
    text: "Four, but the note is added to every variant, since `include` applies its extra keys to the whole matrix"
explanation: |
  `include` does one of two things per entry, decided by whether the keys it shares with the base axes match anything. Here `fruit: plum` matches two existing combinations, so the entry adds its extra key — `note: ripe` — to both of them and creates nothing: four variants, two with a note. Had the entry read `fruit: fig` with `size: huge`, nothing would have matched and the whole entry would have been appended as a fifth variant. An entry that names no base keys at all, only extras, matches everything and adds its keys to every variant, which is answer **d**'s behaviour for a different entry than the one asked about. Three details make this usable. The order is fixed — product, then `exclude`, then `include` — which is why `exclude` can never remove something `include` added, and why an appended entry is immune to every exclusion in the file. A variant that an appended entry creates has only the keys that entry names, so an expression reading an axis it does not set gets the empty string. And `exclude` reads the other way round from `include`: naming both keys removes one combination, naming one key removes the whole row, and naming none would remove the matrix.
```
```quiz
id: matrix-green-here-proves-one-platform
question: "A matrix declares `os` with `ubuntu-latest`, `windows-latest` and `macos-latest`. Run locally, the workflow exits 0 and the log shows the Linux job passing and two lines about an unsupported platform. What has been established?"
options:
  - id: a
    text: "That the Linux variant passes and the file expands to three variants; the other two platforms were never run and the zero exit says nothing about them"
    correct: true
  - id: b
    text: "That all three variants pass, since a variant that cannot start is counted as having nothing to fail"
  - id: c
    text: "That the two non-Linux variants are misconfigured, which is why the local runner declined to start them"
  - id: d
    text: "Nothing at all, because a run containing skipped variants is not a valid run of the workflow"
explanation: |
  Skipping is not passing, and the exit status is the trap: the local runner prints a line about the unsupported platform, declines to start those variants, and still exits 0, so a pipeline that gates on the exit status reports success for work that never happened. What the run does establish is real but narrow — the Linux variant's steps are correct, and the file parses and expands as you intended. What it cannot establish is anything that differs by platform, which is most of why you wanted a matrix: path separators, line endings, the shell (`pwsh` rather than `bash` by default on Windows), case-sensitivity of filenames, the tools present on the image, and the timing of everything. The honest local workflow is therefore two separate claims, and the lesson's expander exists to let you make the second one without lying: the steps are verified where they can run, and the *shape* — how many variants, which labels, which keys — is verified by arithmetic on the file, for every platform at once. `declared: 5 variants` and `runnable here: 2 of 5` is a true sentence about a repository; `all green` would not be.
```
```quiz
id: matrix-scheduling-is-not-expansion
question: "You want to know two things before pushing: how many variants the matrix produces, and whether `fail-fast: false` really lets the other variants finish after one fails. Which can you settle locally?"
options:
  - id: a
    text: "The count, because expansion is arithmetic on the file; the failure policy is a scheduling decision and the local runner's accounting of it is not dependable"
    correct: true
  - id: b
    text: "Both, since the local runner implements the same strategy keys as the hosted service"
  - id: c
    text: "Neither, because both depend on runners that the local machine does not have"
  - id: d
    text: "The failure policy, by watching the log; the count needs the hosted service because it applies the per-job limit"
explanation: |
  Expansion and scheduling are different kinds of claim. Expansion is a pure function of the file: product, `exclude`, `include`, and the answer is the same everywhere, which is why a script can compute it and a test can pin it. Scheduling is a decision a system makes while it runs — what to cancel, what to start next, how many at once — and reproducing it needs the real scheduler. The local runner's handling of `fail-fast` illustrates the gap: run the same failing matrix twice and the tallies it reports differ, because the cancellation races the variants that are already in flight. Even the parts that do look stable are stable by accident, not by promise. So treat the policy keys as declarations you review rather than behaviour you test: `fail-fast: true` is the default and cancels the remaining variants on the first failure, which is what you want for a cheap signal and exactly wrong when you need to see which platforms are broken; `fail-fast: false` keeps them going and costs the full product; `max-parallel` caps how many run at once without changing how many run in total. What you can prove locally is that the file declares what you meant, which is the question that actually bites — a matrix almost never fails review because its cancellation policy was subtle, and often because it quietly declares thirty jobs.
```
