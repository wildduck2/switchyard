---
id: combining-scale-controls
title: "Combining sparse, partial and shallow controls"
summary: "Three controls, three different things left out: paths off the disk, objects off the download, commits off the history. This lesson builds all four combinations of them against one repository, compares what `git log` and `git blame` say in each, and then takes the server away to find out which clones were telling the truth."
minutes: 85
objectives:
  - "Build a clone that is sparse, partial and shallow at once"
  - "Compare the object count of all four combinations"
  - "Add the sparse index on top of a combined clone"
  - "See that a partial clone blames correctly and a shallow one does not"
  - "Watch a partial clone fail when the server is unreachable"
  - "Use `git backfill --sparse` to make a combined clone work offline"
  - "Choose the combination that fits a job"
sources:
  - title: "git-clone(1), --sparse, --filter and --depth"
    url: https://git-scm.com/docs/git-clone#Documentation/git-clone.txt---sparse
  - title: "Get up to speed with partial clone and shallow clone"
    url: https://github.blog/open-source/git/get-up-to-speed-with-partial-clone-and-shallow-clone/
  - title: "partial-clone technical documentation"
    url: https://git-scm.com/docs/partial-clone
resources:
  - title: "git-sparse-checkout(1)"
    url: https://git-scm.com/docs/git-sparse-checkout
    kind: reference
    note: "The third control, from the first three lessons of this module."
  - title: "git-backfill(1)"
    url: https://git-scm.com/docs/git-backfill
    kind: reference
    note: "What turns a combined clone from network-dependent into usable on a train."
---

## Three controls, three different things

This module has built three ways to make a clone smaller, and they are not variations on one idea.

A **sparse checkout** leaves paths off the disk. Everything is still in the repository; the working tree is a window onto it.

A **partial clone** leaves objects out of the download and fetches them when something needs them. The history is complete; the contents arrive late.

A **shallow clone** leaves commits out of the history and does not go back for them. What is gone is gone, and commands answer from what is left without saying so.

They compose. This lesson builds all four combinations against one repository and then asks each of them the same questions.

```console runnable
$ cd ~/lab/sparse-and-partial/combo

$ ls
src
yard.git

$ git -C src log --oneline
45dcd5b book: the winter rota
c1ce6be book: the stock list and a second round
3768124 book: a round of corrections
dfe84f7 tools: sweeping and counting
d1069e1 docs: handbook, numbers and rota
03aa769 bakery: ovens, flour and buns
7be0fe8 yard: opening, locking and the hose
a0295f8 book: start the yard book

$ git -C src rev-list --objects --all | wc -l
50

$ YARD=file://$HOME/lab/sparse-and-partial/combo/yard.git
```

Fifty objects: eight commits, twenty-one trees and twenty-one blobs over thirteen paths.

## Four clones

```console runnable
$ git clone -q "$YARD" full

$ git clone -q --filter=blob:none --sparse "$YARD" narrow

$ git clone -q --depth=1 "$YARD" shallow

$ git clone -q --depth=1 --filter=blob:none --sparse "$YARD" all3

$ git -C full count-objects -v | grep "^in-pack:"
in-pack: 50

$ git -C narrow count-objects -v | grep "^in-pack:"
in-pack: 30

$ git -C shallow count-objects -v | grep "^in-pack:"
in-pack: 19

$ git -C all3 count-objects -v | grep "^in-pack:"
in-pack: 7
```

Fifty, thirty, nineteen, seven. Each control removes something the others do not.

`narrow` has every commit and every tree and no blobs it has not needed: thirty objects. `shallow` has one commit with all of its trees and blobs: nineteen. `all3` has one commit, the five trees that commit needs, and the single blob its one-file checkout wrote: seven.

The sizes are not worth reading at this scale — a pack has a fixed overhead that dwarfs thirteen small files — but the object counts are the shape of the thing, and on a real repository they are the download.

## What each one has on disk

```console runnable
$ ls full
README.md
bakery
docs
tools
yard

$ ls all3
README.md

$ git -C all3 log --oneline
45dcd5b book: the winter rota

$ git -C shallow log --oneline
45dcd5b book: the winter rota

$ git -C narrow log --oneline | wc -l
8

$ git -C all3 rev-list --objects --all --missing=print | grep -c "^?"
12
```

`full` has the whole working tree. `all3` has one file, because a clone made with `--sparse` starts with only the top-level files in the cone.

The logs are the interesting part. `all3` and `shallow` both show one commit: that is the shallow boundary, and it is the same whether or not the other two controls are on. `narrow` shows all eight, because a partial clone cuts objects and not history.

Twelve objects are missing from `all3` — the blobs of the twelve files it did not check out — and they are a lazy fetch away, while the seven commits below its boundary are not available at any price without a second fetch.

## Adding the sparse index

The fourth control is not a clone option at all: it is the index format, and it goes on afterwards.

```console runnable
$ git -C all3 sparse-checkout set bakery

$ ls all3
README.md
bakery

$ git -C all3 rev-list --objects --all --missing=print | grep -c "^?"
8

$ git -C all3 sparse-checkout reapply --sparse-index

$ git -C all3 config get index.sparse
true

$ git -C all3 ls-files --sparse
README.md
bakery/buns.md
bakery/flour.md
bakery/ovens.md
bakery/stock.csv
docs/
tools/
yard/
```

Widening the cone to `bakery` wrote four files and fetched their four blobs, leaving eight. `reapply --sparse-index` then collapsed the index: four real entries for the files in the cone, and three directory entries standing in for `docs`, `tools` and `yard`.

On this repository the saving is three index entries. On a monorepo of two million paths narrowed to four thousand, it is the difference between `git status` taking a second and taking a minute, and it is the reason the sparse index exists.

## Who tells the truth

Now the same question to three clones. `docs/handbook.md` has two lines, written in two different commits two days apart.

```console runnable
$ git -C narrow sparse-checkout set docs

$ git -C full blame -- docs/handbook.md
d1069e14 (Day Baker 2026-09-11 07:00:00 +0000 1) How the yard is run.
3768124a (Day Baker 2026-09-13 07:00:00 +0000 2) The gate code changes every spring.

$ git -C narrow blame -- docs/handbook.md
d1069e14 (Day Baker 2026-09-11 07:00:00 +0000 1) How the yard is run.
3768124a (Day Baker 2026-09-13 07:00:00 +0000 2) The gate code changes every spring.

$ git -C shallow blame -- docs/handbook.md
^45dcd5b (Day Baker 2026-09-15 07:00:00 +0000 1) How the yard is run.
^45dcd5b (Day Baker 2026-09-15 07:00:00 +0000 2) The gate code changes every spring.
```

`full` and `narrow` agree, exactly: the first line from the eleventh, the second from the thirteenth. The partial clone fetched what it needed to work it out and got the right answer.

`shallow` attributes both lines to `45dcd5b` on the fifteenth — a commit that wrote neither of them. The caret marks a boundary commit, which is the whole of the warning you get, and the date is wrong by four days for one line and two for the other.

```console runnable
$ git -C full log --oneline -- docs/handbook.md
3768124 book: a round of corrections
d1069e1 docs: handbook, numbers and rota

$ git -C narrow log --oneline -- docs/handbook.md
3768124 book: a round of corrections
d1069e1 docs: handbook, numbers and rota

$ git -C shallow log --oneline -- docs/handbook.md
45dcd5b book: the winter rota
```

The same story in the log. Two commits touched that file; the shallow clone reports one, the wrong one, and exits zero.

This is the trade in one screen. A partial clone is slow and correct. A shallow clone is fast and, for any question about the past, wrong.

## Taking the server away

Renaming the bare repository is the cheapest possible outage: nothing is listening at that path any more.

```console runnable
$ mv yard.git yard.git.away

$ git -C full log --oneline -- docs | head -2
45dcd5b book: the winter rota
c1ce6be book: the stock list and a second round

$ git -C shallow log --oneline
45dcd5b book: the winter rota

$ git -C narrow log -p -- docs/numbers.md
fatal: '/home/learner/lab/sparse-and-partial/combo/yard.git' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
fatal: could not fetch ed9546dd2ad1964ec426476336e91a2b0285d52a from promisor remote
```

`full` does not notice; everything it could ever need is local. `shallow` does not notice either, because it never fetches — it answers from its one commit, as wrongly as before but without complaint.

`narrow` stops dead. The message is in three parts: the transport could not reach the repository, so the fetch failed, so the object could not be had — **could not fetch ... from promisor remote**. Note what it did not do: it did not guess, it did not skip the file, it did not print a partial diff. A partial clone that cannot reach its promisor remote fails loudly, which is the behaviour you want from the honest option.

So the combined clone — small, correct, and useless on a train — has one more step to it.

## Making it work offline

```console runnable
$ mv yard.git.away yard.git

$ git -C narrow backfill --sparse

$ mv yard.git yard.git.away

$ git -C narrow log -p -- docs/numbers.md | head -14
commit c1ce6be7ab30852329a5a8c9d06aabc0d44bc9ab
Author: Day Baker <day@yard.example>
Date:   Mon Sep 14 07:00:00 2026 +0000

    book: the stock list and a second round

diff --git a/docs/numbers.md b/docs/numbers.md
index ed9546d..fe537fe 100644
--- a/docs/numbers.md
+++ b/docs/numbers.md
@@ -1 +1,2 @@
 Two hundred loaves a day.
+Three hundred on market day.


$ git -C narrow log -p -- bakery/flour.md
fatal: '/home/learner/lab/sparse-and-partial/combo/yard.git' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
fatal: could not fetch bfded9570db885ff5b795d068162a26c451a6b15 from promisor remote

$ mv yard.git.away yard.git
```

`git backfill --sparse` fetched the history of the paths in the cone, and that is all it takes: with the server gone, `git log -p` over `docs/numbers.md` prints the real diff from the real commit.

The second command is the boundary of what was bought. `bakery/flour.md` is outside the cone, its old versions were never fetched, and the same outage that no longer matters for `docs` still stops that command cold. The clone is offline-capable for the part of the tree this working copy is for, and no further.

That is the recipe worth keeping:

```
git clone --filter=blob:none --sparse <url>
git sparse-checkout set <the directories you work in>
git sparse-checkout reapply --sparse-index
git backfill --sparse
```

Four commands: a small download, a small working tree, a small index, and complete history for everything you can see. No shallow anywhere, because the questions it breaks are the ones you ask when something has gone wrong.

## Choosing

**Use a shallow clone** when the repository is going to be deleted in four minutes: a CI job that builds the tip, a container image, a one-off script. Prefer `--depth=1 --no-single-branch` if anything needs another ref, and never push from one to a server that does not already have the history.

**Use a partial clone** for a working copy on a good connection, where the saving is the first clone and the cost is a fetch now and then. `blob:limit` where a few large files are the problem; `blob:none` where there are simply too many.

**Add a sparse checkout** when the tree is too big to want on disk, and the sparse index when the index itself is the bottleneck.

**Combine all of them** for the first clone of something enormous that you are about to narrow anyway — and then undo the shallow part with `git fetch --unshallow` once you know you are staying.

```console runnable
$ ls
all3
full
narrow
shallow
src
yard.git

$ git -C narrow rev-list --objects --all --missing=print | grep -c "^?"
14

$ git -C all3 count-objects -v | grep "^in-pack:"
in-pack: 11

$ git -C full count-objects -v | grep "^in-pack:"
in-pack: 50
```

That closes the module. The next one takes the same scale problem from the other side: not how to clone a monorepo, but how to work in one once you have.

For the commands that made these clones small, see [[packs-and-performance]]; for keeping one in shape over months, see [[maintenance-and-integrity]]; for the working copies this module's clones feed, see [[monorepo-operations]].

## Practice

```task
id: combine-all-three
title: Clone with all three controls
goal: |
  Work in `~/lab/sparse-and-partial/three`. Clone `yard.git` over a `file://` URL into `mine`, with one commit of history, no file contents and only the top-level files checked out.

  Then widen the cone to `yard` and turn the sparse index on.
hints:
  - 'The three flags are `--depth=1`, `--filter=blob:none` and `--sparse`, and they combine on one command line.'
  - '`git sparse-checkout set yard` widens the cone and fetches what the working tree needs.'
  - 'The sparse index goes on with `git sparse-checkout reapply --sparse-index`.'
checks:
  - name: One commit of history
    run: "cd /home/learner/lab/sparse-and-partial/three/mine && git rev-list --count HEAD"
    expect: "1"
  - name: No file contents were downloaded
    run: "cd /home/learner/lab/sparse-and-partial/three/mine && git config --get remote.origin.partialclonefilter"
    expect: "blob:none"
  - name: The working tree is the top level and yard
    run: "ls /home/learner/lab/sparse-and-partial/three/mine"
    expect: |
      README.md
      yard
  - name: And the index is collapsed
    run: "cd /home/learner/lab/sparse-and-partial/three/mine && git config get index.sparse && git ls-files --sparse"
    expect: |
      true
      README.md
      bakery/
      docs/
      tools/
      yard/gate.md
      yard/hose.md
      yard/open.md
setup: |
  BACK_DIR=/home/learner/lab/sparse-and-partial/three
  @include shared/backfill-start.sh
solution: |
  cd ~/lab/sparse-and-partial/three
  git clone --depth=1 --filter=blob:none --sparse \
    "file:///home/learner/lab/sparse-and-partial/three/yard.git" mine
  cd mine
  git sparse-checkout set yard
  git sparse-checkout reapply --sparse-index
  git ls-files --sparse
```

```task
id: combine-who-is-lying
title: Ask two clones the same question
goal: |
  Work in `~/lab/sparse-and-partial/truth`, which holds two clones of the same repository: `deep`, made with `--filter=blob:none`, and `cut`, made with `--depth=1`.

  Ask each of them which commits touched `docs/handbook.md`, and write the two answers into `answers.txt` in the lab folder: the number of commits the partial clone reports on the first line, and the number the shallow clone reports on the second, each as a bare number.
hints:
  - '`git log --oneline -- <path>` lists the commits that touched a path.'
  - '`wc -l` counts them.'
  - 'Two commits really did touch that file; one of the clones does not know it.'
checks:
  - name: The partial clone sees both commits
    run: "sed -n 1p /home/learner/lab/sparse-and-partial/truth/answers.txt"
    expect: "2"
  - name: The shallow clone sees one
    run: "sed -n 2p /home/learner/lab/sparse-and-partial/truth/answers.txt"
    expect: "1"
  - name: Two lines and no more
    run: "wc -l < /home/learner/lab/sparse-and-partial/truth/answers.txt"
    expect: "2"
  - name: The numbers match the clones
    run: "cd /home/learner/lab/sparse-and-partial/truth && test \"$(git -C deep log --oneline -- docs/handbook.md | wc -l)$(git -C cut log --oneline -- docs/handbook.md | wc -l)\" = \"$(tr -d '\\n' < answers.txt)\" && echo 'both agree with their clone'"
    expect: "both agree with their clone"
setup: |
  BACK_DIR=/home/learner/lab/sparse-and-partial/truth
  @include shared/backfill-start.sh
  cd /home/learner/lab/sparse-and-partial/truth
  git clone -q --filter=blob:none \
    "file:///home/learner/lab/sparse-and-partial/truth/yard.git" deep
  git clone -q --depth=1 \
    "file:///home/learner/lab/sparse-and-partial/truth/yard.git" cut
solution: |
  cd ~/lab/sparse-and-partial/truth
  git -C deep log --oneline -- docs/handbook.md | wc -l > answers.txt
  git -C cut log --oneline -- docs/handbook.md | wc -l >> answers.txt
  cat answers.txt
```

```task
id: combine-work-offline
title: Make a narrow clone survive an outage
goal: |
  Work in `~/lab/sparse-and-partial/outage`, which holds `mine`: a clone made with `--filter=blob:none --sparse`, already narrowed to `bakery`.

  Make it able to answer history questions about `bakery` with the server unreachable. Prove it by moving `yard.git` aside to `yard.git.away`, running `git log -p -- bakery/ovens.md`, and keeping the output in `offline.txt` in the lab folder. Leave the server moved aside when you are done.
hints:
  - '`git backfill --sparse` fetches the history of the paths the cone covers, and nothing else.'
  - 'Do the fetching while the server is still there.'
  - '`mv yard.git yard.git.away` is the outage.'
checks:
  - name: The server really is away
    run: "test ! -e /home/learner/lab/sparse-and-partial/outage/yard.git && test -d /home/learner/lab/sparse-and-partial/outage/yard.git.away && echo 'unreachable'"
    expect: "unreachable"
  - name: The patch was produced offline, with the whole history in it
    run: "grep -c '^+The ' /home/learner/lab/sparse-and-partial/outage/offline.txt"
    expect: "2"
  - name: With no promisor failure in it
    run: "grep -c 'promisor' /home/learner/lab/sparse-and-partial/outage/offline.txt"
    expect: "0"
  - name: And it still works, with the server still away
    run: "cd /home/learner/lab/sparse-and-partial/outage && test ! -e yard.git && git -C mine log --oneline -p -- bakery/ovens.md | grep -c '^+The second oven'"
    expect: "1"
setup: |
  BACK_DIR=/home/learner/lab/sparse-and-partial/outage
  @include shared/backfill-start.sh
  cd /home/learner/lab/sparse-and-partial/outage
  git clone -q --filter=blob:none --sparse \
    "file:///home/learner/lab/sparse-and-partial/outage/yard.git" mine
  git -C mine sparse-checkout set bakery
solution: |
  cd ~/lab/sparse-and-partial/outage
  git -C mine backfill --sparse
  mv yard.git yard.git.away
  git -C mine log -p -- bakery/ovens.md > offline.txt
  cat offline.txt
```

```task
id: combine-read-the-shape
title: Say what a clone is
goal: |
  Work in `~/lab/sparse-and-partial/shape`, which holds a clone called `mystery` that somebody else made.

  Work out which of the controls are on and write `shape.txt` in the lab folder with exactly three lines, in this order and this wording:

  ```
  shallow: true
  filter: blob:none
  cone: bakery
  ```

  with each value replaced by what you actually find. The `cone` line should name the directories in the cone, separated by single spaces, or `none` if the checkout is not sparse.
hints:
  - '`git rev-parse --is-shallow-repository` answers the first in one word.'
  - '`git config --get remote.origin.partialclonefilter` answers the second; print `none` if it is not set.'
  - '`git sparse-checkout list` answers the third.'
checks:
  - name: It spotted the shallow boundary
    run: "sed -n 1p /home/learner/lab/sparse-and-partial/shape/shape.txt"
    expect: "shallow: true"
  - name: And the filter
    run: "sed -n 2p /home/learner/lab/sparse-and-partial/shape/shape.txt"
    expect: "filter: blob:none"
  - name: And the cone
    run: "sed -n 3p /home/learner/lab/sparse-and-partial/shape/shape.txt"
    expect: "cone: docs tools"
  - name: Three lines and no more
    run: "wc -l < /home/learner/lab/sparse-and-partial/shape/shape.txt"
    expect: "3"
setup: |
  BACK_DIR=/home/learner/lab/sparse-and-partial/shape
  @include shared/backfill-start.sh
  cd /home/learner/lab/sparse-and-partial/shape
  git clone -q --depth=1 --filter=blob:none --sparse \
    "file:///home/learner/lab/sparse-and-partial/shape/yard.git" mystery
  git -C mystery sparse-checkout set docs tools
solution: |
  cd ~/lab/sparse-and-partial/shape
  git -C mystery rev-parse --is-shallow-repository
  git -C mystery config --get remote.origin.partialclonefilter
  git -C mystery sparse-checkout list
  printf 'shallow: %s\n' "$(git -C mystery rev-parse --is-shallow-repository)" > shape.txt
  printf 'filter: %s\n' "$(git -C mystery config --get remote.origin.partialclonefilter)" >> shape.txt
  printf 'cone: %s\n' "$(git -C mystery sparse-checkout list | tr '\n' ' ' | sed 's/ $//')" >> shape.txt
  cat shape.txt
```

## Check yourself

```quiz
id: combine-object-counts
question: "Against the same repository, four clones report 50, 30, 19 and 7 objects. Which is the one made with `--depth=1`, with no other control?"
options:
  - id: a
    text: "30"
  - id: b
    text: "19"
    correct: true
  - id: c
    text: "7"
  - id: d
    text: "50"
explanation: |
  Fifty is the full clone. Thirty drops every blob the checkout did not need, which is the partial clone. Seven is all three controls together: one commit, the trees it needs, and one blob. Nineteen is one commit with everything that commit contains — every tree and every blob of the current state, and nothing older.
```

```quiz
id: combine-blame-truth
question: "`git blame` on a two-line file gives different answers in a partial clone and a shallow clone. Which is right, and why?"
options:
  - id: a
    text: "The shallow one, because it has the complete current file"
  - id: b
    text: "The partial one, because it has the complete history and fetches whatever content the walk needs"
    correct: true
  - id: c
    text: "Both, for different definitions of blame"
  - id: d
    text: "Neither; blame needs a full clone"
explanation: |
  Blame walks the history of a path and compares versions. A partial clone has every commit and every tree, so the walk is complete, and the contents it needs arrive by lazy fetch. A shallow clone has one commit and stops there, attributing every line to the boundary — marked with a caret, dated wrongly, and reported with a zero exit status.
```

```quiz
id: combine-offline-failure
question: "With the server unreachable, which clone prints `could not fetch ... from promisor remote`?"
options:
  - id: a
    text: "The shallow clone, when asked for a commit below its boundary"
  - id: b
    text: "The full clone, when asked for anything at all"
  - id: c
    text: "The partial clone, when a command needs an object it has not downloaded"
    correct: true
  - id: d
    text: "Any clone with a sparse checkout, when a path outside the cone is read"
explanation: |
  Only a partial clone has objects it expects to fetch later, so only a partial clone can discover at the worst moment that the remote is gone. It fails loudly rather than answering incompletely. A shallow clone never fetches, so it never fails — it just answers wrongly. A sparse checkout reads from objects that are already local.
```

```quiz
id: combine-the-recipe
question: "A team clones a huge monorepo with `--filter=blob:none --sparse`, narrows to their directories and adds the sparse index. What does `git backfill --sparse` add on top?"
options:
  - id: a
    text: "The files of the other directories, so the working tree is complete"
  - id: b
    text: "The history of the paths in the cone, so history commands inside it stop needing the network"
    correct: true
  - id: c
    text: "The commits below a shallow boundary"
  - id: d
    text: "Nothing, because the checkout already fetched what the cone needs"
explanation: |
  The checkout fetched the current version of each file in the cone, which is enough to edit and build. What it did not fetch is every older version, which is what `git log -p`, `git blame` and `git bisect` reach for — one lazy fetch at a time, over the network, in the middle of whatever you were doing. Backfilling the cone pays for all of it once, and leaves everything outside the cone on the server.
```
