---
id: constructing-an-index
title: "Constructing an alternate index"
summary: "`GIT_INDEX_FILE` points Git at a different index file for one command, and from there you can build a snapshot out of object names alone: `git read-tree --empty` to start from nothing, `git update-index --add --cacheinfo` to place entries by hand, `--index-info` to place many at once, and `git write-tree` to turn the result into a tree. The working tree is never read and the ordinary staging area is never touched — which is how scripts, hooks and build systems commit things that were never checked out."
minutes: 90
objectives:
  - "Point one command at a different index with `GIT_INDEX_FILE`"
  - "Start from nothing with `git read-tree --empty`, or from a commit with `git read-tree HEAD`"
  - "Place entries by object name with `git update-index --add --cacheinfo`, in both its forms"
  - "Place many entries at once by feeding `git update-index --index-info`"
  - "Drop an entry with `git update-index --force-remove`"
  - "Turn an alternate index into a tree with `git write-tree`"
  - "Show that the ordinary index and the working tree are untouched"
  - "Avoid the two sharp edges: a relative `GIT_INDEX_FILE`, and an exported one"
sources:
  - title: "git-update-index(1)"
    url: https://git-scm.com/docs/git-update-index
  - title: "git-read-tree(1)"
    url: https://git-scm.com/docs/git-read-tree
  - title: "git(1) — environment variables"
    url: https://git-scm.com/docs/git#_environment_variables
resources:
  - title: "git-write-tree(1)"
    url: https://git-scm.com/docs/git-write-tree
    kind: reference
    note: "The command that turns an index into tree objects."
  - title: "Git Internals — Plumbing and Porcelain"
    url: https://git-scm.com/book/en/v2/Git-Internals-Plumbing-and-Porcelain
    kind: book
    note: "Why the commands in this lesson are shaped the way they are."
---

## A second index

Everything in the last lesson was about `.git/index`. But nothing in Git insists on that path: the environment variable `GIT_INDEX_FILE` tells a command to use a different file as its index, and every index-aware command — `read-tree`, `update-index`, `write-tree`, `ls-files`, `status`, `commit` — honours it.

That turns the index from a fixed location into a scratch pad. You can build a snapshot that has no relationship to the working tree, write a tree from it, and leave the real staging area exactly as the person using the repository left it. Scripted commits, release automation, hooks that rewrite content, and the commit machinery of any tool that embeds Git all work this way.

```console runnable
$ git log --oneline
1b43a08 book: the mill, and a closing time
e321d50 book: the opening page

$ git ls-files --stage
100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 0	bakery/bread.md
100644 b21e56d7c23e79c9f732dc29035c311bd26ee296 0	hours.md
100644 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c 0	mill/wheels.md

$ git rev-parse HEAD~1:hours.md
a73183460a2c58182234890e77c181ef946c474f
```

Three tracked files, two commits, and the older version of `hours.md` noted down — we will use it as a building block.

## Starting from nothing

```console runnable
$ GIT_INDEX_FILE=../alt.index git read-tree --empty

$ ls -l ../alt.index
-rw-r--r-- 1 learner learner 65 Oct 20 17:13 ../alt.index

$ GIT_INDEX_FILE=../alt.index git ls-files --stage | wc -l
0
```

`git read-tree --empty` writes an index with no entries at all. The file is 65 bytes: a twelve-byte header, no entries, and a trailing checksum. Nothing else in the repository changed, and the command was given its index as a one-shot environment assignment in front of the command name — the idiom to prefer, for reasons the last section of this lesson makes unpleasantly clear.

## Placing entries by hand

```console runnable
$ GIT_INDEX_FILE=../alt.index git update-index --add --cacheinfo 100644,a73183460a2c58182234890e77c181ef946c474f,hours.md

$ GIT_INDEX_FILE=../alt.index git ls-files --stage
100644 a73183460a2c58182234890e77c181ef946c474f 0	hours.md

$ printf "Deliveries on Monday.\n" | git hash-object -w --stdin
5baca7585b5e82c0841e3c97a76480bfde2c8df1

$ GIT_INDEX_FILE=../alt.index git update-index --add --cacheinfo 100644 5baca7585b5e82c0841e3c97a76480bfde2c8df1 notes.md

$ GIT_INDEX_FILE=../alt.index git ls-files --stage
100644 a73183460a2c58182234890e77c181ef946c474f 0	hours.md
100644 5baca7585b5e82c0841e3c97a76480bfde2c8df1 0	notes.md
```

`git update-index --add --cacheinfo <mode>,<object>,<path>` puts one entry into the index. Three things it did not do are the point of this lesson:

- it did not read the working tree — `notes.md` does not exist on disk;
- it did not create an object — the blob for `notes.md` had to be written first with `git hash-object -w`;
- it did not check whether the object exists at all, as the errors section below shows.

The older three-argument form, `--cacheinfo <mode> <object> <path>`, does the same thing and is what you will see in scripts written before the comma form existed.

## From an index to a tree

```console runnable
$ GIT_INDEX_FILE=../alt.index git write-tree
463e975f72d9bb8887eaeebdedc6b133574263e1

$ git ls-tree 463e975f72d9bb8887eaeebdedc6b133574263e1
100644 blob a73183460a2c58182234890e77c181ef946c474f	hours.md
100644 blob 5baca7585b5e82c0841e3c97a76480bfde2c8df1	notes.md

$ ls
bakery
hours.md
mill
```

`git write-tree` reads the index and writes tree objects for it — one per directory level — returning the top-level tree's name. The tree it produced holds the old `hours.md` and a `notes.md` that exists nowhere on disk, and `ls` in the working tree shows what it always showed.

That is a snapshot assembled entirely out of object names. [[embedding-git]] is where this becomes a technique rather than a demonstration: a program that wants to commit something it generated never has to write that something to disk.

```console runnable
$ git ls-files --stage
100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 0	bakery/bread.md
100644 b21e56d7c23e79c9f732dc29035c311bd26ee296 0	hours.md
100644 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c 0	mill/wheels.md

$ git status --short
```

The ordinary index still has its three entries and `git status` is clean. Nothing we did was visible to the repository's normal life.

## Starting from a commit instead

```console runnable
$ GIT_INDEX_FILE=../alt2.index git read-tree HEAD

$ GIT_INDEX_FILE=../alt2.index git ls-files --stage
100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 0	bakery/bread.md
100644 b21e56d7c23e79c9f732dc29035c311bd26ee296 0	hours.md
100644 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c 0	mill/wheels.md

$ GIT_INDEX_FILE=../alt2.index git update-index --force-remove mill/wheels.md

$ GIT_INDEX_FILE=../alt2.index git update-index --cacheinfo 100644,a73183460a2c58182234890e77c181ef946c474f,hours.md

$ GIT_INDEX_FILE=../alt2.index git ls-files --stage
100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 0	bakery/bread.md
100644 a73183460a2c58182234890e77c181ef946c474f 0	hours.md

$ GIT_INDEX_FILE=../alt2.index git write-tree
790372d88541eec006c3ad7a2c90872c4f2c257f
```

`git read-tree HEAD` fills an index from a commit's tree — the whole snapshot, in one command, without touching the working tree. From there, `--force-remove` drops an entry whether or not the file exists on disk, and `--cacheinfo` replaces one: `hours.md` now points at the older blob. `git write-tree` turned that into `790372d8…`.

## Many entries at once

```console runnable
$ GIT_INDEX_FILE=../alt3.index git read-tree --empty

$ printf "100644 a73183460a2c58182234890e77c181ef946c474f\thours.md\n100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f\tbakery/bread.md\n" | GIT_INDEX_FILE=../alt3.index git update-index --index-info

$ GIT_INDEX_FILE=../alt3.index git ls-files --stage
100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 0	bakery/bread.md
100644 a73183460a2c58182234890e77c181ef946c474f 0	hours.md

$ GIT_INDEX_FILE=../alt3.index git write-tree
790372d88541eec006c3ad7a2c90872c4f2c257f
```

`--index-info` reads entries from standard input, one per line, as `<mode> SP <object> TAB <path>`. It is how a script places a thousand entries without a thousand processes, and it accepts a stage number too, which is where the conflict stages of the last lesson come from when a tool builds them deliberately.

And look at the tree it produced: `790372d8…`, the same name the previous section arrived at by a completely different route. The two indexes were built in different orders, from different starting points, by different commands — but they ended up holding the same entries, and a tree is a function of its entries and nothing else. That is worth holding on to: there is no history, no timestamp and no order of assembly inside a tree object.

## What the index does not check

```console runnable
$ GIT_INDEX_FILE=../alt4.index git read-tree --empty

$ GIT_INDEX_FILE=../alt4.index git update-index --cacheinfo 100644,a73183460a2c58182234890e77c181ef946c474f,hours.md
error: hours.md: cannot add to the index - missing --add option?
fatal: git update-index: --cacheinfo cannot add hours.md

$ GIT_INDEX_FILE=../alt4.index git update-index --add --cacheinfo 100644,1111111111111111111111111111111111111111,ghost.md

$ GIT_INDEX_FILE=../alt4.index git ls-files --stage
100644 1111111111111111111111111111111111111111 0	ghost.md

$ GIT_INDEX_FILE=../alt4.index git write-tree
error: invalid object 100644 1111111111111111111111111111111111111111 for 'ghost.md'
fatal: git-write-tree: error building trees

$ GIT_INDEX_FILE=../alt4.index git write-tree --missing-ok
10039517c193e4cf0ac46aab2ffbe238c7e9b6cb
```

Three behaviours, in order.

`--cacheinfo` without `--add` refuses to create a new entry: `error: hours.md: cannot add to the index - missing --add option?`, then `fatal: git update-index: --cacheinfo cannot add hours.md`, exit status 128. Without `--add` the option can only modify an entry that is already there, which makes "replace this entry" and "add this entry" different requests.

Then the index happily accepted `1111111111111111111111111111111111111111` — a well-formed object name that names nothing. `git update-index` does not look the object up. The index is a list of names, and checking that the names resolve is somebody else's job.

That somebody is `git write-tree`, which refused: `error: invalid object 100644 1111… for 'ghost.md'`, `fatal: git-write-tree: error building trees`, exit status 128. Unless you pass `--missing-ok`, which writes the tree anyway — and now the repository contains a tree pointing at an object that does not exist, which is exactly the `missing blob` that [[maintenance-and-integrity]] teaches `git fsck` to report. The option exists for tools that build trees before fetching their contents; using it by accident is how you manufacture damage.

## Two sharp edges

```console runnable
$ cd bakery && GIT_INDEX_FILE=../alt3.index git ls-files --stage --full-name
100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 0	bakery/bread.md

$ GIT_INDEX_FILE=../../alt3.index git ls-files --stage --full-name | wc -l
0

$ cd ..
```

A relative `GIT_INDEX_FILE` is resolved against the top of the working tree, not against the directory you are standing in. From inside `bakery/`, `../alt3.index` still found the file next to `book/`, and `../../alt3.index` — the path that is correct relative to `bakery/` — found nothing, which Git reports not as an error but as an empty index. A script that cds around and builds a relative index path per directory will silently get empty indexes. Use an absolute path, or accept that the relative one is anchored at the top level.

The listing shows one entry rather than two for the same reason `git ls-files` always does: it lists the paths under the current directory, and `hours.md` is not under `bakery/`. `--full-name` makes it print the path from the top level, which is what a script wants.

```console runnable
$ export GIT_INDEX_FILE=../alt.index

$ git status --short
D  bakery/bread.md
MM hours.md
D  mill/wheels.md
AD notes.md
?? bakery/
?? mill/

$ unset GIT_INDEX_FILE

$ git status --short
```

The second edge is exporting the variable. Every subsequent Git command in that shell used the alternate index, including `git status`, which compared a working tree containing three files against an index containing two unrelated ones and reported deletions, additions and untracked directories in a heap. Nothing was broken — `unset` brought everything back — but a `git commit` run in that state would have committed the alternate index without a word of complaint.

Prefix the variable onto the single command that needs it. If a script must export it, export it in a subshell.

```console runnable
$ git ls-files --stage | wc -l
3

$ ls ..
alt.index
alt2.index
alt3.index
alt4.index
book
```

## Practice

```task
id: alt-build-from-scratch
title: Build an index out of object names
goal: |
  Work in `~/lab/index-and-tree-plumbing/altbuild/book`.

  Build an index in the file `~/lab/index-and-tree-plumbing/altbuild/custom.index`, starting from empty, holding exactly two entries: `hours.md` as it was in the first commit, and `bakery/bread.md` as it is now — both ordinary files.

  Write the tree that index produces into `~/lab/index-and-tree-plumbing/altbuild/tree.txt`. Leave the repository's own index and working tree alone.
hints:
  - '`git rev-parse HEAD~1:hours.md` names the older blob.'
  - '`git read-tree --empty` first, then one `git update-index --add --cacheinfo` per entry.'
  - 'Prefix `GIT_INDEX_FILE=...` onto every one of those commands.'
checks:
  - name: The tree
    run: "cd /home/learner/lab/index-and-tree-plumbing/altbuild && cat tree.txt"
    expect: "790372d88541eec006c3ad7a2c90872c4f2c257f"
  - name: The alternate index holds the two entries
    run: "cd /home/learner/lab/index-and-tree-plumbing/altbuild/book && GIT_INDEX_FILE=../custom.index git ls-files --stage --full-name | awk '{print $1, $2, $3}'"
    expect: |
      100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 0
      100644 a73183460a2c58182234890e77c181ef946c474f 0
  - name: That tree really has those two paths
    run: "cd /home/learner/lab/index-and-tree-plumbing/altbuild/book && git ls-tree -r --name-only $(cat ../tree.txt)"
    expect: |
      bakery/bread.md
      hours.md
  - name: And the repository's own index is untouched
    run: "cd /home/learner/lab/index-and-tree-plumbing/altbuild/book && test -s ../tree.txt && git status --short | wc -l && git ls-files --stage | wc -l"
    expect: |
      0
      3
setup: |
  ALT_DIR=/home/learner/lab/index-and-tree-plumbing/altbuild
  @include shared/alt-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/altbuild/book
  git rev-parse HEAD~1:hours.md
  GIT_INDEX_FILE=../custom.index git read-tree --empty
  GIT_INDEX_FILE=../custom.index git update-index --add --cacheinfo 100644,a73183460a2c58182234890e77c181ef946c474f,hours.md
  GIT_INDEX_FILE=../custom.index git update-index --add --cacheinfo 100644,6fcb3fa9811daf40a18595ff4b46c871736abc7f,bakery/bread.md
  GIT_INDEX_FILE=../custom.index git ls-files --stage
  GIT_INDEX_FILE=../custom.index git write-tree > ../tree.txt
  cat ../tree.txt
```

```task
id: alt-reorganise-without-the-worktree
title: Lay out a tree the working tree has never seen
goal: |
  Work in `~/lab/index-and-tree-plumbing/altmove/book`.

  Build an index in `~/lab/index-and-tree-plumbing/altmove/release.index` describing a layout that does not exist on disk: the current `hours.md` blob at the path `docs/hours.md`, and a new file `notes.md` holding the single line `Deliveries on Monday.`

  Write its tree into `~/lab/index-and-tree-plumbing/altmove/tree.txt`. Do not create either path in the working tree.
hints:
  - 'The blob for `notes.md` has to exist before the index can name it: `git hash-object -w --stdin`.'
  - 'A path with a slash in it needs no directory on disk; `git write-tree` creates the tree objects.'
  - '`git rev-parse HEAD:hours.md` names the current blob.'
checks:
  - name: The tree
    run: "cd /home/learner/lab/index-and-tree-plumbing/altmove && cat tree.txt"
    expect: "c62286a4f3162a46a2ed2bf908d3ba88b1b828f3"
  - name: It holds the two paths
    run: "cd /home/learner/lab/index-and-tree-plumbing/altmove/book && git ls-tree -r --name-only $(cat ../tree.txt)"
    expect: |
      docs/hours.md
      notes.md
  - name: With the current hours blob under docs
    run: "cd /home/learner/lab/index-and-tree-plumbing/altmove/book && git cat-file -p $(cat ../tree.txt):docs/hours.md"
    expect: "The yard opens at five, closes at nine."
  - name: And neither path exists on disk
    run: "cd /home/learner/lab/index-and-tree-plumbing/altmove/book && test -s ../tree.txt && ls"
    expect: |
      bakery
      hours.md
      mill
setup: |
  ALT_DIR=/home/learner/lab/index-and-tree-plumbing/altmove
  @include shared/alt-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/altmove/book
  printf "Deliveries on Monday.\n" | git hash-object -w --stdin
  GIT_INDEX_FILE=../release.index git read-tree --empty
  GIT_INDEX_FILE=../release.index git update-index --add --cacheinfo 100644,b21e56d7c23e79c9f732dc29035c311bd26ee296,docs/hours.md
  GIT_INDEX_FILE=../release.index git update-index --add --cacheinfo 100644,5baca7585b5e82c0841e3c97a76480bfde2c8df1,notes.md
  GIT_INDEX_FILE=../release.index git ls-files --stage
  GIT_INDEX_FILE=../release.index git write-tree > ../tree.txt
  cat ../tree.txt
```

```task
id: alt-drop-a-path
title: Drop a path from a commit's tree
goal: |
  Work in `~/lab/index-and-tree-plumbing/altdrop/book`.

  Fill an index at `~/lab/index-and-tree-plumbing/altdrop/nomill.index` from the current commit, drop `mill/wheels.md` from it, and write the resulting tree into `~/lab/index-and-tree-plumbing/altdrop/tree.txt`. The file must still be in the working tree and in the repository's own index when you are done.
hints:
  - '`git read-tree HEAD` fills an index from a commit.'
  - '`git update-index --force-remove <path>` drops an entry whatever the working tree says.'
  - 'Nothing here should be run without the `GIT_INDEX_FILE` prefix.'
checks:
  - name: The tree
    run: "cd /home/learner/lab/index-and-tree-plumbing/altdrop && cat tree.txt"
    expect: "eb772879078d7f43988a2f0787754a26e3917b6c"
  - name: Two paths left in it
    run: "cd /home/learner/lab/index-and-tree-plumbing/altdrop/book && git ls-tree -r --name-only $(cat ../tree.txt)"
    expect: |
      bakery/bread.md
      hours.md
  - name: The alternate index agrees
    run: "cd /home/learner/lab/index-and-tree-plumbing/altdrop/book && GIT_INDEX_FILE=../nomill.index git ls-files --full-name | wc -l"
    expect: "2"
  - name: And the real repository still has the mill
    run: "cd /home/learner/lab/index-and-tree-plumbing/altdrop/book && test -s ../tree.txt && cat mill/wheels.md && git ls-files --stage | wc -l"
    expect: |
      The mill runs on Tuesday.
      3
setup: |
  ALT_DIR=/home/learner/lab/index-and-tree-plumbing/altdrop
  @include shared/alt-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/altdrop/book
  GIT_INDEX_FILE=../nomill.index git read-tree HEAD
  GIT_INDEX_FILE=../nomill.index git update-index --force-remove mill/wheels.md
  GIT_INDEX_FILE=../nomill.index git ls-files --stage
  GIT_INDEX_FILE=../nomill.index git write-tree > ../tree.txt
  cat ../tree.txt
```

```task
id: alt-the-index-trusts-you
title: Name an object that is not there
goal: |
  Work in `~/lab/index-and-tree-plumbing/altghost/book`.

  In an index at `~/lab/index-and-tree-plumbing/altghost/ghost.index`, starting from empty, add a single entry: path `ghost.md`, mode `100644`, object name `1111111111111111111111111111111111111111`.

  Try to write a tree from it, and put the error line that begins with `error:` into `~/lab/index-and-tree-plumbing/altghost/error.txt`. Then write the tree anyway, with the option that allows a missing object, and put the tree's name into `~/lab/index-and-tree-plumbing/altghost/tree.txt`.
hints:
  - 'The error goes to standard error; `2>` captures it, and `grep "^error:"` keeps the first line.'
  - '`git write-tree --missing-ok` is the option.'
  - 'The entry is accepted even though nothing with that name exists.'
checks:
  - name: The error line
    run: "cd /home/learner/lab/index-and-tree-plumbing/altghost && cat error.txt"
    expect: "error: invalid object 100644 1111111111111111111111111111111111111111 for 'ghost.md'"
  - name: The tree written anyway
    run: "cd /home/learner/lab/index-and-tree-plumbing/altghost && cat tree.txt"
    expect: "10039517c193e4cf0ac46aab2ffbe238c7e9b6cb"
  - name: It names the object that is not there
    run: "cd /home/learner/lab/index-and-tree-plumbing/altghost/book && git ls-tree $(cat ../tree.txt) | awk '{print $2, $3, $4}'"
    expect: "blob 1111111111111111111111111111111111111111 ghost.md"
  - name: And the index accepted the entry
    run: "cd /home/learner/lab/index-and-tree-plumbing/altghost/book && test -s ../error.txt && GIT_INDEX_FILE=../ghost.index git ls-files --stage --full-name | awk '{print $2}'"
    expect: "1111111111111111111111111111111111111111"
setup: |
  ALT_DIR=/home/learner/lab/index-and-tree-plumbing/altghost
  @include shared/alt-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/altghost/book
  GIT_INDEX_FILE=../ghost.index git read-tree --empty
  GIT_INDEX_FILE=../ghost.index git update-index --add --cacheinfo 100644,1111111111111111111111111111111111111111,ghost.md
  GIT_INDEX_FILE=../ghost.index git ls-files --stage
  GIT_INDEX_FILE=../ghost.index git write-tree 2> ../err.all
  grep '^error:' ../err.all > ../error.txt
  cat ../error.txt
  GIT_INDEX_FILE=../ghost.index git write-tree --missing-ok > ../tree.txt
  cat ../tree.txt
```

## Check yourself

```quiz
id: alt-what-cacheinfo-reads
question: "`git update-index --add --cacheinfo 100644,<object>,notes.md` succeeded, and there is no `notes.md` anywhere on disk. How?"
options:
  - id: a
    text: "`--cacheinfo` places an entry from the values you give it — it never reads the working tree, and the path need not exist"
    correct: true
  - id: b
    text: "Git created an empty `notes.md` as a side effect"
  - id: c
    text: "The entry is provisional until a file appears at that path"
  - id: d
    text: "It read the file from the object store and wrote it out"
explanation: |
  An index entry is a mode, an object name, a stage and a path. `--cacheinfo` is the command that writes one of those directly, which is why it works for paths that have never been checked out — and why building a tree for content that exists only in the object store takes three commands and no filesystem.
```

```quiz
id: alt-same-tree
question: "Two alternate indexes were built in different orders — one from `read-tree HEAD` then edits, one from empty then `--index-info` — and both produced the tree `790372d8…`. Why the same name?"
options:
  - id: a
    text: "A tree is a function of its entries alone: same modes, names and paths, same tree object"
    correct: true
  - id: b
    text: "Git cached the first tree and reused its name"
  - id: c
    text: "`write-tree` names trees after the commit they were derived from"
  - id: d
    text: "Coincidence — tree names collide often for small trees"
explanation: |
  Tree objects record sorted entries and nothing else: no order of assembly, no timestamps, no provenance. Two indexes holding the same entries are the same snapshot, and content addressing makes that identity visible as an identical object name — the same property that lets a fetch skip objects the other side already has.
```

```quiz
id: alt-missing-ok
question: "What does `git write-tree --missing-ok` do that plain `git write-tree` refuses?"
options:
  - id: a
    text: "It writes the tree even though an entry names an object the repository does not have — producing exactly the damage `git fsck` calls a missing object"
    correct: true
  - id: b
    text: "It skips entries whose files are missing from the working tree"
  - id: c
    text: "It writes the tree without verifying the index's checksum"
  - id: d
    text: "It creates placeholder blobs for the missing objects"
explanation: |
  Plain `write-tree` is the layer that checks the names in the index resolve to real objects, and it stops with `error: invalid object` when one does not. `--missing-ok` exists for tools that assemble trees before fetching their contents; reach for it by accident and the repository now holds a tree pointing into nothing.
```

```quiz
id: alt-exported
question: "You export `GIT_INDEX_FILE=/tmp/build.index` in your shell and carry on working. What is the risk?"
options:
  - id: a
    text: "Every later Git command in that shell uses that index, so `git status` reports nonsense and `git commit` would commit the scratch snapshot"
    correct: true
  - id: b
    text: "None: Git ignores the variable for porcelain commands like `status` and `commit`"
  - id: c
    text: "The repository's real index is deleted when the variable is set"
  - id: d
    text: "Only plumbing commands honour it, so the risk is limited to scripts"
explanation: |
  Every index-aware command honours the variable, porcelain included, which is the whole point — and the reason to write it as a one-shot prefix on the single command that needs it. A `git commit` run with a stray alternate index does not warn you; it simply commits what the index says.
```
