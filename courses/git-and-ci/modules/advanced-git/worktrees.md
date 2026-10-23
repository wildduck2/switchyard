---
id: worktrees
title: Worktrees
summary: "A repository can have more than one working tree checked out at once. git worktree add makes a second folder with its own HEAD, its own index and its own branch, sharing one object store and one set of branches with the first. That is how you fix something urgent without stashing, or read one branch while another is building. The rest of the command set — list, move, lock, remove and prune — is the bookkeeping that keeps the folders and the repository agreeing with each other."
minutes: 45
objectives:
  - "Add a second working tree for an existing branch with git worktree add"
  - "Explain what the .git file in a linked worktree points at, and read it with git rev-parse --git-dir and --git-common-dir"
  - "Read git worktree list and git worktree list --porcelain, including the detached, locked and prunable markers"
  - "Say which parts of a repository are shared between worktrees and which are per-worktree"
  - "Create a branch and its worktree in one command, and get a second look at a checked-out branch with --detach"
  - "Remove a worktree with git worktree remove, and clean up after a deleted folder with git worktree prune"
sources:
  - title: "git-worktree"
    url: https://git-scm.com/docs/git-worktree
  - title: "gitrepository-layout"
    url: https://git-scm.com/docs/gitrepository-layout
resources:
  - title: "git-config, core.worktree and extensions.worktreeConfig"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-extensionsworktreeConfig
    kind: reference
    note: "How to give one worktree settings of its own, when a shared config is not enough."
---

## One repository, two working trees

A clone is a repository plus one working tree. Most of the time that is all you need, and switching branches is how you move between pieces of work. It stops being enough the moment two pieces of work have to exist at the same time: a build running in one branch while you fix something in another, or two versions open side by side so you can read them together.

Cloning the repository again would do it, at the cost of a second copy of the history and a second set of branches that drift apart. A worktree is the other answer: one repository, several folders checked out of it.

```console runnable
$ mkdir -p ~/lab/advanced-git/trees/yard

$ cd ~/lab/advanced-git/trees/yard

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf "The yard opens at five.\n" > yard.md

$ git add -A

$ GIT_AUTHOR_DATE="2026-09-20T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-20T07:00:00+00:00" git commit -q -m "Start the yard book"

$ printf "Deck oven: 40 minutes\nRack oven: 25 minutes\n" > oven.md

$ git add -A

$ GIT_AUTHOR_DATE="2026-09-21T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-21T07:00:00+00:00" git commit -q -m "Add the oven list"

$ git switch -c signs
Switched to a new branch 'signs'

$ printf "Counter sign: open at seven.\n" > sign.md

$ git add -A

$ GIT_AUTHOR_DATE="2026-09-22T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-22T07:00:00+00:00" git commit -q -m "Write the counter sign"

$ git switch main
Switched to branch 'main'

$ printf "Deliveries leave at six.\n" >> yard.md

$ git add -A

$ GIT_AUTHOR_DATE="2026-09-23T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-23T07:00:00+00:00" git commit -q -m "Note the delivery window"

$ git log --oneline --graph --all
* f0c0e1d Note the delivery window
| * 329adf0 Write the counter sign
|/  
* 9a50de4 Add the oven list
* f49d96f Start the yard book

$ ls -A
.git
oven.md
yard.md
```

A perfectly ordinary repository: `main` with three commits, `signs` with one of its own, and `.git` is a directory.

```console runnable
$ git worktree add ../yard-signs signs
Preparing worktree (checking out 'signs')
HEAD is now at 329adf0 Write the counter sign

$ ls ~/lab/advanced-git/trees
yard
yard-signs

$ ls -A ../yard-signs
.git
oven.md
sign.md
yard.md

$ cat ../yard-signs/.git
gitdir: /home/learner/lab/advanced-git/trees/yard/.git/worktrees/yard-signs

$ ls .git/worktrees
yard-signs

$ cat .git/worktrees/yard-signs/gitdir
/home/learner/lab/advanced-git/trees/yard-signs/.git
```

`git worktree add ../yard-signs signs` made a folder next to this one with `signs` checked out in it. Three things to notice.

The new folder has the branch's files and a `.git` — but `.git` there is a *file*, not a directory, and it holds one line: `gitdir:` followed by a path inside the original repository. That is the whole trick. A linked worktree has no object store and no refs of its own; it has a pointer to the repository that owns it.

The repository has grown a `.git/worktrees/` directory with one entry per linked tree, named after the folder. That entry is where the linked tree's own HEAD and index live.

And the two point at each other: the worktree's `.git` file names the admin directory, and the admin directory's `gitdir` file names the worktree. Move one without telling Git and the pair stops matching, which is what `git worktree repair` and `git worktree prune` exist to sort out.

## Inside the linked tree

```console runnable
$ cd ../yard-signs

$ pwd
/home/learner/lab/advanced-git/trees/yard-signs

$ git status
On branch signs
nothing to commit, working tree clean

$ git log --oneline
329adf0 Write the counter sign
9a50de4 Add the oven list
f49d96f Start the yard book

$ ls
oven.md
sign.md
yard.md

$ git rev-parse --git-dir --git-common-dir --show-toplevel
/home/learner/lab/advanced-git/trees/yard/.git/worktrees/yard-signs
/home/learner/lab/advanced-git/trees/yard/.git
/home/learner/lab/advanced-git/trees/yard-signs
```

From inside, it is a repository like any other. `git status` says `On branch signs`, the log is the branch's log, and the files are the branch's files.

`git rev-parse` is where the difference shows. `--git-dir` is this worktree's own directory, the one under `.git/worktrees/`, which holds its HEAD, its index and its own `ORIG_HEAD` and merge state. `--git-common-dir` is the shared one — the real `.git` — which holds the objects, the branches, the tags, the remotes and the configuration. Every Git command uses both.

## What the list says

```console runnable
$ git worktree list
/home/learner/lab/advanced-git/trees/yard       f0c0e1d [main]
/home/learner/lab/advanced-git/trees/yard-signs 329adf0 [signs]

$ git worktree list --porcelain
worktree /home/learner/lab/advanced-git/trees/yard
HEAD f0c0e1d5eadcc2e9d4941cfdde7c565b87b74da7
branch refs/heads/main

worktree /home/learner/lab/advanced-git/trees/yard-signs
HEAD 329adf05ad41ea27d966a4b39ad16e1b078827e4
branch refs/heads/signs
```

`git worktree list` is one line per tree: the path, the commit, and the branch in brackets. The first line is always the main worktree, the one with the real `.git` directory.

`--porcelain` is the same information as records of `<key> <value>` lines separated by blank lines, which is what a script should read. `worktree` is the path, `HEAD` the full hash, and `branch` the full ref name. A detached tree gets `detached` instead of a branch line, a locked one gets `locked` with its reason, and one whose folder has gone gets `prunable` with the reason it cannot be used. All three appear further down this lesson.

## Shared and not shared

```console runnable
$ printf "Window sign: fresh at eleven.\n" >> sign.md

$ git add -A

$ GIT_AUTHOR_DATE="2026-09-24T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-24T07:00:00+00:00" git commit -q -m "Add the window sign"

$ git log --oneline -1
8cf4117 Add the window sign

$ cd ../yard

$ git log --oneline -1 signs
8cf4117 Add the window sign

$ git branch -v
* main  f0c0e1d Note the delivery window
+ signs 8cf4117 Add the window sign

$ git status --short

$ ls
oven.md
yard.md
```

The commit was made in the linked tree, and the main tree can see it immediately: `git log signs` from the original folder shows it, because there is only one branch called `signs` and only one object store holding its commits.

`git branch -v` from the main tree shows a `+` in front of `signs`. That marker means the branch is checked out in some other worktree. `*` is still the branch of the tree you are standing in.

And the main tree did not move. Its own `git status` is clean, `ls` shows only its own files, and `sign.md` is not there — the commit went to the branch, not to this folder.

So: the object store, the branches, the tags, the remotes, the configuration and the hooks are shared. HEAD, the index, the working tree, the bisect state and the in-progress merge or rebase state belong to one worktree each. That split is the whole design, and it is why two worktrees can be in the middle of two different operations at once without interfering.

## One branch, one tree

The sharing has one rule attached to it. A branch may be checked out in only one worktree at a time, because two trees moving the same branch would be two trees fighting over the same ref.

```console runnable
$ git switch signs
fatal: 'signs' is already used by worktree at '/home/learner/lab/advanced-git/trees/yard-signs'

$ git worktree add ../yard-again signs
Preparing worktree (checking out 'signs')
fatal: 'signs' is already used by worktree at '/home/learner/lab/advanced-git/trees/yard-signs'

$ git worktree add --detach ../yard-look signs
Preparing worktree (detached HEAD 8cf4117)
HEAD is now at 8cf4117 Add the window sign

$ git worktree list
/home/learner/lab/advanced-git/trees/yard       f0c0e1d [main]
/home/learner/lab/advanced-git/trees/yard-look  8cf4117 (detached HEAD)
/home/learner/lab/advanced-git/trees/yard-signs 8cf4117 [signs]

$ git worktree remove ../yard-look

$ git worktree list
/home/learner/lab/advanced-git/trees/yard       f0c0e1d [main]
/home/learner/lab/advanced-git/trees/yard-signs 8cf4117 [signs]
```

Both attempts fail the same way, with status 128: `fatal: 'signs' is already used by worktree at …`, naming the folder that has it. This is a feature — it is Git refusing to let you commit to one branch from two directions.

When you only want to *read* a branch that is already checked out, `--detach` is the way through: the new tree gets the same commit with a detached HEAD, so no ref is claimed and nothing is fighting. It is the right tool for a second look at a branch somebody else's build is using.

## Making a branch and a tree at once

```console runnable
$ git worktree add -b oven-fix ../yard-fix main
Preparing worktree (new branch 'oven-fix')
HEAD is now at f0c0e1d Note the delivery window

$ git branch -v
* main     f0c0e1d Note the delivery window
+ oven-fix f0c0e1d Note the delivery window
+ signs    8cf4117 Add the window sign

$ git worktree list
/home/learner/lab/advanced-git/trees/yard       f0c0e1d [main]
/home/learner/lab/advanced-git/trees/yard-fix   f0c0e1d [oven-fix]
/home/learner/lab/advanced-git/trees/yard-signs 8cf4117 [signs]

$ cd ../yard-fix

$ printf "Rack oven: 30 minutes\n" > oven.md

$ git add -A

$ GIT_AUTHOR_DATE="2026-09-25T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-25T07:00:00+00:00" git commit -q -m "Reset the rack oven time"

$ git log --oneline -1
ee9e550 Reset the rack oven time

$ cd ../yard

$ git log --oneline -1 oven-fix
ee9e550 Reset the rack oven time

$ cat oven.md
Deck oven: 40 minutes
Rack oven: 25 minutes
```

`git worktree add -b <branch> <path> <start-point>` creates the branch and checks it out in the new folder in one step: the usual way to start a piece of work that will live beside what you are already doing. `-B` does the same thing to a branch that already exists, resetting it.

The commit made in `../yard-fix` is on `oven-fix`, visible from the main tree, and `oven.md` in the main tree is untouched — the two folders hold two different versions of the same file at the same time, which is exactly what this is for.

## Defaults, and moving one

```console runnable
$ git worktree add ../yard-notes
Preparing worktree (new branch 'yard-notes')
HEAD is now at f0c0e1d Note the delivery window

$ git branch -v
* main       f0c0e1d Note the delivery window
+ oven-fix   ee9e550 Reset the rack oven time
+ signs      8cf4117 Add the window sign
+ yard-notes f0c0e1d Note the delivery window

$ git worktree list
/home/learner/lab/advanced-git/trees/yard       f0c0e1d [main]
/home/learner/lab/advanced-git/trees/yard-fix   ee9e550 [oven-fix]
/home/learner/lab/advanced-git/trees/yard-notes f0c0e1d [yard-notes]
/home/learner/lab/advanced-git/trees/yard-signs 8cf4117 [signs]

$ git worktree move ../yard-notes ../yard-scratch

$ git worktree list
/home/learner/lab/advanced-git/trees/yard         f0c0e1d [main]
/home/learner/lab/advanced-git/trees/yard-fix     ee9e550 [oven-fix]
/home/learner/lab/advanced-git/trees/yard-scratch f0c0e1d [yard-notes]
/home/learner/lab/advanced-git/trees/yard-signs   8cf4117 [signs]

$ ls ~/lab/advanced-git/trees
yard
yard-fix
yard-scratch
yard-signs

$ git worktree remove ../yard-scratch

$ git branch -D yard-notes
Deleted branch yard-notes (was f0c0e1d).

$ git worktree list
/home/learner/lab/advanced-git/trees/yard       f0c0e1d [main]
/home/learner/lab/advanced-git/trees/yard-fix   ee9e550 [oven-fix]
/home/learner/lab/advanced-git/trees/yard-signs 8cf4117 [signs]
```

With no branch named, `git worktree add <path>` makes a new branch named after the folder — `yard-notes` here — starting from HEAD. It is the quickest way to open a scratch tree.

`git worktree move` relocates a worktree and updates both halves of the pointer pair, which is what makes it different from `mv`. Moving the folder by hand leaves the admin directory pointing at a path that no longer exists, and the tree stops working until `git worktree repair` is run from it.

Removing the worktree does not remove the branch — `git branch -D yard-notes` is a separate step, and Git will not do it for you.

## Locking

A worktree on a removable disk, or on a machine that is not always on, is one that Git should not tidy away just because it cannot see the folder.

```console runnable
$ git worktree lock --reason "on the market stall laptop" ../yard-signs

$ git worktree list --porcelain
worktree /home/learner/lab/advanced-git/trees/yard
HEAD f0c0e1d5eadcc2e9d4941cfdde7c565b87b74da7
branch refs/heads/main

worktree /home/learner/lab/advanced-git/trees/yard-fix
HEAD ee9e550d4148864e814731782bef417b6163d644
branch refs/heads/oven-fix

worktree /home/learner/lab/advanced-git/trees/yard-signs
HEAD 8cf4117f9d61fcd5868c483bffc471cbbf178593
branch refs/heads/signs
locked on the market stall laptop


$ cat .git/worktrees/yard-signs/locked
on the market stall laptop

$ git worktree remove ../yard-signs
fatal: cannot remove a locked working tree, lock reason: on the market stall laptop
use 'remove -f -f' to override or unlock first

$ git worktree unlock ../yard-signs

$ git worktree list
/home/learner/lab/advanced-git/trees/yard       f0c0e1d [main]
/home/learner/lab/advanced-git/trees/yard-fix   ee9e550 [oven-fix]
/home/learner/lab/advanced-git/trees/yard-signs 8cf4117 [signs]
```

`git worktree lock --reason <text>` writes the reason into a `locked` file in the admin directory, `git worktree list --porcelain` reports it, and `git worktree remove` refuses, telling you both how to force it and how to undo it. `git worktree unlock` undoes it.

Locking also protects against `git worktree prune`, which is the real point: a locked worktree whose folder is temporarily unreachable stays registered instead of being cleaned up.

## Taking them away

```console runnable
$ git worktree remove ../yard-fix

$ git worktree list
/home/learner/lab/advanced-git/trees/yard       f0c0e1d [main]
/home/learner/lab/advanced-git/trees/yard-signs 8cf4117 [signs]

$ ls ~/lab/advanced-git/trees
yard
yard-signs

$ git branch -v
* main     f0c0e1d Note the delivery window
  oven-fix ee9e550 Reset the rack oven time
+ signs    8cf4117 Add the window sign

$ rm -rf ../yard-signs

$ git worktree list
/home/learner/lab/advanced-git/trees/yard       f0c0e1d [main]
/home/learner/lab/advanced-git/trees/yard-signs 8cf4117 [signs] prunable

$ git worktree list --porcelain
worktree /home/learner/lab/advanced-git/trees/yard
HEAD f0c0e1d5eadcc2e9d4941cfdde7c565b87b74da7
branch refs/heads/main

worktree /home/learner/lab/advanced-git/trees/yard-signs
HEAD 8cf4117f9d61fcd5868c483bffc471cbbf178593
branch refs/heads/signs
prunable gitdir file points to non-existent location


$ git worktree prune --verbose --dry-run
Removing worktrees/yard-signs: gitdir file points to non-existent location

$ git worktree prune

$ git worktree list
/home/learner/lab/advanced-git/trees/yard f0c0e1d [main]

$ ls .git/worktrees
ls: cannot access '.git/worktrees': No such file or directory
```

There are two ways a worktree goes away, and only one of them is tidy.

`git worktree remove <path>` is the tidy one: it checks that the tree has nothing uncommitted, deletes the folder, and deletes the admin directory. It refuses if there is work in there, and `-f` overrides that. The branch stays.

Deleting the folder with `rm -rf` is the other one. Nothing breaks, but the registration is left behind: `git worktree list` keeps showing the tree, now marked `prunable`, and `--porcelain` says why — `gitdir file points to non-existent location`. `git worktree prune` clears those out, and `--dry-run --verbose` prints what it would remove without removing it. Once the last one is gone, so is `.git/worktrees` itself.

```console runnable
$ git worktree list --porcelain
worktree /home/learner/lab/advanced-git/trees/yard
HEAD f0c0e1d5eadcc2e9d4941cfdde7c565b87b74da7
branch refs/heads/main


$ git branch -v
* main     f0c0e1d Note the delivery window
  oven-fix ee9e550 Reset the rack oven time
  signs    8cf4117 Add the window sign

$ git status --short

$ ls ~/lab/advanced-git/trees
yard
```

One worktree, three branches, nothing uncommitted, and one folder on disk. The branches that the removed worktrees were on are still there with their commits — removing a worktree is about folders, not about history.

## What to remember

`git worktree add <path> <branch>` checks a branch out in a second folder that shares the repository. The folder's `.git` is a file pointing into `.git/worktrees/<name>`, which holds that tree's HEAD and index; everything else — objects, branches, tags, config — is shared. The deeper layout is [[git-internals]].

A branch can be checked out in one worktree at a time; `--detach` is how you look at one that is taken. `-b` makes the branch and the tree together, and a bare `git worktree add <path>` names the branch after the folder.

`git worktree list` and `--porcelain` tell you what exists, including `detached`, `locked` and `prunable`. `git worktree remove` is the tidy way out, `git worktree prune` cleans up after folders deleted by hand, and `git worktree move` is how to relocate one without breaking the pointers.

Worktrees are a per-machine convenience, not something the history records: nothing about them is pushed, and a clone of this repository knows nothing about them. What *is* worth carrying over is the habit — [[branches-and-merging]] made branches cheap, and worktrees make having two of them open at once cheap too, which is the groundwork for the large-repository patterns in [[monorepo-operations]].

```quiz
id: worktree-dot-git
question: "In a linked worktree created by git worktree add, what is .git?"
options:
  - text: "A file holding a gitdir: line that points into .git/worktrees/<name> in the original repository"
    correct: true
  - "A full copy of the original .git directory"
  - "A symbolic link to the original .git directory"
  - "Nothing — a linked worktree has no .git at all"
explain: "It is one line of text. The linked tree has no objects and no refs of its own; the pointer is how every Git command run inside it finds the repository that owns it."
```

```quiz
id: worktree-shared
question: "Which of these is shared between all the worktrees of one repository?"
options:
  - text: "The object store and the branches"
    correct: true
  - "HEAD"
  - "The index"
  - "The state of an in-progress rebase"
explain: "Objects, refs, config, remotes and hooks live in the common directory and are shared. HEAD, the index, the working tree and in-progress operation state are per-worktree, which is what lets two trees be in the middle of two different things at once."
```

```quiz
id: worktree-same-branch
question: "You try to git switch signs in the main worktree, and signs is checked out in a linked one. What happens?"
options:
  - text: "Git refuses, naming the worktree that has it; --detach in a new worktree is the way to get a second look at it"
    correct: true
  - "Git switches, and the linked worktree is detached automatically"
  - "Git switches, and both worktrees now move the branch together"
  - "Git creates a copy of the branch with a numeric suffix"
explain: "Two trees moving one ref would be two trees fighting over it, so Git will not allow it. A detached worktree claims no ref and is the read-only way round."
```

```quiz
id: worktree-prune
question: "You deleted a linked worktree's folder with rm -rf. What does git worktree list show, and what clears it?"
options:
  - text: "The worktree is still listed, marked prunable, until git worktree prune removes the registration"
    correct: true
  - "Nothing is listed; Git notices the folder is gone and forgets it straight away"
  - "The worktree is listed as locked until it is unlocked"
  - "git worktree list fails until the folder is recreated"
explain: "The admin directory under .git/worktrees outlives the folder. prune removes the ones whose gitdir points nowhere, and --dry-run --verbose says what it would remove first."
```

```task
id: worktree-add-one
title: Two branches checked out at once
goal: |
  `~/lab/advanced-git/two/` holds a repository at `yard/` with a branch `signs` that is not checked out.

  Without switching branches in `yard/`, give `signs` a working tree of its own at `~/lab/advanced-git/two/yard-signs/`, and in it add the line `Window sign: fresh at eleven.` to the end of `sign.md` and commit it with the message `Add the window sign`.

  When you are done, `yard/` must still be on `main` with nothing uncommitted and no `sign.md` in it.
setup: |
  WORKTREE_DIR=/home/learner/lab/advanced-git/two
  @include shared/worktree-start.sh
hints:
  - 'git worktree add <path> <branch> checks an existing branch out in a new folder.'
  - 'The new folder is a working tree like any other: cd into it, edit, git add, git commit.'
  - 'Back in yard, git log signs sees the commit because the two folders share one repository.'
checks:
  - name: Two worktrees, one per branch
    run: cd /home/learner/lab/advanced-git/two/yard && git worktree list --porcelain | grep -E '^(worktree |branch |detached$)'
    expect: |
      worktree /home/learner/lab/advanced-git/two/yard
      branch refs/heads/main
      worktree /home/learner/lab/advanced-git/two/yard-signs
      branch refs/heads/signs
  - name: The commit was made on signs, with the line added
    run: cd /home/learner/lab/advanced-git/two/yard && git log --format=%s -2 signs && cat ../yard-signs/sign.md
    expect: |
      Add the window sign
      Write the counter sign
      Counter sign: open at seven.
      Window sign: fresh at eleven.
  - name: The main worktree never moved
    run: cd /home/learner/lab/advanced-git/two/yard && git log --format=%s -1 signs && git rev-parse --abbrev-ref HEAD && ls -1 && git status --short
    expect: |
      Add the window sign
      main
      oven.md
      yard.md
solution: |
  cd /home/learner/lab/advanced-git/two/yard
  git worktree add ../yard-signs signs
  cd ../yard-signs
  printf 'Window sign: fresh at eleven.\n' >> sign.md
  git add -A
  git commit -q -m 'Add the window sign'
  cd ../yard
  git worktree list
  git log --oneline -1 signs
```

```task
id: worktree-new-branch
title: A branch and its tree in one command
goal: |
  In `~/lab/advanced-git/fix/`, the rack oven time in `yard/oven.md` is wrong, and the fix should go on a branch of its own without disturbing what is checked out in `yard/`.

  In one command, make a branch called `oven-fix` starting from `main` and check it out in a new working tree at `~/lab/advanced-git/fix/yard-fix/`. In that tree, replace the whole of `oven.md` with the single line `Rack oven: 30 minutes` and commit it with the message `Reset the rack oven time`.

  `yard/` must be untouched: still on `main`, still holding both oven lines, nothing uncommitted.
setup: |
  WORKTREE_DIR=/home/learner/lab/advanced-git/fix
  @include shared/worktree-start.sh
hints:
  - 'git worktree add -b <branch> <path> <start-point> creates the branch and the tree together.'
  - 'Starting from main means naming main as the start point.'
  - 'printf with a single line and > replaces the file rather than appending to it.'
checks:
  - name: The new branch has a worktree of its own
    run: cd /home/learner/lab/advanced-git/fix/yard && git worktree list --porcelain | grep -E '^(worktree |branch |detached$)'
    expect: |
      worktree /home/learner/lab/advanced-git/fix/yard
      branch refs/heads/main
      worktree /home/learner/lab/advanced-git/fix/yard-fix
      branch refs/heads/oven-fix
  - name: The fix is one commit on oven-fix, on top of main
    run: cd /home/learner/lab/advanced-git/fix/yard && git log --format=%s -2 oven-fix && cat ../yard-fix/oven.md
    expect: |
      Reset the rack oven time
      Note the delivery window
      Rack oven: 30 minutes
  - name: The main worktree still has both oven lines
    run: cd /home/learner/lab/advanced-git/fix/yard && git log --format=%s -1 oven-fix && cat oven.md && git status --short
    expect: |
      Reset the rack oven time
      Deck oven: 40 minutes
      Rack oven: 25 minutes
solution: |
  cd /home/learner/lab/advanced-git/fix/yard
  git worktree add -b oven-fix ../yard-fix main
  cd ../yard-fix
  printf 'Rack oven: 30 minutes\n' > oven.md
  git add -A
  git commit -q -m 'Reset the rack oven time'
  cd ../yard
  git worktree list
  cat oven.md
```

```task
id: worktree-report
title: Write down what is checked out where
goal: |
  In `~/lab/advanced-git/report/`, open two more working trees beside `yard/`: one at `yard-signs/` with the branch `signs` checked out, and one at `yard-look/` holding the same commit as `main` but with a detached HEAD, so that it claims no branch.

  Then record the state for somebody else to read: save the machine-readable listing of all three worktrees into `trees.txt` inside `yard/`.

  Make no commits — this task is only about what is checked out where.
setup: |
  WORKTREE_DIR=/home/learner/lab/advanced-git/report
  @include shared/worktree-start.sh
hints:
  - 'git worktree add --detach <path> <commit> checks a commit out without claiming a branch.'
  - 'git worktree list --porcelain is the machine-readable listing.'
  - 'Redirect it into trees.txt from inside yard.'
checks:
  - name: The report names all three trees and what each holds
    run: cd /home/learner/lab/advanced-git/report/yard && grep -E '^(worktree |branch |detached$)' trees.txt
    expect: |
      worktree /home/learner/lab/advanced-git/report/yard
      branch refs/heads/main
      worktree /home/learner/lab/advanced-git/report/yard-look
      detached
      worktree /home/learner/lab/advanced-git/report/yard-signs
      branch refs/heads/signs
  - name: The commits in the report are the ones expected
    run: cd /home/learner/lab/advanced-git/report/yard && grep '^HEAD ' trees.txt
    expect: |
      HEAD f0c0e1d5eadcc2e9d4941cfdde7c565b87b74da7
      HEAD f0c0e1d5eadcc2e9d4941cfdde7c565b87b74da7
      HEAD 329adf05ad41ea27d966a4b39ad16e1b078827e4
  - name: Both new folders point back into the repository
    run: cd /home/learner/lab/advanced-git/report/yard && ls -1 trees.txt && cat ../yard-look/.git && cat ../yard-signs/.git
    expect: |
      trees.txt
      gitdir: /home/learner/lab/advanced-git/report/yard/.git/worktrees/yard-look
      gitdir: /home/learner/lab/advanced-git/report/yard/.git/worktrees/yard-signs
solution: |
  cd /home/learner/lab/advanced-git/report/yard
  git worktree add ../yard-signs signs
  git worktree add --detach ../yard-look main
  git worktree list
  git worktree list --porcelain > trees.txt
  cat trees.txt
```

```task
id: worktree-clean-up
title: Take two worktrees away
goal: |
  `~/lab/advanced-git/tidy-trees/` already has two linked worktrees beside `yard/`: `yard-signs/` on the branch `signs`, and `yard-look/` detached.

  Both are finished with. Take `yard-signs/` away the tidy way, with the command that deletes the folder and its registration together. Then delete the `yard-look/` folder by hand with `rm -rf`, look at what `git worktree list` says about it afterwards, and clear the leftover registration.

  When only `yard/` is left, save the machine-readable listing into `after.txt` inside it. Leave both branches alone — this is about folders, not history.
setup: |
  WORKTREE_DIR=/home/learner/lab/advanced-git/tidy-trees
  WORKTREE_SHAPE=added
  @include shared/worktree-start.sh
hints:
  - 'git worktree remove <path> is the tidy way; it deletes the folder and the registration.'
  - 'A folder deleted by hand leaves the registration behind, marked prunable in git worktree list.'
  - 'git worktree prune clears those; --dry-run --verbose says what it would clear first.'
checks:
  - name: Only the main worktree is left
    run: cd /home/learner/lab/advanced-git/tidy-trees/yard && grep -E '^(worktree |branch |detached$)' after.txt
    expect: |
      worktree /home/learner/lab/advanced-git/tidy-trees/yard
      branch refs/heads/main
  - name: Both folders are gone and so is the bookkeeping
    run: cd /home/learner/lab/advanced-git/tidy-trees/yard && ls -1 after.txt && ls -1 /home/learner/lab/advanced-git/tidy-trees && ls .git | grep -c worktrees
    expect: |
      after.txt
      yard
      0
  - name: The branches were not touched
    run: cd /home/learner/lab/advanced-git/tidy-trees/yard && ls -1 after.txt && git branch -v --format='%(refname:short) %(contents:subject)'
    expect: |
      after.txt
      main Note the delivery window
      signs Write the counter sign
solution: |
  cd /home/learner/lab/advanced-git/tidy-trees/yard
  git worktree remove ../yard-signs
  git worktree list
  rm -rf ../yard-look
  git worktree list
  git worktree prune --verbose --dry-run
  git worktree prune
  git worktree list
  git worktree list --porcelain > after.txt
  cat after.txt
```
