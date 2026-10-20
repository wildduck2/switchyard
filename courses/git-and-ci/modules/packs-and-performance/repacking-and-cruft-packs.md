---
id: repacking-and-cruft-packs
title: "Repacking and cruft packs"
summary: "A repack has to decide what to do with objects no ref reaches. The three answers — drop them, write them out loose, or put them in a cruft pack with their timestamps — behave very differently, and this lesson runs all three over copies of the same repository, then adds a reachability bitmap to the survivor."
minutes: 90
objectives:
  - "Find unreachable objects with `git fsck --unreachable` and count them against the reachable set"
  - "Run `git repack -ad` and see that unreachable objects are deleted with the old pack"
  - "Run `git repack -Ad` and see them written out as loose objects instead"
  - "Explain why exploding unreachable objects loose resets their age"
  - "Run `git repack --cruft -d` and identify the cruft pack by its `.mtimes` file"
  - "Read what a cruft pack holds with `git show-index` and `git cat-file --batch-check`"
  - "Expire cruft with `git repack --cruft --cruft-expiration=<when> -d`"
  - "Write a reachability bitmap with `git repack -b` and check it with `git rev-list --test-bitmap`"
  - "Explain what a bitmap stores and which operations it accelerates"
  - "Compare the resulting object stores side by side"
sources:
  - title: "git-repack(1)"
    url: https://git-scm.com/docs/git-repack
  - title: "git-gc(1)"
    url: https://git-scm.com/docs/git-gc
  - title: "git-rev-list(1)"
    url: https://git-scm.com/docs/git-rev-list
resources:
  - title: "cruft packs"
    url: https://git-scm.com/docs/cruft-packs
    kind: reference
    note: "The format of the `.mtimes` file and the reasoning behind it."
  - title: "bitmap-format"
    url: https://git-scm.com/docs/bitmap-format
    kind: reference
    note: "What a `.bitmap` file contains, for the lesson after next."
---

## A repository with something to lose

The fixture for this lesson has history and leftovers. Five commits on `main`, then a `draft` branch with two commits of its own, then an amended commit — and the whole lot was packed while every object was still reachable, before the branch was deleted and the reflogs cleared.

```console runnable
$ git log --oneline
efe64d0 book: the mill
389d7d4 ledger: day 4
5b06823 ledger: day 3
31d04cb ledger: day 2
62926de ledger: day 1
88dbabf ledger: open the book

$ git count-objects -v
count: 0
size: 0
in-pack: 27
packs: 1
size-pack: 3
prune-packable: 0
garbage: 0
size-garbage: 0

$ git rev-list --objects --all | wc -l
18

$ git cat-file --batch-all-objects --batch-check | wc -l
27
```

Six commits of history, twenty-seven objects in the pack, and `git rev-list --objects --all` can only find eighteen of them. The other nine are in the pack and nothing points at them.

```console runnable
$ git fsck --unreachable
unreachable commit 80497372a528c293fa33e0c65fa6470c5aabbf91
unreachable blob 85f0f4edc8663b70bcf5f74d4c2e370670d880d8
unreachable blob d5fc212655efef07e5e4f114dfc94b5201c919a2
unreachable commit d7bd4c6224fa618780789495c79b2087136d7f13
unreachable tree 5a518f24ff8307a656509ec31a768cf85d1d0535
unreachable commit e20e172e007524bd4e6d42c8d2f791d123e88cbb
unreachable blob 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c
unreachable tree e5115f64c73614737b949bf741c4474a170b724b
unreachable tree 799739e3d191e615a78392ed84a82161721997a3

$ git fsck --unreachable | wc -l
9

$ U=$(git fsck --unreachable | grep commit | head -1 | cut -d" " -f3)

$ git log -1 --format="%h %s" $U
8049737 draft: a note
```

`git fsck --unreachable` names them: three commits, three trees, three blobs, which is the deleted branch's two commits plus the commit the amend replaced. The first of them still prints as a perfectly ordinary commit. Nothing is wrong with these objects; they are simply not in anybody's history any more, and the question every repack has to answer is what to do about that.

Three answers, three copies of the repository.

```console runnable
$ cd ..

$ cp -r yard plain

$ cp -r yard kept

$ cp -r yard crufty

$ cp -r yard expired

$ cp -r yard bitmapped

$ ls
bitmapped
crufty
expired
kept
plain
yard
```

## Answer one: drop them

```console runnable
$ cd plain

$ git repack -adq

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 18
packs: 1

$ git fsck --unreachable | wc -l
0

$ git cat-file -t $U; print "status $?"
fatal: git cat-file: could not get object info
status 128

$ git log --oneline | wc -l
6
```

`-a` means pack everything into a single pack and `-d` means delete the packs that made redundant. Together they are destructive to anything unreachable: the new pack is built by walking the refs, so the nine leftovers are not copied into it, and then the pack that did hold them is deleted. Twenty-seven objects become eighteen, `git fsck` has nothing to report, and the commit that was there a moment ago cannot be read at all.

No expiry window, no second chance. This is why `git gc` does not run `git repack -ad`: an object that became unreachable thirty seconds ago might be the work of a command that is still running, or of a user who is about to realise their mistake and reach for the recoveries in [[undo-and-recovery]].

## Answer two: write them out loose

```console runnable
$ cd ../kept

$ git repack -Adq

$ git count-objects -v | head -6
count: 9
size: 36
in-pack: 18
packs: 1
size-pack: 2
prune-packable: 0

$ git fsck --unreachable | wc -l
9

$ git cat-file -t $U; print "status $?"
commit
status 0

$ find .git/objects/?? -type f -newermt "-2 minutes" | wc -l
9
```

`-A` differs from `-a` in exactly one way: unreachable objects are not dropped but written out as loose files. The count tells the story — eighteen packed, nine loose, every one of the nine still readable and still listed by `git fsck`.

That is the safe answer, and it was the only safe answer for years, but it has two costs. The obvious one is disk and inodes: nine loose objects take thirty-six kibibytes where the whole pack takes two, and a repository with a million unreachable objects produces a million files. The subtle one is age. Every one of those files was written just now, which is what the `find` shows, so their modification times all say today — and `git prune`, which is the command that eventually removes them, decides what to delete by modification time. Exploding an unreachable object loose therefore restarts its two-week clock, every time you repack.

## Answer three: a cruft pack

```console runnable
$ cd ../crufty

$ git repack --cruft -d

$ git count-objects -v | head -6
count: 0
size: 0
in-pack: 27
packs: 2
size-pack: 5
prune-packable: 0

$ ls .git/objects/pack
pack-5e1d2dc1c2f6a1e31940d692b2211ca780b62ea8.idx
pack-5e1d2dc1c2f6a1e31940d692b2211ca780b62ea8.mtimes
pack-5e1d2dc1c2f6a1e31940d692b2211ca780b62ea8.pack
pack-5e1d2dc1c2f6a1e31940d692b2211ca780b62ea8.rev
pack-9599a81e2907b8e29824bdad6077333b7eea3512.idx
pack-9599a81e2907b8e29824bdad6077333b7eea3512.pack
pack-9599a81e2907b8e29824bdad6077333b7eea3512.rev

$ git cat-file -t $U; print "status $?"
commit
status 0
```

`--cruft` writes the unreachable objects into a pack of their own, and `git count-objects -v` shows the result: nothing loose, twenty-seven objects, two packs. The second pack is identifiable by a file no other pack has.

```console runnable
$ M=$(ls .git/objects/pack/*.mtimes)

$ wc -c < $M
88

$ git show-index < ${M%.mtimes}.idx | wc -l
9

$ git show-index < ${M%.mtimes}.idx | cut -d" " -f2 | git cat-file --batch-check="%(objecttype)" | sort | uniq -c | sed "s/^ *//"
3 blob
3 commit
3 tree
```

The `.mtimes` file is what makes a cruft pack a cruft pack. Eighty-eight bytes here to record nine timestamps: a short header, a four-byte epoch second for every object in the pack, and trailing checksums. That is the age information a loose file carries in its own metadata and a pack normally throws away, and keeping it is the whole point — unreachable objects can now live in a pack, cheaply, without their clock being reset every time maintenance runs.

The cruft pack holds exactly the nine objects `git fsck` named, in their original three-and-three-and-three proportions.

```console runnable
$ cd ../expired

$ git repack --cruft --cruft-expiration=now -d

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 18
packs: 1

$ ls .git/objects/pack
pack-9599a81e2907b8e29824bdad6077333b7eea3512.idx
pack-9599a81e2907b8e29824bdad6077333b7eea3512.pack
pack-9599a81e2907b8e29824bdad6077333b7eea3512.rev

$ git cat-file -t $U; print "status $?"
fatal: git cat-file: could not get object info
status 128
```

`--cruft-expiration` sets the cutoff. Anything older than the given moment is not carried into the new cruft pack, and `now` means everything, so this one command does what `git gc --prune=now` does: the nine objects go, the repository drops to eighteen, and the cruft pack is deleted rather than rewritten empty.

This is the modern default. The `git gc` manual states plainly that `--cruft` is on by default, so an ordinary `git gc` — the scheduled maintenance of [[maintenance-and-integrity]] — already behaves this way: reachable objects into the main pack, unreachable ones into a cruft pack with their timestamps, and anything older than `gc.pruneExpire` — two weeks unless you change it — dropped on the way.

## A bitmap for the survivor

```console runnable
$ cd ../bitmapped

$ git repack -adbq

$ ls .git/objects/pack
pack-9599a81e2907b8e29824bdad6077333b7eea3512.bitmap
pack-9599a81e2907b8e29824bdad6077333b7eea3512.idx
pack-9599a81e2907b8e29824bdad6077333b7eea3512.pack
pack-9599a81e2907b8e29824bdad6077333b7eea3512.rev

$ git rev-list --test-bitmap HEAD
Bitmap v1 test (6 entries loaded, 6 total)
Found bitmap for 'efe64d0701abd1333438833457a74dd5dd11d800'. 64 bits / 699a0cbb checksum
Located via pack '9599a81e2907b8e29824bdad6077333b7eea3512'.
Verifying bitmap entries: 100% (18/18), done.
OK!

$ git rev-list --count --all
6

$ git rev-list --count --objects --all
18
```

`-b`, spelled out as `--write-bitmap-index`, writes a `.bitmap` file beside the pack. For a selection of commits, it stores the complete set of objects reachable from each one as a bit per object in the pack, so answering *which objects does this commit need* becomes a bitmap lookup and some OR and AND-NOT operations instead of a walk through every commit and tree.

`git rev-list --test-bitmap` prints its whole report on standard error: six commits have an entry in this bitmap, `HEAD` is one of them, its bitmap is sixty-four bits wide — eighteen objects rounded up to a word — and verifying every entry against a real traversal gives `OK!`.

On eighteen objects none of this saves measurable time; the traversal it replaces takes microseconds. It matters where the same traversal is run constantly over millions of objects: a server computing what to send for every clone and fetch, which is the case bitmaps were written for. The cost is in writing them — the bitmap is built by doing the traversals once, at repack time — and in the requirement that the objects be in one pack, which is the restriction the multi-pack index lifts two lessons from now.

## Side by side

```console runnable
$ cd ..

$ for d in yard plain kept crufty expired bitmapped; do print -n "$d "; git -C $d count-objects -v | grep -E "^(count|in-pack|packs):" | tr "\n" " " | sed "s/ *$//"; print; done
yard count: 0 in-pack: 27 packs: 1
plain count: 0 in-pack: 18 packs: 1
kept count: 9 in-pack: 18 packs: 1
crufty count: 0 in-pack: 27 packs: 2
expired count: 0 in-pack: 18 packs: 1
bitmapped count: 0 in-pack: 18 packs: 1
```

The original with its twenty-seven objects; `-ad`, which threw nine away; `-Ad`, which kept them as nine loose files; `--cruft`, which kept them in a second pack; the expiry, which dropped them deliberately; and the bitmapped copy, which is the same eighteen objects with an extra file beside the pack. Every one of these is a reasonable thing to want, and the flag that distinguishes the first two is a single letter.

## Practice

```task
id: repack-drop-the-unreachable
title: Repack and lose the leftovers
goal: |
  Work in `~/lab/packs-and-performance/drop/yard`, a repository whose pack holds nine objects that no ref reaches.

  Before you repack, record what is there. Then run `git repack -adq` and record what is left. Write four files in the directory above the yard:

  - `../before.txt`: three lines — the number of objects reachable from all refs, the number of objects in the store, and the number of lines `git fsck --unreachable` prints;
  - `../after.txt`: the `count:`, `in-pack:` and `packs:` lines of `git count-objects -v` afterwards, in that order;
  - `../gone.txt`: the exit status of `git cat-file -t` on the first unreachable commit, run after the repack;
  - `../fsck.txt`: the number of lines `git fsck --unreachable` prints afterwards.
hints:
  - '`git rev-list --objects --all` lists the reachable ones; `git cat-file --batch-all-objects --batch-check` lists every one.'
  - 'Capture the unreachable commit''s name in a variable before you repack — afterwards there is no way to find it.'
  - '`git fsck --unreachable | grep commit | head -1 | cut -d" " -f3` is that name.'
checks:
  - name: Nine objects nothing reaches
    run: "cd /home/learner/lab/packs-and-performance/drop && cat before.txt"
    expect: |
      18
      27
      9
  - name: Eighteen left in one pack
    run: "cd /home/learner/lab/packs-and-performance/drop && cat after.txt"
    expect: |
      count: 0
      in-pack: 18
      packs: 1
  - name: The unreachable commit is unreadable
    run: "cd /home/learner/lab/packs-and-performance/drop && cat gone.txt"
    expect: "128"
  - name: And fsck has nothing to say
    run: "cd /home/learner/lab/packs-and-performance/drop && cat fsck.txt"
    expect: "0"
setup: |
  CRUFT_DIR=/home/learner/lab/packs-and-performance/drop
  @include shared/cruft-start.sh
solution: |
  cd ~/lab/packs-and-performance/drop/yard
  git rev-list --objects --all | wc -l > ../before.txt
  git cat-file --batch-all-objects --batch-check | wc -l >> ../before.txt
  git fsck --unreachable | wc -l >> ../before.txt
  U=$(git fsck --unreachable | grep commit | head -1 | cut -d" " -f3)
  git repack -adq
  git count-objects -v | grep -E '^(count|in-pack|packs):' > ../after.txt
  git cat-file -t "$U" 2>/dev/null
  echo $? > ../gone.txt
  git fsck --unreachable | wc -l > ../fsck.txt
  cat ../before.txt ../after.txt ../gone.txt ../fsck.txt
```

```task
id: repack-keep-the-unreachable
title: Repack and keep them loose
goal: |
  Work in `~/lab/packs-and-performance/explode/yard`, the same repository.

  Repack it so that the unreachable objects are kept as loose files rather than dropped, and write four files in the directory above the yard:

  - `../state.txt`: the `count:`, `in-pack:` and `packs:` lines of `git count-objects -v` afterwards, in that order;
  - `../loose.txt`: the number of files under the two-character directories of `.git/objects`;
  - `../type.txt`: the type of the first unreachable commit, as `git cat-file -t` reports it;
  - `../fsck.txt`: the number of lines `git fsck --unreachable` prints afterwards.
hints:
  - 'The flag that keeps unreachable objects is the capital one.'
  - '`find .git/objects/?? -type f` lists loose objects and nothing else.'
  - 'Take the unreachable commit''s name before repacking, as before.'
checks:
  - name: Nine loose beside eighteen packed
    run: "cd /home/learner/lab/packs-and-performance/explode && cat state.txt"
    expect: |
      count: 9
      in-pack: 18
      packs: 1
  - name: Nine files on disk
    run: "cd /home/learner/lab/packs-and-performance/explode && cat loose.txt"
    expect: "9"
  - name: Still a readable commit
    run: "cd /home/learner/lab/packs-and-performance/explode && cat type.txt"
    expect: "commit"
  - name: And fsck still lists all nine
    run: "cd /home/learner/lab/packs-and-performance/explode && cat fsck.txt"
    expect: "9"
setup: |
  CRUFT_DIR=/home/learner/lab/packs-and-performance/explode
  @include shared/cruft-start.sh
solution: |
  cd ~/lab/packs-and-performance/explode/yard
  U=$(git fsck --unreachable | grep commit | head -1 | cut -d" " -f3)
  git repack -Adq
  git count-objects -v | grep -E '^(count|in-pack|packs):' > ../state.txt
  find .git/objects/?? -type f | wc -l > ../loose.txt
  git cat-file -t "$U" > ../type.txt
  git fsck --unreachable | wc -l > ../fsck.txt
  cat ../state.txt ../loose.txt ../type.txt ../fsck.txt
```

```task
id: repack-write-a-cruft-pack
title: Put the leftovers in a cruft pack
goal: |
  Work in `~/lab/packs-and-performance/cruft/yard`, the same repository again.

  Repack it so that the unreachable objects go into a cruft pack, and write four files in the directory above the yard:

  - `../state.txt`: the `count:`, `in-pack:` and `packs:` lines of `git count-objects -v` afterwards, in that order;
  - `../files.txt`: a tally of the extensions in `.git/objects/pack`, as the count then the extension, one per line, sorted by extension and with no leading spaces;
  - `../cruft.txt`: the number of objects in the cruft pack;
  - `../types.txt`: those objects tallied by type, as the count then the type, one per line, with no leading spaces.
hints:
  - 'The cruft pack is the one with a `.mtimes` file; `${M%.mtimes}.idx` turns that path into its index.'
  - '`git show-index` counts the objects in an index.'
  - 'Feed the second column of `git show-index` to `git cat-file --batch-check="%(objecttype)"`.'
checks:
  - name: Everything kept, in two packs
    run: "cd /home/learner/lab/packs-and-performance/cruft && cat state.txt"
    expect: |
      count: 0
      in-pack: 27
      packs: 2
  - name: One pack carries timestamps
    run: "cd /home/learner/lab/packs-and-performance/cruft && cat files.txt"
    expect: |
      2 idx
      1 mtimes
      2 pack
      2 rev
  - name: Nine objects in the cruft pack
    run: "cd /home/learner/lab/packs-and-performance/cruft && cat cruft.txt"
    expect: "9"
  - name: Three of each kind
    run: "cd /home/learner/lab/packs-and-performance/cruft && cat types.txt"
    expect: |
      3 blob
      3 commit
      3 tree
setup: |
  CRUFT_DIR=/home/learner/lab/packs-and-performance/cruft
  @include shared/cruft-start.sh
solution: |
  cd ~/lab/packs-and-performance/cruft/yard
  git repack --cruft -d
  git count-objects -v | grep -E '^(count|in-pack|packs):' > ../state.txt
  ls .git/objects/pack | sed 's/.*\.//' | sort | uniq -c | sed 's/^ *//' > ../files.txt
  M=$(ls .git/objects/pack/*.mtimes)
  I="${M%.mtimes}.idx"
  git show-index < "$I" | wc -l > ../cruft.txt
  git show-index < "$I" | cut -d' ' -f2 | git cat-file --batch-check="%(objecttype)" | sort | uniq -c | sed 's/^ *//' > ../types.txt
  cat ../state.txt ../files.txt ../cruft.txt ../types.txt
```

```task
id: repack-expire-and-bitmap
title: Expire the cruft and write a bitmap
goal: |
  Work in `~/lab/packs-and-performance/bitmap/yard`.

  In one `git repack`, write a cruft pack whose expiration is `now`, so that the unreachable objects are dropped rather than kept. Then repack again, into a single pack with a reachability bitmap. Write four files in the directory above the yard:

  - `../after.txt`: the `count:`, `in-pack:` and `packs:` lines of `git count-objects -v` at the end, in that order;
  - `../files.txt`: the extensions present in `.git/objects/pack`, sorted, one per line;
  - `../test.txt`: the last line of the `git rev-list --test-bitmap HEAD` report;
  - `../objects.txt`: the number of objects reachable from all refs.
hints:
  - '`--cruft-expiration=now` goes with `--cruft`.'
  - 'The bitmap flag is `-b`, and it needs `-a` or `-A` beside it.'
  - '`git rev-list --test-bitmap` writes its whole report to standard error.'
checks:
  - name: Eighteen objects in one pack
    run: "cd /home/learner/lab/packs-and-performance/bitmap && cat after.txt"
    expect: |
      count: 0
      in-pack: 18
      packs: 1
  - name: With a bitmap beside it
    run: "cd /home/learner/lab/packs-and-performance/bitmap && cat files.txt"
    expect: |
      bitmap
      idx
      pack
      rev
  - name: The bitmap verifies
    run: "cd /home/learner/lab/packs-and-performance/bitmap && cat test.txt"
    expect: "OK!"
  - name: And nothing was lost
    run: "cd /home/learner/lab/packs-and-performance/bitmap && cat objects.txt"
    expect: "18"
setup: |
  CRUFT_DIR=/home/learner/lab/packs-and-performance/bitmap
  @include shared/cruft-start.sh
solution: |
  cd ~/lab/packs-and-performance/bitmap/yard
  git repack --cruft --cruft-expiration=now -d
  git repack -adbq
  git count-objects -v | grep -E '^(count|in-pack|packs):' > ../after.txt
  ls .git/objects/pack | sed 's/.*\.//' | sort > ../files.txt
  git rev-list --test-bitmap HEAD 2>&1 | tail -1 > ../test.txt
  git rev-list --count --objects --all > ../objects.txt
  cat ../after.txt ../files.txt ../test.txt ../objects.txt
```

## Check yourself

```quiz
id: repack-a-versus-capital-a
question: "What is the difference between `git repack -ad` and `git repack -Ad` on a repository with unreachable objects in its pack?"
options:
  - id: a
    text: "`-ad` deletes them with the old pack; `-Ad` writes them out as loose objects"
    correct: true
  - id: b
    text: "`-Ad` packs them into the new pack; `-ad` leaves them where they are"
  - id: c
    text: "`-ad` is the dry run of `-Ad`"
  - id: d
    text: "`-Ad` also removes objects that are reachable only from reflogs"
explanation: |
  Both build one pack from what the refs reach and delete the packs that became redundant. `-A` adds a rescue step for the objects that would otherwise go down with the old pack: they are written out loose, where `git prune` can decide later whether they have aged out. `-ad` is the flag you reach for when you are certain there is nothing worth keeping, and it is not what `git gc` runs.
```

```quiz
id: repack-loose-mtime
question: "Why does exploding unreachable objects into loose files complicate pruning them?"
options:
  - id: a
    text: "Each file is written fresh, so its modification time — the only age `git prune` has — resets to now"
    correct: true
  - id: b
    text: "Loose objects are not visible to `git prune` until the next `git gc`"
  - id: c
    text: "`git prune` cannot remove an object that `git fsck` reports as unreachable"
  - id: d
    text: "The objects lose their type information when they leave the pack"
explanation: |
  `git prune` deletes unreachable loose objects older than its expiry, and the age it uses is the file's modification time. A repack that rewrites those files sets every one of them to the present, so a repository repacked weekly can hold unreachable objects for ever. Cruft packs exist to fix exactly this: the `.mtimes` file carries each object's original timestamp across repacks.
```

```quiz
id: repack-cruft-identify
question: "Two packs sit in `.git/objects/pack`. Which file tells you that one of them is a cruft pack?"
options:
  - id: a
    text: "A `.mtimes` file with the same base name, holding one timestamp per object"
    correct: true
  - id: b
    text: "A `.keep` file, which marks it as exempt from repacking"
  - id: c
    text: "A `.cruft` marker file written beside the index"
  - id: d
    text: "The absence of a `.rev` reverse index"
explanation: |
  A cruft pack is an ordinary pack plus a `.mtimes` file recording when each of its objects was last seen, which is what lets the expiry window survive repacking. A `.keep` file means something else entirely — leave this pack alone — and a `.rev` is written for both kinds.
```

```quiz
id: repack-bitmap-purpose
question: "What does a `.bitmap` file next to a pack make faster?"
options:
  - id: a
    text: "Working out the set of objects reachable from a commit, which is what a clone or fetch must compute"
    correct: true
  - id: b
    text: "Reading the content of any single object in the pack"
  - id: c
    text: "Resolving a delta chain, by storing the base of each delta"
  - id: d
    text: "Looking up an object by name, replacing the `.idx` binary search"
explanation: |
  The bitmap stores, for selected commits, the whole set of reachable objects as one bit per object in the pack, so reachability questions become bit operations rather than a walk over commits and trees. Reading an object is already fast — that is the index's job — and nothing about the bitmap changes how deltas work. It pays off on servers answering the same reachability question for every clone.
```
