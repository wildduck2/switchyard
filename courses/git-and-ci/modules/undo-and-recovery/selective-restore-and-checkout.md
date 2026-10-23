---
id: selective-restore-and-checkout
title: Selective restore and legacy checkout
summary: "git restore takes files back to a known state, and three options decide the whole of its behaviour: --worktree and --staged choose which copy it rewrites, and --source chooses where the content comes from. This lesson walks all of them, recovers a file a commit deleted, keeps one hunk and drops another with -p, and shows what git checkout does differently — including the trap that made restore necessary."
minutes: 45
objectives:
  - "Rewrite the worktree copy of a file from the index with git restore"
  - "Unstage a file with git restore --staged and reset both copies with --staged --worktree"
  - "Take a file from an older commit with git restore --source and say what it leaves alone"
  - "Bring back a file that a commit deleted"
  - "Keep one hunk and discard another with git restore -p"
  - "Explain overlay and no-overlay mode, and why git checkout <path> is ambiguous where restore is not"
sources:
  - title: "git-restore"
    url: https://git-scm.com/docs/git-restore
  - title: "git-checkout, the path form"
    url: https://git-scm.com/docs/git-checkout#Documentation/git-checkout.txt-emgitcheckoutem-p--patchlttree-ishgt--ltpathspecgt82308203
resources:
  - title: "git-restore, overlay mode"
    url: https://git-scm.com/docs/git-restore#Documentation/git-restore.txt---overlay
    kind: reference
    note: "The one option whose default differs between restore and checkout, and what it does to files missing from the source."
---

## One command, three questions

`git restore` answers three questions and nothing else. Which copy of the file is being rewritten: the one in your worktree, the one in the index, or both? Where does the content come from? And which paths?

The defaults are `--worktree` and, when no `--source` is given, the index. So `git restore <path>` means: rewrite my file from the index, which is how you throw away an edit you have not staged.

The lab has three commits. The last one deleted a file, so there is something to recover later, and there is work in progress in two more: a staged change in `loaves.md` and two unstaged ones in `rota.md`.

```console runnable
$ mkdir -p ~/lab/undo-and-recovery/restore

$ cd ~/lab/undo-and-recovery/restore

$ git init -q -b main yard

$ cd yard

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker\nThursday: Day Baker\nFriday: Day Baker\nSaturday: Day Baker\nSunday: closed\nNight shift: nobody\nOven check: Monday\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Post the rota'

$ printf 'White: 40\n' > loaves.md

$ printf 'Closed on Sundays\n' > sign.md

$ git add loaves.md sign.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the loaves and the sign'

$ printf 'Monday: Night Baker\nTuesday: Day Baker\nWednesday: Day Baker\nThursday: Day Baker\nFriday: Day Baker\nSaturday: Day Baker\nSunday: closed\nNight shift: Monday only\nOven check: Monday\n' > rota.md

$ git rm -q sign.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Put the night shift on Monday and take the sign down'

$ printf 'White: 40\nRye: 12\n' > loaves.md

$ git add loaves.md

$ printf 'Monday: Night Baker and a trainee\nTuesday: Day Baker\nWednesday: Day Baker\nThursday: Day Baker\nFriday: Day Baker\nSaturday: Day Baker\nSunday: closed\nNight shift: Monday only\nOven check: Friday\n' > rota.md

$ git log --oneline
7a0e1f8 Put the night shift on Monday and take the sign down
e4dae97 Add the loaves and the sign
2383608 Post the rota

$ git status --short
M  loaves.md
 M rota.md

$ ls
loaves.md
rota.md

$ git diff --stat
 rota.md | 4 ++--
 1 file changed, 2 insertions(+), 2 deletions(-)

$ cd ..
```

`M ` is staged, ` M` is unstaged, and the two edits in `rota.md` are at the top and the bottom of the file, which will matter when we come to hunks.

## Rewriting the file from the index

```console runnable
$ cp -r yard edits

$ cd edits

$ git status --short
M  loaves.md
 M rota.md

$ git restore rota.md

$ git status --short
M  loaves.md

$ head -1 rota.md
Monday: Night Baker

$ tail -1 rota.md
Oven check: Monday

$ git restore --staged loaves.md

$ git status --short
 M loaves.md

$ cat loaves.md
White: 40
Rye: 12

$ git restore
fatal: you must specify path(s) to restore

$ git restore nosuch.md
error: pathspec 'nosuch.md' did not match any file(s) known to git

$ cd ..
```

Both unstaged edits went, because `git restore rota.md` rewrote the whole file from the index and the index still held the committed version. The staged change in `loaves.md` was not touched: `restore` only looks at the paths you give it.

`git restore --staged loaves.md` then rewrote the index entry from `HEAD`, which is what unstaging is. The file itself still has the Rye line — the change moved out of the index and stayed in the worktree, and the status line moved from the first column to the second.

The two errors are worth meeting now. `git restore` with no paths refuses: unlike `reset`, it has no whole-tree default. And a path it does not know about is an error, not a silent success.

## Rewriting both copies

```console runnable
$ cp -r yard clean

$ cd clean

$ git status --short
M  loaves.md
 M rota.md

$ git restore --staged --worktree loaves.md

$ git status --short
 M rota.md

$ cat loaves.md
White: 40

$ cd ..
```

`--staged --worktree` together take both copies back to `HEAD`. This is the one-file equivalent of `git reset --hard` from the previous lesson, with the same warning attached: the Rye line was never committed, so nothing can bring it back.

## Taking content from a commit

`--source=<commit>` changes where the content comes from. On its own it still only rewrites the worktree.

```console runnable
$ cp -r yard older

$ cd older

$ git restore --source=HEAD~1 rota.md

$ git status --short
M  loaves.md
 M rota.md

$ head -1 rota.md
Monday: Day Baker

$ git diff --cached --name-only
loaves.md

$ git restore --source=HEAD~1 --staged --worktree rota.md

$ git status --short
M  loaves.md
M  rota.md

$ git diff --cached --stat
 loaves.md | 1 +
 rota.md   | 4 ++--
 2 files changed, 3 insertions(+), 2 deletions(-)

$ cd ..
```

The first run put the older version of `rota.md` in the file and left the index alone, so the file now differs from the index and shows as unstaged. The staged list still has only `loaves.md` in it.

The second run added `--staged --worktree`, so both copies came from the older commit. Now `rota.md` is a staged change: the index differs from `HEAD` by four lines, two removed and two added, which is the Monday line and the night-shift line going back to how they were.

That combination — `--source`, `--staged`, `--worktree` — is the one to remember. It is how you take one file back to how it looked at any commit, ready to be committed as a correction.

## Bringing back a deleted file

A file that a commit deleted is not gone. It is in every commit before that one, and `--source` can reach it.

```console runnable
$ cp -r yard sign

$ cd sign

$ ls
loaves.md
rota.md

$ git log --oneline --diff-filter=D -- sign.md
7a0e1f8 Put the night shift on Monday and take the sign down

$ git show --stat --oneline HEAD
7a0e1f8 Put the night shift on Monday and take the sign down
 rota.md | 4 ++--
 sign.md | 1 -
 2 files changed, 2 insertions(+), 3 deletions(-)

$ git restore --source=HEAD~1 sign.md

$ git status --short
M  loaves.md
 M rota.md
?? sign.md

$ cat sign.md
Closed on Sundays

$ git restore --source=HEAD~1 --staged --worktree sign.md

$ git status --short
M  loaves.md
 M rota.md
A  sign.md

$ cd ..
```

`git log --diff-filter=D -- <path>` is how you find the commit that removed it: the filter selects commits where that path was deleted. Then the commit before it still has the file.

Restoring with `--source` alone brought the file back as an untracked file, because only the worktree was written. Adding `--staged --worktree` put it in the index too, where it shows as `A ` — an addition, ready to commit.

## Keeping one hunk and dropping the other

`-p` turns any of these into a per-hunk review, exactly like `git add -p`.

```console runnable
$ cp -r yard hunks

$ cd hunks

$ git diff
diff --git a/rota.md b/rota.md
index c49ed1b..4638f7f 100644
--- a/rota.md
+++ b/rota.md
@@ -1,4 +1,4 @@
-Monday: Night Baker
+Monday: Night Baker and a trainee
 Tuesday: Day Baker
 Wednesday: Day Baker
 Thursday: Day Baker
@@ -6,4 +6,4 @@ Friday: Day Baker
 Saturday: Day Baker
 Sunday: closed
 Night shift: Monday only
-Oven check: Monday
+Oven check: Friday

$ printf 'n\ny\n' | git restore -p rota.md
diff --git a/rota.md b/rota.md
index c49ed1b..4638f7f 100644
--- a/rota.md
+++ b/rota.md
@@ -1,4 +1,4 @@
-Monday: Night Baker
+Monday: Night Baker and a trainee
 Tuesday: Day Baker
 Wednesday: Day Baker
 Thursday: Day Baker
(1/2) Discard this hunk from worktree [y,n,q,a,d,k,K,j,J,g,/,e,p,P,?]? @@ -6,4 +6,4 @@ Friday: Day Baker
 Saturday: Day Baker
 Sunday: closed
 Night shift: Monday only
-Oven check: Monday
+Oven check: Friday
(2/2) Discard this hunk from worktree [y,n,q,a,d,K,J,g,/,e,p,P,?]? 

$ git diff --stat
 rota.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ head -1 rota.md
Monday: Night Baker and a trainee

$ tail -1 rota.md
Oven check: Monday

$ printf 'n\n' | git restore --staged -p loaves.md
diff --git a/loaves.md b/loaves.md
index cefe73a..2194cc0 100644
--- a/loaves.md
+++ b/loaves.md
@@ -1 +1,2 @@
 White: 40
+Rye: 12
(1/1) Unstage this hunk [y,n,q,a,d,e,p,P,?]? 

$ git status --short
M  loaves.md
 M rota.md

$ cd ..
```

The two edits in `rota.md` are far enough apart to be two hunks, each with its own `@@` header. The answers were supplied through a pipe so this transcript is reproducible; you would type them. `n` kept the first hunk, `y` discarded the second, and the file ended up with the trainee on Monday and the oven check back on Monday as committed.

The question the prompt asks changes with the options. With no options it is about discarding from the worktree. With `--staged` it is about unstaging, and answering `n` left the Rye line staged exactly as it was. With `--source` it becomes a question about applying content from that commit.

## Overlay, and what happens to files the source does not have

Give `restore` a whole directory and one more difference appears. By default `git restore` works in no-overlay mode: files that are tracked now but absent from the source are deleted.

```console runnable
$ cp -r yard sweep

$ cd sweep

$ git restore --source=HEAD~2 .

$ git status --short
MD loaves.md
 M rota.md

$ ls
rota.md

$ cd ..

$ cp -r yard sweep-checkout

$ cd sweep-checkout

$ git checkout HEAD~2 -- .

$ git status --short
M  loaves.md
M  rota.md

$ ls
loaves.md
rota.md

$ cd ..
```

`git restore --source=HEAD~2 .` took the worktree back to the first commit, which did not have `loaves.md` yet, so the file was removed from the worktree — `MD` means the index still has a change for it while the file itself is gone.

`git checkout HEAD~2 -- .` with the same source did not remove anything. Checkout's path form works in overlay mode: it writes the files the source has and leaves everything else alone. It also wrote both copies, index and worktree, which is the other difference — checkout's path form has no `--staged`, it always does both.

Neither default is wrong, but they are opposite, and a tree restore is the case where it matters.

## The legacy spelling, and the reason restore exists

Everything above can be spelled with `git checkout`. `git checkout -- <path>` is the old `git restore <path>`, and `git checkout <commit> -- <path>` is the old `git restore --source=<commit> --staged --worktree <path>`.

```console runnable
$ cp -r yard legacy

$ cd legacy

$ git checkout -- rota.md

$ git status --short
M  loaves.md

$ git checkout HEAD~1 -- rota.md

$ git status --short
M  loaves.md
M  rota.md

$ git diff --cached --stat
 loaves.md | 1 +
 rota.md   | 4 ++--
 2 files changed, 3 insertions(+), 2 deletions(-)

$ git switch -c rota.md
Switched to a new branch 'rota.md'

$ git switch main
Switched to branch 'main'
M	loaves.md
M	rota.md

$ git checkout rota.md
Switched to branch 'rota.md'
M	loaves.md
M	rota.md

$ git branch --show-current
rota.md

$ git restore rota.md

$ git branch --show-current
rota.md

$ git status --short
M  loaves.md
M  rota.md

$ git switch -q main

$ git branch -v
* main    7a0e1f8 Put the night shift on Monday and take the sign down
  rota.md 7a0e1f8 Put the night shift on Monday and take the sign down

$ cd ..
```

Then the trap. A branch and a file can have the same name, and `git checkout <name>` has to guess which one you meant. It guessed the branch: no file was restored, the branch was switched, and the carried-over modifications were listed as if nothing unusual had happened. Only `git checkout -- <name>`, with the separator, is unambiguous.

`git restore` cannot make that mistake. It only ever takes paths, so a branch of the same name is irrelevant — the last `git restore rota.md` rewrote the file and left the branch exactly where it was. That is why `restore` and `switch` were split out of `checkout` in the first place.

## Where that leaves things

```console runnable
$ ls
clean
edits
hunks
legacy
older
sign
sweep
sweep-checkout
yard

$ git -C yard status --short
M  loaves.md
 M rota.md

$ git -C yard log --oneline -1
7a0e1f8 Put the night shift on Monday and take the sign down
```

Eight copies, one per experiment, and the original untouched. The repository you care about never had to be the one you tried things on.

## What to remember

`git restore <path>` rewrites your file from the index. `--staged` rewrites the index entry from `HEAD`. `--staged --worktree` does both, and that pair discards the change for good.

`--source=<commit>` changes where the content comes from, and on its own still writes only the worktree. `--source=<commit> --staged --worktree <path>` is how you take one file back to an old version, staged and ready to commit.

A file deleted by a commit is still in the commit before it. `git log --diff-filter=D -- <path>` finds the commit that removed it.

`-p` reviews hunk by hunk, and the question it asks depends on which copies you are restoring.

`git restore` is no-overlay by default: a whole-tree restore removes tracked files the source does not have. `git checkout <commit> -- <path>` is overlay and writes both copies.

`git checkout <name>` is ambiguous when a branch and a file share a name, and it prefers the branch. `git restore` and `git switch` exist so that you never have to think about it.

Moving the branch itself, and the three depths a reset can reach, is the previous lesson. Finding the commits and blobs that no file and no branch names any more is the rest of this module, and where they are stored is [[refs-and-storage]].

```quiz
id: restore-default-target
question: "What does git restore rota.md do?"
options:
  - text: "Rewrites the file in your worktree from the index, discarding unstaged edits"
    correct: true
  - "Rewrites both the index entry and the file from HEAD"
  - "Unstages the file, leaving your edits in place"
  - "Restores the file as it was in the previous commit"
explain: "The defaults are --worktree for the target and the index for the source. Both of the other behaviours need an option: --staged for the index, --source for a commit."
```

```quiz
id: restore-source-only
question: "git restore --source=HEAD~1 rota.md, with no other options. What is staged afterwards?"
options:
  - text: "Nothing new: only the worktree was written, so the file now differs from the index"
    correct: true
  - "The old version, because --source implies --staged"
  - "Nothing, and the file is unchanged too, because --source needs --worktree"
  - "The whole file as a deletion followed by an addition"
explain: "--source only answers where the content comes from. The target is still the default --worktree, so the index is untouched and the restored content shows up as an unstaged change."
```

```quiz
id: restore-deleted-file
question: "A commit deleted sign.md. How do you get it back, staged for the next commit?"
options:
  - text: "git restore --source=HEAD~1 --staged --worktree sign.md"
    correct: true
  - "git restore sign.md, because the index still has it"
  - "git restore --staged sign.md"
  - "It cannot be restored; the commit has to be reverted"
explain: "The index and HEAD both agree the file is gone, so the content has to come from a commit that still has it. Writing both copies puts the file back on disk and stages the addition."
```

```quiz
id: restore-overlay
question: "You run git restore --source=HEAD~2 . in a tree that has a file added after HEAD~2. What happens to that file?"
options:
  - text: "It is deleted from the worktree: restore is no-overlay by default"
    correct: true
  - "It is left alone, because restore never deletes files"
  - "It is deleted and the deletion is staged as well"
  - "Git refuses the restore until the file is removed"
explain: "No-overlay mode makes the restored paths match the source exactly, so a tracked file the source does not have is removed. git checkout <commit> -- . is overlay and would have left it."
```

```task
id: restore-drop-the-worktree-edit
title: Throw away an edit you have not staged
goal: |
  `~/lab/undo-and-recovery/edits/yard` has a staged change in `loaves.md` and two unstaged edits in `rota.md`.

  The rota edits were a mistake. Put `rota.md` back to the version the index holds, and leave the staged loaves change exactly where it is.
hints:
  - 'The default source for git restore is the index.'
  - 'Name the path; a restore with no path is refused.'
  - 'git status --short shows staged in the first column and unstaged in the second.'
setup: |
  RESTORE_DIR=/home/learner/lab/undo-and-recovery/edits
  @include shared/restore-start.sh
checks:
  - name: Only the staged change is left
    run: cd /home/learner/lab/undo-and-recovery/edits/yard && git status --short
    expect: |
      M  loaves.md
  - name: The file is the committed version again
    run: cd /home/learner/lab/undo-and-recovery/edits/yard && head -1 rota.md && tail -1 rota.md
    expect: |
      Monday: Night Baker
      Oven check: Monday
  - name: The loaves change is untouched
    run: cd /home/learner/lab/undo-and-recovery/edits/yard && git diff --cached --name-only && git diff --name-only && cat loaves.md
    expect: |
      loaves.md
      White: 40
      Rye: 12
solution: |
  cd /home/learner/lab/undo-and-recovery/edits/yard
  git status --short
  git restore rota.md
  git status --short
```

```task
id: restore-put-the-file-back
title: Reset one file in both places
goal: |
  In `~/lab/undo-and-recovery/both-copies/yard` the rota has been edited twice: the Monday line is staged and the oven check at the bottom is not. The whole lot was a bad idea.

  Put `rota.md` back to exactly what the last commit holds, in the index and in the file, with one command.

  `loaves.md` is a separate piece of work and must still be staged afterwards.
hints:
  - 'Two options pick which copies get rewritten, and they can be given together.'
  - 'With no --source, the content for the index comes from HEAD.'
  - 'rota.md should disappear from git status entirely.'
setup: |
  RESTORE_DIR=/home/learner/lab/undo-and-recovery/both-copies
  RESTORE_SHAPE=staged
  @include shared/restore-start.sh
checks:
  - name: The rota is out of the status altogether
    run: cd /home/learner/lab/undo-and-recovery/both-copies/yard && git status --short
    expect: |
      M  loaves.md
  - name: Both edits are gone from the file
    run: cd /home/learner/lab/undo-and-recovery/both-copies/yard && head -1 rota.md && tail -1 rota.md
    expect: |
      Monday: Night Baker
      Oven check: Monday
  - name: The staged list is the loaves alone
    run: cd /home/learner/lab/undo-and-recovery/both-copies/yard && git diff --cached --name-only && cat loaves.md
    expect: |
      loaves.md
      White: 40
      Rye: 12
solution: |
  cd /home/learner/lab/undo-and-recovery/both-copies/yard
  git status --short
  git restore --staged --worktree rota.md
  git status --short
```

```task
id: restore-bring-the-sign-back
title: Bring back a file the last commit deleted
goal: |
  The last commit in `~/lab/undo-and-recovery/sign/yard` took `sign.md` down along with its rota change. Taking the sign down was wrong.

  Bring `sign.md` back from the commit that still has it, with the file on disk and the addition already staged, ready to go into the next commit.

  Nothing else may change: the loaves stay staged, the rota edits stay unstaged, and the branch does not move.
hints:
  - 'git log --diff-filter=D -- sign.md names the commit that removed it.'
  - 'The content has to come from a commit, so --source is needed.'
  - 'Writing the worktree alone would leave the file untracked.'
setup: |
  RESTORE_DIR=/home/learner/lab/undo-and-recovery/sign
  @include shared/restore-start.sh
checks:
  - name: The file is back, with its line
    run: cd /home/learner/lab/undo-and-recovery/sign/yard && cat sign.md
    expect: |
      Closed on Sundays
  - name: It is staged as an addition and nothing else moved
    run: cd /home/learner/lab/undo-and-recovery/sign/yard && git status --short
    expect: |
      M  loaves.md
       M rota.md
      A  sign.md
  - name: The branch is where it was, with two files staged
    run: cd /home/learner/lab/undo-and-recovery/sign/yard && git log --format=%s -1 && git rev-list --count HEAD && git diff --cached --name-only
    expect: |
      Put the night shift on Monday and take the sign down
      3
      loaves.md
      sign.md
solution: |
  cd /home/learner/lab/undo-and-recovery/sign/yard
  git log --oneline --diff-filter=D -- sign.md
  git restore --source=HEAD~1 --staged --worktree sign.md
  git status --short
```

```task
id: restore-keep-one-hunk
title: Keep one hunk and discard the other
goal: |
  `~/lab/undo-and-recovery/hunks/yard` has two unstaged edits in `rota.md`: the trainee on the Monday line, which is wanted, and the oven check moved to Friday, which is not.

  Discard the oven check edit and keep the Monday one, without retyping either line.

  The staged loaves change must be left alone.
hints:
  - '-p reviews one hunk at a time and asks what to do with each.'
  - 'The question is about discarding, so the answer that keeps a hunk is n.'
  - "Answers can be piped in: printf 'n\\ny\\n' | git restore -p rota.md."
setup: |
  RESTORE_DIR=/home/learner/lab/undo-and-recovery/hunks
  @include shared/restore-start.sh
checks:
  - name: The Monday line stayed and the oven check went back
    run: cd /home/learner/lab/undo-and-recovery/hunks/yard && head -1 rota.md && tail -1 rota.md
    expect: |
      Monday: Night Baker and a trainee
      Oven check: Monday
  - name: One hunk of one file is left unstaged
    run: cd /home/learner/lab/undo-and-recovery/hunks/yard && git status --short && git diff --stat
    expect: |
      M  loaves.md
       M rota.md
       rota.md | 2 +-
       1 file changed, 1 insertion(+), 1 deletion(-)
  - name: The loaves are still staged, untouched
    run: cd /home/learner/lab/undo-and-recovery/hunks/yard && git diff --cached --name-only && sed -n '1p;9p' rota.md
    expect: |
      loaves.md
      Monday: Night Baker and a trainee
      Oven check: Monday
solution: |
  cd /home/learner/lab/undo-and-recovery/hunks/yard
  git diff
  printf 'n\ny\n' | git restore -p rota.md
  git diff --stat
```
