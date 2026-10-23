---
id: refs-and-the-reflog
title: "Refs and the reflog"
summary: "A reference is a file with a forty-character name in it, HEAD is a file naming another reference, and that is the whole of Git's branching. This lesson reads the ref store directly, packs it and watches a new commit shadow the packed copy, then reads the reflog both as `git reflog` prints it and as the log file stores it — and uses it to bring back a branch that was deleted, with `git update-ref` and a transaction that either applies entirely or not at all."
minutes: 90
objectives:
  - "List every reference with `git show-ref` and `git for-each-ref`"
  - "Read a branch straight out of `.git/refs` and see that `git rev-parse` agrees"
  - "Tell an attached HEAD from a detached one with `git symbolic-ref`"
  - "Move references into `.git/packed-refs` with `git pack-refs --all` and know which copy wins"
  - "Read `git reflog show` and the log file underneath it"
  - "Name an earlier tip with `<ref>@{n}` and find an entry with `git reflog --grep-reflog`"
  - "Create a reference with `git update-ref -m` and delete one with `git update-ref -d`"
  - "Apply several reference changes as one transaction with `git update-ref --stdin`"
sources:
  - title: "git-update-ref(1)"
    url: https://git-scm.com/docs/git-update-ref
  - title: "git-reflog(1)"
    url: https://git-scm.com/docs/git-reflog
  - title: "gitrepository-layout(5)"
    url: https://git-scm.com/docs/gitrepository-layout
resources:
  - title: "git-show-ref(1)"
    url: https://git-scm.com/docs/git-show-ref
    kind: reference
    note: "Including `--exists`, which answers with an exit status instead of output."
  - title: "git-pack-refs(1)"
    url: https://git-scm.com/docs/git-pack-refs
    kind: reference
    note: "What packing does, and what it deliberately leaves behind."
---

## A branch is a file

A reference is a name for an object — almost always a commit. There are only a few kinds:

- `refs/heads/<name>` is a branch;
- `refs/tags/<name>` is a tag;
- `refs/remotes/<remote>/<name>` is a remote-tracking branch;
- `HEAD` is the reference that says which of them you are on.

They are stored as files under `.git`, each containing one object name and a newline, and every branch command in Git — `git branch`, `git switch`, `git commit`, `git merge` — is in the end a program that writes one of those files.

The previous lesson built a commit and pointed a branch at it with `git update-ref`. This lesson is about the other half: the store those names live in, the log Git keeps of every change to them, and how to read and write both by hand.

The lab is a repository with two branches, two tags, and a third branch that was deleted.

```console runnable
$ git log --oneline --all --decorate
a16f5d6 (HEAD -> main) book: the gate
c9a8c43 (bakery) book: buns as well
2bebb1e (tag: v1, tag: season-one) book: the bakery
56494d8 book: the opening page

$ git branch --list
  bakery
* main

$ git tag
season-one
v1
```

Four commits, but only three are in that list twice over — the fourth, the one that was on the deleted branch, is not shown at all. We will find it.

## Every reference, in one list

```console runnable
$ git show-ref
c9a8c4335e20ad4d81692ecfc197247391a56a46 refs/heads/bakery
a16f5d6e2aa142668b12cb57d5a92ca8acb46f99 refs/heads/main
2bebb1e5615e1a6838c9f434070acdaf75d6b949 refs/tags/season-one
266da7c8d0bcf675068d1312e87a404a78e16cd8 refs/tags/v1

$ git show-ref --heads
c9a8c4335e20ad4d81692ecfc197247391a56a46 refs/heads/bakery
a16f5d6e2aa142668b12cb57d5a92ca8acb46f99 refs/heads/main

$ git for-each-ref --format="%(refname) %(objecttype) %(objectname:short)"
refs/heads/bakery commit c9a8c43
refs/heads/main commit a16f5d6
refs/tags/season-one commit 2bebb1e
refs/tags/v1 tag 266da7c
```

`git show-ref` prints the object name and the full reference name for every reference in the repository, and `--heads` or `--tags` narrows it. `git for-each-ref` is the same list with a format string, which is what you reach for in scripts — here it also shows that `refs/tags/v1` points at an object of type `tag` while `season-one` points straight at a commit.

Note what is *not* in the list: `HEAD`. It is a reference, but it is not under `refs/`, and most commands that walk references skip it.

## It really is a file

```console runnable
$ find .git/refs -type f | sort
.git/refs/heads/bakery
.git/refs/heads/main
.git/refs/tags/season-one
.git/refs/tags/v1

$ cat .git/refs/heads/main
a16f5d6e2aa142668b12cb57d5a92ca8acb46f99

$ wc -c .git/refs/heads/main
41 .git/refs/heads/main

$ git rev-parse main
a16f5d6e2aa142668b12cb57d5a92ca8acb46f99
```

Four references, four files, laid out under `.git/refs` exactly as their names say. `cat` on one prints forty characters and a newline — forty-one bytes — and `git rev-parse` prints the same forty characters, because reading that file is all `git rev-parse` did.

This is the fact worth carrying away. A branch is not a copy of your work, it is not a container, and it does not hold any commits. It is a forty-one byte file whose contents can change. Creating one is cheap because there is nothing to copy; deleting one is harmless to the commits, because the commits were never in it.

## HEAD points at a reference

```console runnable
$ cat .git/HEAD
ref: refs/heads/main

$ git symbolic-ref HEAD
refs/heads/main

$ git rev-parse --symbolic-full-name HEAD
refs/heads/main

$ git rev-parse HEAD
a16f5d6e2aa142668b12cb57d5a92ca8acb46f99
```

`.git/HEAD` does not hold an object name. It holds `ref: refs/heads/main` — a *symbolic* reference, a pointer to another pointer. That one indirection is how `git commit` knows which branch to move: it resolves HEAD to a branch name, writes the commit, and updates that branch's file.

`git symbolic-ref HEAD` prints the reference HEAD names; `git rev-parse --symbolic-full-name HEAD` gets there the general way; and `git rev-parse HEAD` follows the chain all the way to the commit.

## Detaching, and what that means on disk

```console runnable
$ git switch --detach v1
HEAD is now at 2bebb1e book: the bakery

$ cat .git/HEAD
2bebb1e5615e1a6838c9f434070acdaf75d6b949

$ git symbolic-ref HEAD
fatal: ref HEAD is not a symbolic ref

$ git switch main
Previous HEAD position was 2bebb1e book: the bakery
Switched to branch 'main'

$ cat .git/HEAD
ref: refs/heads/main
```

Switching to a tag — or to any commit that is not a branch tip — writes the object name into `.git/HEAD` directly, with no `ref:` prefix. That is the whole of a detached HEAD: one file holding a commit instead of a branch name.

And it is why `git symbolic-ref HEAD` fails with `fatal: ref HEAD is not a symbolic ref` and exit status 128 — there is no symbolic reference to print. Scripts use exactly that to ask whether they are on a branch. Committing in this state moves nothing, because there is no branch file to move, which is the mechanism behind every warning about detached HEAD in [[branches-and-merging]].

Switching back writes `ref: refs/heads/main` into the file again.

## Packing references away

A repository with thousands of tags would have thousands of tiny files, and listing them would mean a directory walk. Git's answer is to put them all in one file.

```console runnable
$ git pack-refs --all

$ find .git/refs -type f | sort

$ cat .git/packed-refs
# pack-refs with: peeled fully-peeled sorted 
c9a8c4335e20ad4d81692ecfc197247391a56a46 refs/heads/bakery
a16f5d6e2aa142668b12cb57d5a92ca8acb46f99 refs/heads/main
2bebb1e5615e1a6838c9f434070acdaf75d6b949 refs/tags/season-one
266da7c8d0bcf675068d1312e87a404a78e16cd8 refs/tags/v1
^2bebb1e5615e1a6838c9f434070acdaf75d6b949

$ git show-ref
c9a8c4335e20ad4d81692ecfc197247391a56a46 refs/heads/bakery
a16f5d6e2aa142668b12cb57d5a92ca8acb46f99 refs/heads/main
2bebb1e5615e1a6838c9f434070acdaf75d6b949 refs/tags/season-one
266da7c8d0bcf675068d1312e87a404a78e16cd8 refs/tags/v1

$ git rev-parse main
a16f5d6e2aa142668b12cb57d5a92ca8acb46f99
```

`git pack-refs --all` moved every reference into `.git/packed-refs` and deleted the loose files — `find` now finds nothing under `.git/refs`. The packed file is sorted text: one line per reference, plus a `^`-prefixed line under the annotated tag giving the commit it peels to, so that a reader can answer "what commit is `v1`?" without opening the tag object.

`git show-ref` prints exactly what it printed before, and `git rev-parse main` gives the same answer. The storage changed; nothing above it noticed. That is also the ground [[refs-and-storage]] builds on when it replaces this format with the reftable backend.

## Loose beats packed

```console runnable
$ printf "Closed on Sundays.\n" >> hours.md

$ GIT_AUTHOR_DATE=2026-09-06T07:00:00+00:00 GIT_COMMITTER_DATE=2026-09-06T07:00:00+00:00 git commit -q -am "book: a Sunday note"

$ find .git/refs -type f | sort
.git/refs/heads/main

$ cat .git/refs/heads/main
63eb37ff8b55dcb0d2262d9041bf8251e83420e5

$ grep main .git/packed-refs
a16f5d6e2aa142668b12cb57d5a92ca8acb46f99 refs/heads/main

$ git rev-parse main
63eb37ff8b55dcb0d2262d9041bf8251e83420e5
```

Make one commit, and `.git/refs/heads/main` exists again — Git writes the update loose rather than rewriting the packed file. So the repository now holds *two* entries for `refs/heads/main`: the loose file with the new commit, and the packed line with the old one.

Reading `.git/packed-refs` and believing it is therefore a way to be wrong. The rule is that the loose file wins when both exist, and the packed line is dead weight until the next packing. This is why you ask `git rev-parse` or `git show-ref` instead of reading the files — and why a tool that greps `packed-refs` for a branch tip eventually reports a value that is weeks out of date.

## The reflog

Every time a reference moves, Git appends a line to a log for that reference. Nothing in the object store records it; this is a local journal, and it is the reason most "I lost my work" problems are not lost work at all.

```console runnable
$ git reflog show main
63eb37f main@{0}: commit: book: a Sunday note
a16f5d6 main@{1}: commit: book: the gate
2bebb1e main@{2}: commit: book: the bakery
56494d8 main@{3}: commit (initial): book: the opening page

$ git reflog
63eb37f HEAD@{0}: commit: book: a Sunday note
a16f5d6 HEAD@{1}: checkout: moving from 2bebb1e5615e1a6838c9f434070acdaf75d6b949 to main
2bebb1e HEAD@{2}: checkout: moving from main to v1
a16f5d6 HEAD@{3}: commit: book: the gate
2bebb1e HEAD@{4}: checkout: moving from mill to main
2bb1dfa HEAD@{5}: commit: book: the mill
2bebb1e HEAD@{6}: checkout: moving from main to mill
2bebb1e HEAD@{7}: checkout: moving from bakery to main
c9a8c43 HEAD@{8}: commit: book: buns as well
2bebb1e HEAD@{9}: checkout: moving from main to bakery
2bebb1e HEAD@{10}: commit: book: the bakery
56494d8 HEAD@{11}: commit (initial): book: the opening page
```

`git reflog show main` lists the positions main has had, newest first. `git reflog` with no arguments does the same for HEAD, and HEAD's log is the richer one: it has an entry for every commit *and* every switch, including the branch that no longer exists — `HEAD@{5}` is a commit on `mill`, and `HEAD@{6}` and `HEAD@{4}` are the switches on either side of it.

The reflog is per repository and never leaves it. Clone this repository and the clone's reflog starts empty; the entries here are a record of what this working copy did, not of what the project is.

## The log underneath

```console runnable
$ wc -l .git/logs/refs/heads/main
4 .git/logs/refs/heads/main

$ cat .git/logs/refs/heads/main
0000000000000000000000000000000000000000 56494d86e21d9cbc61c1971192bfd813d732ea61 Day Baker <day@yard.example> 1788246000 +0000	commit (initial): book: the opening page
56494d86e21d9cbc61c1971192bfd813d732ea61 2bebb1e5615e1a6838c9f434070acdaf75d6b949 Day Baker <day@yard.example> 1788332400 +0000	commit: book: the bakery
2bebb1e5615e1a6838c9f434070acdaf75d6b949 a16f5d6e2aa142668b12cb57d5a92ca8acb46f99 Day Baker <day@yard.example> 1788591600 +0000	commit: book: the gate
a16f5d6e2aa142668b12cb57d5a92ca8acb46f99 63eb37ff8b55dcb0d2262d9041bf8251e83420e5 Day Baker <day@yard.example> 1788678000 +0000	commit: book: a Sunday note
```

One line per move, oldest first, in `.git/logs/<the reference's name>`. The fields are: the object name before, the object name after, who made the change, when, a tab, and then the reason.

The first line's "before" is forty zeroes, which is how the format spells "did not exist" — the same convention `git update-ref --stdin` and the reference hooks in [[hooks-and-policy]] use for creation and deletion.

Note which entries are here and which are not: main's log has four lines, one per commit, and nothing about the detour to `v1`, because main did not move during it. That one went into `.git/logs/HEAD`.

## Naming an earlier position

```console runnable
$ git rev-parse main@{1}
a16f5d6e2aa142668b12cb57d5a92ca8acb46f99

$ git show -s --format="%h %s" main@{1}
a16f5d6 book: the gate

$ git reflog --grep-reflog="the mill"
2bb1dfa HEAD@{5}: commit: book: the mill

$ git rev-parse HEAD@{5}
2bb1dfa0738699ff27405cbd01da22f1bb556e7a
```

`main@{1}` means "where main was one move ago", and it is an ordinary revision: anything that takes a commit takes it. `git reflog --grep-reflog` searches the reasons, which is how you find the entry you want without counting.

Here it finds the commit from the deleted branch, at `HEAD@{5}`, and `git rev-parse` turns that into a full object name. The commit is intact. Nothing points at it, nothing lists it, and it has been in the repository the whole time — exactly the position [[undo-and-recovery]] starts from, with the plumbing showing through.

## Bringing it back

```console runnable
$ git show-ref --exists refs/heads/mill
error: reference does not exist

$ git update-ref -m "recovered from the reflog" refs/heads/mill 2bb1dfa0738699ff27405cbd01da22f1bb556e7a

$ git show-ref --heads
c9a8c4335e20ad4d81692ecfc197247391a56a46 refs/heads/bakery
63eb37ff8b55dcb0d2262d9041bf8251e83420e5 refs/heads/main
2bb1dfa0738699ff27405cbd01da22f1bb556e7a refs/heads/mill

$ git log --oneline -1 mill
2bb1dfa book: the mill

$ git reflog show mill
2bb1dfa mill@{0}: recovered from the reflog
```

`git show-ref --exists` answers with an exit status rather than output: 2, and `error: reference does not exist`, for a reference that is not there. It is the right question to ask in a script, where `git rev-parse` would print an error and a non-zero status for several different reasons.

Then one `git update-ref` — a name, an object name, and `-m` for the reflog message — and the branch is back. `git log` walks it, the file is under `.git/refs/heads`, and `git reflog show mill` has one entry carrying the message we gave it. That is all `git branch mill <commit>` would have done; the message is the only way to tell them apart afterwards.

## Several references, one transaction

```console runnable
$ printf "start\ncreate refs/heads/yard refs/heads/main\ncreate refs/heads/bakery refs/heads/main\nprepare\ncommit\n" | git update-ref --stdin
start: ok
fatal: prepare: cannot lock ref 'refs/heads/bakery': reference already exists

$ git show-ref --heads
c9a8c4335e20ad4d81692ecfc197247391a56a46 refs/heads/bakery
63eb37ff8b55dcb0d2262d9041bf8251e83420e5 refs/heads/main
2bb1dfa0738699ff27405cbd01da22f1bb556e7a refs/heads/mill

$ printf "start\ncreate refs/heads/yard refs/heads/main\ndelete refs/heads/bakery\nprepare\ncommit\n" | git update-ref --stdin
start: ok
prepare: ok
commit: ok

$ git show-ref --heads
63eb37ff8b55dcb0d2262d9041bf8251e83420e5 refs/heads/main
2bb1dfa0738699ff27405cbd01da22f1bb556e7a refs/heads/mill
63eb37ff8b55dcb0d2262d9041bf8251e83420e5 refs/heads/yard
```

`git update-ref --stdin` reads commands — `create`, `update`, `delete`, `verify` — and applies them as a unit. The `start`, `prepare` and `commit` lines make the stages explicit, and the `ok` after each one is Git reporting the stage, not the individual updates.

The first attempt fails: `refs/heads/bakery` already exists, so `create` cannot take the lock, and the whole thing stops at `prepare` with exit status 128. The important part is the listing after it — `yard` was *not* created. Every change in a failed transaction is rolled back, which is what makes this safe for the thing it is built for: a server applying a push that touches ten branches, where half-applied would be worse than rejected.

The second attempt creates `yard` and deletes `bakery` together, and both happen.

## Where that leaves the repository

```console runnable
$ git show-ref
63eb37ff8b55dcb0d2262d9041bf8251e83420e5 refs/heads/main
2bb1dfa0738699ff27405cbd01da22f1bb556e7a refs/heads/mill
63eb37ff8b55dcb0d2262d9041bf8251e83420e5 refs/heads/yard
2bebb1e5615e1a6838c9f434070acdaf75d6b949 refs/tags/season-one
266da7c8d0bcf675068d1312e87a404a78e16cd8 refs/tags/v1

$ find .git/refs -type f | sort
.git/refs/heads/main
.git/refs/heads/mill
.git/refs/heads/yard

$ git log --oneline --all --decorate
63eb37f (HEAD -> main, yard) book: a Sunday note
a16f5d6 book: the gate
2bb1dfa (mill) book: the mill
2bebb1e (tag: v1, tag: season-one) book: the bakery
56494d8 book: the opening page
```

Five references: two branches we made by hand, one branch that was there all along, and two tags still living in `packed-refs` — which is why `find` lists three files for five references.

Every one of those changes was a file write. No object was created, no object was destroyed, and `git log --oneline --all` now shows the commit that was invisible at the start of the lesson, because one forty-one byte file now names it.

## Practice

```task
id: refs-pack-them-away
title: Pack the references
goal: |
  Work in `~/lab/git-internals/refs-pack/book`, where all four references are loose files.

  Move them into the packed file, and leave no loose reference behind.
hints:
  - 'One command does it, and it takes a flag to mean "all of them".'
  - '`find .git/refs -type f` is how you check your work.'
  - 'Nothing about where the branches point should change.'
checks:
  - name: No loose references are left
    run: "cd /home/learner/lab/git-internals/refs-pack/book && find .git/refs -type f | wc -l"
    expect: "0"
  - name: The packed file holds main
    run: "cd /home/learner/lab/git-internals/refs-pack/book && grep ' refs/heads/main$' .git/packed-refs"
    expect: "a16f5d6e2aa142668b12cb57d5a92ca8acb46f99 refs/heads/main"
  - name: The annotated tag was packed with its peeled commit
    run: "cd /home/learner/lab/git-internals/refs-pack/book && grep -c '^\\^' .git/packed-refs"
    expect: "1"
  - name: All four references still resolve
    run: "cd /home/learner/lab/git-internals/refs-pack/book && test -f .git/packed-refs && git show-ref | wc -l"
    expect: "4"
setup: |
  REFS_DIR=/home/learner/lab/git-internals/refs-pack
  @include shared/refs-start.sh
solution: |
  cd ~/lab/git-internals/refs-pack/book
  git pack-refs --all
  find .git/refs -type f
  cat .git/packed-refs
  git show-ref
```

```task
id: refs-detach-and-return
title: Detach HEAD and come back
goal: |
  Work in `~/lab/git-internals/refs-head/book`.

  Move HEAD to the commit the tag `v1` points at, without being on a branch. While you are there, write the contents of `.git/HEAD` into `~/lab/git-internals/refs-head/detached.txt`. Then return to `main`.
hints:
  - '`git switch` has a flag that means "do not attach to a branch".'
  - 'The file holds one line; `cat` it into the answer file.'
  - '`git symbolic-ref HEAD` tells you whether you are attached.'
checks:
  - name: The file holds a commit, not a reference
    run: "cd /home/learner/lab/git-internals/refs-head && cat detached.txt"
    expect: "2bebb1e5615e1a6838c9f434070acdaf75d6b949"
  - name: HEAD is attached to main again
    run: "cd /home/learner/lab/git-internals/refs-head/book && git reflog | grep -q 'moving from main to v1' && git symbolic-ref HEAD"
    expect: "refs/heads/main"
  - name: The reflog records the detour
    run: "cd /home/learner/lab/git-internals/refs-head/book && git reflog | grep -c 'moving from main to v1'"
    expect: "1"
  - name: And the way back
    run: "cd /home/learner/lab/git-internals/refs-head/book && git reflog | grep -c 'moving from 2bebb1e5615e1a6838c9f434070acdaf75d6b949 to main'"
    expect: "1"
setup: |
  REFS_DIR=/home/learner/lab/git-internals/refs-head
  @include shared/refs-start.sh
solution: |
  cd ~/lab/git-internals/refs-head/book
  git switch --detach v1
  cat .git/HEAD
  cat .git/HEAD > ../detached.txt
  git switch main
  git symbolic-ref HEAD
```

```task
id: refs-bring-back-the-branch
title: Recreate a branch nobody points at
goal: |
  Work in `~/lab/git-internals/refs-recover/book`. A branch called `mill` was created, committed to and deleted; its commit is still in the HEAD reflog.

  Find that commit and create `refs/heads/mill` pointing at it again, with the reflog message `recovered from the reflog`. Do not use `git branch` or `git checkout`.
hints:
  - '`git reflog --grep-reflog=mill` finds the entry without counting entries.'
  - 'The plumbing command that writes a reference takes `-m` for the message.'
  - 'A full reference name starts with `refs/heads/`.'
checks:
  - name: mill points at the lost commit
    run: "cd /home/learner/lab/git-internals/refs-recover/book && git rev-parse mill"
    expect: "2bb1dfa0738699ff27405cbd01da22f1bb556e7a"
  - name: Its reflog says where it came from
    run: "cd /home/learner/lab/git-internals/refs-recover/book && git reflog show mill"
    expect: "2bb1dfa mill@{0}: recovered from the reflog"
  - name: The reference is a file like any other
    run: "cd /home/learner/lab/git-internals/refs-recover/book && cat .git/refs/heads/mill"
    expect: "2bb1dfa0738699ff27405cbd01da22f1bb556e7a"
  - name: And the work is reachable again
    run: "cd /home/learner/lab/git-internals/refs-recover/book && git show mill:mill.md"
    expect: "The mill grinds at seven."
setup: |
  REFS_DIR=/home/learner/lab/git-internals/refs-recover
  @include shared/refs-start.sh
solution: |
  cd ~/lab/git-internals/refs-recover/book
  git reflog --grep-reflog=mill
  git update-ref -m "recovered from the reflog" refs/heads/mill 2bb1dfa0738699ff27405cbd01da22f1bb556e7a
  git show-ref --heads
  git reflog show mill
```

```task
id: refs-one-transaction
title: Two reference changes, one transaction
goal: |
  Work in `~/lab/git-internals/refs-transaction/book`.

  In a single `git update-ref --stdin` transaction, create `refs/heads/yard` at the commit `main` points at and delete `refs/heads/bakery`. Give the whole transaction the reflog message `swapped by hand`.
hints:
  - 'The commands are `create <ref> <value>` and `delete <ref>`, one per line.'
  - 'The value of a `create` may be another reference name.'
  - '`-m` goes on the `git update-ref` command itself, not in the input.'
checks:
  - name: yard is at the tip of main
    run: "cd /home/learner/lab/git-internals/refs-transaction/book && git rev-parse yard"
    expect: "a16f5d6e2aa142668b12cb57d5a92ca8acb46f99"
  - name: bakery is gone
    run: "cd /home/learner/lab/git-internals/refs-transaction/book && git show-ref --exists refs/heads/bakery || echo gone"
    expect: "gone"
  - name: The message landed on the new reference
    run: "cd /home/learner/lab/git-internals/refs-transaction/book && git reflog show yard"
    expect: "a16f5d6 yard@{0}: swapped by hand"
  - name: Two branches remain
    run: "cd /home/learner/lab/git-internals/refs-transaction/book && git rev-parse --verify --quiet yard >/dev/null && git show-ref --heads | wc -l"
    expect: "2"
setup: |
  REFS_DIR=/home/learner/lab/git-internals/refs-transaction
  @include shared/refs-start.sh
solution: |
  cd ~/lab/git-internals/refs-transaction/book
  printf "start\ncreate refs/heads/yard refs/heads/main\ndelete refs/heads/bakery\nprepare\ncommit\n" | git update-ref -m "swapped by hand" --stdin
  git show-ref --heads
  git reflog show yard
```

## Check yourself

```quiz
id: refs-what-is-a-branch
question: "Deleting a branch with one hundred commits on it frees how much?"
options:
  - id: a
    text: "Forty-one bytes, plus a log file; the commits are untouched and stay until garbage collection decides otherwise"
    correct: true
  - id: b
    text: "All one hundred commits, immediately"
  - id: c
    text: "Nothing at all; the reference file stays as a tombstone"
  - id: d
    text: "The commits that are not on another branch, immediately"
explanation: |
  A branch is a file holding one object name. Deleting it removes a name, and the commits it named become unreachable — which is not the same as removed. They stay readable by object name, they stay in `git fsck --unreachable`, and they stay in the reflog, until garbage collection eventually drops them.
```

```quiz
id: refs-packed-vs-loose
question: "`.git/packed-refs` says `refs/heads/main` is at `a16f5d6`, but `.git/refs/heads/main` exists and holds `63eb37f`. Which is main?"
options:
  - id: a
    text: "`63eb37f` — the loose file wins, and the packed line is stale until the next packing"
    correct: true
  - id: b
    text: "`a16f5d6` — the packed file is the canonical store once it exists"
  - id: c
    text: "Neither; the repository is corrupt and needs `git fsck`"
  - id: d
    text: "Whichever file has the newer modification time"
explanation: |
  Updates are written loose, and a loose reference shadows the packed entry for the same name. Both files existing is the normal state of a repository that has been packed and then used. This is why you ask Git — `git rev-parse`, `git show-ref`, `git for-each-ref` — rather than reading either file.
```

```quiz
id: refs-detached-head
question: "A script needs to know whether it is on a branch. Which check says so?"
options:
  - id: a
    text: "`git symbolic-ref -q HEAD`: it prints the branch and exits 0 when attached, and fails when HEAD holds a commit"
    correct: true
  - id: b
    text: "`git rev-parse HEAD`: it fails on a detached HEAD"
  - id: c
    text: "`test -f .git/HEAD`: the file only exists when a branch is checked out"
  - id: d
    text: "`git branch --show-current | wc -l`: it counts 1 either way"
explanation: |
  `git rev-parse HEAD` resolves to a commit in both states, so it answers nothing, and `.git/HEAD` always exists — detached merely means it holds an object name instead of `ref: refs/heads/<name>`. `git symbolic-ref` is the question itself: is HEAD symbolic? `git branch --show-current` works too, but it prints an empty line when detached, so a script must test for empty output rather than exit status.
```

```quiz
id: refs-transaction-rollback
question: "A `git update-ref --stdin` transaction creates one reference and deletes another, and the delete fails. What is the state afterwards?"
options:
  - id: a
    text: "Unchanged: a failed transaction rolls back every update in it, and the exit status is non-zero"
    correct: true
  - id: b
    text: "The create applied and the delete did not, so the repository is half updated"
  - id: c
    text: "Both applied; Git reports the failure but does not undo the work"
  - id: d
    text: "Unchanged, but Git reports success because `start: ok` was printed"
explanation: |
  `--stdin` is the transactional interface: Git takes every lock in the prepare stage, and if any one of them cannot be taken, nothing is written. The `ok` lines report stages, not individual updates, so a transaction that fails at `prepare` has already printed `start: ok` — read the exit status, not the last line.
```
