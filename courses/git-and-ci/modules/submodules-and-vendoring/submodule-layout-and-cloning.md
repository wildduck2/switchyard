---
id: submodule-layout-and-cloning
title: "Submodule layout and cloning"
summary: "A submodule is one repository recorded inside another by commit id. Three separate pieces of state make that work — a file in the tree, an entry in the tree, and a line in the local config — and almost every submodule complaint is one of the three being out of step with the other two. This lesson takes them apart."
minutes: 90
objectives:
  - "Read a gitlink in `git ls-tree`, and see why the superproject does not hold that object"
  - "Read `.gitmodules` as what it is, a config file tracked in the tree"
  - "Tell the three states `git submodule status` reports apart"
  - "Find a submodule's real repository under `.git/modules`"
  - "Clone without submodules, then `git submodule init` and `git submodule update`"
  - "Clone everything at once with `--recurse-submodules`"
  - "Move a stray submodule repository into place with `git submodule absorbgitdirs`"
sources:
  - title: "git-submodule(1)"
    url: https://git-scm.com/docs/git-submodule
  - title: "gitmodules(5)"
    url: https://git-scm.com/docs/gitmodules
  - title: "git-clone(1), --recurse-submodules"
    url: https://git-scm.com/docs/git-clone#Documentation/git-clone.txt---recurse-submodulesltpathspecgt
resources:
  - title: "gitsubmodules(7)"
    url: https://git-scm.com/docs/gitsubmodules
    kind: reference
    note: "The whole model in one page: gitlinks, the three pieces of state, and what counts as active."
  - title: "git-config(1), protocol.allow"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-protocolallow
    kind: reference
    note: "Why the file transport is refused for submodules unless it is asked for on the command line."
---

## Three pieces of state

A submodule is not a copy of another project. It is a recorded decision: *at this commit, this directory is that other repository at that exact commit.*

Making that work takes three things, kept in three different places, and they are the key to the whole subject:

1. **A gitlink in the tree.** An entry with mode `160000`, holding a commit id from a different repository. This is the pin.
2. **A line in `.gitmodules`.** A tracked file saying which URL that path comes from. This travels with the project.
3. **A line in `.git/config`.** The local decision to actually have this submodule checked out here. This does **not** travel.

Nearly every confusing thing about submodules comes from one of those three being present when another is missing. The lab makes each of them appear and disappear on its own.

```console runnable
$ cd ~/lab/submodules-and-vendoring/layout

$ ls
benchkit.git
book
yard.git
yardlib.git

$ cd book

$ git log --oneline
a7b7317 deps: add yardlib and benchkit
8b03b55 yard: start the book

$ ls deps/yardlib
yardlib.md
```

Two dependencies, each its own bare repository, and a bare copy of the project itself to clone from later.

## The gitlink

```console runnable
$ git ls-tree HEAD
100644 blob bfabe108d87ffd9d32c2614a0c81bbf50ff47ad7	.gitmodules
100644 blob a73183460a2c58182234890e77c181ef946c474f	README.md
040000 tree 65ca25e9d9e6e41a90732c21038bcf510f49eb36	deps

$ git ls-tree -r HEAD
100644 blob bfabe108d87ffd9d32c2614a0c81bbf50ff47ad7	.gitmodules
100644 blob a73183460a2c58182234890e77c181ef946c474f	README.md
160000 commit 71ef97cb79d17b11bf05de000ea5e3dcb631c333	deps/benchkit
160000 commit d28e8f57cd9307189830b1ac88831871cd69ee63	deps/yardlib

$ git cat-file -t "$(git rev-parse HEAD:deps/yardlib)"
fatal: git cat-file: could not get object info
```

`git ls-tree -r` shows the two gitlinks. The mode is `160000`, which is not a file mode at all — it is the marker Git uses for "the thing at this path is a commit in some other repository". The object type printed beside it is `commit`, where a normal entry would say `blob` or `tree`.

And then the last command fails. The superproject records the commit id but **does not have the object**: `git cat-file` cannot find it, because that commit lives in the dependency's object store, not this one. A gitlink is a reference to something Git deliberately does not keep a copy of.

That is the single most important fact about submodules. Cloning the superproject gets you the pin; it does not get you the thing pinned.

## The file in the tree

```console runnable
$ cat .gitmodules
[submodule "deps/yardlib"]
	path = deps/yardlib
	url = ../yardlib.git
[submodule "deps/benchkit"]
	path = deps/benchkit
	url = ../benchkit.git

$ git config list --file .gitmodules
submodule.deps/yardlib.path=deps/yardlib
submodule.deps/yardlib.url=../yardlib.git
submodule.deps/benchkit.path=deps/benchkit
submodule.deps/benchkit.url=../benchkit.git
```

`.gitmodules` is an ordinary tracked file in Git's own config format, which means `git config` can read it with `--file`. It maps a name to a path and a URL, and because it is tracked, it travels with the project and can differ between branches and between commits.

The URLs here are relative — `../yardlib.git`. A relative submodule URL is resolved against the superproject's own remote, not against the working directory, which is what makes a group of repositories on one server portable: clone the project over SSH and the submodules come over SSH, clone it over HTTPS and they come over HTTPS. [[hosting-and-transports]] covers how that resolution works.

## What status reports

```console runnable
$ git submodule status
 71ef97cb79d17b11bf05de000ea5e3dcb631c333 deps/benchkit (heads/main)
 d28e8f57cd9307189830b1ac88831871cd69ee63 deps/yardlib (heads/main)

$ git -C deps/yardlib log --oneline
d28e8f5 yardlib: second
fc016b8 yardlib: first

$ git -C deps/yardlib status --short --branch
## main...origin/main
```

One line per submodule: a status character, the recorded commit, the path, and a description of where that commit sits in the submodule's own history.

The leading space means *checked out, and at exactly the commit the superproject recorded*. The other characters appear later in the lesson.

Inside the directory is a complete, ordinary repository with its own history and its own `origin`.

## Where the repository actually is

```console runnable
$ cat deps/yardlib/.git
gitdir: ../../.git/modules/deps/yardlib

$ ls .git/modules
deps

$ ls .git/modules/deps
benchkit
yardlib

$ ls .git/modules/deps/yardlib
HEAD
config
description
hooks
index
info
logs
objects
packed-refs
refs
```

`deps/yardlib/.git` is not a directory. It is a one-line file pointing somewhere else, and the somewhere else is `.git/modules/deps/yardlib` in the superproject — a normal repository directory with a HEAD, a config, an object store and refs.

This layout exists so that the submodule's checkout can be removed and restored without losing anything. Delete `deps/yardlib` entirely and the history is still safe under `.git/modules`; the older layout, with a real `.git` directory inside the submodule, lost the lot.

```console runnable
$ git config list --local | grep "^submodule"
submodule.deps/yardlib.url=../yardlib.git
submodule.deps/yardlib.active=true
submodule.deps/benchkit.url=../benchkit.git
submodule.deps/benchkit.active=true
```

And there is the third piece of state. `submodule.<name>.url` is the URL this clone will actually use, and `submodule.<name>.active` says this submodule is one the local user wants. Both are in `.git/config`, so neither is pushed, cloned or shared. [[configuration-and-credentials]] covers the config layers these sit in.

## A clone that brings none of it

```console runnable
$ cd ..

$ git clone -q yard.git plain

$ cd plain

$ git ls-tree -r HEAD
100644 blob bfabe108d87ffd9d32c2614a0c81bbf50ff47ad7	.gitmodules
100644 blob a73183460a2c58182234890e77c181ef946c474f	README.md
160000 commit 71ef97cb79d17b11bf05de000ea5e3dcb631c333	deps/benchkit
160000 commit d28e8f57cd9307189830b1ac88831871cd69ee63	deps/yardlib

$ ls deps/yardlib

$ git submodule status
-71ef97cb79d17b11bf05de000ea5e3dcb631c333 deps/benchkit
-d28e8f57cd9307189830b1ac88831871cd69ee63 deps/yardlib

$ git config list --local | grep -c "^submodule"
0
```

The clone has the gitlinks — the tree is identical. It has `.gitmodules`. The directories exist and are empty, `git submodule status` marks both with `-`, and the local config has no submodule lines at all.

That is the third piece of state missing, and `-` is exactly what it means: *recorded in the tree, known in `.gitmodules`, not set up here*.

## Setting it up

```console runnable
$ git submodule init
Submodule 'deps/benchkit' (/home/learner/lab/submodules-and-vendoring/layout/benchkit.git) registered for path 'deps/benchkit'
Submodule 'deps/yardlib' (/home/learner/lab/submodules-and-vendoring/layout/yardlib.git) registered for path 'deps/yardlib'

$ git config list --local | grep "^submodule"
submodule.deps/benchkit.active=true
submodule.deps/benchkit.url=/home/learner/lab/submodules-and-vendoring/layout/benchkit.git
submodule.deps/yardlib.active=true
submodule.deps/yardlib.url=/home/learner/lab/submodules-and-vendoring/layout/yardlib.git

$ git submodule status
-71ef97cb79d17b11bf05de000ea5e3dcb631c333 deps/benchkit
-d28e8f57cd9307189830b1ac88831871cd69ee63 deps/yardlib
```

`git submodule init` copies entries from `.gitmodules` into `.git/config` — and resolves the relative URL while it does so, which is why the config now holds a full path where the tracked file held `../yardlib.git`.

It copies the setting. It does not fetch anything, so the status is still `-`.

```console runnable
$ git submodule update
Cloning into '/home/learner/lab/submodules-and-vendoring/layout/plain/deps/benchkit'...
fatal: transport 'file' not allowed
fatal: clone of '/home/learner/lab/submodules-and-vendoring/layout/benchkit.git' into submodule path '/home/learner/lab/submodules-and-vendoring/layout/plain/deps/benchkit' failed
Failed to clone 'deps/benchkit'. Retry scheduled
Cloning into '/home/learner/lab/submodules-and-vendoring/layout/plain/deps/yardlib'...
fatal: transport 'file' not allowed
fatal: clone of '/home/learner/lab/submodules-and-vendoring/layout/yardlib.git' into submodule path '/home/learner/lab/submodules-and-vendoring/layout/plain/deps/yardlib' failed
Failed to clone 'deps/yardlib'. Retry scheduled
Cloning into '/home/learner/lab/submodules-and-vendoring/layout/plain/deps/benchkit'...
fatal: transport 'file' not allowed
fatal: clone of '/home/learner/lab/submodules-and-vendoring/layout/benchkit.git' into submodule path '/home/learner/lab/submodules-and-vendoring/layout/plain/deps/benchkit' failed
Failed to clone 'deps/benchkit' a second time, aborting

$ git -c protocol.file.allow=always submodule update
Cloning into '/home/learner/lab/submodules-and-vendoring/layout/plain/deps/benchkit'...
done.
Cloning into '/home/learner/lab/submodules-and-vendoring/layout/plain/deps/yardlib'...
done.
Submodule path 'deps/benchkit': checked out '71ef97cb79d17b11bf05de000ea5e3dcb631c333'
Submodule path 'deps/yardlib': checked out 'd28e8f57cd9307189830b1ac88831871cd69ee63'

$ git submodule status
 71ef97cb79d17b11bf05de000ea5e3dcb631c333 deps/benchkit (heads/main)
 d28e8f57cd9307189830b1ac88831871cd69ee63 deps/yardlib (heads/main)
```

The first attempt fails, twice per submodule, and the message is worth knowing: `transport 'file' not allowed`. Git refuses to clone submodules over the local-file transport unless it is explicitly permitted, because a malicious `.gitmodules` could otherwise point a submodule at a path on the machine doing the clone. Real projects use SSH or HTTPS and never meet this; a lab on one machine meets it immediately.

`-c protocol.file.allow=always` permits it for one command. Note that it has to be given on the command line: Git deliberately ignores this setting when it comes from a repository's own config, since the repository is the thing being distrusted. It is honoured from the user's global config, which is the usual way to work with local mirrors.

With the clone done, both submodules move to the clean state.

```console runnable
$ git -C deps/yardlib status --short --branch
## HEAD (no branch)

$ git -C deps/yardlib log --oneline -1
d28e8f5 yardlib: second

$ git -C deps/yardlib config list --local | grep -c "^user"
0
```

Two things to notice inside a freshly updated submodule.

It is on a detached HEAD. The superproject pinned a commit, not a branch, so that is what `git submodule update` checks out. Committing here without first creating a branch leaves work reachable from nothing, which is the classic way to lose an afternoon in a submodule.

And it has no identity configured. A submodule is a separate repository; the superproject's `user.name` and `user.email` are in the superproject's config and do not reach it.

## Cloning the lot at once

```console runnable
$ cd ..

$ git -c protocol.file.allow=always clone -q --recurse-submodules yard.git full

$ git -C full submodule status
 71ef97cb79d17b11bf05de000ea5e3dcb631c333 deps/benchkit (heads/main)
 d28e8f57cd9307189830b1ac88831871cd69ee63 deps/yardlib (heads/main)

$ ls full/deps/benchkit
benchkit.md
```

`--recurse-submodules` does the clone, the init and the update in one step, which is almost always what is wanted. The same option exists on `git pull`, and `submodule.recurse` set to true turns it on for every command that supports it.

## When a submodule moves ahead

```console runnable
$ cd full/deps/yardlib

$ git switch -q -c work

$ git config set --local user.name "Day Baker"

$ git config set --local user.email day@yard.example

$ echo "The side gate opens at six." >> yardlib.md

$ git commit -q -a -m "yardlib: note the side gate"

$ cd ../..

$ git submodule status
 71ef97cb79d17b11bf05de000ea5e3dcb631c333 deps/benchkit (heads/main)
+222006071ee19bfd3cc42bffed0c7b3981a4a8d7 deps/yardlib (heads/work)

$ git status --short
 M deps/yardlib

$ git diff
diff --git a/deps/yardlib b/deps/yardlib
index d28e8f5..2220060 160000
--- a/deps/yardlib
+++ b/deps/yardlib
@@ -1 +1 @@
-Subproject commit d28e8f57cd9307189830b1ac88831871cd69ee63
+Subproject commit 222006071ee19bfd3cc42bffed0c7b3981a4a8d7
```

A branch, an identity, a commit — and the superproject notices immediately. `git submodule status` now marks `deps/yardlib` with `+`, meaning *checked out at a different commit from the one recorded*. The description changed from `heads/main` to `heads/work` because that is where the new commit is.

`git status` reports the path as modified, and `git diff` shows what changed: not a line of text, but the recorded commit. `Subproject commit` followed by a hash is what a gitlink looks like in a diff.

Nothing has been recorded yet. The superproject's tree still holds the old pin, and committing in the superproject is what moves it. The next lesson is about that decision.

```console runnable
$ git submodule foreach "git log --oneline -1"
Entering 'deps/benchkit'
71ef97c benchkit: second
Entering 'deps/yardlib'
2220060 yardlib: note the side gate
```

`git submodule foreach` runs a shell command in each submodule in turn, announcing each one as it goes. It is the blunt instrument for anything the porcelain does not cover.

## A repository in the wrong place

Before the `.git/modules` layout existed, a submodule's repository lived inside the submodule directory. Clones made by hand still produce that shape, and so do some older tools.

```console runnable
$ cd ..

$ git clone -q yard.git old

$ cd old

$ git -c protocol.file.allow=always clone -q ../yardlib.git deps/yardlib

$ ls -d deps/yardlib/.git
deps/yardlib/.git

$ git submodule status
-71ef97cb79d17b11bf05de000ea5e3dcb631c333 deps/benchkit
-d28e8f57cd9307189830b1ac88831871cd69ee63 deps/yardlib

$ git submodule absorbgitdirs
Migrating git directory of 'deps/yardlib' from
'/home/learner/lab/submodules-and-vendoring/layout/old/deps/yardlib/.git' to
'/home/learner/lab/submodules-and-vendoring/layout/old/.git/modules/deps/yardlib'

$ cat deps/yardlib/.git
gitdir: ../../.git/modules/deps/yardlib

$ ls .git/modules/deps
yardlib

$ git submodule status
-71ef97cb79d17b11bf05de000ea5e3dcb631c333 deps/benchkit
-d28e8f57cd9307189830b1ac88831871cd69ee63 deps/yardlib
```

The hand-made clone put a real `.git` directory inside `deps/yardlib`. The superproject does not consider that submodule set up — the status is still `-`, because `.git/config` has nothing — but the directory is full of somebody's repository.

`git submodule absorbgitdirs` moves it where it belongs, says exactly what it moved and to where, and leaves the one-line `.git` file behind. The checkout is untouched; only the location of the repository changed.

The status is still `-` afterwards, which looks wrong but is not: absorbing moves a repository, it does not register a submodule. `git submodule init` is still what writes the third piece of state.

## Where everything ended up

```console runnable
$ cd ..

$ ls
benchkit.git
book
full
old
plain
yard.git
yardlib.git

$ git -C book submodule status
 71ef97cb79d17b11bf05de000ea5e3dcb631c333 deps/benchkit (heads/main)
 d28e8f57cd9307189830b1ac88831871cd69ee63 deps/yardlib (heads/main)

$ git -C full submodule status
 71ef97cb79d17b11bf05de000ea5e3dcb631c333 deps/benchkit (heads/main)
+222006071ee19bfd3cc42bffed0c7b3981a4a8d7 deps/yardlib (heads/work)
```

Four working copies of the same project, in four different states, from the same two commits: one built by hand, one cloned and set up in stages, one cloned complete, and one with a stray repository put back where it belongs.

## Practice

```task
id: sub-read-the-layout
title: Take the three pieces apart
goal: |
  In the lab, work in `book` and write down each of the three pieces of state that make a submodule work.

  Write the recursive listing of the tip's tree into `../tree.txt`, `.gitmodules` read as config into `../modules.txt`, `git submodule status` into `../status.txt`, and the contents of `deps/yardlib/.git` into `../gitfile.txt`.
hints:
  - '`git ls-tree -r HEAD > ../tree.txt` shows the gitlinks; the whole tree, not just the top level.'
  - '`git config list --file .gitmodules > ../modules.txt` reads the tracked file as the config file it is.'
  - '`deps/yardlib/.git` is a file, so `cat` it.'
setup: |
  SUBM_DIR=/home/learner/lab/submodules-and-vendoring/inspecting
  @include shared/submodules-start.sh
checks:
  - name: Two gitlinks are recorded in the tree
    run: "grep -c '^160000 commit' /home/learner/lab/submodules-and-vendoring/inspecting/tree.txt"
    expect: "2"
  - name: The tracked file keeps the URL relative
    run: "grep -o 'submodule.deps/yardlib.url=[^ ]*' /home/learner/lab/submodules-and-vendoring/inspecting/modules.txt"
    expect: "submodule.deps/yardlib.url=../yardlib.git"
  - name: Both submodules are checked out at the recorded commit
    run: "grep -c '^ ' /home/learner/lab/submodules-and-vendoring/inspecting/status.txt"
    expect: "2"
  - name: And the submodule's repository lives under .git/modules
    run: "cat /home/learner/lab/submodules-and-vendoring/inspecting/gitfile.txt"
    expect: "gitdir: ../../.git/modules/deps/yardlib"
solution: |
  cd ~/lab/submodules-and-vendoring/inspecting/book
  git ls-tree -r HEAD > ../tree.txt
  git config list --file .gitmodules > ../modules.txt
  git submodule status > ../status.txt
  cat deps/yardlib/.git > ../gitfile.txt
  cat ../tree.txt ../status.txt ../gitfile.txt
```

```task
id: sub-clone-without-the-work
title: Clone, then fill it in
goal: |
  In the lab, clone `yard.git` into a directory called `plain` beside it, without asking for submodules.

  Write `git submodule status` as it stands immediately after the clone into `../before.txt`.

  Then register both submodules and check them out, and write `git submodule status` again into `../after.txt`.
hints:
  - 'A plain `git clone yard.git plain` brings the gitlinks and nothing else.'
  - '`git submodule init` writes the entries into `.git/config`; `git submodule update` does the cloning.'
  - 'The update is refused over the local-file transport unless the command carries `-c protocol.file.allow=always`.'
setup: |
  SUBM_DIR=/home/learner/lab/submodules-and-vendoring/cloning
  @include shared/submodules-start.sh
checks:
  - name: Straight after the clone, both are unset up
    run: "grep -c '^-' /home/learner/lab/submodules-and-vendoring/cloning/before.txt"
    expect: "2"
  - name: Afterwards both sit at the recorded commit
    run: "grep -c '^ ' /home/learner/lab/submodules-and-vendoring/cloning/after.txt"
    expect: "2"
  - name: The dependency's files are really there
    run: "cat /home/learner/lab/submodules-and-vendoring/cloning/plain/deps/benchkit/benchkit.md"
    expect: |
      How to measure a bench.
      And how to oil one.
  - name: And the checkout is detached, as a pin implies
    run: "cd /home/learner/lab/submodules-and-vendoring/cloning/plain/deps/yardlib && git status --short --branch"
    expect: "## HEAD (no branch)"
solution: |
  cd ~/lab/submodules-and-vendoring/cloning
  git clone -q yard.git plain
  cd plain
  git submodule status > ../before.txt
  git submodule init
  git -c protocol.file.allow=always submodule update
  git submodule status > ../after.txt
  cat ../before.txt ../after.txt
```

```task
id: sub-clone-everything-at-once
title: Clone it all in one command
goal: |
  In the lab, clone `yard.git` into a directory called `full` beside it, bringing both submodules down in the same command.

  Then write the one-line log of each submodule's tip, as `git submodule foreach` reports it, into `../foreach.txt`.
hints:
  - '`--recurse-submodules` on the clone does the init and the update too.'
  - 'The whole clone still needs `-c protocol.file.allow=always`, because the submodule URLs are local paths.'
  - '`git submodule foreach "git log --oneline -1" > ../foreach.txt` announces each submodule before running the command in it.'
setup: |
  SUBM_DIR=/home/learner/lab/submodules-and-vendoring/wiring
  @include shared/submodules-start.sh
checks:
  - name: Both submodules were visited
    run: "grep -c '^Entering ' /home/learner/lab/submodules-and-vendoring/wiring/foreach.txt"
    expect: "2"
  - name: Both are checked out at the recorded commit
    run: "cd /home/learner/lab/submodules-and-vendoring/wiring/full && git submodule status | grep -c '^ '"
    expect: "2"
  - name: The working files came with them
    run: "wc -l < /home/learner/lab/submodules-and-vendoring/wiring/full/deps/yardlib/yardlib.md"
    expect: "2"
  - name: And the clone registered both URLs in its own config
    run: "cd /home/learner/lab/submodules-and-vendoring/wiring/full && git config list --local | grep -c '^submodule\\.deps/.*\\.url='"
    expect: "2"
solution: |
  cd ~/lab/submodules-and-vendoring/wiring
  git -c protocol.file.allow=always clone -q --recurse-submodules yard.git full
  cd full
  git submodule foreach "git log --oneline -1" > ../foreach.txt
  cat ../foreach.txt
```

```task
id: sub-absorb-a-stray-gitdir
title: Put a stray repository where it belongs
goal: |
  In the lab, clone `yard.git` into a directory called `old` beside it, without submodules. Then clone `yardlib.git` by hand straight into `old/deps/yardlib`, so that it has a real `.git` directory of its own rather than the usual one-line file.

  Move that repository into the superproject's own store, and write what the command reports into `../absorb.txt`.
hints:
  - 'A plain clone into the submodule path is enough to produce the old layout: `git -c protocol.file.allow=always clone -q ../yardlib.git deps/yardlib`.'
  - '`git submodule absorbgitdirs` is the command, and it prints where it moved things from and to.'
  - 'Afterwards `deps/yardlib/.git` should be a one-line file, and the checkout should still work.'
setup: |
  SUBM_DIR=/home/learner/lab/submodules-and-vendoring/absorbing
  @include shared/submodules-start.sh
checks:
  - name: The move was reported
    run: "grep -o 'Migrating git directory' /home/learner/lab/submodules-and-vendoring/absorbing/absorb.txt"
    expect: "Migrating git directory"
  - name: The submodule now points at the superproject's store
    run: "cat /home/learner/lab/submodules-and-vendoring/absorbing/old/deps/yardlib/.git"
    expect: "gitdir: ../../.git/modules/deps/yardlib"
  - name: And that store really holds a repository
    run: "test -f /home/learner/lab/submodules-and-vendoring/absorbing/old/.git/modules/deps/yardlib/HEAD && echo present"
    expect: "present"
  - name: Nothing was left behind, and the checkout still reads its history
    run: "test -f /home/learner/lab/submodules-and-vendoring/absorbing/old/deps/yardlib/.git && git -C /home/learner/lab/submodules-and-vendoring/absorbing/old/deps/yardlib rev-parse HEAD"
    expect: "d28e8f57cd9307189830b1ac88831871cd69ee63"
solution: |
  cd ~/lab/submodules-and-vendoring/absorbing
  git clone -q yard.git old
  cd old
  git -c protocol.file.allow=always clone -q ../yardlib.git deps/yardlib
  git submodule absorbgitdirs > ../absorb.txt 2>&1
  cat ../absorb.txt
  cat deps/yardlib/.git
```

## Check yourself

```quiz
id: sub-gitlink-object
question: "`git ls-tree -r HEAD` shows `160000 commit abc123… deps/yardlib`, but `git cat-file -t abc123…` fails. Why?"
options:
  - id: a
    text: "The tree is corrupt."
  - id: b
    text: "That commit belongs to the submodule's repository; the superproject records the id without holding the object."
    correct: true
  - id: c
    text: "Gitlinks store a hash of the directory, not a real commit."
  - id: d
    text: "The object is there but `cat-file` cannot read mode 160000."
explanation: "A gitlink is a pin, not a copy. Mode `160000` means the entry at that path is a commit in another repository, and the superproject deliberately keeps none of that repository's objects. It is why cloning a superproject gives you the recorded ids and empty directories."
```

```quiz
id: sub-dash-status
question: "A fresh clone reports `-abc123… deps/yardlib` from `git submodule status`. What is missing?"
options:
  - id: a
    text: "The gitlink; the submodule was never committed."
  - id: b
    text: "The `.gitmodules` entry."
  - id: c
    text: "The entry in this clone's `.git/config`, which `git submodule init` writes and no clone brings with it."
    correct: true
  - id: d
    text: "Nothing; `-` means the submodule is up to date."
explanation: "The tree and `.gitmodules` both travelled with the clone. The third piece of state — `submodule.<name>.url` and `.active` in the local config — is local by design and has to be created here, either by `git submodule init` or by cloning with `--recurse-submodules`."
```

```quiz
id: sub-detached-head
question: "After `git submodule update`, the submodule is on a detached HEAD. Why?"
options:
  - id: a
    text: "Because the update failed partway through."
  - id: b
    text: "Because the superproject records a commit, not a branch, and that commit is what gets checked out."
    correct: true
  - id: c
    text: "Because the submodule has no branches."
  - id: d
    text: "Because `--recurse-submodules` was not used."
explanation: "The gitlink pins one commit. `git submodule update` checks out exactly that commit, which usually is not the tip of any branch, so there is nothing to attach HEAD to. Work done in a submodule should start with creating a branch, or the commits end up reachable from nothing."
```

```quiz
id: sub-absorb
question: "What does `git submodule absorbgitdirs` do?"
options:
  - id: a
    text: "Registers the submodule in `.git/config`."
  - id: b
    text: "Moves a submodule's real `.git` directory into `.git/modules/<path>` of the superproject, leaving a one-line `.git` file behind."
    correct: true
  - id: c
    text: "Fetches every submodule's objects into the superproject."
  - id: d
    text: "Converts a submodule into a subtree."
explanation: "It fixes the layout and nothing else. Afterwards the submodule's history is safe even if the checkout is deleted, which is the reason for the `.git/modules` arrangement. It does not register anything, so a submodule that reported `-` before still reports `-` after."
```
