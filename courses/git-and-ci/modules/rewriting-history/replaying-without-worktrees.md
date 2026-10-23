---
id: replaying-without-worktrees
title: Experimental replay without checkout
summary: "git replay rebases commits with no worktree, no index and no checkout: it writes the new commits and then either moves the refs itself or prints the ref updates it proposes, one line per branch, in exactly the format git update-ref --stdin reads. This lesson runs it on a bare repository, reads the proposal, applies it as one atomic transaction, undoes it by swapping two fields, and finds out what happens when a replay hits a conflict."
minutes: 50
objectives:
  - "Explain why git rebase cannot run in a bare repository and git replay can"
  - "Read a git replay --ref-action=print proposal and say what each field is"
  - "Apply a proposal with git update-ref --stdin and undo it from the same line"
  - "Move a stacked pair of branches in one transaction with --contained"
  - "Use --advance to move the base branch instead of the topic"
  - "Show that an update-ref batch is atomic and that a conflicting replay changes nothing"
sources:
  - title: "git-replay"
    url: https://git-scm.com/docs/git-replay
  - title: "git-update-ref, the --stdin format"
    url: https://git-scm.com/docs/git-update-ref#_commands
resources:
  - title: "git-update-ref, logging updates"
    url: https://git-scm.com/docs/git-update-ref#_logging_updates
    kind: reference
    note: "When a ref update is written to a reflog, and why a bare repository writes none by default."
---

## Rebasing a repository nobody has checked out

Every rewrite so far has needed a worktree. `git rebase` checks commits out one at a time, puts the result in the index, and stops to let you fix conflicts in files on disk. That is fine on your own machine and impossible on a server, where the repository is bare: there is no working copy, no index, nothing to check out into.

`git replay` is the Git 2.53 answer. It reads commits, merges them onto a new base in memory, writes the new commits, and never touches a worktree because there is none to touch. It is marked EXPERIMENTAL in its own usage text, its options may still change, and it has one hard limit: a conflict ends the run rather than waiting for you.

The lab is a single bare repository. It is built in a scratch clone, which is then deleted, so that nothing on disk can be confused for a checkout.

```console runnable
$ mkdir -p ~/lab/rewriting-history/replay

$ cd ~/lab/rewriting-history/replay

$ git init -q -b main build

$ cd build

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\nDeliveries leave at six.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ git switch -c oven
Switched to a new branch 'oven'

$ printf 'Deck oven: 40 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the oven list'

$ git switch -c timer
Switched to a new branch 'timer'

$ printf 'Timer: 90 seconds a side\n' > timer.md

$ git add timer.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Time the deck oven'

$ git switch -c gate main
Switched to a new branch 'gate'

$ printf 'The yard opens at five.\nDeliveries leave at seven.\n' > yard.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -a -m 'Move the delivery run to seven'

$ git switch -c sign main
Switched to a new branch 'sign'

$ printf 'Yard sign: closed on Sundays\n' > sign.md

$ git add sign.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -m 'Put up the Sunday sign'

$ git switch main
Switched to branch 'main'

$ printf 'The yard opens at five.\nDeliveries leave at half past six.\n' > yard.md

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q -a -m 'Move the delivery run to half past six'

$ cd ..

$ git clone --bare build yard.git
Cloning into bare repository 'yard.git'...
done.

$ rm -rf build

$ git -C yard.git config set --local user.name "Yard Server"

$ git -C yard.git config set --local user.email server@example.com

$ git -C yard.git branch -v
  gate  28f03d1 Move the delivery run to seven
* main  fec5615 Move the delivery run to half past six
  oven  5cf9fa6 Add the oven list
  sign  9b93c99 Put up the Sunday sign
  timer 73b9ce9 Time the deck oven

$ git -C yard.git log --oneline --graph --decorate --all
* fec5615 (HEAD -> main) Move the delivery run to half past six
| * 9b93c99 (sign) Put up the Sunday sign
|/  
| * 28f03d1 (gate) Move the delivery run to seven
|/  
| * 73b9ce9 (timer) Time the deck oven
| * 5cf9fa6 (oven) Add the oven list
|/  
* a33e23c Start the yard book
```

Five branches off one root: `main` has moved the delivery run, `oven` and `timer` are a stack of two commits, `gate` edits the same line of `yard.md` that `main` did, and `sign` adds a file of its own.

## What a bare repository refuses

The repository is bare, which means the files that are usually tucked inside `.git` sit at the top level and there is no checkout beside them.

```console runnable
$ ls yard.git
HEAD
config
description
hooks
info
objects
packed-refs
refs

$ git -C yard.git rev-parse --is-bare-repository
true

$ git -C yard.git worktree list
/home/learner/lab/rewriting-history/replay/yard.git (bare)

$ git -C yard.git status
fatal: this operation must be run in a work tree

$ git -C yard.git rebase main timer
fatal: this operation must be run in a work tree
```

`git worktree list` names one entry and marks it bare. `git status` and `git rebase` both stop at the same wall: the operation needs a work tree, and there isn't one. Nothing in that message is about permissions or about the branch; the commands simply have nowhere to put files.

## The proposal

`git replay` takes a range and a destination. `--onto main main..timer` means: take the commits reachable from `timer` but not from `main`, and rebuild them on top of `main`.

The interesting option is `--ref-action`. With `update`, which is the default in this version, replay moves the refs itself and says nothing. With `print`, it writes the commits and then prints what it would do instead of doing it.

```console runnable
$ git -C yard.git replay --onto main --ref-action=print main..timer > proposal.txt

$ cat proposal.txt
update refs/heads/timer e3a660d29f5a36b316651c6ca0333cdce398a86d 73b9ce9893151e1e86c2302412ad903a1dbd5ff2

$ new=$(cut -d' ' -f3 proposal.txt)

$ git -C yard.git cat-file -t $new
commit

$ git -C yard.git log --oneline -3 $new
e3a660d Time the deck oven
e9123e7 Add the oven list
fec5615 Move the delivery run to half past six

$ git -C yard.git branch -v
  gate  28f03d1 Move the delivery run to seven
* main  fec5615 Move the delivery run to half past six
  oven  5cf9fa6 Add the oven list
  sign  9b93c99 Put up the Sunday sign
  timer 73b9ce9 Time the deck oven
```

One line, four fields: the word `update`, the full ref name, the new value, the old value. That is exactly the input language of `git update-ref --stdin`, which is the point of the format.

The new commit already exists: `cat-file -t` says it is a commit, and logging it shows the rebuilt stack sitting on top of `main` — including a new copy of the oven commit, because the whole range was rebuilt, not just the tip. Nothing points at any of it yet. `git branch -v` still shows `timer` at its old commit. Until some ref names those commits they are unreachable objects, and a garbage collection will eventually sweep them away.

Your hashes will not match the ones printed here. Replay stamps each rebuilt commit with a fresh committer date, so the same replay run a second later produces different hashes.

## Applying it

```console runnable
$ git -C yard.git update-ref --stdin < proposal.txt

$ git -C yard.git branch -v
  gate  28f03d1 Move the delivery run to seven
* main  fec5615 Move the delivery run to half past six
  oven  5cf9fa6 Add the oven list
  sign  9b93c99 Put up the Sunday sign
  timer e3a660d Time the deck oven

$ git -C yard.git log --oneline --graph --decorate --all
* e3a660d (timer) Time the deck oven
* e9123e7 Add the oven list
* fec5615 (HEAD -> main) Move the delivery run to half past six
| * 9b93c99 (sign) Put up the Sunday sign
|/  
| * 28f03d1 (gate) Move the delivery run to seven
|/  
| * 5cf9fa6 (oven) Add the oven list
|/  
* a33e23c Start the yard book
```

`update-ref --stdin` read the line, checked that `timer` really was at the old value, and moved it. The graph now shows the rebuilt stack on `main` — and `oven` still sitting on the root commit, pointing at the original commit whose copy is now part of `timer`'s history.

That is the first thing to understand about `--onto` without further options: it rebuilt every commit in the range, but it only proposed an update for the branch you named at the end of the range. Any other branch pointing into that range is left behind.

## What replay stamped on the commits

```console runnable
$ git -C yard.git log --format='%h author %an %ad committer %cn %cd' --date=short -3 timer
e3a660d author Hillside Bakery 2026-09-22 committer Yard Server 2026-10-20
e9123e7 author Hillside Bakery 2026-09-21 committer Yard Server 2026-10-20
fec5615 author Hillside Bakery 2026-09-25 committer Hillside Bakery 2026-09-25

$ git -C yard.git config get --show-origin user.name
file:config	Yard Server
```

The author and the author date survived; the committer is new. In a bare repository there is no `--global` identity belonging to a person, so the committer is whatever identity the repository itself is configured with — here the `Yard Server` entry written into the repository's own config file, which `--show-origin` confirms came from `file:config`.

This is the same split as every other rewrite: authorship is a record of who wrote the change, the committer line is a record of who produced this particular commit object, and because the committer line is part of the commit, the hash changes with it.

## Undoing it from the line you kept

A bare repository does not write reflogs. `core.logAllRefUpdates` defaults to true only when there is a worktree; here it is not set at all, and `git reflog show` for the branch has nothing to print.

```console runnable
$ git -C yard.git config get --default "(not set)" core.logAllRefUpdates
(not set)

$ git -C yard.git reflog show timer | wc -l
0

$ awk '{print $1, $2, $4, $3}' proposal.txt
update refs/heads/timer 73b9ce9893151e1e86c2302412ad903a1dbd5ff2 e3a660d29f5a36b316651c6ca0333cdce398a86d

$ awk '{print $1, $2, $4, $3}' proposal.txt | git -C yard.git update-ref --stdin

$ git -C yard.git branch -v
  gate  28f03d1 Move the delivery run to seven
* main  fec5615 Move the delivery run to half past six
  oven  5cf9fa6 Add the oven list
  sign  9b93c99 Put up the Sunday sign
  timer 73b9ce9 Time the deck oven
```

So the saved proposal is the undo record. Swapping the third and fourth fields turns the line into its own inverse: set `timer` back to the old value, and refuse unless it currently holds the new one. The second `update-ref` run puts the branch back exactly where it was, and the same safety check applies in reverse — if anything else had moved `timer` in the meantime, the undo would have been rejected rather than silently clobbering it.

Keep the output of every `--ref-action=print` run. On a server it is the only record you have.

## Advancing the base instead of the topic

`--advance <branch>` asks a different question. Instead of moving the topic onto the base, it rebuilds the range and moves the branch you name to the result — the server-side equivalent of fast-forwarding a trunk with somebody's work.

```console runnable
$ git -C yard.git replay --advance main --ref-action=print main..sign > advance.txt

$ cat advance.txt
update refs/heads/main 507b2864e817ef48fa4d8b97a8e06d0236c56e92 fec5615778a9192cc05c429b253dd0866d3c732a

$ git -C yard.git update-ref --stdin < advance.txt

$ git -C yard.git branch -v
  gate  28f03d1 Move the delivery run to seven
* main  507b286 Put up the Sunday sign
  oven  5cf9fa6 Add the oven list
  sign  9b93c99 Put up the Sunday sign
  timer 73b9ce9 Time the deck oven

$ git -C yard.git log --oneline --graph --decorate --all
* 507b286 (HEAD -> main) Put up the Sunday sign
* fec5615 Move the delivery run to half past six
| * 9b93c99 (sign) Put up the Sunday sign
|/  
| * 28f03d1 (gate) Move the delivery run to seven
|/  
| * 73b9ce9 (timer) Time the deck oven
| * 5cf9fa6 (oven) Add the oven list
|/  
* a33e23c Start the yard book

$ git -C yard.git update-ref -d refs/heads/sign

$ git -C yard.git branch -v
  gate  28f03d1 Move the delivery run to seven
* main  507b286 Put up the Sunday sign
  oven  5cf9fa6 Add the oven list
  timer 73b9ce9 Time the deck oven
```

The proposed update is for `refs/heads/main`, not for `sign`. After applying it, `main` carries the Sunday sign commit and `sign` still points at the original, which is now a duplicate nobody needs. Deleting a branch without a worktree is `git update-ref -d`, which is the plumbing behind `git branch -d` and does not care that there is no checkout.

## Moving a whole stack

`--contained` is the answer to the stranded `oven` branch from earlier: it updates every branch that points at a commit inside the range, not only the one at the tip.

```console runnable
$ git -C yard.git replay --onto main --contained --ref-action=print main..timer > stack.txt

$ cat stack.txt
update refs/heads/oven a377652eda2303f471e361b4e09c8c488ac8046c 5cf9fa6f23b608d4e7915d5560c0be885f73428a
update refs/heads/timer fa5075ece8a7c6fc46989cac8ca4b0c76cd466df 73b9ce9893151e1e86c2302412ad903a1dbd5ff2

$ git -C yard.git update-ref --stdin < stack.txt

$ git -C yard.git branch -v
  gate  28f03d1 Move the delivery run to seven
* main  507b286 Put up the Sunday sign
  oven  a377652 Add the oven list
  timer fa5075e Time the deck oven

$ git -C yard.git log --oneline --graph --decorate --all
* fa5075e (timer) Time the deck oven
* a377652 (oven) Add the oven list
* 507b286 (HEAD -> main) Put up the Sunday sign
* fec5615 Move the delivery run to half past six
| * 28f03d1 (gate) Move the delivery run to seven
|/  
* a33e23c Start the yard book
```

Two lines this time, one per branch, fed to one `update-ref` run. Both branches land on the new `main` in a single transaction, and the graph is finally a straight line with `gate` as the only side branch left.

## One transaction, all or nothing

`git update-ref --stdin` is transactional: it takes the lock on every ref first, checks every old value, and only then writes. If any check fails, nothing happens at all.

Here is that property on purpose. The file starts with a valid `create` line for a brand new branch, and is followed by the stack proposal that has already been applied, so its old values are out of date.

```console runnable
$ tip=$(git -C yard.git rev-parse timer)

$ printf 'create refs/heads/review %s\n' "$tip" > mixed.txt

$ cat stack.txt >> mixed.txt

$ cat mixed.txt
create refs/heads/review fa5075ece8a7c6fc46989cac8ca4b0c76cd466df
update refs/heads/oven a377652eda2303f471e361b4e09c8c488ac8046c 5cf9fa6f23b608d4e7915d5560c0be885f73428a
update refs/heads/timer fa5075ece8a7c6fc46989cac8ca4b0c76cd466df 73b9ce9893151e1e86c2302412ad903a1dbd5ff2

$ git -C yard.git update-ref --stdin < mixed.txt
fatal: cannot lock ref 'refs/heads/oven': is at a377652eda2303f471e361b4e09c8c488ac8046c but expected 5cf9fa6f23b608d4e7915d5560c0be885f73428a

$ git -C yard.git branch -v
  gate  28f03d1 Move the delivery run to seven
* main  507b286 Put up the Sunday sign
  oven  a377652 Add the oven list
  timer fa5075e Time the deck oven
```

The error names the first ref whose value did not match and reports both values: it is at one commit but the file expected another. Notice what did not happen — `review` was not created, even though its line was perfectly valid and came first. The whole batch was rolled back.

That check is the same idea as a lease on a force push, moved down into the plumbing. A `create` line fails if the ref already exists, an `update` line fails if the old value does not match, and a `delete` line can also carry an expected old value. Scripts that move refs on a server should always write the old value; the alternative is a race with whoever pushed a second ago.

## When replay cannot finish

`gate` edits the same line of `yard.md` that `main` rewrote. Rebuilding it on `main` is a conflict, and there is no worktree to resolve it in.

```console runnable
$ git -C yard.git log --oneline -1 gate
28f03d1 Move the delivery run to seven

$ git -C yard.git replay --onto main --ref-action=print main..gate; echo "status $?"
status 1

$ git -C yard.git replay --onto main --ref-action=print main..gate 2>&1 | wc -c
0

$ git -C yard.git log --oneline -1 gate
28f03d1 Move the delivery run to seven
```

Read that carefully, because it is the sharpest edge in this command. The replay printed nothing at all — not a conflict report, not an error message, not a single byte on either stream — and exited with status 1. The branch was not touched.

So a script that pipes `git replay` straight into `git update-ref --stdin` and ignores the exit status does not break anything, but it silently does nothing and reports success. Check the status.

Conflicts are the one job replay cannot do. Resolving them needs files on disk, which means a clone, a worktree, `git rebase`, and the sequencer from the previous lesson.

## Where that leaves things

```console runnable
$ git -C yard.git branch -v
  gate  28f03d1 Move the delivery run to seven
* main  507b286 Put up the Sunday sign
  oven  a377652 Add the oven list
  timer fa5075e Time the deck oven

$ git -C yard.git log --oneline --graph --decorate --all
* fa5075e (timer) Time the deck oven
* a377652 (oven) Add the oven list
* 507b286 (HEAD -> main) Put up the Sunday sign
* fec5615 Move the delivery run to half past six
| * 28f03d1 (gate) Move the delivery run to seven
|/  
* a33e23c Start the yard book

$ ls
advance.txt
mixed.txt
proposal.txt
stack.txt
yard.git

$ git -C yard.git count-objects -v | head -2
count: 30
size: 120
```

A rebased stack, a trunk that was fast-forwarded, a conflicting branch left exactly as it was, and four text files that are the whole audit trail of the session. The object count includes the commits from the attempt that was undone and the ones replay built before the conflict stopped it; they are unreachable and a garbage collection will remove them.

## What to remember

`git rebase` needs a worktree. `git replay` does not, which is what makes rebasing possible in a bare repository.

`--ref-action=print` writes the new commits and prints the ref updates it proposes, as `update <ref> <new> <old>`. That is the input format of `git update-ref --stdin`. The default in this version is `update`, which moves the refs and prints nothing.

Replay keeps the author and the author date and writes a new committer line, taken from whatever identity the repository is configured with.

`--onto <base> <range>` moves the branch at the tip of the range. `--contained` moves every branch pointing inside the range. `--advance <branch>` moves the named branch to the rebuilt tip instead.

`git update-ref --stdin` is one atomic transaction. Every line's expected old value is checked before anything is written, and one failure rolls back the lot.

A bare repository writes no reflogs by default, so the printed proposal is your only undo record. Swapping its last two fields inverts it.

A replay that hits a conflict prints nothing and exits 1. Nothing but the exit status tells you.

Writing refs directly, reflogs and the storage behind them are [[refs-and-storage]]. Running a shared repository and what it will accept over the wire is [[hosting-and-transports]]. Rebuilding whole histories rather than single stacks is [[migration-and-history-repair]].

```quiz
id: replay-why-bare
question: "Why can git replay run in a bare repository when git rebase cannot?"
options:
  - text: "Replay merges commits in memory and writes objects, so it never needs a checkout or an index"
    correct: true
  - "Replay runs as the server user, which has permission to write the refs"
  - "Replay creates a temporary worktree and removes it afterwards"
  - "Replay only moves refs and does not create any commits"
explain: "Rebase checks each commit out and uses the index and the worktree to build the result. Replay does the same merges in memory and writes the new commits directly, so a repository with no worktree is not a problem — until there is a conflict, which is the one thing it cannot resolve without files on disk."
```

```quiz
id: replay-print-fields
question: "A replay prints: update refs/heads/timer <a> <b>. What are <a> and <b>?"
options:
  - text: "<a> is the rebuilt commit the branch would move to, <b> is the value the branch must currently have"
    correct: true
  - "<a> is the old value and <b> is the new one"
  - "<a> is the commit being replayed and <b> is the base it was replayed onto"
  - "<a> is the new tip and <b> is the merge base of the range"
explain: "The format is new value then old value, which is the order git update-ref --stdin expects. The old value is not decoration: it is the condition the update is applied under."
```

```quiz
id: replay-contained
question: "You replay main..timer onto main, where timer is stacked on oven. Without --contained, what happens to oven?"
options:
  - text: "It is left pointing at the original commit, whose rebuilt copy is now inside timer's history"
    correct: true
  - "It is deleted, because its commit was rewritten"
  - "It moves with timer, because its commit is in the range"
  - "The replay refuses to run until oven is moved first"
explain: "Every commit in the range is rebuilt, but only the branch at the tip is proposed for update. The old oven commit is still there with a branch on it, and the duplicate is in timer's history — which is why --contained exists."
```

```quiz
id: replay-atomic
question: "An update-ref --stdin batch has a valid create line first and a stale update line second. What happens?"
options:
  - text: "Nothing is written; the stale old value fails the check and the whole transaction is rolled back"
    correct: true
  - "The branch is created and only the stale update is skipped"
  - "Both are applied, and the stale old value is only a warning"
  - "The create is applied and the command then waits for the ref to reach the expected value"
explain: "All the old values are checked before anything is written, so one bad line stops the batch. That is what makes it safe to generate these files on a server where other people are pushing."
```

```task
id: replay-read-the-proposal
title: Read the proposal without applying it
goal: |
  `~/lab/rewriting-history/proposal/` holds one bare repository, `yard.git`, with `main`, a stacked pair `oven` and `timer`, and a conflicting `gate` branch. There is no worktree anywhere.

  Work out what it would take to rebuild `timer` on top of `main`, and save that plan to a file called `proposal.txt` beside the repository.

  Do not move a single branch.
hints:
  - 'git replay --onto <base> <range> rebuilds the commits in the range.'
  - '--ref-action=print prints the ref updates rather than performing them.'
  - 'The output goes to stdout, so redirect it into the file.'
setup: |
  REPLAY_DIR=/home/learner/lab/rewriting-history/proposal
  @include shared/replay-start.sh
checks:
  - name: The proposal names the branch, and nothing has moved
    run: "cd /home/learner/lab/rewriting-history/proposal && cut -d' ' -f1,2 proposal.txt && git -C yard.git merge-base --is-ancestor main timer || echo 'timer is still where it was'"
    expect: |
      update refs/heads/timer
      timer is still where it was
  - name: The old value in the file is the branch as it stands
    run: "cd /home/learner/lab/rewriting-history/proposal && test \"$(cut -d' ' -f4 proposal.txt)\" = \"$(git -C yard.git rev-parse timer)\" && echo 'the old value matches the branch'"
    expect: |
      the old value matches the branch
  - name: The proposed commit was built on main
    run: "cd /home/learner/lab/rewriting-history/proposal && git -C yard.git log --format=%s $(cut -d' ' -f3 proposal.txt) -3"
    expect: |
      Time the deck oven
      Add the oven list
      Move the delivery run to half past six
solution: |
  cd /home/learner/lab/rewriting-history/proposal
  git -C yard.git replay --onto main --ref-action=print main..timer > proposal.txt
  cat proposal.txt
  git -C yard.git branch -v
```

```task
id: replay-move-the-whole-stack
title: Move both branches of a stack
goal: |
  `~/lab/rewriting-history/stack/` holds the same bare repository.

  Rebuild the `oven` and `timer` stack on top of `main` and move both branches there, in a single `git update-ref` transaction, without checking anything out.

  When you are done, both branches must be on `main` and nothing else may have moved.
hints:
  - 'A plain --onto proposes an update only for the branch at the tip of the range.'
  - '--contained proposes one for every branch pointing inside the range.'
  - 'git update-ref --stdin reads the printed lines as they are.'
setup: |
  REPLAY_DIR=/home/learner/lab/rewriting-history/stack
  @include shared/replay-start.sh
checks:
  - name: Both branches sit on main now
    run: cd /home/learner/lab/rewriting-history/stack && git -C yard.git merge-base --is-ancestor main oven && echo 'oven is on main' && git -C yard.git merge-base --is-ancestor main timer && echo 'timer is on main'
    expect: |
      oven is on main
      timer is on main
  - name: The stack kept its order and now follows main
    run: cd /home/learner/lab/rewriting-history/stack && git -C yard.git log --format=%s timer && git -C yard.git rev-list --count main..timer
    expect: |
      Time the deck oven
      Add the oven list
      Move the delivery run to half past six
      Start the yard book
      2
  - name: The authors survived and the server signed the rebuild
    run: "cd /home/learner/lab/rewriting-history/stack && git -C yard.git log --format='%an | %cn' -2 timer"
    expect: |
      Hillside Bakery | Yard Server
      Hillside Bakery | Yard Server
solution: |
  cd /home/learner/lab/rewriting-history/stack
  git -C yard.git replay --onto main --contained --ref-action=print main..timer > stack.txt
  cat stack.txt
  git -C yard.git update-ref --stdin < stack.txt
  git -C yard.git branch -v
```

```task
id: replay-refuse-the-stale-batch
title: Let a stale batch be refused
goal: |
  `~/lab/rewriting-history/stale/` holds the bare repository and a `proposal.txt` that was printed yesterday: it would move both `oven` and `timer` onto `main`. Since then somebody pushed another commit to `timer`, so the old value the file records for that branch is no longer true.

  Apply the file anyway. Save the complaint to `refused.txt` and the exit status to `status.txt`, and leave both branches alone.
hints:
  - 'Redirect only the error stream into refused.txt, with 2>.'
  - 'echo $? > status.txt records the status of the command that just ran, so run it on the same line.'
  - 'Do not fix the file first — the refusal is the point of the task.'
setup: |
  REPLAY_DIR=/home/learner/lab/rewriting-history/stale
  REPLAY_SHAPE=raced
  @include shared/replay-start.sh
checks:
  - name: The refusal names the branch that moved
    run: "cd /home/learner/lab/rewriting-history/stale && cut -d: -f1,2 refused.txt"
    expect: |
      fatal: cannot lock ref 'refs/heads/timer'
  - name: The status was recorded, and oven did not move either
    run: "cd /home/learner/lab/rewriting-history/stale && cat status.txt && git -C yard.git merge-base --is-ancestor main oven || echo 'oven stayed where it was'"
    expect: |
      128
      oven stayed where it was
  - name: The extra commit on timer is still the tip, and the complaint was one line
    run: cd /home/learner/lab/rewriting-history/stale && git -C yard.git log --format=%s -1 timer && git -C yard.git rev-list --count timer && wc -l < refused.txt
    expect: |
      Add the second deck
      4
      1
solution: |
  cd /home/learner/lab/rewriting-history/stale
  cat proposal.txt
  git -C yard.git update-ref --stdin < proposal.txt 2> refused.txt; echo $? > status.txt
  cat refused.txt
  git -C yard.git branch -v
```

```task
id: replay-report-the-conflict
title: Report a replay that cannot finish
goal: |
  `~/lab/rewriting-history/conflict/` holds the bare repository. The `gate` branch rewrites the same line of `yard.md` that `main` rewrote, so rebuilding it on `main` is a conflict.

  Try it anyway, with `--ref-action=print`. Put everything the command writes into `out.txt` — both streams — and its exit status into `status.txt`.

  This is what a server-side script has to cope with, so nothing may be left changed afterwards.
hints:
  - "Both streams into one file is > out.txt 2>&1."
  - 'echo $? > status.txt has to run on the same line as the replay.'
  - 'Replay without --ref-action=print would move refs when it succeeds, which is not what you want to test here.'
setup: |
  REPLAY_DIR=/home/learner/lab/rewriting-history/conflict
  @include shared/replay-start.sh
checks:
  - name: The status says it failed
    run: cd /home/learner/lab/rewriting-history/conflict && cat status.txt
    expect: |
      1
  - name: It wrote nothing at all, and gate is untouched
    run: "cd /home/learner/lab/rewriting-history/conflict && wc -c < out.txt && git -C yard.git merge-base --is-ancestor main gate || echo 'gate is untouched'"
    expect: |
      0
      gate is untouched
  - name: The branches are as they were, and both files were written
    run: cd /home/learner/lab/rewriting-history/conflict && git -C yard.git log --format=%s -1 gate && git -C yard.git rev-list --count gate && git -C yard.git log --format=%s -1 timer && ls out.txt status.txt
    expect: |
      Move the delivery run to seven
      2
      Time the deck oven
      out.txt
      status.txt
solution: |
  cd /home/learner/lab/rewriting-history/conflict
  git -C yard.git replay --onto main --ref-action=print main..gate > out.txt 2>&1; echo $? > status.txt
  cat status.txt
  wc -c < out.txt
  git -C yard.git log --oneline -1 gate
```
