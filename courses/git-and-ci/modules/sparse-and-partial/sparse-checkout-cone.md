---
id: sparse-checkout-cone
title: "Cone-mode sparse checkout"
summary: "A sparse checkout writes only part of the repository to disk. Nothing is deleted, nothing is excluded from history, and every command that reads commits still sees everything — which makes the whole feature easy to misread the first time. This lesson narrows a checkout to two directories, proves the rest is still there, and puts it back."
minutes: 85
objectives:
  - "Turn on a cone-mode sparse checkout and select directories with `git sparse-checkout set`"
  - "Read the generated patterns in `.git/info/sparse-checkout` and know why they look like that"
  - "See what a nested selection pulls in alongside it"
  - "Tell a skipped file from a missing one with `git ls-files -t`"
  - "Reach content that is not on disk with `git log`, `git show` and `git grep`"
  - "Add a directory, test a path against the rules, and understand why a file is refused"
  - "Recognise what happens when something outside the cone is written anyway"
  - "Turn the whole thing off with `git sparse-checkout disable`"
sources:
  - title: "git-sparse-checkout(1)"
    url: https://git-scm.com/docs/git-sparse-checkout
  - title: "git-ls-files(1)"
    url: https://git-scm.com/docs/git-ls-files
  - title: "Bring your monorepo down to size with sparse-checkout"
    url: https://github.blog/open-source/git/bring-your-monorepo-down-to-size-with-sparse-checkout/
resources:
  - title: "git-sparse-checkout(1), internals"
    url: https://git-scm.com/docs/git-sparse-checkout#_internals
    kind: reference
    note: "What cone mode generates, and the pattern set it is restricted to."
  - title: "git-update-index(1), --skip-worktree"
    url: https://git-scm.com/docs/git-update-index#Documentation/git-update-index.txt---no-skip-worktree
    kind: reference
    note: "The index bit a sparse checkout sets, and what Git promises about files that carry it."
---

## A working tree with holes in it

A large repository has one obvious cost and one that creeps up on you. The obvious one is the clone. The creeping one is the working tree: thousands of files you never open, slowing every command that has to walk them and every editor that has to index them.

A sparse checkout addresses the second. It writes part of the repository to disk and leaves the rest out, while the index and the history stay exactly as complete as they were.

```console runnable
$ cd ~/lab/sparse-and-partial/cone/book

$ ls
README.md
bakery
docs
tools
yard

$ git log --oneline
2aeefac yard: note the compost day
315b2e5 tools: sweep and count
456793b docs: the handbook and the numbers
9d01ec6 bakery: ovens, flour and two recipes
c1e8179 yard: opening and locking
ece72ea book: start the yard book

$ git ls-files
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

Five entries at the top, eleven tracked files, six commits. Small enough to see all of at once, which is the only reason it fits on a page.

## Turning it on

```console runnable
$ git sparse-checkout init --cone

$ ls
README.md

$ git config get core.sparseCheckout
true

$ git config get core.sparseCheckoutCone
true

$ git sparse-checkout list
```

One command, and the working tree is down to `README.md`.

Three things happened. `core.sparseCheckout` was set, which tells Git to honour the pattern file at all. `core.sparseCheckoutCone` was set, which restricts those patterns to whole directories — that is what cone mode means. And the pattern file was written with a starting rule: keep the files at the top level, skip the directories.

`git sparse-checkout list` prints nothing yet, because nothing has been selected.

## Choosing directories

```console runnable
$ git sparse-checkout set yard bakery/recipes

$ ls
README.md
bakery
yard

$ ls bakery
flour.md
ovens.md
recipes

$ ls bakery/recipes
bread.md
buns.md
```

Two selections, and both appeared. Look at what came with the second one.

`bakery/recipes` was asked for; `bakery/flour.md` and `bakery/ovens.md` arrived too. That is not a bug and it is not a bonus — it is what a cone is. To hold a directory, Git holds the path down to it, and the files sitting in each directory along that path come with it. What it does **not** bring is the siblings: `docs` and `tools` are still absent, and so would `bakery/pastries` be if it existed.

```console runnable
$ git sparse-checkout list
bakery/recipes
yard

$ cat .git/info/sparse-checkout
/*
!/*/
/bakery/
!/bakery/*/
/bakery/recipes/
/yard/
```

The pattern file is generated, and reading it is the fastest way to understand the rule.

`/*` keeps everything at the top. `!/*/` then drops every top-level directory. `/bakery/` puts one back — its files only — and `!/bakery/*/` drops the directories inside it again, until `/bakery/recipes/` names the one that stays. `/yard/` has no exclusion after it, so everything below `yard` is kept.

Six lines, built from two selections, and all of them are Git's work. In cone mode you do not edit this file; [[monorepo-operations]] deals with the repositories where that restriction starts to chafe.

## Skipped, not missing

```console runnable
$ git status --short

$ git ls-files -t
H README.md
H bakery/flour.md
H bakery/ovens.md
H bakery/recipes/bread.md
H bakery/recipes/buns.md
S docs/handbook.md
S docs/numbers.md
S tools/count.sh
S tools/sweep.sh
H yard/gate.md
H yard/open.md
```

`git status` has nothing to say. This is the part that unsettles people: four files are not on disk and Git considers the working tree clean.

`git ls-files -t` explains it. `H` is an ordinary cached entry. `S` is the skip-worktree bit, and it is a promise in both directions: Git will not write the file, and Git will not notice that it is absent. The index still holds every one of the eleven paths, with its blob, so the repository is complete — only the writing-out step was skipped.

That bit is an index property, not a repository property. [[index-and-tree-plumbing]] goes into what else lives there.

## The history is untouched

```console runnable
$ git log --oneline -- docs
456793b docs: the handbook and the numbers

$ git show HEAD~2:docs/handbook.md
How the yard runs, for new hands.

$ git grep -l sweeping || echo "nothing in the working tree"
nothing in the working tree

$ git grep -l sweeping HEAD
HEAD:tools/sweep.sh
```

Three different ways of reaching content that is not on the disk, and all of them work, because none of them read the working tree.

`git grep` is the exception that proves the rule: with no commit named it searches the working tree, finds nothing, and exits with a failure status. Name a commit and it searches that commit's content instead, where the file is exactly where it always was.

The rule to carry out of this: a sparse checkout changes what is on disk, and nothing else. Every command that reads commits behaves as it would in a full checkout.

## Adding, testing and being refused

```console runnable
$ git sparse-checkout add docs

$ ls
README.md
bakery
docs
yard

$ git sparse-checkout list
bakery/recipes
docs
yard
```

`add` extends the selection; `set` replaces it. On a long day that distinction is worth a moment's care, because `set` with one directory is a quiet way to throw away four others.

```console runnable
$ printf "%s\n" yard/open.md docs/handbook.md tools/sweep.sh | git sparse-checkout check-rules
yard/open.md
docs/handbook.md
```

`check-rules` reads paths on standard input and prints the ones the current rules would keep. It is the quick answer to why is this file not here, and it needs no checkout to work — handy in a script that is deciding what to build.

```console runnable
$ git sparse-checkout set yard README.md
fatal: 'README.md' is not a directory; to treat it as a directory anyway, rerun with --skip-checks

$ git sparse-checkout list
bakery/recipes
docs
yard
```

Cone mode selects directories, and it says so rather than quietly doing something surprising with a file. The rules are left exactly as they were: a refused command changed nothing.

`--skip-checks` would force it through, and the result would be a pattern that matches a directory named `README.md` that does not exist. The flag is there for scripts that know what they are doing, which is a smaller set than it sounds.

## Writing where there is nothing

```console runnable
$ mkdir tools

$ printf "%s\n" "not the real thing" > tools/sweep.sh

$ git status --short
 M tools/sweep.sh

$ git ls-files -t tools
S tools/count.sh
H tools/sweep.sh

$ rm -rf tools

$ git status --short
 D tools/sweep.sh

$ git sparse-checkout reapply

$ git status --short

$ git ls-files -t tools
S tools/count.sh
S tools/sweep.sh
```

Read those two lines carefully, because the mistake is easy to make and the message is easy to misread.

Writing a file at a skipped path drops the skip-worktree bit for it: the entry goes from `S` to `H`, and Git now expects that file to exist and compares it against the index. The content was not the recorded content, so the file is reported as modified. Delete it afterwards and the complaint changes to deleted, which is worse, because now the working tree is missing a file Git is watching for.

`git sparse-checkout reapply` is the broom. It re-evaluates the rules against the index and puts the skip-worktree bits back where they belong, which makes the phantom modification disappear. The next lesson is about when reapply matters and when it refuses.

## It does not travel

```console runnable
$ git clone -q ~/lab/sparse-and-partial/cone/book ~/lab/sparse-and-partial/cone/desk

$ cd ~/lab/sparse-and-partial/cone/desk

$ ls
README.md
bakery
docs
tools
yard

$ git config get core.sparseCheckout || echo "not set"
not set

$ git sparse-checkout set bakery

$ ls
README.md
bakery

$ git config get core.sparseCheckoutCone
true
```

The sparse configuration is local to a repository. A clone of a sparse repository is a full checkout, because the patterns live in `.git/info/sparse-checkout` and the settings live in `.git/config`, and neither is part of any commit.

Note also that `set` did the whole job here: no `init` first, and cone mode came on by itself. `git sparse-checkout init` is the older spelling and still works, but `set` is the one to reach for.

## Turning it off

```console runnable
$ cd ~/lab/sparse-and-partial/cone/book

$ git sparse-checkout disable

$ ls
README.md
bakery
docs
tools
yard

$ git config get core.sparseCheckout
false

$ git sparse-checkout list
fatal: this worktree is not sparse
```

`disable` restores every file and turns the setting off. `list` then refuses, because there is nothing sparse to list.

What it does not do is tidy up after itself: `.git/info/sparse-checkout` is still on disk with the last patterns in it. That is deliberate — turning the feature on again should not mean choosing the directories again — but it means the file's presence tells you nothing about whether the checkout is sparse right now. `core.sparseCheckout` is the setting that decides.

```console runnable
$ git status --short

$ git ls-files -t | head -4
H README.md
H bakery/flour.md
H bakery/ovens.md
H bakery/recipes/bread.md
```

A full checkout again, and a clean one: whatever you did while the tree was sparse, the index never stopped holding all eleven paths.

## Practice

```task
id: cone-select-two-directories
title: Narrow the checkout to two directories
goal: |
  In the lab, work in `book`. Put the working tree into a cone-mode sparse checkout holding `yard` and `docs`, and nothing else beyond the top-level files.
hints:
  - '`git sparse-checkout set` takes several directories at once.'
  - 'Cone mode is the default; you do not have to ask for it.'
  - '`git sparse-checkout list` shows what is currently selected.'
checks:
  - name: Only the two directories are on disk
    run: "ls /home/learner/lab/sparse-and-partial/selecting/book"
    expect: |
      README.md
      docs
      yard
  - name: And those are the ones selected
    run: "cd /home/learner/lab/sparse-and-partial/selecting/book && git sparse-checkout list"
    expect: |
      docs
      yard
  - name: Six files are skipped, not gone
    run: "cd /home/learner/lab/sparse-and-partial/selecting/book && git ls-files -t | grep -c '^S'"
    expect: "6"
  - name: In cone mode
    run: "cd /home/learner/lab/sparse-and-partial/selecting/book && git config get core.sparseCheckoutCone"
    expect: "true"
setup: |
  SPAR_DIR=/home/learner/lab/sparse-and-partial/selecting
  @include shared/sparse-start.sh
solution: |
  cd ~/lab/sparse-and-partial/selecting/book
  git sparse-checkout set yard docs
  git sparse-checkout list
  ls
```

```task
id: cone-reach-a-nested-directory
title: Select a directory inside a directory
goal: |
  In the lab, work in `book`. Narrow the checkout to `bakery/recipes` alone, then look at what else ended up on disk and at the patterns Git generated for it.
hints:
  - 'A cone holds the path down to what you asked for.'
  - '`.git/info/sparse-checkout` is written by Git, not by you.'
  - 'Selecting one thing with `set` replaces everything selected before it.'
checks:
  - name: Only bakery is on disk
    run: "ls /home/learner/lab/sparse-and-partial/nesting/book"
    expect: |
      README.md
      bakery
  - name: With its own files, and the directory that was asked for
    run: "cd /home/learner/lab/sparse-and-partial/nesting/book && ls bakery && git ls-files -t | grep -c '^S'"
    expect: |
      flour.md
      ovens.md
      recipes
      6
  - name: One selection, not two
    run: "cd /home/learner/lab/sparse-and-partial/nesting/book && git sparse-checkout list"
    expect: "bakery/recipes"
  - name: And the generated patterns say how
    run: "cat /home/learner/lab/sparse-and-partial/nesting/book/.git/info/sparse-checkout"
    expect: |
      /*
      !/*/
      /bakery/
      !/bakery/*/
      /bakery/recipes/
setup: |
  SPAR_DIR=/home/learner/lab/sparse-and-partial/nesting
  @include shared/sparse-start.sh
solution: |
  cd ~/lab/sparse-and-partial/nesting/book
  git sparse-checkout set bakery/recipes
  ls
  ls bakery
  cat .git/info/sparse-checkout
```

```task
id: cone-read-what-is-not-there
title: Read three files that are not on disk
goal: |
  In the lab, work in `book`. Narrow the checkout to `yard` alone, then — without widening it again — answer three questions about the rest of the repository, writing each answer to a file beside `book`:

  `../handbook.txt` holds the content of `docs/handbook.md` at HEAD. `../toolslog.txt` holds the one-line log of the commits that touched `tools`. `../found.txt` holds the paths at HEAD that contain the word `flour`, as `git grep -l` reports them.
hints:
  - '`git show HEAD:<path>` prints a file from a commit, whether or not it is checked out.'
  - '`git log --oneline -- <path>` limits history to a path that need not exist on disk.'
  - '`git grep` searches the working tree unless you name a commit to search instead.'
checks:
  - name: The file that is not there, read from HEAD
    run: "cat /home/learner/lab/sparse-and-partial/reading/handbook.txt"
    expect: "How the yard runs, for new hands."
  - name: The history of a directory that is not there
    run: "cat /home/learner/lab/sparse-and-partial/reading/toolslog.txt"
    expect: "315b2e5 tools: sweep and count"
  - name: And a search that reached it anyway
    run: "cat /home/learner/lab/sparse-and-partial/reading/found.txt"
    expect: |
      HEAD:bakery/flour.md
      HEAD:bakery/recipes/bread.md
  - name: The checkout really is narrow
    run: "ls /home/learner/lab/sparse-and-partial/reading/book"
    expect: |
      README.md
      yard
setup: |
  SPAR_DIR=/home/learner/lab/sparse-and-partial/reading
  @include shared/sparse-start.sh
solution: |
  cd ~/lab/sparse-and-partial/reading/book
  git sparse-checkout set yard
  git show HEAD:docs/handbook.md > ../handbook.txt
  git log --oneline -- tools > ../toolslog.txt
  git grep -l flour HEAD > ../found.txt
  ls
  cat ../handbook.txt ../toolslog.txt ../found.txt
```

```task
id: cone-put-it-all-back
title: Record the narrow tree, then undo it
goal: |
  In the lab, work in `book`. Narrow the checkout to `docs` alone and record two things while it is narrow: `../narrow.txt` holds the top-level listing, and `../patterns.txt` holds the generated pattern file.

  Then turn the sparse checkout off completely, so every file is back on disk.
hints:
  - 'Record both files before you disable anything; afterwards the evidence is gone.'
  - '`git sparse-checkout disable` restores the working tree and turns the setting off.'
  - 'Check `core.sparseCheckout` afterwards to see what disable left behind.'
checks:
  - name: The narrow listing was recorded
    run: "cat /home/learner/lab/sparse-and-partial/clearing/narrow.txt"
    expect: |
      README.md
      docs
  - name: With the patterns that produced it
    run: "cat /home/learner/lab/sparse-and-partial/clearing/patterns.txt"
    expect: |
      /*
      !/*/
      /docs/
  - name: Everything is back on disk, and the pattern file is still there
    run: "cd /home/learner/lab/sparse-and-partial/clearing/book && ls && test -f .git/info/sparse-checkout && echo 'patterns kept'"
    expect: |
      README.md
      bakery
      docs
      tools
      yard
      patterns kept
  - name: And the setting is off
    run: "cd /home/learner/lab/sparse-and-partial/clearing/book && git config get core.sparseCheckout"
    expect: "false"
setup: |
  SPAR_DIR=/home/learner/lab/sparse-and-partial/clearing
  @include shared/sparse-start.sh
solution: |
  cd ~/lab/sparse-and-partial/clearing/book
  git sparse-checkout set docs
  ls > ../narrow.txt
  cat .git/info/sparse-checkout > ../patterns.txt
  git sparse-checkout disable
  ls
  git config get core.sparseCheckout
```

## Check yourself

```quiz
id: cone-what-comes-with-it
question: "A cone-mode checkout selects `bakery/recipes` and nothing else. Which files are on disk?"
options:
  - id: a
    text: "Only the files inside `bakery/recipes`."
  - id: b
    text: "The files inside `bakery/recipes`, the files sitting directly in `bakery`, and the files at the top level — but no sibling directories."
    correct: true
  - id: c
    text: "Everything under `bakery`, including its other subdirectories."
  - id: d
    text: "The files inside `bakery/recipes` and the top-level files, but nothing from `bakery` itself."
explanation: "A cone holds the path down to what was asked for. Each directory along that path contributes its own files; the directories beside the path are excluded by the generated `!/bakery/*/` rule."
```

```quiz
id: cone-s-in-ls-files
question: "`git ls-files -t` marks a path with `S`. What does that mean?"
options:
  - id: a
    text: "The file was removed from the repository."
  - id: b
    text: "The file is in the index with its blob, carrying the skip-worktree bit: Git will not write it and will not complain that it is absent."
    correct: true
  - id: c
    text: "The file is staged for deletion in the next commit."
  - id: d
    text: "The file is ignored by `.gitignore`."
explanation: "Skip-worktree is a bit on the index entry. The entry is complete — path, mode and blob — so commits made from this index keep the file exactly as it was. Only the writing-out step is skipped."
```

```quiz
id: cone-history-reach
question: "In a sparse checkout, `docs` is not on disk. What does `git log --oneline -- docs` print?"
options:
  - id: a
    text: "Nothing, because the path does not exist in the working tree."
  - id: b
    text: "An error about an unknown path."
  - id: c
    text: "The commits that touched `docs`, exactly as in a full checkout."
    correct: true
  - id: d
    text: "The commits that touched `docs`, but only those made since the checkout became sparse."
explanation: "Sparsity is a property of the working tree. The object database and the history are untouched, so every command that reads commits — `log`, `show`, `diff`, `grep` with a commit — behaves as it always did."
```

```quiz
id: cone-stray-file
question: "Someone creates a file at a path that the sparse rules skip. What does `git status` report?"
options:
  - id: a
    text: "Nothing: the path is outside the cone, so Git ignores it."
  - id: b
    text: "An untracked file."
  - id: c
    text: "A modified file, because writing the path cleared its skip-worktree bit and the content differs from the index."
    correct: true
  - id: d
    text: "A conflict between the sparse rules and the working tree."
explanation: "The path is tracked; only its skip-worktree bit was keeping it off the disk, and writing the file clears that bit. `git sparse-checkout reapply` puts the bits back and the phantom modification goes away."
```
