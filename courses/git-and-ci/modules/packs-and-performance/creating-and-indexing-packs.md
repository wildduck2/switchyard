---
id: creating-and-indexing-packs
title: "Creating and indexing packs"
summary: "The last lesson read a pack that Git had made. This one makes packs by hand with `git pack-objects`, indexes them with `git index-pack`, reads the index with `git show-index`, and imports a pack into an empty repository — which is, with the serial numbers filed off, what a fetch does."
minutes: 90
objectives:
  - "Produce the object list a pack is built from with `git rev-list --objects`"
  - "Write a pack and its index to a path prefix with `git pack-objects <prefix>`"
  - "Write a pack to standard output and measure what `--delta-base-offset` saves"
  - "Build an index for a standalone pack with `git index-pack`"
  - "Read the offset, object name and CRC columns of `git show-index`"
  - "Explain why the first object in a pack sits at offset 12"
  - "Import a pack into an empty repository with `git index-pack --stdin`"
  - "Explain why an imported pack is useless until a ref points into it"
  - "Mark a pack as permanent with `--keep` and read the resulting `.keep` file"
  - "Recognise `fatal: pack has N unresolved deltas` as a thin pack, and complete it with `--fix-thin`"
sources:
  - title: "git-pack-objects(1)"
    url: https://git-scm.com/docs/git-pack-objects
  - title: "git-index-pack(1)"
    url: https://git-scm.com/docs/git-index-pack
  - title: "git-show-index(1)"
    url: https://git-scm.com/docs/git-show-index
resources:
  - title: "pack-format"
    url: https://git-scm.com/docs/pack-format
    kind: reference
    note: "The header, the two delta encodings and the index layout read in this lesson."
  - title: "git-rev-list(1)"
    url: https://git-scm.com/docs/git-rev-list
    kind: reference
    note: "`--objects` and the traversal options that choose what goes in a pack."
---

## What goes in

`git pack-objects` does not walk history. It reads a list of object names on standard input and packs exactly those objects, which means the interesting decision — what belongs in this pack — is made by whatever produces the list. Usually that is `git rev-list --objects`.

```console runnable
$ git rev-list --objects --all | wc -l
39

$ git rev-list --objects --all | head -3
3aa14c5a0671a14dce14b5d5b0040e409fcfd339
2c1d4f0e6715a5ecb2064970a00e551367945ea6
becda3d4871225d66fe6ed1e27c1215dbaf2064f

$ git rev-list --objects --all | grep ledger.md | head -3
295ce34f0da631a9729e86d2df93536e5771b1db ledger.md
3c695931a07868d250a40f53c07c622d79a8f3d0 ledger.md
7d7de6b23db9a1d96e790c0126f821f40810f004 ledger.md
```

One line per object: thirty-nine for a repository with thirty-nine objects. Commits come first, as bare names. Trees and blobs follow with the path they were found at appended, because `pack-objects` uses that hint to group objects that are likely to delta well — all the versions of `ledger.md` together, for instance. The hint is advisory; the names are what gets packed.

Choosing a different traversal is how you choose a different pack. `--objects --all` is everything reachable from every ref. `--objects HEAD~5` is everything reachable from one commit. `--objects HEAD ^HEAD~5` is the difference between two points, which is what a fetch sends.

## Writing a pack

```console runnable
$ git rev-list --objects --all | git pack-objects ../out/manual
c45afb6e1e08e6dc7dd566fa44a37977aa0d2daf

$ ls ../out
manual-c45afb6e1e08e6dc7dd566fa44a37977aa0d2daf.idx
manual-c45afb6e1e08e6dc7dd566fa44a37977aa0d2daf.pack
manual-c45afb6e1e08e6dc7dd566fa44a37977aa0d2daf.rev
```

Given a path prefix, `git pack-objects` writes `<prefix>-<hash>.pack` and `<prefix>-<hash>.idx` — and, since Git 2.31 or so, a `.rev` reverse index as well — and prints the hash it chose. That hash is not the hash of any object; it is a name for this pack, derived from its contents.

The other form writes the pack to standard output and no index at all.

```console runnable
$ git rev-list --objects --all | git pack-objects --stdout > ../out/all.pack

$ wc -c < ../out/all.pack
3168

$ wc -c < .git/objects/pack/*.pack
2988
```

Three thousand one hundred and sixty-eight bytes for the same objects the repository stores in two thousand nine hundred and eighty-eight. The difference is not the delta search — the tally is identical — it is how each delta records its base.

```console runnable
$ git rev-list --objects --all | git pack-objects --stdout --delta-base-offset > ../out/ofs.pack

$ wc -c < ../out/ofs.pack
2988
```

A delta in a pack can name its base in two ways. A `REF_DELTA` writes the base's twenty-byte object name. An `OFS_DELTA` writes the distance back to the base as a short variable-length number, typically two bytes, which is possible only when the base is in the same pack. `--delta-base-offset` asks for the second form, and the saving here is exactly the eighteen bytes a time, ten times over, that separates the two files.

`git repack` passes `--delta-base-offset` for you, which is why the repository's own pack is the smaller size. Running `pack-objects` by hand gets the older, more conservative default — it exists because Git versions from 2008 could not read offset deltas, and nobody has felt brave enough to flip it.

## Indexing a pack

A bare `.pack` file is not usable on its own: finding an object in it means scanning it. The index is what makes a pack random-access, and `git index-pack` builds one.

```console runnable
$ cd ../out

$ git index-pack all.pack
c45afb6e1e08e6dc7dd566fa44a37977aa0d2daf

$ git index-pack ofs.pack
15671805a33d1a08fc796b144317c76ed3cdb1e1

$ ls
all.idx
all.pack
all.rev
manual-c45afb6e1e08e6dc7dd566fa44a37977aa0d2daf.idx
manual-c45afb6e1e08e6dc7dd566fa44a37977aa0d2daf.pack
manual-c45afb6e1e08e6dc7dd566fa44a37977aa0d2daf.rev
ofs.idx
ofs.pack
ofs.rev

$ git verify-pack -s ofs.idx
non delta: 29 objects
chain length = 1: 10 objects
```

The argument is the pack; the index is written beside it with the extension swapped, along with the reverse index. No repository is involved — this is `out`, an ordinary directory — because indexing a pack is a pure function of the pack. The hash printed is the same hash `pack-objects` printed when it made the file, and it is verified rather than trusted: `index-pack` inflates every object, checks the pack's trailing checksum and resolves every delta, which is why it is also the command that catches a corrupt download.

`git verify-pack -s` works on the index we just built, and reports the same twenty-nine full objects and ten deltas as the repository's own pack. Same objects, same delta decisions, different file.

## Reading the index

```console runnable
$ git show-index < ofs.idx | head -3
1072 077902b42bf8bd2ec616f42758734e7c2b40b5d7 (cc1af7c6)
2547 15271c2956f4cf6e771ae6b7a742683e752e4fda (e9a9bff1)
2745 1a40b11920311c45156cadf567bb90c7fac834fe (8f74b634)

$ git show-index < ofs.idx | wc -l
39

$ git show-index < ofs.idx | sort -n | head -3
12 3aa14c5a0671a14dce14b5d5b0040e409fcfd339 (06567d8b)
164 2c1d4f0e6715a5ecb2064970a00e551367945ea6 (b132ea98)
316 becda3d4871225d66fe6ed1e27c1215dbaf2064f (d3e249f0)

$ git show-index < ofs.idx | sort -n | tail -1
2939 5449e13d9b618a51a2149fc3e630e8991db30fe1 (2907f459)
```

Three columns: the object's offset in the pack, its name, and the CRC32 of its packed bytes, which is what lets a repack copy an object from one pack to another without inflating it and still notice corruption.

The listing is in object-name order, not pack order, because that is the order the index stores: a sorted table of names, which is what makes a lookup a binary search instead of a scan. Sorting numerically by the first column gives pack order instead, and the first object starts at offset 12 — the pack header is exactly twelve bytes, four for the signature `PACK`, four for the format version and four for the object count. The last object here begins at 2939, a few dozen bytes before the end of a 2988-byte file.

## Importing a pack

Hand a pack to a repository and it becomes that repository's objects.

```console runnable
$ cd ..

$ git init -q --bare -b main empty.git

$ cd empty.git

$ git index-pack --stdin < ../out/ofs.pack
pack	15671805a33d1a08fc796b144317c76ed3cdb1e1

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 39
packs: 1

$ git log --oneline; print "status $?"
fatal: your current branch 'main' does not have any commits yet
status 128
```

`--stdin` reads the pack from standard input and, because this time we are inside a repository, writes it into `.git/objects/pack` under the standard `pack-<hash>` name rather than beside the input file. The output gains a keyword: `pack` means the pack was installed and may be removed by a future repack.

Thirty-nine objects are now in the store, and the repository is still empty. `git log` has nothing to say, because nothing points at anything: objects are reachable or they are garbage, and a pack full of commits that no ref names is garbage.

```console runnable
$ H=$(git --git-dir=../book/.git rev-parse HEAD)

$ print $H
3aa14c5a0671a14dce14b5d5b0040e409fcfd339

$ git update-ref refs/heads/main $H

$ git log --oneline | head -3
3aa14c5 book: the mill
2c1d4f0 ledger: day 11
becda3d ledger: day 10

$ git cat-file -p HEAD:mill.md
The mill runs on Tuesday.
```

One `git update-ref` and the same thirty-nine objects become thirteen commits of history, with the file content readable at any of them. This is the whole of what `git fetch` does once the network part is over: receive a pack, index it, then move a ref. Deciding what goes in that pack is the negotiation [[protocols-and-negotiation]] takes up. The order matters more than it looks. A `git repack -ad` run between the import and the ref update would find every imported object unreachable and throw the lot away, and the `git update-ref` that followed would fail with `trying to write ref 'refs/heads/main' with nonexistent object`.

## Keeping a pack

```console runnable
$ cd ..

$ git init -q --bare -b main keep.git

$ cd keep.git

$ git index-pack --stdin --keep="held by hand" < ../out/ofs.pack
keep	15671805a33d1a08fc796b144317c76ed3cdb1e1

$ ls objects/pack
pack-15671805a33d1a08fc796b144317c76ed3cdb1e1.idx
pack-15671805a33d1a08fc796b144317c76ed3cdb1e1.keep
pack-15671805a33d1a08fc796b144317c76ed3cdb1e1.pack
pack-15671805a33d1a08fc796b144317c76ed3cdb1e1.rev

$ cat objects/pack/*.keep
held by hand
```

`--keep` writes a `pack-<hash>.keep` file next to the pack holding the reason you gave, and the keyword in the output changes to `keep` to say so. While that file exists, `git repack` and `git gc` leave the pack alone, whatever [[maintenance-and-integrity]] schedules: its objects are not rewritten into a new pack and it is not deleted. That is what a long-running fetch does while it is still writing — a `.keep` prevents a concurrent `gc` from pulling the ground out from under it — and it is also how you pin a large, well-packed archive that you do not want repacked every week. Deleting the file is all it takes to unpin it.

## Thin packs

A fetch does not send what the other side already has. The pack it sends can therefore contain deltas whose base objects are *not in the pack*, which is called a thin pack, and `--thin` is how you ask `pack-objects` for one.

```console runnable
$ cd ../book

$ OLD=$(git rev-parse HEAD~5)

$ NEW=$(git rev-parse HEAD)

$ git rev-list --objects $OLD | git pack-objects --stdout --delta-base-offset > ../out/old.pack

$ print -l $NEW "^$OLD" | git pack-objects --thin --stdout --delta-base-offset --revs > ../out/new.pack

$ wc -c < ../out/old.pack
1837

$ wc -c < ../out/new.pack
1212
```

Eighteen hundred bytes for the first eight commits, twelve hundred for the five that follow — and that second number is small partly because four of its objects are deltas against blobs it does not contain.

```console runnable
$ cd ..

$ git init -q --bare -b main part.git

$ cd part.git

$ git index-pack --stdin < ../out/old.pack
pack	641debf9cf9cfec88e6f3166d55ff986cc037b85

$ git update-ref refs/heads/main $OLD

$ git count-objects -v | head -3
count: 0
size: 0
in-pack: 24

$ git index-pack --stdin < ../out/new.pack; print "status $?"
fatal: pack has 4 unresolved deltas
status 128

$ ls objects/pack | grep -c tmp_pack
1

$ rm -f objects/pack/tmp_pack_*
```

Importing it into a repository that has the first eight commits, with the plain command, fails: `fatal: pack has N unresolved deltas`. Git will not install a pack it cannot fully resolve, because an index must give an offset for every object in the pack and a delta with no base has no content to speak of. The failed attempt leaves its temporary pack behind under `objects/pack`, which the next `git count-objects` reports as garbage; deleting it is the cleanup.

```console runnable
$ git index-pack --stdin --fix-thin < ../out/new.pack
pack	54ec9edca8a508f17621b0b5756dd57d9d935929

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 40
packs: 2

$ git update-ref refs/heads/main $NEW

$ git log --oneline | wc -l
13

$ git cat-file -s $(git rev-parse HEAD~5:ledger.md)
431
```

`--fix-thin` reads the missing bases out of the local object store and appends them to the pack as it writes it, so what lands on disk is a complete, self-contained pack. The object count tells the story: twenty-four before, forty after, for a history that has only thirty-nine distinct objects. The four bases now exist twice, once in each pack, and `git count-objects -v` counts pack entries rather than distinct objects.

Update the ref and the thirteen commits are all there, with the five-commits-back version of the ledger readable at its full four hundred and thirty-one bytes — reconstructed from a delta that arrived in one pack against a base that was already in another.

```console runnable
$ git repack -adq

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 39
packs: 1

$ git verify-pack -s objects/pack/*.idx
non delta: 29 objects
chain length = 1: 7 objects
chain length = 2: 3 objects

$ git log --oneline | head -2
3aa14c5 book: the mill
2c1d4f0 ledger: day 11
```

A repack folds the two packs into one, the duplicates disappear, and the count settles at thirty-nine. Notice that the delta shape is not the one the original repository had: twenty-nine full objects either way, but seven chains of length one and three of length two instead of ten of length one. Same objects, same names, a different set of choices about how to express them — which is the point the last lesson made, arrived at from the other direction.

The next lesson goes the other way: taking a pack apart into loose objects, and cleaning up the duplicates that leaves.

## Practice

```task
id: packs-write-a-pack
title: Build packs by hand
goal: |
  Work in `~/lab/packs-and-performance/make/book`, and write everything into the directory above it.

  Produce three things with `git pack-objects`, fed by `git rev-list --objects --all`: a pack and index pair at the prefix `../manual`, a pack at `../plain.pack` written to standard output with no options, and a pack at `../ofs.pack` written to standard output with `--delta-base-offset`.

  Then write three files beside them:

  - `../count.txt`: the number of objects in the list the packs were built from;
  - `../files.txt`: the names of the `manual-*` files, sorted, with the hexadecimal part replaced so only `manual.` and the extension remain;
  - `../smaller.txt`: two lines — the exit status of a test that the `--delta-base-offset` pack is smaller than the plain one, and the exit status of a test that it is exactly the same size as the repository's own pack file.
hints:
  - '`git rev-list --objects --all | git pack-objects ../manual` writes the prefixed pair.'
  - '`wc -c < file` gives a size in bytes; capture each into a variable.'
  - 'The repository''s own pack is the one file matching `.git/objects/pack/*.pack`.'
checks:
  - name: Thirty-nine objects went in
    run: "cd /home/learner/lab/packs-and-performance/make && cat count.txt"
    expect: "39"
  - name: The prefix form wrote three files
    run: "cd /home/learner/lab/packs-and-performance/make && cat files.txt"
    expect: |
      manual.idx
      manual.pack
      manual.rev
  - name: Offset deltas are smaller, and match a repack
    run: "cd /home/learner/lab/packs-and-performance/make && cat smaller.txt"
    expect: |
      0
      0
  - name: Both standard-output packs exist
    run: "cd /home/learner/lab/packs-and-performance/make && test -s plain.pack && test -s ofs.pack; echo $?"
    expect: "0"
setup: |
  PACK_DIR=/home/learner/lab/packs-and-performance/make
  @include shared/pack-start.sh
solution: |
  cd ~/lab/packs-and-performance/make/book
  git rev-list --objects --all | wc -l > ../count.txt
  git rev-list --objects --all | git pack-objects ../manual
  git rev-list --objects --all | git pack-objects --stdout > ../plain.pack
  git rev-list --objects --all | git pack-objects --stdout --delta-base-offset > ../ofs.pack
  ls .. | grep '^manual-' | sed 's/manual-[0-9a-f]*\./manual./' | sort > ../files.txt
  OWN=$(ls .git/objects/pack/*.pack)
  A=$(wc -c < ../plain.pack)
  B=$(wc -c < ../ofs.pack)
  C=$(wc -c < "$OWN")
  test "$B" -lt "$A"
  echo $? > ../smaller.txt
  test "$B" -eq "$C"
  echo $? >> ../smaller.txt
  cat ../count.txt ../files.txt ../smaller.txt
```

```task
id: packs-index-and-show
title: Index a loose pack and read its table
goal: |
  Work in `~/lab/packs-and-performance/index`. The pack `ofs.pack` is already there, written with `--delta-base-offset`; the repository `book` it came from is beside it.

  Index the pack where it lies, then write four files next to it:

  - `files.txt`: the names of the `ofs.*` files afterwards, sorted;
  - `lines.txt`: the number of rows `git show-index` prints for it;
  - `first.txt`: the offset of the object that comes first in the pack;
  - `sorted.txt`: the exit status of a test showing that `git show-index` prints its rows in object-name order.
hints:
  - '`git index-pack ofs.pack` needs no repository and no `-o`.'
  - '`git show-index < ofs.idx` prints offset, object name and CRC.'
  - 'Sort numerically on the first column to get pack order; compare the second column against its own sorted copy for the last one.'
checks:
  - name: The index and reverse index appeared
    run: "cd /home/learner/lab/packs-and-performance/index && cat files.txt"
    expect: |
      ofs.idx
      ofs.pack
      ofs.rev
  - name: One row per object
    run: "cd /home/learner/lab/packs-and-performance/index && cat lines.txt"
    expect: "39"
  - name: The first object follows the twelve-byte header
    run: "cd /home/learner/lab/packs-and-performance/index && cat first.txt"
    expect: "12"
  - name: The table is sorted by object name
    run: "cd /home/learner/lab/packs-and-performance/index && cat sorted.txt"
    expect: "0"
setup: |
  PACK_DIR=/home/learner/lab/packs-and-performance/index
  @include shared/pack-start.sh
  cd /home/learner/lab/packs-and-performance/index/book
  git rev-list --objects --all | git pack-objects --stdout --delta-base-offset > ../ofs.pack
solution: |
  cd ~/lab/packs-and-performance/index
  git index-pack ofs.pack
  ls | grep '^ofs\.' | sort > files.txt
  git show-index < ofs.idx | wc -l > lines.txt
  git show-index < ofs.idx | sort -n | head -1 | cut -d' ' -f1 > first.txt
  test "$(git show-index < ofs.idx | cut -d' ' -f2)" = "$(git show-index < ofs.idx | cut -d' ' -f2 | sort)"
  echo $? > sorted.txt
  cat files.txt lines.txt first.txt sorted.txt
```

```task
id: packs-import-into-an-empty-store
title: Turn a pack into a repository
goal: |
  Work in `~/lab/packs-and-performance/import`, where `book` is a repository and `ofs.pack` is a pack of everything in it.

  Create an empty bare repository `empty.git` whose initial branch is `main`, import the pack into it with `git index-pack --stdin`, then make the history reachable by pointing `refs/heads/main` at the same commit `book` has at `HEAD`.

  Write four files in `~/lab/packs-and-performance/import`:

  - `before.txt`: the first four lines of `git count-objects -v` in the bare repository before the import;
  - `after.txt`: the same four lines after it;
  - `log.txt`: the number of commits reachable from `main` once the ref is set;
  - `mill.txt`: the content of `mill.md` at that commit, read out of the bare repository.
hints:
  - '`git init --bare -b main empty.git` makes the empty one.'
  - '`git index-pack --stdin < ../ofs.pack` from inside it reads the pack.'
  - '`git update-ref refs/heads/main <oid>` needs the object name, which `git rev-parse HEAD` in `book` prints.'
checks:
  - name: Nothing in the store to begin with
    run: "cd /home/learner/lab/packs-and-performance/import && cat before.txt"
    expect: |
      count: 0
      size: 0
      in-pack: 0
      packs: 0
  - name: Thirty-nine objects in one pack after
    run: "cd /home/learner/lab/packs-and-performance/import && cat after.txt"
    expect: |
      count: 0
      size: 0
      in-pack: 39
      packs: 1
  - name: Thirteen commits once a ref points at them
    run: "cd /home/learner/lab/packs-and-performance/import && cat log.txt"
    expect: "13"
  - name: And the content reads back
    run: "cd /home/learner/lab/packs-and-performance/import && cat mill.txt"
    expect: "The mill runs on Tuesday."
setup: |
  PACK_DIR=/home/learner/lab/packs-and-performance/import
  @include shared/pack-start.sh
  cd /home/learner/lab/packs-and-performance/import/book
  git rev-list --objects --all | git pack-objects --stdout --delta-base-offset > ../ofs.pack
solution: |
  cd ~/lab/packs-and-performance/import
  H=$(git -C book rev-parse HEAD)
  git init -q --bare -b main empty.git
  cd empty.git
  git count-objects -v | head -4 > ../before.txt
  git index-pack --stdin < ../ofs.pack
  git count-objects -v | head -4 > ../after.txt
  git update-ref refs/heads/main "$H"
  git log --oneline | wc -l > ../log.txt
  git cat-file -p HEAD:mill.md > ../mill.txt
  cat ../before.txt ../after.txt ../log.txt ../mill.txt
```

```task
id: packs-complete-a-thin-pack
title: Complete a thin pack
goal: |
  Work in `~/lab/packs-and-performance/thin`. Beside `book` are two packs: `old.pack`, holding everything reachable from `HEAD~5`, and `new.pack`, a thin pack of the five commits after it.

  Build a bare repository `part.git` on `main`, import `old.pack` and point `refs/heads/main` at `HEAD~5`'s commit. Then try to import `new.pack` the plain way, clean up after the failure, and import it again so that it works. Finish by pointing `main` at `book`'s `HEAD` and repacking.

  Write four files in `~/lab/packs-and-performance/thin`:

  - `fail.txt`: the exit status of the plain `git index-pack --stdin` on the thin pack;
  - `temp.txt`: the number of files under `objects/pack` whose name starts with `tmp_pack` after that failure;
  - `fixed.txt`: the first four lines of `git count-objects -v` after the successful import;
  - `final.txt`: five lines — the first four lines of `git count-objects -v` after the repack, then the number of commits reachable from `main`.
hints:
  - 'The successful import is `git index-pack --stdin --fix-thin`.'
  - 'Remove the leftover `objects/pack/tmp_pack_*` before trying again.'
  - 'Set the ref before you repack: unreachable objects do not survive `git repack -ad`.'
checks:
  - name: A thin pack will not import plainly
    run: "cd /home/learner/lab/packs-and-performance/thin && cat fail.txt"
    expect: "128"
  - name: And leaves one temporary pack behind
    run: "cd /home/learner/lab/packs-and-performance/thin && cat temp.txt"
    expect: "1"
  - name: Completing it duplicates the bases
    run: "cd /home/learner/lab/packs-and-performance/thin && cat fixed.txt"
    expect: |
      count: 0
      size: 0
      in-pack: 40
      packs: 2
  - name: The repack settles at thirty-nine
    run: "cd /home/learner/lab/packs-and-performance/thin && cat final.txt"
    expect: |
      count: 0
      size: 0
      in-pack: 39
      packs: 1
      13
setup: |
  PACK_DIR=/home/learner/lab/packs-and-performance/thin
  @include shared/pack-start.sh
  cd /home/learner/lab/packs-and-performance/thin/book
  git rev-list --objects HEAD~5 | git pack-objects --stdout --delta-base-offset > ../old.pack
  printf '%s\n^%s\n' "$(git rev-parse HEAD)" "$(git rev-parse HEAD~5)" | git pack-objects --thin --stdout --delta-base-offset --revs > ../new.pack
solution: |
  cd ~/lab/packs-and-performance/thin
  OLD=$(git -C book rev-parse HEAD~5)
  NEW=$(git -C book rev-parse HEAD)
  git init -q --bare -b main part.git
  cd part.git
  git index-pack --stdin < ../old.pack
  git update-ref refs/heads/main "$OLD"
  git index-pack --stdin < ../new.pack
  echo $? > ../fail.txt
  ls objects/pack | grep -c '^tmp_pack' > ../temp.txt
  rm -f objects/pack/tmp_pack_*
  git index-pack --stdin --fix-thin < ../new.pack
  git count-objects -v | head -4 > ../fixed.txt
  git update-ref refs/heads/main "$NEW"
  git repack -adq
  git count-objects -v | head -4 > ../final.txt
  git log --oneline | wc -l >> ../final.txt
  cat ../fail.txt ../temp.txt ../fixed.txt ../final.txt
```

## Check yourself

```quiz
id: packs-delta-base-offset
question: "Why is `git pack-objects --stdout` bigger than the pack `git repack` writes from the same objects?"
options:
  - id: a
    text: "It defaults to reference deltas, which store the base's full object name instead of a short offset"
    correct: true
  - id: b
    text: "It cannot search for deltas when writing to standard output"
  - id: c
    text: "It omits the index, which `repack` compresses into the pack"
  - id: d
    text: "It uses a lower compression level unless told otherwise"
explanation: |
  Both find the same deltas — the `verify-pack -s` tally is identical. The difference is the encoding: a `REF_DELTA` spends twenty bytes naming its base, an `OFS_DELTA` a couple of bytes pointing backwards within the same pack. `--delta-base-offset` selects the second, `git repack` passes it for you, and plain `pack-objects` still defaults to the older form for the benefit of Git versions nobody runs any more.
```

```quiz
id: packs-import-needs-a-ref
question: "You import a pack of a full history into an empty repository with `git index-pack --stdin`. `git log` says the branch has no commits. What is wrong?"
options:
  - id: a
    text: "Nothing is wrong — the objects are there but no ref points at them yet"
    correct: true
  - id: b
    text: "The pack was indexed but not unpacked, so the commits are not readable"
  - id: c
    text: "`--stdin` imports only blobs and trees; commits need `git unpack-objects`"
  - id: d
    text: "The index was written to the wrong directory and must be moved"
explanation: |
  An object store is a bag of content; refs are what make any of it reachable. `git count-objects -v` will happily report the imported objects, and `git cat-file -p <oid>` will print them, but nothing is history until a ref names a commit. `git update-ref refs/heads/main <oid>` finishes the import — and until it does, a `git repack -ad` would consider every imported object garbage and delete it.
```

```quiz
id: packs-unresolved-deltas
question: "`git index-pack --stdin` fails with `fatal: pack has 4 unresolved deltas`. What does that mean?"
options:
  - id: a
    text: "The pack is thin: four of its objects are deltas against bases it does not contain"
    correct: true
  - id: b
    text: "The pack is corrupt and four objects failed their CRC check"
  - id: c
    text: "Four objects are deltified too deeply for the default depth limit"
  - id: d
    text: "The repository already has four of the objects, so the import is a duplicate"
explanation: |
  A thin pack leaves out bases the other side is known to have, which is how a fetch avoids resending them. `git index-pack` refuses it as it stands, because every object in a pack needs an entry in the index. `--fix-thin` reads the missing bases out of the local object store and appends them, producing a complete pack — at the cost of holding those bases twice until the next repack.
```

```quiz
id: packs-keep-files
question: "What does `pack-abc123.keep` next to a pack do?"
options:
  - id: a
    text: "It stops `git repack` and `git gc` from rewriting or deleting that pack"
    correct: true
  - id: b
    text: "It marks the pack as the preferred base for future delta searches"
  - id: c
    text: "It records that the pack has been verified, so `git fsck` can skip it"
  - id: d
    text: "It keeps the pack's objects loaded in memory between commands"
explanation: |
  `git index-pack --keep=<reason>` writes the file and puts the reason inside it. A fetch in progress uses one so a concurrent `gc` cannot delete the pack it is still writing; an administrator might use one to pin a large archival pack that is already well compressed. Removing the file is the whole of unpinning it — nothing else refers to it.
```
