---
id: scalar-enlistments
title: "Scalar enlistments"
summary: "Scalar is Git's opinionated setup for large repositories: one command that clones partially, checks out sparsely, turns on the index and commit-graph settings that keep status fast, and registers the repository for background maintenance. This lesson makes an enlistment against a bare repository on this machine, reads every setting it applied, runs its tasks by hand, and then does the same thing to an ordinary clone with `scalar register`."
minutes: 85
objectives:
  - "Make an enlistment with `scalar clone` from a `file://` URL"
  - "Read the `src` layout and the partial, sparse clone inside it"
  - "Go through the configuration scalar applies, setting by setting"
  - "Widen an enlistment's cone with `git sparse-checkout set`"
  - "List enlistments with `scalar list` and the global `scalar.repo`"
  - "Run `scalar run` tasks by hand and find the prefetch refs"
  - "Compare `scalar register` with `git maintenance register`"
  - "See what `scalar unregister` undoes and what it leaves behind"
sources:
  - title: "scalar(1)"
    url: https://git-scm.com/docs/scalar
  - title: "git-maintenance(1)"
    url: https://git-scm.com/docs/git-maintenance
  - title: "Git's Scalar announcement"
    url: https://github.blog/open-source/git/git-2-38-and-scalar/
resources:
  - title: "git-sparse-checkout(1)"
    url: https://git-scm.com/docs/git-sparse-checkout
    kind: reference
    note: "The cone scalar sets up for you, and the command that widens it."
  - title: "partial-clone technical documentation"
    url: https://git-scm.com/docs/partial-clone
    kind: reference
    note: "The other half of what `scalar clone` does by default."
---

## One command instead of nine

Everything in this part of the course so far has been a dial: a sparse checkout here, a partial clone there, a commit-graph, an untracked cache, a maintenance schedule. Each is a small decision, and a large repository needs most of them.

**Scalar** is those decisions made for you. It ships with Git itself — the same binary, installed beside `git` — and it does three things: it clones the way a large repository wants to be cloned, it applies a list of settings that have been found to help, and it registers the repository so maintenance runs in the background.

The lab holds a repository and a bare copy of it standing in for a server.

```console runnable
$ cd ~/lab/monorepo-operations/scalar

$ ls
src
yard.git

$ git -C src log --oneline
45dcd5b book: the winter rota
c1ce6be book: the stock list and a second round
3768124 book: a round of corrections
dfe84f7 tools: sweeping and counting
d1069e1 docs: handbook, numbers and rota
03aa769 bakery: ovens, flour and buns
7be0fe8 yard: opening, locking and the hose
a0295f8 book: start the yard book

$ scalar list
```

`scalar list` is empty: nothing on this machine is an enlistment yet.

## Cloning

```console runnable
$ scalar clone "file://$HOME/lab/monorepo-operations/scalar/yard.git" mine
Initialized empty Git repository in /home/learner/lab/monorepo-operations/scalar/mine/src/.git/
warning: fetch normally indicates which branches had a forced update,
but that check has been disabled; to re-enable, use '--show-forced-updates'
flag or run 'git config fetch.showForcedUpdates true'
warning: fetch normally indicates which branches had a forced update,
but that check has been disabled; to re-enable, use '--show-forced-updates'
flag or run 'git config fetch.showForcedUpdates true'
Switched to a new branch 'main'
branch 'main' set up to track 'origin/main'.
Your branch is up to date with 'origin/main'.
fatal: neither systemd timers nor crontab are available
warning: could not toggle maintenance

$ ls
mine
src
yard.git

$ ls mine
src

$ ls mine/src
README.md
```

Several things in that output are worth a moment.

The clone was done in two stages — you can see the fetch run twice — because scalar fetches the objects it needs and then checks out, rather than taking everything. The `fetch.showForcedUpdates` warnings come from a setting scalar had already applied to the new repository before fetching into it.

The last two lines are this machine telling the truth: there is no systemd and no cron here, so there is nowhere to hang a background job. Scalar says so and carries on. The enlistment is made and configured; only the *scheduling* is missing, and the rest of this lesson runs those jobs by hand.

And the directory is not what `git clone` would have made. Scalar creates an **enlistment**: a folder holding the repository in a subdirectory called `src`. The idea is that build output, caches and scratch files go beside `src` rather than inside the repository, where they would have to be ignored.

## What is in it

```console runnable
$ cd mine/src

$ git rev-list --count HEAD
8

$ git count-objects -v | grep -E "^(in-pack|packs):"
in-pack: 30
packs: 2

$ git config get remote.origin.promisor
true

$ git config get remote.origin.partialclonefilter
blob:none

$ git sparse-checkout list

$ cat .git/info/sparse-checkout
/*
!/*/
```

A partial clone with a sparse checkout, both set up without being asked for: eight commits, thirty objects, the blobs left on the server until something wants them, and a working tree holding only the files at the top level.

The sparse-checkout file says the same thing in patterns: everything at the root, no directories. `git sparse-checkout list` prints nothing because no directory is in the cone yet. A new enlistment starts as small as it can and grows when you tell it what you are working on.

## Every setting it applied

```console runnable
$ git config list --local | sort
am.keepcr=true
branch.main.merge=refs/heads/main
branch.main.remote=origin
commitgraph.changedpaths=true
commitgraph.generationversion=1
core.autocrlf=false
core.bare=false
core.filemode=true
core.logallrefupdates=true
core.repositoryformatversion=0
core.safecrlf=false
core.untrackedcache=true
credential.https://dev.azure.com.usehttppath=true
extensions.worktreeconfig=true
feature.experimental=false
feature.manyfiles=false
fetch.showforcedupdates=false
fetch.unpacklimit=1
fetch.writecommitgraph=false
gc.auto=0
gui.gcwarning=false
index.skiphash=true
index.threads=true
index.version=4
log.excludedecoration=refs/prefetch/*
merge.renames=true
merge.stat=false
pack.usebitmaps=false
pack.usepathwalk=true
receive.autogc=false
remote.origin.fetch=+refs/heads/*:refs/remotes/origin/*
remote.origin.partialclonefilter=blob:none
remote.origin.promisor=true
remote.origin.url=file:///home/learner/lab/monorepo-operations/scalar/yard.git
status.aheadbehind=false
```

That is one `git config list --local` on a repository nobody has configured. They fall into groups.

**Keeping Git's hands off the repository**: `gc.auto=0` and `receive.autogc=false` stop garbage collection from firing in the middle of your work — maintenance is supposed to be scheduled instead. `maintenance` settings would have joined them if there had been a scheduler to register with.

**Making the index cheap**: `index.version=4` is the compressed format, `index.threads=true` reads it in parallel, `index.skipHash=true` leaves off the trailing checksum, and `core.untrackedCache=true` lets `git status` skip directories whose timestamps have not changed.

**Making history cheap**: `commitGraph.changedPaths=true` writes Bloom filters so `git log -- <path>` can skip commits without opening their trees, `fetch.writeCommitGraph=false` leaves that work to the scheduled task, and `log.excludeDecoration=refs/prefetch/*` keeps the refs that task writes out of your logs.

**Making fetch cheap**: `fetch.showForcedUpdates=false` skips a check that costs a walk, `fetch.unpackLimit=1` keeps incoming objects packed rather than loose, and `status.aheadBehind=false` stops status counting how far ahead the branch is.

**Odds and ends**: `pack.useBitmaps=false`, `merge.renames=true`, a line about line endings, and `credential.https://dev.azure.com.useHttpPath=true` — a leftover from scalar's origins in a Microsoft tool, harmless on a repository that will never talk to that host.

Then `extensions.worktreeConfig=true`, which the previous lesson spent its time on: with it, the sparse settings are per-worktree, so a second working tree can be narrowed differently.

## Widening the cone

An enlistment with only the root files is not much use. Name the directories you need.

```console runnable
$ git sparse-checkout set yard docs
warning: fetch normally indicates which branches had a forced update,
but that check has been disabled; to re-enable, use '--show-forced-updates'
flag or run 'git config fetch.showForcedUpdates true'

$ ls
README.md
docs
yard

$ git sparse-checkout list
docs
yard

$ cat .git/info/sparse-checkout
/*
!/*/
/docs/
/yard/

$ git count-objects -v | grep -E "^(in-pack|packs):"
in-pack: 36
packs: 3
```

The warning is a fetch: the blobs for those two directories were not in the clone, and the cone widening went and got them. Six more objects, one more pack, two directories on disk. Everything else is still on the server.

## Knowing what is an enlistment

```console runnable
$ scalar list
/home/learner/lab/monorepo-operations/scalar/mine/src

$ git config get --global scalar.repo
/home/learner/lab/monorepo-operations/scalar/mine/src
```

`scalar list` is a view of a multi-valued global setting: every registered enlistment is one `scalar.repo` line in your global configuration. That is the whole registry — there is no daemon and no database.

## Running the tasks

Scalar's background jobs are also available to run by hand, which is exactly what is needed on a machine with no scheduler.

```console runnable
$ scalar run
usage: scalar run <task> [<enlistment>]
       Tasks:
       	config
       	commit-graph
       	fetch
       	loose-objects
       	pack-files
       


$ scalar run commit-graph

$ ls .git/objects/info/commit-graphs
commit-graph-chain
graph-db543877ed6f5fdb0a2888f438d7e2881f79315a.graph

$ scalar run fetch
warning: fetch normally indicates which branches had a forced update,
but that check has been disabled; to re-enable, use '--show-forced-updates'
flag or run 'git config fetch.showForcedUpdates true'

$ git for-each-ref --format="%(refname)" refs/prefetch
refs/prefetch/remotes/origin/main

$ git log --oneline -1 refs/prefetch/remotes/origin/main
45dcd5b book: the winter rota

$ git config get log.excludeDecoration
refs/prefetch/*
```

Five tasks. `commit-graph` writes an incremental commit-graph chain under `objects/info/commit-graphs`. `fetch` is the interesting one: it fetches from the remote but writes the results under `refs/prefetch/`, leaving your `origin/*` refs exactly where they were, so the objects are already local when you choose to fetch for real. That is why scalar sets `log.excludeDecoration` — without it, every log line would be decorated with prefetch refs.

`loose-objects` packs stray objects a few at a time, and `pack-files` consolidates the pack directory. All five are the same tasks `git maintenance run` knows, under scalar's names.

## The same thing without scalar

Nothing scalar does is private to it. `git maintenance register` is the registration half on its own.

```console runnable
$ cd ~/lab/monorepo-operations/scalar

$ git clone -q "file://$HOME/lab/monorepo-operations/scalar/yard.git" plain

$ cd plain

$ git maintenance register

$ git config list --local | grep maintenance
maintenance.auto=false
maintenance.strategy=incremental

$ git config get --global maintenance.repo
/home/learner/lab/monorepo-operations/scalar/plain

$ git maintenance run --task=commit-graph

$ ls .git/objects/info/commit-graphs
commit-graph-chain
graph-558eedf0341380a26ab0b500882ee816fde1d750.graph
```

It writes two settings into the repository and adds it to a global list, and it needs no scheduler to do that, which is why it is silent where `scalar register` is not. `git maintenance run --task=<name>` then runs a task on demand, and the commit-graph it writes is the same kind of file in the same place.

The difference is scope. `git maintenance register` registers a repository for maintenance. `scalar register` does that *and* applies the whole list of settings from earlier in this lesson.

## Adopting a repository you already have

```console runnable
$ scalar register
fatal: neither systemd timers nor crontab are available
warning: could not toggle maintenance

$ scalar list
/home/learner/lab/monorepo-operations/scalar/mine/src
/home/learner/lab/monorepo-operations/scalar/plain

$ git config get gc.auto
0

$ git config get index.version
4

$ git config get core.untrackedCache
true

$ git config get fetch.showForcedUpdates
false

$ ls
README.md
bakery
docs
tools
yard
```

An ordinary full clone, with every file on disk, is now an enlistment: the same `gc.auto`, the same index version, the same untracked cache. `scalar register` does not make a repository partial or sparse — those are decisions taken when cloning — so this one keeps its complete checkout and simply gets the settings and the registration.

Note the enlistment does not have to look like one: there is no `src` directory here, and `scalar list` does not care.

## Letting go

```console runnable
$ scalar unregister
/home/learner/lab/monorepo-operations/scalar/plain

$ scalar list
/home/learner/lab/monorepo-operations/scalar/mine/src

$ git config get --global --all scalar.repo
/home/learner/lab/monorepo-operations/scalar/mine/src

$ git config get --global maintenance.repo

$ git config get gc.auto
0

$ git config get index.version
4
```

Unregistering prints the path it removed, takes it out of `scalar list` and out of the global registry, and — if there were a scheduler — would stop the background jobs.

What it does not do is undo the configuration. `gc.auto` is still zero and the index is still version 4, because those are settings you might have chosen for yourself and scalar will not guess. If you want them gone, remove them with `git config unset`, one at a time, from the list earlier in this lesson.

## When something is wrong

```console runnable
$ cd ../mine/src

$ scalar diagnose
Collecting diagnostic info

git version 2.53.0
cpu: aarch64
no commit associated with this build
sizeof-long: 8
sizeof-size_t: 8
shell-path: /bin/sh
rust: disabled
gettext: enabled
libcurl: 8.18.0
zlib: 1.3.1
SHA-1: SHA1_DC
SHA-256: SHA256_BLK
default-ref-format: files
default-hash: sha1
Repository root: /home/learner/lab/monorepo-operations/scalar/mine/src
Available space on '/home/learner/lab/monorepo-operations/scalar/mine/src': 195.77 GiB (mount flags 0x1000)

Diagnostics complete.
All of the gathered info is captured in '/home/learner/lab/monorepo-operations/scalar/mine/src/.scalarDiagnostics/git-diagnostics-20261020_152514.zip'

$ ls .scalarDiagnostics
git-diagnostics-20261020_152514.zip
```

`scalar diagnose` collects the build information, the repository's size and configuration and a copy of its logs into a zip file named after the moment you ran it, for attaching to a bug report. It writes inside the repository, under `.scalarDiagnostics`, so remember to delete it afterwards.

## Where that leaves the lab

```console runnable
$ cd ~/lab/monorepo-operations/scalar

$ scalar unregister mine
/home/learner/lab/monorepo-operations/scalar/mine/src

$ scalar list

$ ls
mine
plain
src
yard.git
```

Two repositories made the same way from the same server, one of them an enlistment and now neither of them registered.

Scalar is worth reaching for when a repository is big enough that the defaults hurt, and when you would otherwise be writing the same nine `git config` lines on every machine. It is not magic, and on a machine like this one — no systemd, no cron — the maintenance half of it has to be run by hand. The settings it applies are the lasting part; see [[maintenance-and-integrity]] for the tasks themselves and [[sparse-and-partial]] for the two controls it turns on by default.

## Practice

```task
id: scalar-clone-an-enlistment
title: Make an enlistment
goal: |
  Work in `~/lab/monorepo-operations/sc-clone`, which holds `src` and the bare `yard.git`.

  Make an enlistment called `mine` from `yard.git`, using a `file://` URL.
hints:
  - '`scalar clone <url> <directory>` takes the same kind of URL as `git clone`.'
  - 'The URL is `file:///home/learner/lab/monorepo-operations/sc-clone/yard.git`, and `$HOME` saves typing.'
  - 'Expect a complaint about systemd and crontab at the end; the enlistment is still made.'
checks:
  - name: The enlistment holds the repository in src
    run: "ls /home/learner/lab/monorepo-operations/sc-clone/mine"
    expect: "src"
  - name: It was cloned without the file contents
    run: "cd /home/learner/lab/monorepo-operations/sc-clone/mine/src && git config get remote.origin.partialclonefilter"
    expect: "blob:none"
  - name: And checked out sparsely, so only the top level is on disk
    run: "ls /home/learner/lab/monorepo-operations/sc-clone/mine/src"
    expect: "README.md"
  - name: Scalar knows about it
    run: "scalar list | grep -c '/sc-clone/mine/src'"
    expect: "1"
setup: |
  SCALAR_DIR=/home/learner/lab/monorepo-operations/sc-clone
  @include shared/scalar-start.sh
solution: |
  cd ~/lab/monorepo-operations/sc-clone
  scalar clone "file://$HOME/lab/monorepo-operations/sc-clone/yard.git" mine
  ls mine/src
```

```task
id: scalar-widen-the-cone
title: Widen an enlistment
goal: |
  Work in `~/lab/monorepo-operations/sc-wide`, which already holds the enlistment `mine`.

  Bring the `tools` and `yard` directories into the working tree, and nothing else.
hints:
  - 'The cone is an ordinary sparse checkout: `git sparse-checkout set` takes the directories.'
  - 'Run it inside `mine/src`.'
  - 'Fetching the file contents for those directories is part of the job, and happens by itself.'
checks:
  - name: Two directories and the top level are on disk
    run: "ls /home/learner/lab/monorepo-operations/sc-wide/mine/src"
    expect: |
      README.md
      tools
      yard
  - name: The cone names exactly those two
    run: "cd /home/learner/lab/monorepo-operations/sc-wide/mine/src && git sparse-checkout list"
    expect: |
      tools
      yard
  - name: The pattern file grew to four lines
    run: "wc -l < /home/learner/lab/monorepo-operations/sc-wide/mine/src/.git/info/sparse-checkout"
    expect: "4"
  - name: And it is still a partial clone
    run: "cd /home/learner/lab/monorepo-operations/sc-wide/mine/src && test \"$(git sparse-checkout list | wc -l)\" = \"2\" && git config get remote.origin.partialclonefilter"
    expect: "blob:none"
setup: |
  SCALAR_DIR=/home/learner/lab/monorepo-operations/sc-wide
  @include shared/scalar-start.sh
  cd /home/learner/lab/monorepo-operations/sc-wide
  scalar clone "file:///home/learner/lab/monorepo-operations/sc-wide/yard.git" mine >/dev/null 2>&1
solution: |
  cd ~/lab/monorepo-operations/sc-wide/mine/src
  git sparse-checkout set tools yard
  git sparse-checkout list
  ls
```

```task
id: scalar-register-an-existing-clone
title: Adopt an ordinary clone
goal: |
  Work in `~/lab/monorepo-operations/sc-reg`, which holds an ordinary full clone called `plain`.

  Give it scalar's settings and put it in scalar's list, without re-cloning it.
hints:
  - '`scalar register` works on the repository you are standing in.'
  - 'It will complain about the scheduler, as `scalar clone` did, and still do its job.'
  - 'Check with `scalar list` and with `git config list --local`.'
checks:
  - name: Scalar knows about it
    run: "scalar list | grep -c '/sc-reg/plain'"
    expect: "1"
  - name: Automatic garbage collection is off
    run: "cd /home/learner/lab/monorepo-operations/sc-reg/plain && git config get gc.auto"
    expect: "0"
  - name: The index is the compressed version
    run: "cd /home/learner/lab/monorepo-operations/sc-reg/plain && git config get index.version"
    expect: "4"
  - name: And the untracked cache is on
    run: "cd /home/learner/lab/monorepo-operations/sc-reg/plain && git config get core.untrackedCache"
    expect: "true"
setup: |
  SCALAR_DIR=/home/learner/lab/monorepo-operations/sc-reg
  @include shared/scalar-start.sh
  cd /home/learner/lab/monorepo-operations/sc-reg
  git clone -q "file:///home/learner/lab/monorepo-operations/sc-reg/yard.git" plain
solution: |
  cd ~/lab/monorepo-operations/sc-reg/plain
  scalar register
  scalar list
  git config get gc.auto
```

```task
id: scalar-unregister-keeps-the-settings
title: Unregister, and see what stays
goal: |
  Work in `~/lab/monorepo-operations/sc-drop`, which holds `plain`, a clone that is already registered with scalar.

  Take it out of scalar's list, and leave the repository otherwise exactly as it is.
hints:
  - '`scalar unregister` is the opposite of `scalar register`, and prints the path it removed.'
  - 'It removes the registration, not the configuration.'
  - 'Prove it afterwards with `git config get gc.auto`.'
checks:
  - name: Scalar no longer lists it
    run: "scalar list | grep -c '/sc-drop/plain'"
    expect: "0"
  - name: And it is out of the global registry
    run: "git config get --global --all scalar.repo | grep -c '/sc-drop/plain'"
    expect: "0"
  - name: The settings it applied are still there
    run: "cd /home/learner/lab/monorepo-operations/sc-drop/plain && test \"$(scalar list | grep -c '/sc-drop/plain')\" = \"0\" && git config get gc.auto"
    expect: "0"
  - name: All of them, not just that one
    run: "cd /home/learner/lab/monorepo-operations/sc-drop/plain && test \"$(scalar list | grep -c '/sc-drop/plain')\" = \"0\" && git config get fetch.showForcedUpdates"
    expect: "false"
setup: |
  SCALAR_DIR=/home/learner/lab/monorepo-operations/sc-drop
  @include shared/scalar-start.sh
  cd /home/learner/lab/monorepo-operations/sc-drop
  git clone -q "file:///home/learner/lab/monorepo-operations/sc-drop/yard.git" plain
  cd /home/learner/lab/monorepo-operations/sc-drop/plain
  scalar register >/dev/null 2>&1
solution: |
  cd ~/lab/monorepo-operations/sc-drop/plain
  scalar unregister
  scalar list
  git config get gc.auto
```

## Check yourself

```quiz
id: scalar-what-clone-makes
question: "`scalar clone <url> mine` finishes. What is in `mine`?"
options:
  - id: a
    text: "A directory called `src` holding a partial, sparse clone"
    correct: true
  - id: b
    text: "The working tree, exactly as `git clone` would have left it"
  - id: c
    text: "A bare repository, with working trees added separately"
  - id: d
    text: "A full clone with background maintenance running inside it"
explanation: |
  An enlistment is a folder with the repository in `src`, so that build output and caches have somewhere to live outside the working tree. The clone inside it is partial — `remote.origin.partialclonefilter` is `blob:none` — and sparse, with only the top-level files checked out until you name a directory.
```

```quiz
id: scalar-no-scheduler
question: "`scalar clone` ends with `fatal: neither systemd timers nor crontab are available` and `warning: could not toggle maintenance`, then exits successfully. What is the state of the enlistment?"
options:
  - id: a
    text: "Cloned and configured; only the background schedule is missing"
    correct: true
  - id: b
    text: "Half-cloned, and it should be deleted and retried"
  - id: c
    text: "Cloned, but with none of scalar's settings applied"
  - id: d
    text: "Cloned and scheduled, with the warning referring to the server"
explanation: |
  The clone, the configuration and the registration all happened; the only failure was finding somewhere to hang a periodic job, which needs systemd or cron on the machine. The tasks are still there to run: `scalar run <task>` and `git maintenance run --task=<name>` do the same work on demand.
```

```quiz
id: scalar-prefetch-refs
question: "`scalar run fetch` finishes. Where did the objects it fetched end up, and where did the refs?"
options:
  - id: a
    text: "Objects in the object store; refs under `refs/prefetch/`, leaving `origin/*` untouched"
    correct: true
  - id: b
    text: "Both in the usual places, exactly as `git fetch` would leave them"
  - id: c
    text: "In a staging area, until `git fetch` promotes them"
  - id: d
    text: "Nowhere: the prefetch task only warms the commit-graph"
explanation: |
  The point of the prefetch task is to make your next real fetch fast without moving the refs you work against, which would make branches look updated when you had not asked. The objects arrive; the refs are written under `refs/prefetch/`; and `log.excludeDecoration=refs/prefetch/*` keeps them out of your log decorations.
```

```quiz
id: scalar-unregister-leaves
question: "You run `scalar unregister` in an enlistment. Which of these is still true afterwards?"
options:
  - id: a
    text: "`gc.auto` is still 0 and the index is still version 4"
    correct: true
  - id: b
    text: "The repository has been returned to Git's defaults"
  - id: c
    text: "The repository is still in `scalar list`, but inactive"
  - id: d
    text: "The working tree has been deleted along with the registration"
explanation: |
  Unregistering removes the enlistment from the global `scalar.repo` list and stops the scheduled jobs. The local configuration stays: those are ordinary settings that you might have chosen yourself, and scalar does not try to work out which ones were its idea. Removing them is a `git config unset` at a time. Deleting the enlistment directory is a different command again, `scalar delete`.
```
