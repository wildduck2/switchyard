---
id: undoing-published-changes
title: Undoing published changes
summary: "Once a commit is on a shared branch and somebody has pulled it, rewriting it is no longer your decision to make. git revert undoes a change by adding a commit that is its opposite, which keeps every id anybody else is holding. This lesson reverts one commit, three commits as one, a conflicting commit and a merge, and publishes every repair."
minutes: 55
objectives:
  - "Explain why a published commit is undone by adding a commit rather than by rewriting"
  - "Revert a single commit with git revert --no-edit and read the message it writes"
  - "Collapse several reverts into one commit with --no-commit"
  - "Resolve a conflicting revert and finish it with git revert --continue, or drop it with --abort"
  - "Revert a merge commit with -m, and say what the mainline number means"
  - "Say what a revert leaves behind in history, and when that is not good enough"
sources:
  - title: "git-revert"
    url: https://git-scm.com/docs/git-revert
  - title: "How to revert a faulty merge"
    url: https://git-scm.com/docs/howto/revert-a-faulty-merge
  - title: "git-cherry-pick, the shared options"
    url: https://git-scm.com/docs/git-cherry-pick
resources:
  - title: "Git Basics - Undoing Things"
    url: https://git-scm.com/book/en/v2/Git-Basics-Undoing-Things
    kind: reference
    note: "The book's survey of the undo commands, with revert in its place among them."
---

## You cannot take back what other people have

Every repair in the previous lessons worked because the work was still yours alone. A reset, an amendment and a rebase all change which commits a branch points at, and that is safe exactly as long as nobody else has those commits.

The moment a commit has been pushed and pulled, it is in other people's repositories, in their reflogs, in their branches and possibly in their own work on top. Moving your branch away from it does not remove it from theirs; it only guarantees an argument the next time anybody pushes.

The published answer is the opposite: leave history alone and add to it. `git revert` builds a commit whose change is the reverse of a commit you name, and the result is an ordinary fast-forward for everyone else.

The setup below is a shared bare repository with two clones: `day`, where the work happens, and `night`, the colleague who has already pulled.

```console runnable
$ mkdir -p ~/lab/undo-and-recovery/published

$ cd ~/lab/undo-and-recovery/published

$ git init -q --bare -b main yard.git

$ git clone -q yard.git day
warning: You appear to have cloned an empty repository.

$ cd day

$ git config set --local user.name "Day Baker"

$ git config set --local user.email day@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Deck oven: 40 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the oven list'

$ printf 'Gate code: 4821\n' > gate.md

$ git add gate.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Write the gate code in the book'

$ printf 'Deck oven: 40 minutes\nSecond deck: 50 minutes\n' > oven.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -a -m 'Add the second deck'

$ git push -q -u origin main

$ cd ..

$ git clone -q yard.git night

$ cd night

$ git config set --local user.name "Night Baker"

$ git config set --local user.email night@example.com

$ git log --oneline
941e5cb Add the second deck
96a2101 Write the gate code in the book
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ ls
gate.md
oven.md
yard.md

$ cd ../day
```

Four commits, pushed, and `night` has all four, including the third one — `Write the gate code in the book` — which should never have been committed.

## One commit that undoes another

```console runnable
$ git log --oneline
941e5cb Add the second deck
96a2101 Write the gate code in the book
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git revert --no-edit 96a2101
[main b0d8da1] Revert "Write the gate code in the book"
 Date: Thu Sep 24 07:00:00 2026 +0000
 1 file changed, 1 deletion(-)
 delete mode 100644 gate.md

$ git log --oneline
b0d8da1 Revert "Write the gate code in the book"
941e5cb Add the second deck
96a2101 Write the gate code in the book
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ ls
oven.md
yard.md

$ git show --stat --oneline HEAD
b0d8da1 Revert "Write the gate code in the book"
 gate.md | 1 -
 1 file changed, 1 deletion(-)

$ git log -1 --format=%B
Revert "Write the gate code in the book"

This reverts commit 96a2101c888ada0c534206fa1787c76f871fd5f6.
```

`git revert 96a2101` names the commit to undo. `--no-edit` accepts the message Git proposes instead of opening an editor; without it you get an editor with the same message in it, ready to be improved.

The output is a commit summary, exactly like `git commit` prints: the branch, the new id, the date, and the diffstat — `1 file changed, 1 deletion(-)` and `delete mode 100644 gate.md`. The commit's change is the reverse of the one it names, so where the original created a file, the revert deletes it.

`git log --oneline` makes the shape clear. Five commits, not three: the original is still there, and the undo sits on top of it. `ls` confirms that the worktree no longer has `gate.md`.

The message Git writes is worth reading in full. The subject is the original subject wrapped in a `Revert` prefix, and the body is one sentence naming the original commit by its full id. That sentence is how anybody reading the log later finds out which commit this undoes — and it is also what `git log --grep` searches when somebody asks whether a change was ever backed out.

## Publishing the undo

```console runnable
$ git push origin main
To /home/learner/lab/undo-and-recovery/published/yard.git
   941e5cb..b0d8da1  main -> main

$ cd ../night

$ git pull --ff-only
From /home/learner/lab/undo-and-recovery/published/yard
   941e5cb..b0d8da1  main       -> origin/main
Updating 941e5cb..b0d8da1
Fast-forward
 gate.md | 1 -
 1 file changed, 1 deletion(-)
 delete mode 100644 gate.md

$ git log --oneline
b0d8da1 Revert "Write the gate code in the book"
941e5cb Add the second deck
96a2101 Write the gate code in the book
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ ls
oven.md
yard.md

$ cd ../day
```

The push is an ordinary fast-forward: `941e5cb..b0d8da1 main -> main`, with no lease, no force and nothing to argue about, because the commits everyone already has are untouched and one new commit sits on top of them.

In the colleague's clone, `git pull --ff-only` is equally ordinary. It reports the fast-forward and the file that went away. Nobody had to reset anything, nobody lost work in progress, and nobody had to be told that history had moved.

That is the whole case for revert. A rewrite would have produced the same files and a different id for every commit after the one that changed, and everybody else would have had to deal with it.

## What a revert does not do

```console runnable
$ git log --oneline --all
b0d8da1 Revert "Write the gate code in the book"
941e5cb Add the second deck
96a2101 Write the gate code in the book
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ git show --stat --oneline 96a2101
96a2101 Write the gate code in the book
 gate.md | 1 +
 1 file changed, 1 insertion(+)

$ git show 96a2101:gate.md
Gate code: 4821

$ git log --oneline -- gate.md
b0d8da1 Revert "Write the gate code in the book"
96a2101 Write the gate code in the book
```

The reverted commit is still in history, and everything in it is still readable. `git show 96a2101:gate.md` prints the gate code, in a repository everybody has cloned.

For an ordinary mistake that is fine, and it is even useful: the log tells the story of what was tried and what was undone. For a password, a key or a customer's data it is not fine at all, and no revert will make it fine. Removing content from history means rewriting every commit that contains it and forcing that rewrite on everybody who has a clone, which is [[migration-and-history-repair]] and a conversation with your team, not a one-line fix. Treat a committed secret as leaked and rotate it first.

`git log --oneline -- gate.md` is the other half of the picture: the file's history has two commits, the one that added it and the one that took it away. A path's log does not stop at the present.

## Several commits, one undo

Reverting is not limited to one commit at a time. Three commits introduced a loyalty card scheme that is now cancelled.

```console runnable
$ printf 'Loyalty cards: stamp per loaf\n' > cards.md

$ git add cards.md

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q -m 'Start the loyalty card scheme'

$ printf 'Loyalty cards: stamp per loaf\nTenth loaf free\n' > cards.md

$ GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' git commit -q -a -m 'Add the card reward'

$ printf 'The yard opens at five.\nAsk about loyalty cards.\n' > yard.md

$ GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' git commit -q -a -m 'Mention cards in the yard book'

$ git push -q origin main

$ git log --oneline -4
073da85 Mention cards in the yard book
5deda95 Add the card reward
0234b74 Start the loyalty card scheme
b0d8da1 Revert "Write the gate code in the book"
```

Three commits, pushed, and the whole idea has to go. Reverting each one separately would work and would produce three commits that each say `Revert` and mean nothing on their own.

```console runnable
$ GIT_AUTHOR_DATE='2026-09-28T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-28T07:00:00+00:00' git revert --no-commit HEAD~3..HEAD

$ git status --short
D  cards.md
M  yard.md

$ git status
On branch main
Your branch is up to date with 'origin/main'.

You are currently reverting commit 0234b74.
  (all conflicts fixed: run "git revert --continue")
  (use "git revert --skip" to skip this patch)
  (use "git revert --abort" to cancel the revert operation)

Changes to be committed:
  (use "git restore --staged <file>..." to unstage)
	deleted:    cards.md
	modified:   yard.md


$ GIT_AUTHOR_DATE='2026-09-28T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-28T07:00:00+00:00' git commit -q -m 'Drop the loyalty card scheme'

$ git log --oneline -2
21c9e55 Drop the loyalty card scheme
073da85 Mention cards in the yard book

$ ls
oven.md
yard.md

$ cat yard.md
The yard opens at five.

$ git status --short
```

`git revert --no-commit HEAD~3..HEAD` reverts a range. Two things are worth reading carefully. The range excludes its left end, so `HEAD~3..HEAD` means the three commits after `HEAD~3`, which are exactly the three to undo. And Git applies them newest first, which is the only order that can work: the last change has to come off before the one underneath it.

`--no-commit`, which is `-n` for short, tells revert to stage the result instead of committing each step. `git status --short` shows the combined effect — `cards.md` deleted, `yard.md` modified — and nothing has been committed yet.

The long `git status` shows something else: `You are currently reverting commit 0234b74`. A multi-commit revert runs through the sequencer, the same machinery an interactive rebase and a multi-commit cherry-pick use, and it stays in that state until the work is committed. Finishing with a plain `git commit` is allowed and is what you want here, because it lets you write one honest message for the whole thing. `git revert --continue` would finish it too, with the proposed messages.

After the commit, the three originals are still in the log, one new commit undoes all of them, `cards.md` is gone and `yard.md` is back to its one line.

## When the undo conflicts

A revert applies a reverse patch, and a patch can fail to apply. If a later commit has changed the same lines, Git cannot work out what the reverse should look like and stops with a conflict.

```console runnable
$ printf 'Deck oven: 40 minutes\nSecond deck: 55 minutes\n' > oven.md

$ GIT_AUTHOR_DATE='2026-09-29T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-29T07:00:00+00:00' git commit -q -a -m 'Re-time the second deck'

$ git log --oneline -3
4ec822b Re-time the second deck
21c9e55 Drop the loyalty card scheme
073da85 Mention cards in the yard book

$ GIT_AUTHOR_DATE='2026-09-30T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-30T07:00:00+00:00' git revert --no-edit 941e5cb
Auto-merging oven.md
CONFLICT (content): Merge conflict in oven.md
error: could not revert 941e5cb... Add the second deck
hint: After resolving the conflicts, mark them with
hint: "git add/rm <pathspec>", then run
hint: "git revert --continue".
hint: You can instead skip this commit with "git revert --skip".
hint: To abort and get back to the state before "git revert",
hint: run "git revert --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ git status --short
UU oven.md

$ cat oven.md
Deck oven: 40 minutes
<<<<<<< HEAD
Second deck: 55 minutes
=======
>>>>>>> parent of 941e5cb (Add the second deck)
```

The second deck line was re-timed after it was added, and reverting the commit that added it collides with that. The output names the file, says `CONFLICT (content)`, and reports `error: could not revert 941e5cb... Add the second deck` with an exit status of 1. The hints list the three ways forward: resolve and continue, skip this one commit, or abort.

`git status --short` shows `UU oven.md`: unmerged on both sides. The file itself has the usual conflict markers, and the labels on them are the interesting part. The `HEAD` side is the line as it is now, `Second deck: 55 minutes`. The other side is labelled `parent of 941e5cb (Add the second deck)`, because that is literally what a revert merges towards: the state before the commit you are undoing.

## Backing out of the backing out

```console runnable
$ git revert --abort

$ git status --short

$ cat oven.md
Deck oven: 40 minutes
Second deck: 55 minutes

$ git log --oneline -1
4ec822b Re-time the second deck
```

`git revert --abort` returns everything to the state before the revert started: no conflict, no staged changes, the file as it was, the branch where it was. It is the safe exit from any revert that has gone wrong, including a multi-commit one that is halfway through.

Two relatives are worth knowing. `git revert --skip` abandons the current commit's revert and moves on to the next one in a range. `git revert --quit` stops the sequence but keeps whatever has already been applied, which is occasionally what you want and usually is not.

## Finishing it

```console runnable
$ GIT_AUTHOR_DATE='2026-09-30T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-30T07:00:00+00:00' git revert --no-edit 941e5cb
Auto-merging oven.md
CONFLICT (content): Merge conflict in oven.md
error: could not revert 941e5cb... Add the second deck
hint: After resolving the conflicts, mark them with
hint: "git add/rm <pathspec>", then run
hint: "git revert --continue".
hint: You can instead skip this commit with "git revert --skip".
hint: To abort and get back to the state before "git revert",
hint: run "git revert --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ git diff --name-only --diff-filter=U
oven.md

$ printf 'Deck oven: 40 minutes\n' > oven.md

$ git add oven.md

$ git status --short
M  oven.md

$ GIT_AUTHOR_DATE='2026-09-30T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-30T07:00:00+00:00' git revert --continue --no-edit
[main c90643e] Revert "Add the second deck"
 1 file changed, 1 deletion(-)

$ git log --oneline -2
c90643e Revert "Add the second deck"
4ec822b Re-time the second deck

$ cat oven.md
Deck oven: 40 minutes
```

The same revert again, and this time it gets resolved. `git diff --name-only --diff-filter=U` lists the unmerged paths, which is the reliable way to ask what is left to fix. The decision here is human: the second deck is going away, so the line goes with it, and `oven.md` keeps only the deck oven.

`git add oven.md` marks the conflict resolved; `git status --short` turns from `UU` to `M `. `git revert --continue --no-edit` then makes the commit, with the message revert had proposed before the conflict stopped it. The log shows the undo on top of the re-time commit, and `oven.md` has one line.

The repair stands on the published history rather than erasing it: the second deck was added, re-timed and then withdrawn, and the log says all three things.

## Reverting a merge

```console runnable
$ git switch -c trial
Switched to a new branch 'trial'

$ printf 'Trial loaf: sourdough\n' > trial.md

$ git add trial.md

$ GIT_AUTHOR_DATE='2026-10-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-10-01T07:00:00+00:00' git commit -q -m 'Start the sourdough trial'

$ printf 'Trial loaf: sourdough\nBake: Tuesdays\n' > trial.md

$ GIT_AUTHOR_DATE='2026-10-02T07:00:00+00:00' GIT_COMMITTER_DATE='2026-10-02T07:00:00+00:00' git commit -q -a -m 'Bake the trial on Tuesdays'

$ git switch main
Switched to branch 'main'
Your branch is ahead of 'origin/main' by 3 commits.
  (use "git push" to publish your local commits)

$ GIT_AUTHOR_DATE='2026-10-03T07:00:00+00:00' GIT_COMMITTER_DATE='2026-10-03T07:00:00+00:00' git merge --no-ff --no-edit trial
Merge made by the 'ort' strategy.
 trial.md | 2 ++
 1 file changed, 2 insertions(+)
 create mode 100644 trial.md

$ git push -q origin main

$ git log --oneline --graph -6
*   e118824 Merge branch 'trial'
|\  
| * 8545d4b Bake the trial on Tuesdays
| * 19c1494 Start the sourdough trial
|/  
* c90643e Revert "Add the second deck"
* 4ec822b Re-time the second deck
* 21c9e55 Drop the loyalty card scheme
```

A trial branch, two commits, merged with `--no-ff` so that the merge is a commit in its own right, and pushed.

```console runnable
$ GIT_AUTHOR_DATE='2026-10-04T07:00:00+00:00' GIT_COMMITTER_DATE='2026-10-04T07:00:00+00:00' git revert --no-edit HEAD
error: commit e118824566804d84e25e7544ab894ec0643ae73f is a merge but no -m option was given.
fatal: revert failed

$ git log --oneline -1 HEAD^1
c90643e Revert "Add the second deck"

$ git log --oneline -1 HEAD^2
8545d4b Bake the trial on Tuesdays

$ GIT_AUTHOR_DATE='2026-10-04T07:00:00+00:00' GIT_COMMITTER_DATE='2026-10-04T07:00:00+00:00' git revert --no-edit -m 1 HEAD
[main 7de433b] Revert "Merge branch 'trial'"
 Date: Sun Oct 4 07:00:00 2026 +0000
 1 file changed, 2 deletions(-)
 delete mode 100644 trial.md

$ git log --oneline -2
7de433b Revert "Merge branch 'trial'"
e118824 Merge branch 'trial'

$ ls
oven.md
yard.md

$ git show --stat --oneline HEAD
7de433b Revert "Merge branch 'trial'"
 trial.md | 2 --
 1 file changed, 2 deletions(-)
```

Reverting it the usual way fails: `error: commit e118824... is a merge but no -m option was given.` The reason is that a merge has two parents and a revert has to produce a diff, and a diff needs one side to start from. Git refuses to guess.

`-m` picks which parent counts as the mainline, by number. `HEAD^1` is the first parent — the branch you were on when you merged, the one that was already published — and `HEAD^2` is the tip of the branch that was merged in. `-m 1` therefore means: undo everything the merge brought in relative to the main line, which is what undoing a merge normally means.

The result is one commit that removes the merged work, with `trial.md` gone and the merge itself still in the graph.

There is a trap on the other side of this, and it is worth knowing before you need it. Reverting a merge undoes the *changes*, not the *merge*: as far as Git is concerned the branch is still merged, so merging it again later brings nothing with it. The way back is to revert the revert, which reinstates the changes and makes further work on that branch mergeable again. The Git project's own note on it is in this lesson's sources, and it is short.

## Everyone ends up in the same place

```console runnable
$ git push origin main
To /home/learner/lab/undo-and-recovery/published/yard.git
   e118824..7de433b  main -> main

$ cd ../night

$ git pull --ff-only
From /home/learner/lab/undo-and-recovery/published/yard
   b0d8da1..7de433b  main       -> origin/main
Updating b0d8da1..7de433b
Fast-forward
 oven.md | 1 -
 1 file changed, 1 deletion(-)

$ git log --oneline
7de433b Revert "Merge branch 'trial'"
e118824 Merge branch 'trial'
8545d4b Bake the trial on Tuesdays
19c1494 Start the sourdough trial
c90643e Revert "Add the second deck"
4ec822b Re-time the second deck
21c9e55 Drop the loyalty card scheme
073da85 Mention cards in the yard book
5deda95 Add the card reward
0234b74 Start the loyalty card scheme
b0d8da1 Revert "Write the gate code in the book"
941e5cb Add the second deck
96a2101 Write the gate code in the book
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ ls
oven.md
yard.md

$ cd ../day

$ git log --oneline
7de433b Revert "Merge branch 'trial'"
e118824 Merge branch 'trial'
8545d4b Bake the trial on Tuesdays
19c1494 Start the sourdough trial
c90643e Revert "Add the second deck"
4ec822b Re-time the second deck
21c9e55 Drop the loyalty card scheme
073da85 Mention cards in the yard book
5deda95 Add the card reward
0234b74 Start the loyalty card scheme
b0d8da1 Revert "Write the gate code in the book"
941e5cb Add the second deck
96a2101 Write the gate code in the book
aeb0449 Add the oven list
2f5f3fb Start the yard book

$ git status -sb
## main...origin/main
```

One more fast-forward push, one more ordinary pull, and both clones and the bare repository are on the same commit, with the same two files. `git status -sb` in `day` reports `## main...origin/main` with no ahead or behind marker.

## Where that leaves things

```console runnable
$ cd ~/lab/undo-and-recovery/published

$ git -C yard.git log --oneline -3 main
7de433b Revert "Merge branch 'trial'"
e118824 Merge branch 'trial'
8545d4b Bake the trial on Tuesdays

$ git -C day rev-parse HEAD
7de433be8dc18542588c4b979db2ae8b2e4a85d4

$ git -C night rev-parse HEAD
7de433be8dc18542588c4b979db2ae8b2e4a85d4

$ git -C yard.git rev-parse main
7de433be8dc18542588c4b979db2ae8b2e4a85d4

$ git -C yard.git ls-tree --name-only main
oven.md
yard.md
```

Fifteen commits of history that nobody had to rewrite, and the three repositories agree down to the id.

## What to remember

A published commit is undone by adding a commit, not by moving a branch. `git revert <commit>` makes that commit.

`--no-edit` accepts the proposed message, whose body names the reverted commit by its full id.

A revert pushes as a fast-forward, so collaborators take it with an ordinary pull.

`git revert A..B` reverts a range, newest first. `--no-commit`, or `-n`, stages the result instead of committing each one, so several reverts can land as a single commit, finished with `git commit` or `git revert --continue`.

A revert can conflict, because it applies a reverse patch. Resolve, `git add`, then `git revert --continue`; or `git revert --abort` to get back to where you were. `--skip` drops one commit out of a range, `--quit` stops the sequence and keeps what was applied.

A merge needs `-m <parent number>`, almost always `-m 1`, the already-published side. Reverting a merge does not unmerge the branch, so re-merging it later brings nothing until the revert is itself reverted.

A revert leaves the original commit and its content in history. Anything that must actually disappear needs a rewrite of every commit that carries it, which is [[migration-and-history-repair]]; conflict resolution itself is [[merge-engine]], and the shared-repository habits this lesson relies on are [[remotes-and-collaboration]].

```quiz
id: revert-why-not-reset
question: "A bad commit was pushed an hour ago and a colleague has already pulled it. Why reset --hard and force-push rather than revert — and why not?"
options:
  - text: "Not: the reset changes which commits your branch has, and everyone who pulled the original still has it and will fight the force-push"
    correct: true
  - "Reset is correct, because force-with-lease makes it safe for collaborators"
  - "Either is fine; revert is only a matter of taste"
  - "Reset is correct, because a revert cannot remove a file"
explain: "A lease protects you against overwriting someone else's push; it does nothing for the colleagues who already have the commit. Adding a commit is the only repair that costs them nothing."
```

```quiz
id: revert-range-order
question: "git revert --no-commit HEAD~3..HEAD undoes three commits. In what order does Git apply the reverse patches, and what is committed?"
options:
  - text: "Newest first, and nothing is committed: the combined result is left staged for one commit of your own"
    correct: true
  - "Oldest first, with one commit per reverted commit"
  - "Newest first, with one commit per reverted commit"
  - "In an arbitrary order, since reverse patches commute"
explain: "The newest change has to come off before the one underneath it. With --no-commit the sequencer stages everything and waits, so git commit or git revert --continue finishes the job as a single commit."
```

```quiz
id: revert-merge-mainline
question: "What does the 1 in git revert -m 1 <merge> select?"
options:
  - text: "The first parent, the branch that was being merged into, as the side the diff is taken against"
    correct: true
  - "The first commit of the merged branch"
  - "One commit of the merge, leaving the rest merged"
  - "The number of parents to keep"
explain: "A merge has two parents and a revert needs one baseline. -m 1 takes the already-published mainline, so the revert removes exactly what the merge brought in."
```

```quiz
id: revert-secret-in-history
question: "A password was committed and pushed, then reverted and pushed again. Is it out of the repository?"
options:
  - text: "No: the original commit is still in history and git show prints the file; the password must be treated as leaked and rotated"
    correct: true
  - "Yes: the revert removed the blob from the object store"
  - "Yes, once every clone has pulled the revert"
  - "Only if the revert used --no-commit"
explain: "A revert adds a commit; it removes nothing. Getting content out of history means rewriting every commit that contains it and coordinating that rewrite with everyone who has a clone."
```

```task
id: revert-publish-the-undo
title: Undo a published commit and publish the undo
goal: |
  `~/lab/undo-and-recovery/shared` holds a bare repository, `yard.git`, and two clones of it: `day`, which is yours, and `night`, which belongs to a colleague who has already pulled everything.

  The third commit, `Write the gate code in the book`, should never have been made. Undo it in `day` and publish the undo, so that `yard.git` no longer has `gate.md` in its tree.

  Nothing that is already published may be rewritten: every commit that is in `night` now has to still be there afterwards.
hints:
  - 'git revert names a commit and makes the commit that undoes it.'
  - '--no-edit takes the message Git proposes.'
  - 'The push that follows is an ordinary one, with no force and no lease.'
setup: |
  REVERT_DIR=/home/learner/lab/undo-and-recovery/shared
  REVERT_SHAPE=plain
  @include shared/revert-start.sh
checks:
  - name: The gate file is gone and the undo is a fifth commit
    run: cd /home/learner/lab/undo-and-recovery/shared/day && ls && git rev-list --count HEAD && git status -sb
    expect: |
      oven.md
      yard.md
      5
      ## main...origin/main
  - name: The shared repository has it too, with nothing rewritten
    run: cd /home/learner/lab/undo-and-recovery/shared && git -C yard.git rev-list --count main && git -C yard.git ls-tree --name-only main && git -C yard.git log --format=%s main | tail -4
    expect: |
      5
      oven.md
      yard.md
      Add the second deck
      Write the gate code in the book
      Add the oven list
      Start the yard book
solution: |
  cd /home/learner/lab/undo-and-recovery/shared/day
  git log --oneline
  git revert --no-edit 96a2101
  git log --oneline
  git push origin main
```

```task
id: revert-drop-the-scheme
title: Take three commits out in one
goal: |
  In `~/lab/undo-and-recovery/scheme/day` three commits introduced a loyalty card scheme: `Start the loyalty card scheme`, `Add the card reward` and `Mention cards in the yard book`. All three are published, and the scheme is cancelled.

  Undo all three with a single new commit, so that `cards.md` is gone and `yard.md` is back to its one line.

  The three original commits have to stay in history, and the result has to be one commit, not three.
hints:
  - 'git revert takes a range, and a range excludes its left end.'
  - '--no-commit stages the result instead of committing each step.'
  - 'A plain git commit finishes a sequence that has nothing left to apply.'
setup: |
  REVERT_DIR=/home/learner/lab/undo-and-recovery/scheme
  REVERT_SHAPE=scheme
  @include shared/revert-start.sh
checks:
  - name: The scheme is out of the files
    run: cd /home/learner/lab/undo-and-recovery/scheme/day && ls && cat yard.md
    expect: |
      gate.md
      oven.md
      yard.md
      The yard opens at five.
  - name: It went out as one commit, on top of the three
    run: cd /home/learner/lab/undo-and-recovery/scheme/day && git rev-list --count HEAD && git log --format=%s -4 | tail -3 && git status --short
    expect: |
      8
      Mention cards in the yard book
      Add the card reward
      Start the loyalty card scheme
solution: |
  cd /home/learner/lab/undo-and-recovery/scheme/day
  git log --oneline -4
  git revert --no-commit HEAD~3..HEAD
  git status --short
  git commit -q -m 'Drop the loyalty card scheme'
  git log --oneline -2
```

```task
id: revert-finish-the-conflicted-undo
title: Finish a revert that conflicts
goal: |
  `~/lab/undo-and-recovery/retimed/day` has five commits. The fourth added a second deck to `oven.md`, and the fifth re-timed it from 50 to 55 minutes.

  The second deck is being taken out of service. Undo the commit that added it, `Add the second deck`, and finish the job: `oven.md` must end up with the deck oven line and nothing else.

  The revert will conflict. Resolve it and commit; both existing commits stay in history and the repository must not be left mid-revert.
hints:
  - 'git revert --no-edit <commit> starts it; the conflict is in oven.md.'
  - 'git diff --name-only --diff-filter=U lists what is still unmerged.'
  - 'git add marks it resolved, and git revert --continue --no-edit makes the commit.'
setup: |
  REVERT_DIR=/home/learner/lab/undo-and-recovery/retimed
  REVERT_SHAPE=retimed
  @include shared/revert-start.sh
checks:
  - name: oven.md is back to one line and nothing is pending
    run: cd /home/learner/lab/undo-and-recovery/retimed/day && cat oven.md && git status --short
    expect: |
      Deck oven: 40 minutes
  - name: The undo is a sixth commit on top of the re-timing
    run: cd /home/learner/lab/undo-and-recovery/retimed/day && git rev-list --count HEAD && git log --format=%s -1 HEAD~1
    expect: |
      6
      Re-time the second deck
solution: |
  cd /home/learner/lab/undo-and-recovery/retimed/day
  git revert --no-edit 941e5cb
  git diff --name-only --diff-filter=U
  printf 'Deck oven: 40 minutes\n' > oven.md
  git add oven.md
  git revert --continue --no-edit
  cat oven.md
```

```task
id: revert-undo-the-merge
title: Undo a published merge
goal: |
  In `~/lab/undo-and-recovery/merged/day` a two-commit trial branch was merged into `main` with `--no-ff` and pushed. The trial is off.

  Undo everything the merge brought in, with one commit, leaving the merge and both trial commits in history.

  The main line's own commits must be untouched: only `trial.md` goes away.
hints:
  - 'A plain revert of a merge refuses, and the error says what is missing.'
  - 'The parent numbers are what HEAD^1 and HEAD^2 resolve to.'
  - 'The mainline is the side that was already published.'
setup: |
  REVERT_DIR=/home/learner/lab/undo-and-recovery/merged
  REVERT_SHAPE=merged
  @include shared/revert-start.sh
checks:
  - name: The trial file is gone and the merge is still in the log
    run: cd /home/learner/lab/undo-and-recovery/merged/day && ls && git log --format=%s -2 | tail -1
    expect: |
      gate.md
      oven.md
      yard.md
      Merge branch 'trial'
  - name: Exactly one commit was added on top of the merge
    run: cd /home/learner/lab/undo-and-recovery/merged/day && git rev-list --count HEAD && git rev-list --count HEAD^1 && git status --short
    expect: |
      8
      7
solution: |
  cd /home/learner/lab/undo-and-recovery/merged/day
  git log --oneline --graph -5
  git log --oneline -1 HEAD^1
  git log --oneline -1 HEAD^2
  git revert --no-edit -m 1 HEAD
  ls
```
