---
id: lost-stashes-and-staged-blobs
title: Dropped stashes and staged blobs
summary: "A dropped stash and a staged file you overwrote before committing have one thing in common: the content is in the object store and nothing points at it any more. git fsck lists exactly those objects, git cat-file reads them, and git stash store hangs a stash commit back on the stash list."
minutes: 50
objectives:
  - "Describe a stash entry as a commit with two or three parents, and name what each parent holds"
  - "Explain why the stash list is a reflog and what git stash drop therefore removes"
  - "Tell a dangling object from an unreachable one in git fsck output"
  - "Read a lost object with git cat-file -t, -s and -p, and a lost file with git show <commit>:<path>"
  - "Put a dropped stash back on the list with git stash store"
  - "Say what --no-reflogs changes, and how long an unreachable object survives"
sources:
  - title: "git-fsck"
    url: https://git-scm.com/docs/git-fsck
  - title: "git-stash, the discussion of the commit shape"
    url: https://git-scm.com/docs/git-stash#_discussion
  - title: "git-cat-file"
    url: https://git-scm.com/docs/git-cat-file
resources:
  - title: "git-stash, the store subcommand"
    url: https://git-scm.com/docs/git-stash#Documentation/git-stash.txt-store
    kind: reference
    note: "The plumbing-level command this lesson uses to put a dropped stash back on the list."
  - title: "git-prune"
    url: https://git-scm.com/docs/git-prune
    kind: reference
    note: "What eventually removes an unreachable object, and the grace period it honours."
---

## A stash is a commit

`git stash` does not have a storage format of its own. It makes commits, puts one of them in a ref called `refs/stash`, and resets your worktree. Everything in this lesson follows from that: if a stash is a commit, then losing a stash is losing a commit, and commits are very hard to lose for good.

The repository below has two commits, an edit in progress and one untracked file. `git stash push -u` takes both: `-u` adds untracked files to the stash, and `-m` gives the entry a message.

```console runnable
$ mkdir -p ~/lab/undo-and-recovery/lost

$ cd ~/lab/undo-and-recovery/lost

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

$ printf 'The yard opens at five.\nDeliveries leave at six.\n' > yard.md

$ printf 'Night loaves: 20\n' > night.md

$ git status --short
 M yard.md
?? night.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git stash push -u -m 'delivery window and the night list'
Saved working directory and index state On main: delivery window and the night list

$ git status --short

$ ls
oven.md
yard.md

$ git stash list
stash@{0}: On main: delivery window and the night list
```

After the push the worktree is clean, `night.md` is gone from `ls`, and `git stash list` has one entry. The entry is named `stash@{0}`, which should look familiar: it is a reflog selector. The stash list is the reflog of `refs/stash`, and that is the single most useful thing to know about stashes.

## Three parents

```console runnable
$ git cat-file -t refs/stash
commit

$ git cat-file -p refs/stash
tree e0f5db1dcf3ecfd08a94962b14f428577466d029
parent 50c1f662d6b288898fc4fa2b8a7368c762c37b4a
parent dfaa4b84c122f8cac6e8e2f34bcf87ad559b4d85
parent ada8a1403c156a55b2e2dcc644ddf0f2b05ca515
author Hillside Bakery <bakery@example.com> 1790060400 +0000
committer Hillside Bakery <bakery@example.com> 1790060400 +0000

On main: delivery window and the night list
$ git log --oneline -1 refs/stash^1
50c1f66 Add the oven list

$ git log --oneline -1 refs/stash^2
dfaa4b8 index on main: 50c1f66 Add the oven list

$ git log --oneline -1 refs/stash^3
ada8a14 untracked files on main: 50c1f66 Add the oven list

$ git ls-tree refs/stash^3
100644 blob 8692464d9d7a2742922ceca0c66d5e674f3fea10	night.md

$ git stash show --stat
 yard.md | 1 +
 1 file changed, 1 insertion(+)

$ git stash show -p
diff --git a/yard.md b/yard.md
index a731834..3b6937f 100644
--- a/yard.md
+++ b/yard.md
@@ -1 +1,2 @@
 The yard opens at five.
+Deliveries leave at six.
```

`git cat-file -t refs/stash` confirms the type: a commit. `git cat-file -p` prints it raw, and it has three `parent` lines, which no ordinary commit ever has.

The first parent, `refs/stash^1`, is `50c1f66 Add the oven list` — the commit you were sitting on when you stashed. The second, `refs/stash^2`, is a commit whose message reads `index on main: 50c1f66 Add the oven list`: it records what the index held. The third only exists because of `-u`, and its message reads `untracked files on main`; `git ls-tree` on it shows a tree with one entry, `night.md`. Without `-u` there is no third parent.

The stash commit's own tree is the worktree as it was. So one commit holds three snapshots: where you were, what was staged, and what was untracked — which is why applying a stash can restore all three.

`git stash show` defaults to a diff of the stash against its first parent, with `--stat` for the summary and `-p` for the patch. It reports only `yard.md`, because the untracked file is in the third parent and `git stash show` does not look there unless you ask it to with `-u`.

## Dropping it

```console runnable
$ git stash drop
Dropped refs/stash@{0} (8db3b508c96c1928f120d730a0f48818b93dbfa4)

$ git stash list

$ git log --oneline --all
50c1f66 Add the oven list
f49d96f Start the yard book

$ git fsck
dangling commit 8db3b508c96c1928f120d730a0f48818b93dbfa4
```

`git stash drop` prints the id of the commit it is dropping: `Dropped refs/stash@{0} (8db3b508c96c1928f120d730a0f48818b93dbfa4)`. That line is the rescue, free, if you still have it on screen.

What the drop actually did is small. It removed one entry from the reflog of `refs/stash`, and because that was the only entry, it removed the ref as well. The commit was not deleted: `git log --oneline --all` does not show it because no ref reaches it, and `git fsck` reports `dangling commit 8db3b50...`.

**Dangling** has a precise meaning in `fsck` output: the object is unreachable from any ref, and no other unreachable object points at it either. It is the top of a lost chunk of history, which is exactly what you want to find.

## Every object nothing points at

```console runnable
$ git fsck --unreachable
unreachable tree e0f5db1dcf3ecfd08a94962b14f428577466d029
unreachable tree a1f3833448e98c72084747de50f98ec2fd970822
unreachable blob 8692464d9d7a2742922ceca0c66d5e674f3fea10
unreachable commit ada8a1403c156a55b2e2dcc644ddf0f2b05ca515
unreachable commit 8db3b508c96c1928f120d730a0f48818b93dbfa4
unreachable blob 3b6937f6ab8ed45b7b4a0e43bd268a90d91a0fc5
unreachable commit dfaa4b84c122f8cac6e8e2f34bcf87ad559b4d85

$ git cat-file -t 8db3b50
commit

$ git show --stat --oneline 8db3b50
8db3b50 On main: delivery window and the night list

 yard.md | 1 +
 1 file changed, 1 insertion(+)

$ git cat-file -p 8692464
Night loaves: 20
```

`--unreachable` widens the report from the tops of lost chunks to everything inside them. Seven objects, and each one is part of the stash:

- `8db3b50`, the stash commit itself
- `dfaa4b8` and `ada8a14`, its index and untracked parents
- `e0f5db1`, the stash's tree, and `a1f3833`, the untracked parent's tree
- `3b6937f`, the blob with the two-line `yard.md`
- `8692464`, the blob with `night.md`

The two-commit history is not in the list, because `main` reaches it. `git cat-file -t` names the type of any of them, and `git cat-file -p` on the blob prints the file. The content was never in danger; only the names were.

This is also the answer to the question people ask first, which is whether a recovery needs a backup. It does not, as long as the objects are still there, and they are still there until garbage collection runs and decides they are old enough.

## Putting the stash back on the list

A dangling stash commit can be read with `git show`, applied with `git stash apply`, or put back where it came from.

```console runnable
$ git stash store -m 'delivery window and the night list' 8db3b50

$ git stash list
stash@{0}: delivery window and the night list

$ git stash show --stat
 yard.md | 1 +
 1 file changed, 1 insertion(+)

$ git stash pop
On branch main
Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   yard.md

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	night.md

no changes added to commit (use "git add" and/or "git commit -a")
Dropped refs/stash@{0} (8db3b508c96c1928f120d730a0f48818b93dbfa4)

$ git status --short
 M yard.md
?? night.md

$ cat yard.md
The yard opens at five.
Deliveries leave at six.

$ cat night.md
Night loaves: 20

$ git stash list
```

`git stash store` takes a commit and makes it the newest entry of the stash list, which means it writes `refs/stash` and appends to its reflog. `-m` sets the message; without it the entry is labelled as having been created by the command itself. There is no checking — `store` believes you that the commit is a stash — so give it a stash commit and not something else.

After that, the stash is an ordinary entry again. `git stash show --stat` works on it, and `git stash pop` applies it and drops it: `yard.md` is modified again, `night.md` is back as an untracked file, and the list is empty. The drop at the end of a pop is the same drop as before, so the commit is dangling again, which the next section uses.

## Taking one file back, without applying anything

Applying a whole stash is sometimes too much. If all you want is the one file, the stash commit is addressable and so is every path inside it.

```console runnable
$ git restore yard.md

$ rm night.md

$ git status --short

$ git fsck
dangling commit 8db3b508c96c1928f120d730a0f48818b93dbfa4

$ git show 8db3b50^3:night.md
Night loaves: 20

$ git show 8db3b50^3:night.md > night.md

$ cat night.md
Night loaves: 20

$ git status --short
?? night.md
```

The repository is put back to clean first: `git restore yard.md` throws away the modification and `rm night.md` removes the untracked file, so nothing is left of the pop. `git fsck` shows the stash commit dangling again.

`git show 8db3b50^3:night.md` is the whole trick. The `<commit>:<path>` syntax resolves a path inside a commit's tree and prints the file as it was there, and `^3` picks the untracked parent, which is where `night.md` lives. Redirecting that into a file writes it back into the worktree, untracked, exactly as it was stashed. Nothing was applied, no conflict was possible, and the stash commit is still dangling for the next time.

For a tracked file the same thing works without the `^3`: the stash's own tree holds the modified copies, so `git show 8db3b50:yard.md` would print the two-line version.

## A staged blob that was overwritten

Stashes are the dramatic case. The quieter one is a file you staged, edited again, and staged again before ever committing. The first content was written into the object store by the first `git add`, and the second `git add` replaced the index entry that pointed at it.

```console runnable
$ cd ~/lab/undo-and-recovery/lost

$ git init -q -b main drafts

$ cd drafts

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Night loaves: 20\nRye: 12\nSeeded: 8\n' > night.md

$ git add night.md

$ git ls-files -s night.md
100644 38f9f7dd2b0c064d0b77952f69ef1ef23649ba2d 0	night.md

$ printf 'Night loaves: 20\n' > night.md

$ git add night.md

$ git ls-files -s night.md
100644 8692464d9d7a2742922ceca0c66d5e674f3fea10 0	night.md

$ git fsck
dangling blob 38f9f7dd2b0c064d0b77952f69ef1ef23649ba2d

$ git cat-file -t 38f9f7d
blob

$ git cat-file -s 38f9f7d
35

$ git cat-file -p 38f9f7d
Night loaves: 20
Rye: 12
Seeded: 8

$ git cat-file -p 38f9f7d > draft.md

$ cat draft.md
Night loaves: 20
Rye: 12
Seeded: 8

$ git status --short
A  night.md
?? draft.md
```

`git ls-files -s` prints the index entry, including the blob id it points at, and running it before and after the second `git add` shows the entry switching from `38f9f7d` to `8692464`. Nothing else ever referred to `38f9f7d` — it was never in a commit — so it is dangling the moment the index entry changes, and `git fsck` says so.

`git cat-file` answers three questions about it: `-t` gives the type, `blob`; `-s` gives the size in bytes, `35`; `-p` prints the content, which is the three-line draft. Redirecting `-p` into a file is the recovery, and `git status --short` afterwards shows the index untouched with `A  night.md` and the recovered draft as a new untracked file.

Two warnings about this one. The window is narrower than it looks: a blob that was never in a commit is unreachable from the moment it is replaced, so it starts ageing towards collection immediately. And `git add` is what saved you — content you edited and never added is in no object at all, and no amount of `fsck` will find it.

## What --no-reflogs changes

`git fsck` treats reflogs as roots. Anything a reflog entry mentions counts as reachable, which is usually what you want and is sometimes exactly what you do not want.

```console runnable
$ rm draft.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the night loaves list'

$ git log --oneline
834fa1d Add the night loaves list
f49d96f Start the yard book

$ git reset --hard HEAD~1
HEAD is now at f49d96f Start the yard book

$ git log --oneline
f49d96f Start the yard book

$ git fsck --unreachable
unreachable blob 38f9f7dd2b0c064d0b77952f69ef1ef23649ba2d

$ git fsck --unreachable --no-reflogs
unreachable commit 834fa1d33de2fc9278bc8e289aff4f4dd1d87798
unreachable blob 8692464d9d7a2742922ceca0c66d5e674f3fea10
unreachable blob 38f9f7dd2b0c064d0b77952f69ef1ef23649ba2d
unreachable tree 3cb16c21579759c37498f8f86ebbdf84697c2daa

$ git reflog
f49d96f HEAD@{0}: reset: moving to HEAD~1
834fa1d HEAD@{1}: commit: Add the night loaves list
f49d96f HEAD@{2}: commit (initial): Start the yard book

$ git reflog expire --expire=now --expire-unreachable=now --all

$ git reflog

$ git fsck --unreachable
unreachable commit 834fa1d33de2fc9278bc8e289aff4f4dd1d87798
unreachable blob 8692464d9d7a2742922ceca0c66d5e674f3fea10
unreachable blob 38f9f7dd2b0c064d0b77952f69ef1ef23649ba2d
unreachable tree 3cb16c21579759c37498f8f86ebbdf84697c2daa
```

The night list is committed and then reset away with `--hard`. `git fsck --unreachable` reports only the old draft blob: the commit that was just reset away is in the `HEAD` reflog, so `fsck` considers it reachable and says nothing about it.

`git fsck --unreachable --no-reflogs` ignores the reflogs and the picture changes: the commit, its tree and both blobs are listed. That is the view that matters when you are asking what garbage collection would be allowed to remove, because expiry clears old reflog entries first and then prunes what has become unreachable.

Expiring the reflogs by hand makes the two views agree. `git reflog expire --expire=now --expire-unreachable=now --all` empties every reflog in the repository, `git reflog` prints nothing afterwards, and plain `git fsck --unreachable` now reports what `--no-reflogs` reported a moment ago. In a repository that has been left alone for a few months, `git gc` does this for you: reachable entries expire after 90 days, unreachable ones after 30, and an unreachable object with no reflog entry left is pruned once it is older than two weeks, which is `gc.pruneExpire`.

So the rescue window is real but finite, and it has a practical consequence: when you have just lost something, do not run `git gc --prune=now`, and do not clone the repository and throw the original away.

## Where that leaves things

```console runnable
$ cd ~/lab/undo-and-recovery/lost

$ ls
drafts
yard

$ git -C yard status --short
?? night.md

$ git -C yard log --oneline
50c1f66 Add the oven list
f49d96f Start the yard book

$ git -C drafts log --oneline
f49d96f Start the yard book

$ git -C drafts fsck
dangling commit 834fa1d33de2fc9278bc8e289aff4f4dd1d87798
dangling blob 38f9f7dd2b0c064d0b77952f69ef1ef23649ba2d
```

`yard` is back to its two commits with the recovered `night.md` beside them, and `drafts` has one commit and two dangling objects left over from the experiments — the commit the reset abandoned and the draft blob that was overwritten.

## What to remember

A stash entry is a commit. Its first parent is the commit you were on, its second holds the index, and a third holds the untracked files when you stashed with `-u`.

The stash list is the reflog of `refs/stash`, so `stash@{0}` is a reflog selector and `git stash drop` deletes a reflog entry, not a commit.

`git stash drop` and `git stash pop` both print the dropped commit's id.

`git fsck` lists dangling objects: unreachable, and not pointed at by another unreachable object. `git fsck --unreachable` lists everything unreachable, including the trees and blobs underneath.

`git cat-file -t`, `-s` and `-p` give an object's type, size and content. `git show <commit>:<path>` prints one file out of one commit, which recovers a single file from a stash without applying it.

`git stash store -m <message> <commit>` puts a stash commit back on the list.

A blob staged and then replaced by a second `git add` is dangling immediately, because no commit ever held it.

`git fsck` counts reflogs as roots; `--no-reflogs` is the view garbage collection will eventually take. Unreachable objects are pruned after a grace period, so recovery is urgent, not instant.

What `git fsck --lost-found` does with the same objects, and what cannot be recovered at all, is the next lesson. The object store these objects live in is [[git-internals]], and the commands that expire and prune them belong to [[maintenance-and-integrity]].

```quiz
id: lost-stash-is-a-commit
question: "How many parents does a stash entry created with git stash push -u have?"
options:
  - text: "Three: the commit you were on, a commit holding the index, and a commit holding the untracked files"
    correct: true
  - "One: the commit you were on"
  - "Two, always: the commit you were on and the worktree snapshot"
  - "None: a stash is not a commit"
explain: "Without -u a stash has two parents. The -u flag adds a third, whose tree holds the untracked files, which is why git stash show ignores them unless asked."
```

```quiz
id: lost-what-drop-removes
question: "git stash drop printed an id and the list is now empty. What was actually deleted?"
options:
  - text: "One entry in the reflog of refs/stash, and the ref itself once it was the last entry"
    correct: true
  - "The stash commit and every object under it"
  - "Nothing at all: drop only marks the entry hidden"
  - "The worktree changes the stash held"
explain: "The stash list is a reflog. Dropping removes the entry, leaving the commit in the object store with nothing pointing at it, which is what fsck then reports as dangling."
```

```quiz
id: lost-dangling-vs-unreachable
question: "A dropped stash left seven unreachable objects. Why does plain git fsck report only one of them?"
options:
  - text: "The other six are pointed at by the stash commit, so they are unreachable but not dangling"
    correct: true
  - "Plain git fsck only reports commits, never trees or blobs"
  - "The other six are still reachable from the index"
  - "fsck reports one object per run and has to be run repeatedly"
explain: "Dangling means unreachable and unreferenced by any other unreachable object. Reporting only those gives you the tops of the lost chunks instead of every object in them."
```

```quiz
id: lost-no-reflogs
question: "You reset --hard away a commit a minute ago. Why does git fsck --unreachable not list it?"
options:
  - text: "The reflog entry the reset wrote counts as a root, so the commit is still reachable as far as fsck is concerned"
    correct: true
  - "fsck ignores commits newer than two weeks"
  - "A reset deletes the commit object immediately"
  - "It is listed, but only with --lost-found"
explain: "Pass --no-reflogs to take the reflogs out of the root set. That is the view gc takes after the reflog entries themselves have expired."
```

```task
id: lost-store-the-dropped-stash
title: Put a dropped stash back on the list
goal: |
  In `~/lab/undo-and-recovery/gone-stash/yard` a stash held a change to `yard.md` and an untracked `night.md`. It was dropped, the list is empty, and the terminal that printed the id is gone.

  Find the stash commit and put it back on the stash list, so that `git stash list` has one entry again and `git stash show` describes the change it holds.

  Do not apply it: the worktree has to stay exactly as clean as it is now.
hints:
  - 'A dropped stash leaves one dangling commit, and git fsck reports dangling objects by default.'
  - 'git stash store takes a commit and makes it the newest stash entry.'
  - 'Nothing here needs git stash apply or pop.'
setup: |
  LOST_DIR=/home/learner/lab/undo-and-recovery/gone-stash
  LOST_SHAPE=stashed
  @include shared/lost-start.sh
checks:
  - name: refs/stash points at the original stash commit again
    run: cd /home/learner/lab/undo-and-recovery/gone-stash/yard && git rev-parse refs/stash && git stash show --stat
    expect: |
      8db3b508c96c1928f120d730a0f48818b93dbfa4
       yard.md | 1 +
       1 file changed, 1 insertion(+)
  - name: There is one entry and the worktree was not touched
    run: cd /home/learner/lab/undo-and-recovery/gone-stash/yard && git stash list | wc -l && git log --format=%s -1 && git status --short
    expect: |
      1
      Add the oven list
solution: |
  cd /home/learner/lab/undo-and-recovery/gone-stash/yard
  git fsck
  git show --stat --oneline 8db3b50
  git stash store -m 'delivery window and the night list' 8db3b50
  git stash list
```

```task
id: lost-take-one-file-back
title: Take one file out of a dropped stash
goal: |
  `~/lab/undo-and-recovery/one-file/yard` is in the same state: a stash holding a change to `yard.md` and an untracked `night.md` was dropped.

  Only `night.md` is wanted. Write it back into the worktree with the content it had when it was stashed.

  The change to `yard.md` must stay out of it, and the stash list must stay empty — do not store the stash and do not apply it.
hints:
  - 'The untracked files of a stash live in its third parent.'
  - 'git show <commit>:<path> prints one file out of one commit.'
  - 'A redirect is enough to put it back on disk.'
setup: |
  LOST_DIR=/home/learner/lab/undo-and-recovery/one-file
  LOST_SHAPE=stashed
  @include shared/lost-start.sh
checks:
  - name: night.md is back and nothing else came with it
    run: cd /home/learner/lab/undo-and-recovery/one-file/yard && cat night.md && git stash list | wc -l && cat yard.md && git status --short
    expect: |
      Night loaves: 20
      0
      The yard opens at five.
      ?? night.md
  - name: It is the stashed content, byte for byte
    run: cd /home/learner/lab/undo-and-recovery/one-file/yard && git hash-object night.md && git log --format=%s -1
    expect: |
      8692464d9d7a2742922ceca0c66d5e674f3fea10
      Add the oven list
solution: |
  cd /home/learner/lab/undo-and-recovery/one-file/yard
  git fsck
  git ls-tree 8db3b50^3
  git show 8db3b50^3:night.md > night.md
  cat night.md
```

```task
id: lost-recover-the-staged-draft
title: Recover a staged draft that was overwritten
goal: |
  In `~/lab/undo-and-recovery/clobbered/yard` a three-line draft of `night.md` was staged. The file was then overwritten with a one-line version and staged again, and the three-line draft was never committed.

  Get that draft back as a file called `draft.md` in the working directory.

  The index must not change: `night.md` stays staged with the one-line content it has now.
hints:
  - 'The first git add wrote the draft into the object store as a blob.'
  - 'git fsck reports it, because no commit and no index entry point at it any more.'
  - 'git cat-file -p prints an object, and a redirect puts it in a file.'
setup: |
  LOST_DIR=/home/learner/lab/undo-and-recovery/clobbered
  LOST_SHAPE=clobbered
  @include shared/lost-start.sh
checks:
  - name: The three-line draft is in draft.md
    run: cd /home/learner/lab/undo-and-recovery/clobbered/yard && cat draft.md
    expect: |
      Night loaves: 20
      Rye: 12
      Seeded: 8
  - name: The index still has the one-line version staged
    run: cd /home/learner/lab/undo-and-recovery/clobbered/yard && cat night.md && git status --short
    expect: |
      Night loaves: 20
      A  night.md
      ?? draft.md
solution: |
  cd /home/learner/lab/undo-and-recovery/clobbered/yard
  git fsck
  git cat-file -t 38f9f7d
  git cat-file -p 38f9f7d > draft.md
  cat draft.md
```

```task
id: lost-name-the-unreachable-commit
title: Name a commit the reflog has forgotten
goal: |
  `~/lab/undo-and-recovery/wiped/yard` had two commits. The second was reset away with `--hard`, and every reflog in the repository was expired afterwards, so `git reflog` is empty and there is nothing left to count back through.

  The commit is still in the object store. Find it and give it a name: a branch called `rescue`, pointing at that commit.

  Leave `main` where it is.
hints:
  - 'With the reflogs gone, fsck sees the commit as unreachable.'
  - 'git fsck --unreachable lists commits, trees and blobs; the commit is the one you want.'
  - 'git branch <name> <commit> works with any commit id.'
setup: |
  LOST_DIR=/home/learner/lab/undo-and-recovery/wiped
  LOST_SHAPE=wiped
  @include shared/lost-start.sh
checks:
  - name: rescue holds both commits
    run: cd /home/learner/lab/undo-and-recovery/wiped/yard && git log --format=%s rescue
    expect: |
      Add the oven list
      Start the yard book
  - name: It is the original commit and main did not move
    run: cd /home/learner/lab/undo-and-recovery/wiped/yard && git log --format=%H -1 rescue && git log --format=%s -1 main
    expect: |
      50c1f662d6b288898fc4fa2b8a7368c762c37b4a
      Start the yard book
solution: |
  cd /home/learner/lab/undo-and-recovery/wiped/yard
  git reflog
  git fsck --unreachable
  git branch rescue 50c1f66
  git log --oneline rescue
```
