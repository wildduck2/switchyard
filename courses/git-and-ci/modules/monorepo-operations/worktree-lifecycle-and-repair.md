---
id: worktree-lifecycle-and-repair
title: "Worktree lifecycle and repair"
summary: "A worktree is a second working directory on the same repository, with its own HEAD and index and nothing else of its own. This lesson adds one, takes it apart to see which files are per-worktree and which are shared, then moves it the right way and the wrong way, repairs the wrong way, locks it, prunes it and removes it."
minutes: 80
objectives:
  - "Add a second working tree with `git worktree add`"
  - "Read the `.git` file, `gitdir`, `commondir` and `HEAD` of a worktree"
  - "Tell per-worktree state from state the worktree shares with the repository"
  - "Explain why two working trees cannot have the same branch checked out"
  - "Move a worktree with `git worktree move` and repair one moved by hand"
  - "Lock a worktree with a reason and read the refusal that follows"
  - "Prune the bookkeeping of a deleted worktree with `--dry-run` first"
sources:
  - title: "git-worktree(1)"
    url: https://git-scm.com/docs/git-worktree
  - title: "gitrepository-layout(5), the worktrees directory"
    url: https://git-scm.com/docs/gitrepository-layout
  - title: "Pro Git, Git Tools — Advanced Merging and multiple working trees"
    url: https://git-scm.com/book/en/v2/Git-Tools-Advanced-Merging
resources:
  - title: "git-worktree(1), the DETAILS section"
    url: https://git-scm.com/docs/git-worktree#_details
    kind: reference
    note: "The list of what is per-worktree and what is not, straight from the manual."
  - title: "git-prune(1)"
    url: https://git-scm.com/docs/git-prune
    kind: reference
    note: "A different prune: objects, not worktrees. The two are often confused."
---

## A second working directory

A clone gives you one working directory. Switching branches changes it, which means a long build, a half-finished rebase or an editor full of open files all belong to whichever branch you happen to be on.

A **worktree** is a second working directory attached to the same repository. It has its own checked-out branch, its own index and its own HEAD. It does not have its own objects, its own branches or its own configuration: those stay in the one repository and every worktree sees the same ones.

The lab is a small book with three branches.

```console runnable
$ cd ~/lab/monorepo-operations/worktrees

$ ls
book

$ cd book

$ git log --oneline --decorate --all
f6df6ce (nightwork) night: the bread timings
a51ee71 (HEAD -> main) yard: note the compost day
4d54cf9 bakery: the flour delivery
c2a8df4 (release) bakery: light the ovens
41395da yard: opening and locking
f928ce6 book: start the yard book

$ git branch -v
* main      a51ee71 yard: note the compost day
  nightwork f6df6ce night: the bread timings
  release   c2a8df4 bakery: light the ovens
```

Three branches, one directory. `nightwork` is one commit ahead of where it left `main`, and `release` sits two commits behind the tip.

## Adding one

`git worktree add <path> <branch>` makes a directory at that path with that branch checked out.

```console runnable
$ git worktree add ../night nightwork
Preparing worktree (checking out 'nightwork')
HEAD is now at f6df6ce night: the bread timings

$ ls ..
book
night

$ ls ../night
README.md
bakery
yard

$ git worktree list
/home/learner/lab/monorepo-operations/worktrees/book  a51ee71 [main]
/home/learner/lab/monorepo-operations/worktrees/night f6df6ce [nightwork]
```

The new directory holds a full checkout of `nightwork`, and `git worktree list` now reports two: the original — Git calls it the **main worktree** — and the one just added, each with its commit and its branch.

Nothing was cloned. The files were written out of the objects the repository already had.

## What is actually in it

The new directory has a `.git`, but it is a file, not a directory.

```console runnable
$ cat ../night/.git
gitdir: /home/learner/lab/monorepo-operations/worktrees/book/.git/worktrees/night

$ ls .git/worktrees/night
HEAD
ORIG_HEAD
commondir
gitdir
index
logs
refs

$ cat .git/worktrees/night/gitdir
/home/learner/lab/monorepo-operations/worktrees/night/.git

$ cat .git/worktrees/night/commondir
../..

$ cat .git/worktrees/night/HEAD
ref: refs/heads/nightwork

$ cat .git/HEAD
ref: refs/heads/main
```

That one line is the whole trick. The worktree's `.git` file points at a per-worktree administrative directory inside the main repository, and that directory holds the small number of things a second working tree needs of its own:

- `HEAD` — what this worktree has checked out, independent of the main one.
- `index` — this worktree's staging area.
- `gitdir` — a back-pointer to the directory holding the `.git` file, so the repository can find its worktree again.
- `commondir` — the way back to the shared repository, here two levels up.
- `logs` and `refs` — this worktree's reflog for HEAD, and the few refs that are per-worktree.

Everything else — objects, branches, tags, configuration, hooks — is read from the common directory, which is why `cat .git/HEAD` in the main worktree still says `main` while the other one says `nightwork`.

## Shared means shared

A commit made in the worktree lands in the one object store and moves the one branch.

```console runnable
$ cd ../night

$ echo "The second shift starts at three." >> bakery/night.md

$ git commit -q -a -m "night: the second shift"

$ git log --oneline -1
759c0ce night: the second shift

$ cd ../book

$ git log --oneline -1 nightwork
759c0ce night: the second shift

$ git worktree list
/home/learner/lab/monorepo-operations/worktrees/book  a51ee71 [main]
/home/learner/lab/monorepo-operations/worktrees/night 759c0ce [nightwork]

$ git status --short --branch
## main
```

The commit was made in `../night`, with the identity set in the main repository's configuration, and the main worktree's `git log` sees it on `nightwork` straight away. There is no fetch and no push between them; there is only one repository.

The main worktree's own status is untouched: it is still on `main` with nothing staged.

## One branch, one working tree

Because the branch is shared, two working trees cannot both have it checked out — one of them would be committing on top of the other.

```console runnable
$ git switch nightwork
fatal: 'nightwork' is already used by worktree at '/home/learner/lab/monorepo-operations/worktrees/night'

$ git worktree add ../second nightwork
Preparing worktree (checking out 'nightwork')
fatal: 'nightwork' is already used by worktree at '/home/learner/lab/monorepo-operations/worktrees/night'
```

Both the switch and a second `add` refuse, and both name the directory holding the branch, so the message is also how you find where your colleague — or your past self — left it. The way to work on the same branch in two places is `git worktree add --detach`, which checks out the commit without claiming the branch.

## Listing them for a script

The human-readable listing lines up columns, which is pleasant to read and painful to parse. `--porcelain` prints one field per line instead.

```console runnable
$ git worktree list --porcelain
worktree /home/learner/lab/monorepo-operations/worktrees/book
HEAD a51ee710aeecdc18d0c8919e8b3ec9d3344823ee
branch refs/heads/main

worktree /home/learner/lab/monorepo-operations/worktrees/night
HEAD 759c0cef88bf507e5225b1eff3cfa85404a0c7bd
branch refs/heads/nightwork
```

A stanza per worktree, separated by a blank line: the path, the commit, and the branch as a full refname. Later in this lesson a `locked` line joins them.

## Moving one

A worktree is a directory, but it is a directory the repository is holding a pointer to. `git worktree move` moves both.

```console runnable
$ git worktree move ../night ../nightshift

$ git worktree list
/home/learner/lab/monorepo-operations/worktrees/book       a51ee71 [main]
/home/learner/lab/monorepo-operations/worktrees/nightshift 759c0ce [nightwork]

$ cat ../nightshift/.git
gitdir: /home/learner/lab/monorepo-operations/worktrees/book/.git/worktrees/night

$ cat .git/worktrees/night/gitdir
/home/learner/lab/monorepo-operations/worktrees/nightshift/.git
```

The directory moved, the listing follows it, and the two pointers still agree: the worktree's `.git` file names the administrative directory, and that directory's `gitdir` file names the new location.

Notice what did not change: the administrative directory is still called `night`. Its name was taken from the directory name at the time it was created and is never renamed. It is a label, not a path.

## Moving one the wrong way

Nothing stops you from moving the directory with `mv`. The repository then holds a pointer to a path that no longer exists.

```console runnable
$ mv ../nightshift ../by-hand

$ git worktree list
/home/learner/lab/monorepo-operations/worktrees/book       a51ee71 [main]
/home/learner/lab/monorepo-operations/worktrees/nightshift 759c0ce [nightwork] prunable

$ git -C ../by-hand status --short --branch
## nightwork

$ git -C ../by-hand log --oneline -1
759c0ce night: the second shift
```

The entry is marked `prunable` — Git is saying it can no longer find that directory, so the bookkeeping looks like rubbish it could clear away.

The working tree itself is fine. Its `.git` file holds an absolute path into the administrative directory, and that directory has not moved, so commands run inside the worktree still work. It is only the back-pointer that is wrong. That is a dangerous half-state: the worktree works, and a `git worktree prune` would delete the bookkeeping out from under it.

## Repairing it

`git worktree repair` takes the path a worktree is at now and fixes the pointer.

```console runnable
$ git worktree repair ../by-hand
repair: gitdir incorrect: /home/learner/lab/monorepo-operations/worktrees/book/.git/worktrees/night/gitdir

$ git worktree list
/home/learner/lab/monorepo-operations/worktrees/book    a51ee71 [main]
/home/learner/lab/monorepo-operations/worktrees/by-hand 759c0ce [nightwork]

$ cat .git/worktrees/night/gitdir
/home/learner/lab/monorepo-operations/worktrees/by-hand/.git
```

It says what it corrected, the listing reports the real directory, and the entry is no longer prunable. The administrative directory is still `night`, with its reflog and its index intact, which is the difference between repairing and deleting-and-re-adding.

Run from the worktree with no argument, `git worktree repair` fixes the pointer the other way round — useful when the whole repository has moved and every `.git` file is stale.

## Locking one

A worktree on a removable disk, or on a network share that is not always mounted, looks deleted whenever it is away. A lock tells Git to leave it alone.

```console runnable
$ git worktree lock --reason "on a removable disk" ../by-hand

$ cat .git/worktrees/night/locked
on a removable disk

$ git worktree list --porcelain
worktree /home/learner/lab/monorepo-operations/worktrees/book
HEAD a51ee710aeecdc18d0c8919e8b3ec9d3344823ee
branch refs/heads/main

worktree /home/learner/lab/monorepo-operations/worktrees/by-hand
HEAD 759c0cef88bf507e5225b1eff3cfa85404a0c7bd
branch refs/heads/nightwork
locked on a removable disk


$ git worktree remove ../by-hand
fatal: cannot remove a locked working tree, lock reason: on a removable disk
use 'remove -f -f' to override or unlock first

$ git worktree unlock ../by-hand
```

The reason is stored in a `locked` file in the administrative directory, it appears in the porcelain listing as a `locked` line, and `git worktree remove` refuses and quotes it back. The refusal names the two ways out: unlock it first, or insist with `-f -f`. Prune skips locked worktrees for the same reason.

## Pruning what is really gone

Now delete the directory for real and let the bookkeeping go with it.

```console runnable
$ rm -rf ../by-hand

$ git worktree list
/home/learner/lab/monorepo-operations/worktrees/book    a51ee71 [main]
/home/learner/lab/monorepo-operations/worktrees/by-hand 759c0ce [nightwork] prunable

$ git worktree prune --dry-run
Removing worktrees/night: gitdir file points to non-existent location

$ ls .git/worktrees
night

$ git worktree prune -v
Removing worktrees/night: gitdir file points to non-existent location

$ ls .git/worktrees
ls: cannot access '.git/worktrees': No such file or directory

$ git worktree list
/home/learner/lab/monorepo-operations/worktrees/book a51ee71 [main]
```

`--dry-run` prints exactly what `prune` would do and does nothing, which is the version to run first when you are not sure whose worktree that was. The real run prints the same line with `-v` and removes the administrative directory; with the last one gone, Git removes `.git/worktrees` as well.

Both of those lines come out on standard error, not standard output, which is worth knowing before you pipe a dry run into `wc -l` and conclude there is nothing to clean up.

What prune does not touch is the branch. `nightwork` is a ref in the shared repository, and the commit made in that worktree is still on it. Pruning throws away a pointer to a directory, not work.

## Detaching, and removing properly

The last two pieces: a worktree with no branch, and the orderly way to get rid of one.

```console runnable
$ git worktree add -q ../rel release

$ git worktree add -q --detach ../old HEAD~2

$ git worktree list
/home/learner/lab/monorepo-operations/worktrees/book a51ee71 [main]
/home/learner/lab/monorepo-operations/worktrees/old  c2a8df4 (detached HEAD)
/home/learner/lab/monorepo-operations/worktrees/rel  c2a8df4 [release]

$ git worktree remove ../old

$ git worktree list
/home/learner/lab/monorepo-operations/worktrees/book a51ee71 [main]
/home/learner/lab/monorepo-operations/worktrees/rel  c2a8df4 [release]
```

`--detach` checks out a commit without claiming a branch, which is how you get two working trees on the same history — the listing shows it as a detached HEAD. And `git worktree remove` deletes the directory and the bookkeeping in one step, refusing if the working tree has changes you have not committed. It is `prune` that cleans up after `rm -rf`; `remove` is what you use instead of `rm -rf`.

## Where that leaves the book

```console runnable
$ ls ..
book
rel

$ git branch -v
* main      a51ee71 yard: note the compost day
  nightwork 759c0ce night: the second shift
+ release   c2a8df4 bakery: light the ovens

$ ls .git/worktrees
rel
```

One repository, two directories, three branches. The `+` in front of `release` is how `git branch` marks a branch that is checked out in another worktree — the same information as the refusal, in the listing you already read every day.

Worktrees are the cheapest thing in this module: no second clone, no second object store, and the same refs everywhere. What they cost is bookkeeping that can go stale, and the five commands in this lesson — `list`, `move`, `repair`, `lock`, `prune` — are the whole of keeping it honest. For how a worktree gets its own configuration, and what happens when two of them run at once, see [[git-internals]] for the layout underneath and [[refs-and-storage]] for which refs are per-worktree.

## Practice

```task
id: worktree-add-the-release-branch
title: Open a second working tree
goal: |
  Work in `~/lab/monorepo-operations/wt-add`, which holds one repository called `book`.

  Make a second working tree at `~/lab/monorepo-operations/wt-add/rel` with the `release` branch checked out, and leave `book` on `main`.
hints:
  - '`git worktree add <path> <branch>` takes the directory first and the branch second.'
  - 'Run it from inside `book`, and the path `../rel` lands beside it.'
  - 'Nothing has to be switched in `book` first — that is the point of a worktree.'
checks:
  - name: There are two working trees now
    run: "cd /home/learner/lab/monorepo-operations/wt-add/book && git worktree list | wc -l"
    expect: "2"
  - name: The new one is a pointer, not a second repository
    run: "cat /home/learner/lab/monorepo-operations/wt-add/rel/.git"
    expect: "gitdir: /home/learner/lab/monorepo-operations/wt-add/book/.git/worktrees/rel"
  - name: It has release checked out
    run: "cd /home/learner/lab/monorepo-operations/wt-add/rel && git rev-parse --abbrev-ref HEAD"
    expect: "release"
  - name: And the first one is still on main
    run: "cd /home/learner/lab/monorepo-operations/wt-add/rel && git -C ../book rev-parse --abbrev-ref HEAD"
    expect: "main"
setup: |
  WT_DIR=/home/learner/lab/monorepo-operations/wt-add
  @include shared/wt-start.sh
solution: |
  cd ~/lab/monorepo-operations/wt-add/book
  git worktree add ../rel release
  git worktree list
```

```task
id: worktree-repair-a-moved-tree
title: Find a worktree somebody moved
goal: |
  Work in `~/lab/monorepo-operations/wt-moved`. The repository `book` has a second working tree that was created as `night` and then moved with `mv` to `by-hand`, so `git worktree list` still names the old path and marks the entry prunable.

  Tell the repository where the directory went. Keep the administrative directory it already has — do not delete the entry and add it again.
hints:
  - '`git worktree repair <path>` is given the directory the worktree is at now.'
  - 'Run it from inside `book`.'
  - 'Pruning and re-adding would also make the listing look right, and would throw away that worktree HEAD reflog and index.'
checks:
  - name: Nothing is prunable any more
    run: "cd /home/learner/lab/monorepo-operations/wt-moved/book && git worktree list | grep -c prunable"
    expect: "0"
  - name: The listing names the directory that exists
    run: "cd /home/learner/lab/monorepo-operations/wt-moved/book && git worktree list | grep -c by-hand"
    expect: "1"
  - name: The back-pointer was corrected
    run: "cd /home/learner/lab/monorepo-operations/wt-moved/book && test \"$(git worktree list | grep -c by-hand)\" = \"1\" && cat .git/worktrees/night/gitdir"
    expect: "/home/learner/lab/monorepo-operations/wt-moved/by-hand/.git"
  - name: And the original administrative directory was kept
    run: "cd /home/learner/lab/monorepo-operations/wt-moved/book && test \"$(git worktree list | grep -c by-hand)\" = \"1\" && ls .git/worktrees"
    expect: "night"
setup: |
  WT_DIR=/home/learner/lab/monorepo-operations/wt-moved
  @include shared/wt-start.sh
  cd /home/learner/lab/monorepo-operations/wt-moved/book
  git worktree add -q ../night nightwork
  mv ../night ../by-hand
solution: |
  cd ~/lab/monorepo-operations/wt-moved/book
  git worktree repair ../by-hand
  git worktree list
```

```task
id: worktree-lock-the-removable-disk
title: Lock a worktree that comes and goes
goal: |
  Work in `~/lab/monorepo-operations/wt-lock`. The repository `book` has a second working tree at `night`, and it is going to live on a disk that gets unplugged.

  Lock it with the reason `on a removable disk`, so that a later `git worktree remove` refuses instead of deleting it.
hints:
  - '`git worktree lock` takes the worktree path, and `--reason` the sentence to store with it.'
  - 'The reason is one argument, so it needs quoting.'
  - 'Check your work with `git worktree list --porcelain`.'
checks:
  - name: The reason is recorded
    run: "cd /home/learner/lab/monorepo-operations/wt-lock/book && cat .git/worktrees/night/locked"
    expect: "on a removable disk"
  - name: And it shows in the porcelain listing
    run: "cd /home/learner/lab/monorepo-operations/wt-lock/book && git worktree list --porcelain | grep -c '^locked on a removable disk$'"
    expect: "1"
  - name: Removing it is refused
    run: "cd /home/learner/lab/monorepo-operations/wt-lock/book && git worktree remove ../night 2>&1 | grep -c 'cannot remove a locked'"
    expect: "1"
  - name: So the working tree is still there
    run: "test -d /home/learner/lab/monorepo-operations/wt-lock/night && echo 'still here'"
    expect: "still here"
setup: |
  WT_DIR=/home/learner/lab/monorepo-operations/wt-lock
  @include shared/wt-start.sh
  cd /home/learner/lab/monorepo-operations/wt-lock/book
  git worktree add -q ../night nightwork
solution: |
  cd ~/lab/monorepo-operations/wt-lock/book
  git worktree lock --reason "on a removable disk" ../night
  git worktree list --porcelain
```

```task
id: worktree-prune-what-is-gone
title: Clear up after an rm -rf
goal: |
  Work in `~/lab/monorepo-operations/wt-prune`. The repository `book` had a second working tree at `night`, and somebody deleted the directory with `rm -rf`, leaving the bookkeeping behind.

  Clear the bookkeeping out, and leave the `nightwork` branch alone.
hints:
  - '`git worktree prune --dry-run` says what would go, and `-v` says what went.'
  - 'Run it from inside `book`.'
  - 'A branch is a ref in the shared repository; prune has no reason to touch it.'
checks:
  - name: There is nothing left to prune
    run: "cd /home/learner/lab/monorepo-operations/wt-prune/book && git worktree prune --dry-run 2>&1 | wc -l"
    expect: "0"
  - name: One working tree is left
    run: "cd /home/learner/lab/monorepo-operations/wt-prune/book && git worktree list | wc -l"
    expect: "1"
  - name: The bookkeeping directory is gone
    run: "cd /home/learner/lab/monorepo-operations/wt-prune/book && test ! -e .git/worktrees && echo 'nothing left'"
    expect: "nothing left"
  - name: And the branch survived it
    run: "cd /home/learner/lab/monorepo-operations/wt-prune/book && test ! -e .git/worktrees && git branch --list nightwork --format='%(refname:short)'"
    expect: "nightwork"
setup: |
  WT_DIR=/home/learner/lab/monorepo-operations/wt-prune
  @include shared/wt-start.sh
  cd /home/learner/lab/monorepo-operations/wt-prune/book
  git worktree add -q ../night nightwork
  rm -rf /home/learner/lab/monorepo-operations/wt-prune/night
solution: |
  cd ~/lab/monorepo-operations/wt-prune/book
  git worktree prune --dry-run
  git worktree prune -v
  git worktree list
```

## Check yourself

```quiz
id: worktree-what-is-shared
question: "You commit in a worktree. Which of these does the main worktree see immediately, with no fetch?"
options:
  - id: a
    text: "The new commit and the moved branch, because objects and refs are shared"
    correct: true
  - id: b
    text: "Nothing, until you push from one to the other"
  - id: c
    text: "The commit, but the branch has to be updated by hand"
  - id: d
    text: "Everything, including the worktree's HEAD and index"
explanation: |
  A worktree has its own HEAD, index and HEAD reflog, and nothing else. Objects, branches, tags, configuration and hooks all live in the one common directory, so a commit made in one working tree is on the branch everywhere the moment it is made. The one thing the main worktree does not inherit is the other worktree's HEAD — that is what makes them separate.
```

```quiz
id: worktree-already-used
question: "`git switch nightwork` fails with a message naming another directory. What is Git protecting you from?"
options:
  - id: a
    text: "Two working trees committing on top of each other on one branch"
    correct: true
  - id: b
    text: "A branch being checked out while an editor has files open"
  - id: c
    text: "A detached HEAD, which worktrees cannot have"
  - id: d
    text: "Nothing; the restriction is a performance measure"
explanation: |
  The branch is a single ref in a single repository. If two working trees had it checked out, a commit in one would move the ref under the other, whose index and files still describe the old tip. Git refuses and names the directory holding it. When you genuinely want the same history in two places, `git worktree add --detach` checks out the commit and claims no branch.
```

```quiz
id: worktree-prunable-meaning
question: "After moving a worktree with `mv`, the listing marks it `prunable` but commands still work inside it. Which command fixes the state without losing that worktree's own files?"
options:
  - id: a
    text: "`git worktree repair <new path>`"
    correct: true
  - id: b
    text: "`git worktree prune`, then `git worktree add` again"
  - id: c
    text: "`git worktree move <old path> <new path>`"
  - id: d
    text: "`git worktree unlock <new path>`"
explanation: |
  Only the repository's back-pointer is stale: the `gitdir` file still names the old directory, so Git thinks the worktree is gone while the worktree's own `.git` file still finds the administrative directory. `repair` rewrites that one pointer. Pruning and re-adding would also produce a correct listing, at the cost of that worktree's HEAD reflog and index, and `move` cannot be used because the old path no longer exists.
```

```quiz
id: worktree-prune-and-branch
question: "A worktree directory was deleted with `rm -rf` and `git worktree prune -v` has removed its bookkeeping. What happened to the branch that was checked out in it?"
options:
  - id: a
    text: "It is untouched, with the commits made in that worktree still on it"
    correct: true
  - id: b
    text: "It was deleted along with the worktree"
  - id: c
    text: "It is still there, but detached from its commits"
  - id: d
    text: "It survives only if the worktree was locked"
explanation: |
  Prune removes an administrative directory whose `gitdir` file points nowhere — a pointer to a directory, not any history. The branch is an ordinary ref in the shared repository and the commits are ordinary objects, so both outlive the working tree they were made in. What is lost is that worktree's HEAD, index and HEAD reflog, which is why `git worktree remove` — which checks for uncommitted changes first — is the better way to finish with one.
```
