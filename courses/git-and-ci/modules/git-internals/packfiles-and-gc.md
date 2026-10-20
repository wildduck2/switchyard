---
id: packfiles-and-gc
title: "Packfiles and garbage collection"
summary: "A hundred and twenty-four loose files holding four hundred and ninety-six kilobytes become one packfile of thirteen, and this lesson watches it happen with `git count-objects -v` on both sides. Then it opens the pack with `git show-index` and `git verify-pack -v` to see deltas, chain lengths and offsets, and finds out what `git gc` does about an unreachable commit — which is nothing at all, until the reflog that still names it is expired."
minutes: 90
objectives:
  - "Read loose and packed counts from `git count-objects -v` and `-vH`"
  - "Run `git gc` and account for the difference in files, objects and bytes"
  - "Name the three files of a pack and what each is for"
  - "List a pack's contents with `git show-index` and `git verify-pack -v`"
  - "Read delta chain lengths, and compare `%(objectsize)` with `%(objectsize:disk)`"
  - "Find unreachable objects with `git fsck --unreachable --no-reflogs`"
  - "Explain why `git gc --prune=now` keeps an object the reflog still names"
  - "Expire unreachable reflog entries with `git reflog expire --expire-unreachable=now --all`"
sources:
  - title: "git-gc(1)"
    url: https://git-scm.com/docs/git-gc
  - title: "git-verify-pack(1)"
    url: https://git-scm.com/docs/git-verify-pack
  - title: "Git Internals — Packfiles (Pro Git, chapter 10.4)"
    url: https://git-scm.com/book/en/v2/Git-Internals-Packfiles
resources:
  - title: "git-count-objects(1)"
    url: https://git-scm.com/docs/git-count-objects
    kind: reference
    note: "What each line of the `-v` output counts."
  - title: "git-reflog(1)"
    url: https://git-scm.com/docs/git-reflog
    kind: reference
    note: "`expire`, and the two different expiry windows it applies."
---

## A file each is fine until it is not

Every object Git writes starts life as its own file: one zlib-compressed file per blob, tree, commit and tag, named after its hash. That format is simple, it is safe against concurrent writers, and it is hopeless at scale — a file system block each for objects that are often a few dozen bytes, and no sharing at all between forty versions of the same file.

The fix is the **packfile**: many objects in one file, with the ones that resemble each other stored as deltas against a chosen base. `git gc` is the command that makes one, along with the other housekeeping a repository wants.

The lab is a repository with forty commits, one file that grew a line at a time, and nothing packed yet.

```console runnable
$ git log --oneline | wc -l
40

$ git count-objects -v
count: 124
size: 496
in-pack: 0
packs: 0
size-pack: 0
prune-packable: 0
garbage: 0
size-garbage: 0

$ du -sh .git/objects
916K	.git/objects
```

A hundred and twenty-four objects, four hundred and ninety-six kilobytes by Git's own count, and nine hundred and sixteen on the disk — the difference is the file system rounding every object up to a block.

## What loose storage looks like

```console runnable
$ ls .git/objects | head -5
01
02
03
04
06

$ find .git/objects -type f | wc -l
124

$ find .git/objects -type f | head -3
.git/objects/56/c2b16b328962cbb569a6dd8a29c6bc8a0ed964
.git/objects/56/9f52b4922f06b1a8a878c558ec1c5c9f3ec6fa
.git/objects/c6/75391d23472fe7ffb8dac09511ff3b844f0aaf

$ git count-objects -vH
count: 124
size: 496.00 KiB
in-pack: 0
packs: 0
size-pack: 0 bytes
prune-packable: 0
garbage: 0
size-garbage: 0 bytes
```

The two-character directories are the first byte of each object's name, and the files inside are the other thirty-eight characters, exactly as the objects lesson described when it decompressed one. A hundred and twenty-four files, and `-vH` says they come to 496.00 KiB.

The numbers are worth holding on to: `count` is the number of loose objects, `size` is the space they occupy, and `in-pack`, `packs` and `size-pack` are all zero because nothing has been packed.

## Packing it

```console runnable
$ git gc

$ git count-objects -vH
count: 0
size: 0 bytes
in-pack: 124
packs: 1
size-pack: 13.37 KiB
prune-packable: 0
garbage: 0
size-garbage: 0 bytes

$ du -sh .git/objects
44K	.git/objects
```

Nothing is printed, and everything has moved. `count` is zero, all one hundred and twenty-four objects are `in-pack`, there is one pack, and it is **13.37 KiB** — against 496.00 KiB loose. The directory on disk went from 916K to 44K.

Nothing was lost to get that. Every object is still there, byte for byte; it is stored differently.

## The three files of a pack

```console runnable
$ ls -l .git/objects/pack/
total 24
-r--r--r-- 1 learner learner 4544 Oct 20 16:32 pack-6d73440cbf4b5c317a04ba09107722ea6c3b46c7.idx
-r--r--r-- 1 learner learner 9147 Oct 20 16:32 pack-6d73440cbf4b5c317a04ba09107722ea6c3b46c7.pack
-r--r--r-- 1 learner learner  548 Oct 20 16:32 pack-6d73440cbf4b5c317a04ba09107722ea6c3b46c7.rev

$ ls .git/objects/info/
commit-graph
packs

$ find .git/objects -type d | wc -l
3
```

A pack is three files that share a name:

- **`.pack`** holds the objects themselves, in the order the packer chose;
- **`.idx`** is the index: a sorted table from object name to offset in the pack, so a lookup is a binary search rather than a scan;
- **`.rev`** is the reverse: from pack position back to object name, which is what makes "what is at this offset" fast.

The name after `pack-` is a hash of the pack's contents, so yours will not be the one shown here — and running `git gc` twice on the same repository does not even produce the same name twice, for a reason the next few blocks make clear.

`.git/objects/info/` also gained a `commit-graph`, because `git gc` writes one, and the two-character directories are gone: three directories left, for `pack`, `info` and `objects` itself.

## Reading the index

```console runnable
$ git show-index < .git/objects/pack/*.idx | head -3
6915 018c646df0fe15f705f8b31d56976d4246ab4495 (13de7130)
1589 027dece2064e5a7fd499f8fa8a82f539ee1c837b (25b897bc)
6438 02a3f03c329ab63a50c5a08742efd6cce8631cce (05739542)

$ git show-index < .git/objects/pack/*.idx | wc -l
124
```

`git show-index` prints the index as a table: the offset into the packfile, the object's name, and the CRC of its packed data. A hundred and twenty-four rows, sorted by object name — which is what makes a lookup cheap, and why the `.idx` is a third the size of the `.pack` here.

## Reading the pack

```console runnable
$ git verify-pack -v .git/objects/pack/*.idx | head -6
941601938d70f487c28027f8096f9f59d9b9a4a0 commit 229 158 12
7310826fd0fe0af45a741aca20ee3bd2e778dc7b commit 229 158 170
6844a5c7c8dff449cc349aa99a24cb7e2b829027 commit 229 158 328
466dd691df392cf1f9c596b2a6ec3a2d86090d3c commit 229 159 486
bc64135044c30e07ba51f1f2286e409b28344a60 commit 229 157 645
bbc2b3b23ef3a986165110bb54e260b08bc8aadb commit 229 157 802
```

`git verify-pack -v` prints a row per object: name, type, the object's real size, the number of bytes it occupies in the pack, and its offset. For these commits the two sizes are close — 229 bytes of commit stored in about 158 — because a commit is short text with nothing to delta against.

```console runnable
$ git verify-pack -v .git/objects/pack/*.idx | tail -5
non delta: 48 objects
chain length = 1: 50 objects
chain length = 2: 25 objects
chain length = 3: 1 object
.git/objects/pack/pack-6d73440cbf4b5c317a04ba09107722ea6c3b46c7.pack: ok
```

The last lines are the shape of the pack. Forty-eight objects are stored whole; fifty are a delta against one of those; twenty-five are a delta against a delta; one is three deep. A delta chain of length three means reconstructing that object costs reading four things.

Run `git gc` again and these numbers move by one or two. The packer searches a window of candidate bases, and the search is split across threads, so which object ends up as whose base depends on timing. The *contents* are fixed by their hashes; the *packing* is a heuristic, and two runs are allowed to disagree.

## What a delta actually saves

```console runnable
$ git cat-file --batch-all-objects --batch-check='%(objecttype) %(objectsize) %(objectsize:disk) %(deltabase)' | grep '^blob' | sort -k2 -n -r | head -4
blob 2184 165 0000000000000000000000000000000000000000
blob 2128 18 67d939351fcb1419b67548b593e6b483784772f4
blob 2072 18 67d939351fcb1419b67548b593e6b483784772f4
blob 2016 18 67d939351fcb1419b67548b593e6b483784772f4
```

`%(objectsize)` is the object's real size; `%(objectsize:disk)` is what it takes in the pack; `%(deltabase)` is the object it was stored against, or forty zeroes for one stored whole.

The largest blob — the final version of the file, 2184 bytes — is stored whole in 165 bytes, which is ordinary zlib compression. The version before it is 2128 bytes and takes **eighteen**, because it is stored as "the big one, minus the last line". That is the entire trick, and it is why a repository's history of a text file costs so much less than the sum of its versions.

Note the direction: the newest version is the base, and the older ones are deltas against it. Git prefers it that way because recent objects are read most often, and reading a base is cheaper than walking a chain. [[packs-and-performance]] is where that preference becomes a setting.

## Objects nobody points at

```console runnable
$ git fsck --unreachable

$ git fsck --unreachable --no-reflogs
unreachable tree 57fba67266632431fb4dcc1c4f10c65bd3e8517c
unreachable blob 6921c44db16f1c8b89523dff0ef232d452eeb9dd
unreachable commit af5a9e33c6dc699906f9f07ad18a8efda12184a5

$ git cat-file -t af5a9e3
commit

$ git cat-file -s af5a9e3
219
```

`git fsck --unreachable` prints nothing, which is already the lesson: by default `git fsck` treats reflog entries as reachable, and the deleted branch's commit is named by the HEAD reflog.

`--no-reflogs` asks the stricter question, and there they are: a commit, its tree, and the one blob that was only ever on that branch. The commit is readable, it has a type and a size, and it is sitting in the pack we just made — `git gc` packed it along with everything else.

## Pruning, and why it does nothing yet

```console runnable
$ git gc --prune=now

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 124
packs: 1

$ git cat-file -t af5a9e3
commit
```

`git gc --prune=now` says "drop unreachable objects immediately, no grace period". It ran, and the count did not move: still one hundred and twenty-four objects, and the commit still has a type.

That is not a bug. The reflog names it, the reflog is part of reachability, and `gc` will not delete something a reflog entry points at. The default reflog expiry windows are ninety days for reachable entries and thirty for unreachable ones, so a commit you orphaned this morning survives `git gc --prune=now` this afternoon — a safety net [[undo-and-recovery]] depends on completely.

## Expiring the reflog first

```console runnable
$ git reflog expire --expire-unreachable=now --all

$ git gc --prune=now

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 121
packs: 1

$ git cat-file -t af5a9e3
fatal: Not a valid object name af5a9e3
```

`git reflog expire --expire-unreachable=now --all` drops the reflog entries that point at objects nothing else reaches. Now `git gc --prune=now` has nothing holding the commit, and it goes: **121** objects in the pack instead of 124 — the commit, its tree and its blob — and `git cat-file -t` fails with exit status 128.

Those two commands together are the real "delete it" button, and they are irreversible in a way almost nothing else in Git is. [[maintenance-and-integrity]] is where to put them on a schedule; this lesson is where to learn not to type them casually.

## Loose again, immediately

```console runnable
$ printf "The orchard is quiet.\n" > orchard.md

$ git add orchard.md

$ GIT_AUTHOR_DATE=2026-10-02T07:00:00+00:00 GIT_COMMITTER_DATE=2026-10-02T07:00:00+00:00 git commit -q -m "book: the orchard"

$ git count-objects -v | head -4
count: 3
size: 12
in-pack: 121
packs: 1

$ find .git/objects -type f -path "*/??/*" | wc -l
3
```

One commit, and there are three loose objects: a blob, a tree and the commit. Git did not touch the pack — appending to a packfile would mean rewriting its index, and the index is what makes the pack fast — so new work is always loose first.

This is the steady state of a working repository: one or more packs holding the history, and a handful of loose objects on top from the last few minutes of work. `git gc --auto`, which runs behind `git commit` and friends, counts those loose objects and only packs when there are enough of them.

```console runnable
$ git gc

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 124
packs: 1

$ ls .git/objects/pack/*.pack
.git/objects/pack/pack-14445075782950900cb865e91c6e46f524a9add9.pack
```

Packing again folds the three into the pack: 124 objects — the 121 that survived the prune plus the three new ones — and a new pack name, because it is a different pack.

## Where that leaves us

```console runnable
$ git count-objects -vH
count: 0
size: 0 bytes
in-pack: 124
packs: 1
size-pack: 13.30 KiB
prune-packable: 0
garbage: 0
size-garbage: 0 bytes

$ du -sh .git/objects
44K	.git/objects

$ git log --oneline | wc -l
41
```

Forty-one commits, one pack, no loose objects, and 44K on disk for a repository whose objects came to 916K unpacked.

Two ideas are worth taking away. First, `git gc` is not a cleanup of damage — a repository is not broken for having loose objects, and packing is a storage decision, not a repair. Second, nothing here changed a single object: every hash in this lesson is the same hash it was at the start, because an object's name is its contents and packing only changes where the bytes live.

## Practice

```task
id: pack-pack-the-loose-objects
title: Pack a repository and account for it
goal: |
  Work in `~/lab/git-internals/pack-gc/book`, which has never been packed.

  Write the number of loose objects, as `git count-objects -v` reports it, into `~/lab/git-internals/pack-gc/before.txt` — the number alone, no label. Then pack the repository.
hints:
  - '`git count-objects -v` prints `count: <n>` on its first line.'
  - '`cut -d" " -f2` or `awk` will get the number out of it.'
  - 'One command does the packing, and it is the housekeeping one.'
checks:
  - name: The before count was recorded
    run: "cd /home/learner/lab/git-internals/pack-gc && cat before.txt"
    expect: "124"
  - name: No loose objects are left
    run: "cd /home/learner/lab/git-internals/pack-gc/book && git count-objects -v | sed -n 1p"
    expect: "count: 0"
  - name: All of them are in the pack
    run: "cd /home/learner/lab/git-internals/pack-gc/book && git count-objects -v | sed -n 3p"
    expect: "in-pack: 124"
  - name: And there is exactly one pack file
    run: "cd /home/learner/lab/git-internals/pack-gc/book && ls .git/objects/pack/*.pack | wc -l"
    expect: "1"
setup: |
  PACK_DIR=/home/learner/lab/git-internals/pack-gc
  @include shared/pack-start.sh
solution: |
  cd ~/lab/git-internals/pack-gc/book
  git count-objects -v
  git count-objects -v | sed -n 1p | cut -d' ' -f2 > ../before.txt
  git gc
  git count-objects -v
```

```task
id: pack-read-the-pack
title: Read the pack without asking Git for a count
goal: |
  Work in `~/lab/git-internals/pack-read/book`, which has one pack.

  Using the pack's own index and contents — not `git count-objects` — write three files into `~/lab/git-internals/pack-read`: `objects.txt` with the number of objects the pack holds, `commits.txt` with how many of them are commits, and `packname.txt` with the pack's name, meaning the `pack-<hash>` part with no directory and no extension.
hints:
  - '`git show-index` reads an index file on standard input and prints a row per object.'
  - '`git verify-pack -v` prints the type of each object in the second column.'
  - '`basename` with a suffix argument trims both ends of a path.'
checks:
  - name: The object count came out right
    run: "cd /home/learner/lab/git-internals/pack-read && cat objects.txt"
    expect: "124"
  - name: And the commit count
    run: "cd /home/learner/lab/git-internals/pack-read && cat commits.txt"
    expect: "41"
  - name: The name points at a real index file
    run: "cd /home/learner/lab/git-internals/pack-read/book && test -f \".git/objects/pack/$(cat ../packname.txt).idx\" && echo found"
    expect: "found"
  - name: And at the packfile beside it
    run: "cd /home/learner/lab/git-internals/pack-read/book && test -f \".git/objects/pack/$(cat ../packname.txt).pack\" && echo found"
    expect: "found"
setup: |
  PACK_DIR=/home/learner/lab/git-internals/pack-read
  PACK_STAGE=packed
  @include shared/pack-start.sh
solution: |
  cd ~/lab/git-internals/pack-read/book
  cat .git/objects/pack/*.idx | git show-index | wc -l > ../objects.txt
  git verify-pack -v .git/objects/pack/*.idx | grep -c ' commit ' > ../commits.txt
  basename .git/objects/pack/*.idx .idx > ../packname.txt
  cat ../objects.txt ../commits.txt ../packname.txt
```

```task
id: pack-prune-the-unreachable
title: Make the repository forget a commit
goal: |
  Work in `~/lab/git-internals/pack-prune/book`. The commit `af5a9e33c6dc699906f9f07ad18a8efda12184a5` was on a branch that was deleted, and nothing reaches it any more — except the reflog.

  Remove it from the repository for good, together with the tree and blob that only it used, and leave the forty commits of real history alone.
hints:
  - 'Pruning will not touch an object a reflog entry still names.'
  - '`git reflog expire` takes `--expire-unreachable` and `--all`.'
  - 'Then pruning needs to be told not to wait: `--prune=now`.'
checks:
  - name: The commit is gone
    run: "cd /home/learner/lab/git-internals/pack-prune/book && git cat-file -t af5a9e33c6dc699906f9f07ad18a8efda12184a5 2>/dev/null || echo gone"
    expect: "gone"
  - name: Three objects fewer
    run: "cd /home/learner/lab/git-internals/pack-prune/book && git count-objects -v | sed -n 3p"
    expect: "in-pack: 121"
  - name: Nothing unreachable is left
    run: "cd /home/learner/lab/git-internals/pack-prune/book && git fsck --unreachable --no-reflogs | wc -l"
    expect: "0"
  - name: The history is untouched
    run: "cd /home/learner/lab/git-internals/pack-prune/book && git cat-file -e af5a9e33c6dc699906f9f07ad18a8efda12184a5 2>/dev/null || git log --oneline | wc -l"
    expect: "40"
setup: |
  PACK_DIR=/home/learner/lab/git-internals/pack-prune
  PACK_STAGE=packed
  @include shared/pack-start.sh
solution: |
  cd ~/lab/git-internals/pack-prune/book
  git fsck --unreachable --no-reflogs
  git reflog expire --expire-unreachable=now --all
  git gc --prune=now
  git count-objects -v
  git fsck --unreachable --no-reflogs
```

```task
id: pack-loose-then-packed-again
title: Watch a commit land loose, then pack it
goal: |
  Work in `~/lab/git-internals/pack-again/book`, which has one pack and no loose objects.

  Create a file `orchard.md` holding the single line `The orchard is quiet.` and commit it with the message `book: the orchard`. Record the loose object count straight after the commit — the number alone — in `~/lab/git-internals/pack-again/loose.txt`. Then pack the repository again.
hints:
  - 'A commit writes a blob, a tree and the commit itself.'
  - 'Record the count before you pack, or it will be zero.'
  - 'The final object count is the old one plus those three.'
checks:
  - name: Three objects landed loose
    run: "cd /home/learner/lab/git-internals/pack-again && cat loose.txt"
    expect: "3"
  - name: The commit is there with its message
    run: "cd /home/learner/lab/git-internals/pack-again/book && git log -1 --format=%s"
    expect: "book: the orchard"
  - name: Nothing is loose any more
    run: "cd /home/learner/lab/git-internals/pack-again/book && git cat-file -e HEAD:orchard.md && git count-objects -v | sed -n 1p"
    expect: "count: 0"
  - name: And the pack grew by three
    run: "cd /home/learner/lab/git-internals/pack-again/book && git count-objects -v | sed -n 3p"
    expect: "in-pack: 127"
setup: |
  PACK_DIR=/home/learner/lab/git-internals/pack-again
  PACK_STAGE=packed
  @include shared/pack-start.sh
solution: |
  cd ~/lab/git-internals/pack-again/book
  printf 'The orchard is quiet.\n' > orchard.md
  git add orchard.md
  git commit -q -m 'book: the orchard'
  git count-objects -v | sed -n 1p | cut -d' ' -f2 > ../loose.txt
  git gc
  git count-objects -v
```

## Check yourself

```quiz
id: pack-what-gc-changes
question: "After `git gc`, every object name in the repository is still the same. Why?"
options:
  - id: a
    text: "An object's name is the hash of its contents, and packing changes only where and how the bytes are stored"
    correct: true
  - id: b
    text: "`git gc` rewrites the names but keeps a translation table in the `.idx` file"
  - id: c
    text: "Only unreferenced objects are renamed during packing"
  - id: d
    text: "The names change, but `git rev-parse` hides it by reading the `.rev` file"
explanation: |
  Storage and identity are separate. The name is computed from the object's type, length and content, and a packed object has the same type, length and content as it did loose — it just lives at an offset inside a bigger file, possibly as a delta that has to be reconstructed first. Nothing above the object store can tell the difference, which is exactly why the format can change.
```

```quiz
id: pack-prune-now-did-nothing
question: "You orphan a commit, run `git gc --prune=now`, and `git cat-file -t` still reports it. What is holding it?"
options:
  - id: a
    text: "A reflog entry still names it, and reflog entries count as reachable"
    correct: true
  - id: b
    text: "`--prune=now` only applies to loose objects, and this one is packed"
  - id: c
    text: "The commit is still in the index"
  - id: d
    text: "Pruning is asynchronous; the object disappears on the next `git gc`"
explanation: |
  Reachability for garbage collection includes the reflogs, which is the whole point of them: they are the record of where your branches have been, and they keep the objects alive long enough for you to change your mind. `git reflog expire --expire-unreachable=now --all` removes that hold, and only then does pruning have anything to do.
```

```quiz
id: pack-delta-direction
question: "A file's newest version is stored whole in the pack and the older ones as deltas against it. Why that way round?"
options:
  - id: a
    text: "Recent objects are read most often, and reading a stored-whole object is cheaper than walking a delta chain"
    correct: true
  - id: b
    text: "A delta can only describe removing content, never adding it"
  - id: c
    text: "Older objects are more likely to be pruned, so they are stored cheaply"
  - id: d
    text: "The pack format requires objects in reverse chronological order"
explanation: |
  Deltas work in either direction; the packer chooses. It biases towards making recent objects the bases because checkouts, diffs and logs touch the tip of the history far more than its beginning, and every link in a chain is another object to read and apply. `git verify-pack -v`'s chain length histogram is where you see how deep that got.
```

```quiz
id: pack-two-runs-two-packs
question: "`git gc` run twice on the same repository produces packs with different names and slightly different chain histograms. What does that tell you?"
options:
  - id: a
    text: "Delta selection is a heuristic search, split across threads, so the packing is not reproducible even though the objects are identical"
    correct: true
  - id: b
    text: "The second run included objects the first one missed"
  - id: c
    text: "The pack name includes a timestamp"
  - id: d
    text: "The repository is corrupt; identical input must give an identical pack"
explanation: |
  The packer sorts objects by type, path and size, then searches a window of nearby candidates for a good base — and it does that search in parallel, so which candidate wins can depend on thread timing. The result is always correct and always the same set of objects; the bytes are just arranged differently, and the pack's name, being a hash of those bytes, follows.
```
