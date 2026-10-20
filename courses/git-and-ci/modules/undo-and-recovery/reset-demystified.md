---
id: reset-demystified
title: Reset demystified
summary: "git reset is one command with three possible depths and two careful modes. --soft moves the branch, --mixed moves the branch and the index, --hard moves all three and takes your edits with it. --merge and --keep sit in between and differ in exactly one case, which this lesson runs side by side on identical copies of the same repository."
minutes: 50
objectives:
  - "Name the three things a reset can move: the branch, the index and the worktree"
  - "Predict the result of git reset --soft, --mixed and --hard on the same dirty tree"
  - "Tell git reset --merge and --keep apart by what each one does with a staged change"
  - "Use the paths form of git reset to unstage without moving the branch"
  - "Undo a reset with ORIG_HEAD and the reflog, and say what that cannot bring back"
  - "Back out of a conflicted merge with git reset --merge"
sources:
  - title: "git-reset"
    url: https://git-scm.com/docs/git-reset
  - title: "git-reset, the mode tables"
    url: https://git-scm.com/docs/git-reset#_discussion
resources:
  - title: "git-reset, examples"
    url: https://git-scm.com/docs/git-reset#_examples
    kind: reference
    note: "Worked recipes for undoing commits, splitting them and recovering from a bad reset."
---

## Three places, one command

Every change in a repository is in one of three places. The branch points at a commit, which is the last thing you recorded. The index holds what the next commit will contain. The worktree holds the files you are editing right now.

`git reset` moves the branch to a commit you name, and then, depending on the mode, drags the index and the worktree along with it. That is the whole command. The modes answer one question: how far down should the move reach?

Everything below runs on copies of one repository, so every mode starts from the same state. Copying a repository before an experiment is a habit worth keeping: a directory copy is a complete, independent repository.

```console runnable
$ mkdir -p ~/lab/undo-and-recovery/reset

$ cd ~/lab/undo-and-recovery/reset

$ git init -q -b main yard

$ cd yard

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'Monday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Post the rota'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ printf 'White: 40\n' > loaves.md

$ git add rota.md loaves.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add Tuesday and the loaves'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker\n' > rota.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Add Wednesday'

$ printf 'White: 40\nRye: 12\n' > loaves.md

$ git add loaves.md

$ printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker\nThursday: ?\n' > rota.md

$ printf 'ask about the oven\n' > notes.md

$ git log --oneline
e6009fa Add Wednesday
4060c9f Add Tuesday and the loaves
538f299 Post the rota

$ git status --short
M  loaves.md
 M rota.md
?? notes.md

$ git status
On branch main
Changes to be committed:
  (use "git restore --staged <file>..." to unstage)
	modified:   loaves.md

Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   rota.md

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	notes.md


$ git diff --cached --stat
 loaves.md | 1 +
 1 file changed, 1 insertion(+)

$ git diff --stat
 rota.md | 1 +
 1 file changed, 1 insertion(+)

$ cd ..
```

Three commits, and three kinds of work in progress: `loaves.md` has a staged change, `rota.md` has an unstaged one, and `notes.md` is untracked. In the short status the first column is the index and the second is the worktree, so `M ` is staged, ` M` is unstaged and `??` is untracked.

## --soft moves the branch and nothing else

```console runnable
$ cp -r yard soft

$ cd soft

$ git reset --soft HEAD~1

$ git log --oneline
4060c9f Add Tuesday and the loaves
538f299 Post the rota

$ git status --short
M  loaves.md
MM rota.md
?? notes.md

$ git diff --cached --stat
 loaves.md | 1 +
 rota.md   | 1 +
 2 files changed, 2 insertions(+)

$ git diff --stat
 rota.md | 1 +
 1 file changed, 1 insertion(+)

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker
Thursday: ?

$ cd ..
```

The branch is one commit back and that is all that happened. The index still holds what it held, so the Wednesday line that was in the commit we just stepped off is now a staged change — `rota.md` shows `MM`, modified in the index and modified again in the worktree. The staged diff grew to include it.

This is the mode behind the idiom for redoing a commit: `git reset --soft HEAD~1` leaves everything staged exactly as the commit had it, ready to be committed again with a different message or with more work added.

## --mixed moves the index too

```console runnable
$ cp -r yard mixed

$ cd mixed

$ git reset HEAD~1
Unstaged changes after reset:
M	loaves.md
M	rota.md

$ git log --oneline
4060c9f Add Tuesday and the loaves
538f299 Post the rota

$ git status --short
 M loaves.md
 M rota.md
?? notes.md

$ git diff --cached --stat

$ git diff --stat
 loaves.md | 1 +
 rota.md   | 2 ++
 2 files changed, 3 insertions(+)

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker
Thursday: ?

$ cd ..
```

`--mixed` is the default, which is why `git reset HEAD~1` with no mode did this. The branch moved and the index was rewritten to match the new commit, so nothing is staged any more. Everything that was staged is now an unstaged change, which is what the report after the reset is telling you: these paths are unstaged now.

Your files were not touched. The Thursday line is still in `rota.md`, and the Rye line is still in `loaves.md`.

## --hard moves all three

```console runnable
$ cp -r yard hard

$ cd hard

$ git reset --hard HEAD~1
HEAD is now at 4060c9f Add Tuesday and the loaves

$ git log --oneline
4060c9f Add Tuesday and the loaves
538f299 Post the rota

$ git status --short
?? notes.md

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker

$ cat loaves.md
White: 40

$ ls
loaves.md
notes.md
rota.md

$ cd ..
```

The branch, the index and the files all moved. The staged Rye line is gone, the unstaged Thursday line is gone, and `rota.md` is back to the two lines the older commit recorded. Nothing warned anybody.

`notes.md` is still there. Reset does not touch untracked files at all, which is a frequent surprise in both directions: a `--hard` will not clean up a stray file, and it will not delete one you forgot to add either. Removing untracked files is `git clean`, a different command on purpose.

## --merge, which keeps unstaged work and discards staged work

`--merge` and `--keep` both exist to move the branch without throwing away what you are in the middle of. They are the modes to reach for when you have work in progress and still need to move. They differ in one case, and the difference is worth knowing before you need it.

`--merge` resets the index, updates the files that differ between the two commits, and keeps the difference between your index and your worktree — which is another way of saying it keeps unstaged edits and nothing else.

```console runnable
$ cp -r yard merge

$ cd merge

$ git status --short
M  loaves.md
 M rota.md
?? notes.md

$ git reset --merge HEAD~1
error: Entry 'rota.md' not uptodate. Cannot merge.
fatal: Could not reset index file to revision 'HEAD~1'.

$ git log --oneline -1
e6009fa Add Wednesday

$ git status --short
M  loaves.md
 M rota.md
?? notes.md

$ cd ..

$ cp -r yard merge-staged

$ cd merge-staged

$ git restore rota.md

$ git status --short
M  loaves.md
?? notes.md

$ git reset --merge HEAD~1

$ git log --oneline -1
4060c9f Add Tuesday and the loaves

$ git status --short
?? notes.md

$ cat loaves.md
White: 40

$ cd ..
```

Two runs, two outcomes. In the first, `rota.md` has an unstaged edit and is also one of the files that differ between the two commits, so the reset refuses: the entry is not up to date, and the index could not be reset. The first line is the complaint and the second says nothing was done. Status is exactly as it was.

In the second copy the unstaged edit is dropped first, leaving only the staged Rye line. Now the reset runs — and the Rye line is gone. It was in the index and in the worktree with nothing between them, so by the rule above there was no unstaged difference to preserve, and the index was reset. A staged change that `--merge` does not consider local work is deleted without a word.

## --keep, which refuses rather than overwrite

`--keep` resets the index entries and updates the files that differ between the two commits, and aborts if a file with local changes is one of them. The difference from `--merge` is what it counts as local: anything you have changed, staged or not.

```console runnable
$ cp -r yard keep

$ cd keep

$ git restore rota.md

$ git status --short
M  loaves.md
?? notes.md

$ git reset --keep HEAD~1

$ git log --oneline -1
4060c9f Add Tuesday and the loaves

$ git status --short
 M loaves.md
?? notes.md

$ cat loaves.md
White: 40
Rye: 12

$ cd ..

$ cp -r yard keep-changed

$ cd keep-changed

$ git add rota.md

$ git status --short
M  loaves.md
M  rota.md
?? notes.md

$ git reset --keep HEAD~1
error: Entry 'rota.md' would be overwritten by merge. Cannot merge.
fatal: Could not reset index file to revision 'HEAD~1'.

$ git log --oneline -1
e6009fa Add Wednesday

$ git status --short
M  loaves.md
M  rota.md
?? notes.md

$ cd ..
```

The same copy that `--merge` emptied comes out of `--keep` with the Rye line intact, as an unstaged change. The index entry was reset and the file was left alone.

The second run shows the other half of the rule. With the Thursday edit staged in a file that differs between the two commits, `--keep` stops: the entry would be overwritten by the merge, so nothing happened. `--merge` would have discarded that change quietly.

The short version: `--keep` is the cautious one. It preserves your edits and refuses when it cannot, which is usually what you want from a mode you reach for while holding unfinished work.

What each mode touches:

| Mode | Branch | Index | Worktree | With local changes in a file that differs |
| --- | --- | --- | --- | --- |
| `--soft` | moves | untouched | untouched | always runs |
| `--mixed` | moves | reset | untouched | always runs |
| `--hard` | moves | reset | overwritten | always runs, and the changes are gone |
| `--merge` | moves | reset | updated | aborts for unstaged changes, discards staged ones |
| `--keep` | moves | reset | updated | aborts for any change |

## The paths form, which moves no branch at all

Give `git reset` one or more paths and it changes meaning: it copies those entries from a commit into the index, and never moves the branch.

```console runnable
$ cp -r yard paths

$ cd paths

$ git add -A

$ git status --short
M  loaves.md
A  notes.md
M  rota.md

$ git reset -- loaves.md
Unstaged changes after reset:
M	loaves.md

$ git status --short
 M loaves.md
A  notes.md
M  rota.md

$ git reset
Unstaged changes after reset:
M	loaves.md
M	rota.md

$ git status --short
 M loaves.md
 M rota.md
?? notes.md

$ git log --oneline -1
e6009fa Add Wednesday

$ git reset HEAD~1 -- rota.md
Unstaged changes after reset:
M	loaves.md
M	rota.md

$ git status --short
 M loaves.md
MM rota.md
?? notes.md

$ git diff --cached --stat
 rota.md | 1 -
 1 file changed, 1 deletion(-)

$ git log --oneline -1
e6009fa Add Wednesday

$ git reset --hard HEAD~1 -- rota.md
fatal: Cannot do hard reset with paths.

$ git reset -q HEAD -- rota.md

$ git status --short
 M loaves.md
 M rota.md
?? notes.md

$ cd ..
```

`git reset -- loaves.md` unstaged one file. `git reset` with no arguments at all did it for everything, which is the fastest way to empty the index without losing anything, and also the command that puts `notes.md` back to untracked after an `add -A`.

Then `git reset HEAD~1 -- rota.md` took the index entry for one path from the older commit while the branch stayed where it was. That leaves `rota.md` as `MM`: against the index the file looks like it gained a line, and the index against the commit looks like it lost one. It is how you stage a revert of a single file without touching anything else.

Two details. The report after each run lists every unstaged path in the repository, not only the ones you named, so do not read it as a list of what the command changed. And there is no `--hard` with paths: the mode flags are about the branch and the worktree as a whole, so Git refuses the combination outright.

## Undoing a reset

A reset that moved the branch writes the old tip to `ORIG_HEAD` and leaves a reflog entry, so the commits are never actually lost.

```console runnable
$ cp -r yard undo

$ cd undo

$ git reset --hard HEAD~2
HEAD is now at 538f299 Post the rota

$ git log --oneline
538f299 Post the rota

$ git status --short
?? notes.md

$ git log --oneline -1 ORIG_HEAD
e6009fa Add Wednesday

$ git reflog -4
538f299 HEAD@{0}: reset: moving to HEAD~2
e6009fa HEAD@{1}: commit: Add Wednesday
4060c9f HEAD@{2}: commit: Add Tuesday and the loaves
538f299 HEAD@{3}: commit (initial): Post the rota

$ git reset --hard ORIG_HEAD
HEAD is now at e6009fa Add Wednesday

$ git log --oneline
e6009fa Add Wednesday
4060c9f Add Tuesday and the loaves
538f299 Post the rota

$ git status --short
?? notes.md

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker

$ cd ..
```

Two commits were dropped by the reset and both came back from one `git reset --hard ORIG_HEAD`. The reflog shows the whole sequence, with the reset itself recorded as a move.

What did not come back is the work in progress. The staged Rye line and the unstaged Thursday line went into the first `--hard` and no ref ever pointed at them, so there was nothing to bring back. `ORIG_HEAD` restores commits, not edits. That is the real reason `--hard` deserves respect: committed work is recoverable, uncommitted work is not.

`ORIG_HEAD` is also written by merge, rebase and pull, and it only remembers one step. The reflog remembers the rest, which is the subject of a later lesson in this module.

## Backing out of a merge

`git reset --merge` with no commit resets to `HEAD`, and that has a specific use: it is how you walk away from a merge that stopped on a conflict.

```console runnable
$ cp -r yard mergeabort

$ cd mergeabort

$ git reset --hard
HEAD is now at e6009fa Add Wednesday

$ git switch -c night HEAD~1
Switched to a new branch 'night'

$ printf 'Monday: Day Baker\nTuesday: Night Baker\n' > rota.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -a -m 'Put the night shift on Tuesday'

$ git switch main
Switched to branch 'main'

$ git merge night
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
UU rota.md
?? notes.md

$ cat .git/MERGE_HEAD
100579a8d99241475543ea050581c6d4ee7443d2

$ git reset --merge

$ git status --short
?? notes.md

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker

$ git log --oneline -1
e6009fa Add Wednesday

$ cd ..
```

The conflicted `rota.md` and the `MERGE_HEAD` file that marked the merge as in progress are both gone, the branch never moved, and `notes.md` was not touched. `git merge --abort` is the spelling to prefer today and does exactly this; `git reset --merge` is the older one, and knowing it is the same thing explains why the mode is called `--merge`.

## Where that leaves things

```console runnable
$ ls
hard
keep
keep-changed
merge
merge-staged
mergeabort
mixed
paths
soft
undo
yard

$ git -C yard status --short
M  loaves.md
 M rota.md
?? notes.md

$ git -C yard log --oneline -1
e6009fa Add Wednesday
```

Ten copies, each showing what one mode did, and the original still holding the state they all started from. The copies cost nothing and they are the only safe way to find out what a reset will do to a repository you care about.

## What to remember

`git reset <commit>` moves the branch. The mode decides how much comes with it: `--soft` nothing, `--mixed` the index, `--hard` the index and your files.

`--mixed` is the default.

`--hard` discards staged and unstaged changes with no warning, and leaves untracked files alone.

`--merge` keeps unstaged changes and discards staged ones. `--keep` keeps both and aborts rather than overwrite anything you have changed.

`git reset -- <path>` sets index entries from a commit and never moves the branch. `git reset` alone unstages everything. There is no `--hard` with paths.

A reset writes `ORIG_HEAD` and a reflog entry, so `git reset --hard ORIG_HEAD` undoes it — but only the commits. Uncommitted work that a `--hard` removed was never recorded anywhere.

`git reset --merge` with no commit abandons a conflicted merge, which is what `git merge --abort` does.

Where the commits a reset leaves behind actually live, and how refs and reflogs are stored, is [[refs-and-storage]]. Picking individual paths and hunks out of an old commit is the next lesson in this module. Removing untracked files is `git clean`, a separate command precisely because reset never touches them, and it has its own lesson back in [[everyday-git]].

```quiz
id: reset-default-mode
question: "You run git reset HEAD~1 with no mode flag. What happens to your edited, unstaged files?"
options:
  - text: "Nothing: --mixed is the default, and it moves the branch and the index but never the worktree"
    correct: true
  - "They are reverted to the older commit, because --hard is the default"
  - "They are staged, because --soft is the default"
  - "Git refuses to run until the tree is clean"
explain: "--mixed moves the branch and rewrites the index to match. Your files are left exactly as they are, which is why everything that was staged is reported as unstaged afterwards."
```

```quiz
id: reset-soft-staged
question: "After git reset --soft HEAD~1, where is the change that was in the commit you stepped off?"
options:
  - text: "Staged: the index was not touched, so it still contains that change"
    correct: true
  - "Gone, unless it is recovered from the reflog"
  - "Unstaged, as a modification in the worktree"
  - "In a stash entry created by the reset"
explain: "--soft moves only the branch. The index keeps what it had, which was the content of the commit you just left, so that content is now a staged change relative to the new HEAD."
```

```quiz
id: reset-merge-vs-keep
question: "You have one staged change. Both --merge and --keep can move the branch. What is the difference?"
options:
  - text: "--merge resets the index and the staged change is lost; --keep leaves the change in your file as an unstaged edit"
    correct: true
  - "--merge aborts and --keep runs"
  - "There is none: both keep staged changes"
  - "--keep stashes the change and --merge commits it"
explain: "--merge preserves only the difference between the index and the worktree, so a change that is staged and identical in both is not preserved at all. --keep counts any change you made as local work and keeps it."
```

```quiz
id: reset-orig-head
question: "A --hard reset threw away two commits and an uncommitted edit. git reset --hard ORIG_HEAD recovers what?"
options:
  - text: "The two commits. The uncommitted edit was never recorded, so nothing can bring it back"
    correct: true
  - "Both, because ORIG_HEAD snapshots the worktree as well"
  - "Neither, because ORIG_HEAD is only set by merge and rebase"
  - "The edit only, since the commits are still on the branch"
explain: "ORIG_HEAD is a ref: it names the commit the branch was on. Commits are objects and survive; an edit that was only in the index or the worktree was never an object that a ref could name."
```

```task
id: reset-undo-the-commit
title: Put a commit back into the staging area
goal: |
  `~/lab/undo-and-recovery/early/yard` has four commits. The last one, `Pencil in Thursday`, went in too early: the Thursday line is a guess and should go out with the rest of the week, in one commit.

  Move the branch back one commit so that the change is staged again, exactly as the commit had it, and ready to be committed with more work later.

  Nothing in the files may change, and nothing may end up unstaged.
hints:
  - 'One of the three modes moves the branch and nothing else.'
  - 'git diff --cached shows what is staged after you have tried it.'
  - 'HEAD~1 is the commit before the current one.'
setup: |
  RESET_DIR=/home/learner/lab/undo-and-recovery/early
  RESET_SHAPE=committed
  @include shared/reset-start.sh
checks:
  - name: The branch is back one commit
    run: cd /home/learner/lab/undo-and-recovery/early/yard && git log --format=%s -1 && git rev-list --count HEAD
    expect: |
      Add Wednesday
      3
  - name: The change is staged, whole
    run: cd /home/learner/lab/undo-and-recovery/early/yard && cat rota.md && git diff --cached --name-only
    expect: |
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker
      Thursday: ?
      rota.md
  - name: Nothing is unstaged and the note is still untracked
    run: cd /home/learner/lab/undo-and-recovery/early/yard && git status --short
    expect: |
      M  rota.md
      ?? notes.md
solution: |
  cd /home/learner/lab/undo-and-recovery/early/yard
  git log --oneline
  git reset --soft HEAD~1
  git status --short
  git diff --cached --stat
```

```task
id: reset-unstage-one-file
title: Unstage one file out of two
goal: |
  In `~/lab/undo-and-recovery/both/yard` two files are staged: the Rye line in `loaves.md` and the Thursday line in `rota.md`.

  The rota change is ready to commit. The loaves change is not — it should stay in the file but come out of the staging area.

  Take `loaves.md` out of the index without moving the branch and without changing a single file.
hints:
  - 'Given paths, git reset works on the index and leaves the branch alone.'
  - 'Naming the file is enough; the commit defaults to HEAD.'
  - 'Nothing here needs a mode flag.'
setup: |
  RESET_DIR=/home/learner/lab/undo-and-recovery/both
  RESET_SHAPE=staged
  @include shared/reset-start.sh
checks:
  - name: Only the rota is staged now
    run: cd /home/learner/lab/undo-and-recovery/both/yard && git rev-list --count HEAD && git status --short
    expect: |
      3
       M loaves.md
      M  rota.md
      ?? notes.md
  - name: The branch did not move and the file kept its line
    run: cd /home/learner/lab/undo-and-recovery/both/yard && git log --format=%s -1 && git rev-list --count HEAD && cat loaves.md && git diff --name-only
    expect: |
      Add Wednesday
      3
      White: 40
      Rye: 12
      loaves.md
  - name: The staged list is the rota alone
    run: cd /home/learner/lab/undo-and-recovery/both/yard && git diff --cached --name-only
    expect: |
      rota.md
solution: |
  cd /home/learner/lab/undo-and-recovery/both/yard
  git status --short
  git reset -- loaves.md
  git status --short
```

```task
id: reset-keep-your-edits
title: Step back a commit without losing the edit
goal: |
  `~/lab/undo-and-recovery/careful/yard` is on `Add Wednesday`, and the Rye line in `loaves.md` is staged. The Wednesday commit turned out to be wrong and the branch has to go back one commit — but the Rye line is real work and has to survive.

  Move the branch back to `Add Tuesday and the loaves` with the mode that keeps what you have changed and would have refused rather than overwrite it.

  Afterwards the Rye line must still be in the file, and the rota must be as the older commit recorded it.
hints:
  - 'Two modes can move the branch with work in progress. One of them would delete a staged change.'
  - 'The one you want aborts rather than overwrite anything you have edited.'
  - 'The Rye line ends up as an unstaged change, which is the mode doing its job.'
setup: |
  RESET_DIR=/home/learner/lab/undo-and-recovery/careful
  RESET_SHAPE=tidy
  @include shared/reset-start.sh
checks:
  - name: The branch moved back
    run: cd /home/learner/lab/undo-and-recovery/careful/yard && git log --format=%s -1 && git rev-list --count HEAD
    expect: |
      Add Tuesday and the loaves
      2
  - name: The edit survived, out of the index
    run: cd /home/learner/lab/undo-and-recovery/careful/yard && cat loaves.md && git status --short
    expect: |
      White: 40
      Rye: 12
       M loaves.md
      ?? notes.md
  - name: The rota is as the older commit left it
    run: cd /home/learner/lab/undo-and-recovery/careful/yard && cat rota.md && git diff --cached --name-only && git rev-list --count HEAD
    expect: |
      Monday: Day Baker
      Tuesday: Day Baker
      2
solution: |
  cd /home/learner/lab/undo-and-recovery/careful/yard
  git status --short
  git reset --keep HEAD~1
  git status --short
  cat loaves.md
```

```task
id: reset-back-out-of-the-merge
title: Walk away from a conflicted merge
goal: |
  In `~/lab/undo-and-recovery/stuck/yard` a merge of the `night` branch stopped on a conflict in `rota.md`, and the merge is still in progress.

  Back out of it with a single `git reset`, so that the branch, the index and the files are exactly as they were before the merge was started.

  `notes.md` is not part of the merge and must still be sitting there untracked afterwards.
hints:
  - 'With no commit given, git reset resets to HEAD.'
  - 'The mode that clears a half-finished merge is named after it.'
  - 'A finished cleanup leaves no .git/MERGE_HEAD behind.'
setup: |
  RESET_DIR=/home/learner/lab/undo-and-recovery/stuck
  RESET_SHAPE=conflicted
  @include shared/reset-start.sh
checks:
  - name: Nothing is in conflict any more
    run: cd /home/learner/lab/undo-and-recovery/stuck/yard && git status --short
    expect: |
      ?? notes.md
  - name: The merge state is gone
    run: "cd /home/learner/lab/undo-and-recovery/stuck/yard && { test -e .git/MERGE_HEAD || echo 'the merge state is gone'; } && git rev-list --count HEAD"
    expect: |
      the merge state is gone
      3
  - name: The file is the committed one, with no markers
    run: cd /home/learner/lab/undo-and-recovery/stuck/yard && cat rota.md && git log --format=%s -1
    expect: |
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker
      Add Wednesday
solution: |
  cd /home/learner/lab/undo-and-recovery/stuck/yard
  git status --short
  git reset --merge
  git status --short
  cat rota.md
```
