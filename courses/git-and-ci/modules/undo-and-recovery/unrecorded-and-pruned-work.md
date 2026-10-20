---
id: unrecorded-and-pruned-work
title: Unrecorded files and expired objects
summary: "Git can only give back what it wrote down. A staged file is an object and survives almost anything; an unstaged edit and an untracked file are nothing but bytes in your working directory, and a pruned object is gone from the repository for good. This lesson loses one of each, runs git fsck --lost-found over the wreckage, and recovers the rest from outside Git."
minutes: 50
objectives:
  - "Say which kinds of work in progress exist as objects and which exist only on disk"
  - "Use git hash-object and git cat-file -t to prove whether content was ever written to the store"
  - "Run git fsck --lost-found and read what it writes into .git/lost-found"
  - "Predict what git prune would remove, and why a young object is kept"
  - "Describe what a prune makes unrecoverable and what survives it on disk"
  - "Recover unrecorded content from a filesystem snapshot or an editor's local history"
sources:
  - title: "git-fsck, the --lost-found option"
    url: https://git-scm.com/docs/git-fsck#Documentation/git-fsck.txt---lost-found
  - title: "git-prune"
    url: https://git-scm.com/docs/git-prune
  - title: "git-hash-object"
    url: https://git-scm.com/docs/git-hash-object
resources:
  - title: "git-gc"
    url: https://git-scm.com/docs/git-gc
    kind: reference
    note: "The command that calls prune, and the settings that decide how long anything unreachable is kept."
  - title: "Visual Studio Code, Local History"
    url: https://code.visualstudio.com/docs/editing/workspaces/workspaces#_local-history
    kind: reference
    note: "The editor's own copies of files you have edited, which are not in Git and survive Git losing them."
---

## Three kinds of work in progress

The previous lessons recovered commits, branches, stashes and blobs. They all worked because the content had been written into the object store first. This lesson is about the line between what Git has written down and what it has not, because that line is exactly the line between recoverable and gone.

A working directory usually holds all three kinds at once.

```console runnable
$ mkdir -p ~/lab/undo-and-recovery/unrecorded

$ cd ~/lab/undo-and-recovery/unrecorded

$ git init -q -b main yard

$ cd yard

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ printf 'Deck oven: 40 minutes\n' > oven.md

$ git add yard.md oven.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Night loaves: 20\nRye: 12\n' > night.md

$ git add night.md

$ printf 'Deck oven: 40 minutes\nSecond deck: 50 minutes\n' > oven.md

$ printf 'ask about the flour delivery\n' > notes.md

$ git status --short
A  night.md
 M oven.md
?? notes.md
```

`git status --short` names them with its two columns. `A  night.md` is staged and not committed. ` M oven.md` is a tracked file with an edit that has not been staged. `?? notes.md` is untracked: Git knows nothing about it at all.

## The backup that runs anyway

```console runnable
$ mkdir -p ../snapshot

$ cp *.md ../snapshot/

$ ls ../snapshot
night.md
notes.md
oven.md
yard.md
```

That copy is not a clone and not a repository. It is what a backup tool, a synced folder or a scheduled copy would have: the files as they were at one moment, with no history and no index. It is here because two of the three pieces of work above cannot be recovered from Git later, and this is where they will have to come from.

## Which of them is an object

```console runnable
$ git ls-files -s night.md
100644 a394e7df83b083a9c62db6b62e2f0c1d8398262a 0	night.md

$ git cat-file -p a394e7d
Night loaves: 20
Rye: 12

$ git hash-object oven.md
1909ea988bee1615edfcb0333e91efe344762394

$ git cat-file -t 1909ea9
fatal: Not a valid object name 1909ea9

$ git hash-object notes.md
0b2cf084eb4befcd80aad33a89352af3875e989a

$ git cat-file -t 0b2cf08
fatal: Not a valid object name 0b2cf08
```

`git ls-files -s night.md` prints the index entry, including the blob id `a394e7d`, and `git cat-file -p` on that id prints the night list. Staging wrote the content into the object store. That is what `git add` does, before anything is committed.

`git hash-object oven.md` prints an id too, and it is tempting to read that as proof the content is stored. It is not. `git hash-object` computes the id the content *would* have; only `-w` writes the object. `git cat-file -t` on that id answers honestly: `fatal: Not a valid object name 1909ea9`. The edit to `oven.md` is in one place only, which is the file on disk.

`notes.md` is the same story and one step further out: it is not in the index, not in a commit, and its content has never been hashed into the store.

So of the three, one is in the repository and two are not.

## Losing all three

```console runnable
$ git rm -q --cached night.md

$ rm night.md

$ git restore oven.md

$ git clean -fd
Removing notes.md

$ git status --short

$ ls
oven.md
yard.md

$ cat oven.md
Deck oven: 40 minutes
```

Three ordinary commands, each of them something people run every day.

`git rm --cached night.md` takes the file out of the index without deleting it, and `rm night.md` then deletes it — between them, nothing points at the blob any more. `git restore oven.md` rewrites the file from the index, discarding the unstaged edit. `git clean -fd` deletes untracked files and directories, reporting `Removing notes.md` as it goes.

`git status --short` prints nothing and `ls` shows two files. The working directory looks like a clean checkout of the only commit. Two of those three changes took content with them that Git never held.

## What fsck can hand back

```console runnable
$ git fsck --lost-found
dangling blob a394e7df83b083a9c62db6b62e2f0c1d8398262a

$ ls -R .git/lost-found
.git/lost-found:
other

.git/lost-found/other:
a394e7df83b083a9c62db6b62e2f0c1d8398262a

$ cat .git/lost-found/other/a394e7df83b083a9c62db6b62e2f0c1d8398262a
Night loaves: 20
Rye: 12

$ cp .git/lost-found/other/a394e7df83b083a9c62db6b62e2f0c1d8398262a night.md

$ cat night.md
Night loaves: 20
Rye: 12

$ git status --short
?? night.md
```

`git fsck --lost-found` does what `git fsck` does and then writes what it found into `.git/lost-found`. Blobs and trees go in `other`, named by their id, with the object's content as the file's content. Commits go in `commit`.

Only one object came back: `a394e7d`, the night list. It is there because `git add` had written it, and it survived unstaging and deletion because deleting a file does not delete an object.

Copying the file out of `.git/lost-found/other` is the recovery. It is an ordinary file with ordinary content, so `cp` is enough, and the result shows up as untracked.

Nothing in that directory corresponds to the edit to `oven.md` or to `notes.md`, and nothing ever will. They were never objects. No flag to `fsck`, no deeper search and no third-party tool changes that; the only thing that would have saved them is `git add`, or a stash, which is also a commit.

## Lost commits go in a different folder

```console runnable
$ git add night.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the night loaves list'

$ git log --oneline
2cec93b Add the night loaves list
bada1d7 Start the yard book

$ git reset -q --hard HEAD~1

$ git log --oneline
bada1d7 Start the yard book

$ git fsck --lost-found
dangling commit 2cec93bb3c2cf16a6612567bed9993ac52a8affd

$ ls -R .git/lost-found
.git/lost-found:
commit
other

.git/lost-found/commit:
2cec93bb3c2cf16a6612567bed9993ac52a8affd

.git/lost-found/other:
a394e7df83b083a9c62db6b62e2f0c1d8398262a

$ cat .git/lost-found/commit/*
2cec93bb3c2cf16a6612567bed9993ac52a8affd

$ git show --stat --oneline $(cat .git/lost-found/commit/*)
2cec93b Add the night loaves list
 night.md | 2 ++
 1 file changed, 2 insertions(+)
```

The recovered night list is committed and then reset away, which makes the commit unreachable — the situation from the two previous lessons.

The second `git fsck --lost-found` adds `commit/2cec93b...` to the directory, and `other` still holds the blob from the first run: `fsck` adds to this folder and never tidies it.

The file in `commit` is different from the files in `other`. Its content is not the commit, it is the commit's id, one line of text. That is deliberate: a commit is not something you can copy back into your working directory, so what you get is the name, which `git show` and `git branch` accept. The command here reads the file in a substitution and shows the commit it names.

## What prune would take

```console runnable
$ git prune --dry-run --verbose

$ git reflog
bada1d7 HEAD@{0}: reset: moving to HEAD~1
2cec93b HEAD@{1}: commit: Add the night loaves list
bada1d7 HEAD@{2}: commit (initial): Start the yard book

$ git reflog expire --expire=now --expire-unreachable=now --all

$ git prune --dry-run --verbose
2cec93bb3c2cf16a6612567bed9993ac52a8affd commit
7308f45bffc15549098ea8d79ee02c5585870a46 tree
a394e7df83b083a9c62db6b62e2f0c1d8398262a blob

$ git fsck --unreachable
unreachable blob a394e7df83b083a9c62db6b62e2f0c1d8398262a
unreachable commit 2cec93bb3c2cf16a6612567bed9993ac52a8affd
unreachable tree 7308f45bffc15549098ea8d79ee02c5585870a46
```

`git prune --dry-run --verbose` lists what a prune would remove. The first run prints nothing at all, which deserves a second look, because `git fsck` has just reported one dangling commit and one dangling blob.

Two things are protecting them. The reflog still has an entry for the commit, and `git prune` treats reflogs as roots in the same way `git fsck` does. And `git prune` has a grace period: by default it only removes unreachable objects older than two weeks, so objects made minutes ago are kept even when nothing points at them.

Expiring the reflogs removes the first protection. The second `git prune --dry-run --verbose` then lists all three objects — the commit, its tree and the blob — each with its type, and `git fsck --unreachable` agrees.

## After the collection

```console runnable
$ git gc --prune=now

$ git fsck --unreachable

$ git cat-file -t $(cat .git/lost-found/commit/*)
fatal: git cat-file: could not get object info

$ git log --oneline
bada1d7 Start the yard book

$ ls
oven.md
yard.md
```

`git gc --prune=now` repacks the repository and prunes without the grace period. Afterwards `git fsck --unreachable` prints nothing, and `git cat-file -t` on the id in the lost-found file reports `fatal: git cat-file: could not get object info`.

That is the end of the line for those objects. There is no reflog entry, no ref, no pack and no loose file. Everything the previous lessons recovered was recovered before this point; nothing recovers anything after it.

This is why the advice in a panic is always the same. Stop. Do not run `git gc`, do not pass `--prune=now` to anything, do not delete and re-clone the repository, and make a copy of the whole directory before you try the first thing.

## The files lost-found left on disk

```console runnable
$ ls -R .git/lost-found
.git/lost-found:
commit
other

.git/lost-found/commit:
2cec93bb3c2cf16a6612567bed9993ac52a8affd

.git/lost-found/other:
a394e7df83b083a9c62db6b62e2f0c1d8398262a

$ cat .git/lost-found/other/a394e7df83b083a9c62db6b62e2f0c1d8398262a
Night loaves: 20
Rye: 12

$ cp .git/lost-found/other/a394e7df83b083a9c62db6b62e2f0c1d8398262a night.md

$ cat night.md
Night loaves: 20
Rye: 12

$ git status --short
?? night.md
```

One thing did survive the prune, and it is worth noticing. `.git/lost-found` is a directory of plain files. `git gc` does not touch it, so the blob file is still there with the night list in it, even though the object it was copied from no longer exists.

That makes `git fsck --lost-found` more than a report. Running it early, before anything is pruned, puts the content of every dangling object on disk, where no Git command will remove it. The commit files are only ids and go stale when the objects go, but anything in `other` is content you still have.

## The copy that was never in Git

```console runnable
$ ls ../snapshot
night.md
notes.md
oven.md
yard.md

$ cat ../snapshot/oven.md
Deck oven: 40 minutes
Second deck: 50 minutes

$ cat oven.md
Deck oven: 40 minutes

$ diff ../snapshot/oven.md oven.md
2d1
< Second deck: 50 minutes

$ cp ../snapshot/oven.md oven.md

$ cp ../snapshot/notes.md notes.md

$ git status --short
 M oven.md
?? night.md
?? notes.md

$ cat oven.md
Deck oven: 40 minutes
Second deck: 50 minutes
```

The snapshot taken at the start is now the only copy of two of the three pieces of work. `diff` shows what the repository is missing — the second deck line — and `cp` puts it back. `notes.md` comes back the same way, and `git status --short` shows them as exactly what they were before: an unstaged edit and an untracked file.

Nothing clever happened there. That is the point. Work that Git was never told about is recovered the way any other file is recovered: from a copy somebody made.

## Where the editor keeps its own history

Editors keep their own copies, and those copies are not in Git and do not care what Git did. In the sandbox the editor is VS Code, which stores its local history under its data directory.

```console runnable
$ ls -d ~/.openvscode-server/data/User/History
/home/learner/.openvscode-server/data/User/History

$ ls -A ~/.openvscode-server/data/User/History | wc -l
0

$ grep -rl "Second deck" ~/.openvscode-server/data/User/History
```

The directory exists and is empty, because nothing in this lesson was edited through the editor — every file here was written by `printf`. On a machine where you have been editing files in the editor, that directory holds a folder per file, each with an `entries.json` index and a numbered copy of the file for every save, and a search like the one above finds your lost line in a few milliseconds.

It is worth knowing about before you need it, along with the other places unrecorded content tends to survive: your editor's undo buffer in a tab that is still open, a terminal scrollback, a `.swp` file, and whatever your operating system's file history or your synced folder kept. Making the editor and Git agree about the rest of their jobs is [[environments-and-editors]].

## Where that leaves things

```console runnable
$ cd ~/lab/undo-and-recovery/unrecorded

$ ls
snapshot
yard

$ ls yard
night.md
notes.md
oven.md
yard.md

$ git -C yard log --oneline
bada1d7 Start the yard book

$ git -C yard status --short
 M oven.md
?? night.md
?? notes.md

$ git -C yard fsck --unreachable
```

One commit, three files, two of them untracked or modified — and the repository is clean of unreachable objects, because everything that was in it has either been recovered or pruned.

## What to remember

`git add` writes a blob. Until then, content exists only in your working directory, and no Git command can recover it.

`git hash-object` computes an id without storing anything; `-w` stores. `git cat-file -t <id>` is how you check whether an id is really in the store.

`git fsck --lost-found` writes dangling blobs and trees into `.git/lost-found/other` with their content, and dangling commits into `.git/lost-found/commit` as a one-line id.

`git prune` protects reflog entries and anything younger than two weeks. `git gc --prune=now` overrides both, and after it the objects are gone.

`.git/lost-found` is plain files and survives garbage collection, so running `git fsck --lost-found` early turns recoverable objects into ordinary files.

An unstaged edit, an untracked file and a pruned object come back only from outside Git: a filesystem snapshot, a synced folder, or the editor's own local history.

The repository with no objects left to lose, and the one whose objects have been corrupted rather than removed, is the next lesson. The object store and its packs are [[git-internals]], and the commands that decide when things are collected belong to [[maintenance-and-integrity]].

```quiz
id: unrecorded-which-survives
question: "You have a staged file, an unstaged edit and an untracked file. A clumsy sequence of commands loses all three. Which can git fsck find?"
options:
  - text: "Only the staged one: git add wrote its content into the object store, the other two were never written anywhere"
    correct: true
  - "All three, since fsck scans the working directory as well"
  - "None, because fsck only reports commits"
  - "The staged one and the unstaged edit, since both are tracked files"
explain: "Being tracked is not the same as being stored. Only the content of an object can be recovered, and only git add, git stash and git commit create objects."
```

```quiz
id: unrecorded-hash-object
question: "git hash-object draft.md prints an id. What does that tell you?"
options:
  - text: "What the id would be if the content were stored; nothing about whether it is"
    correct: true
  - "That the content is in the object store under that id"
  - "That the file is staged"
  - "That the file is tracked but modified"
explain: "Only -w writes the object. Check with git cat-file -t, which fails with a fatal error when the id names nothing."
```

```quiz
id: unrecorded-prune-dry-run
question: "git fsck reports a dangling commit, but git prune --dry-run lists nothing. Why?"
options:
  - text: "A reflog entry still mentions it, and in any case prune keeps unreachable objects younger than two weeks"
    correct: true
  - "prune only ever removes blobs"
  - "--dry-run never lists commits"
  - "fsck was wrong; the commit is reachable"
explain: "Expire the reflogs to remove the first protection and pass --prune=now to override the grace period. Both are deliberate safety margins."
```

```quiz
id: unrecorded-after-gc
question: "After git gc --prune=now, what is left of a dangling blob that fsck --lost-found had already copied out?"
options:
  - text: "The file in .git/lost-found/other, with the content in it: gc does not touch that directory"
    correct: true
  - "Nothing: gc deletes .git/lost-found along with the objects"
  - "The object, since lost-found files count as references"
  - "A placeholder file containing the id"
explain: "Blobs and trees are copied out with their content, so the copy outlives the object. Files in .git/lost-found/commit hold only an id and go stale when the commit is pruned."
```

```task
id: unrecorded-pull-it-out-of-lost-found
title: Take a file back out of lost-found
goal: |
  In `~/lab/undo-and-recovery/swept/yard` a night loaves list was staged and then lost: the file was unstaged with `git rm --cached` and deleted from the working directory, and it was never committed.

  The blob that `git add` wrote is still in the repository. Have Git write out everything it cannot reach, and put `night.md` back in the working directory with its two lines.

  Leave it untracked; nothing needs to be staged or committed.
hints:
  - 'git fsck --lost-found both reports and writes what it finds.'
  - 'Blobs land in .git/lost-found/other, named by their id, with the content in the file.'
  - 'Recovering it is a copy, not a Git command.'
setup: |
  UNRECORDED_DIR=/home/learner/lab/undo-and-recovery/swept
  UNRECORDED_SHAPE=cleaned
  @include shared/unrecorded-start.sh
checks:
  - name: night.md is back, untracked
    run: cd /home/learner/lab/undo-and-recovery/swept/yard && cat night.md && git status --short
    expect: |
      Night loaves: 20
      Rye: 12
      ?? night.md
  - name: It came out of the object store, through lost-found
    run: cd /home/learner/lab/undo-and-recovery/swept/yard && git hash-object night.md && ls .git/lost-found/other
    expect: |
      a394e7df83b083a9c62db6b62e2f0c1d8398262a
      a394e7df83b083a9c62db6b62e2f0c1d8398262a
solution: |
  cd /home/learner/lab/undo-and-recovery/swept/yard
  git fsck --lost-found
  ls -R .git/lost-found
  cp .git/lost-found/other/a394e7df83b083a9c62db6b62e2f0c1d8398262a night.md
  cat night.md
```

```task
id: unrecorded-take-the-edit-from-the-snapshot
title: Recover an edit Git never saw
goal: |
  In `~/lab/undo-and-recovery/edit-gone/yard` an unstaged edit to `oven.md` added a line about a second deck. It was discarded with `git restore`, and the file is back to the one line the commit has.

  That edit was never staged, so the repository has nothing to give back. Beside the repository there is a `snapshot` folder, a plain copy of the files taken while the edit was still there.

  Put the second deck line back into `oven.md`, as an unstaged change. Do not restore anything else from the snapshot and do not commit.
hints:
  - 'git fsck will not help here; check whether the content was ever an object before you try.'
  - 'The snapshot is one directory up from the repository.'
  - 'A copy over the file is all it takes.'
setup: |
  UNRECORDED_DIR=/home/learner/lab/undo-and-recovery/edit-gone
  UNRECORDED_SHAPE=cleaned
  @include shared/unrecorded-start.sh
checks:
  - name: oven.md has both lines again, unstaged
    run: cd /home/learner/lab/undo-and-recovery/edit-gone/yard && cat oven.md && git status --short
    expect: |
      Deck oven: 40 minutes
      Second deck: 50 minutes
       M oven.md
  - name: Nothing else came back with it
    run: cd /home/learner/lab/undo-and-recovery/edit-gone/yard && cat oven.md | wc -l && ls
    expect: |
      2
      oven.md
      yard.md
solution: |
  cd /home/learner/lab/undo-and-recovery/edit-gone/yard
  git fsck --lost-found
  cat ../snapshot/oven.md
  diff ../snapshot/oven.md oven.md
  cp ../snapshot/oven.md oven.md
  git status --short
```

```task
id: unrecorded-save-it-before-the-prune
title: Save an object before the repository is collected
goal: |
  `~/lab/undo-and-recovery/doomed/yard` has one unreachable blob in it, holding a night loaves list, and the repository is about to be repacked and collected.

  Write that content out of the repository first: save it as `~/lab/undo-and-recovery/doomed/rescued/night.md`, outside `.git`, where no Git command will remove it.

  Then collect the repository, so that `git fsck --unreachable` reports nothing at all. The working directory and the one commit stay as they are.
hints:
  - 'git fsck --unreachable names the blob; git cat-file -p prints it.'
  - 'A redirect writes it wherever you like, including outside the repository.'
  - 'An object this young survives a plain prune; gc needs --prune=now, and the reflogs have to go first.'
setup: |
  UNRECORDED_DIR=/home/learner/lab/undo-and-recovery/doomed
  UNRECORDED_SHAPE=cleaned
  @include shared/unrecorded-start.sh
checks:
  - name: The content is saved outside the repository
    run: cd /home/learner/lab/undo-and-recovery/doomed && cat rescued/night.md
    expect: |
      Night loaves: 20
      Rye: 12
  - name: The repository has nothing unreachable left
    run: cd /home/learner/lab/undo-and-recovery/doomed/yard && git fsck --unreachable | wc -l && git log --format=%s && ls
    expect: |
      0
      Start the yard book
      oven.md
      yard.md
solution: |
  cd /home/learner/lab/undo-and-recovery/doomed/yard
  git fsck --unreachable
  mkdir -p ../rescued
  git cat-file -p a394e7d > ../rescued/night.md
  cat ../rescued/night.md
  git reflog expire --expire=now --expire-unreachable=now --all
  git gc --prune=now
  git fsck --unreachable
```

```task
id: unrecorded-rebuild-from-the-snapshot
title: Rebuild after everything has been collected
goal: |
  `~/lab/undo-and-recovery/swept-clean/yard` has been through a full collection: the reflogs were expired and `git gc --prune=now` was run, so `git fsck --unreachable` finds nothing and the night loaves list is not in the repository in any form.

  The `snapshot` folder beside it still has the file. Put `night.md` back and commit it, with the message `Add the night loaves list`, so that it cannot be lost that way again.

  The working directory must be clean afterwards, and the first commit stays where it is.
hints:
  - 'Check the object store first, so you know the snapshot really is the only copy.'
  - 'The snapshot is a plain directory of files, one level up.'
  - 'Copy, add, commit.'
setup: |
  UNRECORDED_DIR=/home/learner/lab/undo-and-recovery/swept-clean
  UNRECORDED_SHAPE=pruned
  @include shared/unrecorded-start.sh
checks:
  - name: The night list is committed
    run: cd /home/learner/lab/undo-and-recovery/swept-clean/yard && git log --format=%s && cat night.md
    expect: |
      Add the night loaves list
      Start the yard book
      Night loaves: 20
      Rye: 12
  - name: It is the same content as the snapshot and the tree is clean
    run: cd /home/learner/lab/undo-and-recovery/swept-clean/yard && git rev-list --count HEAD && git hash-object night.md && git status --short
    expect: |
      2
      a394e7df83b083a9c62db6b62e2f0c1d8398262a
solution: |
  cd /home/learner/lab/undo-and-recovery/swept-clean/yard
  git fsck --unreachable
  cp ../snapshot/night.md night.md
  git add night.md
  git commit -q -m 'Add the night loaves list'
  git log --oneline
```
