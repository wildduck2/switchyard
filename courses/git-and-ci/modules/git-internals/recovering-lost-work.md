---
id: recovering-lost-work
title: "Recovering lost work"
summary: "Three accidents have already happened to this repository: a branch was deleted, a `git reset --hard` threw away two commits, and a stash was dropped. None of the work is gone. This lesson recovers the first two from the reflog with `git branch` and `git reset --hard main@{1}`, then goes after the third — which the reflog does not record — with `git fsck --unreachable --no-reflogs`, identifies the stash commit by its two parents, and puts it back with `git stash store`."
minutes: 90
objectives:
  - "Read the whole story of a repository's accidents out of `git reflog`"
  - "Recreate a deleted branch with `git branch <name> <commit>`"
  - "Undo a `git reset --hard` by resetting to `main@{1}`"
  - "List objects nothing points at with `git fsck --unreachable --no-reflogs`"
  - "Turn a list of unreachable commits into readable subjects and dates"
  - "Recognise a stash commit by its two parents and its `On <branch>:` subject"
  - "Put a dropped stash back on the stash list with `git stash store`"
  - "Collect dangling commits with `git fsck --lost-found`"
sources:
  - title: "git-fsck(1)"
    url: https://git-scm.com/docs/git-fsck
  - title: "git-stash(1)"
    url: https://git-scm.com/docs/git-stash
  - title: "git-reflog(1)"
    url: https://git-scm.com/docs/git-reflog
resources:
  - title: "git-reset(1)"
    url: https://git-scm.com/docs/git-reset
    kind: reference
    note: "What `--hard` actually moves, and what it overwrites."
  - title: "Data Recovery (Pro Git, chapter 10.7)"
    url: https://git-scm.com/book/en/v2/Git-Internals-Maintenance-and-Data-Recovery
    kind: book
---

## Nothing is gone yet

Git writes objects and almost never deletes them. A deleted branch, a bad reset, a dropped stash — every one of those removes a *name*, and the commit it named sits in the object store until garbage collection comes round, which it will not do for weeks, and will not do at all while a reflog entry still points there.

So recovery is a search problem, not a repair problem. There are two places to search:

- the **reflog**, which records every move of HEAD and of each branch, with a message saying why;
- **`git fsck`**, which finds objects nothing points at, for the cases the reflog never saw.

The lab is a repository that three accidents have already happened to.

```console runnable
$ git log --oneline
2bebb1e book: the bakery
56494d8 book: the opening page

$ git branch --list
* main

$ git stash list

$ git status --short

$ ls
bakery.md
hours.md
```

Two commits, one branch, no stash, a clean working tree, and two files. The repository looks tidy and is missing a great deal.

## The reflog knows

```console runnable
$ git reflog
2bebb1e HEAD@{0}: reset: moving to HEAD~2
aefd671 HEAD@{1}: reset: moving to HEAD
aefd671 HEAD@{2}: checkout: moving from mill to main
2d29e0e HEAD@{3}: commit: book: the mill
aefd671 HEAD@{4}: checkout: moving from main to mill
aefd671 HEAD@{5}: commit: book: the gate
c9a8c43 HEAD@{6}: commit: book: buns as well
2bebb1e HEAD@{7}: commit: book: the bakery
56494d8 HEAD@{8}: commit (initial): book: the opening page
```

Read it from the bottom: four commits, a switch to `mill`, a commit there, a switch back — and then two resets. That is the whole history of the accidents, written down by Git as it happened.

`HEAD@{1}`, `reset: moving to HEAD`, is the tell-tale of a stash: pushing one resets the working tree to HEAD after saving it. `HEAD@{0}`, `reset: moving to HEAD~2`, is the bad reset. And `HEAD@{3}` is a commit on a branch that no longer exists.

Nothing says "mill was deleted" — branch deletion is not a HEAD move — but the commit is right there, and that is enough. The everyday use of this log is [[undo-and-recovery]]; here we are reading it for the object names.

## The branch back

```console runnable
$ git reflog | grep mill
aefd671 HEAD@{2}: checkout: moving from mill to main
2d29e0e HEAD@{3}: commit: book: the mill
aefd671 HEAD@{4}: checkout: moving from main to mill

$ git branch mill 2d29e0efe576639f3c06de9ca866351bb294e41f

$ git log --oneline -1 mill
2d29e0e book: the mill

$ git show --stat --format="%h %s" mill
2d29e0e book: the mill

 mill.md | 1 +
 1 file changed, 1 insertion(+)
```

`git branch <name> <commit>` is the recovery. The commit was never touched: `git show` reads it, the file it added is in its tree, and the branch is exactly the forty-one byte file it was before someone deleted it.

The hard part is only finding the name, which `grep` over the reflog does in one line.

## The reset back

```console runnable
$ git reflog show main
2bebb1e main@{0}: reset: moving to HEAD~2
aefd671 main@{1}: commit: book: the gate
c9a8c43 main@{2}: commit: book: buns as well
2bebb1e main@{3}: commit: book: the bakery
56494d8 main@{4}: commit (initial): book: the opening page

$ git rev-parse main@{1}
aefd671e6f8b8f70d32e74f3b3a95f6a6447bbe9

$ git reset --hard main@{1}
HEAD is now at aefd671 book: the gate

$ git log --oneline
aefd671 book: the gate
c9a8c43 book: buns as well
2bebb1e book: the bakery
56494d8 book: the opening page
```

A branch's own reflog is shorter and more direct than HEAD's: `main@{1}` is where main pointed one move ago — before the reset. `git rev-parse` shows it is `aefd671`, the commit `git log` was refusing to show, and `git reset --hard main@{1}` puts the branch back there.

Four commits again. Notice what made this safe: the working tree was clean, so `--hard` had nothing of yours to overwrite. The rule that follows is worth saying plainly — a reset can always be undone, because the commits survive and the reflog remembers; *uncommitted changes destroyed by `--hard` cannot be*, because they were never an object. That asymmetry is the whole argument for committing early and often, which [[rewriting-history]] relies on too.

## The stash the reflog does not know about

```console runnable
$ git stash list

$ git rev-parse --verify refs/stash
fatal: Needed a single revision

$ ls .git/refs
heads
tags
```

The stash list is empty, `refs/stash` does not resolve — `fatal: Needed a single revision`, exit status 128 — and `.git/refs` holds only `heads` and `tags`. Dropping the last stash entry removes the reference and its log together, so there is no `stash@{1}` to fall back on and nothing in the HEAD reflog that names the stash commit.

This is the case the reflog cannot help with, and it is the reason the next command exists.

## Asking what nothing points at

```console runnable
$ git fsck --unreachable --no-reflogs
unreachable commit d4741871992eba217648912df6f5cb6115617313
unreachable commit 1ea5c65ca8385bffe7a1bdd86c9a37172b6b03b6
unreachable blob a03866afd91b4eee1dbd12b2dd50e9b0785101a4
unreachable tree 747f292ead01d9db97d0f9ef073fb3e9e397deea
```

`git fsck --unreachable` lists objects no reference reaches. `--no-reflogs` tells it to ignore reflog entries as well, which is what makes the answer useful: without it the two commits we just recovered would still be counted as reached, and with it we see only what is genuinely unnamed.

Four objects, and two of them are commits. The other two — a blob and a tree — belong to one of those commits and would have been listed as part of it; they show up separately because `fsck` reports each unreachable object, not only the roots.

## Which commit is which

A list of object names is not an answer. Turn it into something you can read.

```console runnable
$ git fsck --unreachable --no-reflogs | grep commit | cut -d' ' -f3 | xargs git log --no-walk --format='%h %cI %s'
d474187 2026-09-06T07:00:00Z index on main: aefd671 book: the gate
1ea5c65 2026-09-06T07:00:00Z On main: half the rota
```

One command: take the unreachable commits, strip the list down to object names, and hand them to `git log --no-walk`, which prints each one without following its parents. Now they have dates and subjects.

`index on main: aefd671 book: the gate` and `On main: half the rota` are the two commits every stash makes: one for the index as it was, and one for the working tree, with the message you gave it.

```console runnable
$ git cat-file -p 1ea5c65ca8385bffe7a1bdd86c9a37172b6b03b6 | head -3
tree 747f292ead01d9db97d0f9ef073fb3e9e397deea
parent aefd671e6f8b8f70d32e74f3b3a95f6a6447bbe9
parent d4741871992eba217648912df6f5cb6115617313

$ git show --stat --format="%h %s" 1ea5c65ca8385bffe7a1bdd86c9a37172b6b03b6
1ea5c65 On main: half the rota

 hours.md | 1 +
 1 file changed, 1 insertion(+)
```

Here is how to be sure. A stash commit has **two** parents — the commit you were on, and the index commit — and that shape is exactly what `git stash` looks for when it is handed a commit. `git show --stat` confirms the content: one line added to `hours.md`, which is the work that went missing.

## Putting it back

```console runnable
$ git stash store -m "half the rota" 1ea5c65ca8385bffe7a1bdd86c9a37172b6b03b6

$ git stash list
stash@{0}: half the rota

$ git stash show --name-only
hours.md

$ git stash show --stat
 hours.md | 1 +
 1 file changed, 1 insertion(+)
```

`git stash store` takes a stash-like commit and writes it to `refs/stash` as if it had been pushed there, message and all. The entry is back on the list, `git stash show` reads it, and every other stash command now works on it normally.

It is worth knowing that `store` is the plumbing half of `git stash push`: push saves the state, makes the two commits and stores them; store does only the last part. Give it a commit that is not stash-shaped and it refuses with `is not a stash-like commit`.

```console runnable
$ git stash pop
On branch main
Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   hours.md

no changes added to commit (use "git add" and/or "git commit -a")
Dropped refs/stash@{0} (1ea5c65ca8385bffe7a1bdd86c9a37172b6b03b6)

$ git status --short
 M hours.md

$ cat hours.md
The yard opens at five.
Half a rota, not finished.
```

And `git stash pop` applies it and drops the entry, exactly as if the accident had never happened. The line is back in `hours.md`.

## Dangling, and the grace period

```console runnable
$ git fsck --lost-found
dangling commit 1ea5c65ca8385bffe7a1bdd86c9a37172b6b03b6

$ ls .git/lost-found/commit
1ea5c65ca8385bffe7a1bdd86c9a37172b6b03b6

$ git fsck --unreachable --no-reflogs | wc -l
4
```

`git fsck --lost-found` does the same search and writes what it finds into `.git/lost-found`: one file per dangling commit, named after the commit, which gives you something to `git show` your way through at leisure.

Two words that are easy to confuse: **unreachable** means nothing reaches it; **dangling** means nothing reaches it *and* no other unreachable object reaches it either — a root of the lost part of the graph. The popped stash is dangling again, because popping dropped the entry; its index commit is merely unreachable, since the stash commit is its parent. Four unreachable objects, one dangling commit.

None of this lasts forever. These objects are kept because they are young and because reflog entries name some of them; a `git gc --prune=now` after `git reflog expire --expire-unreachable=now --all` would end the story, which is why those two commands belong on a schedule you chose rather than in a panic.

```console runnable
$ git add hours.md

$ GIT_AUTHOR_DATE=2026-09-08T07:00:00+00:00 GIT_COMMITTER_DATE=2026-09-08T07:00:00+00:00 git commit -q -m "book: half the rota, finished later"

$ git log --oneline -2
335e920 book: half the rota, finished later
aefd671 book: the gate

$ git status --short
```

The way to stop worrying about it is to make the work reachable: commit it, or branch it. One commit, and the content that was in a dropped stash twenty minutes ago is ordinary history.

## Where that leaves the repository

```console runnable
$ git log --oneline --all --decorate
335e920 (HEAD -> main) book: half the rota, finished later
2d29e0e (mill) book: the mill
aefd671 book: the gate
c9a8c43 book: buns as well
2bebb1e book: the bakery
56494d8 book: the opening page

$ git branch --list
* main
  mill

$ git stash list

$ git count-objects -v | head -2
count: 20
size: 80
```

Six commits, two branches, no stash entries, a clean tree — and all three accidents undone, without a single object being created or restored from a backup. Everything here was already in `.git`; the work was finding the names.

## Practice

```task
id: lost-bring-back-the-branch
title: Recreate the deleted branch
goal: |
  Work in `~/lab/git-internals/lost-branch/book`. A branch called `mill` was created, committed to and deleted.

  Find its commit in the reflog and recreate the branch at that commit. Leave `main` alone.
hints:
  - '`git reflog` records the commit even though the branch deletion is not in it.'
  - '`grep` the reflog for the branch name.'
  - '`git branch <name> <commit>` creates a branch anywhere you like.'
checks:
  - name: mill is back at its commit
    run: "cd /home/learner/lab/git-internals/lost-branch/book && git rev-parse mill"
    expect: "2d29e0efe576639f3c06de9ca866351bb294e41f"
  - name: With its message
    run: "cd /home/learner/lab/git-internals/lost-branch/book && git log -1 --format=%s mill"
    expect: "book: the mill"
  - name: And its file
    run: "cd /home/learner/lab/git-internals/lost-branch/book && git show mill:mill.md"
    expect: "The mill grinds at seven."
  - name: main did not move
    run: "cd /home/learner/lab/git-internals/lost-branch/book && git rev-parse --verify --quiet mill >/dev/null && git rev-parse main"
    expect: "2bebb1e5615e1a6838c9f434070acdaf75d6b949"
setup: |
  LOST_DIR=/home/learner/lab/git-internals/lost-branch
  @include shared/lost-start.sh
solution: |
  cd ~/lab/git-internals/lost-branch/book
  git reflog | grep mill
  git branch mill 2d29e0efe576639f3c06de9ca866351bb294e41f
  git log --oneline -1 mill
```

```task
id: lost-undo-the-reset
title: Undo a hard reset
goal: |
  Work in `~/lab/git-internals/lost-reset/book`. Someone ran `git reset --hard HEAD~2` on `main` and threw away two commits.

  Put `main` back where it was before the reset, with the working tree to match.
hints:
  - '`git reflog show main` lists the positions of that branch alone.'
  - 'The position before the most recent move is `main@{1}`.'
  - 'A reflog name can be used anywhere a commit can.'
checks:
  - name: Four commits again
    run: "cd /home/learner/lab/git-internals/lost-reset/book && git log --oneline | wc -l"
    expect: "4"
  - name: main is at the pre-reset commit
    run: "cd /home/learner/lab/git-internals/lost-reset/book && git rev-parse main"
    expect: "aefd671e6f8b8f70d32e74f3b3a95f6a6447bbe9"
  - name: The working tree came with it
    run: "cd /home/learner/lab/git-internals/lost-reset/book && cat gate.md"
    expect: "The gate is locked at nine."
  - name: And nothing is left uncommitted
    run: "cd /home/learner/lab/git-internals/lost-reset/book && test -f gate.md && git status --porcelain | wc -l"
    expect: "0"
setup: |
  LOST_DIR=/home/learner/lab/git-internals/lost-reset
  @include shared/lost-start.sh
solution: |
  cd ~/lab/git-internals/lost-reset/book
  git reflog show main
  git reset --hard main@{1}
  git log --oneline
```

```task
id: lost-identify-the-stash
title: Find the dropped stash among the unreachable commits
goal: |
  Work in `~/lab/git-internals/lost-find/book`. A stash was pushed and then dropped, so it is in neither the stash list nor the reflog.

  Find the commit that holds the stashed working tree — not the index commit beside it — and write its full object name into `~/lab/git-internals/lost-find/stash.txt`. Do not change anything in the repository.
hints:
  - '`git fsck --unreachable --no-reflogs` lists what nothing points at.'
  - '`git log --no-walk` prints a commit without following its parents, which turns a list of names into subjects.'
  - 'Of the two commits a stash makes, the one you want has two parents and a subject beginning `On `.'
checks:
  - name: The right commit was identified
    run: "cd /home/learner/lab/git-internals/lost-find && cat stash.txt"
    expect: "1ea5c65ca8385bffe7a1bdd86c9a37172b6b03b6"
  - name: It is the one with two parents
    run: "cd /home/learner/lab/git-internals/lost-find/book && git cat-file -p $(cat ../stash.txt) | grep -c '^parent'"
    expect: "2"
  - name: And the subject says where it came from
    run: "cd /home/learner/lab/git-internals/lost-find/book && git log --no-walk --format=%s $(cat ../stash.txt)"
    expect: "On main: half the rota"
  - name: The repository was left as it was
    run: "cd /home/learner/lab/git-internals/lost-find/book && test -s ../stash.txt && git log --oneline | wc -l"
    expect: "2"
setup: |
  LOST_DIR=/home/learner/lab/git-internals/lost-find
  @include shared/lost-start.sh
solution: |
  cd ~/lab/git-internals/lost-find/book
  git fsck --unreachable --no-reflogs
  git fsck --unreachable --no-reflogs | grep commit | cut -d' ' -f3 | xargs git log --no-walk --format='%h %cI %s'
  git cat-file -p 1ea5c65ca8385bffe7a1bdd86c9a37172b6b03b6 | head -3
  printf '1ea5c65ca8385bffe7a1bdd86c9a37172b6b03b6\n' > ../stash.txt
```

```task
id: lost-put-the-stash-back
title: Put the stash back on the list and apply it
goal: |
  Work in `~/lab/git-internals/lost-stash/book`. The dropped stash is the commit `1ea5c65ca8385bffe7a1bdd86c9a37172b6b03b6`.

  Put it back on the stash list with the message `half the rota`, then apply it to the working tree **without** removing it from the list.
hints:
  - 'The plumbing command that writes a commit to `refs/stash` is `git stash store`.'
  - '`-m` gives the entry its message.'
  - '`git stash pop` would drop it; there is another command that does not.'
checks:
  - name: The entry is on the list
    run: "cd /home/learner/lab/git-internals/lost-stash/book && git stash list"
    expect: "stash@{0}: half the rota"
  - name: It holds the change to hours.md
    run: "cd /home/learner/lab/git-internals/lost-stash/book && git stash show --name-only"
    expect: "hours.md"
  - name: The working tree has the line back
    run: "cd /home/learner/lab/git-internals/lost-stash/book && cat hours.md"
    expect: |
      The yard opens at five.
      Half a rota, not finished.
  - name: And the change is not committed
    run: "cd /home/learner/lab/git-internals/lost-stash/book && git status --short | sed 's/^ *//'"
    expect: "M hours.md"
setup: |
  LOST_DIR=/home/learner/lab/git-internals/lost-stash
  @include shared/lost-start.sh
solution: |
  cd ~/lab/git-internals/lost-stash/book
  git stash store -m "half the rota" 1ea5c65ca8385bffe7a1bdd86c9a37172b6b03b6
  git stash list
  git stash apply
  git status --short
```

## Check yourself

```quiz
id: lost-what-reset-destroys
question: "`git reset --hard` is routinely called dangerous, yet the two commits it dropped here came back in one command. What does it actually destroy?"
options:
  - id: a
    text: "Uncommitted changes in the working tree and index — the commits survive, because they are objects the reflog still names"
    correct: true
  - id: b
    text: "The commits, which is why the reflog has to rebuild them"
  - id: c
    text: "Nothing at all; `--hard` only moves the branch pointer"
  - id: d
    text: "The reflog entries for the branch, which is why you must act quickly"
explanation: |
  A commit is an object, and `reset` only writes a new value into a branch file — the object is untouched and the reflog records where the branch was. Uncommitted work is different in kind: it was never written to the object store, so there is nothing to recover and no record that it existed. That is the real danger, and committing turns it into the safe case.
```

```quiz
id: lost-no-reflogs-flag
question: "Why does `git fsck --unreachable` need `--no-reflogs` to be useful here?"
options:
  - id: a
    text: "Without it, reflog entries count as reachable, so anything the reflog still names is left out of the list"
    correct: true
  - id: b
    text: "Without it, `fsck` refuses to run on a repository with reflogs"
  - id: c
    text: "`--no-reflogs` makes the search faster by skipping log files"
  - id: d
    text: "It deletes the reflogs first, which is what exposes the objects"
explanation: |
  Reachability includes the reflogs by default, and that is usually what you want — it is why `git gc` does not eat a commit you orphaned this morning. When you are hunting for lost work, it hides the answer instead, because the thing you are looking for is often still named by a reflog entry. `--no-reflogs` asks the stricter question; it changes nothing on disk.
```

```quiz
id: lost-stash-shape
question: "You have two unreachable commits from a dropped stash. How do you tell the stash commit from the index commit?"
options:
  - id: a
    text: "The stash commit has two parents and a subject beginning `On <branch>:`; the index commit has one parent and a subject beginning `index on`"
    correct: true
  - id: b
    text: "The stash commit is the newer of the two by committer date"
  - id: c
    text: "The index commit has no tree"
  - id: d
    text: "Only the stash commit is listed by `git fsck`; the index commit is hidden"
explanation: |
  `git stash push` writes a commit for the index as it stood, then a commit whose first parent is HEAD and whose second parent is that index commit — and that two-parent shape is what `git stash store` checks when it decides whether a commit is "stash-like". The subjects are a quicker tell, and `git show --stat` confirms you have the one with your work in it.
```

```quiz
id: lost-dangling-vs-unreachable
question: "`git fsck` reports four unreachable objects but only one dangling commit. What is the difference?"
options:
  - id: a
    text: "Dangling means unreachable and not reached by any other unreachable object — the roots of the lost graph, rather than everything in it"
    correct: true
  - id: b
    text: "Dangling objects are corrupt; unreachable ones are merely unused"
  - id: c
    text: "Dangling counts only commits; unreachable counts only blobs and trees"
  - id: d
    text: "Dangling objects are already scheduled for deletion; unreachable ones are not"
explanation: |
  Both describe perfectly valid objects nothing names. "Unreachable" is the whole set, including the trees and blobs hanging under a lost commit; "dangling" is the subset you would actually start from, which is why `git fsck --lost-found` writes those and not the rest. Neither word means damaged — `fsck` reports corruption separately, and loudly.
```
