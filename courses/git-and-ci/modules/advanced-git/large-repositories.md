---
id: large-repositories
title: Large repositories
summary: "A repository can be too big in three different ways — too many files to check out, too many objects to download, too much history to care about — and Git has a separate answer for each. Sparse-checkout writes fewer files to disk, a partial clone downloads fewer objects and fetches the rest on demand, and a shallow clone takes only the recent commits. Git LFS is the fourth answer and the only one that is not Git: it keeps big files outside the history and leaves a pointer behind."
minutes: 55
objectives:
  - "Restrict a working tree with git sparse-checkout set and read the skip-worktree marks in git ls-files -v"
  - "Add to and undo a sparse checkout with git sparse-checkout add and disable, and use --no-cone patterns where directories are not enough"
  - "Make a partial clone with git clone --filter=blob:none from a repository with uploadpack.allowFilter, and find the missing objects with git rev-list --missing=print"
  - "Explain why --filter and --depth need a file:// URL for a local clone"
  - "Make and then undo a shallow clone with git clone --depth and git fetch --unshallow"
  - "Track a big file with git lfs track and read the pointer that git commits in its place"
  - "Say which of these reduce the clone, which reduce the checkout, and which change what is committed"
sources:
  - title: "git-sparse-checkout"
    url: https://git-scm.com/docs/git-sparse-checkout
  - title: "git-clone, --filter and --depth"
    url: https://git-scm.com/docs/git-clone
  - title: "Git LFS"
    url: https://github.com/git-lfs/git-lfs/tree/main/docs
resources:
  - title: "git-rev-list, --missing and --filter"
    url: https://git-scm.com/docs/git-rev-list#Documentation/git-rev-list.txt---missingltmissing-actiongt
    kind: reference
    note: "How to ask which objects a partial clone has not got."
---

## Three ways to want less

A repository gets uncomfortable in three separate ways, and it is worth keeping them apart because the fixes are different.

There can be **too many files**: the checkout is enormous, but you only ever touch one corner of it. There can be **too many objects**: every version of every file ever committed has to come down the wire before you can start. And there can be **too much history**: thousands of commits you will never look at.

Sparse-checkout fixes the first, a partial clone the second, a shallow clone the third, and they combine. Git LFS is a different kind of answer for a different kind of problem — big binary files — and it is the only one here that changes what gets committed.

```console runnable
$ mkdir -p ~/lab/advanced-git/big

$ cd ~/lab/advanced-git/big

$ git init -q -b main yard

$ cd yard

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ mkdir recipes signs photos

$ printf 'Sourdough: 1000g flour, 700g water, 20g salt.\n' > recipes/sourdough.md

$ printf 'Rye: 800g rye flour, 200g wheat, 750g water.\n' > recipes/rye.md

$ printf 'Counter sign: open at seven.\n' > signs/counter.md

$ printf 'The yard opens at five.\n' > yard.md

$ git add -A

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Rye: 800g rye flour, 200g wheat, 760g water.\n' > recipes/rye.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -a -m 'Wetten the rye dough'

$ head -c 120000 /dev/zero | tr '\0' 'a' > photos/poster.txt

$ git add -A

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Add the poster'

$ git log --oneline
4a683ce Add the poster
b43508f Wetten the rye dough
30c2555 Start the yard book

$ git ls-files
photos/poster.txt
recipes/rye.md
recipes/sourdough.md
signs/counter.md
yard.md

$ git cat-file --batch-all-objects --batch-check='%(objecttype)' | sort | uniq -c
      6 blob
      3 commit
      7 tree

$ cd ..

$ git clone -q --bare yard shared.git

$ git -C shared.git config set uploadpack.allowFilter true
```

Three commits, a couple of directories, and one file of a hundred and twenty thousand bytes to stand in for something genuinely big. `git cat-file --batch-all-objects` counts what is in the object store: six blobs, three commits, seven trees. The bare copy beside it has `uploadpack.allowFilter` turned on, which a repository has to do before it will serve a partial clone — that will matter further down.

## Fewer files: sparse-checkout

```console runnable
$ git clone -q yard yard-recipes

$ cd yard-recipes

$ ls
photos
recipes
signs
yard.md

$ git sparse-checkout set recipes

$ ls
recipes
yard.md

$ git sparse-checkout list
recipes

$ cat .git/info/sparse-checkout
/*
!/*/
/recipes/

$ git ls-files
photos/poster.txt
recipes/rye.md
recipes/sourdough.md
signs/counter.md
yard.md

$ git ls-files -v
S photos/poster.txt
H recipes/rye.md
H recipes/sourdough.md
S signs/counter.md
H yard.md

$ git status --short

$ git log --oneline -1
4a683ce Add the poster

$ git show HEAD:photos/poster.txt | wc -c
120000
```

`git sparse-checkout set recipes` left `recipes` and the files at the top of the tree, and took the other directories off the disk.

Nothing was lost. `git ls-files` still lists every path, because the index is complete — and that is the key to the whole feature. `git ls-files -v` shows how: the paths that are not checked out are marked `S`, for the `skip-worktree` bit, which tells Git "this entry is in the index, do not expect it on disk, and do not report it as deleted". That is why `git status` is clean with three quarters of the tree missing.

Everything else still works on the full tree. `git log` sees all the commits, and `git show HEAD:photos/poster.txt` reads a file that is not checked out at all, because the object is right there in the repository.

So be clear about what sparse-checkout is: it makes the *working tree* smaller. The clone is exactly the same size as it was.

```console runnable
$ git sparse-checkout add signs

$ ls
recipes
signs
yard.md

$ git sparse-checkout list
recipes
signs

$ git sparse-checkout disable

$ ls
photos
recipes
signs
yard.md

$ git ls-files -v
H photos/poster.txt
H recipes/rye.md
H recipes/sourdough.md
H signs/counter.md
H yard.md

$ cd ..
```

`git sparse-checkout add` extends the set, and `git sparse-checkout disable` turns the whole thing off and brings everything back. The patterns live in `.git/info/sparse-checkout`, which is per-clone and not tracked — nobody else gets your choice of corner.

## Patterns instead of directories

What `set recipes` actually wrote was three lines: `/*`, `!/*/` and `/recipes/`. That is **cone mode**, the default: you name directories, and Git generates patterns that take the top level plus the directories you asked for. It is restricted on purpose, because matching directory prefixes is fast even when the tree has a million paths.

```console runnable
$ git clone -q --sparse yard yard-root

$ cd yard-root

$ ls
yard.md

$ git sparse-checkout list

$ git sparse-checkout set --no-cone '/*' '!/photos/'

$ ls
recipes
signs
yard.md

$ git sparse-checkout list
/*
!/photos/

$ cat .git/info/sparse-checkout
/*
!/photos/

$ cd ..
```

`git clone --sparse` starts a clone at the smallest possible cone — the files at the top of the tree and nothing else — which is the right way to clone something enormous before you know which corner you want.

`--no-cone` takes `.gitignore`-style patterns instead, so you can say "everything except the photos". It is more expressive and slower, and cone mode is what you should reach for unless the thing you want cannot be written as a set of directories.

## Fewer objects: a partial clone

```console runnable
$ git clone --filter=blob:none yard yard-copied
Cloning into 'yard-copied'...
warning: --filter is ignored in local clones; use file:// instead.
done.

$ rm -rf yard-copied

$ git clone -q --filter=blob:none file:///home/learner/lab/advanced-git/big/shared.git yard-lean

$ cd yard-lean

$ git log --oneline
4a683ce Add the poster
b43508f Wetten the rye dough
30c2555 Start the yard book

$ git config get remote.origin.promisor
true

$ git config get remote.origin.partialclonefilter
blob:none

$ git rev-list --objects --all --missing=print | grep '^?'
?cb6afae910d7253db2a8d7ec76a31315fbb205d2

$ git show HEAD~2:recipes/rye.md
Rye: 800g rye flour, 200g wheat, 750g water.

$ git rev-list --objects --all --missing=print | grep -c '^?'
0

$ cd ..
```

The first attempt shows something worth knowing: cloning a path on the same machine takes a shortcut — it hard-links or copies the object store wholesale — so `--filter` has nothing to do and Git says so in a warning. A `file://` URL asks for the real protocol, with a server process on the other end, which is the only way to filter.

With the filter, the clone has every commit and every tree, and only the blobs it needed for the checkout. `remote.origin.promisor=true` records that this remote is allowed to be asked for missing objects later, and `remote.origin.partialclonefilter` remembers the filter so later fetches use it too.

`git rev-list --objects --all --missing=print` lists what is absent, marked with a `?`: here, exactly one blob — the old version of `recipes/rye.md`, the only object no commit's checkout needed.

Then `git show HEAD~2:recipes/rye.md` asks for it, and Git fetches that one object from the promisor remote without being told to. Afterwards nothing is missing. That is the bargain: a small clone, and a network round trip the first time anybody looks at an old version. The common filters are `blob:none`, `blob:limit=1m` for "no blob over a megabyte", and `tree:0` for the most aggressive form, which fetches trees on demand too.

## Fewer commits: a shallow clone

```console runnable
$ git clone -q --depth 1 file:///home/learner/lab/advanced-git/big/shared.git yard-recent

$ cd yard-recent

$ git log --oneline
4a683ce Add the poster

$ git rev-parse --is-shallow-repository
true

$ cat .git/shallow
4a683ce6ad3a9d67699b068b68f45f248e78abd2

$ git fetch -q --unshallow

$ git log --oneline
4a683ce Add the poster
b43508f Wetten the rye dough
30c2555 Start the yard book

$ git rev-parse --is-shallow-repository
false

$ cd ..
```

`--depth 1` takes one commit and stops. `.git/shallow` holds the hashes where the history has been cut, and `git rev-parse --is-shallow-repository` says `true`.

A shallow clone is the right tool for a build that only needs the current source, and the wrong one for anything that asks about the past: no `git log` beyond the cut, no merge base with an old branch, no blame that goes back. `git fetch --unshallow` undoes it by fetching the rest, after which `.git/shallow` is gone and the repository is ordinary. `--shallow-since=<date>` and `--shallow-exclude=<ref>` are the other two ways to choose the cut.

## Both at once

```console runnable
$ git clone -q --filter=blob:none --sparse file:///home/learner/lab/advanced-git/big/shared.git yard-lean-sparse

$ cd yard-lean-sparse

$ ls
yard.md

$ git sparse-checkout set recipes

$ ls
recipes
yard.md

$ git rev-list --objects --all --missing=print | grep -c '^?'
3

$ cd ..
```

A partial clone and a sparse checkout are the standard pair for a genuinely large repository: `--filter=blob:none --sparse` downloads commits and trees but almost no file content, and checks out only the top level until you ask for more. Three blobs are still missing here — the ones outside the corner we chose — and they will arrive the moment anything needs them.

## Big files: Git LFS

Everything above makes a big repository cheaper to use. None of it makes a repository with a hundred revisions of a hundred-megabyte video any smaller, because those revisions are genuinely in the history and every clone that wants the current one has to be able to get it.

Git LFS is the usual answer, and it is not part of Git: it is a separate program that installs itself into Git's filter machinery.

```console runnable
$ git init -q -b main posters

$ cd posters

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ git lfs install --local
Updated Git hooks.
Git LFS initialized.

$ git lfs track "*.png"
Tracking "*.png"

$ cat .gitattributes
*.png filter=lfs diff=lfs merge=lfs -text

$ printf 'The yard opens at five.\n' > yard.md

$ head -c 120000 /dev/zero | tr '\0' 'P' > poster.png

$ git add -A

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Add the poster'

$ git cat-file -p HEAD:poster.png
version https://git-lfs.github.com/spec/v1
oid sha256:83d9b8a94b477f72c9cff63c73c9572794d82c3a7fe84174e0be384f5b841c37
size 120000

$ git cat-file -s HEAD:poster.png
131

$ wc -c < poster.png
120000

$ git lfs ls-files
83d9b8a94b * poster.png

$ find .git/lfs/objects -type f
.git/lfs/objects/83/d9/83d9b8a94b477f72c9cff63c73c9572794d82c3a7fe84174e0be384f5b841c37

$ git config get filter.lfs.clean
git-lfs clean -- %f

$ ls .git/hooks | grep -v sample
post-checkout
post-commit
post-merge
pre-push
```

`git lfs install --local` writes the configuration into this repository: a `clean` filter and a `smudge` filter, plus four hooks of its own. `git lfs track "*.png"` writes a line in `.gitattributes` saying that `*.png` goes through those filters — and `.gitattributes` is tracked, so everyone who clones gets the rule.

Then look at what was committed. `git cat-file -p HEAD:poster.png` is not an image: it is a three-line text file naming a version, a SHA-256 of the content, and a size. That is the pointer, 131 bytes of it, and that is what the history holds. The real hundred and twenty thousand bytes are in the working tree, and a copy is kept in `.git/lfs/objects`, filed under its own hash.

The `clean` filter did that on the way in, when `git add` ran. The `smudge` filter does the reverse on the way out, which is why the working tree holds the real file and not the pointer.

## Where the big file goes

```console runnable
$ cd ..

$ git init -q --bare -b main posters-shared.git

$ cd posters

$ git remote add origin ../posters-shared.git

$ git push origin main
Uploading LFS objects: 100% (1/1), 0 B | 0 B/s, done.
To ../posters-shared.git
 * [new branch]      main -> main

$ find ../posters-shared.git/lfs -type f
../posters-shared.git/lfs/objects/83/d9/83d9b8a94b477f72c9cff63c73c9572794d82c3a7fe84174e0be384f5b841c37

$ cd ..

$ git clone -q posters posters-copy

$ wc -c < posters-copy/poster.png
120000

$ head -c 40 posters-copy/poster.png; echo
PPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPP

$ git -C posters-copy lfs ls-files
83d9b8a94b * poster.png
```

The push sends the commits to Git and the LFS object by its own route — here, into an `lfs` directory inside the bare repository, because the remote is a path on this machine. Against a hosting service it would be an HTTP API, which is why LFS needs support on the server side and a plain Git remote is not always enough.

A clone gets both halves and reassembles them: the pointer comes from Git, the object from the LFS store, and the working tree holds the real bytes. Without `git-lfs` installed, that same clone would check out the pointer text itself — which is the surprise that makes people think the files are corrupted.

```console runnable
$ ls ~/lab/advanced-git/big
posters
posters-copy
posters-shared.git
shared.git
yard
yard-lean
yard-lean-sparse
yard-recent
yard-recipes
yard-root

$ git -C yard-lean rev-list --objects --all --missing=print | grep -c '^?'
0

$ git -C yard-recent rev-parse --is-shallow-repository
false

$ git -C yard-lean-sparse sparse-checkout list
recipes

$ git -C posters lfs ls-files
83d9b8a94b * poster.png
```

Five clones of one small repository, each cheap in a different way, and a sixth repository whose big file never entered the history at all.

## What to remember

Sparse-checkout makes the **working tree** smaller: `git sparse-checkout set <dirs>` in cone mode, `--no-cone` for patterns, `add` to extend, `disable` to undo. The index still holds everything, marked `S` in `git ls-files -v`, and the clone is not any smaller.

A partial clone makes the **download** smaller: `git clone --filter=blob:none`, served only by a repository with `uploadpack.allowFilter`, recorded as a promisor remote, with missing objects fetched on demand and listed by `git rev-list --objects --all --missing=print`.

A shallow clone makes the **history** shorter: `git clone --depth N`, cut points in `.git/shallow`, undone with `git fetch --unshallow`. Over a local path, both `--filter` and `--depth` need a `file://` URL or Git takes its local shortcut and ignores them.

Git LFS changes **what is committed**: `git lfs track` puts a filter rule in `.gitattributes`, and the history gets a small pointer while the bytes travel separately. It is the only one of the four that the people cloning have to have installed.

The deeper versions of all this — what the filters cost the server, how the promisor machinery behaves when the remote is unreachable, and how to go sparse in a repository with millions of paths — are [[sparse-and-partial]] and [[monorepo-operations]]. What the objects weigh and how Git packs them is [[packs-and-performance]].

```quiz
id: big-sparse-index
question: "After git sparse-checkout set recipes, what does git ls-files report?"
options:
  - text: "Every path in the repository; the ones not checked out are marked S by git ls-files -v"
    correct: true
  - "Only the paths under recipes, because the others were removed from the index"
  - "Every path, all marked S"
  - "Nothing until the sparse checkout is disabled"
explain: "The index is complete. The skip-worktree bit tells Git not to expect those paths on disk, which is why status stays clean while most of the tree is absent."
```

```quiz
id: big-filter-local
question: "git clone --filter=blob:none /path/to/repo warns that the filter is ignored. Why?"
options:
  - text: "A clone from a local path copies or hard-links the object store wholesale; a file:// URL asks for the real protocol, which is what can filter"
    correct: true
  - "The filter only works over HTTPS"
  - "The source repository is missing uploadpack.allowFilter, and the warning is about that"
  - "Filters are ignored unless --depth is given as well"
explain: "Local clones take a shortcut that has no notion of filtering. file:// forces a server process on the other end. The repository also has to allow filtering, but that produces a different error."
```

```quiz
id: big-lfs-pointer
question: "A repository tracks *.png with Git LFS. What does git cat-file -p HEAD:poster.png print?"
options:
  - text: "A three-line pointer giving a version URL, a SHA-256 oid and a size"
    correct: true
  - "The image bytes, exactly as in the working tree"
  - "Nothing; LFS files are not in the history"
  - "The path of the file in .git/lfs/objects"
explain: "The clean filter replaces the content with a pointer when the file is staged, so the pointer is what the commit holds. The bytes live in the LFS store and are put back by the smudge filter on checkout."
```

```quiz
id: big-shallow-limit
question: "You cloned with --depth 1. Which of these will not work?"
options:
  - text: "Finding the merge base with a branch that forked before the cut"
    correct: true
  - "Committing on top of what you have"
  - "Pushing that commit back"
  - "Reading the files in the checkout"
explain: "A shallow clone has no commits before its cut points, so anything that has to walk back past them fails. git fetch --unshallow brings the rest down and makes the repository ordinary."
```

```task
id: big-check-out-a-corner
title: Check out one corner of the tree
goal: |
  `~/lab/advanced-git/corner/` holds `yard`, whose working tree has `recipes`, `signs` and `photos` in it.

  Beside it, make a clone called `yard-recipes` whose working tree holds only the `recipes` directory and the files at the top of the tree — without deleting anything, and with the clone still knowing about every path in the repository.
setup: |
  BIG_DIR=/home/learner/lab/advanced-git/corner
  @include shared/big-start.sh
hints:
  - 'git clone yard yard-recipes first; the restriction is applied inside the clone.'
  - 'git sparse-checkout set <directory> is the whole command, and cone mode is the default.'
  - 'Do not remove the other directories by hand: the point is that Git stops writing them, not that they are deleted.'
checks:
  - name: Only the chosen corner is on disk
    run: cd /home/learner/lab/advanced-git/corner/yard-recipes && ls -1 && git sparse-checkout list
    expect: |
      recipes
      yard.md
      recipes
  - name: The index still knows every path
    run: cd /home/learner/lab/advanced-git/corner/yard-recipes && git ls-files -v
    expect: |
      S photos/poster.txt
      H recipes/rye.md
      H recipes/sourdough.md
      S signs/counter.md
      H yard.md
  - name: The clone is complete and the tree is clean
    run: cd /home/learner/lab/advanced-git/corner/yard-recipes && git log --format=%s -1 && git show HEAD:photos/poster.txt | wc -c && git status --short
    expect: |
      Add the poster
      120000
solution: |
  cd /home/learner/lab/advanced-git/corner
  git clone -q yard yard-recipes
  cd yard-recipes
  ls
  git sparse-checkout set recipes
  ls
  git ls-files -v
```

```task
id: big-clone-without-the-blobs
title: Clone without the file contents
goal: |
  `~/lab/advanced-git/lean/` holds `yard` and a bare copy at `shared.git` that is willing to serve a partial clone.

  Beside them, make a clone called `yard-lean` that takes every commit and tree but no file contents except the ones the checkout needs, fetching anything else on demand. Clone from `shared.git`, and remember that a clone from a plain local path ignores the filter.

  Leave it with its one missing object still missing — do not go looking at old versions of files afterwards.
setup: |
  BIG_DIR=/home/learner/lab/advanced-git/lean
  @include shared/big-start.sh
hints:
  - 'The filter is --filter=blob:none.'
  - 'Use a file:// URL with the absolute path: file:///home/learner/lab/advanced-git/lean/shared.git'
  - 'git rev-list --objects --all --missing=print marks missing objects with a question mark.'
checks:
  - name: It is a partial clone of the whole history
    run: cd /home/learner/lab/advanced-git/lean/yard-lean && git log --format=%s && git config get remote.origin.partialclonefilter
    expect: |
      Add the poster
      Wetten the rye dough
      Start the yard book
      blob:none
  - name: The remote is recorded as one that can be asked for the rest
    run: cd /home/learner/lab/advanced-git/lean/yard-lean && git config get remote.origin.promisor
    expect: |
      true
  - name: Exactly one blob was left behind
    run: cd /home/learner/lab/advanced-git/lean/yard-lean && git rev-list --objects --all --missing=print | grep '^?'
    expect: |
      ?cb6afae910d7253db2a8d7ec76a31315fbb205d2
solution: |
  cd /home/learner/lab/advanced-git/lean
  git clone -q --filter=blob:none file:///home/learner/lab/advanced-git/lean/shared.git yard-lean
  cd yard-lean
  git log --oneline
  git config get remote.origin.promisor
  git rev-list --objects --all --missing=print | grep '^?'
```

```task
id: big-only-the-latest
title: Take the last commit, then the rest
goal: |
  `~/lab/advanced-git/recent/` holds `yard` and a bare copy at `shared.git`.

  Make a clone called `yard-recent` that starts with only the newest commit. Save its `git log --oneline` into `shallow.txt` inside that clone while it is still shallow.

  Then fetch the rest of the history into the same clone, so that it ends up as an ordinary complete repository.
setup: |
  BIG_DIR=/home/learner/lab/advanced-git/recent
  @include shared/big-start.sh
hints:
  - 'git clone --depth 1 takes the newest commit only, and needs a file:// URL over a local path.'
  - 'git rev-parse --is-shallow-repository tells you which state you are in.'
  - 'git fetch --unshallow brings down everything that was cut off.'
checks:
  - name: It started with one commit
    run: cd /home/learner/lab/advanced-git/recent/yard-recent && cat shallow.txt
    expect: |
      4a683ce Add the poster
  - name: It is no longer shallow
    run: cd /home/learner/lab/advanced-git/recent/yard-recent && git rev-parse --is-shallow-repository && git log --format=%s
    expect: |
      false
      Add the poster
      Wetten the rye dough
      Start the yard book
  - name: The whole history is there and the cut points are gone
    run: cd /home/learner/lab/advanced-git/recent/yard-recent && ls -1 shallow.txt && git rev-list --count HEAD && ls .git | grep -c shallow
    expect: |
      shallow.txt
      3
      0
solution: |
  cd /home/learner/lab/advanced-git/recent
  git clone -q --depth 1 file:///home/learner/lab/advanced-git/recent/shared.git yard-recent
  cd yard-recent
  git rev-parse --is-shallow-repository
  git log --oneline > shallow.txt
  cat shallow.txt
  git fetch -q --unshallow
  git log --oneline
  git rev-parse --is-shallow-repository
```

```task
id: big-store-a-big-file
title: Keep a big file out of the history
goal: |
  `~/lab/advanced-git/assets/posters` holds `yard.md` and an uncommitted `poster.png` of a hundred and twenty thousand bytes. It already has `../posters-shared.git` as `origin`.

  Set Git LFS up in this repository alone, have it handle every `*.png`, and commit both the tracking rule and the poster with the message `Add the poster`. Then push `main` to `origin`.

  When you are done the commit must hold a pointer rather than the image, and the image itself must have reached the bare repository.
setup: |
  BIG_DIR=/home/learner/lab/advanced-git/assets
  BIG_SHAPE=posters
  @include shared/big-start.sh
hints:
  - 'git lfs install --local sets LFS up for this repository without touching your global configuration.'
  - 'git lfs track "*.png" writes the rule into .gitattributes, which has to be committed too.'
  - 'git cat-file -p HEAD:poster.png shows what actually went into the commit.'
checks:
  - name: The rule is tracked and the commit holds a pointer
    run: cd /home/learner/lab/advanced-git/assets/posters && cat .gitattributes && git cat-file -p HEAD:poster.png
    expect: |
      *.png filter=lfs diff=lfs merge=lfs -text
      version https://git-lfs.github.com/spec/v1
      oid sha256:83d9b8a94b477f72c9cff63c73c9572794d82c3a7fe84174e0be384f5b841c37
      size 120000
  - name: The working tree still has the real file
    run: cd /home/learner/lab/advanced-git/assets/posters && git lfs ls-files && wc -c < poster.png && git cat-file -s HEAD:poster.png
    expect: |
      83d9b8a94b * poster.png
      120000
      131
  - name: Both halves reached the bare repository
    run: cd /home/learner/lab/advanced-git/assets/posters && git -C ../posters-shared.git log --format=%s -1 && find ../posters-shared.git/lfs -type f
    expect: |
      Add the poster
      ../posters-shared.git/lfs/objects/83/d9/83d9b8a94b477f72c9cff63c73c9572794d82c3a7fe84174e0be384f5b841c37
solution: |
  cd /home/learner/lab/advanced-git/assets/posters
  git lfs install --local
  git lfs track "*.png"
  cat .gitattributes
  git add -A
  git commit -q -m 'Add the poster'
  git cat-file -p HEAD:poster.png
  git push -q origin main
  git lfs ls-files
```
