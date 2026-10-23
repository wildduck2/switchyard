---
id: rebasing
title: Rebasing
summary: "A rebase does not join two histories, it replays commits one at a time onto a new base, so the commits that come out are new commits with new hashes. Replay a branch with git rebase, read the sequencer state git status reports when a replay stops, resolve and continue, drop a commit with --skip, undo the whole attempt with --abort, and carry an uncommitted edit through with --autostash."
minutes: 45
objectives:
  - "Say what git rebase does to a commit, and why the replayed commit is not the same commit"
  - "Replay a branch onto a newer main and read the rebase entries git reflog and ORIG_HEAD leave behind"
  - "Recognize the sequencer state in git status, including the interactive rebase in progress wording"
  - "Read the two sides of a conflict during a rebase, where stage 2 is the new base and stage 3 is your commit"
  - "Finish a stopped replay with git rebase --continue after git add"
  - "Drop the commit that stopped the replay with git rebase --skip"
  - "Return to the starting point with git rebase --abort"
  - "Carry an uncommitted edit through a replay with git rebase --autostash"
sources:
  - title: "Pro Git, 3.6 Rebasing"
    url: https://git-scm.com/book/en/v2/Git-Branching-Rebasing
  - title: "git-rebase"
    url: https://git-scm.com/docs/git-rebase
  - title: "git-rebase, Recovering From Upstream Rebase"
    url: https://git-scm.com/docs/git-rebase#_recovering_from_upstream_rebase
resources:
  - title: "git-reflog"
    url: https://git-scm.com/docs/git-reflog
    kind: reference
    note: "The rebase entries a replay writes, and the one thing that still points at the commits it replaced."
  - title: "git-status"
    url: https://git-scm.com/docs/git-status
    kind: reference
    note: "The sequencer section: last command done, next command to do, and the three ways out."
---

## Replay, not join

A merge takes two tips and makes one commit with two parents. The commits on both sides are left exactly as they were. A rebase does the opposite: it takes the commits that are only on one branch, and makes each of them again on top of a different base. The change each commit carries is reused, the parent is new, and so the commit is new — a different hash, a different object, with the old one left behind in the graph until it is garbage collected.

The point of the exercise is shape. A merge records that two lines of work met; a rebase pretends they never diverged, so the history reads as one straight line. Build a repository with both kinds of branch to replay: one whose commits touch files main has not touched, and one that fights with main over a line.

```console runnable
$ mkdir -p ~/lab/branches-and-merging/rebase

$ cd ~/lab/branches-and-merging/rebase

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Post the rota'

$ git switch -c oven-timer
Switched to a new branch 'oven-timer'

$ printf 'Timer runs from the wall socket.\n' > timer.md

$ git add timer.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Describe the timer'

$ printf 'Deck oven: 40 minutes\nTimer: 90 seconds a side\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Time the deck oven'

$ git switch main
Switched to branch 'main'

$ git switch -c late-rota
Switched to a new branch 'late-rota'

$ printf 'Monday: Night Baker\nTuesday: Day Baker\n' > rota.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Give Monday to the night shift'

$ git switch -c night-plan
Switched to a new branch 'night-plan'

$ printf 'Night crew uses the side door.\n' > notes.md

$ git add notes.md

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q -m 'Note the side door'

$ git switch main
Switched to branch 'main'

$ printf 'Monday: Day Baker and trainee\nTuesday: Day Baker\n' > rota.md

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q -a -m 'Put a trainee on Monday'

$ git log --oneline --graph --all
* 335171d Put a trainee on Monday
| * 37667e9 Note the side door
| * f155173 Give Monday to the night shift
|/  
| * 3722b3d Time the deck oven
| * 8630ba9 Describe the timer
|/  
* 6e1449d Post the rota
* f49d96f Start the yard book

$ git branch -v
  late-rota  f155173 Give Monday to the night shift
* main       335171d Put a trainee on Monday
  night-plan 37667e9 Note the side door
  oven-timer 3722b3d Time the deck oven
```

Three branches sit on `Post the rota`, and `main` has moved on by one commit. `oven-timer` adds two files of its own. `late-rota` rewrites the Monday line, which is the same line main's newest commit rewrites. `night-plan` is `late-rota` plus one more commit that touches nothing contested.

## A clean replay

Before replaying anything, ask what is on each side. The two-dot ranges answer it: what is on the branch and not on main, and what is on main and not on the branch.

```console runnable
$ git switch oven-timer
Switched to branch 'oven-timer'

$ git merge-base main oven-timer
6e1449db7696e023f5d1afb11fa18bf0c719881e

$ git log --oneline main..oven-timer
3722b3d Time the deck oven
8630ba9 Describe the timer

$ git log --oneline oven-timer..main
335171d Put a trainee on Monday

$ git rebase main
Successfully rebased and updated refs/heads/oven-timer.

$ git log --oneline --graph
* 8065ee4 Time the deck oven
* 9b18574 Describe the timer
* 335171d Put a trainee on Monday
* 6e1449d Post the rota
* f49d96f Start the yard book

$ git rev-parse --short ORIG_HEAD
3722b3d

$ git log --format='%h %ad %cd %s' --date=short -2
8065ee4 2026-09-23 2026-10-19 Time the deck oven
9b18574 2026-09-22 2026-10-19 Describe the timer

$ git diff --stat ORIG_HEAD HEAD
 rota.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git diff --stat main~1 main
 rota.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git log --oneline ORIG_HEAD
3722b3d Time the deck oven
8630ba9 Describe the timer
6e1449d Post the rota
f49d96f Start the yard book

$ git reflog -5
8065ee4 HEAD@{0}: rebase (finish): returning to refs/heads/oven-timer
8065ee4 HEAD@{1}: rebase (pick): Time the deck oven
9b18574 HEAD@{2}: rebase (pick): Describe the timer
335171d HEAD@{3}: rebase (start): checkout main
3722b3d HEAD@{4}: checkout: moving from main to oven-timer
```

Read that from the top.

`git merge-base main oven-timer` prints the commit the two share, which is where the branch starts. The first range lists the two commits that have to be replayed, newest first. The second range lists the one commit on main that the branch has not got — the reason for rebasing at all.

`git rebase main` says only that it succeeded. While it runs it prints a progress line per commit, each one overwriting the last, so a terminal shows nothing of it afterwards. The branch now sits on top of main and the graph is a straight line.

The hashes are the point. `Describe the timer` and `Time the deck oven` are still there by subject, but both have new hashes, because both have a new parent. `git rev-parse --short ORIG_HEAD` prints where the branch was before the rebase started: `ORIG_HEAD` is written by any command that moves the branch wholesale, and `git log --oneline ORIG_HEAD` walks the commits as they were, with their old hashes and their old base.

The dates say what was kept and what was not. The author date of each replayed commit is the date it was first written; the committer date is the moment of the replay. The transcript shows the day this one ran — a replay done today prints today. Author identity and author date travel with the change; committer identity and committer date belong to whoever last made the object, and a rebase makes a new object.

The last proof is the diff. `git diff --stat ORIG_HEAD HEAD` compares the branch before the rebase with the branch after it, and the only difference is `rota.md` — exactly the one file main's extra commit changed. Nothing the branch carried was altered; it was only moved.

The reflog is the record of how it happened: a `rebase (start): checkout main` entry that moved `HEAD` to the new base, one `rebase (pick)` entry per commit replayed, and a `rebase (finish)` entry that pointed the branch at the result.

## Nothing to replay

A rebase of a branch that is already on top of its base has nothing to do, and says so without touching anything.

```console runnable
$ git rebase main
Current branch oven-timer is up to date.

$ git rev-parse --short HEAD
8065ee4
```

This is the test for whether a branch has fallen behind: if `git rebase main` prints that line, every commit on main is already underneath the branch.

## A replay that stops

The other two branches contest a line with main. Replaying them cannot be automatic.

```console runnable
$ git switch late-rota
Switched to branch 'late-rota'

$ git rebase main
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
error: could not apply f155173... Give Monday to the night shift
hint: Resolve all conflicts manually, mark them as resolved with
hint: "git add/rm <conflicted_files>", then run "git rebase --continue".
hint: You can instead skip this commit: run "git rebase --skip".
hint: To abort and get back to the state before "git rebase", run "git rebase --abort".
hint: Disable this message with "git config set advice.mergeConflict false"
Could not apply f155173... # Give Monday to the night shift

$ git status
interactive rebase in progress; onto 335171d
Last command done (1 command done):
   pick f155173 # Give Monday to the night shift
No commands remaining.
You are currently rebasing branch 'late-rota' on '335171d'.
  (fix conflicts and then run "git rebase --continue")
  (use "git rebase --skip" to skip this patch)
  (use "git rebase --abort" to check out the original branch)

Unmerged paths:
  (use "git restore --staged <file>..." to unstage)
  (use "git add <file>..." to mark resolution)
	both modified:   rota.md

no changes added to commit (use "git add" and/or "git commit -a")

$ git diff --name-only --diff-filter=U
rota.md

$ git ls-files -u
100644 7b34ed3a40cf1f60259011e31e6cf7aabce4576c 1	rota.md
100644 2f76f4c2eba75189b39b55e7e7e150a7b7a01b9d 2	rota.md
100644 733dcf34728358a0a919ebddac7c0f77d0625223 3	rota.md

$ git show :1:rota.md
Monday: Day Baker
Tuesday: Day Baker

$ git show :2:rota.md
Monday: Day Baker and trainee
Tuesday: Day Baker

$ git show :3:rota.md
Monday: Night Baker
Tuesday: Day Baker

$ cat rota.md
<<<<<<< HEAD
Monday: Day Baker and trainee
=======
Monday: Night Baker
>>>>>>> f155173 (Give Monday to the night shift)
Tuesday: Day Baker
```

The output names the commit it could not apply, by hash and subject, and lists the three ways out. The exit status is non-zero, and the repository is now in the middle of a replay.

`git status` describes that middle. The first line, `interactive rebase in progress`, is a surprise on a rebase nobody asked to be interactive: every modern rebase is driven by the same sequencer that the interactive one uses, so the status wording and the files behind it are shared. `onto 335171d` is the new base. `Last command done` is the step that stopped, and the step is spelled as a `pick` instruction with a hash and a subject. `You are currently rebasing branch late-rota on 335171d` names the branch being replayed, and the three parenthesised hints are `--continue`, `--skip` and `--abort`.

Below that is an ordinary conflicted index: one unmerged path, `both modified`.

The stages are the same three stages as any conflict, but which side is which is inverted from what a merge trains you to expect. During a rebase the commit being replayed is the one arriving, so:

- stage 1, the base, is the commit the branch started from
- stage 2, `ours`, is the **new base** — main's version
- stage 3, `theirs`, is **your own commit**, the one being replayed

The markers follow the stages, so `HEAD` labels main's line and the bottom marker is labelled with the hash and subject of your own commit. On a long rebase this is the easiest way to lose an hour: the side labelled `ours` belongs to the branch you are rebasing onto.

## Back to where you were

A stopped rebase is not a commitment. `git rebase --abort` undoes every step already replayed, puts the branch back where it was, and checks it out again.

```console runnable
$ git rebase --abort

$ git status --short

$ git log --oneline -1
f155173 Give Monday to the night shift

$ cat rota.md
Monday: Night Baker
Tuesday: Day Baker

$ git rev-parse --short HEAD
f155173
```

It prints nothing. The tree is clean, the branch is back at `f155173`, and `rota.md` holds the branch's own version again. There is no partial result to clean up: the replayed commits that were already made are abandoned, and the branch pointer never moved from the learner's point of view.

## Finish the replay

Doing it properly means resolving the file, staging it, and telling the sequencer to carry on.

```console runnable
$ git rebase main
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
error: could not apply f155173... Give Monday to the night shift
hint: Resolve all conflicts manually, mark them as resolved with
hint: "git add/rm <conflicted_files>", then run "git rebase --continue".
hint: You can instead skip this commit: run "git rebase --skip".
hint: To abort and get back to the state before "git rebase", run "git rebase --abort".
hint: Disable this message with "git config set advice.mergeConflict false"
Could not apply f155173... # Give Monday to the night shift

$ printf 'Monday: Night Baker and trainee\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ git status --short
M  rota.md

$ GIT_EDITOR=true git rebase --continue
[detached HEAD 39cab2d] Give Monday to the night shift
 1 file changed, 1 insertion(+), 1 deletion(-)
Successfully rebased and updated refs/heads/late-rota.

$ git log --oneline --graph
* 39cab2d Give Monday to the night shift
* 335171d Put a trainee on Monday
* 6e1449d Post the rota
* f49d96f Start the yard book

$ cat rota.md
Monday: Night Baker and trainee
Tuesday: Day Baker

$ git reflog -4
39cab2d HEAD@{0}: rebase (finish): returning to refs/heads/late-rota
39cab2d HEAD@{1}: rebase (continue): Give Monday to the night shift
335171d HEAD@{2}: rebase (start): checkout main
f155173 HEAD@{3}: rebase (abort): returning to refs/heads/late-rota

$ git branch -v
* late-rota  39cab2d Give Monday to the night shift
  main       335171d Put a trainee on Monday
  night-plan 37667e9 Note the side door
  oven-timer 8065ee4 Time the deck oven
```

`git add` is what marks the path resolved, exactly as in a merge, and `git status --short` shows `M` in the staged column with nothing in the worktree column.

`git rebase --continue` makes the commit and then goes on to the next step, if there is one. It wants to edit the commit message first, because the message of a replayed commit can be adjusted; `GIT_EDITOR=true` answers that prompt by accepting the message unchanged, which is what a transcript needs and what a script wants. In a terminal, the editor opens, and saving and quitting carries on.

The commit it reports is made on a detached `HEAD` — during a replay the branch ref is not moved, the new commits are built on a detached head, and only the final `rebase (finish)` step points the branch at the result. That is why the output reads `[detached HEAD 39cab2d]` and not `[late-rota 39cab2d]`.

The result is a straight line, the resolved file is the committed file, and `git branch -v` shows both replayed branches sitting on main's commit with their new hashes.

## Drop a commit instead

Sometimes the commit that stopped the replay is not wanted any more. `night-plan` carries the same contested commit plus one harmless one.

```console runnable
$ git switch night-plan
Switched to branch 'night-plan'

$ git log --oneline -3
37667e9 Note the side door
f155173 Give Monday to the night shift
6e1449d Post the rota

$ git rebase main
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
error: could not apply f155173... Give Monday to the night shift
hint: Resolve all conflicts manually, mark them as resolved with
hint: "git add/rm <conflicted_files>", then run "git rebase --continue".
hint: You can instead skip this commit: run "git rebase --skip".
hint: To abort and get back to the state before "git rebase", run "git rebase --abort".
hint: Disable this message with "git config set advice.mergeConflict false"
Could not apply f155173... # Give Monday to the night shift

$ git status
interactive rebase in progress; onto 335171d
Last command done (1 command done):
   pick f155173 # Give Monday to the night shift
Next command to do (1 remaining command):
   pick 37667e9 # Note the side door
  (use "git rebase --edit-todo" to view and edit)
You are currently rebasing branch 'night-plan' on '335171d'.
  (fix conflicts and then run "git rebase --continue")
  (use "git rebase --skip" to skip this patch)
  (use "git rebase --abort" to check out the original branch)

Unmerged paths:
  (use "git restore --staged <file>..." to unstage)
  (use "git add <file>..." to mark resolution)
	both modified:   rota.md

no changes added to commit (use "git add" and/or "git commit -a")

$ ls .git/rebase-merge
author-script
done
drop_redundant_commits
end
git-rebase-todo
git-rebase-todo.backup
head-name
interactive
message
msgnum
no-reschedule-failed-exec
onto
orig-head
patch
stopped-sha

$ cat .git/rebase-merge/done
pick f1551731a3eda17ea5536f7585a43b174c70c8d6 # Give Monday to the night shift

$ cat .git/rebase-merge/git-rebase-todo
pick 37667e959d74422300b4dbf47802938ff3821ddb # Note the side door

$ git rebase --skip
Successfully rebased and updated refs/heads/night-plan.

$ git log --oneline
fc52331 Note the side door
335171d Put a trainee on Monday
6e1449d Post the rota
f49d96f Start the yard book

$ ls
notes.md
rota.md
yard.md

$ cat rota.md
Monday: Day Baker and trainee
Tuesday: Day Baker

$ git status --short
```

The status here shows both halves of the sequencer: the command that stopped, and `Next command to do` with the one still to be replayed. The hint names `git rebase --edit-todo`, which is the interactive rebase's door and belongs to [[rewriting-history]].

Those lists are plain files. `.git/rebase-merge/` is the sequencer's state directory: `done` holds the instructions already carried out, `git-rebase-todo` the ones remaining, `onto` the new base, `orig-head` where the branch was, and `stopped-sha` the commit that failed. The status output is a reading of these files.

`git rebase --skip` throws away the commit that stopped and carries on with the rest. The replay finishes, the branch has one commit on top of main instead of two, `notes.md` is there, and `rota.md` is main's version — the night-shift change is gone from this branch, because the commit that made it was dropped. A skip is not a resolution; it is a deletion of one commit from the branch being replayed.

## A dirty tree, and --autostash

A rebase moves the working tree from one commit to another, so it refuses to start on top of changes that are not committed.

```console runnable
$ git switch -c sweep-notes main~1
Switched to a new branch 'sweep-notes'

$ printf 'Sweep the yard at four.\n' > sweep.md

$ git add sweep.md

$ GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' git commit -q -m 'Add the sweep note'

$ printf 'Deliveries leave at six.\n' >> yard.md

$ git status --short
 M yard.md

$ git rebase main
error: cannot rebase: You have unstaged changes.
error: Please commit or stash them.

$ git rebase --autostash main
Created autostash: b6cf27c
Applied autostash.
Successfully rebased and updated refs/heads/sweep-notes.

$ git status --short
 M yard.md

$ git stash list

$ git log --oneline -3
0686dfe Add the sweep note
335171d Put a trainee on Monday
6e1449d Post the rota

$ git branch -v
  late-rota   39cab2d Give Monday to the night shift
  main        335171d Put a trainee on Monday
  night-plan  fc52331 Note the side door
  oven-timer  8065ee4 Time the deck oven
* sweep-notes 0686dfe Add the sweep note
```

The refusal is the two-line `error:` pair, and nothing happened: no sequencer state, no moved branch. The two honest answers are to commit the edit or to stash it.

`--autostash` is the third: it stashes the edit, does the replay, and applies the stash again afterwards. The output names the stash it made, says it applied it, and then reports the rebase. Afterwards `yard.md` is modified again, and `git stash list` is empty — the autostash is not left on the stash list once it has been applied. If applying it conflicts, the stash stays and `git stash pop` is yours to run.

`rebase.autoStash` sets this as the default for every rebase in a repository, or globally.

## What to replay, and what not to

Rebasing replaces commits. Anyone who already has the old ones — because they fetched the branch — now has a branch whose commits differ from yours, and the next thing they do is reconcile two copies of the same work. The rule that follows from the mechanics: **replay commits nobody else has**. A private feature branch is the ideal case. A branch other people have pulled is not, and the fix for having done it anyway lives in [[remotes-and-collaboration]].

Three more things worth knowing before the deeper lessons:

- `git rebase main oven-timer` checks out `oven-timer` first and then replays, so the branch argument saves a `git switch`
- `git rebase -i` opens the todo list in an editor so instructions can be reordered, squashed, dropped or edited — the subject of [[rewriting-history]]
- a rebase does not touch the commits it replaced; they are still in the repository, reachable through the reflog, which is how a bad rebase is undone in [[undo-and-recovery]]

```quiz
id: rebasing-what-it-makes
question: "A branch of two commits is rebased onto main and the rebase succeeds. What is on the branch now?"
options:
  - text: "Two new commits with the same changes and messages, new parents and new hashes"
    correct: true
  - "The same two commits, moved to a new parent"
  - "One commit squashing both changes onto main"
  - "A merge commit joining the branch and main"
explain: "A commit records its parent, so a commit with a new parent is a new object with a new hash. The originals are still in the repository, reachable through the reflog, but the branch no longer points at them."
```

```quiz
id: rebasing-stage-sides
question: "A rebase of your branch onto main stops with a conflict. What does git show :2:rota.md print?"
options:
  - text: "Main's version: during a replay, ours is the branch being rebased onto"
    correct: true
  - "Your commit's version, because it is the branch you are on"
  - "The version both sides started from"
  - "The working-tree file with its conflict markers"
explain: "The sequencer applies your commit on top of the new base, so the new base is the side already in place and your commit is the side arriving. Stage 2 is main, stage 3 is your commit, and the HEAD marker labels main's lines."
```

```quiz
id: rebasing-skip-meaning
question: "What does git rebase --skip do to the commit that stopped the replay?"
options:
  - text: "Drops it: the replay continues with the next commit and the dropped one is not on the branch"
    correct: true
  - "Keeps it as it was, with the conflict markers committed"
  - "Postpones it to the end of the replay"
  - "Resolves it by taking the new base's version and committing that"
explain: "A skip removes one commit from the branch being replayed. It is the right answer when the change is already in the new base or no longer wanted, and the wrong one whenever the change still matters."
```

```quiz
id: rebasing-dates
question: "Which of these does a replayed commit keep from the original?"
options:
  - text: "The author name and the author date"
    correct: true
  - "The committer date, since the change is unchanged"
  - "The hash, as long as there was no conflict"
  - "The parent, which is what makes the replay fast"
explain: "Author fields describe who wrote the change and when; committer fields describe who produced this object and when. A rebase produces new objects, so the committer date is the time of the replay."
```

```task
id: rebasing-replay-a-branch
title: Replay a branch onto a newer main
goal: |
  The button below creates `~/lab/branches-and-merging/replay/`: `main` has a commit the branch has not got, and `oven-timer` has two commits of its own that touch nothing main touched.

  Replay `oven-timer` onto `main`, then record what happened in `replay.txt`, one value per line:

  - the short hash the branch was at before the replay, read from the reference Git writes for exactly this
  - how many commits are on the branch and not on main
  - how many commits are on main and not on the branch
setup: |
  REBASE_DIR=/home/learner/lab/branches-and-merging/replay
  @include shared/rebase-start.sh
hints:
  - 'git switch oven-timer, then git rebase main.'
  - 'ORIG_HEAD is where the branch was before the rebase; git rev-parse --short prints it.'
  - 'git rev-list --count main..oven-timer counts one direction, and swapping the two names counts the other.'
checks:
  - name: replay.txt holds the old tip and the two counts
    run: cd /home/learner/lab/branches-and-merging/replay && cat replay.txt
    expect: |
      3722b3d
      2
      0
  - name: The branch now sits on top of main
    run: cd /home/learner/lab/branches-and-merging/replay && ls -1 replay.txt && git rev-parse --short oven-timer~2 && git rev-list --count oven-timer
    expect: |
      replay.txt
      335171d
      5
  - name: The two replayed commits are new commits
    run: cd /home/learner/lab/branches-and-merging/replay && ls -1 replay.txt && git log --format='%s' main..oven-timer && git rev-list main..oven-timer | grep -c 3722b3d8a86c658a1c6a73d9b8bce3b4d2dc57e0
    expect: |
      replay.txt
      Time the deck oven
      Describe the timer
      0
solution: |
  cd /home/learner/lab/branches-and-merging/replay
  git switch oven-timer
  git log --oneline main..oven-timer
  git rebase main
  git log --oneline --graph
  git rev-parse --short ORIG_HEAD > replay.txt
  git rev-list --count main..oven-timer >> replay.txt
  git rev-list --count oven-timer..main >> replay.txt
  cat replay.txt
```

```task
id: rebasing-resolve-and-continue
title: Resolve a stopped replay and finish it
goal: |
  In `~/lab/branches-and-merging/continue/`, replay `late-rota` onto `main`. It will stop: both the commit being replayed and main's newest commit rewrite the Monday line of `rota.md`.

  Resolve it so that `rota.md` reads exactly these two lines:

  - `Monday: Night Baker and trainee`
  - `Tuesday: Day Baker`

  Then finish the replay, keeping the commit message as it is, and leave the repository on `late-rota` with nothing in progress.
setup: |
  REBASE_DIR=/home/learner/lab/branches-and-merging/continue
  @include shared/rebase-start.sh
hints:
  - 'Write the whole file with printf, or edit the markers out in the editor.'
  - 'git add marks the path resolved; git rebase --continue then makes the commit.'
  - 'git rebase --continue opens an editor on the message, and saving it unchanged is enough.'
checks:
  - name: The resolved file holds both changes
    run: cd /home/learner/lab/branches-and-merging/continue && cat rota.md
    expect: |
      Monday: Night Baker and trainee
      Tuesday: Day Baker
  - name: The branch has one replayed commit on top of main
    run: cd /home/learner/lab/branches-and-merging/continue && git log --format='%s' main..late-rota && git rev-list --count --merges late-rota && git rev-parse --short late-rota~1
    expect: |
      Give Monday to the night shift
      0
      335171d
  - name: Nothing is in progress and the branch is checked out
    run: cd /home/learner/lab/branches-and-merging/continue && (test -d .git/rebase-merge && echo in-progress || echo none) && git branch --show-current && git status --short --untracked-files=no
    expect: |
      none
      late-rota
solution: |
  cd /home/learner/lab/branches-and-merging/continue
  git switch late-rota
  git rebase main
  git status
  printf 'Monday: Night Baker and trainee\nTuesday: Day Baker\n' > rota.md
  git add rota.md
  GIT_EDITOR=true git rebase --continue
  git log --oneline --graph
```

```task
id: rebasing-skip-a-commit
title: Drop the commit that stops the replay
goal: |
  In `~/lab/branches-and-merging/skip/`, `night-plan` has two commits: the first fights with main over the Monday line, and the second only adds `notes.md`.

  The night-shift change is no longer wanted on this branch. Replay `night-plan` onto `main`, dropping the commit that stops the replay and keeping the other one.

  Then write `skipped.txt` holding the subject line of every commit that is on the branch and not on main, newest first.
setup: |
  REBASE_DIR=/home/learner/lab/branches-and-merging/skip
  @include shared/rebase-start.sh
hints:
  - 'git rebase --skip drops the commit that stopped and carries on.'
  - 'git log --format=%s main..night-plan prints subjects with nothing else.'
checks:
  - name: skipped.txt names the one commit that was replayed
    run: cd /home/learner/lab/branches-and-merging/skip && cat skipped.txt
    expect: |
      Note the side door
  - name: The contested commit is gone and main's line survived
    run: cd /home/learner/lab/branches-and-merging/skip && ls -1 skipped.txt && git rev-list --count main..night-plan && cat rota.md
    expect: |
      skipped.txt
      1
      Monday: Day Baker and trainee
      Tuesday: Day Baker
  - name: The replay finished and the second commit's file is there
    run: cd /home/learner/lab/branches-and-merging/skip && ls -1 notes.md skipped.txt && (test -d .git/rebase-merge && echo in-progress || echo none) && git status --short --untracked-files=no
    expect: |
      notes.md
      skipped.txt
      none
solution: |
  cd /home/learner/lab/branches-and-merging/skip
  git switch night-plan
  git rebase main
  git status
  git rebase --skip
  git log --oneline
  git log --format='%s' main..night-plan > skipped.txt
  cat skipped.txt
```

```task
id: rebasing-abort-and-autostash
title: Abandon one replay, carry an edit through another
goal: |
  Two experiments in `~/lab/branches-and-merging/recover/`.

  First, start the replay of `late-rota` onto `main`, let it stop on the conflict, and abandon the whole attempt so the branch is exactly where it was.

  Then add the line `Deliveries leave at six.` to the end of `yard.md`, leave it uncommitted, and replay `oven-timer` onto `main` so that the edit is still there, still uncommitted, when the replay is over. Do not commit it and do not stash it by hand.

  Write `recover.txt` with two lines: the short hash `late-rota` is at after the abort, and the short hash of the commit two steps below the tip of `oven-timer` once it has been replayed.
setup: |
  REBASE_DIR=/home/learner/lab/branches-and-merging/recover
  @include shared/rebase-start.sh
hints:
  - 'git rebase --abort puts the branch back and checks it out again.'
  - 'A rebase refuses to start on an unstaged change; --autostash is the option that handles it.'
  - 'git rev-parse --short oven-timer~2 reads the commit two steps below the tip.'
checks:
  - name: recover.txt holds the two hashes
    run: cd /home/learner/lab/branches-and-merging/recover && cat recover.txt
    expect: |
      f155173
      335171d
  - name: late-rota was left exactly where it was, and the abort is in the reflog
    run: cd /home/learner/lab/branches-and-merging/recover && ls -1 recover.txt && git rev-parse late-rota && git reflog | grep -c 'rebase (abort)'
    expect: |
      recover.txt
      f1551731a3eda17ea5536f7585a43b174c70c8d6
      1
  - name: The edit came through the replay and is still uncommitted
    run: cd /home/learner/lab/branches-and-merging/recover && ls -1 recover.txt && git status --short --untracked-files=no && git stash list && tail -n 1 yard.md && git rev-list --count main..oven-timer
    expect: |
      recover.txt
       M yard.md
      Deliveries leave at six.
      2
solution: |
  cd /home/learner/lab/branches-and-merging/recover
  git switch late-rota
  git rebase main
  git rebase --abort
  git rev-parse --short late-rota > recover.txt
  printf 'Deliveries leave at six.\n' >> yard.md
  git switch oven-timer
  git rebase --autostash main
  git rev-parse --short oven-timer~2 >> recover.txt
  git status --short
  cat recover.txt
```
