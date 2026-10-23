---
id: pack-format-and-deltas
title: "Pack format and delta compression"
summary: "A packfile stores many objects in one file, and stores most of them as differences against another object rather than in full. This lesson reads a pack with `git verify-pack -v`, finds which objects are deltas and what they are deltas against with `git cat-file --batch-check`, and proves that none of it changes an object's name."
minutes: 90
objectives:
  - "Find the pack and index files of a repository and read `git count-objects -v`"
  - "Read a line of `git verify-pack -v` field by field, including the depth and base columns"
  - "Explain why the size column of a delta line is not the object's size"
  - "Get the tally of delta and non-delta objects with `git verify-pack -s`"
  - "Ask for `%(objectsize)`, `%(objectsize:disk)` and `%(deltabase)` with `git cat-file --batch-check`"
  - "Explain why the delta base is the newest version of a file rather than the oldest"
  - "Prove an object's name is unchanged by how it is stored, by re-hashing its content"
  - "See that `git repack` reuses existing deltas unless forced"
  - "Build a pack with no deltas at all using `--window=0`, and measure what that costs"
  - "Compare a loose object's on-disk size with its object size"
sources:
  - title: "git-verify-pack(1)"
    url: https://git-scm.com/docs/git-verify-pack
  - title: "git-cat-file(1)"
    url: https://git-scm.com/docs/git-cat-file
  - title: "Git Internals — Packfiles"
    url: https://git-scm.com/book/en/v2/Git-Internals-Packfiles
resources:
  - title: "pack format"
    url: https://git-scm.com/docs/pack-format
    kind: reference
    note: "The on-disk layout, including both delta encodings."
  - title: "git-repack(1)"
    url: https://git-scm.com/docs/git-repack
    kind: reference
    note: "The window and depth knobs used at the end of this lesson."
---

## One file instead of thirty-nine

Every object Git writes starts life loose: its own file under `.git/objects`, named after its hash, holding the zlib-compressed object. That is a fine way to store a hundred objects and a bad way to store a million, for the same reason one file per ref is a bad way to store a million refs — and for one more reason, which is that loose objects cannot be compressed against each other.

A packfile fixes both. It holds many objects in one file, and it may store an object as a *delta*: a short set of instructions for reconstructing it from another object. The repository below has thirteen commits, all of them rewriting one ledger file, and has been packed.

```console runnable
$ git log --oneline | wc -l
13

$ git count-objects -v
count: 0
size: 0
in-pack: 39
packs: 1
size-pack: 5
prune-packable: 0
garbage: 0
size-garbage: 0

$ ls .git/objects
info
pack

$ ls .git/objects/pack
pack-fba7402b09b2f90d0babebde173af955d1782569.idx
pack-fba7402b09b2f90d0babebde173af955d1782569.pack
pack-fba7402b09b2f90d0babebde173af955d1782569.rev
```

`git count-objects -v` is the inventory. Nothing loose, thirty-nine objects in one pack, and five kilobytes of pack. Three files make up that pack: `.pack` holds the objects, `.idx` is the index that maps an object name to an offset in the pack, and `.rev` maps the other way, from pack position back to index position. The names are the same because they are one set; the hexadecimal part is a hash over the pack's contents.

The index matters more than it looks. Without it, finding an object in a pack means scanning the pack; with it, a lookup is a binary search in a sorted table of names followed by one seek. Every pack has one, and `git index-pack` is the command that builds it, which is the next lesson.

## Reading the pack

```console runnable
$ P=$(ls .git/objects/pack/*.idx)

$ git verify-pack -v $P | head -3
3aa14c5a0671a14dce14b5d5b0040e409fcfd339 commit 219 152 12
2c1d4f0e6715a5ecb2064970a00e551367945ea6 commit 219 152 164
becda3d4871225d66fe6ed1e27c1215dbaf2064f commit 219 152 316

$ git verify-pack -v $P | grep " blob "
295ce34f0da631a9729e86d2df93536e5771b1db blob   659 117 1957
2561a0045b0e6ed8e800fe56f0cedcaa08f9625c blob   26 36 2074
3c695931a07868d250a40f53c07c622d79a8f3d0 blob   7 18 2284 1 295ce34f0da631a9729e86d2df93536e5771b1db
7d7de6b23db9a1d96e790c0126f821f40810f004 blob   7 18 2350 1 295ce34f0da631a9729e86d2df93536e5771b1db
73aef0597a022bf12ee9b8e64bd12679cdaf6887 blob   7 18 2416 1 295ce34f0da631a9729e86d2df93536e5771b1db
91f791a7c2f12170467559a4643f16ee66047783 blob   7 18 2482 1 295ce34f0da631a9729e86d2df93536e5771b1db
15271c2956f4cf6e771ae6b7a742683e752e4fda blob   7 18 2547 1 295ce34f0da631a9729e86d2df93536e5771b1db
e062449da4dc184699d0d5ed20fa1891a13d6ccd blob   7 18 2613 1 295ce34f0da631a9729e86d2df93536e5771b1db
49bc08bc14f2ec7d82b020947c4c91f7e301850b blob   7 18 2679 1 295ce34f0da631a9729e86d2df93536e5771b1db
1a40b11920311c45156cadf567bb90c7fac834fe blob   6 17 2745 1 295ce34f0da631a9729e86d2df93536e5771b1db
a44ad1bb2eaa2e97082904370161b4f04048f12f blob   6 17 2810 1 295ce34f0da631a9729e86d2df93536e5771b1db
abf2a3bcd1df39da663663a081869f238581347b blob   5 16 2875 1 295ce34f0da631a9729e86d2df93536e5771b1db
5449e13d9b618a51a2149fc3e630e8991db30fe1 blob   32 29 2939

$ git verify-pack -v $P | tail -3
non delta: 29 objects
chain length = 1: 10 objects
.git/objects/pack/pack-fba7402b09b2f90d0babebde173af955d1782569.pack: ok
```

`git verify-pack` takes the `.idx` file, not the pack, and `-v` makes it print one line per object. The columns are the object name, its type, its size, its size in the packfile, its offset in the packfile, and then — only for a delta — the depth of its delta chain and the name of the object it is a delta against.

The commits are all stored in full, two hundred and nineteen bytes each, compressed to about a hundred and fifty. The blobs are where the interesting thing happens. One blob is stored in full at six hundred and fifty-nine bytes, compressed to a hundred and seventeen; eleven more carry a depth of 1 and a base, and all eleven name that same blob as their base; and one small blob is stored in full.

Now the field that catches everybody. The third column for those delta blobs reads 7, 6 and 5 — not the size of the file. For a delta object, that column is the size of the delta data, the instructions, not the size of the object they reconstruct. The next column is that same delta data compressed in the pack: eighteen bytes. An object whose content is six hundred bytes is occupying eighteen bytes of pack. To get the object's own size, ask `git cat-file -s`, which is what the next section does.

The last three lines are the tally and the verdict: twenty-nine objects stored in full, ten at chain length one, and the pack verified. That tally is worth reading as a shape — a healthy pack of real history has most of its blobs and trees deltified and its commits mostly not, because commits do not resemble each other the way successive versions of a file do.

## The tally on its own

```console runnable
$ git verify-pack -s $P
non delta: 29 objects
chain length = 1: 10 objects

$ git verify-pack $P; print "status $?"
status 0
```

`-s` prints the tally and skips the per-object listing, which is the form to use on a pack with a million objects in it. Plain `git verify-pack` with no options prints nothing at all and answers with its exit status, having checked the index against the pack and recomputed the pack's checksum. That is the integrity check; `-v` and `-s` are reports that happen to run it too.

## Asking about one object

The per-object view has a second spelling that is easier to script and does not need the index file's path.

```console runnable
$ B=$(git rev-parse HEAD:ledger.md)

$ D=$(git rev-parse HEAD~5:ledger.md)

$ print -l $B $D
295ce34f0da631a9729e86d2df93536e5771b1db
91f791a7c2f12170467559a4643f16ee66047783

$ print -l $B $D | git cat-file --batch-check="%(objectname) %(objecttype) %(objectsize) %(objectsize:disk) %(deltabase)"
295ce34f0da631a9729e86d2df93536e5771b1db blob 659 117 0000000000000000000000000000000000000000
91f791a7c2f12170467559a4643f16ee66047783 blob 431 18 295ce34f0da631a9729e86d2df93536e5771b1db
```

`git cat-file --batch-check` reads object names on standard input and prints one line per object in whatever format you ask for. Three placeholders carry the storage facts. `%(objectsize)` is the object's real size, the number `git cat-file -s` gives and the number that went into its hash. `%(objectsize:disk)` is how much room it takes in the pack. `%(deltabase)` is the name of the object it is a delta against, or forty zeros when it is stored in full.

So the newest version of the ledger is six hundred and fifty-nine bytes and is stored in full in a hundred and seventeen; the version five commits back is four hundred and thirty-one bytes and is stored in eighteen, as a delta against the newest one.

That direction is deliberate. Git prefers to make the *newer* object the base and express older ones as deltas against it, so reading the current version of a file is a single inflate while reading a year-old version walks a chain. The commands that are run constantly — `git status`, `git checkout`, a build reading the working tree — want the recent versions, so the recent versions are the cheap ones. It is also why the base here is the largest blob: a delta that mostly says copy the first four hundred bytes of the base is much shorter than one that says copy the base and then add two hundred bytes.

## What is in there

```console runnable
$ git cat-file --batch-all-objects --batch-check="%(objecttype)" | sort | uniq -c
     13 blob
     13 commit
     13 tree

$ git cat-file --batch-all-objects --batch-check | wc -l
39
```

Thirteen commits, thirteen trees, thirteen blobs. `--batch-all-objects` feeds every object in the repository through `--batch-check` without needing a list, which makes it the right tool for auditing a store: count by type, find the biggest objects, find everything with a delta base.

## The name does not depend on the storage

```console runnable
$ git cat-file -t $D
blob

$ git cat-file -s $D
431

$ git cat-file -e $D; print "status $?"
status 0

$ git cat-file -p $D | tail -1
day 07: sourdough, rye, spelt, barley and a sack of oats

$ git cat-file -p $D | git hash-object --stdin
91f791a7c2f12170467559a4643f16ee66047783

$ print $D
91f791a7c2f12170467559a4643f16ee66047783
```

Everything here is the delta-stored blob from before. `git cat-file -t` and `-s` report the type and the real size; `-e` checks existence and answers with its status; `-p` prints the content, reconstructing it from the base and the delta instructions on the way out. Pipe that content back into `git hash-object --stdin` and the name that comes out is the name it went in as.

This is the invariant the whole storage layer rests on. An object's name is the hash of its type, its length and its content, the construction [[git-internals]] starts from — never of its representation. Loose or packed, full or delta, at the end of a chain fifty deep, the name is the same, which is why Git can repack a repository whenever it likes without invalidating a single commit, tag or signature.

## Deltas are reused

```console runnable
$ wc -c < .git/objects/pack/*.pack
2988

$ git repack -adq

$ ls .git/objects/pack/*.pack
.git/objects/pack/pack-fba7402b09b2f90d0babebde173af955d1782569.pack

$ git verify-pack -s .git/objects/pack/*.idx
non delta: 29 objects
chain length = 1: 10 objects
```

A plain repack of an already-packed repository produces the same pack, down to the name: `git repack` hands the objects to `git pack-objects`, which by default reuses a delta it finds in an existing pack rather than recomputing it. That is a large saving on a big repository and it means a routine repack does not revisit old decisions.

To make it revisit them, force it.

```console runnable
$ git repack -adqf --window=0

$ ls .git/objects/pack/*.pack
.git/objects/pack/pack-0fa65a44cb6b92d783a8b4ddb78e94a082927fba.pack

$ git verify-pack -s .git/objects/pack/*.idx
non delta: 39 objects

$ wc -c < .git/objects/pack/*.pack
3796

$ git cat-file --batch-all-objects --batch-check | wc -l
39

$ git cat-file -p $D | git hash-object --stdin
91f791a7c2f12170467559a4643f16ee66047783
```

`-f` passes `--no-reuse-delta`, and `--window=0` tells the delta search to consider no candidates at all, so every object is stored in full: thirty-nine non-delta objects and no chain lines. The pack grew from 2988 bytes to 3796 — about twenty-seven per cent, on thirty-nine objects of which only ten were deltas. On a real repository, where nearly every blob and tree is deltified against a close relative, the factor is far larger.

The object count did not change and neither did the name of the blob we have been following. Nothing above the object store can tell the difference.

```console runnable
$ git repack -adqf

$ ls .git/objects/pack/*.pack
.git/objects/pack/pack-fba7402b09b2f90d0babebde173af955d1782569.pack

$ git verify-pack -s .git/objects/pack/*.idx
non delta: 29 objects
chain length = 1: 10 objects

$ wc -c < .git/objects/pack/*.pack
2988
```

Forcing it again without `--window=0` restores the delta search, and the result is byte-for-byte the pack we started with — the same name, the same tally, the same size. Packing is deterministic given the same objects, the same options and the same version of Git.

## For comparison, a loose object

```console runnable
$ printf "A loose note.\n" > note.md

$ L=$(git hash-object -w note.md)

$ print $L
4e599d1cf68141d9a5376bff7ff8672ae22f6b95

$ print $L | git cat-file --batch-check="%(objectname) %(objecttype) %(objectsize) %(objectsize:disk) %(deltabase)"
4e599d1cf68141d9a5376bff7ff8672ae22f6b95 blob 14 30 0000000000000000000000000000000000000000

$ git count-objects -v | head -4
count: 1
size: 4
in-pack: 39
packs: 1

$ find .git/objects -type f -name "*" | grep -v pack | head -3
.git/objects/4e/599d1cf68141d9a5376bff7ff8672ae22f6b95
```

A new object written with `git hash-object -w` lands loose: one file under `.git/objects`, in a directory named after the first two characters of its name. Fourteen bytes of content occupy thirty bytes on disk, because a zlib stream has a header and a checksum and there is a floor to how small a compressed file can be. Its delta base is forty zeros, and it always will be: a loose object cannot be a delta, since there is nowhere in its file to say what it is a delta against.

`git count-objects -v` now reports one loose object alongside the thirty-nine packed ones. Getting it into the pack is `git gc` or `git repack`, which [[maintenance-and-integrity]] turns into a scheduled job; getting a pack's objects back out again, and pruning the duplicates that leaves behind, is two lessons from here. The next one builds a pack and its index by hand.

## Practice

```task
id: pack-read-the-store
title: Take the inventory
goal: |
  Work in `~/lab/packs-and-performance/store/book`, a repository whose objects are all in one pack.

  Write four files in the directory above the book:

  - `../total.txt`: the number of objects in the repository;
  - `../types.txt`: the count of objects of each type, one per line as the count then the type name, with no leading spaces;
  - `../files.txt`: the names of the files in `.git/objects/pack`, sorted, with the hexadecimal part of each name replaced by nothing so that only `pack.` and the extension are left;
  - `../loose.txt`: the number of two-character object directories under `.git/objects`.
hints:
  - '`git cat-file --batch-all-objects --batch-check` prints one line per object.'
  - '`sort | uniq -c | sed "s/^ *//"` tallies and trims the padding.'
  - '`sed "s/pack-[0-9a-f]*\./pack./"` does the renaming.'
checks:
  - name: Thirty-nine objects
    run: "cd /home/learner/lab/packs-and-performance/store && cat total.txt"
    expect: "39"
  - name: Evenly split by type
    run: "cd /home/learner/lab/packs-and-performance/store && cat types.txt"
    expect: |
      13 blob
      13 commit
      13 tree
  - name: Three files make a pack
    run: "cd /home/learner/lab/packs-and-performance/store && cat files.txt"
    expect: |
      pack.idx
      pack.pack
      pack.rev
  - name: And nothing is loose
    run: "cd /home/learner/lab/packs-and-performance/store && cat loose.txt"
    expect: "0"
setup: |
  PACK_DIR=/home/learner/lab/packs-and-performance/store
  @include shared/pack-start.sh
solution: |
  cd ~/lab/packs-and-performance/store/book
  git cat-file --batch-all-objects --batch-check | wc -l > ../total.txt
  git cat-file --batch-all-objects --batch-check="%(objecttype)" | sort | uniq -c | sed 's/^ *//' > ../types.txt
  ls .git/objects/pack | sed 's/pack-[0-9a-f]*\./pack./' | sort > ../files.txt
  find .git/objects -type d -name "??" | wc -l > ../loose.txt
  cat ../total.txt ../types.txt ../files.txt ../loose.txt
```

```task
id: pack-find-the-deltas
title: Find the base and the deltas
goal: |
  Work in `~/lab/packs-and-performance/deltas/book`.

  Write four files in the directory above the book, using `git cat-file --batch-check`:

  - `../base.txt`: for the blob `HEAD:ledger.md`, its name, type, size and delta base on one line, separated by single spaces;
  - `../delta.txt`: the same four fields for the blob `HEAD~5:ledger.md`;
  - `../bases.txt`: every delta base in the repository that is not all zeros, sorted, with duplicates removed;
  - `../smaller.txt`: the exit status of a test that the delta blob's size on disk is less than its object size.
hints:
  - 'The format string is `%(objectname) %(objecttype) %(objectsize) %(deltabase)`.'
  - '`git rev-parse HEAD:ledger.md` turns a path into an object name.'
  - '`--batch-all-objects` with a `%(deltabase)` format prints one base per object.'
checks:
  - name: The newest version is the base
    run: "cd /home/learner/lab/packs-and-performance/deltas && cat base.txt"
    expect: "295ce34f0da631a9729e86d2df93536e5771b1db blob 659 0000000000000000000000000000000000000000"
  - name: An older version is a delta against it
    run: "cd /home/learner/lab/packs-and-performance/deltas && cat delta.txt"
    expect: "91f791a7c2f12170467559a4643f16ee66047783 blob 431 295ce34f0da631a9729e86d2df93536e5771b1db"
  - name: Every delta points at that one object
    run: "cd /home/learner/lab/packs-and-performance/deltas && cat bases.txt"
    expect: "295ce34f0da631a9729e86d2df93536e5771b1db"
  - name: And it is stored smaller than it is
    run: "cd /home/learner/lab/packs-and-performance/deltas && cat smaller.txt"
    expect: "0"
setup: |
  PACK_DIR=/home/learner/lab/packs-and-performance/deltas
  @include shared/pack-start.sh
solution: |
  cd ~/lab/packs-and-performance/deltas/book
  F="%(objectname) %(objecttype) %(objectsize) %(deltabase)"
  git rev-parse HEAD:ledger.md | git cat-file --batch-check="$F" > ../base.txt
  D=$(git rev-parse HEAD~5:ledger.md)
  echo "$D" | git cat-file --batch-check="$F" > ../delta.txt
  git cat-file --batch-all-objects --batch-check="%(deltabase)" | grep -v '^0000000000000000000000000000000000000000$' | sort -u > ../bases.txt
  DISK=$(echo "$D" | git cat-file --batch-check="%(objectsize:disk)")
  SIZE=$(git cat-file -s "$D")
  test "$DISK" -lt "$SIZE"
  echo $? > ../smaller.txt
  cat ../base.txt ../delta.txt ../bases.txt ../smaller.txt
```

```task
id: pack-names-survive-repacking
title: Prove the names do not move
goal: |
  Work in `~/lab/packs-and-performance/names/book`. Follow the blob `HEAD~5:ledger.md` through a repack that removes every delta.

  Write four files in the directory above the book:

  - `../idok.txt`: the exit status of a test that printing the blob's content and hashing it again gives back the same object name;
  - `../nodelta.txt`: the output of `git verify-pack -s` after repacking with no delta search at all and no reuse of existing deltas;
  - `../again.txt`: two lines, the exit status of the same re-hashing test after that repack, and the blob's size as `git cat-file -s` reports it;
  - `../total.txt`: two lines, the number of objects in the repository before and after the repack.
hints:
  - '`git cat-file -p <oid> | git hash-object --stdin` re-hashes the content.'
  - 'No delta search is `--window=0`; no reuse is `-f`.'
  - 'Measure the object count before you repack, and again after.'
checks:
  - name: The name holds while packed with deltas
    run: "cd /home/learner/lab/packs-and-performance/names && cat idok.txt"
    expect: "0"
  - name: The forced repack left no deltas
    run: "cd /home/learner/lab/packs-and-performance/names && cat nodelta.txt"
    expect: "non delta: 39 objects"
  - name: And the name and size still hold
    run: "cd /home/learner/lab/packs-and-performance/names && cat again.txt"
    expect: |
      0
      431
  - name: Nothing gained or lost
    run: "cd /home/learner/lab/packs-and-performance/names && cat total.txt"
    expect: |
      39
      39
setup: |
  PACK_DIR=/home/learner/lab/packs-and-performance/names
  @include shared/pack-start.sh
solution: |
  cd ~/lab/packs-and-performance/names/book
  D=$(git rev-parse HEAD~5:ledger.md)
  test "$(git cat-file -p "$D" | git hash-object --stdin)" = "$D"
  echo $? > ../idok.txt
  git cat-file --batch-all-objects --batch-check | wc -l > ../total.txt
  git repack -adqf --window=0
  git verify-pack -s .git/objects/pack/*.idx > ../nodelta.txt
  test "$(git cat-file -p "$D" | git hash-object --stdin)" = "$D"
  echo $? > ../again.txt
  git cat-file -s "$D" >> ../again.txt
  git cat-file --batch-all-objects --batch-check | wc -l >> ../total.txt
  cat ../idok.txt ../nodelta.txt ../again.txt ../total.txt
```

```task
id: pack-reuse-and-force
title: Watch a repack reuse its deltas
goal: |
  Work in `~/lab/packs-and-performance/reuse/book`.

  Record the pack's name and size, run a plain `git repack -adq`, then a forced repack with no delta search, then a forced repack with the search back on. Write four files in the directory above the book:

  - `../same.txt`: the exit status of a test that the pack file's name after the plain repack equals the name before it;
  - `../deltas.txt`: the number of objects with a delta base in the pack built with no delta search;
  - `../grown.txt`: the exit status of a test that the pack with no deltas is larger, in bytes, than the pack with them;
  - `../back.txt`: the exit status of a test that the final forced repack produced a pack of the original name.
hints:
  - '`ls .git/objects/pack/*.pack` gives the name; capture it in a variable before each repack.'
  - '`wc -c` on that captured path gives the size in bytes.'
  - 'Count delta bases with `--batch-all-objects --batch-check="%(deltabase)"` and leave out the all-zero ones.'
checks:
  - name: A plain repack changed nothing
    run: "cd /home/learner/lab/packs-and-performance/reuse && cat same.txt"
    expect: "0"
  - name: No delta search means no deltas
    run: "cd /home/learner/lab/packs-and-performance/reuse && cat deltas.txt"
    expect: "0"
  - name: Which costs space
    run: "cd /home/learner/lab/packs-and-performance/reuse && cat grown.txt"
    expect: "0"
  - name: And packing is reproducible
    run: "cd /home/learner/lab/packs-and-performance/reuse && cat back.txt"
    expect: "0"
setup: |
  PACK_DIR=/home/learner/lab/packs-and-performance/reuse
  @include shared/pack-start.sh
solution: |
  cd ~/lab/packs-and-performance/reuse/book
  FIRST=$(ls .git/objects/pack/*.pack)
  SMALL=$(wc -c < "$FIRST")
  git repack -adq
  test "$(ls .git/objects/pack/*.pack)" = "$FIRST"
  echo $? > ../same.txt
  git repack -adqf --window=0
  git cat-file --batch-all-objects --batch-check="%(deltabase)" | grep -v '^0000000000000000000000000000000000000000$' | wc -l > ../deltas.txt
  BIG=$(wc -c < "$(ls .git/objects/pack/*.pack)")
  test "$BIG" -gt "$SMALL"
  echo $? > ../grown.txt
  git repack -adqf
  test "$(ls .git/objects/pack/*.pack)" = "$FIRST"
  echo $? > ../back.txt
  cat ../same.txt ../deltas.txt ../grown.txt ../back.txt
```

## Check yourself

```quiz
id: pack-delta-size-column
question: "A line of `git verify-pack -v` reads `blob 7 18 2284 1 <base>`. How big is that blob?"
options:
  - id: a
    text: "Unknown from this line — 7 is the size of the delta data; ask `git cat-file -s` for the object's size"
    correct: true
  - id: b
    text: "Seven bytes, with 18 bytes of overhead in the pack"
  - id: c
    text: "Eighteen bytes, since that is its size in the packfile"
  - id: d
    text: "Two thousand two hundred and eighty-four bytes, the offset being the size"
explanation: |
  For a delta object the third column is the size of the delta instructions and the fourth is those instructions compressed in the pack. The object's real size — the number that went into its hash — is not on the line at all. `git cat-file -s` reports it, and `git cat-file --batch-check` can print `%(objectsize)` and `%(objectsize:disk)` side by side, which is the clearer way to ask.
```

```quiz
id: pack-delta-direction
question: "Successive versions of one file are packed. Which one is most likely stored in full?"
options:
  - id: a
    text: "The newest, with older versions stored as deltas against it"
    correct: true
  - id: b
    text: "The oldest, with each later version a delta against the one before"
  - id: c
    text: "The smallest, since it makes the shortest base"
  - id: d
    text: "Whichever was committed first in the pack's object order"
explanation: |
  Git prefers newer objects as bases, so the versions commands reach for constantly — the current content of the working tree — are a single inflate, while the historical ones walk a chain. It also tends to make the larger object the base, because a delta that trims a base is shorter than one that appends to it. Both effects point the same way for a file that grows over time.
```

```quiz
id: pack-repack-reuse
question: "`git repack -adq --window=0` on an already-packed repository leaves the deltas in place. Why?"
options:
  - id: a
    text: "Existing deltas are reused unless `-f` is given, so the window setting never applied"
    correct: true
  - id: b
    text: "`--window=0` means an unlimited window, not an empty one"
  - id: c
    text: "`-d` prevents any change to delta representation"
  - id: d
    text: "Because the pack was already optimal, so Git skipped the work"
explanation: |
  `git pack-objects` reuses a delta it finds in an existing pack instead of searching for a new one, which is why routine repacking is cheap. The delta search options only apply to objects it has to deltify from scratch. `-f`, which passes `--no-reuse-delta`, is what makes a repack reconsider every object — and it is correspondingly expensive on a large repository.
```

```quiz
id: pack-loose-cannot-delta
question: "Why is a loose object's `%(deltabase)` always forty zeros?"
options:
  - id: a
    text: "A loose object is a complete compressed object in its own file, with nowhere to record a base"
    correct: true
  - id: b
    text: "Because loose objects are always smaller than the delta threshold"
  - id: c
    text: "Because Git computes delta bases only when running `git gc`"
  - id: d
    text: "Because the delta base is stored in the index file, which loose objects share"
explanation: |
  Delta representation is a property of the pack format: the pack entry's header says this object is a delta and names or offsets its base, and the index makes both findable. A loose object's file holds a type, a length and the content, compressed — there is no field for a base and no index to resolve one. That is the second reason packs exist, after the file-count problem.
```
