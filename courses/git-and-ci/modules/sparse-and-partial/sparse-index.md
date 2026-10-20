---
id: sparse-index
title: "The sparse index"
summary: "A sparse checkout keeps every path in the index, which is fine until the index has a million of them. The sparse index collapses whole directories into single entries that point at trees. This lesson turns it on, reads the collapsed entries, watches a command expand it by accident, and turns it off again."
minutes: 80
objectives:
  - "Turn the sparse index on with `git sparse-checkout reapply --sparse-index`"
  - "Read collapsed directory entries with `git ls-files --sparse`"
  - "See that a collapsed entry is a tree object, the same one the commit records"
  - "Recognise the hint a command prints when it expands the index"
  - "Work inside the cone without expanding anything"
  - "Watch a widened cone expand exactly one directory"
  - "Turn it off with `--no-sparse-index` for a tool that cannot cope"
sources:
  - title: "git-sparse-checkout(1), sparse index"
    url: https://git-scm.com/docs/git-sparse-checkout#_sparse_index
  - title: "git-ls-files(1), --sparse"
    url: https://git-scm.com/docs/git-ls-files#Documentation/git-ls-files.txt---sparse
  - title: "Make your monorepo feel small with Git's sparse index"
    url: https://github.blog/open-source/git/make-your-monorepo-feel-small-with-gits-sparse-index/
resources:
  - title: "git-config(1), index.sparse"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-indexsparse
    kind: reference
    note: "The setting the reapply flags write, and what it means on its own."
  - title: "gitformat-index(5)"
    url: https://git-scm.com/docs/gitformat-index
    kind: reference
    note: "The on-disk file these entries live in, for when the collapsed form stops feeling like magic."
---

## Every path, whether you asked for it or not

A sparse checkout leaves files off the disk. It does not leave anything out of the index: all eleven paths are still there, each with its mode and its blob, each marked skip-worktree.

On this repository that is eleven entries and nobody notices. On a repository with two million files, where a team has narrowed the checkout to the four thousand they work on, it is two million entries — read, parsed and written back by every command that touches the index. That is the cost the sparse index removes.

```console runnable
$ cd ~/lab/sparse-and-partial/sindex/book

$ git sparse-checkout set yard

$ ls
README.md
yard

$ git config get index.sparse || echo "not set"
not set
```

```console runnable
$ git ls-files --sparse
README.md
bakery/flour.md
bakery/ovens.md
bakery/recipes/bread.md
bakery/recipes/buns.md
docs/handbook.md
docs/numbers.md
tools/count.sh
tools/sweep.sh
yard/gate.md
yard/open.md

$ git ls-files --sparse | wc -l
11
```

Eleven entries for two directories' worth of files on disk.

## Collapsing

```console runnable
$ git sparse-checkout reapply --sparse-index

$ git config get index.sparse
true
```

No output, one setting. Now look again.

```console runnable
$ git ls-files --sparse
README.md
bakery/
docs/
tools/
yard/gate.md
yard/open.md

$ git ls-files --sparse | wc -l
6
```

Six entries instead of eleven, and three of them end in a slash. `bakery/`, `docs/` and `tools/` are **directory entries**: one index entry standing for everything underneath, however deep it goes. `bakery/recipes/bread.md` is not missing from the repository — it is inside the thing `bakery/` points at.

The saving on this toy is five entries. On the two-million-file repository it is the difference between an index of two million entries and one of a few thousand.

## What a collapsed entry actually is

```console runnable
$ git ls-files --sparse --stage
100644 02a3f03c329ab63a50c5a08742efd6cce8631cce 0	README.md
040000 5b51cebade249254cf72b6c71a1de1bd0bbe4890 0	bakery/
040000 70d775c033febab1134c367efc4b191d071b12fc 0	docs/
040000 9cf32409e94458fd1a588bd2919a5fd7c3bec663 0	tools/
100644 e3245c6eb998e9f081d4334d089c729fc16db664 0	yard/gate.md
100644 3eb925aa4fbf8f05ecba519dd69eb2c24a4ac889 0	yard/open.md

$ git rev-parse HEAD:bakery
5b51cebade249254cf72b6c71a1de1bd0bbe4890

$ git cat-file -t "$(git rev-parse HEAD:bakery)"
tree
```

Mode `040000`, which is the mode for a tree, and an object id. That id is not a new object Git invented for the index: it is the tree the commit already records for that directory.

This is why the whole idea works. Git does not need to list what is inside `bakery` to know the index is correct — the tree hash says what is inside, exactly, and it is already in the object database. [[index-and-tree-plumbing]] goes through the same structure from the other direction.

It is also why the sparse index needs cone mode. A directory can be collapsed only if the sparse rules give the same answer for everything inside it, and that is precisely what a cone guarantees and raw patterns do not.

## Expanding, by accident

```console runnable
$ git ls-files
hint: The sparse index is expanding to a full index, a slow operation.
hint: Your working directory likely has contents that are outside of
hint: your sparse-checkout patterns. Use 'git sparse-checkout list' to
hint: see your sparse-checkout definition and compare it to your working
hint: directory contents. Cleaning up any merge conflicts or staged
hint: changes before running 'git sparse-checkout clean' or 'git
hint: sparse-checkout reapply' may assist in this cleanup.
hint: Disable this message with "git config set advice.sparseIndexExpanded false"
README.md
bakery/flour.md
bakery/ovens.md
bakery/recipes/bread.md
bakery/recipes/buns.md
docs/handbook.md
docs/numbers.md
tools/count.sh
tools/sweep.sh
yard/gate.md
yard/open.md
```

Every command still works on a sparse index. The ones that have not been taught about directory entries work by expanding it first, and Git tells you so.

Read the hint as a performance warning, not an error: the command was correct and the output is complete. But that expansion is the thing the sparse index exists to avoid, so a script that runs a command like this in a loop has given the feature back.

The list of commands that are sparse-aware has grown with every Git release. `status`, `add`, `commit`, `checkout`, `merge` and friends have all been taught; `ls-files` needs the `--sparse` flag to say you want the collapsed view rather than the expanded one.

## Working inside the cone

```console runnable
$ echo "The hose is on the south wall." >> yard/gate.md

$ git add yard/gate.md

$ git status --short
M  yard/gate.md

$ git ls-files --sparse
README.md
bakery/
docs/
tools/
yard/gate.md
yard/open.md
```

A change, staged, and the index is still six entries. Nothing in that operation needed to know what is inside `bakery`, so nothing expanded it.

```console runnable
$ git commit -q -m "yard: note the hose"

$ git ls-files --sparse
README.md
bakery/
docs/
tools/
yard/gate.md
yard/open.md
```

The commit too. This is the normal case on a sparse-index repository: a day's work inside the cone never touches the collapsed part at all.

## Widening

```console runnable
$ git sparse-checkout add docs

$ git ls-files --sparse
README.md
bakery/
docs/handbook.md
docs/numbers.md
tools/
yard/gate.md
yard/open.md

$ ls
README.md
docs
yard
```

`docs` was added to the cone, so its entry had to be expanded into the two files it holds — Git cannot mark the files skip-worktree one way or another while they are hidden inside a tree. `bakery/` and `tools/` are untouched and still collapsed.

Expansion is per directory, in other words, and only where the rules changed.

## Turning it off

Some tools read `.git/index` themselves, and the older ones do not know what a directory entry is. For those, the sparse index can be switched off without giving up the sparse checkout:

```console runnable
$ git sparse-checkout reapply --no-sparse-index
hint: The sparse index is expanding to a full index, a slow operation.
hint: Your working directory likely has contents that are outside of
hint: your sparse-checkout patterns. Use 'git sparse-checkout list' to
hint: see your sparse-checkout definition and compare it to your working
hint: directory contents. Cleaning up any merge conflicts or staged
hint: changes before running 'git sparse-checkout clean' or 'git
hint: sparse-checkout reapply' may assist in this cleanup.
hint: Disable this message with "git config set advice.sparseIndexExpanded false"

$ git config get index.sparse
false

$ git ls-files --sparse | wc -l
11

$ ls
README.md
docs
yard
```

The index is expanded — eleven entries again — and `index.sparse` is false, so nothing will collapse it again until you say so. The working tree did not change: `docs` and `yard` are still the only directories on disk, because the checkout and the index are two separate questions.

```console runnable
$ git sparse-checkout reapply --sparse-index

$ git ls-files --sparse
README.md
bakery/
docs/handbook.md
docs/numbers.md
tools/
yard/gate.md
yard/open.md
```

```console runnable
$ git status --short

$ git log --oneline -2
aa5499d yard: note the hose
2aeefac yard: note the compost day
```

Two settings, then: `core.sparseCheckout` decides what is written to disk, and `index.sparse` decides how the index stores what it knows. The first one is what saves your editor; the second is what saves Git itself, and on a repository big enough to need it, it is [[packs-and-performance]] territory — a measurement, not a preference.

## Practice

```task
id: index-turn-it-on
title: Collapse the index
goal: |
  In the lab, work in `book`. Narrow the checkout to `yard`, then turn the sparse index on so that the directories outside the cone are stored as single entries.
hints:
  - 'The flag goes on `git sparse-checkout reapply`.'
  - '`git ls-files --sparse` shows the collapsed view; without the flag you get the expanded one.'
  - 'A collapsed entry has mode `040000` and a name ending in a slash.'
checks:
  - name: The index is collapsed to six entries
    run: "cd /home/learner/lab/sparse-and-partial/collapsing/book && git ls-files --sparse"
    expect: |
      README.md
      bakery/
      docs/
      tools/
      yard/gate.md
      yard/open.md
  - name: Three of them are directories
    run: "cd /home/learner/lab/sparse-and-partial/collapsing/book && git ls-files --sparse --stage | grep -c '^040000'"
    expect: "3"
  - name: The setting is recorded
    run: "cd /home/learner/lab/sparse-and-partial/collapsing/book && git config get index.sparse"
    expect: "true"
  - name: And the working tree is narrow
    run: "ls /home/learner/lab/sparse-and-partial/collapsing/book"
    expect: |
      README.md
      yard
setup: |
  SPAR_DIR=/home/learner/lab/sparse-and-partial/collapsing
  @include shared/sparse-start.sh
solution: |
  cd ~/lab/sparse-and-partial/collapsing/book
  git sparse-checkout set yard
  git sparse-checkout reapply --sparse-index
  git ls-files --sparse
```

```task
id: index-read-the-collapsed-entries
title: Prove a collapsed entry is a tree
goal: |
  In the lab, work in `book`. Narrow the checkout to `yard` and turn the sparse index on, then write the collapsed directory entries — mode, object id and path, in that order, separated by single spaces — into `../dirs.txt`, one per line.

  The point of the file is what comes next: those object ids should be the same trees the commit records.
hints:
  - '`git ls-files --sparse --stage` prints mode, object id, stage and path.'
  - '`awk` can select the lines whose first field is `040000` and print the fields you want.'
  - '`git rev-parse HEAD:bakery` prints the tree the commit records for that directory.'
checks:
  - name: The three collapsed entries were recorded
    run: "cat /home/learner/lab/sparse-and-partial/entries/dirs.txt"
    expect: |
      040000 5b51cebade249254cf72b6c71a1de1bd0bbe4890 bakery/
      040000 70d775c033febab1134c367efc4b191d071b12fc docs/
      040000 9cf32409e94458fd1a588bd2919a5fd7c3bec663 tools/
  - name: The recorded id is the tree the commit holds
    run: "cd /home/learner/lab/sparse-and-partial/entries && test \"$(awk '$3 == \"bakery/\" {print $2}' dirs.txt)\" = \"$(git -C book rev-parse HEAD:bakery)\" && echo 'same object'"
    expect: "same object"
  - name: And it really is a tree
    run: "cd /home/learner/lab/sparse-and-partial/entries && git -C book cat-file -t \"$(awk '$3 == \"tools/\" {print $2}' dirs.txt)\""
    expect: "tree"
  - name: Six entries in all
    run: "cd /home/learner/lab/sparse-and-partial/entries/book && git ls-files --sparse | wc -l"
    expect: "6"
setup: |
  SPAR_DIR=/home/learner/lab/sparse-and-partial/entries
  @include shared/sparse-start.sh
solution: |
  cd ~/lab/sparse-and-partial/entries/book
  git sparse-checkout set yard
  git sparse-checkout reapply --sparse-index
  git ls-files --sparse --stage | awk '$1 == "040000" { print $1, $2, $4 }' > ../dirs.txt
  cat ../dirs.txt
  git rev-parse HEAD:bakery
```

```task
id: index-expand-for-a-tool
title: Expand the index without widening the checkout
goal: |
  In the lab, work in `book`. Narrow the checkout to `yard` and turn the sparse index on, recording the collapsed listing in `../collapsed.txt`.

  Then turn the sparse index off — leaving the sparse checkout exactly as it is — and record the expanded listing in `../expanded.txt`.
hints:
  - 'Both listings come from `git ls-files --sparse`; what changes is the index behind it.'
  - '`--no-sparse-index` is the opposite flag, on the same command.'
  - 'The working tree should be the same before and after.'
checks:
  - name: The collapsed listing was recorded
    run: "cat /home/learner/lab/sparse-and-partial/expanding/collapsed.txt"
    expect: |
      README.md
      bakery/
      docs/
      tools/
      yard/gate.md
      yard/open.md
  - name: And the expanded one has every path
    run: "wc -l < /home/learner/lab/sparse-and-partial/expanding/expanded.txt"
    expect: "11"
  - name: The setting is off
    run: "cd /home/learner/lab/sparse-and-partial/expanding/book && git config get index.sparse"
    expect: "false"
  - name: But the checkout is still narrow
    run: "ls /home/learner/lab/sparse-and-partial/expanding/book"
    expect: |
      README.md
      yard
setup: |
  SPAR_DIR=/home/learner/lab/sparse-and-partial/expanding
  @include shared/sparse-start.sh
solution: |
  cd ~/lab/sparse-and-partial/expanding/book
  git sparse-checkout set yard
  git sparse-checkout reapply --sparse-index
  git ls-files --sparse > ../collapsed.txt
  git sparse-checkout reapply --no-sparse-index
  git ls-files --sparse > ../expanded.txt
  git config get index.sparse
  ls
```

```task
id: index-widen-without-expanding
title: Widen the cone and expand only what changed
goal: |
  In the lab, work in `book`. Narrow the checkout to `yard`, turn the sparse index on, then add `bakery/recipes` to the cone — without turning the sparse index off.

  Afterwards, exactly one of the previously collapsed directories should have been opened up.
hints:
  - '`git sparse-checkout add` extends the selection.'
  - 'Adding a directory inside `bakery` means `bakery` itself can no longer be one entry.'
  - '`docs/` and `tools/` have no reason to change.'
checks:
  - name: Only bakery was expanded
    run: "cd /home/learner/lab/sparse-and-partial/widening/book && git ls-files --sparse"
    expect: |
      README.md
      bakery/flour.md
      bakery/ovens.md
      bakery/recipes/bread.md
      bakery/recipes/buns.md
      docs/
      tools/
      yard/gate.md
      yard/open.md
  - name: Two directory entries are left
    run: "cd /home/learner/lab/sparse-and-partial/widening/book && git ls-files --sparse --stage | grep -c '^040000'"
    expect: "2"
  - name: The sparse index is still on
    run: "cd /home/learner/lab/sparse-and-partial/widening/book && git config get index.sparse"
    expect: "true"
  - name: And the cone holds both selections
    run: "cd /home/learner/lab/sparse-and-partial/widening/book && git sparse-checkout list"
    expect: |
      bakery/recipes
      yard
setup: |
  SPAR_DIR=/home/learner/lab/sparse-and-partial/widening
  @include shared/sparse-start.sh
solution: |
  cd ~/lab/sparse-and-partial/widening/book
  git sparse-checkout set yard
  git sparse-checkout reapply --sparse-index
  git sparse-checkout add bakery/recipes
  git ls-files --sparse
  git sparse-checkout list
```

## Check yourself

```quiz
id: index-what-is-a-collapsed-entry
question: "`git ls-files --sparse` prints a line reading `bakery/`. What is stored in the index for it?"
options:
  - id: a
    text: "A placeholder with no object id, to be filled in when the directory is checked out."
  - id: b
    text: "One entry with mode `040000` and the object id of the tree for that directory — the same tree the commit records."
    correct: true
  - id: c
    text: "An entry for each file inside, with a shared prefix stored once."
  - id: d
    text: "The directory's name only; Git reads the files from disk when it needs them."
explanation: "The tree object already describes everything inside that directory, and it is already in the object database, so one entry pointing at it is a complete record. That is what makes the collapse free rather than lossy."
```

```quiz
id: index-expansion-hint
question: "A command prints that the sparse index is expanding to a full index, a slow operation. What does that mean for the command's result?"
options:
  - id: a
    text: "The result may be incomplete; the command should be run again."
  - id: b
    text: "The result is correct and complete — only the work done to produce it was more than it needed to be."
    correct: true
  - id: c
    text: "The sparse checkout has been turned off."
  - id: d
    text: "The index is corrupt and should be rebuilt."
explanation: "Expansion is the fallback for a command that has not been taught about directory entries. Correctness is never at stake; the warning is about cost, which matters when that command runs in a loop."
```

```quiz
id: index-why-cone
question: "Why does the sparse index require cone mode?"
options:
  - id: a
    text: "Raw patterns cannot be stored in `.git/info/sparse-checkout` alongside a sparse index."
  - id: b
    text: "Because a directory can only be collapsed when the rules give the same answer for every path inside it, which a cone guarantees and arbitrary patterns do not."
    correct: true
  - id: c
    text: "Cone mode is newer, and the feature has not been extended yet."
  - id: d
    text: "Raw patterns make the index larger, which cancels out the saving."
explanation: "A negative pattern that excludes one file inside an otherwise included directory means that directory has no single answer, so it cannot be one entry. Cone mode's whole-directory restriction is exactly the property the collapse relies on."
```

```quiz
id: index-two-settings
question: "`index.sparse` is turned off while the sparse checkout is left alone. What changes?"
options:
  - id: a
    text: "Every file comes back onto the disk."
  - id: b
    text: "The index stores every path again; the working tree is unchanged."
    correct: true
  - id: c
    text: "The sparse patterns are discarded."
  - id: d
    text: "Nothing, until the next checkout."
explanation: "`core.sparseCheckout` decides what gets written to disk and `index.sparse` decides how the index stores what it knows. They are independent, which is what makes it possible to appease an old tool that reads the index file without widening the checkout."
```
