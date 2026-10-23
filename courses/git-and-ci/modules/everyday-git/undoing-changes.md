---
id: undoing-changes
title: Undoing changes
summary: "Four commands undo four different things. Discard a working edit with git restore, unstage with git restore --staged, move the branch while keeping your files with git reset --soft, and record the opposite of an old commit with git revert. See which of the three areas each one writes to, which results are recoverable, and which are not."
minutes: 35
objectives:
  - Discard an unstaged edit with git restore and recognize that the content is gone
  - Unstage a change with git restore --staged while keeping the edited file
  - Restore a file from an older commit with git restore --source
  - Distinguish git reset --soft, the default --mixed and --hard by what each one keeps
  - Recover from a reset with the reflog
  - Undo a recorded commit by adding its inverse with git revert
sources:
  - title: "Pro Git, 2.4 Undoing Things"
    url: https://git-scm.com/book/en/v2/Git-Basics-Undoing-Things
  - title: "Pro Git, 7.7 Reset Demystified"
    url: https://git-scm.com/book/en/v2/Git-Tools-Reset-Demystified
  - title: "git-restore"
    url: https://git-scm.com/docs/git-restore
  - title: "git-reset"
    url: https://git-scm.com/docs/git-reset
  - title: "git-revert"
    url: https://git-scm.com/docs/git-revert
resources:
  - title: "git-reset: examples"
    url: https://git-scm.com/docs/git-reset#_examples
    kind: reference
    note: "Git's own worked examples, including the tables showing what each mode does to the index and the working tree."
  - title: "gitrevisions"
    url: https://git-scm.com/docs/gitrevisions
    kind: reference
    note: "The full syntax for naming commits, including the reflog form HEAD@{1} this lesson uses to recover from a reset."
  - title: "git-reflog"
    url: https://git-scm.com/docs/git-reflog
    kind: reference
    note: "How long reflog entries live and the expiry settings that decide when a lost commit really is lost."
---

## Undo is four questions, not one

*Undo* in Git is never a single operation, because there are three places a change can be: the working file, the index and the commit. Before reaching for a command, answer one question — **which of those do I want to change?** — and the choice follows.

This lesson walks through the four commands that cover almost all day-to-day undoing, and ends with a table you can use as the lookup. Pro Git covers the same ground in [Undoing Things](https://git-scm.com/book/en/v2/Git-Basics-Undoing-Things), and its [Reset Demystified](https://git-scm.com/book/en/v2/Git-Tools-Reset-Demystified) chapter is the longer treatment of the hardest one.

Build three commits to work on:

```console runnable
$ mkdir -p ~/lab/everyday-git/undoing-changes

$ cd ~/lab/everyday-git/undoing-changes

$ git config set --global user.name "John Doe"

$ git config set --global user.email john@example.com

$ mkdir orders

$ cd orders

$ git init -b main -q

$ printf 'sourdough 12\nrye 8\nspelt 6\nbaguette 20\n' > recipes.txt

$ git add recipes.txt

$ git commit -q -m "Record the first order sheet"

$ printf 'olive 3\n' >> recipes.txt

$ git commit -q -a -m "Add the olive loaf"

$ printf 'sourdough,3.20\nrye,2.80\n' > prices.csv

$ git add prices.csv

$ git commit -q -m "Publish the first price list"

$ git log --oneline
583afc4 Publish the first price list
4c96e4e Add the olive loaf
6a1f381 Record the first order sheet
```

Three commits, and a clean working tree: a `git status --short` here prints nothing. The names will differ in your own repository.

## Discard an edit you have not staged

A wrong edit in the working file is the simplest case:

```console runnable
$ sed -i 's/^rye 8$/rye 80/' recipes.txt

$ git status --short
 M recipes.txt

$ git diff
diff --git a/recipes.txt b/recipes.txt
index 7982a4b..61d3ee5 100644
--- a/recipes.txt
+++ b/recipes.txt
@@ -1,5 +1,5 @@
 sourdough 12
-rye 8
+rye 80
 spelt 6
 baguette 20
 olive 3

$ git restore recipes.txt

$ git status --short

$ git diff

$ cat recipes.txt
sourdough 12
rye 8
spelt 6
baguette 20
olive 3
```

`sed -i` edits the file in place, turning the rye order into ten times itself. Status reports **` M recipes.txt`**, with the **M** in the second column: an unstaged working-tree change. The diff confirms the single line.

`git restore recipes.txt` copies the file's content from the index back over the working file, and prints nothing. Status and `git diff` are then both empty, and `cat` shows `rye 8` again.

That result is worth pausing on. The edit is **gone** — it was not in a commit, not in the index, and not in a stash, so Git has no copy of it. This is the one command in the lesson with no undo of its own, which is why it asks for a path rather than acting on everything by default. *Stashing* covers the way to set an unfinished edit aside instead of destroying it.

## Unstage, keeping the edit

Make the same edit, but stage it this time:

```console runnable
$ sed -i 's/^rye 8$/rye 80/' recipes.txt

$ git add recipes.txt

$ git status --short
M  recipes.txt

$ git restore --staged recipes.txt

$ git status --short
 M recipes.txt

$ cat recipes.txt
sourdough 12
rye 80
spelt 6
baguette 20
olive 3
```

Status shows **`M  recipes.txt`**, the letter in the first column, so the change is in the index.

`git restore --staged recipes.txt` copies this path from HEAD into the **index**, leaving the working file alone. The letter moves back to the second column, and `cat` proves the point: `rye 80` is still there. Nothing was destroyed; the change simply is not selected for the next commit any more.

The two commands differ only by where they write, and the option names say so: by default `restore` writes the **worktree**; `--staged` writes the index instead. Ask for both and you get both:

```console runnable
$ git add recipes.txt

$ git status --short
M  recipes.txt

$ git restore --staged --worktree recipes.txt

$ git status --short

$ cat recipes.txt
sourdough 12
rye 8
spelt 6
baguette 20
olive 3
```

`--staged --worktree` resets the index and the working file together, so the path matches HEAD in all three areas and status prints nothing. The `rye 80` edit is now destroyed, exactly as in the first example. Asking for both destinations also means accepting the destructive one.

```quiz
id: undo-restore-destinations
question: A file has a staged change and you run git restore --staged on it. What happens to the edited content?
options:
  - It is discarded from the working file as well
  - text: It stays in the working file; only the index entry goes back to HEAD
    correct: true
  - It is committed
  - Both the index and the working file are left unchanged
explain: restore writes to the destination you name. With --staged the destination is the index, so the working file keeps the edit and status reports it as unstaged.
```

## Take a file from an older commit

`restore` can take content from somewhere other than the index or HEAD:

```console runnable
$ git restore --source=HEAD~2 recipes.txt

$ git status --short
 M recipes.txt

$ cat recipes.txt
sourdough 12
rye 8
spelt 6
baguette 20

$ git show :recipes.txt
sourdough 12
rye 8
spelt 6
baguette 20
olive 3

$ git restore --source=HEAD --staged --worktree recipes.txt

$ git status --short
```

**`--source=HEAD~2`** names the commit to read from — here the first commit, two back from the tip. The working file loses its `olive 3` line, because that line did not exist yet in that commit, and status reports an unstaged modification.

`git show :recipes.txt` is the check that makes the scope clear: the **index** still holds the five-line version. With no `--staged`, `--source` affected only the working file. You are not on an old commit and the branch has not moved; one file in your working tree has old content, which is a perfectly ordinary state to be in while you compare.

The last command puts everything back by naming all three parts explicitly: read from `HEAD`, write to the index and the working tree.

## Move the branch instead of the file

The commands so far never touched history. `git reset` does: it moves the current branch to another commit, and takes an option saying how much else to bring along.

```console runnable
$ git reset --soft HEAD~1

$ git log --oneline
4c96e4e Add the olive loaf
6a1f381 Record the first order sheet

$ git status --short
A  prices.csv

$ git diff --cached --stat
 prices.csv | 2 ++
 1 file changed, 2 insertions(+)

$ ls
prices.csv
recipes.txt
```

`git reset --soft HEAD~1` moved `main` back one commit. The log has two entries instead of three: the third commit is no longer reachable from the branch.

Nothing else moved, and that is the point of `--soft`. The index still contains everything the removed commit had staged, so status reports **`A  prices.csv`** and `git diff --cached --stat` describes exactly the change that commit recorded. The file is still on disk. You are in the state you were in just before committing, which is what makes this the standard way to rewrite a commit from scratch: reset `--soft`, adjust, commit again.

The default mode keeps less:

```console runnable
$ git reset

$ git status --short
?? prices.csv

$ ls
prices.csv
recipes.txt

$ git log --oneline
4c96e4e Add the olive loaf
6a1f381 Record the first order sheet
```

`git reset` with no commit and no mode means `--mixed` against HEAD: reset the index, keep the working tree. `prices.csv` becomes **`??`**, untracked — the index no longer lists it, while the file itself is untouched on disk. The branch did not move this time, because no commit was named.

That is the mode behind the hint Git prints in a long status listing when it suggests unstaging a path. Here the two commands together have walked the removed commit all the way back out to an untracked file, without losing a byte of content.

Put the commit back, so the rest of the lesson has three again:

```console runnable
$ git add prices.csv

$ git commit -q -m "Publish the first price list"

$ git log --oneline
583afc4 Publish the first price list
4c96e4e Add the olive loaf
6a1f381 Record the first order sheet
```

The new commit happens to have the same name, `583afc4`, as the one reset removed. That is not luck: it has the same tree, the same parent, the same message, and the same author and timestamps down to the second, so it is the same content and therefore the same object. A commit made a minute later would have a different name.

## The mode that discards your work

`--hard` resets the index **and** the working tree:

```console runnable
$ sed -i 's/^spelt 6$/spelt 60/' recipes.txt

$ git status --short
 M recipes.txt

$ git reset --hard
HEAD is now at 583afc4 Publish the first price list

$ git status --short

$ cat recipes.txt
sourdough 12
rye 8
spelt 6
baguette 20
olive 3
```

With no commit named, `git reset --hard` resets to HEAD, and it prints the commit it ended on: **`HEAD is now at 583afc4 Publish the first price list`**. The spelt edit is gone from the working file, the same way `git restore` destroyed the rye edit. Any uncommitted change in a tracked file is lost when this runs, which is why it deserves the same caution as `rm`.

Naming a commit discards commits as well:

```console runnable
$ git reset --hard HEAD~1
HEAD is now at 4c96e4e Add the olive loaf

$ git log --oneline
4c96e4e Add the olive loaf
6a1f381 Record the first order sheet

$ ls
recipes.txt

$ git reflog -3
4c96e4e HEAD@{0}: reset: moving to HEAD~1
583afc4 HEAD@{1}: reset: moving to HEAD
583afc4 HEAD@{2}: commit: Publish the first price list

$ git reset --hard "HEAD@{1}"
HEAD is now at 583afc4 Publish the first price list

$ git log --oneline
583afc4 Publish the first price list
4c96e4e Add the olive loaf
6a1f381 Record the first order sheet

$ ls
prices.csv
recipes.txt
```

The branch moved back one commit and the working tree followed, so `ls` no longer lists `prices.csv`: the file is not on disk and is in no commit the branch can reach.

It is not lost, though. `git reflog -3` shows where HEAD has been, and **`HEAD@{1}`** is `583afc4`, the commit the branch was on before the reset. `git reset --hard "HEAD@{1}"` moves the branch back to it, and both the log and `ls` are restored.

The difference between the two losses in this section is worth stating plainly. A **committed** change survives a bad reset, because the commit object still exists and the reflog remembers its name. An **uncommitted** change does not: there is nothing to find. [[undo-and-recovery]] goes through the recovery tools in full, including finding a commit whose reflog entry has expired.

```quiz
id: undo-reset-modes
question: You run git reset --soft HEAD~1. What is true immediately afterwards?
options:
  - The files from that commit are deleted from disk
  - text: The branch points one commit back, and that commit's changes are staged in the index
    correct: true
  - The commit is replaced by an inverse commit
  - Only the working tree changed
explain: --soft moves the branch and stops. The index and working tree keep what they had, so the removed commit's content is staged and ready to commit again.
```

## Undo a commit by adding one

Everything above rewrites or discards. When a commit has already been shared, the honest undo is a new commit that reverses it:

```console runnable
$ git revert --no-edit HEAD
[main 8fb4570] Revert "Publish the first price list"
 Date: Mon Oct 19 20:05:00 2026 +0000
 1 file changed, 2 deletions(-)
 delete mode 100644 prices.csv

$ git log --oneline
8fb4570 Revert "Publish the first price list"
583afc4 Publish the first price list
4c96e4e Add the olive loaf
6a1f381 Record the first order sheet

$ ls
recipes.txt

$ git show --stat HEAD
commit 8fb45701fa5bcf3abbf62e1d6a5681a2b8576b82
Author: John Doe <john@example.com>
Date:   Mon Oct 19 20:05:00 2026 +0000

    Revert "Publish the first price list"
    
    This reverts commit 583afc41a2e45aefab5d82326f0d32da46f7c46a.

 prices.csv | 2 --
 1 file changed, 2 deletions(-)
```

`git revert HEAD` computes the inverse of a commit's change and commits it. `--no-edit` accepts the message Git composes instead of opening an editor.

Read the result carefully, because it is the opposite of a reset:

- **A fourth commit exists.** The log has four rows, and `583afc4` is still among them. History grew; nothing was removed.
- **The new commit's subject is `Revert "Publish the first price list"`**, quoting the subject it undoes, and its body says **`This reverts commit 583afc41...`** with the full name. Six months later that sentence is the explanation.
- **Its change is `prices.csv | 2 --`**, two deleted lines, and the summary line reported `delete mode 100644 prices.csv`. The effect on your files is the same as the hard reset's: `ls` no longer shows the file.
- **The `Date:` line** appears for the same reason it does after an amend: Git is reporting a date it carried rather than one it generated.

Because a revert is an ordinary commit, it can itself be reverted:

```console runnable
$ git revert --no-edit HEAD
[main af9db50] Reapply "Publish the first price list"
 Date: Mon Oct 19 20:05:00 2026 +0000
 1 file changed, 2 insertions(+)
 create mode 100644 prices.csv

$ git log --oneline
af9db50 Reapply "Publish the first price list"
8fb4570 Revert "Publish the first price list"
583afc4 Publish the first price list
4c96e4e Add the olive loaf
6a1f381 Record the first order sheet

$ ls
prices.csv
recipes.txt

$ git rev-list --count HEAD
5

$ git status --short
```

The new subject is **`Reapply "Publish the first price list"`**. Git recognizes that it is reverting a revert and names it for what it achieves, instead of nesting the word twice. The file is back, the count is five, and the working tree is clean.

Five commits to end where three did. That is the price of an undo that never contradicts a history someone else already has, and it is almost always the right trade once work is shared. [[rewriting-history]] covers the other choice and what it costs.

## The lookup table

| Command | Moves the branch | Changes the index | Changes working files | Recoverable |
| --- | --- | --- | --- | --- |
| `git restore <path>` | no | no | yes | no |
| `git restore --staged <path>` | no | yes | no | the edit is still in the file |
| `git restore --staged --worktree <path>` | no | yes | yes | no |
| `git restore --source=<commit> <path>` | no | only with `--staged` | yes, unless only `--staged` | yes, the commit still has it |
| `git reset --soft <commit>` | yes | no | no | yes, through the reflog |
| `git reset <commit>` | yes | yes | no | yes, through the reflog |
| `git reset --hard <commit>` | yes | yes | yes | commits yes, uncommitted edits no |
| `git revert <commit>` | yes, forward by one | yes | yes | yes, revert the revert |

Read it as the answer to *which areas do I want to change*, and note the pattern in the last column: everything that only moves a branch is recoverable, and everything that overwrites a working file is not.

```mistakes
- **Reaching for restore to unstage.** Plain `git restore` writes the working file and destroys the edit. Unstaging is `git restore --staged`, which keeps it.
- **Expecting reset --soft to change your files.** It moves the branch only. The content stays staged, which is what makes it the tool for redoing a commit.
- **Believing a hard reset loses commits.** The commits remain, and the reflog has their names. What a hard reset really loses is uncommitted work.
- **Using reset to undo a shared commit.** It removes the commit from your branch while everyone else still has it. Revert adds an inverse commit, which is the version of the undo they can also receive.
- **Thinking revert deletes the original commit.** It records the opposite change on top. Both commits stay in the history, which is the point.
- **Running git reset --hard to tidy up before looking at what is pending.** Check `git status` and `git diff` first; after the reset those edits cannot be recovered.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own three-commit repository.

```task
id: undo-unstage-and-discard
title: Keep one change and discard the other
goal: |
  The button below creates `~/lab/everyday-git/undoing-changes/pending`, where `recipes.txt` has a staged edit changing the rye line to `rye 80`, and `hours.txt` has an unstaged edit changing its line to `six until two`.

  Unstage the recipes edit without losing it, and discard the hours edit completely. Afterwards the recipes edit must still be in the working file but not in the index, `hours.txt` must read `seven until two` again, and no commit may be made.
setup: |
  UNDO_DIR=/home/learner/lab/everyday-git/undoing-changes/pending
  UNDO_SHAPE=edits
  @include shared/undo-start.sh
hints:
  - 'One command writes the index and one writes the working file; the option names say which.'
  - 'Check your work with `git status --short` before and after each command.'
  - 'Discarding is the destructive one, so be sure you are naming the right path.'
checks:
  - name: The recipes edit survives in the working file but not in the index
    run: cd /home/learner/lab/everyday-git/undoing-changes/pending && sed -n 2p recipes.txt && git show :recipes.txt | sed -n 2p
    expect: |
      rye 80
      rye 8
  - name: The hours edit is gone from both the file and the index
    run: cd /home/learner/lab/everyday-git/undoing-changes/pending && cat hours.txt && git show :hours.txt
    expect: |
      seven until two
      seven until two
  - name: Exactly one unstaged modification remains, with no new commit
    run: cd /home/learner/lab/everyday-git/undoing-changes/pending && git rev-list --count HEAD && git diff --name-only && git diff --cached --name-only && echo nothing-staged
    expect: |
      3
      recipes.txt
      nothing-staged
solution: |
  cd /home/learner/lab/everyday-git/undoing-changes/pending
  git status --short
  git restore --staged recipes.txt
  git restore hours.txt
  git status --short
```

```task
id: undo-redo-the-last-commit
title: Rebuild the last commit without changing the files
goal: |
  The prepared repository at `~/lab/everyday-git/undoing-changes/redo` has three commits, the last of which added `prices.csv` with the message `Publish the first price list`.

  Replace that last commit with one whose message is `Publish the opening price list`, built from exactly the same staged content, without editing any file and without using `--amend`. The repository must still have three commits and a clean working tree.
setup: |
  UNDO_DIR=/home/learner/lab/everyday-git/undoing-changes/redo
  UNDO_SHAPE=clean
  @include shared/undo-start.sh
hints:
  - 'One reset mode moves the branch while leaving the index exactly as the commit had it.'
  - 'After the reset, `git status --short` should show the file staged and ready to commit again.'
  - 'Then commit with the new message; no `git add` is needed.'
checks:
  - name: The last commit has the new message over the same two parents of history
    run: cd /home/learner/lab/everyday-git/undoing-changes/redo && git rev-list --count HEAD && git log -1 --format=%s && git log -1 --format=%s HEAD~1
    expect: |
      3
      Publish the opening price list
      Add the olive loaf
  - name: The replacement records the same snapshot and leaves a clean tree
    run: cd /home/learner/lab/everyday-git/undoing-changes/redo && git log -1 --format=%s && git ls-tree --name-only HEAD && git show HEAD:prices.csv && test -z "$(git status --porcelain)" && echo clean
    expect: |
      Publish the opening price list
      hours.txt
      prices.csv
      recipes.txt
      sourdough,3.20
      rye,2.80
      clean
  - name: The commit it replaced is still in the reflog
    run: cd /home/learner/lab/everyday-git/undoing-changes/redo && git log -1 --format=%s && git reflog --format=%gs | grep -q 'Publish the first price list' && echo still-in-reflog
    expect: |
      Publish the opening price list
      still-in-reflog
solution: |
  cd /home/learner/lab/everyday-git/undoing-changes/redo
  git reset --soft HEAD~1
  git status --short
  git commit -q -m 'Publish the opening price list'
  git log --oneline
```

```task
id: undo-revert-a-commit
title: Undo a commit without removing it
goal: |
  The prepared repository at `~/lab/everyday-git/undoing-changes/shared` has three commits. Treat the last one as already shared with other people.

  Undo the effect of the commit that added the olive loaf, so that `recipes.txt` has four lines again, using a command that adds to the history instead of rewriting it. Accept the message Git composes. All three original commits must still be reachable, and the working tree must be clean.
setup: |
  UNDO_DIR=/home/learner/lab/everyday-git/undoing-changes/shared
  UNDO_SHAPE=clean
  @include shared/undo-start.sh
hints:
  - 'The commit to undo is not the tip; name it with `HEAD~1`.'
  - 'An option accepts the composed message without opening an editor.'
  - 'The result should be a fourth commit whose subject quotes the one it undoes.'
checks:
  - name: The olive line is gone from the current snapshot
    run: cd /home/learner/lab/everyday-git/undoing-changes/shared && git show HEAD:recipes.txt && test -z "$(git status --porcelain)" && echo clean
    expect: |
      sourdough 12
      rye 8
      spelt 6
      baguette 20
      clean
  - name: History grew by one commit and keeps the original
    run: cd /home/learner/lab/everyday-git/undoing-changes/shared && git rev-list --count HEAD && git log --format=%s | tail -2
    expect: |
      4
      Add the olive loaf
      Record the first order sheet
  - name: The new commit names the one it undoes
    run: cd /home/learner/lab/everyday-git/undoing-changes/shared && git log -1 --format=%s && git log -1 --format=%b | grep -c "$(git rev-parse HEAD~2)"
    expect: |
      Revert "Add the olive loaf"
      1
solution: |
  cd /home/learner/lab/everyday-git/undoing-changes/shared
  git log --oneline
  git revert --no-edit HEAD~1
  git log --oneline
  git show HEAD:recipes.txt
```
