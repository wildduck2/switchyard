---
id: reference-storage-comparison
title: "Comparing reference backends"
summary: "Two copies of one repository, one in each storage format, given the same three hundred refs and then the same update, deletion and compaction. The commands answer identically; what differs is the number of files on disk, what a single write costs, and what compaction has to rewrite. This lesson measures all of it with `git refs list`, `git refs exists` and `git refs optimize`."
minutes: 90
objectives:
  - "Make two copies of one repository, one per storage format, and confirm both report the same refs"
  - "Prove the listings are byte-identical with `cmp`, not by eye"
  - "Create three hundred refs in one transaction and measure what each store wrote"
  - "Compact both with `git refs optimize --all` and read the result in each layout"
  - "Measure what a single ref update costs in each store afterwards"
  - "Measure what a deletion costs, and why one store grows when a ref goes away"
  - "Use `git refs optimize --auto` and know what it decides"
  - "Use the listing options: `--count`, `--sort`, `--format`, `--shell` and `--include-root-refs`"
  - "Page a large store with `--start-after`, and know why it rejects a custom sort"
  - "Compare `git refs exists` exit statuses across backends"
  - "Count the reflog entries on both sides and show the migration preserved them"
sources:
  - title: "git-refs(1)"
    url: https://git-scm.com/docs/git-refs
  - title: "git-for-each-ref(1)"
    url: https://git-scm.com/docs/git-for-each-ref
  - title: "git-pack-refs(1)"
    url: https://git-scm.com/docs/git-pack-refs
resources:
  - title: "reftable format"
    url: https://git-scm.com/docs/reftable
    kind: reference
    note: "The specification, including the sizes the design is aiming at."
  - title: "git-update-ref(1)"
    url: https://git-scm.com/docs/git-update-ref
    kind: reference
    note: "The batch interface used here to write three hundred refs in one transaction."
---

## The same repository, twice

Comparing two storage formats needs two repositories holding the same thing. A directory copy plus a migration gives exactly that: the same objects, the same refs, the same reflogs, with only the ref store differing.

```console runnable
$ cp -r book table

$ git -C table refs migrate --ref-format=reftable

$ git -C book repo info references.format
references.format=files

$ git -C table repo info references.format
references.format=reftable
```

A plain `cp -r` of a repository directory is a valid copy as long as nothing is writing to it, which is a useful thing to know for exactly this kind of experiment. One of the copies is now reftable and the other is not.

## Identical answers

```console runnable
$ git -C book refs list | wc -l
7

$ git -C table refs list | wc -l
7

$ git -C book refs list --sort=refname > a.txt

$ git -C table refs list --sort=refname > b.txt

$ cmp a.txt b.txt; print "status $?"
status 0

$ head -3 a.txt
fc42cf8e892751440226a0ed2a1a31d465135413 commit	refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 commit	refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 commit	refs/heads/release/1.0
```

Seven refs each. The sorted listings are compared with `cmp`, which says nothing and exits zero when two files are byte-for-byte the same — a better test than reading two listings side by side and believing they match.

`git refs list` is the command to reach for here. It is documented as an alias for `git for-each-ref` and offers identical functionality, so everything learned about formats and sorting applies; the name exists because the `git refs` family is where the store-level commands live.

## Three hundred refs in one transaction

```console runnable
$ M=$(git -C book rev-parse main)

$ for i in $(seq -w 1 300); do print "create refs/heads/shelf/$i $M"; done > batch.txt

$ wc -l < batch.txt
300

$ head -2 batch.txt
create refs/heads/shelf/001 d382c36e2247d971aa504b7b5f0682a4f3c95608
create refs/heads/shelf/002 d382c36e2247d971aa504b7b5f0682a4f3c95608

$ git -C book update-ref --stdin < batch.txt; print "status $?"
status 0

$ git -C table update-ref --stdin < batch.txt; print "status $?"
status 0

$ git -C book refs list | wc -l
307

$ git -C table refs list | wc -l
307
```

One batch file, three hundred `create` lines, fed to `git update-ref --stdin` in each copy. Both stores accept it and both now list three hundred and seven refs. `seq -w` pads the numbers to the same width so the names sort the way they read.

This is the interesting shape of write for a comparison, because it is one transaction rather than three hundred of them. That is what a fetch of many branches looks like, or a tool that mirrors refs from somewhere else.

## What each store did with them

```console runnable
$ find book/.git/refs -type f | wc -l
307

$ ls book/.git/packed-refs; print "status $?"
ls: cannot access 'book/.git/packed-refs': No such file or directory
status 2

$ wc -l < table/.git/reftable/tables.list
1

$ ls table/.git/reftable/*.ref | wc -l
1
```

The files store wrote three hundred and seven files, one per ref, and still has no `packed-refs` — packing is a separate step that nothing has run. Every one of those files was created, written, and renamed into place individually, inside one transaction that had to hold a lock on the store while it did so.

The reftable store wrote one table. Its `tables.list` has a single line, and there is a single `.ref` file on disk. A transaction is a table; three hundred refs in one transaction is one table.

## Compacting both

```console runnable
$ git -C book refs optimize --all

$ find book/.git/refs -type f | wc -l
0

$ wc -l < book/.git/packed-refs
310

$ git -C table refs optimize --all

$ wc -l < table/.git/reftable/tables.list
1
```

`git refs optimize --all` on the files store does what `git pack-refs --all` does, because it is the same command: the loose files are gone and `packed-refs` holds three hundred and ten lines — the header, three hundred and seven refs, and the two peel lines for the annotated tags. Three hundred and seven files became one.

On the reftable store the same command had nothing to merge, so the stack is still one table. That is the asymmetry in a sentence: the files store needs a compaction step to become fast at listing, and the reftable store was already in that shape.

## One update afterwards

```console runnable
$ git -C book update-ref refs/heads/shelf/001 main~1

$ find book/.git/refs -type f
book/.git/refs/heads/shelf/001

$ git -C table update-ref refs/heads/shelf/001 main~1

$ wc -l < table/.git/reftable/tables.list
2
```

In the files store, updating a ref that lives in `packed-refs` writes a loose file. The packed line is still there and now shadowed, as the previous lesson on packing showed. One ref moved, one file appeared, and the packed file was not rewritten — which is the cheap half of that design.

In the reftable store the update appends a second table. Also cheap, also one small write, and the stack is now two deep.

## A deletion

```console runnable
$ git -C book update-ref -d refs/heads/shelf/002

$ find book/.git/refs -type f | wc -l
1

$ wc -l < book/.git/packed-refs
309

$ git -C table update-ref -d refs/heads/shelf/002

$ wc -l < table/.git/reftable/tables.list
3

$ git -C table refs list | wc -l
306
```

Here the two designs diverge in a way worth sitting with. Deleting a packed ref in the files store means rewriting `packed-refs` without that line: the file goes from three hundred and ten lines to three hundred and nine, and the whole file was rewritten to remove forty-odd bytes. At three hundred refs that is nothing. At three hundred thousand it is a megabytes-long rewrite for every deletion.

Deleting a ref in the reftable store appends a third table, holding a tombstone — a record saying this name is gone. Nothing is rewritten. The listing drops to three hundred and six because reads consult the stack newest-first and the tombstone is what they find.

## Compacting again

```console runnable
$ git -C book refs optimize --all

$ find book/.git/refs -type f | wc -l
0

$ wc -l < book/.git/packed-refs
309

$ git -C table refs optimize --all

$ wc -l < table/.git/reftable/tables.list
1

$ git -C table refs list | wc -l
306

$ git -C table refs optimize --auto; print "status $?"
status 0

$ wc -l < table/.git/reftable/tables.list
1
```

Both stores settle. The files store packs the one loose file away again and `packed-refs` is three hundred and nine lines; the reftable store merges three tables into one, and the tombstone disappears in the merge because a deleted name simply is not written into the merged table.

`--auto` is the form maintenance should call: it compacts only if the store has grown enough to be worth the work, and here it decided there was nothing to do and said nothing. That decision is what lets an automatic maintenance job run often and cheaply; the scheduling side of it is [[maintenance-and-integrity]].

## The listing options

```console runnable
$ git -C book refs list --count=3 --sort=refname "refs/heads/shelf/*"
29a9f8dab29878728dcc96dd9466e1a91d778f84 commit	refs/heads/shelf/001
d382c36e2247d971aa504b7b5f0682a4f3c95608 commit	refs/heads/shelf/003
d382c36e2247d971aa504b7b5f0682a4f3c95608 commit	refs/heads/shelf/004

$ git -C table refs list --count=3 --sort=refname "refs/heads/shelf/*"
29a9f8dab29878728dcc96dd9466e1a91d778f84 commit	refs/heads/shelf/001
d382c36e2247d971aa504b7b5f0682a4f3c95608 commit	refs/heads/shelf/003
d382c36e2247d971aa504b7b5f0682a4f3c95608 commit	refs/heads/shelf/004

$ git -C table refs list --include-root-refs --count=2 --sort=refname
d382c36e2247d971aa504b7b5f0682a4f3c95608 commit	HEAD
fc42cf8e892751440226a0ed2a1a31d465135413 commit	refs/heads/feature/bakery

$ git -C table refs list --count=2 --shell --format="%(refname:short)"
'feature/bakery'
'main'
```

Same options, same answers, across both stores. `--count` limits, `--sort` orders, `--format` shapes, and `--include-root-refs` adds the refs that live outside the `refs/` hierarchy — `HEAD` first in this listing, and the pseudorefs that qualify.

`--shell` quotes each value for a POSIX shell, which is the right way to feed ref names into a script: a name containing a character the shell would act on comes out quoted instead of splitting into two words. There are `--perl`, `--python` and `--tcl` siblings that do the same for those languages.

## Paging a large store

```console runnable
$ git -C table refs list --start-after=refs/heads/shelf/298 --count=4
d382c36e2247d971aa504b7b5f0682a4f3c95608 commit	refs/heads/shelf/299
d382c36e2247d971aa504b7b5f0682a4f3c95608 commit	refs/heads/shelf/300
29a9f8dab29878728dcc96dd9466e1a91d778f84 commit	refs/remotes/origin/main
56494d86e21d9cbc61c1971192bfd813d732ea61 commit	refs/tags/v1

$ git -C table refs list --start-after=refs/heads/shelf/298 --count=4 --sort=refname; print "status $?"
fatal: cannot use --start-after with custom sort options
status 128
```

`--start-after` resumes a listing after a given ref name, which is how a tool walks a store of a hundred thousand refs without holding them all in memory: list a page, remember the last name, ask for the next page starting after it. It only works in the store's own order — the refusal when it is combined with `--sort` is explicit about why, because a custom sort has to read everything before it can order it, and then there is nothing left to page.

## Existence, with the same statuses

```console runnable
$ git -C book refs exists refs/heads/shelf/001; print "status $?"
status 0

$ git -C table refs exists refs/heads/shelf/001; print "status $?"
status 0

$ git -C book refs exists refs/heads/shelf/002; print "status $?"
error: reference does not exist
status 2

$ git -C table refs exists refs/heads/shelf/002; print "status $?"
error: reference does not exist
status 2
```

Zero when the ref is there, 2 when it is not, with the complaint on standard error, in both stores. A script that tests for a ref with `git refs exists` is backend-independent; one that tests for `.git/refs/heads/<name>` is not, and will report every ref as missing after a migration to reftable.

## Reflogs across the two

```console runnable
$ git -C book for-each-ref --format="%(refname)" | while read ref; do git -C book reflog show "$ref"; done | wc -l
307

$ git -C table for-each-ref --format="%(refname)" | while read ref; do git -C table reflog show "$ref"; done | wc -l
307

$ git -C book reflog show --format="%gd %gs" main
main@{0} commit: book: the mill
main@{1} commit: book: an earlier opening
main@{2} commit (initial): book: the opening page

$ git -C table reflog show --format="%gd %gs" main
main@{0} commit: book: the mill
main@{1} commit: book: an earlier opening
main@{2} commit (initial): book: the opening page

$ git -C book reflog show refs/heads/shelf/001 | wc -l
2

$ git -C table reflog show refs/heads/shelf/001 | wc -l
2

$ find book/.git/logs -type f | wc -l
304

$ test -d table/.git/logs; print "status $?"
status 1
```

Three hundred and seven reflog entries on each side: the migration carried every one across, and the entries written since have landed in both stores. The log of `main` is identical entry for entry, and the ref updated after the batch has two entries in both.

The last two lines are the only visible difference, and it is a layout difference rather than a behavioural one: the files store keeps three hundred and four log files under `.git/logs`, and the reftable store has no such directory, because a reflog entry is a record inside the same table as the ref update that caused it. That is also why a reftable transaction is atomic across both — a ref update and its log entry cannot half-happen.

## Which one to use

For a repository with tens of refs, nothing in this lesson matters: both stores answer in well under a millisecond and the differences are invisible. Choose reftable when any of these is true: the repository has tens of thousands of refs or more; refs are written constantly by automation, so transaction cost and lock contention are real; or it lives on a filesystem where creating and renaming many small files is slow, which includes most network filesystems.

Choose the files format when you need tools that read `.git/refs` directly and cannot be changed, or when an older Git has to be able to open the repository at all — the format version bump means it cannot. That is the one hard constraint, and it is worth checking before a migration rather than after.

The storage question for objects, rather than refs, is the next module: [[packs-and-performance]] does for commits and trees what these two lessons did for names.

## Practice

```task
id: compare-build-two-stores
title: Build the pair and prove they agree
goal: |
  Work in `~/lab/refs-and-storage/compare`, which contains a repository called `book` in the files format.

  Copy `book` to `table` and migrate the copy to the reftable format. Then write four files in `~/lab/refs-and-storage/compare`:

  - `formats.txt`: two lines, the `references.format` line for `book` and then for `table`;
  - `counts.txt`: two lines, the number of refs `git refs list` prints in each, `book` first;
  - `cmp.txt`: the exit status of `cmp` on the two listings sorted by refname;
  - `stores.txt`: two lines, the number of loose ref files in `book` and the number of tables listed in `table`.
hints:
  - '`cp -r book table`, then `git -C table refs migrate --ref-format=reftable`.'
  - '`git -C <dir>` runs a command in another repository without changing directory.'
  - '`wc -l < table/.git/reftable/tables.list` counts the tables.'
checks:
  - name: One of each format
    run: "cd /home/learner/lab/refs-and-storage/compare && cat formats.txt"
    expect: |
      references.format=files
      references.format=reftable
  - name: The same number of refs
    run: "cd /home/learner/lab/refs-and-storage/compare && cat counts.txt"
    expect: |
      7
      7
  - name: And the same listing, byte for byte
    run: "cd /home/learner/lab/refs-and-storage/compare && cat cmp.txt"
    expect: "0"
  - name: Stored very differently
    run: "cd /home/learner/lab/refs-and-storage/compare && cat stores.txt"
    expect: |
      7
      1
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/compare
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/compare
  cp -r book table
  git -C table refs migrate --ref-format=reftable
  git -C book repo info references.format > formats.txt
  git -C table repo info references.format >> formats.txt
  git -C book refs list | wc -l > counts.txt
  git -C table refs list | wc -l >> counts.txt
  git -C book refs list --sort=refname > a.txt
  git -C table refs list --sort=refname > b.txt
  cmp a.txt b.txt
  echo $? > cmp.txt
  find book/.git/refs -type f | wc -l > stores.txt
  wc -l < table/.git/reftable/tables.list >> stores.txt
  cat formats.txt counts.txt cmp.txt stores.txt
```

```task
id: compare-one-transaction
title: Three hundred refs, one transaction
goal: |
  Work in `~/lab/refs-and-storage/transact`, which already contains `book` in the files format and `table` in the reftable format, holding the same seven refs.

  Build a batch file of three hundred `create` lines, making `refs/heads/shelf/001` through `refs/heads/shelf/300` all point at the commit `main` points at in `book`, and feed it to `git update-ref --stdin` in both repositories. Then write four files in `~/lab/refs-and-storage/transact`:

  - `listed.txt`: two lines, the number of refs each repository now lists, `book` first;
  - `loose.txt`: the number of loose ref files in `book`;
  - `tables.txt`: the number of tables listed in `table`;
  - `packed.txt`: the exit status of `test -f book/.git/packed-refs`.
hints:
  - '`for i in $(seq -w 1 300); do echo "create refs/heads/shelf/$i $M"; done > batch.txt`, with `M` holding the object name.'
  - 'Feed the same file to both: `git -C book update-ref --stdin < batch.txt`.'
  - 'Nothing has packed anything yet, so the last answer is the status for a file that is not there.'
checks:
  - name: Both took the batch
    run: "cd /home/learner/lab/refs-and-storage/transact && cat listed.txt"
    expect: |
      307
      307
  - name: One file per ref on one side
    run: "cd /home/learner/lab/refs-and-storage/transact && cat loose.txt"
    expect: "307"
  - name: One table on the other
    run: "cd /home/learner/lab/refs-and-storage/transact && cat tables.txt"
    expect: "1"
  - name: And no packed file yet
    run: "cd /home/learner/lab/refs-and-storage/transact && cat packed.txt"
    expect: "1"
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/transact
  @include shared/refs-start.sh
  cd /home/learner/lab/refs-and-storage/transact
  cp -r book table
  git -C table refs migrate --ref-format=reftable
solution: |
  cd ~/lab/refs-and-storage/transact
  M=$(git -C book rev-parse main)
  for i in $(seq -w 1 300); do echo "create refs/heads/shelf/$i $M"; done > batch.txt
  git -C book update-ref --stdin < batch.txt
  git -C table update-ref --stdin < batch.txt
  git -C book refs list | wc -l > listed.txt
  git -C table refs list | wc -l >> listed.txt
  find book/.git/refs -type f | wc -l > loose.txt
  wc -l < table/.git/reftable/tables.list > tables.txt
  test -f book/.git/packed-refs
  echo $? > packed.txt
  cat listed.txt loose.txt tables.txt packed.txt
```

```task
id: compare-update-and-delete
title: Measure an update and a deletion
goal: |
  Work in `~/lab/refs-and-storage/cost`, which contains `book` and `table` holding the same three hundred and seven refs, both already compacted.

  Point `refs/heads/shelf/001` at `main~1` in both, then delete `refs/heads/shelf/002` in both. Write four files in `~/lab/refs-and-storage/cost`:

  - `update.txt`: two lines, the number of loose ref files in `book` and the number of tables in `table`, measured after the update and before the deletion;
  - `delete.txt`: two lines, the same two numbers measured after the deletion;
  - `packed.txt`: two lines, the number of lines in `book/.git/packed-refs` after the update and after the deletion;
  - `listed.txt`: two lines, the number of refs each lists at the end, `book` first.
hints:
  - 'Measure in the order the goal asks: update, measure, delete, measure.'
  - 'The deletion rewrites one file on one side and appends a table on the other.'
  - '`git update-ref -d <ref>` deletes.'
checks:
  - name: What the update cost
    run: "cd /home/learner/lab/refs-and-storage/cost && cat update.txt"
    expect: |
      1
      2
  - name: What the deletion cost
    run: "cd /home/learner/lab/refs-and-storage/cost && cat delete.txt"
    expect: |
      1
      3
  - name: The packed file was rewritten
    run: "cd /home/learner/lab/refs-and-storage/cost && cat packed.txt"
    expect: |
      310
      309
  - name: Both agree on what is left
    run: "cd /home/learner/lab/refs-and-storage/cost && cat listed.txt"
    expect: |
      306
      306
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/cost
  @include shared/refs-start.sh
  cd /home/learner/lab/refs-and-storage/cost
  M=$(git -C book rev-parse main)
  for i in $(seq -w 1 300); do echo "create refs/heads/shelf/$i $M"; done > seed.txt
  git -C book update-ref --stdin < seed.txt
  git -C book refs optimize --all
  cp -r book table
  git -C table refs migrate --ref-format=reftable
  git -C table refs optimize --all
solution: |
  cd ~/lab/refs-and-storage/cost
  git -C book update-ref refs/heads/shelf/001 main~1
  git -C table update-ref refs/heads/shelf/001 main~1
  find book/.git/refs -type f | wc -l > update.txt
  wc -l < table/.git/reftable/tables.list >> update.txt
  wc -l < book/.git/packed-refs > packed.txt
  git -C book update-ref -d refs/heads/shelf/002
  git -C table update-ref -d refs/heads/shelf/002
  find book/.git/refs -type f | wc -l > delete.txt
  wc -l < table/.git/reftable/tables.list >> delete.txt
  wc -l < book/.git/packed-refs >> packed.txt
  git -C book refs list | wc -l > listed.txt
  git -C table refs list | wc -l >> listed.txt
  cat update.txt delete.txt packed.txt listed.txt
```

```task
id: compare-list-and-exists
title: The same questions, both backends
goal: |
  Work in `~/lab/refs-and-storage/ask`, which contains `book` and `table` holding the same refs.

  Write four files in `~/lab/refs-and-storage/ask`:

  - `page.txt`: the short names of the first two refs each repository lists in its own order with root refs included, `book`'s two lines first;
  - `sorted.txt`: the exit status of `cmp` on the two repositories' listings of `refs/tags`, sorted by refname and formatted as the short name alone;
  - `after.txt`: the short names of the two refs `table` lists starting after `refs/heads/shelf/298`, in the store's own order;
  - `exists.txt`: four lines, the exit status of `git refs exists` for `refs/heads/shelf/001` and then for `refs/heads/nope`, in `book` and then in `table`.
hints:
  - '`--include-root-refs` adds `HEAD`, and `--count=2` takes the first two.'
  - '`--start-after=<ref>` cannot be combined with `--sort`.'
  - 'Redirect the error text away with `2>/dev/null` when you only want the status.'
checks:
  - name: Root refs come first in both
    run: "cd /home/learner/lab/refs-and-storage/ask && cat page.txt"
    expect: |
      HEAD
      feature/bakery
      HEAD
      feature/bakery
  - name: The tags listings are identical
    run: "cd /home/learner/lab/refs-and-storage/ask && cat sorted.txt"
    expect: "0"
  - name: Paging resumes where asked
    run: "cd /home/learner/lab/refs-and-storage/ask && cat after.txt"
    expect: |
      shelf/299
      shelf/300
  - name: And existence answers the same way twice
    run: "cd /home/learner/lab/refs-and-storage/ask && cat exists.txt"
    expect: |
      0
      2
      0
      2
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/ask
  @include shared/refs-start.sh
  cd /home/learner/lab/refs-and-storage/ask
  M=$(git -C book rev-parse main)
  for i in $(seq -w 1 300); do echo "create refs/heads/shelf/$i $M"; done > seed.txt
  git -C book update-ref --stdin < seed.txt
  git -C book refs optimize --all
  cp -r book table
  git -C table refs migrate --ref-format=reftable
solution: |
  cd ~/lab/refs-and-storage/ask
  git -C book refs list --include-root-refs --count=2 --format='%(refname:short)' > page.txt
  git -C table refs list --include-root-refs --count=2 --format='%(refname:short)' >> page.txt
  git -C book refs list --sort=refname --format='%(refname:short)' refs/tags > ta.txt
  git -C table refs list --sort=refname --format='%(refname:short)' refs/tags > tb.txt
  cmp ta.txt tb.txt
  echo $? > sorted.txt
  git -C table refs list --start-after=refs/heads/shelf/298 --count=2 --format='%(refname:short)' > after.txt
  git -C book refs exists refs/heads/shelf/001 2>/dev/null
  echo $? > exists.txt
  git -C book refs exists refs/heads/nope 2>/dev/null
  echo $? >> exists.txt
  git -C table refs exists refs/heads/shelf/001 2>/dev/null
  echo $? >> exists.txt
  git -C table refs exists refs/heads/nope 2>/dev/null
  echo $? >> exists.txt
  cat page.txt sorted.txt after.txt exists.txt
```

## Check yourself

```quiz
id: compare-batch-cost
question: "Three hundred refs are created in one `git update-ref --stdin` transaction. What did each store write?"
options:
  - id: a
    text: "The files store wrote three hundred loose files; the reftable store wrote one table"
    correct: true
  - id: b
    text: "Both wrote one file, because it was one transaction"
  - id: c
    text: "The files store wrote one `packed-refs`; the reftable store wrote three hundred tables"
  - id: d
    text: "Both wrote three hundred records, one per ref"
explanation: |
  A transaction is one table in the reftable store, whatever its size, which is why the stack grew by exactly one line. The files store has no notion of batching the writes themselves: each ref is a file created and renamed into place, with the transaction providing atomicity through a lock rather than through the layout. Packing afterwards collapses the three hundred files into one, but that is a separate step that nothing runs for you.
```

```quiz
id: compare-delete-cost
question: "Why does deleting one ref make the reftable store *grow* by a table?"
options:
  - id: a
    text: "The deletion is recorded as a tombstone in a new table, and the name disappears for good only when the stack is compacted"
    correct: true
  - id: b
    text: "Because the ref's reflog has to be moved into a table of its own"
  - id: c
    text: "Because reftable cannot delete refs, only hide them permanently"
  - id: d
    text: "Because the delete rewrites the old table and keeps a backup"
explanation: |
  Tables are append-only, so every change — including a removal — is a new table. Reads walk the stack newest-first, find the tombstone, and report the ref as absent. Compaction merges the stack and simply does not write the tombstoned name into the result, at which point the record is gone. The files store pays the opposite way: a packed ref's deletion rewrites `packed-refs` whole, immediately.
```

```quiz
id: compare-start-after
question: "`git refs list --start-after=refs/heads/shelf/298 --count=4 --sort=refname` fails. Why?"
options:
  - id: a
    text: "A custom sort has to read every ref before it can order them, so there is nothing left to page through"
    correct: true
  - id: b
    text: "`--start-after` only accepts a short ref name, not a full one"
  - id: c
    text: "`--start-after` is only supported on the reftable backend"
  - id: d
    text: "`--count` and `--start-after` cannot be combined"
explanation: |
  Paging works because the store has an order of its own and can seek into it. Asking for a different order means collecting all the refs and sorting them, which defeats the purpose and makes the resume point meaningless, so the command refuses the combination outright rather than silently reading everything. Drop the sort and page in the store's order, which for both backends is by refname anyway.
```

```quiz
id: compare-script-portability
question: "Which of these scripts keeps working after a migration from files to reftable?"
options:
  - id: a
    text: "`git refs exists refs/heads/main` and acting on its exit status"
    correct: true
  - id: b
    text: "`test -f .git/refs/heads/main` and acting on its exit status"
  - id: c
    text: "`grep refs/heads/main .git/packed-refs`"
  - id: d
    text: "`cat .git/logs/refs/heads/main` to read the branch's history"
explanation: |
  Only the first asks Git. The other three read the files backend's layout directly, and after a migration there are no loose ref files, no `packed-refs` and no `.git/logs` — so they report every ref as missing and every reflog as empty, silently and with a zero exit status in the `grep` case. Auditing for these before a migration is most of the work; `git rev-parse`, `git for-each-ref` and `git reflog` are the replacements.
```
