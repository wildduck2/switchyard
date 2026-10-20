---
id: index-entries-and-stages
title: "Index entries and stages"
summary: "The index is a sorted list of entries, and every column in it means something: a mode that makes the executable bit part of the content, an object name, a stage number that is zero except during a merge, and a block of cached `stat` data that lets `git status` answer without hashing a single file. This lesson reads all of it with `git ls-files --stage --debug`, then separates the two flags people confuse — `--assume-unchanged`, a promise you make to Git, from skip-worktree, the instruction sparse checkout gives it."
minutes: 95
objectives:
  - "Read mode, object name, stage and path from `git ls-files --stage`"
  - "Recognise the modes 100644, 100755, 120000 and 040000 and what a symlink blob holds"
  - "Read the cached `stat` block with `git ls-files --debug` and explain what it is for"
  - "Watch `git status` refresh a stale stat entry without changing the object name"
  - "Read the letter codes of `git ls-files -v`: H, h, S, M, R and ?"
  - "Set and clear `--assume-unchanged` and see what it hides"
  - "Set and clear skip-worktree, and see `git add` refuse a skip-worktree path"
  - "Watch sparse checkout set skip-worktree, and read a directory entry in a sparse index"
  - "Read conflict stages 1, 2 and 3 with `git ls-files -u` and the `:<n>:<path>` syntax"
sources:
  - title: "git-ls-files(1)"
    url: https://git-scm.com/docs/git-ls-files
  - title: "git-update-index(1)"
    url: https://git-scm.com/docs/git-update-index
  - title: "Git index format"
    url: https://git-scm.com/docs/index-format
resources:
  - title: "gitrevisions(7)"
    url: https://git-scm.com/docs/gitrevisions
    kind: reference
    note: "Where the `:<n>:<path>` form that reads a conflict stage is defined."
  - title: "git-sparse-checkout(1)"
    url: https://git-scm.com/docs/git-sparse-checkout
    kind: reference
    note: "The command that sets skip-worktree in bulk."
---

## A list, with columns

The index is not a diff and not a staging *area* in any spatial sense. It is a single file, `.git/index`, holding a sorted list of entries — one per path Git is tracking — and each entry carries a mode, an object name, a stage number, the path, and a block of cached `stat` data about the file on disk.

Everything `git add`, `git status`, `git commit` and `git checkout` do is reading and rewriting that list. This lesson reads it directly.

```console runnable
$ ls -l
total 16
drwxr-xr-x 2 learner learner 4096 Oct 20 17:09 bakery
-rw-r--r-- 1 learner learner   24 Oct 20 17:09 hours.md
drwxr-xr-x 2 learner learner 4096 Oct 20 17:09 mill
-rwxr-xr-x 1 learner learner   34 Oct 20 17:09 open.sh
lrwxrwxrwx 1 learner learner    8 Oct 20 17:09 today -> hours.md

$ git status --short
```

Six tracked paths, including an executable and a symlink, and a clean status.

```console runnable
$ git ls-files
bakery/bread.md
bakery/cakes.md
hours.md
mill/wheels.md
open.sh
today

$ git ls-files --stage
100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 0	bakery/bread.md
100644 5b1b07f13e2bb7415e817f71692cb426264fee55 0	bakery/cakes.md
100644 a73183460a2c58182234890e77c181ef946c474f 0	hours.md
100644 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c 0	mill/wheels.md
100755 cbded7bc679120278accacba46ddc8749f3b4350 0	open.sh
120000 7ec9b2233f8f7e9b5a970dc10ebe6108b5e6e785 0	today
```

`git ls-files` alone prints paths. `--stage` prints the whole entry: **mode, object name, stage number, path** — and the stage number is zero on every line, which is what "no merge in progress" looks like.

## The modes

Four modes appear in a Git index, and the list is deliberately short:

- `100644` — an ordinary file.
- `100755` — an executable file.
- `120000` — a symbolic link.
- `040000` — a directory, which appears only in a sparse index, later in this lesson.

A fifth, `160000`, is a gitlink: a submodule's recorded commit, which [[submodules-and-vendoring]] covers. There is no mode for a group-writable file or a setuid bit; Git records exactly one bit of permission, the executable one, and nothing else.

```console runnable
$ git cat-file -s 7ec9b2233f8f7e9b5a970dc10ebe6108b5e6e785
8

$ git cat-file -p 7ec9b2233f8f7e9b5a970dc10ebe6108b5e6e785 | od -c
0000000   h   o   u   r   s   .   m   d
0000010

$ chmod -x open.sh

$ git status --short
 M open.sh

$ git ls-files --stage open.sh
100755 cbded7bc679120278accacba46ddc8749f3b4350 0	open.sh

$ chmod +x open.sh

$ git status --short
```

Two things worth separating there.

A symlink's blob holds the target path as its contents. `git cat-file -s` says eight bytes, and the `od -c` dump shows exactly those eight characters and no ninth: no trailing newline, which is why the dump's final offset is octal 10. Git does not store a link as a special kind of entry with a target field; it stores an ordinary blob and marks the mode `120000`. [[attributes-and-portability]] is where that matters, because a platform without symlinks has to do something else with those eight bytes.

And the executable bit is content. `chmod -x open.sh` changed no bytes in the file, but `git status` reported a modification, because the index entry says `100755` and the file on disk no longer is. Restoring the bit made the modification disappear.

## The cached stat block

```console runnable
$ git ls-files --stage --debug hours.md
100644 a73183460a2c58182234890e77c181ef946c474f 0	hours.md
  ctime: 1792516185:880566003
  mtime: 1792516185:880566003
  dev: 91	ino: 357387
  uid: 1000	gid: 1000
  size: 24	flags: 0
```

That is the part of an index entry no one usually sees. `ctime`, `mtime`, `dev`, `ino`, `uid`, `gid` and `size` are what the file looked like to `lstat` when Git last recorded it, and `flags` is the entry's flag word.

They exist for one reason: so that `git status` does not have to read and hash every file in the repository. If a file's current `stat` data matches the cached block, Git concludes the content is unchanged without opening the file. In a repository of any size that is the difference between a status that answers instantly and one that reads every byte you have.

```console runnable
$ touch hours.md

$ git ls-files --stage --debug hours.md
100644 a73183460a2c58182234890e77c181ef946c474f 0	hours.md
  ctime: 1792516185:880566003
  mtime: 1792516185:880566003
  dev: 91	ino: 357387
  uid: 1000	gid: 1000
  size: 24	flags: 0

$ git status --short

$ git ls-files --stage --debug hours.md
100644 a73183460a2c58182234890e77c181ef946c474f 0	hours.md
  ctime: 1792516187:914566004
  mtime: 1792516187:914566004
  dev: 91	ino: 357387
  uid: 1000	gid: 1000
  size: 24	flags: 0
```

Watch what happened. `touch` changed the file's modification time without changing a byte of its contents. Immediately afterwards the index still held the old `mtime` — nothing updates an index entry just because a file changed. Then `git status` ran, found the cached `stat` no longer matching, read the file, hashed it, got the same object name as before, and wrote the fresh `mtime` back into the index.

So the object name never moved, `git status` printed nothing, and the index quietly got a new stat block. That is also why a `git status` immediately after a large checkout is slow and the next one is fast: the first one is repairing the stat cache.

## The letter codes

```console runnable
$ git ls-files -v
H bakery/bread.md
H bakery/cakes.md
H hours.md
H mill/wheels.md
H open.sh
H today

$ rm hours.md

$ git ls-files -v --deleted
R hours.md

$ git checkout -- hours.md

$ printf "Deliveries on Monday.\n" > notes.md

$ git ls-files -v --others --exclude-standard
? notes.md

$ rm notes.md
```

`-v` puts a letter in front of each path. The four in that block cover nearly every case you will see:

- `H` — cached: an ordinary entry.
- `R` — removed: the entry is in the index, the file is gone from the working tree.
- `?` — other: not in the index at all, shown only because `--others` asked for untracked paths.
- `h` — the lowercase of `H`, which is the next section's subject.

Lowercase means assume-unchanged. `M` means unmerged, and it appears at the end of this lesson. [[inspecting-history]] is where the porcelain equivalents of all this live; `ls-files -v` is the version a script can rely on.

## A promise you make to Git

```console runnable
$ git update-index --assume-unchanged hours.md

$ git ls-files -v hours.md
h hours.md

$ printf "The yard opens at five, except Sundays.\n" > hours.md

$ git status --short

$ git diff --stat

$ git update-index --no-assume-unchanged hours.md

$ git status --short
 M hours.md

$ git checkout -- hours.md
```

`git update-index --assume-unchanged` sets a bit in the index entry, and the letter goes lowercase. From then on Git takes the entry's word for it: the file was edited on disk, `git status` printed nothing, `git diff --stat` printed nothing. Clearing the bit made the modification appear at once — it had been there the whole time, unlooked-at.

The bit is a promise in one direction only: you are telling Git *this file will not change, so do not bother checking it*. It is not a way to ignore a tracked file. Git is free to clear the bit whenever an operation rewrites the entry, and a merge, a checkout or a pull that touches the path will do exactly that — at which point the change you were hiding is suddenly real, usually at the least convenient moment. Its honest use is performance on a filesystem where stat-ing a huge tree is slow, and even then [[sparse-and-partial]] and [[packs-and-performance]] offer better tools.

## An instruction you give Git

```console runnable
$ git update-index --skip-worktree mill/wheels.md

$ git ls-files -v mill/wheels.md
S mill/wheels.md

$ printf "The mill is closed.\n" > mill/wheels.md

$ git status --short

$ git add mill/wheels.md
The following paths and/or pathspecs matched paths that exist
outside of your sparse-checkout definition, so will not be
updated in the index:
mill/wheels.md
hint: If you intend to update such entries, try one of the following:
hint: * Use the --sparse option.
hint: * Disable or modify the sparsity rules.
hint: Disable this message with "git config set advice.updateSparsePath false"

$ git update-index --no-skip-worktree mill/wheels.md

$ git status --short
 M mill/wheels.md

$ git checkout -- mill/wheels.md
```

Skip-worktree reads the same way in `ls-files -v` — a letter, `S` — and hides a modification just as thoroughly. The difference is in the other direction: it tells Git *the working-tree copy of this path is not under your control; do not write it, and do not trust it*.

The proof is in the `git add`. Asking Git to stage a skip-worktree path does not quietly work: it printed `The following paths and/or pathspecs matched paths that exist outside of your sparse-checkout definition, so will not be updated in the index`, suggested `--sparse` if that is really what you meant, and exited 1. Nothing was staged. Clearing the bit with `--no-skip-worktree` brought the modification back into view, exactly as clearing assume-unchanged did.

The message mentions sparse checkout because skip-worktree is sparse checkout's mechanism.

## Where skip-worktree comes from

```console runnable
$ git sparse-checkout set bakery

$ ls
bakery
hours.md
open.sh
today

$ git ls-files -v
H bakery/bread.md
H bakery/cakes.md
H hours.md
S mill/wheels.md
H open.sh
H today

$ git sparse-checkout list
bakery
```

`git sparse-checkout set bakery` removed `mill/` from the working tree — the directory is simply not there in `ls` — and the way it did so was to set skip-worktree on `mill/wheels.md`. The index still has the entry, with its mode and its object name; `git sparse-checkout list` reports the cone that decides which paths are in.

```console runnable
$ git sparse-checkout init --cone --sparse-index

$ git ls-files --sparse --stage
100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 0	bakery/bread.md
100644 5b1b07f13e2bb7415e817f71692cb426264fee55 0	bakery/cakes.md
100644 a73183460a2c58182234890e77c181ef946c474f 0	hours.md
040000 4ba89f889b0640774075efcd10eb669b15fde65b 0	mill/
100755 cbded7bc679120278accacba46ddc8749f3b4350 0	open.sh
120000 7ec9b2233f8f7e9b5a970dc10ebe6108b5e6e785 0	today

$ git sparse-checkout disable

$ ls
bakery
hours.md
mill
open.sh
today
```

With `--sparse-index`, the index itself gets smaller: instead of one entry per excluded file, a single entry `040000 4ba89f88… 0 mill/` stands in for the whole excluded directory, holding the tree's object name. That is the fourth mode from the list at the top of this lesson, and `git ls-files --sparse` is what prints it; an ordinary full listing expands the sparse index back out, which Git warns is slow. [[sparse-and-partial]] is where this becomes a working practice rather than a curiosity.

`git sparse-checkout disable` put the directory back on disk and cleared every skip-worktree bit.

## Stages

Stage zero means "agreed". During a conflicted merge, Git keeps three entries for the contested path instead of one, and their stage numbers are the conflict:

- stage 1 — the merge base, the version both sides started from.
- stage 2 — ours, the version on the branch being merged into.
- stage 3 — theirs, the version being merged in.

The lab's second repository is sitting in exactly that state.

```console runnable
$ git status --short
UU hours.md

$ git ls-files --stage
100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 0	bakery/bread.md
100644 5b1b07f13e2bb7415e817f71692cb426264fee55 0	bakery/cakes.md
100644 a73183460a2c58182234890e77c181ef946c474f 1	hours.md
100644 2ca09041968a01c6381eebc4a03dbbc1523948c2 2	hours.md
100644 13934e9bdbe9daf1d396330f8b3d094e0d5d8958 3	hours.md
100644 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c 0	mill/wheels.md
100755 cbded7bc679120278accacba46ddc8749f3b4350 0	open.sh
120000 7ec9b2233f8f7e9b5a970dc10ebe6108b5e6e785 0	today

$ git ls-files -u
100644 a73183460a2c58182234890e77c181ef946c474f 1	hours.md
100644 2ca09041968a01c6381eebc4a03dbbc1523948c2 2	hours.md
100644 13934e9bdbe9daf1d396330f8b3d094e0d5d8958 3	hours.md

$ git ls-files -v hours.md
M hours.md
M hours.md
M hours.md

$ git cat-file -p :1:hours.md
The yard opens at five.

$ git cat-file -p :2:hours.md
The yard opens at six in winter.

$ git cat-file -p :3:hours.md
The yard opens at four in summer.
```

`UU` in the porcelain status, three entries for `hours.md` in the index, and `git ls-files -u` showing only the unmerged ones — which is how a script finds the conflicts without parsing anything human-readable. `git ls-files -v` marks all three `M`.

The `:<n>:<path>` syntax reads a stage directly: `:1:hours.md` is the base text, `:2:` is ours, `:3:` is theirs. No temporary files, no merge tool, no working-tree copy involved — the three versions are in the index, and that is what every conflict-resolution command in [[merge-engine]] is working with.

```console runnable
$ git checkout --ours hours.md
Updated 1 path from the index

$ git add hours.md

$ git ls-files --stage hours.md
100644 2ca09041968a01c6381eebc4a03dbbc1523948c2 0	hours.md

$ git ls-files -v hours.md
H hours.md

$ git status --short
```

Resolving is nothing more than replacing three entries with one at stage zero. `git checkout --ours hours.md` wrote stage 2 into the working tree, `git add` put it in the index at stage zero, the three unmerged entries vanished, and `ls-files -v` is back to `H`. Status is silent here because stage 2 was already what `HEAD` contained — resolving to theirs instead would have left a staged modification to commit.

```console runnable
$ git ls-files --stage | wc -l
6
```

Six entries again, and nothing about the merge left in the index.

## Practice

```task
id: index-read-the-entries
title: Read the entries
goal: |
  Work in `~/lab/index-and-tree-plumbing/entries/book`.

  Write three lines into `~/lab/index-and-tree-plumbing/entries/report.txt`: the index mode of `open.sh`, the index mode of `today`, and the object name recorded for `today`.
hints:
  - '`git ls-files --stage` prints mode, object name, stage and path.'
  - 'A pathspec narrows it to one entry.'
  - '`awk "{print \$1}"` and `awk "{print \$2}"` pick the columns.'
checks:
  - name: The two modes and the object name
    run: "cd /home/learner/lab/index-and-tree-plumbing/entries && cat report.txt"
    expect: |
      100755
      120000
      7ec9b2233f8f7e9b5a970dc10ebe6108b5e6e785
  - name: Three lines, no more
    run: "cd /home/learner/lab/index-and-tree-plumbing/entries && wc -l < report.txt"
    expect: "3"
  - name: That object is the link's target
    run: "cd /home/learner/lab/index-and-tree-plumbing/entries/book && git cat-file -p $(sed -n 3p ../report.txt)"
    expect: "hours.md"
  - name: And the index still says what the report says
    run: "cd /home/learner/lab/index-and-tree-plumbing/entries/book && test -s ../report.txt && git ls-files --stage today | awk '{print $1, $2, $3}'"
    expect: "120000 7ec9b2233f8f7e9b5a970dc10ebe6108b5e6e785 0"
setup: |
  INDEX_DIR=/home/learner/lab/index-and-tree-plumbing/entries
  @include shared/index-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/entries/book
  git ls-files --stage open.sh today
  git ls-files --stage open.sh | awk '{print $1}' > ../report.txt
  git ls-files --stage today | awk '{print $1}' >> ../report.txt
  git ls-files --stage today | awk '{print $2}' >> ../report.txt
  cat ../report.txt
```

```task
id: index-hide-a-change
title: Hide a change with assume-unchanged
goal: |
  Work in `~/lab/index-and-tree-plumbing/assume/book`.

  Set the assume-unchanged bit on `bakery/cakes.md`, then replace its contents with the single line `Cakes on Friday and Saturday.` — and leave both in place, so that `git status` reports nothing at all.

  Write the letter that `git ls-files -v` now prints for that path, and nothing else, into `~/lab/index-and-tree-plumbing/assume/letter.txt`.
hints:
  - '`git update-index --assume-unchanged <path>` sets the bit.'
  - 'Lowercase letters in `git ls-files -v` mean assume-unchanged.'
  - '`awk "{print \$1}"` keeps the letter and drops the path.'
checks:
  - name: The letter
    run: "cd /home/learner/lab/index-and-tree-plumbing/assume && cat letter.txt"
    expect: "h"
  - name: The bit is really set
    run: "cd /home/learner/lab/index-and-tree-plumbing/assume/book && git ls-files -v bakery/cakes.md"
    expect: "h bakery/cakes.md"
  - name: The file on disk was changed
    run: "cd /home/learner/lab/index-and-tree-plumbing/assume/book && cat bakery/cakes.md"
    expect: "Cakes on Friday and Saturday."
  - name: And status says nothing about it
    run: "cd /home/learner/lab/index-and-tree-plumbing/assume/book && test -s ../letter.txt && git status --short | wc -l"
    expect: "0"
setup: |
  INDEX_DIR=/home/learner/lab/index-and-tree-plumbing/assume
  @include shared/index-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/assume/book
  git update-index --assume-unchanged bakery/cakes.md
  printf "Cakes on Friday and Saturday.\n" > bakery/cakes.md
  git status --short
  git ls-files -v bakery/cakes.md
  git ls-files -v bakery/cakes.md | awk '{print $1}' > ../letter.txt
  cat ../letter.txt
```

```task
id: index-read-the-stages
title: Read the three stages
goal: |
  Work in `~/lab/index-and-tree-plumbing/stages/book`, which is sitting in a conflicted merge.

  Write the three object names of the unmerged path, in stage order, into `~/lab/index-and-tree-plumbing/stages/stages.txt`, and the text of the merge base's version into `~/lab/index-and-tree-plumbing/stages/base.txt`.
hints:
  - '`git ls-files -u` prints only the unmerged entries, in stage order.'
  - 'The second column is the object name.'
  - 'The base version is stage 1, and `:1:<path>` names it.'
checks:
  - name: The three object names in stage order
    run: "cd /home/learner/lab/index-and-tree-plumbing/stages && cat stages.txt"
    expect: |
      a73183460a2c58182234890e77c181ef946c474f
      2ca09041968a01c6381eebc4a03dbbc1523948c2
      13934e9bdbe9daf1d396330f8b3d094e0d5d8958
  - name: The base text
    run: "cd /home/learner/lab/index-and-tree-plumbing/stages && cat base.txt"
    expect: "The yard opens at five."
  - name: The merge is still unresolved
    run: "cd /home/learner/lab/index-and-tree-plumbing/stages/book && test -s ../stages.txt && git ls-files -u | wc -l"
    expect: "3"
  - name: And the middle name is ours
    run: "cd /home/learner/lab/index-and-tree-plumbing/stages/book && git cat-file -p $(sed -n 2p ../stages.txt)"
    expect: "The yard opens at six in winter."
setup: |
  INDEX_DIR=/home/learner/lab/index-and-tree-plumbing/stages
  INDEX_STAGE=conflict
  @include shared/index-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/stages/book
  git ls-files -u
  git ls-files -u | awk '{print $2}' > ../stages.txt
  git cat-file -p :1:hours.md > ../base.txt
  cat ../stages.txt ../base.txt
```

```task
id: index-collapse-the-stages
title: Collapse the stages to one entry
goal: |
  Work in `~/lab/index-and-tree-plumbing/collapse/book`, which is sitting in a conflicted merge.

  Resolve `hours.md` by taking the incoming version — the one being merged in — and leave the index holding a single stage-zero entry for that path. Do not commit the merge.
hints:
  - 'The incoming version is stage 3, which `git checkout --theirs` writes out.'
  - '`git add` is what replaces the three entries with one.'
  - '`git ls-files -u` should print nothing when you are done.'
checks:
  - name: One entry, stage zero, the incoming object
    run: "cd /home/learner/lab/index-and-tree-plumbing/collapse/book && git ls-files --stage hours.md | awk '{print $1, $2, $3}'"
    expect: "100644 13934e9bdbe9daf1d396330f8b3d094e0d5d8958 0"
  - name: Nothing is unmerged any more
    run: "cd /home/learner/lab/index-and-tree-plumbing/collapse/book && git ls-files -u | wc -l"
    expect: "0"
  - name: The working tree holds the incoming text
    run: "cd /home/learner/lab/index-and-tree-plumbing/collapse/book && cat hours.md"
    expect: "The yard opens at four in summer."
  - name: And the merge is staged, not committed
    run: "cd /home/learner/lab/index-and-tree-plumbing/collapse/book && git status --short && git rev-list --count HEAD"
    expect: |
      M  hours.md
      2
setup: |
  INDEX_DIR=/home/learner/lab/index-and-tree-plumbing/collapse
  INDEX_STAGE=conflict
  @include shared/index-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/collapse/book
  git checkout --theirs hours.md
  git add hours.md
  git ls-files --stage hours.md
  git ls-files -u
  git status --short
```

## Check yourself

```quiz
id: index-mode-meaning
question: "`git status` reports `hours.md` as modified, but `git diff` shows no changed lines. What is the most likely explanation?"
options:
  - id: a
    text: "The file's executable bit changed — the mode is part of the index entry, so Git calls that a modification"
    correct: true
  - id: b
    text: "The index is corrupt and needs `git read-tree HEAD`"
  - id: c
    text: "The file's mtime changed, which Git reports as a modification"
  - id: d
    text: "`git diff` ignores files whose size is unchanged"
explanation: |
  Git records exactly one permission bit, and a change from `100644` to `100755` or back is a change to the entry even though no byte of content moved. A changed `mtime` alone is not a modification: Git re-hashes the file, finds the same object name, and updates the cached stat block instead of reporting anything.
```

```quiz
id: index-stat-cache
question: "Why does an index entry cache `ctime`, `mtime`, `dev`, `ino`, `uid`, `gid` and `size`?"
options:
  - id: a
    text: "So `git status` can decide a file is unchanged from its `stat` data alone, without reading and hashing it"
    correct: true
  - id: b
    text: "So Git can restore the original ownership and timestamps on checkout"
  - id: c
    text: "Because a commit records the timestamps of every file it contains"
  - id: d
    text: "To detect whether another process is editing the file"
explanation: |
  The cached block is a shortcut, nothing more. A commit stores no timestamps or ownership for files, and a checkout restores none — the only thing the cache does is let a status answer about thousands of files by comparing stat data, reading only the handful whose stat no longer matches.
```

```quiz
id: index-assume-vs-skip
question: "You want a tracked configuration file to stay edited locally without `git status` nagging. What do assume-unchanged and skip-worktree actually promise?"
options:
  - id: a
    text: "Neither promises your edit is safe: assume-unchanged tells Git not to bother checking, skip-worktree tells Git not to touch the file, and both can be dropped by operations that rewrite the entry"
    correct: true
  - id: b
    text: "Assume-unchanged is the supported way to ignore changes to a tracked file"
  - id: c
    text: "Skip-worktree makes the file behave as if it were in `.gitignore`"
  - id: d
    text: "Both make Git commit the original version regardless of what is on disk"
explanation: |
  Neither bit is an ignore mechanism, and both are advisory in practice: a merge, a pull or a checkout that rewrites the entry can clear them, and then the hidden change is suddenly staged reality. The robust answer is to stop tracking the file and track a template beside it, which is a repository-design decision rather than an index trick.
```

```quiz
id: index-stages
question: "During a conflicted merge, `git ls-files -u` prints three entries for one path. What are they?"
options:
  - id: a
    text: "Stage 1 the merge base, stage 2 ours, stage 3 theirs — readable individually as `:1:<path>`, `:2:<path>` and `:3:<path>`"
    correct: true
  - id: b
    text: "Three attempts at an automatic merge, best first"
  - id: c
    text: "The file before, during and after conflict markers were written"
  - id: d
    text: "One entry per branch involved, in the order the merge named them"
explanation: |
  A conflicted path has no agreed content, so Git keeps all three inputs in the index under stage numbers instead of one entry at stage zero. Resolution means putting a single stage-zero entry in their place, which is all `git add` does to a conflicted file — and until that happens, `git commit` refuses.
```
