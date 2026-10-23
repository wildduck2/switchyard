---
id: rescuing-commits-and-branches
title: Lost branches, resets and amendments
summary: "Git almost never throws a commit away. Every time a ref moves, the old value is written to that ref's reflog, and the reflog is the list of every commit your repository has ever pointed at. This lesson loses a branch, a detached commit, two commits to a bad reset, a line to an amendment and a whole commit to a rebase, and brings all five back."
minutes: 55
objectives:
  - "Read a reflog line and name its four parts: the new value, the selector, the operation and the message"
  - "Tell the HEAD reflog, a branch reflog and git reflog --all apart, and say which survives a branch deletion"
  - "Recover a deleted branch and a detached commit by creating a new branch at a reflog value"
  - "Undo a reset with ORIG_HEAD, and use the reflog when ORIG_HEAD has already been overwritten"
  - "Recover what an amendment replaced with git restore --source and git reset --hard on HEAD@{1}"
  - "Put a commit a rebase dropped back with git cherry-pick, and explain why the reflog cannot be fetched from a colleague"
sources:
  - title: "git-reflog"
    url: https://git-scm.com/docs/git-reflog
  - title: "gitrevisions, the @{n} syntax"
    url: https://git-scm.com/docs/gitrevisions
  - title: "git-cherry-pick"
    url: https://git-scm.com/docs/git-cherry-pick
resources:
  - title: "Git Tools - Reset Demystified"
    url: https://git-scm.com/book/en/v2/Git-Tools-Reset-Demystified
    kind: reference
    note: "The chapter the previous lesson works through; its closing section is the reflog."
  - title: "git-gc, the reflog expiry settings"
    url: https://git-scm.com/docs/git-gc#Documentation/git-gc.txt-gcreflogExpire
    kind: reference
    note: "gc.reflogExpire and gc.reflogExpireUnreachable, the two settings that decide how long the rescue window lasts."
---

## Every move is written down

A branch is a file holding one commit id. When you commit, rebase, reset or switch, Git overwrites that file — and before it does, it appends a line to that ref's **reflog**, recording the value the ref had, the value it is getting, who did it, when, and why.

That makes the reflog a complete history of where your branches have been, including the places they are no longer. A commit that no branch points at is unreachable, and `git log` will not show it, but it is still in the object store and the reflog still remembers its id. Recovery is almost always the same two steps: find the id in the reflog, then point a name at it.

The repository below is the one every experiment in this lesson runs on. It has a main line of three commits and a side branch, `gate`, with two more on top of the second one. Each experiment works on its own copy, so they all start from the same state.

```console runnable
$ mkdir -p ~/lab/undo-and-recovery/rescue

$ cd ~/lab/undo-and-recovery/rescue

$ git init -q -b main yard

$ cd yard

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Deck oven: 40 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the oven list'

$ git switch -c gate
Switched to a new branch 'gate'

$ printf 'Gate code: 4821\n' > gate.md

$ git add gate.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Add the gate code'

$ printf 'Bell: by the shutter\n' > bell.md

$ git add bell.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Note the bell'

$ git switch main
Switched to branch 'main'

$ printf 'The yard opens at five.\nDeliveries leave at six.\n' > yard.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Add the delivery window'

$ git log --oneline --all --decorate
8bf5567 (HEAD -> main) Add the delivery window
09aeb5c (gate) Note the bell
2841cd5 Add the gate code
50c1f66 Add the oven list
f49d96f Start the yard book
```

Five commits, two branches, nothing lost. That is the starting point.

## Reading a reflog

`git reflog` with no arguments shows the reflog of `HEAD`, which is special: it records every commit `HEAD` has pointed at, no matter which branch it was following at the time.

```console runnable
$ git reflog
8bf5567 HEAD@{0}: commit: Add the delivery window
50c1f66 HEAD@{1}: checkout: moving from gate to main
09aeb5c HEAD@{2}: commit: Note the bell
2841cd5 HEAD@{3}: commit: Add the gate code
50c1f66 HEAD@{4}: checkout: moving from main to gate
50c1f66 HEAD@{5}: commit: Add the oven list
f49d96f HEAD@{6}: commit (initial): Start the yard book

$ git reflog show gate
09aeb5c gate@{0}: commit: Note the bell
2841cd5 gate@{1}: commit: Add the gate code
50c1f66 gate@{2}: branch: Created from HEAD

$ git reflog --all
8bf5567 refs/heads/main@{0}: commit: Add the delivery window
8bf5567 HEAD@{0}: commit: Add the delivery window
50c1f66 HEAD@{1}: checkout: moving from gate to main
09aeb5c refs/heads/gate@{0}: commit: Note the bell
09aeb5c HEAD@{2}: commit: Note the bell
2841cd5 refs/heads/gate@{1}: commit: Add the gate code
50c1f66 refs/heads/gate@{2}: branch: Created from HEAD
2841cd5 HEAD@{3}: commit: Add the gate code
50c1f66 HEAD@{4}: checkout: moving from main to gate
50c1f66 refs/heads/main@{1}: commit: Add the oven list
50c1f66 HEAD@{5}: commit: Add the oven list
f49d96f refs/heads/main@{2}: commit (initial): Start the yard book
f49d96f HEAD@{6}: commit (initial): Start the yard book

$ git log -g --oneline main
8bf5567 main@{0}: commit: Add the delivery window
50c1f66 main@{1}: commit: Add the oven list
f49d96f main@{2}: commit (initial): Start the yard book

$ git rev-parse --short main@{1}
50c1f66
```

Take the second line apart. `50c1f66 HEAD@{1}: checkout: moving from gate to main` is four pieces. `50c1f66` is the value the ref had **after** that operation. `HEAD@{1}` is the selector you can use anywhere a commit is expected: one step back in this reflog. `checkout` is the operation that wrote the entry, and `moving from gate to main` is the rest of the message. The entries are numbered from the present backwards, so `HEAD@{0}` is where `HEAD` is now and the numbers slide by one every time anything moves.

`git reflog show gate` reads the reflog of a single branch. It is shorter and cleaner than the `HEAD` reflog, because it only records what happened to `gate`: two commits and the `branch: Created from HEAD` entry that made it. A branch's reflog starts the moment the branch is created.

`git reflog --all` reads every reflog in the repository — `HEAD`, every branch, and every remote-tracking ref — and merges them in time order. That is why the same commit shows up twice, once as `refs/heads/gate@{0}` and once as `HEAD@{2}`: one entry for the branch moving, one for `HEAD` moving with it. The ordering is by timestamp, and in this fixture the commit dates were forced to September while creating the branch and switching to it happened just now, so the merged list interleaves in a way that looks shuffled. In a repository with real dates it reads top to bottom as the afternoon went.

`git log -g` is the same data through the log machinery, which means every `git log` option works on it: `--oneline`, `-p`, `--since`, `--format`. Pick whichever you find easier to read; `git reflog` is `git log -g --abbrev-commit --pretty=reflog` with a shorter name.

The last command is the point of all of it. `main@{1}` is not a branch, a tag or a commit id — it is the value `main` had one move ago, and `git rev-parse` resolves it to a real commit. Anywhere Git takes a commit, it takes this.

## A branch you deleted

`git branch -D` deletes a branch without asking whether its commits are merged anywhere. The commits are not deleted — nothing points at them any more, which is a different thing.

```console runnable
$ cd ~/lab/undo-and-recovery/rescue

$ cp -r yard cut

$ cd cut

$ git branch -D gate
Deleted branch gate (was 09aeb5c).

$ git log --oneline gate
fatal: ambiguous argument 'gate': unknown revision or path not in the working tree.
Use '--' to separate paths from revisions, like this:
'git <command> [<revision>...] -- [<file>...]'

$ git reflog show gate
fatal: ambiguous argument 'gate': unknown revision or path not in the working tree.
Use '--' to separate paths from revisions, like this:
'git <command> [<revision>...] -- [<file>...]'

$ git branch -v
* main 8bf5567 Add the delivery window

$ git reflog
8bf5567 HEAD@{0}: commit: Add the delivery window
50c1f66 HEAD@{1}: checkout: moving from gate to main
09aeb5c HEAD@{2}: commit: Note the bell
2841cd5 HEAD@{3}: commit: Add the gate code
50c1f66 HEAD@{4}: checkout: moving from main to gate
50c1f66 HEAD@{5}: commit: Add the oven list
f49d96f HEAD@{6}: commit (initial): Start the yard book

$ git branch rescue 09aeb5c

$ git log --oneline rescue
09aeb5c Note the bell
2841cd5 Add the gate code
50c1f66 Add the oven list
f49d96f Start the yard book

$ git branch -v
* main   8bf5567 Add the delivery window
  rescue 09aeb5c Note the bell
```

Four things happened there, and the order matters.

`git branch -D gate` printed `Deleted branch gate (was 09aeb5c).` That line is the whole rescue, handed to you for free. If it is still on your screen, you are done before you start.

`git log --oneline gate` now fails with `fatal: ambiguous argument 'gate'`. Git cannot tell whether you meant a revision or a path, because there is no longer a ref by that name and there is no file by that name either. That wording is Git's standard response to a name it cannot resolve, and it is worth recognising: it means there is no such ref, not that the commits are gone.

`git reflog show gate` fails the same way, and this is the trap. **Deleting a branch deletes its reflog with it.** The per-branch log that would have told you where `gate` used to be was removed along with the ref, so the branch's own history of itself is not available.

The `HEAD` reflog survives, because `HEAD` was not deleted. It recorded every commit `HEAD` pointed at while you were working on `gate`, and `HEAD@{2}` is the branch's tip, `09aeb5c Note the bell`. Reading an id out of that list and handing it to `git branch` is the recovery: `git branch rescue 09aeb5c` creates a new branch at that commit, and `git log --oneline rescue` shows the two commits back where they were, on top of the shared history. The name is new; the commits are the originals, with the same ids.

If the `HEAD` reflog does not help — because the branch was deleted by someone else's script, or you never checked it out on this machine — the commits are still in the object store until garbage collection runs, and `git fsck` can list them. That is the next lesson.

## Commits you left behind

Checking out a commit instead of a branch puts you on a **detached HEAD**: `HEAD` holds a commit id directly rather than the name of a branch. Committing there works normally, but the new commit has nothing pointing at it except `HEAD`, so the moment you switch away it is unreachable.

```console runnable
$ cd ~/lab/undo-and-recovery/rescue

$ cp -r yard adrift

$ cd adrift

$ git switch --detach 50c1f66
HEAD is now at 50c1f66 Add the oven list

$ git status --short --branch
## HEAD (no branch)

$ printf 'Night loaves: 20\n' > night.md

$ git add night.md

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q -m 'Add the night loaves list'

$ git log --oneline -1
c299302 Add the night loaves list

$ git switch main
Warning: you are leaving 1 commit behind, not connected to
any of your branches:

  c299302 Add the night loaves list

If you want to keep it by creating a new branch, this may be a good time
to do so with:

 git branch <new-branch-name> c299302

Switched to branch 'main'

$ git log --oneline --all
8bf5567 Add the delivery window
09aeb5c Note the bell
2841cd5 Add the gate code
50c1f66 Add the oven list
f49d96f Start the yard book

$ git reflog -3
8bf5567 HEAD@{0}: checkout: moving from c2993027332e84cac2c53f9c01cec66ff4c226fe to main
c299302 HEAD@{1}: commit: Add the night loaves list
50c1f66 HEAD@{2}: checkout: moving from main to 50c1f66

$ git branch rescue c299302

$ git log --oneline rescue
c299302 Add the night loaves list
50c1f66 Add the oven list
f49d96f Start the yard book
```

`git switch --detach 50c1f66` says `HEAD is now at 50c1f66 Add the oven list`, and `git status --short --branch` reports `## HEAD (no branch)` instead of a branch name. The commit that follows is real — `c299302 Add the night loaves list` — and it is recorded nowhere else.

Switching away produces one of the most useful warnings Git prints. It tells you how many commits you are leaving behind, lists them, and hands you the exact command that would keep them, including the id. `git switch main` still succeeds; the warning is a warning, not a refusal.

`git log --oneline --all` afterwards proves the point: `--all` means every ref, and `c299302` is not in the list, because no ref points at it. The commit exists and is invisible.

The `HEAD` reflog has it at `HEAD@{1}`, and the entry above shows the long id a second time, in `checkout: moving from c2993027332e84cac2c53f9c01cec66ff4c226fe to main`. Detached checkouts are recorded by id because there is no name to record. `git branch rescue c299302` gives it a name and it is back in `git log --oneline --all` for good.

## A reset that went too far

`git reset --hard` moves the branch and overwrites the index and the worktree to match. Two commits of work can leave the screen in one keystroke.

```console runnable
$ cd ~/lab/undo-and-recovery/rescue

$ cp -r yard slip

$ cd slip

$ git reset --hard HEAD~2
HEAD is now at f49d96f Start the yard book

$ git log --oneline
f49d96f Start the yard book

$ ls
yard.md

$ git rev-parse --short ORIG_HEAD
8bf5567

$ git reset --hard ORIG_HEAD
HEAD is now at 8bf5567 Add the delivery window

$ git log --oneline
8bf5567 Add the delivery window
50c1f66 Add the oven list
f49d96f Start the yard book

$ ls
oven.md
yard.md
```

After `git reset --hard HEAD~2` the branch is on the first commit, `git log --oneline` shows one line, and `ls` shows one file: `oven.md` was added by the second commit and is gone from the worktree too.

`git rev-parse --short ORIG_HEAD` prints `8bf5567`. `ORIG_HEAD` is a ref Git writes before any operation that moves `HEAD` by more than one ordinary commit — a reset, a merge, a rebase, a pull — and it holds the value `HEAD` had before that operation started. It is not a reflog; it is a single commit id in a file, and it is the quickest undo Git has.

`git reset --hard ORIG_HEAD` moves the branch back, rewrites the index and refills the worktree. `ls` shows both files again. Nothing was recovered from a backup: the commits never left the object store, and the files came back out of their trees.

## ORIG_HEAD only remembers one step

The catch with `ORIG_HEAD` is in the name: it is one slot, and the next operation overwrites it.

```console runnable
$ git reset --hard HEAD~1
HEAD is now at 50c1f66 Add the oven list

$ git reset --hard HEAD~1
HEAD is now at f49d96f Start the yard book

$ git rev-parse --short ORIG_HEAD
50c1f66

$ git reflog
f49d96f HEAD@{0}: reset: moving to HEAD~1
50c1f66 HEAD@{1}: reset: moving to HEAD~1
8bf5567 HEAD@{2}: reset: moving to ORIG_HEAD
f49d96f HEAD@{3}: reset: moving to HEAD~2
8bf5567 HEAD@{4}: commit: Add the delivery window
50c1f66 HEAD@{5}: checkout: moving from gate to main
09aeb5c HEAD@{6}: commit: Note the bell
2841cd5 HEAD@{7}: commit: Add the gate code
50c1f66 HEAD@{8}: checkout: moving from main to gate
50c1f66 HEAD@{9}: commit: Add the oven list
f49d96f HEAD@{10}: commit (initial): Start the yard book

$ git reset --hard main@{2}
HEAD is now at 8bf5567 Add the delivery window

$ git log --oneline
8bf5567 Add the delivery window
50c1f66 Add the oven list
f49d96f Start the yard book
```

Two resets in a row, one commit each. After them `ORIG_HEAD` is `50c1f66` — the value `HEAD` had before the **second** reset, which is the middle commit, not the tip you actually wanted. Resetting to `ORIG_HEAD` here would get you halfway and lose the rest.

The reflog has no such limit. `git reflog` lists every step: the two resets at `HEAD@{0}` and `HEAD@{1}`, the earlier `reset: moving to ORIG_HEAD` at `HEAD@{2}`, the first bad reset at `HEAD@{3}`, and the original commit at `HEAD@{4}`. Each line is an undo point.

`git reset --hard main@{2}` uses the branch's own reflog instead of `HEAD`'s — `main@{2}` is the value `main` held two moves ago — and puts the branch back on `8bf5567` with all three commits. Either reflog would have worked; the branch one is usually easier to count, because it only records what happened to that branch.

One thing neither recovers: work that was never committed. A `--hard` that discarded an unstaged edit removed content no ref and no reflog ever held. Everything in this section came back because it had been committed first.

## An amendment that ate a line

`git commit --amend` replaces the last commit with a new one. The old commit is not modified — Git does not modify commits — it is simply left with nothing pointing at it, exactly like a deleted branch's tip.

```console runnable
$ cd ~/lab/undo-and-recovery/rescue

$ cp -r yard amended

$ cd amended

$ cat yard.md
The yard opens at five.
Deliveries leave at six.

$ printf 'The yard opens at five.\nGate code: 4821\n' > yard.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q --amend -a -m 'Add the delivery window and the gate code'

$ git log --oneline -2
f1ab06e Add the delivery window and the gate code
50c1f66 Add the oven list

$ cat yard.md
The yard opens at five.
Gate code: 4821

$ git reflog -2
f1ab06e HEAD@{0}: commit (amend): Add the delivery window and the gate code
8bf5567 HEAD@{1}: commit: Add the delivery window

$ git diff HEAD HEAD@{1}
diff --git a/yard.md b/yard.md
index 6cb12cc..3b6937f 100644
--- a/yard.md
+++ b/yard.md
@@ -1,2 +1,2 @@
 The yard opens at five.
-Gate code: 4821
+Deliveries leave at six.

$ git restore --source=HEAD@{1} -- yard.md

$ cat yard.md
The yard opens at five.
Deliveries leave at six.

$ git status --short
 M yard.md

$ git reset --hard HEAD@{1}
HEAD is now at 8bf5567 Add the delivery window

$ git log --oneline -1
8bf5567 Add the delivery window

$ cat yard.md
The yard opens at five.
Deliveries leave at six.
```

The file started with two lines. The careless edit replaced the delivery line with the gate code line, and `--amend -a` rolled that into the last commit. `git log --oneline -2` shows the new commit `f1ab06e` in place of the old one, and `cat yard.md` shows the delivery line is gone from the file as well.

`git reflog -2` shows both: `HEAD@{0}` is the amended commit, written with the operation `commit (amend)`, and `HEAD@{1}` is `8bf5567`, the commit as it was before. Amending always leaves the original at `HEAD@{1}`.

`git diff HEAD HEAD@{1}` asks what the amendment cost, in the direction that makes the answer readable: the output describes going from the amended commit back to the original, so the line the amendment removed appears with a `+`. One line was lost.

There are two ways to take it back, and they are not the same. `git restore --source=HEAD@{1} -- yard.md` rewrites one file in the worktree from the old commit and leaves the branch alone: `cat` shows the delivery line again, and `git status --short` reports ` M yard.md`, an unstaged modification you can now edit, stage or amend into the commit as you like. The branch is still `f1ab06e`.

`git reset --hard HEAD@{1}` takes the other route and puts the branch itself back on the original commit, message and all, as though the amendment had never been typed. The amended commit becomes the unreachable one, still in the reflog at `HEAD@{0}` if you change your mind again.

Reach for `restore` when the amendment was mostly right and swallowed something. Reach for `reset --hard` when the amendment was a mistake from the start.

## A commit a rebase dropped

A rebase replays commits onto a new base. `--onto` lets you choose a different starting point from the branch's own fork point, and anything between the two is simply not replayed — which is how commits get dropped, by design or by accident.

```console runnable
$ cd ~/lab/undo-and-recovery/rescue

$ cp -r yard dropped

$ cd dropped

$ git switch gate
Switched to branch 'gate'

$ git log --oneline
09aeb5c Note the bell
2841cd5 Add the gate code
50c1f66 Add the oven list
f49d96f Start the yard book

$ GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' git rebase --onto main gate~1 gate
Successfully rebased and updated refs/heads/gate.

$ git log --oneline
1345940 Note the bell
8bf5567 Add the delivery window
50c1f66 Add the oven list
f49d96f Start the yard book

$ ls
bell.md
oven.md
yard.md

$ git reflog show gate
1345940 gate@{0}: rebase (finish): refs/heads/gate onto 8bf55677d1fc533f2151b96bd3429783512cf53b
09aeb5c gate@{1}: commit: Note the bell
2841cd5 gate@{2}: commit: Add the gate code
50c1f66 gate@{3}: branch: Created from HEAD

$ git log --oneline gate@{1}
09aeb5c Note the bell
2841cd5 Add the gate code
50c1f66 Add the oven list
f49d96f Start the yard book

$ git show --stat --oneline gate@{1}^
2841cd5 Add the gate code
 gate.md | 1 +
 1 file changed, 1 insertion(+)

$ GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' git cherry-pick gate@{1}^
[gate a45ec9b] Add the gate code
 Date: Tue Sep 22 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)
 create mode 100644 gate.md

$ git log --oneline
a45ec9b Add the gate code
1345940 Note the bell
8bf5567 Add the delivery window
50c1f66 Add the oven list
f49d96f Start the yard book

$ ls
bell.md
gate.md
oven.md
yard.md
```

Before the rebase, `gate` has four commits. `git rebase --onto main gate~1 gate` says: take the commits after `gate~1` — that is, the tip alone — and replay them on `main`. The one commit between the fork point and `gate~1`, `Add the gate code`, is left out. The rebase reports `Successfully rebased and updated refs/heads/gate.`, which it was: it did exactly what it was told.

`git log --oneline` now shows `Note the bell` as a new commit `1345940` on top of `main`, and `Add the gate code` is nowhere. `ls` confirms it in the worktree: `gate.md` is missing.

`git reflog show gate` is the record. `gate@{0}` is the rebase finishing, and it spells out what it did: `rebase (finish): refs/heads/gate onto 8bf55677d1fc533f2151b96bd3429783512cf53b`, with the new base written out in full. `gate@{1}` is the branch as it was a moment before the rebase started — `09aeb5c Note the bell`, the old tip.

`git log --oneline gate@{1}` walks history from there, and the dropped commit is in it. A reflog selector works with `^` and `~` like any other revision, so `gate@{1}^` is the parent of the old tip: `git show --stat --oneline gate@{1}^` identifies `2841cd5 Add the gate code`, one file changed.

`git cherry-pick gate@{1}^` applies that commit's change on top of where you are now and makes a new commit from it. The output names the branch and the new id — `[gate a45ec9b] Add the gate code` — and reports `Date: Tue Sep 22 07:00:00 2026 +0000`, because a cherry-pick keeps the original author and author date and gives the copy a new committer and a new committer date. The id is new; the change and the authorship are the original's.

Note what cherry-pick is not: it is not a move. The commit now sits on top of `Note the bell` rather than underneath it, which is where it would have been. If the order matters, rebase after picking.

## The reflog is yours alone

Everything above depends on a file inside `.git/logs`. Those files are not objects, not refs and not part of any transfer protocol.

```console runnable
$ cd ~/lab/undo-and-recovery/rescue

$ git clone -q yard copy

$ cd copy

$ git log --oneline --all
8bf5567 Add the delivery window
09aeb5c Note the bell
2841cd5 Add the gate code
50c1f66 Add the oven list
f49d96f Start the yard book

$ git reflog
8bf5567 HEAD@{0}: clone: from /home/learner/lab/undo-and-recovery/rescue/yard

$ git reflog --all
8bf5567 refs/heads/main@{0}: clone: from /home/learner/lab/undo-and-recovery/rescue/yard
8bf5567 refs/remotes/origin/HEAD@{0}: clone: from /home/learner/lab/undo-and-recovery/rescue/yard
8bf5567 HEAD@{0}: clone: from /home/learner/lab/undo-and-recovery/rescue/yard

$ git log --oneline -1 origin/gate
09aeb5c Note the bell
```

The clone has every commit the original had, including `gate`'s two, as `git log --oneline --all` shows. Its reflog has exactly one line: `clone: from ...`. The clone's history of itself begins at the clone.

`git reflog --all` in the clone shows the same single event three times, once for each ref that was created by it: `refs/heads/main`, `refs/remotes/origin/HEAD` and `HEAD`.

Two consequences worth keeping. A colleague cannot look up your lost commit in their reflog, because their reflog only records their own moves — if the commit was never pushed, their clone does not have the object at all. And a reflog entry does not live forever: `git gc` expires reachable entries after 90 days and unreachable ones after 30 by default, through `gc.reflogExpire` and `gc.reflogExpireUnreachable`. The rescue window is wide, but it is not infinite, and once the entry goes the object becomes a candidate for collection.

## Where that leaves things

```console runnable
$ cd ~/lab/undo-and-recovery/rescue

$ ls
adrift
amended
copy
cut
dropped
slip
yard

$ for d in yard cut adrift slip amended dropped; do printf "%-9s %s\n" "$d" "$(git -C $d log --oneline -1)"; done
yard      8bf5567 Add the delivery window
cut       8bf5567 Add the delivery window
adrift    8bf5567 Add the delivery window
slip      8bf5567 Add the delivery window
amended   8bf5567 Add the delivery window
dropped   a45ec9b Add the gate code

$ git -C cut branch -v
* main   8bf5567 Add the delivery window
  rescue 09aeb5c Note the bell

$ git -C adrift branch -v
  gate   09aeb5c Note the bell
* main   8bf5567 Add the delivery window
  rescue c299302 Add the night loaves list

$ git -C dropped log --oneline gate
a45ec9b Add the gate code
1345940 Note the bell
8bf5567 Add the delivery window
50c1f66 Add the oven list
f49d96f Start the yard book
```

Six copies of one repository, five of them broken on purpose and repaired. `yard` is untouched, `cut` has the deleted branch back under the name `rescue`, `adrift` has the abandoned commit under the same name, `slip` is back at its tip after two bad resets, `amended` is back on the original commit, and `dropped` has the dropped commit cherry-picked back on top.

## What to remember

A reflog is per ref. `HEAD` has one, every branch has one, and `git reflog --all` merges them all in time order.

A reflog line is `<new value> <selector>: <operation>: <message>`. The selector — `HEAD@{2}`, `main@{1}`, `gate@{1}` — works anywhere Git takes a commit, and supports `^` and `~` like any other revision.

Deleting a branch deletes its reflog. The `HEAD` reflog survives and usually has the tip, and `git branch -D` prints the id as it deletes.

Switching away from a detached `HEAD` warns you, lists the commits you are leaving and prints the command that keeps them.

`ORIG_HEAD` is the fastest undo for one reset, merge, rebase or pull. It holds one value and the next such operation overwrites it; the reflog holds all of them.

`git commit --amend` leaves the original at `HEAD@{1}`. `git restore --source=HEAD@{1} -- <path>` takes back a file; `git reset --hard HEAD@{1}` takes back the whole commit.

A rebase records its old tip in the branch reflog, so `<branch>@{1}` is the branch as it was before the rebase, and `git cherry-pick` puts a dropped commit back as a new commit with the original author and a new id.

The reflog is local, is never cloned, fetched or pushed, and expires: 90 days for reachable entries, 30 for unreachable ones. Finding objects after the reflog has forgotten them is [[git-internals]] territory and the subject of the next lesson. How refs and their logs are actually stored is [[refs-and-storage]], and the expiry settings belong to [[maintenance-and-integrity]].

```quiz
id: rescue-what-survives-delete
question: "You run git branch -D topic and the terminal scrolls away. Which reflog can still tell you where topic pointed?"
options:
  - text: "The HEAD reflog, if you had topic checked out at some point on this machine"
    correct: true
  - "The reflog of topic, which is kept for 30 days after the branch is deleted"
  - "The reflog on the remote, which is fetched with git fetch --all"
  - "None: deleting a branch deletes the commits"
explain: "A branch's reflog is removed with the branch. HEAD's is not, and it recorded the branch's tip every time you committed on it or switched away from it."
```

```quiz
id: rescue-orig-head-one-slot
question: "You reset --hard twice by mistake, one commit each time. What does ORIG_HEAD point at?"
options:
  - text: "The commit HEAD had before the second reset, which is one short of where you started"
    correct: true
  - "The commit HEAD had before the first reset"
  - "A list of both values, most recent first"
  - "Nothing: ORIG_HEAD is only written by merges"
explain: "ORIG_HEAD is one commit id in one file, rewritten by every reset, merge, rebase or pull. Use the reflog when more than one step has to be undone."
```

```quiz
id: rescue-amend-original
question: "Where is the commit that git commit --amend replaced?"
options:
  - text: "At HEAD@{1} in the reflog, unreachable but intact in the object store"
    correct: true
  - "Overwritten: amend edits the commit in place"
  - "In ORIG_HEAD, which amend writes before replacing the commit"
  - "In the index, until the next commit"
explain: "Amend builds a new commit and moves the branch to it. The old commit is untouched; nothing points at it any more, and HEAD@{1} is the id."
```

```quiz
id: rescue-reflog-not-shared
question: "A colleague clones your repository the day after you lose a commit to a bad rebase. Can their clone help you find it?"
options:
  - text: "No: reflogs are local and are never transferred, and an unpushed commit is not in their clone at all"
    correct: true
  - "Yes: git fetch copies the remote's reflog into refs/remotes"
  - "Yes, if they clone with --mirror, which includes reflogs"
  - "Only for commits older than 90 days"
explain: "Reflogs live in .git/logs and are not part of any transfer. A fresh clone's reflog has one line in it: the clone."
```

```task
id: rescue-bring-the-branch-back
title: Bring back a deleted branch
goal: |
  In `~/lab/undo-and-recovery/gone/yard` a branch called `gate` held two commits, `Add the gate code` and `Note the bell`. It was deleted with `git branch -D`, and the terminal that printed the id is long gone.

  The commits are still in the repository. Find the tip of the deleted branch and give it a name again: a branch called `rescue`, pointing at exactly that commit.

  Do not build the commits again by hand; the originals have to come back, with their own ids. Leave `main` where it is.
hints:
  - 'The branch reflog went with the branch. HEAD has one too.'
  - 'git reflog lists every commit HEAD has pointed at, newest first.'
  - 'git branch <name> <commit> creates a branch at any commit you can name.'
setup: |
  RESCUE_DIR=/home/learner/lab/undo-and-recovery/gone
  RESCUE_SHAPE=cut
  @include shared/rescue-start.sh
checks:
  - name: A branch named rescue holds the two gate commits again
    run: cd /home/learner/lab/undo-and-recovery/gone/yard && git log --format=%s rescue
    expect: |
      Note the bell
      Add the gate code
      Add the oven list
      Start the yard book
  - name: They are the original commits and main did not move
    run: cd /home/learner/lab/undo-and-recovery/gone/yard && git log --format=%h -1 rescue && git log --format=%s -1 main && git rev-list --count main
    expect: |
      09aeb5c
      Add the delivery window
      3
solution: |
  cd /home/learner/lab/undo-and-recovery/gone/yard
  git reflog
  git branch rescue 09aeb5c
  git log --oneline rescue
```

```task
id: rescue-undo-the-bad-reset
title: Undo a reset that went two commits too far
goal: |
  `~/lab/undo-and-recovery/slipped/yard` was reset two commits back with `--hard`. The branch is on `Start the yard book`, and `oven.md` and the delivery line went with the reset.

  Put `main` back where it was before the reset, with the files it had. Nothing else in the repository may change.
hints:
  - 'A reset writes the previous tip somewhere before it moves.'
  - 'git rev-parse --short ORIG_HEAD shows it.'
  - 'The same --hard that lost the files brings them back.'
setup: |
  RESCUE_DIR=/home/learner/lab/undo-and-recovery/slipped
  RESCUE_SHAPE=slipped
  @include shared/rescue-start.sh
checks:
  - name: main is back on all three commits
    run: cd /home/learner/lab/undo-and-recovery/slipped/yard && git log --format=%s
    expect: |
      Add the delivery window
      Add the oven list
      Start the yard book
  - name: The files came back and gate is untouched
    run: cd /home/learner/lab/undo-and-recovery/slipped/yard && cat yard.md && ls && git log --format=%s -1 gate
    expect: |
      The yard opens at five.
      Deliveries leave at six.
      oven.md
      yard.md
      Note the bell
solution: |
  cd /home/learner/lab/undo-and-recovery/slipped/yard
  git log --oneline
  git rev-parse --short ORIG_HEAD
  git reset --hard ORIG_HEAD
  git log --oneline
  ls
```

```task
id: rescue-recover-the-amended-line
title: Recover a line an amendment replaced
goal: |
  The last commit on `main` in `~/lab/undo-and-recovery/careless/yard` was amended, and the edit that went in with it replaced the delivery line in `yard.md` with a gate code line. The delivery line is now in neither the file nor the commit.

  Put `yard.md` back to what the commit held before the amendment, as an unstaged change in the worktree.

  Leave the branch exactly where it is — the amended commit stays the last commit — and do not stage anything.
hints:
  - 'An amend leaves the commit it replaced one step back in the reflog.'
  - 'git restore takes a --source, and that source can be a reflog selector.'
  - 'Naming a path keeps the branch out of it.'
setup: |
  RESCUE_DIR=/home/learner/lab/undo-and-recovery/careless
  RESCUE_SHAPE=amended
  @include shared/rescue-start.sh
checks:
  - name: The delivery line is back in the file
    run: cd /home/learner/lab/undo-and-recovery/careless/yard && cat yard.md
    expect: |
      The yard opens at five.
      Deliveries leave at six.
  - name: The branch is still the amended commit and the change is unstaged
    run: cd /home/learner/lab/undo-and-recovery/careless/yard && git log --format=%s -1 && git rev-list --count HEAD && git status --short
    expect: |
      Add the delivery window and the gate code
      3
       M yard.md
solution: |
  cd /home/learner/lab/undo-and-recovery/careless/yard
  git reflog -2
  git diff HEAD HEAD@{1}
  git restore --source=HEAD@{1} -- yard.md
  cat yard.md
  git status --short
```

```task
id: rescue-pick-the-dropped-commit
title: Put back a commit a rebase dropped
goal: |
  `~/lab/undo-and-recovery/thin/yard` has `gate` checked out. The branch was rebased onto `main` with `--onto`, and the rebase left one commit out: `Add the gate code`, which created `gate.md`.

  Put that commit back on top of `gate` as a commit of its own, keeping `Note the bell` where the rebase put it.

  The change and its author have to be the original's; only the commit id may differ.
hints:
  - 'The branch reflog remembers the tip the rebase started from.'
  - 'A reflog selector takes ^ and ~ like any other revision.'
  - 'git cherry-pick applies one commit on top of where you are.'
setup: |
  RESCUE_DIR=/home/learner/lab/undo-and-recovery/thin
  RESCUE_SHAPE=dropped
  @include shared/rescue-start.sh
checks:
  - name: gate carries all five commits, with the gate code on top
    run: cd /home/learner/lab/undo-and-recovery/thin/yard && git log --format=%s gate
    expect: |
      Add the gate code
      Note the bell
      Add the delivery window
      Add the oven list
      Start the yard book
  - name: The file is back, the author is the original and nothing is pending
    run: cd /home/learner/lab/undo-and-recovery/thin/yard && git log --format=%ad --date=short -1 gate && ls && git status --short
    expect: |
      2026-09-22
      bell.md
      gate.md
      oven.md
      yard.md
solution: |
  cd /home/learner/lab/undo-and-recovery/thin/yard
  git reflog show gate
  git show --stat --oneline gate@{1}^
  git cherry-pick gate@{1}^
  git log --oneline
```
