---
id: event-fixtures-and-reproducibility
title: "Event fixtures and reproducibility"
summary: "A run is a function of four things it did not choose: the event that triggered it, the commit it ran against, the environment it was handed and the image it ran on. Guess any of them and you cannot reproduce the run; pin all four and you can run it twice and get the same bytes out. This lesson builds a job that records what it was given, and then pins the four inputs one at a time — an event file, a checked-out commit, an environment file, an image digest — until two runs produce manifests that are identical, and the parts no local replay can pin are the ones left over."
minutes: 110
objectives:
  - "Name a commit three ways and pin it: `rev-parse`, the short form, and the ref in the bare remote"
  - "Supply an event payload with `--eventpath` and account for exactly which parts of the `github` context it sets"
  - "Show that the event file does not decide the commit, and that a replay therefore needs the worktree put back"
  - "Supply `workflow_dispatch` inputs three ways and determine which one wins"
  - "Use `--env-file` knowing it replaces the default rather than adding to it"
  - "Pin an image by digest instead of by tag, and compare two runs by the manifest each recorded"
sources:
  - title: "Events that trigger workflows"
    url: https://docs.github.com/en/actions/using-workflows/events-that-trigger-workflows
  - title: "Contexts, and what is in the github context"
    url: https://docs.github.com/en/actions/learn-github-actions/contexts
  - title: "act user guide"
    url: https://nektosact.com/
resources:
  - title: "Webhook event payloads"
    url: https://docs.github.com/en/webhooks/webhook-events-and-payloads
    kind: docs
    note: "The shape of every event a workflow can be given, which is what an event fixture imitates."
  - title: "act: usage and flags"
    url: https://nektosact.com/usage/index.html
    kind: tool
    note: "`--eventpath`, `--env-file`, `--input-file` and their defaults."
  - title: "Image pull by digest"
    url: https://docs.docker.com/engine/reference/commandline/pull/#pull-an-image-by-digest-immutable-identifier
    kind: docs
    note: "Why a digest is an immutable identifier and a tag is not."
---

## Pinning the commit

```console runnable
$ git log --oneline
8a4a02d a second commit
6bec19e the first import

$ git rev-parse HEAD
8a4a02d876214ebd6161bf79eea98c8ef96c819f

$ git rev-parse --short HEAD
8a4a02d

$ git --git-dir=../origin.git rev-parse refs/heads/main
8a4a02d876214ebd6161bf79eea98c8ef96c819f

$ git cat-file -t $(git rev-parse HEAD)
commit
```

Before anything can be replayed it has to be named, and in Git naming is the easy part. This lab is a bare repository with a clone of it, two commits deep.

`git log --oneline` shows both. `git rev-parse HEAD` resolves the symbolic name to the only identifier that cannot drift: forty hex characters that are a hash of the commit, which is a hash of its tree and its parent and its message. `--short` gives the first seven, which is what people paste into tickets and what `log --oneline` prints. And `git --git-dir=../origin.git rev-parse refs/heads/main` asks the **remote** what it thinks `main` is, which is the number a CI run would have been told about. All three agree here, which is the point of checking: `main` is a name, and names move.

`git cat-file -t` confirms the object is a commit. A pinned run starts here — not with a branch name, not with "the build from Tuesday", but with a hash somebody wrote down. Everything else in this lesson is about the three things that hash does *not* pin. The plumbing behind these commands is [[git-internals]]; here they are just the thing that turns a name into a fact.

## A run with nothing pinned

```console runnable
$ act push 2>/dev/null | grep -E "^.replay.*\| "
[replay/record]   | event=push
[replay/record]   | ref=refs/heads/main
[replay/record]   | ref_name=main
[replay/record]   | sha=8a4a02d876214ebd6161bf79eea98c8ef96c819f
[replay/record]   | actor=nektos/act
[replay/record]   | repository=/home/learner/lab/ci-fundamentals/replay/origin.git
[replay/record]   | message=
[replay/record]   | input_level=
[replay/record]   | flavour=plain
[replay/record]   | lab=/home/learner/lab/ci-fundamentals/replay
[replay/record]   | release=26.04
[replay/record]   | no artifact server: the manifest stays in the workspace
```

The lab's workflow has one job, `record`, whose whole purpose is to write down what it was given: the event name, the ref, the commit, who triggered it, the repository, the pushed commit's message, a dispatch input, two environment variables and the operating system release. It prints the lot through `tee`, so the manifest is both a file in the workspace and a block of log.

Run it with no event file at all and most of it is filled in anyway, because act makes something up for each field: the event name from the command, the ref from a ref that points at HEAD, the sha from HEAD itself, and the environment from `.env`. Three answers are worth looking at closely.

`message=` is **empty**. There is no pushed commit to have a message, because there was no push — the fields under `github.event` are the parts of the context that only an event payload can fill, and without one they are empty strings rather than errors.

`actor=nektos/act` and `repository=/home/learner/lab/ci-fundamentals/replay/origin.git`. Neither is what a hosted run would say. The actor is act's own placeholder, and the repository is the **path of the remote**, because that is the only thing locally that corresponds to a repository name. Any workflow logic that branches on either of those is logic a local run cannot evaluate truthfully.

And the last line of the log says the manifest stayed in the workspace, because this run was given nowhere to put an artifact. That step comes back at the end.

## The event, from a file

```console runnable
$ cat ../events/push.json
{
  "ref": "refs/heads/main",
  "before": "6bec19e131ca5ce9fe0b12a2917e7bb2c1003af4",
  "after": "8a4a02d876214ebd6161bf79eea98c8ef96c819f",
  "repository": { "full_name": "lab/replay", "default_branch": "main" },
  "pusher": { "name": "jlerner" },
  "head_commit": { "id": "8a4a02d876214ebd6161bf79eea98c8ef96c819f", "message": "a second commit" }
}

$ act push --eventpath ../events/push.json 2>/dev/null | grep -E "^.replay.*\| "
[replay/record]   | event=push
[replay/record]   | ref=refs/heads/main
[replay/record]   | ref_name=main
[replay/record]   | sha=8a4a02d876214ebd6161bf79eea98c8ef96c819f
[replay/record]   | actor=nektos/act
[replay/record]   | repository=/home/learner/lab/ci-fundamentals/replay/origin.git
[replay/record]   | message=a second commit
[replay/record]   | input_level=
[replay/record]   | flavour=plain
[replay/record]   | lab=/home/learner/lab/ci-fundamentals/replay
[replay/record]   | release=26.04
[replay/record]   | no artifact server: the manifest stays in the workspace
```

An event fixture is a JSON file holding the payload the service would have delivered. This one is a push: a ref, the commit before and after, a repository name, a pusher, and the head commit with its id and message. The lab generated it from the repository, so the shas in it are this repository's shas.

Hand it over with `--eventpath` and the run changes in exactly one respect: `message=a second commit`. The fixture filled in the part of the context that comes from the payload, and left everything else as it was.

That is the whole mechanism, and it is worth stating plainly because the name "event fixture" promises more than it delivers. The file is `github.event`. It is not the run's identity, it is not the code, and it is not the environment. What it buys you is that every expression reading `github.event.*` — a path filter, a branch condition, a label check, a comment body — now has a definite value you chose, instead of whatever a local run would have guessed.

## What the file decides

```console runnable
$ diff ../events/push.json ../events/release.json
2c2
<   "ref": "refs/heads/main",
---
>   "ref": "refs/heads/release",

$ act push -e ../events/release.json 2>/dev/null | grep -E "\| ref=|\| ref_name=|\| message="
[replay/record]   | ref=refs/heads/release
[replay/record]   | ref_name=release
[replay/record]   | message=a second commit

$ cat ../events/dispatch.json
{
  "ref": "refs/heads/main",
  "repository": { "full_name": "lab/replay", "default_branch": "main" },
  "inputs": { "level": "full" }
}

$ act workflow_dispatch -e ../events/dispatch.json 2>/dev/null | grep -E "\| event=|\| input_level=|\| message="
[replay/record]   | event=workflow_dispatch
[replay/record]   | message=
[replay/record]   | input_level=full
```

Two fixtures that differ in one line prove the first real claim: the payload's `ref` **does** decide `github.ref`, and therefore `github.ref_name`. The release fixture produces `ref=refs/heads/release` without any branch called `release` existing anywhere, and the message still comes through. So a fixture can put a run on a branch the repository has never had — which is how you test a `publish` job's condition without making a release.

The dispatch fixture proves the second. `act workflow_dispatch -e events/dispatch.json` reports `event=workflow_dispatch` and `input_level=full`, taken from the `inputs` object. The event name came from the command and the inputs came from the file. A manual-trigger workflow is the easiest kind to make reproducible for exactly this reason: its inputs are data, and data goes in a file you can keep.

## What it does not decide

```console runnable
$ grep -E "after|full_name|pusher" ../events/push.json
  "after": "8a4a02d876214ebd6161bf79eea98c8ef96c819f",
  "repository": { "full_name": "lab/replay", "default_branch": "main" },
  "pusher": { "name": "jlerner" },

$ git -c advice.detachedHead=false checkout -q HEAD~1

$ git rev-parse --short HEAD
6bec19e

$ act push -e ../events/push.json 2>/dev/null | grep -E "\| sha=|\| actor=|\| repository=|\| message="
[replay/record]   | sha=6bec19e131ca5ce9fe0b12a2917e7bb2c1003af4
[replay/record]   | actor=nektos/act
[replay/record]   | repository=/home/learner/lab/ci-fundamentals/replay/origin.git
[replay/record]   | message=a second commit

$ git checkout -q main
```

Here is the claim that matters most, and it is the one people get wrong.

The fixture says `after` is the second commit, and `head_commit.id` says the same. Now check out the **first** commit — `git checkout HEAD~1`, with `rev-parse --short` printing its short name — and run the same fixture again. The manifest says `sha=6bec19e…`, which is that first commit and not the one the payload names.

The run reports the commit that is checked out, not the commit the event names. The fixture's `after` field is just data inside `github.event`; `github.sha` comes from the worktree. On the hosted service these two agree because the runner checks out the sha from the event before your job starts. Locally nothing checks anything out, so they agree only if you make them.

So replaying a run is two commands, not one: put the worktree back, then hand over the event. If you only do the second, you have replayed the trigger against today's code, which is the opposite of what you wanted and looks exactly like a flaky pipeline. [[undo-and-recovery]] is the module for getting a worktree back to a known commit without losing anything; here the relevant part is simply that the commit is a separate input.

The other two lines are the ones no fixture can fix: `actor` is still act's placeholder and `repository` is still a filesystem path, even though the fixture names a pusher and a repository. act takes those from its own defaults and from the git remote, and ignores what the payload says. Worth knowing before you write a workflow condition on either.

## Inputs, three ways

```console runnable
$ act workflow_dispatch --input level=full 2>/dev/null | grep -E "\| event=|\| input_level="
[replay/record]   | event=workflow_dispatch
[replay/record]   | input_level=full

$ cat ../events/dispatch.input
level=quick

$ act workflow_dispatch --input-file ../events/dispatch.input 2>/dev/null | grep "| input_level="
[replay/record]   | input_level=quick

$ act workflow_dispatch -e ../events/dispatch.json --input level=quick 2>/dev/null | grep "| input_level="
[replay/record]   | input_level=full
```

A `workflow_dispatch` input does not need a whole event file. `--input level=full` sets one on the command line, and `--input-file` reads a file of `name=value` lines, which defaults to `.input` in the working directory.

Then the third command settles the precedence, which is the opposite of what most people expect: with both an event file and `--input level=quick`, the manifest says `full`. The **file wins**. The flag is a convenience for a run with no fixture; once there is a fixture, it owns the event, and a flag you typed is silently ignored. A silently ignored flag is worth ten minutes of confusion, so pick one of the three and keep to it — and for anything you intend to replay, pick the file.

## The environment, from a file

```console runnable
$ cat .env
LAB=/home/learner/lab/ci-fundamentals/replay
BUILD_FLAVOUR=plain

$ act push -e ../events/push.json 2>/dev/null | grep -E "\| flavour=|\| lab="
[replay/record]   | flavour=plain
[replay/record]   | lab=/home/learner/lab/ci-fundamentals/replay

$ cat ../env/only-flavour.env
BUILD_FLAVOUR=rich

$ act push -e ../events/push.json --env-file ../env/only-flavour.env 2>/dev/null | grep -E "\| flavour=|\| lab="
[replay/record]   | flavour=rich
[replay/record]   | lab=unset

$ act push -e ../events/push.json --env-file ../env/rich.env 2>/dev/null | grep -E "\| flavour=|\| lab="
[replay/record]   | flavour=rich
[replay/record]   | lab=/home/learner/lab/ci-fundamentals/replay
```

The lab's `.env` holds two variables, and act reads it with no being asked to: `--env-file` defaults to `.env`, which is why every lab in this module has been able to find its own directory through `$LAB`.

Now hand over a different file, one that sets only `BUILD_FLAVOUR`. The manifest says `flavour=rich` and `lab=unset`.

`--env-file` **replaces** the default; it does not add to it. That is a sharp edge worth remembering, because the failure it causes is not a missing variable, it is a program running with a wrong or empty path and doing something plausible with it — writing into the current directory, or into the root of the filesystem, or skipping a step that tests whether the directory exists. The third run uses a file holding both variables and everything is back, which is the habit: one environment file per scenario, complete, not a patch.

On the hosted service the equivalent inputs are the repository's variables and the `env:` blocks in the workflow itself, and the same principle holds: anything the job reads from outside itself is an input to the run, and an input that is not written down is a guess.

## Two replays, byte for byte

```console runnable
$ act push -e ../events/push.json --artifact-server-path ../store-a 2>/dev/null | grep -E "^.replay.*(recorded|Job )"
[replay/record]   | recorded manifest/manifest.txt, 280 bytes
[replay/record] 🏁  Job succeeded

$ act push -e ../events/push.json --artifact-server-path ../store-b 2>/dev/null | grep -E "^.replay.*(recorded|Job )"
[replay/record]   | recorded manifest/manifest.txt, 280 bytes
[replay/record] 🏁  Job succeeded

$ diff ../store-a/1/manifest/manifest.txt ../store-b/1/manifest/manifest.txt && echo "byte for byte"
byte for byte

$ sha256sum ../store-?/1/manifest/manifest.txt | cut -c1-20
4f01b69211a859a01137
4f01b69211a859a01137
```

Now all four inputs are pinned — the event is a file, the commit is the one checked out, the environment is `.env`, the image is the node itself — so the run should be reproducible. Here is the test, and it is the only honest one: run it twice, keep both results, and compare them.

Each run uploads its manifest into its own artifact store, which is the machinery from the caches-and-artifacts lesson doing exactly the job it exists for: making a run's output outlive the run. `diff` says nothing, and the two files hash to the same `4f01b69211a859a01137…`.

Eleven facts, identical twice. That is reproducibility stated as evidence rather than as a hope, and it is a thing you can put in a pipeline: have the job record what it was given, keep the record as an artifact, and compare it with the last known-good one. A diff of two manifests answers "what changed about this run?" in a second, which is a question that otherwise costs an afternoon.

Note what is **not** in the manifest: no timestamp, no run number, no duration, no workspace path. Every one of those varies between two identical runs, and a manifest that includes one can never match. Recording a run means recording its inputs, not its circumstances.

## The image, by digest

```console runnable
$ docker image inspect ubuntu:24.04 --format "{{index .RepoDigests 0}}"
ubuntu@sha256:68ee22004a9109b44973313b02ff7b1de250f1de0f5ecb628d73f579aaff33ac

$ D=$(docker image inspect ubuntu:24.04 --format "{{index .RepoDigests 0}}"); act push -e ../events/push.json -P ubuntu-latest=$D --pull=false 2>/dev/null | grep -E "^.replay.*(Start image|\| sha=|\| release=|Job )"
[replay/record] 🚀  Start image=ubuntu@sha256:68ee22004a9109b44973313b02ff7b1de250f1de0f5ecb628d73f579aaff33ac
[replay/record]   | sha=8a4a02d876214ebd6161bf79eea98c8ef96c819f
[replay/record]   | release=24.04
[replay/record] 🏁  Job succeeded

$ act push -e ../events/push.json -P ubuntu-latest=ubuntu@sha256:0000000000000000000000000000000000000000000000000000000000000000 --pull=false 2>/dev/null | grep -E "failed to resolve|Failure - Set up" | sed "s/: docker.io.*//"
[replay/record] Error response from daemon: failed to resolve reference "docker.io/library/ubuntu@sha256:0000000000000000000000000000000000000000000000000000000000000000"
[replay/record]   ❌  Failure - Set up job
```

The fourth input is the machine, and the way to pin it is a digest.

`docker image inspect` prints the image's repository digest: `ubuntu@sha256:68ee22…`. That string is a content address — it names these exact bytes and cannot be made to name anything else. Pass it to `-P` in place of the tag and the run says `🚀 Start image=ubuntu@sha256:68ee22…`, reports `release=24.04` for the image's own operating system and the same `sha` for the code, and succeeds.

Then try a digest that resolves to nothing. The daemon answers `failed to resolve reference`, `Set up job` fails, and the run stops before a single step executes.

That failure is the feature. A tag is a name somebody can move: `ubuntu:24.04` is a different image this month than last, and a pipeline pinned to a tag changes underneath you with no diff to review and no record of what it used to be. A digest either resolves to the bytes you recorded or fails loudly. The cost is that digests have to be refreshed deliberately — which is the work a dependency bot does for you — and that is the trade: a tag updates itself and tells you nothing, a digest tells you everything and updates when you say. The same argument applies to the actions a workflow calls, where the tag is a git ref and the digest is a commit sha, and the next module makes that a security requirement rather than a reproducibility one.

## What the options say

```console runnable
$ act --help | grep -E "^  -e, --eventpath|--env-file|--input |--input-file"
      --env-file string                                   environment file to read and use as env in the containers (default ".env")
  -e, --eventpath string                                  path to event JSON file
      --input stringArray                                 action input to make available to actions (e.g. --input myinput=foo)
      --input-file string                                 input file to read and use as action input (default ".input")
```

Four options, and between them the four inputs.

`-e, --eventpath` is the event payload, and it has no default: no file, no `github.event`.

`--env-file` is the environment, defaulting to `.env`, and replacing rather than extending it.

`--input` and `--input-file` are the dispatch inputs, the file defaulting to `.input`, both losing to an event file.

The commit is not on this list, because it is not act's to pin: it is whatever your worktree is at, which is the one input you control with Git rather than with a flag.

A local replay therefore pins the trigger, the code, the environment and the image — and cannot pin the actor, the repository identity, the token's permissions, the run number, the concurrency behaviour or the clock. That is not a small list, and the next lesson is about taking it seriously: what a green local run does and does not entitle you to believe about the hosted one.

```task
id: replay-pin-the-commit
title: Show that the event file does not pin the commit
goal: |
  `~/lab/ci-fundamentals/pinning` holds the lab: a bare `origin.git`, a clone `work` two commits deep, and `events/push.json`, a push payload whose `after` field names the clone's current `HEAD`.

  Run the `record` job with that fixture, then check out the previous commit, run it again with the same fixture, and put the clone back on `main`. Write four files in the lab directory, not in the clone:

  - `pinned.txt`: the word `same` if the first run's `sha` matched the fixture's `after`, or `different` if it did not;
  - `detached.txt`: the same word for the second run;
  - `shas.txt`: how many distinct `sha` values the two runs reported between them;
  - `refs.txt`: how many distinct `ref` values they reported.
hints:
  - 'The fixture is JSON; one way to take a value out of it is to grep the line holding the field name and cut the line on the quote character.'
  - 'Each run prints its manifest; keep the two runs in two log files.'
  - '`git checkout HEAD~1` detaches, and `git checkout main` puts it back; neither needs a commit.'
  - '`sort -u | wc -l` counts how many different values a list holds.'
checks:
  - name: With the worktree where the fixture says, they agree
    run: 'cd /home/learner/lab/ci-fundamentals/pinning && cat pinned.txt'
    expect: "same"
  - name: With it somewhere else, they do not
    run: 'cd /home/learner/lab/ci-fundamentals/pinning && cat detached.txt'
    expect: "different"
  - name: Because the commit comes from the worktree
    run: 'cd /home/learner/lab/ci-fundamentals/pinning && cat shas.txt'
    expect: "2"
  - name: While the ref comes from the fixture
    run: 'cd /home/learner/lab/ci-fundamentals/pinning && cat refs.txt'
    expect: "1"
setup: |
  REPLAY_DIR=/home/learner/lab/ci-fundamentals/pinning
  @include shared/replay-start.sh
solution: |
  P=/home/learner/lab/ci-fundamentals/pinning
  cd $P/work
  AFTER=$(grep '"after"' $P/events/push.json | cut -d'"' -f4)
  act push -e $P/events/push.json 2>/dev/null > $P/one.log
  git -c advice.detachedHead=false checkout -q HEAD~1
  act push -e $P/events/push.json 2>/dev/null > $P/two.log
  git checkout -q main
  S1=$(grep "| sha=" $P/one.log | sed "s/.*sha=//")
  S2=$(grep "| sha=" $P/two.log | sed "s/.*sha=//")
  if [ "$S1" = "$AFTER" ]; then echo same > $P/pinned.txt; else echo different > $P/pinned.txt; fi
  if [ "$S2" = "$AFTER" ]; then echo same > $P/detached.txt; else echo different > $P/detached.txt; fi
  printf '%s\n%s\n' "$S1" "$S2" | sort -u | wc -l > $P/shas.txt
  grep -h "| ref=" $P/one.log $P/two.log | sed "s/.*ref=//" | sort -u | wc -l > $P/refs.txt
```

```task
id: replay-what-the-fixture-sets
title: Work out which parts of the context a fixture fills
goal: |
  `~/lab/ci-fundamentals/fixtures` holds the same lab, with three payloads in `events`: `push.json`, `release.json` — the same push with a different ref — and `dispatch.json`, which carries an input.

  Run the job once with each of the three, with the event name each payload is for, and write four files in the lab directory:

  - `message.txt`: the commit message the push run recorded;
  - `refname.txt`: the short ref name the release run recorded;
  - `level.txt`: the input the dispatch run recorded;
  - `nolevel.txt`: how many characters the push run recorded for that same input.
hints:
  - 'The event name is act''s first argument, and `workflow_dispatch` is one of the two this workflow accepts.'
  - 'Every run prints the whole manifest, so one log file per run is enough.'
  - '`sed "s/.*ref_name=//"` keeps what followed the field name.'
  - 'A field the payload says nothing about is not an error; count what you get with `wc -c`, remembering a line ends with a newline.'
checks:
  - name: The payload supplies the commit message
    run: 'cd /home/learner/lab/ci-fundamentals/fixtures && cat message.txt'
    expect: "a second commit"
  - name: And the ref, even for a branch that does not exist
    run: 'cd /home/learner/lab/ci-fundamentals/fixtures && cat refname.txt'
    expect: "release"
  - name: And a dispatch input
    run: 'cd /home/learner/lab/ci-fundamentals/fixtures && cat level.txt'
    expect: "full"
  - name: While a payload that has none leaves it empty
    run: 'cd /home/learner/lab/ci-fundamentals/fixtures && cat nolevel.txt'
    expect: "0"
setup: |
  REPLAY_DIR=/home/learner/lab/ci-fundamentals/fixtures
  @include shared/replay-start.sh
solution: |
  F=/home/learner/lab/ci-fundamentals/fixtures
  cd $F/work
  act push -e $F/events/push.json 2>/dev/null > $F/push.log
  act push -e $F/events/release.json 2>/dev/null > $F/release.log
  act workflow_dispatch -e $F/events/dispatch.json 2>/dev/null > $F/dispatch.log
  grep "| message=" $F/push.log | sed "s/.*message=//" > $F/message.txt
  grep "| ref_name=" $F/release.log | sed "s/.*ref_name=//" > $F/refname.txt
  grep "| input_level=" $F/dispatch.log | sed "s/.*input_level=//" > $F/level.txt
  grep "| input_level=" $F/push.log | sed "s/.*input_level=//" | tr -d '\n' | wc -c > $F/nolevel.txt
```

```task
id: replay-the-environment
title: Find out what an environment file replaces
goal: |
  `~/lab/ci-fundamentals/environs` holds the same lab. The clone has a `.env` setting `LAB` and `BUILD_FLAVOUR`, and beside it are `env/only-flavour.env`, which sets just the flavour, and `env/rich.env`, which sets both.

  Run the job three times with the push fixture — once with no environment option, once with each of those two files — and write four files in the lab directory:

  - `default.txt`: the flavour the first run recorded;
  - `replaced.txt`: the flavour the second run recorded;
  - `lost.txt`: what the second run recorded for `lab`;
  - `whole.txt`: what the third run recorded for `lab`.
hints:
  - 'With no option act still reads a file; its name is in act''s help as a default.'
  - 'Each run prints both fields, so three log files answer all four questions.'
  - 'The job writes `unset` when a variable is not there at all, which is a value you can check for.'
  - 'Nothing here should fail; if a run fails, look at which variable the step needed.'
checks:
  - name: The default file is read with no option at all
    run: 'cd /home/learner/lab/ci-fundamentals/environs && cat default.txt'
    expect: "plain"
  - name: A file given on the command line overrides it
    run: 'cd /home/learner/lab/ci-fundamentals/environs && cat replaced.txt'
    expect: "rich"
  - name: And replaces it, rather than adding to it
    run: 'cd /home/learner/lab/ci-fundamentals/environs && cat lost.txt'
    expect: "unset"
  - name: So a complete file is the only safe kind
    run: 'cd /home/learner/lab/ci-fundamentals/environs && cat whole.txt'
    expect: "/home/learner/lab/ci-fundamentals/environs"
setup: |
  REPLAY_DIR=/home/learner/lab/ci-fundamentals/environs
  @include shared/replay-start.sh
solution: |
  V=/home/learner/lab/ci-fundamentals/environs
  cd $V/work
  act push -e $V/events/push.json 2>/dev/null > $V/one.log
  act push -e $V/events/push.json --env-file $V/env/only-flavour.env 2>/dev/null > $V/two.log
  act push -e $V/events/push.json --env-file $V/env/rich.env 2>/dev/null > $V/three.log
  grep "| flavour=" $V/one.log | sed "s/.*flavour=//" > $V/default.txt
  grep "| flavour=" $V/two.log | sed "s/.*flavour=//" > $V/replaced.txt
  grep "| lab=" $V/two.log | sed "s/.*lab=//" > $V/lost.txt
  grep "| lab=" $V/three.log | sed "s/.*lab=//" > $V/whole.txt
```

```task
id: replay-twice-and-pin-the-image
title: Replay a run twice, then pin the machine it runs on
goal: |
  `~/lab/ci-fundamentals/twice` holds the same lab, with two empty directories `store-a` and `store-b`. The job records its manifest and, when it is given an artifact server, uploads it.

  Run the job twice with the push fixture, each run keeping its manifest in one of those two stores. Then run it once more on the image `ubuntu:24.04` named by its digest rather than its tag, without pulling. Write four files in the lab directory:

  - `same.txt`: the word `identical` if the two stored manifests are the same, or `different` if not;
  - `hashes.txt`: how many distinct checksums the two stored manifests have between them;
  - `host.txt`: the release one of those runs recorded;
  - `image.txt`: the release the digest-pinned run recorded.
hints:
  - 'The option that starts the artifact server also says where it writes; give the two runs different directories.'
  - 'A stored artifact is under the run id, then the artifact name.'
  - '`docker image inspect` with a format of `{{index .RepoDigests 0}}` prints a reference you can pass straight to the option that resolves a label.'
  - 'An image this bare cannot reach the lab or run `curl`, so expect the upload step to say so and the run to pass anyway.'
checks:
  - name: Two pinned runs record the same thing
    run: 'cd /home/learner/lab/ci-fundamentals/twice && cat same.txt'
    expect: "identical"
  - name: Byte for byte
    run: 'cd /home/learner/lab/ci-fundamentals/twice && cat hashes.txt'
    expect: "1"
  - name: One of them ran on the machine
    run: 'cd /home/learner/lab/ci-fundamentals/twice && cat host.txt'
    expect: "26.04"
  - name: And one ran on the image its digest named
    run: 'cd /home/learner/lab/ci-fundamentals/twice && cat image.txt'
    expect: "24.04"
setup: |
  REPLAY_DIR=/home/learner/lab/ci-fundamentals/twice
  @include shared/replay-start.sh
solution: |
  T=/home/learner/lab/ci-fundamentals/twice
  cd $T/work
  act push -e $T/events/push.json --artifact-server-path $T/store-a 2>/dev/null > $T/a.log
  act push -e $T/events/push.json --artifact-server-path $T/store-b 2>/dev/null > $T/b.log
  if diff -q $T/store-a/1/manifest/manifest.txt $T/store-b/1/manifest/manifest.txt > /dev/null; then
    echo identical > $T/same.txt
  else
    echo different > $T/same.txt
  fi
  sha256sum $T/store-?/1/manifest/manifest.txt | cut -d" " -f1 | sort -u | wc -l > $T/hashes.txt
  grep "| release=" $T/a.log | sed "s/.*release=//" > $T/host.txt
  D=$(docker image inspect ubuntu:24.04 --format "{{index .RepoDigests 0}}")
  act push -e $T/events/push.json -P ubuntu-latest=$D --pull=false 2>/dev/null > $T/image.log
  grep "| release=" $T/image.log | sed "s/.*release=//" > $T/image.txt
```

```quiz
id: replay-the-fixture-is-not-the-commit
question: "A failure from last Tuesday is being investigated. The push payload from that run has been saved and is handed to the local runner with `--eventpath`, and the job passes. What has actually been proved?"
options:
  - id: a
    text: "Only that today's code passes with Tuesday's trigger: the payload fills `github.event`, while the commit comes from whatever the worktree is checked out at"
    correct: true
  - id: b
    text: "That the failure is fixed, since the event payload carries the commit and the runner checks it out before the job starts"
  - id: c
    text: "Nothing at all, because a saved payload cannot be replayed against a repository whose branches have since moved"
  - id: d
    text: "That the failure was caused by the trigger rather than the code, since the same payload now produces a pass"
explanation: |
  An event payload is data, and all of it lands in one place: `github.event`. Its `after` and `head_commit.id` fields are two more strings inside that object, and nothing reads them on your behalf. `github.sha` is resolved from the worktree, so a replay with no checkout runs Tuesday's trigger against today's code — which is the one combination nobody asked about, and which passes for the most ordinary reason: the bug was fixed in between. On the hosted service the two agree because the runner's first action is to check out the event's sha, an invisible step that teaches people the payload carries the code. Locally it does not, so a replay is two moves: put the worktree on the commit, then supply the payload. Get the order wrong and the evidence you collect is about a run that never happened.
```

```quiz
id: replay-env-file-replaces
question: "A workflow is debugged locally with `--env-file ci.env`, a file holding the one variable under investigation. The job now fails deep inside a script, complaining about a directory that does not exist. Why?"
options:
  - id: a
    text: "The option replaced the default `.env` rather than adding to it, so every other variable the job relied on is now unset"
    correct: true
  - id: b
    text: "A variable supplied by a file is visible to the job's steps but not to scripts those steps invoke"
  - id: c
    text: "The runner reads both files but resolves the conflict in favour of the shorter one, dropping the longer file's entries"
  - id: d
    text: "Variables from a file arrive after the first step has already run, so earlier steps see none of them"
explanation: |
  `--env-file` names the environment file, and its default is `.env`; naming another one does not add to the default, it takes its place. The failure this causes is rarely a clean one. A missing variable is not an error in a shell script — it expands to nothing — so a path becomes the empty string, a command writes into the working directory or the root of the filesystem, a test that checks whether a directory exists quietly decides it does not, and the eventual complaint names a place far from the cause. The habit that avoids it is to treat an environment file as a complete description of a scenario rather than a patch: copy the default, change the one line, keep the file beside the fixture it belongs with. The same reasoning applies to the hosted side, where the environment is assembled from repository variables, environment-level variables and `env:` blocks — anything the job reads from outside itself is an input, and an input nobody wrote down is a guess.
```

```quiz
id: replay-tag-or-digest
question: "A pipeline that has been green for months starts failing with no change to the repository. The workflow pins its runner image to `ubuntu:24.04`. What is the most likely cause, and what is the fix?"
options:
  - id: a
    text: "The tag now names different bytes than it did before; pin the image by digest so a change becomes a deliberate edit with a diff"
    correct: true
  - id: b
    text: "The tag has been withdrawn, and the only remedy is to move to the next release"
  - id: c
    text: "The image is fine and the cause must be elsewhere, because a tag that includes a version number is immutable"
  - id: d
    text: "The runner is caching an old copy of the image, and a forced pull on every run restores the previous behaviour"
explanation: |
  A tag is a mutable name: `ubuntu:24.04` is republished with security updates, new package versions and occasionally a different base, so a pipeline pinned to it changes underneath you with no commit to blame and no record of what it used to be. A digest is a content address — `ubuntu@sha256:…` names those bytes and can name nothing else — so the same pipeline either resolves to exactly what it resolved to last month or fails immediately with `failed to resolve reference`, before a step runs. That loud failure is the feature: it is a question asked at the right time. The price is that digests must be refreshed deliberately, which is the job a dependency bot does, turning an invisible drift into a pull request somebody reviews. The identical argument applies to the actions a workflow calls, where the mutable name is a git tag and the content address is a commit sha, and there the stakes are not reproducibility but trust.
```

```quiz
id: replay-what-to-record
question: "A job is to write a manifest of itself so that two runs can be compared, and the suggestions include the event name, the commit, the image digest, the start time, the run number and the workspace path. Which belong in it?"
options:
  - id: a
    text: "The event, the commit and the image digest: a manifest records the run's inputs, because anything that varies between two identical runs makes every comparison a difference"
    correct: true
  - id: b
    text: "All of them: the more a manifest records, the more precisely two runs can be told apart"
  - id: c
    text: "The time, the run number and the workspace path, since the inputs are already in the workflow file and need no recording"
  - id: d
    text: "None of them: a checksum of the produced artifact is the only honest record of a run"
explanation: |
  A manifest earns its place by making one question cheap: what was different about this run? That only works if a repeat of the same run produces the same manifest, so the contents must be the run's inputs — the trigger, the commit, the environment, the image, the versions of the tools — and not its circumstances. A timestamp, a run number, a duration, a hostname or a temporary path varies between two runs that are identical in every way that matters, and one of them in the file means every diff is noisy and nobody reads it. Keep the record as an artifact and compare it against the last known-good one, and a question that otherwise costs an afternoon of scrolling through two logs costs a second. The produced artifact's checksum is worth having too, but it answers a different question: the manifest says what went in, the checksum says what came out, and reproducibility is the claim that the first determines the second.
```
