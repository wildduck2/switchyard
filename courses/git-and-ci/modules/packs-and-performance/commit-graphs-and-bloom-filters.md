---
id: commit-graphs-and-bloom-filters
title: "Commit-graphs and Bloom filters"
summary: "A commit-graph is a cache of commit metadata that lets Git answer ancestry questions without reading commit objects, and `--changed-paths` adds a Bloom filter per commit so that a path-limited log can skip most tree comparisons. This lesson writes one, measures the filters at work, splits the graph into a chain, and breaks it to watch `verify` catch the damage."
minutes: 90
objectives:
  - "Write a commit-graph for everything reachable with `git commit-graph write --reachable`"
  - "Find the file, read its size, and notice that it is written read-only"
  - "Confirm with `core.commitGraph=false` that the graph changes speed and not answers"
  - "Add Bloom filters with `--changed-paths` and measure what they cost in bytes"
  - "Read the `bloom` statistics that `GIT_TRACE2_PERF` reports for a path-limited log"
  - "Explain what `maybe`, `definitely_not` and `false_positive` mean for a Bloom filter"
  - "Write an incremental chain with `--split` and read `commit-graph-chain`"
  - "Collapse a chain with `--split=replace`"
  - "Verify a graph and a chain with `git commit-graph verify`, including `--shallow`"
  - "Recognise a corrupt graph from `verify` and repair it by rewriting"
sources:
  - title: "git-commit-graph(1)"
    url: https://git-scm.com/docs/git-commit-graph
  - title: "commit-graph file format"
    url: https://git-scm.com/docs/commit-graph-format
  - title: "git-rev-list(1)"
    url: https://git-scm.com/docs/git-rev-list
resources:
  - title: "commit-graph design"
    url: https://git-scm.com/docs/commit-graph
    kind: reference
    note: "Generation numbers and what they let Git stop walking."
  - title: "api-trace2"
    url: https://git-scm.com/docs/api-trace2
    kind: reference
    note: "The tracing mechanism the Bloom statistics come out of."
---

## Forty-seven commits and no cache

Every ancestry question Git answers — is this commit an ancestor of that one, which commits touched this file, what should `git log --since` stop at — is a walk over commit objects. Each step means finding a commit in a pack, inflating it, and parsing its parents and dates out of the text. That is cheap once and expensive a million times.

The commit-graph is the cache for exactly that: a single file holding, for every commit it knows, the commit's name, its root tree, its parents, its date, and a generation number that says how far it is from a root commit. The fixture here has forty-seven commits across three files and a merged branch.

```console runnable
$ git log --oneline | wc -l
47

$ git rev-list --count --all
47

$ git log --oneline -3
c55f619 yard: bring in the oven notes
fbe9135 oven: note 6
9b2a4a4 oven: note 5

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 156
packs: 1

$ ls .git/objects/info
packs
```

A hundred and fifty-six objects in one pack, and `.git/objects/info` holds nothing but the `packs` file. No graph yet.

```console runnable
$ git commit-graph write --reachable

$ ls .git/objects/info
commit-graph
packs

$ wc -c < .git/objects/info/commit-graph
3932

$ ls -l .git/objects/info/commit-graph | cut -d" " -f1
-r--r--r--

$ git commit-graph verify; print "status $?"
status 0
```

`--reachable` means start from every ref and write every commit you find. Forty-seven commits take 3932 bytes — call it eighty-four bytes a commit, which is what a fixed-width record of names, parents, dates and generation numbers costs. The file is written read-only, because nothing ever edits it: a new graph is written to a temporary file and moved into place, and a stale one is simply replaced.

`git commit-graph verify` says nothing and exits zero. Silence is the good outcome.

```console runnable
$ git rev-list --count HEAD
47

$ git -c core.commitGraph=false rev-list --count HEAD
47

$ git log --oneline -- notes/book.md | wc -l
14

$ git -c core.commitGraph=false log --oneline -- notes/book.md | wc -l
14
```

This is the property worth checking before trusting any cache: the answers do not change. `core.commitGraph=false` tells Git to ignore the file and do the walks the slow way, and every count matches. If a graph ever disagreed with the objects it summarises, that would be a bug — and `verify` is the command that goes looking for it.

## Bloom filters for paths

`git log -- <path>` is a different shape of question. For each commit, Git has to work out whether that commit changed the path, which means comparing the commit's tree against its parent's tree. The commit-graph can help with that too, if you ask for it.

```console runnable
$ git commit-graph write --reachable --changed-paths

$ wc -c < .git/objects/info/commit-graph
4266

$ git commit-graph verify; print "status $?"
status 0

$ git log --oneline -- notes/book.md | wc -l
14
```

Three hundred and thirty-four more bytes — about seven a commit — buys a Bloom filter per commit, holding the paths that commit changed. A Bloom filter is a small bit array with a one-way answer: it can say *definitely not in this set*, or *maybe in this set*, and it is never wrong about the first. For `git log -- <path>` that is exactly the useful shape, because *definitely not* means skip this commit without touching a tree.

Git keeps a count of how that goes, and `GIT_TRACE2_PERF` will print it.

```console runnable
$ GIT_TRACE2_PERF=1 git log --oneline -- notes/book.md 2>&1 >/dev/null | grep -o "{[^}]*}"
{"filter_not_present":0,"maybe":14,"definitely_not":27,"false_positive":0}

$ GIT_TRACE2_PERF=1 git log --oneline -- nosuch.md 2>&1 >/dev/null | grep -o "{[^}]*}"
{"filter_not_present":0,"maybe":0,"definitely_not":41,"false_positive":0}

$ git log --oneline -- nosuch.md | wc -l
0
```

For `notes/book.md`, of the forty-one commits the query consulted, twenty-seven were rejected by their filter with no tree comparison at all, and fourteen came back *maybe* and had to be checked. All fourteen turned out to be real changes, which is what `false_positive: 0` records — a filter that said *maybe* and was wrong would be counted there, and would cost one wasted tree diff.

The second query is the better advertisement. A path that never existed in this repository returns *definitely not* for every single commit: forty-one rejections, zero maybes, no tree comparisons, and an empty answer. Without filters that same query reads every tree in the repository to prove a negative.

`filter_not_present` is the fourth field and the one to watch in practice. It counts commits whose filters are missing, which is what you get for commits written into the graph before `--changed-paths` was ever used, or for commits with more changed paths than the filter will hold. A non-zero number there means part of the traversal fell back to tree comparisons.

## Splitting the graph

Rewriting a graph of a million commits because one commit arrived is poor arithmetic. `--split` writes a chain of layers instead.

```console runnable
$ rm -f .git/objects/info/commit-graph

$ git commit-graph write --reachable --changed-paths --split

$ find .git/objects/info -type f | sort
.git/objects/info/commit-graphs/commit-graph-chain
.git/objects/info/commit-graphs/graph-3a842208ef2dc0647bcf8921d0a75c9041ee3d03.graph
.git/objects/info/packs

$ cat .git/objects/info/commit-graphs/commit-graph-chain
3a842208ef2dc0647bcf8921d0a75c9041ee3d03
```

The single file is gone, replaced by a directory holding `commit-graph-chain` and one `.graph` file whose name is the hash listed in the chain. One layer so far, holding all forty-seven commits.

```console runnable
$ print "one more" >> ledger.md

$ git add ledger.md

$ GIT_AUTHOR_DATE=2026-07-01T07:00:00+00:00 GIT_COMMITTER_DATE=2026-07-01T07:00:00+00:00 git commit -q -m "yard: one more"

$ git commit-graph write --reachable --changed-paths --split

$ wc -l < .git/objects/info/commit-graphs/commit-graph-chain
2

$ for f in .git/objects/info/commit-graphs/*.graph; do print "$(wc -c < $f) $f"; done
4266 .git/objects/info/commit-graphs/graph-3a842208ef2dc0647bcf8921d0a75c9041ee3d03.graph
1246 .git/objects/info/commit-graphs/graph-6ecf1dfc7a945f27ed8ae7282c0f54606da83039.graph

$ git commit-graph verify; print "status $?"
status 0

$ git commit-graph verify --shallow; print "status $?"
status 0
```

A new commit, another `--split` write, and the base layer is untouched: the chain file now lists two hashes, and the second layer is 1246 bytes for a single commit. Most of that is the layer's own headers and chunk table — a layer has a fixed overhead, which is the reason Git merges small layers together as they accumulate rather than keeping a thousand of them.

`git commit-graph verify` checks every layer in the chain. `--shallow` checks only the tip, which is the cheap check to run after an incremental write, since the layers below were verified when they were written.

```console runnable
$ git commit-graph write --reachable --changed-paths --split=replace

$ wc -l < .git/objects/info/commit-graphs/commit-graph-chain
1

$ find .git/objects/info/commit-graphs -name "*.graph" | wc -l
1

$ git commit-graph verify; print "status $?"
status 0

$ git log --oneline | wc -l
48
```

`--split=replace` collapses the whole chain into one layer, which is what you want after a big import or whenever the chain has grown longer than it is worth. The repository still answers with its forty-eight commits, one more than it started with.

## When the cache is wrong

A cache that can be wrong needs a way to find out, and a graph file is a binary file that nothing checks on every read.

```console runnable
$ rm -rf .git/objects/info/commit-graphs

$ git commit-graph write --reachable --changed-paths

$ chmod u+w .git/objects/info/commit-graph

$ printf X | dd of=.git/objects/info/commit-graph bs=1 seek=300 conv=notrunc status=none

$ git commit-graph verify
error: commit-graph fanout values out of order
error: commit-graph required OID fanout chunk missing or corrupted

$ git commit-graph verify >/dev/null 2>&1; print "status $?"
status 1

$ git log --oneline 2>/dev/null | wc -l
48
```

One byte changed in the middle of the fanout table — the lookup table that makes finding a commit in the file a binary search — and `verify` reports two errors and exits 1. That is what a periodic `git commit-graph verify` is for, and it is cheap enough to run from maintenance.

The second thing to notice is that `git log` still answers correctly. It prints the same errors on standard error and falls back to reading commit objects, because the graph holds nothing that is not already in the object database. A corrupt commit-graph costs speed and a warning, never history, and the repair is to delete the file and write it again.

```console runnable
$ rm -f .git/objects/info/commit-graph

$ git commit-graph write --reachable --changed-paths

$ git commit-graph verify; print "status $?"
status 0

$ git log --oneline -- notes/book.md | wc -l
14
```

Deleted, rewritten, verified, and the path-limited query is back to its fourteen commits. The commit-graph is a cache in the strongest sense: throwing it away is always safe, and rebuilding it from the objects always works.

In ordinary use you will not write one by hand either. `git gc` writes a commit-graph when `gc.writeCommitGraph` is left at its default, and `git maintenance` has a `commit-graph` task that does the incremental `--split` write — the arrangement [[maintenance-and-integrity]] sets up.

## Practice

```task
id: graph-write-and-verify
title: Write a commit-graph
goal: |
  Work in `~/lab/packs-and-performance/graph/yard`, a repository of forty-seven commits with no commit-graph.

  Write a commit-graph for everything reachable, verify it, and prove it changed no answers. Write four files in the directory above the yard:

  - `../before.txt`: the contents of `.git/objects/info` before you start, one name per line, sorted;
  - `../after.txt`: the same listing afterwards;
  - `../verify.txt`: the exit status of `git commit-graph verify`;
  - `../same.txt`: two lines — the number of commits reachable from `HEAD` with the graph, and the same number with `core.commitGraph` set to `false`.
hints:
  - '`git commit-graph write --reachable` writes it.'
  - '`git -c core.commitGraph=false` turns the cache off for one command.'
  - '`git rev-list --count HEAD` counts commits.'
checks:
  - name: Only the packs file to begin with
    run: "cd /home/learner/lab/packs-and-performance/graph && cat before.txt"
    expect: "packs"
  - name: A commit-graph beside it afterwards
    run: "cd /home/learner/lab/packs-and-performance/graph && cat after.txt"
    expect: |
      commit-graph
      packs
  - name: And it verifies
    run: "cd /home/learner/lab/packs-and-performance/graph && cat verify.txt"
    expect: "0"
  - name: The answers are unchanged
    run: "cd /home/learner/lab/packs-and-performance/graph && cat same.txt"
    expect: |
      47
      47
setup: |
  GRAPH_DIR=/home/learner/lab/packs-and-performance/graph
  @include shared/graph-start.sh
solution: |
  cd ~/lab/packs-and-performance/graph/yard
  ls .git/objects/info | sort > ../before.txt
  git commit-graph write --reachable
  ls .git/objects/info | sort > ../after.txt
  git commit-graph verify
  echo $? > ../verify.txt
  git rev-list --count HEAD > ../same.txt
  git -c core.commitGraph=false rev-list --count HEAD >> ../same.txt
  cat ../before.txt ../after.txt ../verify.txt ../same.txt
```

```task
id: graph-measure-the-filters
title: Measure the Bloom filters
goal: |
  Work in `~/lab/packs-and-performance/bloom/yard`.

  Write a commit-graph without Bloom filters and record its size, then write one with `--changed-paths` and record that size too. Then run two path-limited logs under `GIT_TRACE2_PERF=1` and keep the `bloom` statistics each one reports.

  Write four files in the directory above the yard:

  - `../grew.txt`: the exit status of a test that the graph with filters is larger than the graph without;
  - `../book.txt`: the statistics object printed for `git log --oneline -- notes/book.md`;
  - `../nosuch.txt`: the statistics object printed for `git log --oneline -- nosuch.md`, a path that never existed;
  - `../count.txt`: the number of commits `git log --oneline -- notes/book.md` prints.
hints:
  - 'The trace goes to standard error: `GIT_TRACE2_PERF=1 git log … 2>&1 >/dev/null` keeps it and throws the log away.'
  - 'The statistics are the only braced object on the line, so `grep -o "{[^}]*}"` extracts them.'
  - '`wc -c` each graph file before overwriting it.'
checks:
  - name: Filters cost bytes
    run: "cd /home/learner/lab/packs-and-performance/bloom && cat grew.txt"
    expect: "0"
  - name: Most commits rejected without a diff
    run: "cd /home/learner/lab/packs-and-performance/bloom && cat book.txt"
    expect: '{"filter_not_present":0,"maybe":14,"definitely_not":27,"false_positive":0}'
  - name: A path that never existed needs no diff at all
    run: "cd /home/learner/lab/packs-and-performance/bloom && cat nosuch.txt"
    expect: '{"filter_not_present":0,"maybe":0,"definitely_not":41,"false_positive":0}'
  - name: And the answer is still fourteen commits
    run: "cd /home/learner/lab/packs-and-performance/bloom && cat count.txt"
    expect: "14"
setup: |
  GRAPH_DIR=/home/learner/lab/packs-and-performance/bloom
  @include shared/graph-start.sh
solution: |
  cd ~/lab/packs-and-performance/bloom/yard
  git commit-graph write --reachable
  PLAIN=$(wc -c < .git/objects/info/commit-graph)
  git commit-graph write --reachable --changed-paths
  FULL=$(wc -c < .git/objects/info/commit-graph)
  test "$FULL" -gt "$PLAIN"
  echo $? > ../grew.txt
  GIT_TRACE2_PERF=1 git log --oneline -- notes/book.md 2>&1 >/dev/null | grep -o "{[^}]*}" > ../book.txt
  GIT_TRACE2_PERF=1 git log --oneline -- nosuch.md 2>&1 >/dev/null | grep -o "{[^}]*}" > ../nosuch.txt
  git log --oneline -- notes/book.md | wc -l > ../count.txt
  cat ../grew.txt ../book.txt ../nosuch.txt ../count.txt
```

```task
id: graph-split-the-chain
title: Write an incremental chain
goal: |
  Work in `~/lab/packs-and-performance/chain/yard`.

  Write a split commit-graph with Bloom filters. Then commit one new change and write again, so the chain grows a second layer. Finally collapse the chain into a single layer.

  Write four files in the directory above the yard:

  - `../one.txt`: two lines — the number of lines in `commit-graph-chain` and the number of `.graph` files, after the first write;
  - `../two.txt`: the same two numbers after the second write;
  - `../sizes.txt`: the exit status of a test that the layer added second is smaller than the layer written first;
  - `../collapsed.txt`: the same two numbers again after collapsing the chain, plus the exit status of `git commit-graph verify` as a third line.
hints:
  - 'The chain lives in `.git/objects/info/commit-graphs`.'
  - 'Any commit will do for the second layer; `git commit --allow-empty` is enough.'
  - 'Collapsing is `--split=replace`.'
checks:
  - name: One layer to start
    run: "cd /home/learner/lab/packs-and-performance/chain && cat one.txt"
    expect: |
      1
      1
  - name: Two after an incremental write
    run: "cd /home/learner/lab/packs-and-performance/chain && cat two.txt"
    expect: |
      2
      2
  - name: The new layer is the small one
    run: "cd /home/learner/lab/packs-and-performance/chain && cat sizes.txt"
    expect: "0"
  - name: And one layer again after replacing
    run: "cd /home/learner/lab/packs-and-performance/chain && cat collapsed.txt"
    expect: |
      1
      1
      0
setup: |
  GRAPH_DIR=/home/learner/lab/packs-and-performance/chain
  @include shared/graph-start.sh
solution: |
  cd ~/lab/packs-and-performance/chain/yard
  D=.git/objects/info/commit-graphs
  git commit-graph write --reachable --changed-paths --split
  wc -l < "$D/commit-graph-chain" > ../one.txt
  ls "$D" | grep -c '\.graph$' >> ../one.txt
  FIRST=$(ls "$D" | grep '\.graph$' | head -1)
  git commit --allow-empty -q -m "yard: one more"
  git commit-graph write --reachable --changed-paths --split
  wc -l < "$D/commit-graph-chain" > ../two.txt
  ls "$D" | grep -c '\.graph$' >> ../two.txt
  SECOND=$(ls "$D" | grep '\.graph$' | grep -v "$FIRST" | head -1)
  test "$(wc -c < "$D/$SECOND")" -lt "$(wc -c < "$D/$FIRST")"
  echo $? > ../sizes.txt
  git commit-graph write --reachable --changed-paths --split=replace
  wc -l < "$D/commit-graph-chain" > ../collapsed.txt
  ls "$D" | grep -c '\.graph$' >> ../collapsed.txt
  git commit-graph verify
  echo $? >> ../collapsed.txt
  cat ../one.txt ../two.txt ../sizes.txt ../collapsed.txt
```

```task
id: graph-catch-the-damage
title: Break a graph and catch it
goal: |
  Work in `~/lab/packs-and-performance/check/yard`.

  Write a commit-graph with Bloom filters, then damage it: make the file writable and overwrite the byte at offset 300 with an `X`. Record what `git commit-graph verify` makes of it, check that `git log` still works, then repair the graph.

  Write four files in the directory above the yard:

  - `../status.txt`: the exit status of `git commit-graph verify` on the damaged file;
  - `../errors.txt`: the number of lines it prints that begin with `error:`;
  - `../log.txt`: the number of commits `git log --oneline` prints while the graph is damaged;
  - `../repaired.txt`: the exit status of `git commit-graph verify` after you have deleted and rewritten the graph.
hints:
  - 'The graph file is written read-only; `chmod u+w` first.'
  - '`printf X | dd of=<file> bs=1 seek=300 conv=notrunc status=none` changes one byte in place.'
  - 'Send the log''s standard error to `/dev/null` so the warnings do not land in your count.'
checks:
  - name: Verify fails
    run: "cd /home/learner/lab/packs-and-performance/check && cat status.txt"
    expect: "1"
  - name: With two errors
    run: "cd /home/learner/lab/packs-and-performance/check && cat errors.txt"
    expect: "2"
  - name: The history is still readable
    run: "cd /home/learner/lab/packs-and-performance/check && cat log.txt"
    expect: "47"
  - name: And rewriting repairs it
    run: "cd /home/learner/lab/packs-and-performance/check && cat repaired.txt"
    expect: "0"
setup: |
  GRAPH_DIR=/home/learner/lab/packs-and-performance/check
  @include shared/graph-start.sh
solution: |
  cd ~/lab/packs-and-performance/check/yard
  git commit-graph write --reachable --changed-paths
  chmod u+w .git/objects/info/commit-graph
  printf X | dd of=.git/objects/info/commit-graph bs=1 seek=300 conv=notrunc status=none
  git commit-graph verify > /dev/null 2>&1
  echo $? > ../status.txt
  git commit-graph verify 2>&1 | grep -c '^error:' > ../errors.txt
  git log --oneline 2>/dev/null | wc -l > ../log.txt
  rm -f .git/objects/info/commit-graph
  git commit-graph write --reachable --changed-paths
  git commit-graph verify
  echo $? > ../repaired.txt
  cat ../status.txt ../errors.txt ../log.txt ../repaired.txt
```

## Check yourself

```quiz
id: graph-what-it-stores
question: "What does a commit-graph file hold?"
options:
  - id: a
    text: "Commit metadata — names, root trees, parents, dates and generation numbers — copied out of the commit objects"
    correct: true
  - id: b
    text: "The commits themselves, so the pack they came from can be deleted"
  - id: c
    text: "A list of which files each commit changed, in full"
  - id: d
    text: "The reachability bitmaps that `git repack -b` would otherwise write"
explanation: |
  It is a cache of the fields a traversal needs, in fixed-width records that can be read without inflating anything, plus generation numbers that let a walk stop early. Every byte of it is derived from commits that are still in the object database, which is why deleting the file is always safe and `verify` can always check it against the objects.
```

```quiz
id: graph-bloom-answers
question: "A Bloom filter in a commit-graph answers *does this commit change this path?* How should its answers be read?"
options:
  - id: a
    text: "`definitely not` is trustworthy and skips the tree comparison; `maybe` means compare the trees to find out"
    correct: true
  - id: b
    text: "Both answers are exact, which is why the tree comparison can be skipped entirely"
  - id: c
    text: "`maybe` is trustworthy; `definitely not` needs confirmation against the trees"
  - id: d
    text: "The filter gives a probability, and Git compares trees when it is below a threshold"
explanation: |
  A Bloom filter can produce a false positive but never a false negative, so a *no* is final and a *yes* is a hint. That asymmetry is what makes it useful for path-limited history: the expensive work — diffing two trees — is only done for the commits the filter could not rule out, and the `false_positive` counter tells you how often it was consulted for nothing.
```

```quiz
id: graph-split-purpose
question: "Why write a commit-graph with `--split`?"
options:
  - id: a
    text: "So a new commit adds a small layer instead of rewriting the whole graph"
    correct: true
  - id: b
    text: "So the graph can describe commits in more than one pack"
  - id: c
    text: "Because Bloom filters cannot be written into a single-file graph"
  - id: d
    text: "To keep each layer under the two-gigabyte file size limit"
explanation: |
  An incremental write appends a layer holding just the new commits and lists it in `commit-graph-chain`, which is why `git maintenance` can refresh the graph of a huge repository cheaply. The trade is per-layer overhead and a chain to read, so Git merges layers as they accumulate, and `--split=replace` collapses the lot into one.
```

```quiz
id: graph-corrupt-consequences
question: "`git commit-graph verify` exits 1 with chunk errors. What has been lost?"
options:
  - id: a
    text: "Nothing — the graph is a cache; Git warns, falls back to the objects, and a rewrite repairs it"
    correct: true
  - id: b
    text: "The commits in the damaged region, which must be restored from a backup"
  - id: c
    text: "Nothing yet, but the next `git gc` will delete the commits the graph cannot describe"
  - id: d
    text: "The Bloom filters only; the commit records are checksummed separately"
explanation: |
  The graph summarises commits that are still in the object database, so a damaged file costs the speed it was providing and nothing else. `git log` prints the error, ignores the file and walks the objects. Deleting the file and running `git commit-graph write --reachable` again rebuilds it from scratch.
```
