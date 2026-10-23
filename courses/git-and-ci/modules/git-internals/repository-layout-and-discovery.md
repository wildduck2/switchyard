---
id: repository-layout-and-discovery
title: "Repository layout and discovery"
summary: "Every Git command begins by deciding which repository it is in and where that repository's files live, and `git rev-parse` will tell you every answer it reached. This lesson tours `.git`, asks for the git directory, the common directory, the top level and the prefix, reads `git repo info --all`, then does the same in a bare repository and in a linked worktree — where `.git` is a file, the git directory is somewhere else entirely, and the objects are shared."
minutes: 90
objectives:
  - "Name the files and directories a fresh `.git` contains"
  - "Ask for the repository's location with `git rev-parse --git-dir`, `--absolute-git-dir` and `--show-toplevel`"
  - "Report where you are inside it with `--show-prefix` and `--show-cdup`"
  - "Resolve a path inside the repository with `git rev-parse --git-path`"
  - "Summarise a repository with `git repo info --all` and `git repo structure`"
  - "Point Git at a repository from outside with `-C`, `--git-dir/--work-tree` and `GIT_DIR`/`GIT_WORK_TREE`"
  - "Tell a bare repository from a working one, and know what a bare one does not have"
  - "Read a linked worktree's `.git` file, its git directory and its common directory"
sources:
  - title: "gitrepository-layout(5)"
    url: https://git-scm.com/docs/gitrepository-layout
  - title: "git-rev-parse(1)"
    url: https://git-scm.com/docs/git-rev-parse
  - title: "git-worktree(1)"
    url: https://git-scm.com/docs/git-worktree
resources:
  - title: "git-repo(1)"
    url: https://git-scm.com/docs/git-repo
    kind: reference
    note: "New in Git 2.53: `info` and `structure` in one place."
  - title: "git(1) — environment variables"
    url: https://git-scm.com/docs/git#_environment_variables
    kind: reference
    note: "`GIT_DIR`, `GIT_WORK_TREE`, `GIT_CEILING_DIRECTORIES` and the rest."
---

## Where am I, and what am I looking at

Before a Git command can do anything it has to answer two questions: which repository is this, and where is its working tree? It answers them by walking up from the current directory looking for a `.git`, and everything after that — where objects go, where the index lives, whether there is a working tree at all — follows from what it finds.

Usually you never think about it. You think about it when a script runs in the wrong directory, when a hook needs a path, when a repository is bare, and when a worktree makes `.git` a file instead of a directory. The tool for all of those is `git rev-parse`, which will tell you every answer it reached.

The lab has a repository and a bare clone of it.

```console runnable
$ ls ..
book
yard.git

$ git log --oneline
a01830c book: the gate
9a5a9ab book: the opening page

$ ls
bakery
hours.md
```

## What is in a `.git`

```console runnable
$ ls .git
COMMIT_EDITMSG
HEAD
config
description
hooks
index
info
logs
objects
refs

$ cat .git/HEAD
ref: refs/heads/main

$ cat .git/config
[core]
	repositoryformatversion = 0
	filemode = true
	bare = false
	logallrefupdates = true
[user]
	name = Day Baker
	email = day@yard.example
```

Ten entries, and almost all of them have appeared in this module already:

- **`objects`** is the object store, loose and packed;
- **`refs`** and, once packing has happened, `packed-refs` hold the references;
- **`HEAD`** says which reference you are on;
- **`index`** is the staging area — one binary file, not a directory;
- **`logs`** holds the reflogs;
- **`config`** is the repository's own configuration, the `--local` scope of [[configuration-and-credentials]];
- **`hooks`** holds the sample scripts, **`info`** holds `exclude`, and **`description`** is for a web viewer nobody runs any more;
- **`COMMIT_EDITMSG`** is just the last commit message you typed, left behind.

`cat .git/config` is worth the look. `core.bare = false` is how Git knows this repository has a working tree at all, and the whole file is the text you edit with `git config`.

## Asking where everything is

```console runnable
$ git rev-parse --git-dir
.git

$ git rev-parse --absolute-git-dir
/home/learner/lab/git-internals/layout/book/.git

$ git rev-parse --git-common-dir
.git

$ git rev-parse --show-toplevel
/home/learner/lab/git-internals/layout/book

$ git rev-parse --is-inside-work-tree --is-bare-repository --is-inside-git-dir
true
false
false
```

Five answers, each with a job:

- **`--git-dir`** is the repository directory, printed relative to where you are if it can be;
- **`--absolute-git-dir`** is the same thing, always absolute — the one to use in a script;
- **`--git-common-dir`** is where the *shared* parts live, which is the same place here and will not be in a worktree;
- **`--show-toplevel`** is the root of the working tree;
- **`--is-inside-work-tree`**, **`--is-bare-repository`** and **`--is-inside-git-dir`** are the three yes-or-no questions, answered as `true` or `false`.

## Where you are inside it

```console runnable
$ cd bakery

$ git rev-parse --show-prefix
bakery/

$ git rev-parse --show-cdup
../

$ git rev-parse --show-toplevel
/home/learner/lab/git-internals/layout/book

$ git rev-parse --git-dir
/home/learner/lab/git-internals/layout/book/.git

$ cd ..
```

From a subdirectory, `--show-prefix` is the path from the top level down to you, with a trailing slash, and `--show-cdup` is the way back up. A script that must run at the root of the repository starts with `cd "$(git rev-parse --show-cdup)"`, which does the right thing — including doing nothing — wherever it was invoked.

Notice `--git-dir` changed its mind: from the top level it printed `.git`, and from `bakery` it printed an absolute path. It prints a relative path only when the relative path is `.git`, which is a good reason to ask for `--absolute-git-dir` whenever you intend to use the answer.

## Paths inside the repository

```console runnable
$ git rev-parse --git-path objects
.git/objects

$ git rev-parse --git-path HEAD
.git/HEAD

$ git rev-parse --git-path hooks
.git/hooks

$ git rev-parse --git-path index
.git/index
```

`--git-path` turns a name inside the repository into a usable path. Here it looks like simple concatenation, and in a worktree it will not be — `HEAD` and `index` move while `objects` does not — so a hook or script that wants a file under `.git` should ask for it rather than build the string itself.

## The summary commands

```console runnable
$ git repo info --all
layout.bare=false
layout.shallow=false
object.format=sha1
references.format=files

$ git repo structure | head -12
| Repository structure | Value |
| -------------------- | ----- |
| * References         |       |
|   * Count            |   1   |
|     * Branches       |   1   |
|     * Tags           |   0   |
|     * Remotes        |   0   |
|     * Others         |   0   |
|                      |       |
| * Reachable objects  |       |
|   * Count            |   8   |
|     * Commits        |   2   |
```

`git repo info --all`, new in Git 2.53, prints the facts that decide how everything else behaves: whether the repository is bare, whether it is shallow, which hash function it uses, and which reference backend it has. Four lines, machine-readable, and the answer to "why is this repository behaving oddly" more often than not.

`git repo structure` is the human-sized census: references by kind, reachable objects by type. It is a convenience over what [[maintenance-and-integrity]] measures more precisely, and a pleasant way to see a repository's shape at a glance.

## From outside

```console runnable
$ cd /home/learner

$ git rev-parse --git-dir
fatal: not a git repository (or any of the parent directories): .git

$ git -C /home/learner/lab/git-internals/layout/book rev-parse --absolute-git-dir
/home/learner/lab/git-internals/layout/book/.git
```

Outside a repository, the discovery walk reaches the root of the file system and gives up: `fatal: not a git repository (or any of the parent directories): .git`, exit status 128.

`git -C <path>` is the short way to fix that: it changes directory before doing anything else, so discovery starts where you meant it to.

```console runnable
$ cd /home/learner/lab/git-internals/layout

$ GIT_DIR=book/.git GIT_WORK_TREE=book git log --oneline -1
a01830c book: the gate

$ GIT_DIR=book/.git GIT_WORK_TREE=book git status --short

$ git --git-dir=book/.git --work-tree=book rev-parse --show-toplevel
/home/learner/lab/git-internals/layout/book
```

`--git-dir` and `--work-tree`, or the environment variables `GIT_DIR` and `GIT_WORK_TREE`, say it outright: here is the repository, here is the tree, do not go looking. This is the form hooks run in — Git sets `GIT_DIR` for them — and the form to reach for in [[embedding-git]], where the current directory is not something you control.

The trap is setting only one of them. `GIT_DIR` alone makes Git treat the current directory as the working tree, which is almost never what the author meant.

## A repository with no working tree

```console runnable
$ cd /home/learner/lab/git-internals/layout/yard.git

$ ls
HEAD
config
description
hooks
info
objects
packed-refs
refs

$ git rev-parse --is-bare-repository
true

$ git rev-parse --git-dir
.

$ git rev-parse --show-toplevel
fatal: this operation must be run in a work tree

$ git repo info --all
layout.bare=true
layout.shallow=false
object.format=sha1
references.format=files
```

A bare repository is the contents of a `.git` with no tree wrapped around it, which is why `ls` here looks like the listing from earlier with the working files removed. `--is-bare-repository` says `true`, the git directory is `.`, and `--show-toplevel` fails outright with `fatal: this operation must be run in a work tree` and exit status 128 — there is no top level to print.

This is what a server holds, and the reason you cannot push to a non-bare repository's checked-out branch without complaint. `git repo info --all` says `layout.bare=true`, which is the reliable way to ask: `core.bare` in the config can be absent or wrong, and this is derived.

## A worktree makes `.git` a file

```console runnable
$ cd /home/learner/lab/git-internals/layout/book

$ git worktree add ../rota -b rota
Preparing worktree (new branch 'rota')
HEAD is now at a01830c book: the gate

$ cat ../rota/.git
gitdir: /home/learner/lab/git-internals/layout/book/.git/worktrees/rota

$ ls -a ../rota
.
..
.git
bakery
hours.md
```

`git worktree add` gives one repository a second working tree on another branch — the everyday use is in [[advanced-git]]. What interests us here is the `.git` it creates: not a directory, a **file**, holding one line of text that points at a directory under the original repository.

A `.git` file with a `gitdir:` line is a redirection, and it is the same mechanism a submodule uses for its checkout and `git init --separate-git-dir` uses on purpose.

```console runnable
$ cd /home/learner/lab/git-internals/layout/rota

$ git rev-parse --git-dir
/home/learner/lab/git-internals/layout/book/.git/worktrees/rota

$ git rev-parse --git-common-dir
/home/learner/lab/git-internals/layout/book/.git

$ git rev-parse --show-toplevel
/home/learner/lab/git-internals/layout/rota

$ git rev-parse --git-path HEAD --git-path index --git-path objects --git-path refs/heads
/home/learner/lab/git-internals/layout/book/.git/worktrees/rota/HEAD
/home/learner/lab/git-internals/layout/book/.git/worktrees/rota/index
/home/learner/lab/git-internals/layout/book/.git/objects
/home/learner/lab/git-internals/layout/book/.git/refs/heads
```

Now the two directory questions give different answers, and this is the whole point of the pair:

- **`--git-dir`** is `…/book/.git/worktrees/rota`, the part of the repository that belongs to *this* worktree: its own `HEAD`, its own index, its own reflog for HEAD;
- **`--git-common-dir`** is `…/book/.git`, the part everyone shares: `objects`, `refs`, `config`, `packed-refs`.

`--git-path` proves it: `HEAD` and `index` resolve inside the worktree's directory, while `objects` and `refs/heads` resolve into the common one. A script that writes its state next to `HEAD` and one that writes next to `objects` are making different decisions about whether other worktrees see it.

```console runnable
$ git worktree list
/home/learner/lab/git-internals/layout/book a01830c [main]
/home/learner/lab/git-internals/layout/rota a01830c [rota]

$ ls ../book/.git/worktrees/rota
HEAD
ORIG_HEAD
commondir
gitdir
index
logs
refs

$ cat ../book/.git/worktrees/rota/gitdir
/home/learner/lab/git-internals/layout/rota/.git

$ cat ../book/.git/worktrees/rota/commondir
../..
```

The bookkeeping is two text files pointing at each other: `gitdir` in the repository holds the path of the worktree's `.git` file, and `commondir` holds `../..`, the way back to the shared directory. A worktree moved without `git worktree move` breaks the first of those, and `git worktree repair` exists to write it again — the subject of [[monorepo-operations]].

## What is shared, and what is not

```console runnable
$ git branch --list
+ main
* rota

$ git -C ../book branch --list
* main
+ rota

$ printf "Buns at eleven.\n" >> hours.md

$ git add hours.md

$ GIT_AUTHOR_DATE=2026-09-03T07:00:00+00:00 GIT_COMMITTER_DATE=2026-09-03T07:00:00+00:00 git commit -q -m "book: buns as well"

$ git -C ../book log --oneline rota
db44aa3 book: buns as well
a01830c book: the gate
9a5a9ab book: the opening page

$ git -C ../book status --short
```

`git branch --list` marks the branch checked out in *another* worktree with `+`, and that is more than decoration: Git refuses to check out a branch twice, because two trees moving one branch would be a mess.

Then the commit, and the point of the whole arrangement. A commit made in the worktree is in the main repository the instant it is written — same objects, same `refs/heads/rota` — while `git status` in the main repository shows nothing, because its index and its working tree are its own. Shared history, separate desks.

```console runnable
$ git worktree list
/home/learner/lab/git-internals/layout/book a01830c [main]
/home/learner/lab/git-internals/layout/rota db44aa3 [rota]

$ git rev-parse --git-common-dir
/home/learner/lab/git-internals/layout/book/.git

$ git -C ../book rev-parse --git-common-dir
.git
```

One repository, two trees, two tips, one common directory.

## Practice

```task
id: layout-report-where-you-are
title: Report the repository's geography
goal: |
  Work in `~/lab/git-internals/layout-where/book/bakery`.

  Write four lines into `~/lab/git-internals/layout-where/answers.txt`, in this order: the absolute path of the git directory, the top level of the working tree, the prefix of the current directory, and whether the repository is bare.
hints:
  - 'Every one of the four is a `git rev-parse` option.'
  - 'The absolute form of the git directory has its own option; do not build the path yourself.'
  - 'The last answer is the word `true` or the word `false`.'
checks:
  - name: Four lines, in order
    run: "cd /home/learner/lab/git-internals/layout-where && cat answers.txt"
    expect: |
      /home/learner/lab/git-internals/layout-where/book/.git
      /home/learner/lab/git-internals/layout-where/book
      bakery/
      false
  - name: The first line really is the git directory
    run: "cd /home/learner/lab/git-internals/layout-where && test -f \"$(sed -n 1p answers.txt)/HEAD\" && echo found"
    expect: "found"
  - name: The second really is the top level
    run: "cd /home/learner/lab/git-internals/layout-where && test -f \"$(sed -n 2p answers.txt)/hours.md\" && echo found"
    expect: "found"
  - name: Nothing in the repository changed
    run: "cd /home/learner/lab/git-internals/layout-where/book && test -s ../answers.txt && git status --porcelain | wc -l"
    expect: "0"
setup: |
  LAYOUT_DIR=/home/learner/lab/git-internals/layout-where
  @include shared/layout-start.sh
solution: |
  cd ~/lab/git-internals/layout-where/book/bakery
  git rev-parse --absolute-git-dir > ../../answers.txt
  git rev-parse --show-toplevel >> ../../answers.txt
  git rev-parse --show-prefix >> ../../answers.txt
  git rev-parse --is-bare-repository >> ../../answers.txt
  cat ../../answers.txt
```

```task
id: layout-add-a-worktree
title: Add a linked worktree and read its plumbing
goal: |
  Work in `~/lab/git-internals/layout-tree/book`.

  Add a second working tree at `~/lab/git-internals/layout-tree/rota` on a new branch called `rota`. Then write the contents of that worktree's `.git` into `~/lab/git-internals/layout-tree/pointer.txt`.
hints:
  - '`git worktree add <path> -b <branch>` does both halves.'
  - 'The `.git` in a linked worktree is a file, so `cat` works on it.'
  - 'Write the whole line, `gitdir:` and all.'
checks:
  - name: The worktree is registered
    run: "cd /home/learner/lab/git-internals/layout-tree/book && git worktree list | wc -l"
    expect: "2"
  - name: On its own branch
    run: "cd /home/learner/lab/git-internals/layout-tree/rota && git branch --show-current"
    expect: "rota"
  - name: Its .git is a file pointing into the repository
    run: "cd /home/learner/lab/git-internals/layout-tree && cat pointer.txt"
    expect: "gitdir: /home/learner/lab/git-internals/layout-tree/book/.git/worktrees/rota"
  - name: And it shares the object store
    run: "cd /home/learner/lab/git-internals/layout-tree/rota && git rev-parse --git-common-dir"
    expect: "/home/learner/lab/git-internals/layout-tree/book/.git"
setup: |
  LAYOUT_DIR=/home/learner/lab/git-internals/layout-tree
  @include shared/layout-start.sh
solution: |
  cd ~/lab/git-internals/layout-tree/book
  git worktree add ../rota -b rota
  cat ../rota/.git
  cat ../rota/.git > ../pointer.txt
  git worktree list
```

```task
id: layout-work-from-outside
title: Drive a repository you are not standing in
goal: |
  Work in `~/lab/git-internals/layout-outside`, the folder that *contains* the repository — do not change directory into `book`.

  Write the subject line of the repository's latest commit into `latest.txt`, and the full path of its working tree's top level into `toplevel.txt`, using Git's options for naming a repository from outside.
hints:
  - '`git -C <path>` runs as if it had changed directory first.'
  - '`--git-dir` and `--work-tree` name the two halves separately.'
  - '`git log -1 --format=%s` prints a subject and nothing else.'
checks:
  - name: The subject was read
    run: "cd /home/learner/lab/git-internals/layout-outside && cat latest.txt"
    expect: "book: the gate"
  - name: And the top level
    run: "cd /home/learner/lab/git-internals/layout-outside && cat toplevel.txt"
    expect: "/home/learner/lab/git-internals/layout-outside/book"
  - name: The repository was not disturbed
    run: "cd /home/learner/lab/git-internals/layout-outside && test -s latest.txt && git -C book status --porcelain | wc -l"
    expect: "0"
  - name: And no new repository was created out here
    run: "cd /home/learner/lab/git-internals/layout-outside && test -s toplevel.txt && test ! -e .git && echo clean"
    expect: "clean"
setup: |
  LAYOUT_DIR=/home/learner/lab/git-internals/layout-outside
  @include shared/layout-start.sh
solution: |
  cd ~/lab/git-internals/layout-outside
  git -C book log -1 --format=%s > latest.txt
  git --git-dir=book/.git --work-tree=book rev-parse --show-toplevel > toplevel.txt
  cat latest.txt toplevel.txt
```

```task
id: layout-inspect-the-bare-one
title: Inspect the bare clone
goal: |
  Work in `~/lab/git-internals/layout-bare/yard.git`.

  Write three lines into `~/lab/git-internals/layout-bare/bare.txt`: the `layout.bare` line exactly as `git repo info` prints it, the answer `git rev-parse` gives for whether this is a bare repository, and the number of branches the repository holds.
hints:
  - '`git repo info layout.bare` prints one line; `--all` prints them all.'
  - '`git rev-parse --is-bare-repository` answers the second.'
  - '`git for-each-ref refs/heads` or `git branch --list` can be counted with `wc -l`.'
checks:
  - name: Three lines, in order
    run: "cd /home/learner/lab/git-internals/layout-bare && cat bare.txt"
    expect: |
      layout.bare=true
      true
      1
  - name: It really has no working tree
    run: "cd /home/learner/lab/git-internals/layout-bare/yard.git && test -s ../bare.txt && ! git rev-parse --show-toplevel 2>/dev/null && echo none"
    expect: "none"
  - name: The objects are all there
    run: "cd /home/learner/lab/git-internals/layout-bare/yard.git && test -s ../bare.txt && git log --oneline | wc -l"
    expect: "2"
  - name: And nothing was checked out into it
    run: "cd /home/learner/lab/git-internals/layout-bare/yard.git && test -s ../bare.txt && test ! -e hours.md && echo clean"
    expect: "clean"
setup: |
  LAYOUT_DIR=/home/learner/lab/git-internals/layout-bare
  @include shared/layout-start.sh
solution: |
  cd ~/lab/git-internals/layout-bare/yard.git
  git repo info layout.bare > ../bare.txt
  git rev-parse --is-bare-repository >> ../bare.txt
  git branch --list | wc -l >> ../bare.txt
  cat ../bare.txt
```

## Check yourself

```quiz
id: layout-git-dir-relative
question: "A script runs `git rev-parse --git-dir`, saves the answer, then changes directory and uses it. What goes wrong?"
options:
  - id: a
    text: "The answer may be the relative path `.git`, which stops meaning the right thing as soon as you move; `--absolute-git-dir` avoids it"
    correct: true
  - id: b
    text: "Nothing: `--git-dir` is always absolute"
  - id: c
    text: "The answer is cached per process, so it goes stale after any Git command"
  - id: d
    text: "`--git-dir` fails outside the top level of the working tree"
explanation: |
  `--git-dir` prints `.git` when you are at the top level and an absolute path when you are not, which is the worst combination for a script: it works in testing and breaks in a subdirectory, or the other way round. `--absolute-git-dir` always answers absolutely, and `--git-path <name>` is better still when what you want is a file inside the repository.
```

```quiz
id: layout-worktree-dot-git
question: "In a linked worktree, `.git` is a file containing `gitdir: /path/to/book/.git/worktrees/rota`. What is that path?"
options:
  - id: a
    text: "This worktree's own part of the repository — its HEAD, index and HEAD reflog — while objects and refs stay in the common directory"
    correct: true
  - id: b
    text: "A complete copy of the repository, kept in sync by `git worktree`"
  - id: c
    text: "A temporary directory deleted when the worktree is removed, holding nothing of value"
  - id: d
    text: "A symbolic link to the main repository's `.git`"
explanation: |
  A worktree needs its own HEAD, index and ORIG_HEAD, because it is standing on a different branch with different staged content — and it needs nothing else of its own, because objects and refs are the repository, not the desk. `git rev-parse --git-dir` gives the private part, `--git-common-dir` the shared part, and `--git-path <name>` resolves a name to whichever of the two it belongs in.
```

```quiz
id: layout-bare-no-toplevel
question: "In a bare repository, `git rev-parse --show-toplevel` fails with `fatal: this operation must be run in a work tree`. Why is that the right answer?"
options:
  - id: a
    text: "A bare repository has no working tree at all, so there is no top level to print"
    correct: true
  - id: b
    text: "The working tree exists but is hidden until a branch is checked out"
  - id: c
    text: "`--show-toplevel` only works when `core.bare` is unset"
  - id: d
    text: "The repository is corrupt; a bare clone should still have a top level"
explanation: |
  Bare means exactly this: the repository directory with no tree wrapped around it, which is what a server wants and what `git clone --bare` makes. Commands that need files to read or write — `status`, `add`, `checkout`, `--show-toplevel` — have nothing to work on and say so. `git rev-parse --is-bare-repository` and `git repo info layout.bare` are the questions to ask first.
```

```quiz
id: layout-git-dir-env
question: "A script sets `GIT_DIR=/srv/book.git` and nothing else, then runs `git status` from `/tmp`. What does Git think the working tree is?"
options:
  - id: a
    text: "`/tmp` — with `GIT_DIR` set and `GIT_WORK_TREE` unset, the current directory becomes the working tree"
    correct: true
  - id: b
    text: "`/srv/book` — Git strips the `.git` suffix to find the tree"
  - id: c
    text: "There is none, and Git treats the repository as bare"
  - id: d
    text: "Git refuses to run until `GIT_WORK_TREE` is set as well"
explanation: |
  The two variables are independent, and setting one without the other is the classic way to get a command that appears to work and reports nonsense — `git status` will faithfully compare `/srv/book.git`'s index against whatever happens to be in `/tmp`. Set both, or use `git -C <path>`, which simply moves before discovery and leaves the normal rules in place.
```
