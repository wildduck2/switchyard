---
id: monorepo-scaling-lab
title: "A measured scaling plan"
summary: "Every setting in this module is sold with a promise. This lab makes one repository and measures what each promise is actually worth on it: packing a loose object store, cloning fully and partially, narrowing the checkout, turning on the sparse index, writing a commit-graph. Two of the five change the numbers by a factor of thirteen, one of them does nothing at all on a repository this size, and the point of the lesson is knowing which is which before you recommend anything."
minutes: 95
objectives:
  - "Read `git count-objects -vH` and `git repo structure` as a before-and-after measurement"
  - "Measure what packing a loose object store is worth"
  - "Compare a full clone with a `--filter=blob:none` clone, by objects and by bytes"
  - "Explain why a partial clone of a checked-out repository can be no smaller on disk"
  - "Combine `--filter` with `--sparse` and measure the checkout that results"
  - "Measure the index with and without `index.sparse`"
  - "Compare `git status` Trace2 counters between a full and a narrow checkout"
  - "Say honestly when a change is below the measurement floor of the fixture"
sources:
  - title: "git-count-objects(1)"
    url: https://git-scm.com/docs/git-count-objects
  - title: "git-repo(1), the structure subcommand"
    url: https://git-scm.com/docs/git-repo
  - title: "git-clone(1), --filter and --sparse"
    url: https://git-scm.com/docs/git-clone
resources:
  - title: "git-sparse-checkout(1), the sparse index"
    url: https://git-scm.com/docs/git-sparse-checkout#_sparse_index
    kind: reference
    note: "What `index.sparse` changes and which commands understand it."
  - title: "git-commit-graph(1)"
    url: https://git-scm.com/docs/git-commit-graph
    kind: reference
    note: "The file written in the last section, and what it is for."
---

## Measure, change, measure

Everything in this module is a trade. Sparse checkout trades completeness for a smaller working tree; partial clone trades offline work for a smaller transfer; the commit-graph trades a file and a maintenance job for faster history walks. Whether any of them is worth doing on *your* repository is a question about numbers, and the numbers are not hard to get.

This is a lab. One repository, five changes, and the same measurements before and after each one. The lab folder holds a bare repository and nothing else.

```console runnable
$ ls
yard.git

$ git -C yard.git log --oneline | wc -l
120

$ git -C yard.git repo info --all
layout.bare=true
layout.shallow=false
object.format=sha1
references.format=files

$ git -C yard.git count-objects -vH
count: 545
size: 2.13 MiB
in-pack: 0
packs: 0
size-pack: 0 bytes
prune-packable: 0
garbage: 0
size-garbage: 0 bytes

$ du -sh yard.git
3.2M	yard.git
```

A hundred and twenty commits, and five hundred and forty-five objects, every one of them loose: this is what a bare repository looks like when nothing has ever packed it. The two numbers to keep are **545 loose objects** and **3.2M on disk**.

`git repo info --all` is the small, stable summary — the reference backend, the hash algorithm, whether the repository is bare or shallow. Those four answers are worth reading first, because every later number depends on them.

## What is in there

`git count-objects` counts. `git repo structure` explains.

```console runnable
$ git -C yard.git repo structure
| Repository structure | Value      |
| -------------------- | ---------- |
| * References         |            |
|   * Count            |      1     |
|     * Branches       |      1     |
|     * Tags           |      0     |
|     * Remotes        |      0     |
|     * Others         |      0     |
|                      |            |
| * Reachable objects  |            |
|   * Count            |    545     |
|     * Commits        |    120     |
|     * Trees          |    245     |
|     * Blobs          |    180     |
|     * Tags           |      0     |
|   * Inflated size    |   2.29 MiB |
|     * Commits        |  28.55 KiB |
|     * Trees          |  74.44 KiB |
|     * Blobs          |   2.19 MiB |
|     * Tags           |      0 B   |
|   * Disk size        | 189.81 KiB |
|     * Commits        |  20.87 KiB |
|     * Trees          |  63.02 KiB |
|     * Blobs          | 105.93 KiB |
|     * Tags           |      0 B   |
```

This is the survey worth starting any scaling conversation with. Five hundred and forty-five objects: a hundred and twenty commits, two hundred and forty-five trees, a hundred and eighty blobs. Inflated, they are 2.29 MiB, nearly all of it blobs. On disk, they are 189.81 KiB, because every loose object is zlib-compressed.

The gap between *inflated size* and *disk size* is the compression; the gap between disk size and `du` — 189.81 KiB against 3.2M — is the filesystem, which gives every one of those 545 small files a block of its own.

## Packing

```console runnable
$ git -C yard.git maintenance run --task=gc

$ git -C yard.git count-objects -vH
count: 0
size: 0 bytes
in-pack: 545
packs: 1
size-pack: 85.65 KiB
prune-packable: 0
garbage: 0
size-garbage: 0 bytes

$ du -sh yard.git
244K	yard.git

$ git -C yard.git repo structure | tail -7
|     * Blobs          |  2.19 MiB |
|     * Tags           |     0 B   |
|   * Disk size        | 69.67 KiB |
|     * Commits        | 19.90 KiB |
|     * Trees          | 13.29 KiB |
|     * Blobs          | 36.48 KiB |
|     * Tags           |     0 B   |

$ ls yard.git/objects/pack
pack-38508e3d4389c67b68b9638aae302193fdd73797.bitmap
pack-38508e3d4389c67b68b9638aae302193fdd73797.idx
pack-38508e3d4389c67b68b9638aae302193fdd73797.pack
pack-38508e3d4389c67b68b9638aae302193fdd73797.rev
```

`git maintenance run --task=gc` printed nothing and changed everything: 545 loose objects became one pack of 85.69 KiB, and the directory went from 3.2M to 244K. That is the thirteen-fold result, and it came from the cheapest change in this lesson.

`repo structure` agrees in its own units: disk size 189.81 KiB before, 69.71 KiB after. The difference between the two views is that `du` counts what the filesystem allocates and `repo structure` counts what the objects occupy; both matter, and the first is the one your disk monitor is looking at.

Four files appeared in `objects/pack`: the pack, its index, a reverse index and a bitmap. [[packs-and-performance]] is where those earn their keep; here the lesson is simply that a repository nobody maintains is mostly air.

## A full clone

```console runnable
$ git clone file:///home/learner/lab/monorepo-operations/scale/yard.git full
Cloning into 'full'...

$ cd full && git count-objects -vH
count: 0
size: 0 bytes
in-pack: 545
packs: 1
size-pack: 85.65 KiB
prune-packable: 0
garbage: 0
size-garbage: 0 bytes

$ du -sh .git
268K	.git

$ git ls-files | wc -l
61

$ wc -c < .git/index
5284

$ du -sh ../full
1.3M	../full
```

Everything transferred as one pack, 85.69 KiB, because the server had already packed it. The clone's `.git` is 268K, the index is 5284 bytes for 61 files, and the whole directory is 1.3M — the working tree being, as usual, bigger than the history that produced it.

Note the URL. `file://` is deliberate: a clone from a plain path is a local clone, which hardlinks object files and skips the transfer machinery entirely. That is faster, and it also means no pack is negotiated, no filter is honoured and nothing is measurable. Anything you want to learn about transfer has to go over a real transport, and `file://` is the cheapest one.

## A partial clone

```console runnable
$ cd .. && git clone --filter=blob:none file:///home/learner/lab/monorepo-operations/scale/yard.git thin
Cloning into 'thin'...

$ cd thin && git count-objects -vH
count: 0
size: 0 bytes
in-pack: 426
packs: 2
size-pack: 81.29 KiB
prune-packable: 0
garbage: 0
size-garbage: 0 bytes

$ du -sh .git
276K	.git

$ git config get remote.origin.promisor
true

$ git config get remote.origin.partialclonefilter
blob:none

$ git rev-list --objects --all --missing=print | grep -c "^?"
119
```

`--filter=blob:none` asks the server to send commits and trees but no file contents, fetching blobs on demand afterwards. The settings it leaves behind are the ones that make that work: `remote.origin.promisor` marks the remote as a place where missing objects can be found, and `remote.origin.partialclonefilter` records the filter so later fetches use it too.

A hundred and nineteen objects are missing from this clone — exactly the historical blob versions, which nothing has asked for yet.

## The result nobody expects

```console runnable
$ cd .. && du -sh full/.git thin/.git
268K	full/.git
276K	thin/.git

$ git -C thin ls-files | wc -l
61

$ ls thin | head -4
README.md
bakery
mill
office
```

The partial clone is *bigger* on disk than the full one, and has the same 61 files checked out.

Both halves of that are worth understanding. The checkout is complete because `git clone` checks out a branch, and checking out a branch needs every blob in it — so the clone immediately fetched the sixty it had just declined, in a second pack. And a second pack costs a little more than one pack of the same objects: separate indexes, and no cross-pack delta compression.

What the filter did save is real but invisible here: the transfer carried 365 objects instead of 545. On a repository whose history is mostly superseded versions of large files, that is the difference between a two-minute clone and a twenty-minute one. On this repository, where the current checkout is most of the content, it saves nothing at all.

The lesson is not that partial clone is useless. It is that *partial clone alone* only helps when the history is much larger than the checkout — and that the way to find out is to measure, not to assume. Which leads to the combination that does work.

## Narrowing the checkout as well

```console runnable
$ git clone --filter=blob:none --sparse file:///home/learner/lab/monorepo-operations/scale/yard.git narrow
Cloning into 'narrow'...

$ cd narrow && ls
README.md

$ git count-objects -vH | grep -E "in-pack|^packs|size-pack"
in-pack: 366
packs: 2
size-pack: 45.36 KiB

$ git sparse-checkout list

$ git sparse-checkout set --cone bakery mill

$ ls
README.md
bakery
mill

$ git count-objects -vH | grep -E "in-pack|^packs|size-pack"
in-pack: 386
packs: 3
size-pack: 60.66 KiB

$ du -sh .git
276K	.git
```

`--sparse` tells `git clone` to check out only the files at the root of the repository, leaving the rest for a cone you choose. The clone therefore fetches the blobs for `README.md` and nothing else: 366 objects, 45.36 KiB.

`git sparse-checkout set --cone bakery mill` then widens the cone to two directories, and the twenty blobs they need are fetched at that moment — 386 objects, 60.66 KiB. Nothing else has ever been downloaded, and `ls` shows exactly three entries.

This is the combination [[sparse-and-partial]] is built around, seen from the measuring end: the filter stops history arriving, the cone stops the rest of the checkout arriving, and the two together are what make a large repository usable. Either one on its own, on this repository, saves almost nothing.

## What the index knows

```console runnable
$ wc -c < .git/index
5524

$ git ls-files | wc -l
61

$ git ls-files -t | grep -c "^S"
40

$ git config get index.sparse || echo "(unset)"
(unset)
```

Here is the thing that surprises people about sparse checkout: the index still has all 61 entries. Forty of them are marked with the skip-worktree bit — that is what `git ls-files -t` shows as `S` — meaning *this file is in the branch, and deliberately not on disk*.

That is the right model, and it is also a cost. Every command that reads the index reads 5524 bytes and 61 entries, on a repository where you have asked to care about twenty-one files. Multiply by a real monorepo — two hundred thousand entries for the four hundred you work on — and the index becomes the slow part.

## The sparse index

```console runnable
$ git sparse-checkout init --cone --sparse-index

$ wc -c < .git/index
2296

$ git ls-files --sparse | wc -l
25

$ git ls-files --sparse | tail -5
mill/sheet10.txt
office/
store/
tools/
yard/

$ git status --porcelain=v2

$ git log --oneline -1
f4d13a1 book: amend yard/sheet10.txt on day 119
```

`index.sparse` changes the format: instead of an entry per file, a directory entirely outside the cone gets a single entry for the directory itself. The index went from 5524 bytes to 2296, and from 61 entries to 25 — twenty-one files in the cone, plus four directory entries for the four directories that are not.

`git ls-files --sparse` is how you see that, and the tail of its output is the giveaway: `office/`, `store/`, `tools/`, `yard/`, with trailing slashes, each standing for ten files Git does not need to think about.

Commands that understand the sparse index work directly on those collapsed entries. Commands that do not understand it ask Git to expand the index first, which costs more than not having it — which is why `git status` immediately after switching formats is worth running, and worth measuring.

## Measuring status

```console runnable
$ GIT_TRACE2_PERF=1 GIT_TRACE2_PERF_BRIEF=1 git status --porcelain=v2 2>../narrow-trace.txt >/dev/null

$ grep -E "sum_lstat|paths-visited|sparse_" ../narrow-trace.txt | sed -e "s/.*| //"
..sparse_path_count:4
..sparse_lstat_count:8
..refresh/sum_lstat:21
....paths-visited:24

$ cd ../full && GIT_TRACE2_PERF=1 GIT_TRACE2_PERF_BRIEF=1 git status --porcelain=v2 2>../full-trace.txt >/dev/null

$ grep -E "sum_lstat|paths-visited" ../full-trace.txt | sed -e "s/.*| //"
..refresh/sum_lstat:61
....paths-visited:68
```

The counters, as in the rest of this module, rather than a clock.

In the narrow clone, `git status` did 21 `lstat` calls and visited 24 paths, and the two sparse counters report what the sparse index saved: 4 sparse directory entries, 8 `lstat` calls to confirm nothing has appeared inside them. In the full clone the same command did 61 `lstat` calls and visited 68 paths.

Three times less work for a repository three times smaller in the checkout — which is the honest shape of the result. The sparse index does not make `git status` sublinear in the repository; it makes it linear in the *cone* instead of in the repository, and on a monorepo that is the difference that matters.

## A commit-graph

```console runnable
$ ls .git/objects/info

$ git commit-graph write --reachable

$ ls -l .git/objects/info/commit-graph
-r--r--r-- 1 learner learner 8312 Oct 20 16:06 .git/objects/info/commit-graph

$ git commit-graph verify && echo verified
verified

$ git repo structure --format=keyvalue | grep commits
objects.commits.count=120
objects.commits.inflated_size=29240
objects.commits.disk_size=20378
```

`git commit-graph write --reachable` wrote 8312 bytes holding every commit's parents, dates and generation numbers, so that a history walk does not have to open and parse a commit object to learn where it came from. `git commit-graph verify` reads the file back and checks it against the objects.

Then the honest part: **this lab cannot show you what that is worth.** A hundred and twenty commits is far below the floor of any measurement you can trust here — the walk is a fraction of a millisecond either way, the Trace2 counters do not have a commit-parse counter to report, and the object counts in `repo structure` are unchanged because a commit-graph is not an object. It is a cache file beside the object store.

Where it pays is history walks over hundreds of thousands of commits — `git log --graph`, `git merge-base`, `git branch --contains`, anything that has to establish reachability — and the way to measure it there is the same as everything else in this lesson: run the real command on the real repository with `GIT_TRACE2_PERF`, write down the numbers, make the change, run it again. Saying "it is below the floor on this fixture" is a better answer than quoting somebody else's benchmark.

## Maintenance in the clone

```console runnable
$ git maintenance run --task=gc --task=commit-graph

$ git count-objects -vH | grep -E "in-pack|^packs|size-pack"
in-pack: 545
packs: 1
size-pack: 85.65 KiB

$ git repo structure | sed -n -e "9,14p"
|                      |           |
| * Reachable objects  |           |
|   * Count            |   545     |
|     * Commits        |   120     |
|     * Trees          |   245     |
|     * Blobs          |   180     |
```

The same `maintenance run` in the clone, with the commit-graph task added. The clone's two packs became one of 85.65 KiB, and the commit-graph was rewritten as part of the run rather than by hand. That is the point of `git maintenance`: the tasks in this lesson are the ones it already knows how to do on a schedule, and [[maintenance-and-integrity]] is where the schedule gets set up.

## The whole table

```console runnable
$ cd .. && du -sh yard.git full/.git thin/.git narrow/.git
244K	yard.git
284K	full/.git
276K	thin/.git
272K	narrow/.git

$ for d in full thin narrow; do printf "%-7s %3s files checked out, index %5s bytes, %s on disk\n" "$d" "$(find $d -path $d/.git -prune -o -type f -print | wc -l)" "$(wc -c < $d/.git/index)" "$(du -sh $d | cut -f1)"; done
full     61 files checked out, index  5284 bytes, 1.3M on disk
thin     61 files checked out, index  5284 bytes, 1.3M on disk
narrow   21 files checked out, index  2296 bytes, 608K on disk

$ grep -c . full-trace.txt narrow-trace.txt
full-trace.txt:54
narrow-trace.txt:58
```

Three clones of the same repository.

- `full` and `thin` are indistinguishable from the working tree's point of view: 61 files, a 5284-byte index, 1.3M on disk. The filter changed what crossed the wire and nothing else.
- `narrow` has 21 files, a 2296-byte index and 608K on disk, and it got there by combining the filter with a cone.

The trace files are 54 and 58 lines — nearly the same, because the work `git status` does is in the counters, not in the number of regions.

If this were a real recommendation, that table is the whole of it: *packing the server repository saved 92% of its disk; a filter alone saved nothing here but cut the transfer by a third; the filter with a cone halved the working tree and the index and cut status work by two thirds; the commit-graph was unmeasurable at this size.* Four sentences, each with a number behind it.

```console runnable
$ ls
full
full-trace.txt
narrow
narrow-trace.txt
thin
yard.git

$ du -sh .
3.4M	.
```

## What to carry away

The method, more than the numbers. Every one of those changes is reversible, cheap to try, and measurable in under a minute with `git count-objects -vH`, `git repo structure`, `wc -c < .git/index` and a Trace2 counter. A scaling plan that names which of those numbers it intends to move, and by how much, is one you can check afterwards. A scaling plan that says "we will enable the sparse index" is a wish.

And when a change turns out to be below the measurement floor, say so. It is not a failure of the lab; it is the most useful thing the lab can tell you, because the alternative is a recommendation nobody can defend.

## Practice

```task
id: scale-measure-before-and-after-packing
title: Measure what packing is worth
goal: |
  Work in `~/lab/monorepo-operations/scale-pack`, which holds the bare repository `yard.git` with every object loose.

  Record `git count-objects -vH` for it in `before.txt`, pack it by running the garbage-collection maintenance task, and record the same command's output in `after.txt`. Both files belong in the lab folder beside `yard.git`.
hints:
  - '`git -C <path>` runs a command in another repository without changing directory.'
  - 'The maintenance command has a task for this; `--task=gc` is the one that packs.'
  - 'Measure first. Once it is packed you cannot get the before numbers back.'
checks:
  - name: The before file has the loose count
    run: "cd /home/learner/lab/monorepo-operations/scale-pack && grep '^count:' before.txt"
    expect: "count: 545"
  - name: And no packs at all
    run: "cd /home/learner/lab/monorepo-operations/scale-pack && grep '^packs:' before.txt"
    expect: "packs: 0"
  - name: The after file has one pack
    run: "cd /home/learner/lab/monorepo-operations/scale-pack && grep '^packs:' after.txt"
    expect: "packs: 1"
  - name: And nothing loose is left
    run: "cd /home/learner/lab/monorepo-operations/scale-pack && grep '^count:' after.txt"
    expect: "count: 0"
setup: |
  SCALE_DIR=/home/learner/lab/monorepo-operations/scale-pack
  @include shared/scale-start.sh
solution: |
  cd ~/lab/monorepo-operations/scale-pack
  git -C yard.git count-objects -vH > before.txt
  cat before.txt
  git -C yard.git maintenance run --task=gc
  git -C yard.git count-objects -vH > after.txt
  cat after.txt
  du -sh yard.git
```

```task
id: scale-clone-two-ways
title: Clone it twice and count what is missing
goal: |
  Work in `~/lab/monorepo-operations/scale-clone`, whose `yard.git` is already packed.

  Make an ordinary clone called `full` and a blobless partial clone called `thin`, both over a `file://` URL. Then write the number of objects missing from `thin` — the ones the filter left behind — into `missing.txt` in the lab folder.
hints:
  - 'A clone from a plain path is a local clone and ignores `--filter`; the warning says so.'
  - 'The filter that leaves out file contents is `blob:none`.'
  - '`git rev-list --objects --all --missing=print` marks a missing object with a leading question mark.'
checks:
  - name: The full clone is one pack
    run: "cd /home/learner/lab/monorepo-operations/scale-clone/full && git count-objects -v | grep '^packs:'"
    expect: "packs: 1"
  - name: The thin clone knows where to find the rest
    run: "cd /home/learner/lab/monorepo-operations/scale-clone/thin && git config get remote.origin.promisor"
    expect: "true"
  - name: And remembers the filter
    run: "cd /home/learner/lab/monorepo-operations/scale-clone/thin && git config get remote.origin.partialclonefilter"
    expect: "blob:none"
  - name: A hundred and nineteen objects were left behind
    run: "cd /home/learner/lab/monorepo-operations/scale-clone && cat missing.txt"
    expect: "119"
setup: |
  SCALE_DIR=/home/learner/lab/monorepo-operations/scale-clone
  SCALE_STAGE=packed
  @include shared/scale-start.sh
solution: |
  cd ~/lab/monorepo-operations/scale-clone
  git clone file:///home/learner/lab/monorepo-operations/scale-clone/yard.git full
  git clone --filter=blob:none file:///home/learner/lab/monorepo-operations/scale-clone/yard.git thin
  git -C thin rev-list --objects --all --missing=print | grep -c "^?" > missing.txt
  cat missing.txt
```

```task
id: scale-narrow-the-checkout
title: Narrow a clone to two directories
goal: |
  Work in `~/lab/monorepo-operations/scale-narrow`, whose `yard.git` is already packed.

  Make a clone called `narrow` that fetches no file contents up front and checks out only the root to begin with. Set its cone to `office` and `store`, and turn on the sparse index.
hints:
  - 'Two flags on the clone: one for the filter, one for the checkout.'
  - '`git sparse-checkout set --cone` takes the directories as arguments.'
  - 'The sparse index is a format, not a pattern: there is a flag for it on `sparse-checkout init`, and a setting called `index.sparse`.'
checks:
  - name: The cone is those two directories
    run: "cd /home/learner/lab/monorepo-operations/scale-narrow/narrow && git sparse-checkout list"
    expect: |
      office
      store
  - name: Three things in the working tree
    run: "cd /home/learner/lab/monorepo-operations/scale-narrow/narrow && ls | wc -l"
    expect: "3"
  - name: The index collapsed the rest
    run: "cd /home/learner/lab/monorepo-operations/scale-narrow/narrow && git ls-files --sparse | wc -l"
    expect: "25"
  - name: And the format is on
    run: "cd /home/learner/lab/monorepo-operations/scale-narrow/narrow && git config get index.sparse"
    expect: "true"
setup: |
  SCALE_DIR=/home/learner/lab/monorepo-operations/scale-narrow
  SCALE_STAGE=packed
  @include shared/scale-start.sh
solution: |
  cd ~/lab/monorepo-operations/scale-narrow
  git clone --filter=blob:none --sparse file:///home/learner/lab/monorepo-operations/scale-narrow/yard.git narrow
  cd narrow
  git sparse-checkout set --cone office store
  git sparse-checkout init --cone --sparse-index
  git ls-files --sparse | tail -5
  wc -c < .git/index
```

```task
id: scale-finish-the-clone
title: Pack a clone and give it a commit-graph
goal: |
  Work in `~/lab/monorepo-operations/scale-report`, which already holds `yard.git` and two clones. One of them, `full`, has a commit of its own and so has loose objects lying about.

  In `full`, run maintenance so that nothing is left loose and the repository has a commit-graph, then write `git repo structure` in its machine-readable form into `structure.txt` in the lab folder.
hints:
  - 'One `git maintenance run` can be given more than one `--task`.'
  - 'The commit-graph lands in `.git/objects/info`.'
  - '`git repo structure` takes a `--format`; the one that prints `key=value` lines is `keyvalue`.'
checks:
  - name: The commit-graph was written
    run: "cd /home/learner/lab/monorepo-operations/scale-report/full && test -f .git/objects/info/commit-graph && echo written"
    expect: "written"
  - name: And it checks out
    run: "cd /home/learner/lab/monorepo-operations/scale-report/full && test -f .git/objects/info/commit-graph && git commit-graph verify && echo verified"
    expect: "verified"
  - name: Nothing is loose any more
    run: "cd /home/learner/lab/monorepo-operations/scale-report/full && git count-objects -v | grep '^count:'"
    expect: "count: 0"
  - name: The report counts every commit and blob
    run: "cd /home/learner/lab/monorepo-operations/scale-report && grep -E '^objects.(commits|blobs).count=' structure.txt"
    expect: |
      objects.commits.count=121
      objects.blobs.count=181
setup: |
  SCALE_DIR=/home/learner/lab/monorepo-operations/scale-report
  SCALE_STAGE=clones
  @include shared/scale-start.sh
solution: |
  cd ~/lab/monorepo-operations/scale-report/full
  git count-objects -v | grep -E "^count:|^packs:"
  git maintenance run --task=gc --task=commit-graph
  git count-objects -vH | grep -E "^count:|in-pack|^packs|size-pack"
  git commit-graph verify && echo verified
  git repo structure --format=keyvalue > ../structure.txt
  cat ../structure.txt
```

## Check yourself

```quiz
id: scale-partial-not-smaller
question: "You clone a repository with `--filter=blob:none` and the resulting directory is slightly larger than an ordinary clone of it. What happened?"
options:
  - id: a
    text: "The checkout fetched every blob it needed straight away, in a second pack, so nothing was saved and the extra pack costs a little"
    correct: true
  - id: b
    text: "The filter was rejected by the server and the clone fell back to a full one"
  - id: c
    text: "Promisor clones keep a copy of each fetched object in two places"
  - id: d
    text: "`--filter` only applies to later fetches, never to the clone itself"
explanation: |
  A clone checks out a branch, and a checkout needs the contents of every file in it. The filter stopped the *historical* versions arriving — on this repository, a third of the objects — and nothing else. The saving is in the transfer and in repositories whose history dwarfs the checkout; to save on disk as well, the checkout has to be narrowed too.
```

```quiz
id: scale-sparse-index-entries
question: "A sparse checkout has a cone of two directories out of six. Before `index.sparse`, `git ls-files` printed 61 lines. What does the sparse index change?"
options:
  - id: a
    text: "The four directories outside the cone become one index entry each, so the index holds 25 entries instead of 61"
    correct: true
  - id: b
    text: "The 40 out-of-cone entries are deleted from the index and restored when the cone widens"
  - id: c
    text: "Nothing about the index; it only changes which files are written to disk"
  - id: d
    text: "The index is compressed, so it is smaller but holds the same entries"
explanation: |
  A directory wholly outside the cone collapses to a single entry naming the directory — `office/`, with the trailing slash `git ls-files --sparse` shows. Nothing is deleted: the tree is still fully recorded in the commit, and widening the cone expands the entry again. What changes is how much every command that reads the index has to read.
```

```quiz
id: scale-loose-objects-du
question: "A bare repository reports `count: 545`, `size: 2.13 MiB` from `git count-objects -vH`, while `du -sh` says 3.2M. Which is wrong?"
options:
  - id: a
    text: "Neither; `size` is the compressed object bytes and `du` is what the filesystem allocated, a block per loose object"
    correct: true
  - id: b
    text: "`du`, which is counting the working tree as well"
  - id: c
    text: "`count-objects`, which does not count objects inside packs"
  - id: d
    text: "`du`, which includes the reflog and the index"
explanation: |
  Five hundred and forty-five small files cost five hundred and forty-five blocks whatever is in them, which is most of the gap. Packing resolves both numbers at once — one file, 85.69 KiB of content, 244K allocated — and it is the reason a repository nobody has ever packed looks so much worse on a disk report than in its own accounting.
```

```quiz
id: scale-below-the-floor
question: "You add a commit-graph to a 120-commit repository and can measure no difference. What belongs in the report?"
options:
  - id: a
    text: "That the change is below this repository's measurement floor, and what you would measure on a repository where it is not"
    correct: true
  - id: b
    text: "The published benchmark from a large project, as evidence that it works"
  - id: c
    text: "Nothing; an unmeasurable change should be left out of the report"
  - id: d
    text: "A wall-clock average over a hundred runs, which will show the difference"
explanation: |
  Reporting someone else's numbers as if they were yours is how scaling plans become folklore, and averaging a hundred runs of a sub-millisecond command measures the machine's mood. The useful report says which changes moved the numbers here, which did not, and what the next-sized repository would have to be before the question is worth asking again.
```
