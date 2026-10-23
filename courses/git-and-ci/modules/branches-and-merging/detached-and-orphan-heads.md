---
id: detached-and-orphan-heads
title: Detached and orphan histories
summary: "HEAD normally names a branch, and the branch moves when a commit is made. Detach it and HEAD holds a commit hash instead: commits still work, but nothing follows them, and leaving without a branch abandons them. An orphan branch is the other end of the same idea — a branch with no commits at all, whose first commit has no parent and starts a second, unconnected history in one repository."
minutes: 45
objectives:
  - "Read HEAD as a symbolic ref, and recognize a detached HEAD in .git/HEAD, git status and git branch"
  - "Detach deliberately with git switch --detach and git checkout --detach, and read the advice git checkout prints"
  - "Commit on a detached HEAD and explain why the commit is reachable from nothing"
  - "Recognize the warning git prints when leaving commits behind"
  - "Keep detached work with git switch -c, or recover it afterwards from the reflog"
  - "Start an unconnected history with git switch --orphan and verify the first commit has no parent"
  - "Tell git switch --orphan from git checkout --orphan by what each does to the working tree"
sources:
  - title: "git-switch"
    url: https://git-scm.com/docs/git-switch
  - title: "git-checkout, DETACHED HEAD"
    url: https://git-scm.com/docs/git-checkout#_detached_head
  - title: "Pro Git, 10.3 Git References"
    url: https://git-scm.com/book/en/v2/Git-Internals-Git-References
resources:
  - title: "git-symbolic-ref"
    url: https://git-scm.com/docs/git-symbolic-ref
    kind: reference
    note: "Reading and writing HEAD as a symbolic ref, which is what being on a branch means."
  - title: "git-reflog"
    url: https://git-scm.com/docs/git-reflog
    kind: reference
    note: "Where a commit made on a detached HEAD can still be found after switching away."
---

## What being on a branch means

`HEAD` is a file in the repository that answers one question: which commit is checked out. Normally it answers indirectly, by naming a branch — it is a **symbolic ref**, a ref that points at another ref. That indirection is what makes a commit move the branch: a commit updates whatever ref `HEAD` names, and `HEAD` keeps naming it.

`HEAD` can also hold a commit hash directly. That is a **detached HEAD**: a commit is checked out, nothing is named, and a commit made there updates no branch at all. It is not a broken state; it is the state for looking at an old commit, building it, testing it, and throwing the result away.

Start with an ordinary repository on an ordinary branch.

```console runnable
$ mkdir -p ~/lab/branches-and-merging/detached

$ cd ~/lab/branches-and-merging/detached

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Post the rota'

$ printf 'Deck oven: 40 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Add the oven list'

$ GIT_COMMITTER_DATE='2026-09-22T08:00:00+00:00' git tag -a v1.0 -m 'Release 1.0: the first yard book'

$ git log --oneline --decorate
8c2ed63 (HEAD -> main, tag: v1.0) Add the oven list
6e1449d Post the rota
f49d96f Start the yard book

$ cat .git/HEAD
ref: refs/heads/main

$ git symbolic-ref HEAD
refs/heads/main
```

`.git/HEAD` holds `ref: refs/heads/main`, and `git symbolic-ref HEAD` resolves it. That is what being on a branch looks like from the inside.

## Detaching on purpose

`git switch --detach <commit>` checks out a commit without naming a branch. A tag is the usual thing to hand it, because looking at a release is the usual reason.

```console runnable
$ git switch --detach v1.0
HEAD is now at 8c2ed63 Add the oven list

$ git status
HEAD detached at v1.0
nothing to commit, working tree clean

$ git status -sb
## HEAD (no branch)

$ cat .git/HEAD
8c2ed63aca09b568544b69d37a2d5e742a97239a

$ git symbolic-ref HEAD
fatal: ref HEAD is not a symbolic ref

$ git branch --show-current

$ git rev-parse --abbrev-ref HEAD
HEAD

$ git branch -v
* (HEAD detached at v1.0) 8c2ed63 Add the oven list
  main                    8c2ed63 Add the oven list

$ git describe --tags
v1.0
```

Everything that reports the current branch changes its answer at once:

- `.git/HEAD` holds a forty-character hash instead of a `ref:` line
- `git symbolic-ref HEAD` fails, because `HEAD` is no longer symbolic — that failure is a reliable test in a script, and the exit status is non-zero
- `git branch --show-current` prints nothing at all, because there is no current branch
- `git rev-parse --abbrev-ref HEAD` prints the literal word `HEAD`
- `git status` says `HEAD detached at v1.0`, naming what was asked for rather than the hash
- `git branch -v` lists the detached position as a row of its own, in parentheses

`git describe --tags` is the other way round: given the commit, it finds the nearest tag. On a tagged commit it prints the tag itself.

## The advice, and how to switch it off

`git switch --detach` says nothing beyond where HEAD is now, because the detaching was explicitly asked for. `git checkout` with a commit, where the detaching is a side effect of the thing asked for, prints a page of advice instead.

```console runnable
$ git switch -
Switched to branch 'main'

$ git checkout HEAD~1
Note: switching to 'HEAD~1'.

You are in 'detached HEAD' state. You can look around, make experimental
changes and commit them, and you can discard any commits you make in this
state without impacting any branches by switching back to a branch.

If you want to create a new branch to retain commits you create, you may
do so (now or later) by using -c with the switch command. Example:

  git switch -c <new-branch-name>

Or undo this operation with:

  git switch -

Turn off this advice by setting config variable advice.detachedHead to false

HEAD is now at 6e1449d Post the rota

$ git status -sb
## HEAD (no branch)

$ git checkout --detach v1.0
Previous HEAD position was 6e1449d Post the rota
HEAD is now at 8c2ed63 Add the oven list

$ git -c advice.detachedHead=false checkout HEAD~1
Previous HEAD position was 8c2ed63 Add the oven list
HEAD is now at 6e1449d Post the rota

$ git switch -
fatal: a branch is expected, got commit '8c2ed63aca09b568544b69d37a2d5e742a97239a'
hint: If you want to detach HEAD at the commit, try again with the --detach option.

$ git switch main
Previous HEAD position was 6e1449d Post the rota
Switched to branch 'main'
```

The advice is worth reading once: it says what a detached HEAD is for, how to keep commits made there, and how to undo the operation. `advice.detachedHead` set to `false` turns it off, in a single command with `-c` or in config for good.

`git checkout --detach` is the explicit form, and like `git switch --detach` it skips the advice. The `Previous HEAD position was` line appears whenever one detached position is left for another.

The last command is a trap worth meeting early: `git switch -` means go back to the previous **branch**, and after moving between two detached positions there is no previous branch to go back to, so it fails. Naming the branch works.

## Committing where nothing follows

A detached HEAD is a working repository. Edits, staging and commits all behave normally.

```console runnable
$ git switch --detach v1.0
HEAD is now at 8c2ed63 Add the oven list

$ printf 'Rack oven: 25 minutes\n' >> oven.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -a -m 'Try a rack oven line'

$ git log --oneline -2
ebe9fd8 Try a rack oven line
8c2ed63 Add the oven list

$ git status -sb
## HEAD (no branch)

$ git branch -v
* (HEAD detached from v1.0) ebe9fd8 Try a rack oven line
  main                      8c2ed63 Add the oven list
```

The commit is real and has a hash. What it does not have is a ref pointing at it: `git branch -v` still lists one branch, and the detached row now says `detached from v1.0` rather than `at v1.0`, because HEAD has moved past the thing it was detached at.

The commit is reachable from `HEAD` and from nothing else. Move `HEAD` and nothing reaches it.

## Leaving, and what Git says about it

```console runnable
$ git switch main
Warning: you are leaving 1 commit behind, not connected to
any of your branches:

  ebe9fd8 Try a rack oven line

If you want to keep it by creating a new branch, this may be a good time
to do so with:

 git branch <new-branch-name> ebe9fd8

Switched to branch 'main'

$ git log --oneline -1
8c2ed63 Add the oven list

$ cat oven.md
Deck oven: 40 minutes

$ git reflog -4
8c2ed63 HEAD@{0}: checkout: moving from ebe9fd83f1367724d6c6b47f7f22898b1920832d to main
ebe9fd8 HEAD@{1}: commit: Try a rack oven line
8c2ed63 HEAD@{2}: checkout: moving from main to v1.0
8c2ed63 HEAD@{3}: checkout: moving from 6e1449db7696e023f5d1afb11fa18bf0c719881e to main
```

Git does not stop the switch, and it does not keep the commit. It warns, names the commit it is about to leave unreachable, and prints the command that would have kept it. After the switch the working tree is main's again and the change is gone from it.

The commit is not deleted. It sits in the object database, unreachable, until garbage collection removes it — which is weeks away by default. The reflog is the record of where HEAD has been, so the abandoned commit is still named there, at `HEAD@{1}`.

## Getting it back

A ref is all the commit needs to become reachable again.

```console runnable
$ git rev-parse --short "HEAD@{1}"
ebe9fd8

$ git branch rescue "HEAD@{1}"

$ git log --oneline -2 rescue
ebe9fd8 Try a rack oven line
8c2ed63 Add the oven list

$ git branch -v
* main   8c2ed63 Add the oven list
  rescue ebe9fd8 Try a rack oven line

$ git branch -D rescue
Deleted branch rescue (was ebe9fd8).
```

`HEAD@{1}` is the position HEAD held one move ago, which is the abandoned commit; `git branch rescue "HEAD@{1}"` points a new branch at it. The hash from the warning does the same job, and so does any hash read out of `git reflog` — a branch is a name for a commit, and it does not matter how the name was found.

## Keeping it in the first place

The intended way needs no rescue: before leaving, give the work a branch.

```console runnable
$ git switch --detach v1.0
HEAD is now at 8c2ed63 Add the oven list

$ printf 'Rack oven: 25 minutes\n' >> oven.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Add the rack oven'

$ git switch -c oven-notes
Switched to a new branch 'oven-notes'

$ git status -sb
## oven-notes

$ git branch -v
  main       8c2ed63 Add the oven list
* oven-notes dd5cee3 Add the rack oven

$ git log --oneline --graph --all --decorate
* dd5cee3 (HEAD -> oven-notes) Add the rack oven
* 8c2ed63 (tag: v1.0, main) Add the oven list
* 6e1449d Post the rota
* f49d96f Start the yard book

$ git switch main
Switched to branch 'main'
```

`git switch -c <name>` from a detached HEAD creates the branch at the current commit and attaches HEAD to it. Nothing is copied and nothing moves — the same commit that had no name now has one, and the warning never appears because there is nothing to leave behind.

## A branch with no history at all

The opposite case is a branch that starts from nothing. `git switch --orphan <name>` points HEAD at a branch that does not exist yet and empties the working tree.

```console runnable
$ git switch --orphan recipes
Switched to a new branch 'recipes'

$ git status
On branch recipes

No commits yet

nothing to commit (create/copy files and use "git add" to track)

$ git status -sb
## No commits yet on recipes

$ ls -a
.
..
.git

$ git log --oneline
fatal: your current branch 'recipes' does not have any commits yet

$ git branch -v
  main       8c2ed63 Add the oven list
  oven-notes dd5cee3 Add the rack oven

$ cat .git/HEAD
ref: refs/heads/recipes
```

Three things are worth noticing. `git status` says `No commits yet`, because the branch has no commits — and `git log` fails outright, with a non-zero exit status, for the same reason. `ls -a` shows an empty directory apart from `.git`: every tracked file is gone, because none of them belong to this history. And `git branch -v` does not list `recipes` at all, because a branch ref is a file holding a commit hash and there is no commit yet to put in it. `.git/HEAD` names the branch regardless: this is a symbolic ref pointing at a ref that does not exist, which is exactly what a repository looks like immediately after `git init`.

## The second root

```console runnable
$ printf 'Sourdough: 20 hours\n' > recipes.md

$ git add recipes.md

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q -m 'Start the recipe book'

$ git log --oneline
bc78a9b Start the recipe book

$ git cat-file -p HEAD
tree 7f94acc7436a2779f496b818d0029ab249aeb6c3
author Hillside Bakery <bakery@example.com> 1790319600 +0000
committer Hillside Bakery <bakery@example.com> 1790319600 +0000

Start the recipe book

$ git rev-list --count HEAD
1

$ git log --oneline --graph --all --decorate
* bc78a9b (HEAD -> recipes) Start the recipe book
* dd5cee3 (oven-notes) Add the rack oven
* 8c2ed63 (tag: v1.0, main) Add the oven list
* 6e1449d Post the rota
* f49d96f Start the yard book

$ git ls-tree --name-only HEAD
recipes.md

$ git switch main
Switched to branch 'main'

$ ls
oven.md
rota.md
yard.md
```

The commit has no `parent` line. Every other commit in this repository has one; this one is a **root commit**, the start of a history, like the very first commit of the repository. The branch has exactly one commit, and its tree has exactly one file.

The graph is the one place to be careful: `git log --graph --all` prints the two histories one after another in a single column, which looks like one line of work. It is not. The proof is in the objects — no parent, and a commit count of one — not in the picture.

Switching back to `main` restores main's files and takes `recipes.md` away with it. Two histories, one repository, one working tree at a time. Documentation branches like GitHub Pages' `gh-pages`, vendored imports and generated-output branches are what this is for.

## The other orphan

`git checkout --orphan` does the same thing to `HEAD` and the opposite thing to the working tree.

```console runnable
$ git checkout --orphan scratch
Switched to a new branch 'scratch'

$ git status --short
A  oven.md
A  rota.md
A  yard.md

$ git log --oneline
fatal: your current branch 'scratch' does not have any commits yet

$ git branch -v
  main       8c2ed63 Add the oven list
  oven-notes dd5cee3 Add the rack oven
  recipes    bc78a9b Start the recipe book

$ cat .git/HEAD
ref: refs/heads/scratch

$ git switch main
Switched to branch 'main'

$ git status --short

$ git branch -D scratch
error: branch 'scratch' not found

$ git branch -v
* main       8c2ed63 Add the oven list
  oven-notes dd5cee3 Add the rack oven
  recipes    bc78a9b Start the recipe book
```

The files stay, and the index keeps them — staged as additions, because against a branch with no commits every file is new. It is the form to use when the new history should start as a copy of the current one, with no ancestry: stage, commit, and the result is a root commit with the same tree.

Abandoning it is just as easy: switch away. There is nothing to delete, which `git branch -D scratch` proves by failing — the branch never existed as a ref.

Two caveats worth carrying out of this lesson:

- detached work is only as safe as the reflog, which expires; the recovery tools for the rest are in [[undo-and-recovery]]
- a detached HEAD is the normal state during a rebase, a bisect and some merges, which is why `git status` reporting it is not by itself a problem — see [[rewriting-history]] and [[advanced-git]]

```quiz
id: detached-what-head-holds
question: "What is in .git/HEAD while a detached HEAD is checked out?"
options:
  - text: "A commit hash, written directly, with no ref named"
    correct: true
  - "A line reading ref: refs/heads/HEAD"
  - "Nothing: the file is removed until a branch is checked out again"
  - "The name of the last branch that was checked out"
explain: "On a branch, HEAD is a symbolic ref holding ref: refs/heads/<name>. Detached, it holds the hash itself, which is why git symbolic-ref HEAD fails and git branch --show-current prints nothing."
```

```quiz
id: detached-commit-fate
question: "A commit is made on a detached HEAD, then git switch main is run. What happens to that commit?"
options:
  - text: "It stays in the repository, unreachable from any branch, and Git warns while naming it"
    correct: true
  - "It is deleted immediately as part of the switch"
  - "It is moved onto main, since that is the branch being switched to"
  - "The switch is refused until a branch is created for it"
explain: "Nothing points at the commit once HEAD moves away, so it is unreachable, but unreachable is not gone: the reflog still names it and garbage collection is weeks away. git branch <name> <hash> makes it reachable again."
```

```quiz
id: detached-keep-it
question: "Which command keeps the work done on a detached HEAD, run before switching away?"
options:
  - text: "git switch -c <name>, which creates a branch at the current commit and attaches HEAD to it"
    correct: true
  - "git switch <name>, which moves the commits to that branch"
  - "git stash, which is the only way to carry commits between branches"
  - "git commit --amend, which attaches the commit to the nearest branch"
explain: "The commit already exists; all it needs is a ref. git switch -c makes one at the current commit, which is why the warning about leaving commits behind never appears."
```

```quiz
id: orphan-first-commit
question: "What is true of the first commit on a branch made with git switch --orphan?"
options:
  - text: "It has no parent, so it starts a second history in the same repository"
    correct: true
  - "Its parent is the commit that was checked out when the branch was created"
  - "It cannot be made until the branch is merged with another"
  - "It is a merge commit joining the empty tree to the current one"
explain: "git cat-file -p on it shows a tree, an author and a committer and no parent line. The branch ref does not even exist until that commit is made, because a branch is a file holding a commit hash."
```

```task
id: detached-read-a-release
title: Stand on a release tag and read HEAD
goal: |
  The button below creates `~/lab/branches-and-merging/release/`: three commits on `main`, with an annotated tag `v1.0` on the newest.

  Check out the tagged commit **without** being on a branch. While there, write `head.txt` with two lines:

  - what `.git/HEAD` holds
  - what `git rev-parse --abbrev-ref HEAD` prints

  Then go back to `main` using the shorthand for the previous branch, and leave the repository on `main`.
setup: |
  DETACH_DIR=/home/learner/lab/branches-and-merging/release
  @include shared/detach-start.sh
hints:
  - 'git switch --detach <commit-or-tag> checks a commit out with no branch.'
  - 'cat .git/HEAD prints it; the two outputs can be appended to the same file.'
  - 'git switch - returns to the branch you came from.'
checks:
  - name: head.txt holds the detached hash and the abbreviated name
    run: cd /home/learner/lab/branches-and-merging/release && cat head.txt
    expect: |
      8c2ed63aca09b568544b69d37a2d5e742a97239a
      HEAD
  - name: The repository is back on main
    run: cd /home/learner/lab/branches-and-merging/release && ls -1 head.txt && git branch --show-current && cat .git/HEAD
    expect: |
      head.txt
      main
      ref: refs/heads/main
  - name: The detour is in the reflog
    run: "cd /home/learner/lab/branches-and-merging/release && ls -1 head.txt && git reflog | grep -c 'checkout: moving from main to v1.0'"
    expect: |
      head.txt
      1
solution: |
  cd /home/learner/lab/branches-and-merging/release
  git switch --detach v1.0
  git status
  cat .git/HEAD > head.txt
  git rev-parse --abbrev-ref HEAD >> head.txt
  git switch -
  cat head.txt
```

```task
id: detached-keep-the-commit
title: Commit while detached, then keep it
goal: |
  In `~/lab/branches-and-merging/keep/`, check out the `v1.0` commit without a branch, add the line `Rack oven: 25 minutes` to the end of `oven.md`, and commit it with the message `Add the rack oven`.

  Keep that commit by giving it a branch called `oven-notes`, then return to `main`. Nothing on `main` may change.
setup: |
  DETACH_DIR=/home/learner/lab/branches-and-merging/keep
  @include shared/detach-start.sh
hints:
  - 'git switch --detach v1.0 first, then edit and commit as usual.'
  - 'git switch -c <name> creates the branch where HEAD is and attaches HEAD to it.'
checks:
  - name: The branch holds the new commit on top of the tagged one
    run: cd /home/learner/lab/branches-and-merging/keep && git log --format='%s' -2 oven-notes && git rev-list --count oven-notes
    expect: |
      Add the rack oven
      Add the oven list
      4
  - name: The commit's file has both lines, and main's does not
    run: cd /home/learner/lab/branches-and-merging/keep && git show oven-notes:oven.md && cat oven.md
    expect: |
      Deck oven: 40 minutes
      Rack oven: 25 minutes
      Deck oven: 40 minutes
  - name: main is where it was and is checked out
    run: cd /home/learner/lab/branches-and-merging/keep && git branch --show-current && git rev-parse --short main && git rev-parse --short oven-notes~1 && git status --short --untracked-files=no
    expect: |
      main
      8c2ed63
      8c2ed63
solution: |
  cd /home/learner/lab/branches-and-merging/keep
  git switch --detach v1.0
  printf 'Rack oven: 25 minutes\n' >> oven.md
  git commit -q -a -m 'Add the rack oven'
  git switch -c oven-notes
  git branch -v
  git switch main
```

```task
id: detached-rescue-the-commit
title: Abandon a commit, then get it back
goal: |
  In `~/lab/branches-and-merging/rescue/`, check out the `v1.0` commit without a branch, add the line `Wednesday: Night Baker` to the end of `rota.md`, and commit it with the message `Try a night Wednesday`.

  Then switch back to `main` without creating a branch first, so Git warns that the commit is being left behind.

  Recover it: point a new branch called `rescue` at the abandoned commit, and write `rescued.txt` with two lines — the subject line of the recovered commit, and the short hash of its parent. Leave the repository on `main`.
setup: |
  DETACH_DIR=/home/learner/lab/branches-and-merging/rescue
  @include shared/detach-start.sh
hints:
  - 'HEAD@{1} is where HEAD was one move ago, which is the abandoned commit.'
  - 'git reflog lists it too, and the warning printed its hash.'
  - 'git log -1 --format=%s and git rev-parse --short <commit>^ give the two lines.'
checks:
  - name: rescued.txt names the commit and its parent
    run: cd /home/learner/lab/branches-and-merging/rescue && cat rescued.txt
    expect: |
      Try a night Wednesday
      8c2ed63
  - name: The branch reaches the recovered commit
    run: cd /home/learner/lab/branches-and-merging/rescue && ls -1 rescued.txt && git log --format='%s' -2 rescue && git rev-list --count rescue
    expect: |
      rescued.txt
      Try a night Wednesday
      Add the oven list
      4
  - name: The change is on the branch only, and main is checked out
    run: cd /home/learner/lab/branches-and-merging/rescue && ls -1 rescued.txt && git show rescue:rota.md && git branch --show-current && cat rota.md
    expect: |
      rescued.txt
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Night Baker
      main
      Monday: Day Baker
      Tuesday: Day Baker
solution: |
  cd /home/learner/lab/branches-and-merging/rescue
  git switch --detach v1.0
  printf 'Wednesday: Night Baker\n' >> rota.md
  git commit -q -a -m 'Try a night Wednesday'
  git switch main
  git reflog -3
  git branch rescue "HEAD@{1}"
  git log -1 --format='%s' rescue > rescued.txt
  git rev-parse --short 'rescue^' >> rescued.txt
  cat rescued.txt
```

```task
id: orphan-start-a-new-root
title: Start a second history
goal: |
  In `~/lab/branches-and-merging/orphan/`, start a branch called `recipes` that shares no history with `main` and whose working tree starts empty.

  On it, create `recipes.md` holding the single line `Sourdough: 20 hours` and commit it with the message `Start the recipe book`.

  Then write `root.txt` with two lines — the number of commits on `recipes`, and the names of the files that branch contains — and go back to `main`.
setup: |
  DETACH_DIR=/home/learner/lab/branches-and-merging/orphan
  @include shared/detach-start.sh
hints:
  - 'git switch --orphan <name> points HEAD at a branch with no commits and empties the working tree.'
  - 'git rev-list --count <branch> counts commits; git ls-tree --name-only <branch> lists its files.'
  - 'Write root.txt after switching back if you would rather not leave it untracked on the branch.'
checks:
  - name: root.txt holds the count and the file list
    run: cd /home/learner/lab/branches-and-merging/orphan && cat root.txt
    expect: |
      1
      recipes.md
  - name: The first commit on recipes is a root commit
    run: cd /home/learner/lab/branches-and-merging/orphan && ls -1 root.txt && git log --format='%s' recipes && git show recipes:recipes.md && git cat-file -p recipes | grep -c '^parent'
    expect: |
      root.txt
      Start the recipe book
      Sourdough: 20 hours
      0
  - name: main is untouched and checked out
    run: cd /home/learner/lab/branches-and-merging/orphan && ls -1 root.txt && git branch --show-current && git rev-parse --short main && git ls-tree --name-only main
    expect: |
      root.txt
      main
      8c2ed63
      oven.md
      rota.md
      yard.md
solution: |
  cd /home/learner/lab/branches-and-merging/orphan
  git switch --orphan recipes
  git status
  printf 'Sourdough: 20 hours\n' > recipes.md
  git add recipes.md
  git commit -q -m 'Start the recipe book'
  git cat-file -p HEAD
  git rev-list --count recipes > root.txt
  git ls-tree --name-only recipes >> root.txt
  git switch main
  cat root.txt
```
