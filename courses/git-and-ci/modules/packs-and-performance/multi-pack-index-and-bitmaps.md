---
id: multi-pack-index-and-bitmaps
title: "Multi-pack indexes and bitmaps"
summary: "A busy repository accumulates packs, and every object lookup pays for each one. A multi-pack index is a single table over all of them, and once it exists a reachability bitmap can span packs too. This lesson writes one over three packs, bitmaps it, then runs the repack-and-expire pair that keeps the pack count down."
minutes: 90
objectives:
  - "Recognise a repository whose objects are spread over several packs"
  - "Write a multi-pack index with `git multi-pack-index write` and find the file"
  - "Verify it, and confirm with `core.multiPackIndex=false` that it changes no answers"
  - "Write a reachability bitmap over the multi-pack index with `--bitmap`"
  - "Read `git rev-list --test-bitmap` output and see that the bitmap was located via the MIDX"
  - "Explain why a bitmap over a multi-pack index is possible where a single-pack bitmap is not"
  - "Run `git multi-pack-index repack --batch-size=0` and read the duplication it leaves behind"
  - "Delete the superseded packs with `git multi-pack-index expire`"
  - "Check that objects and reachability survive the whole cycle"
  - "Name the maintenance task that runs this pair, and the order it runs them in"
sources:
  - title: "git-multi-pack-index(1)"
    url: https://git-scm.com/docs/git-multi-pack-index
  - title: "multi-pack-index format"
    url: https://git-scm.com/docs/multi-pack-index
  - title: "git-maintenance(1)"
    url: https://git-scm.com/docs/git-maintenance
resources:
  - title: "bitmap-format"
    url: https://git-scm.com/docs/bitmap-format
    kind: reference
    note: "Both kinds of bitmap, including the multi-pack variant."
  - title: "git-repack(1)"
    url: https://git-scm.com/docs/git-repack
    kind: reference
    note: "`--write-midx` writes a multi-pack index as part of a repack."
---

## Three packs, ninety-one objects

One pack is the tidy case. The normal case is several: every fetch installs a pack, and a repository that is fetched from often has dozens before anyone thinks about maintenance. The fixture here has three, holding ten commits' worth of objects each.

```console runnable
$ git count-objects -v
count: 0
size: 0
in-pack: 91
packs: 3
size-pack: 13
prune-packable: 0
garbage: 0
size-garbage: 0

$ ls .git/objects/pack | sed "s/pack-[0-9a-f]*\./pack./" | sort | uniq -c | sed "s/^ *//"
3 pack.idx
3 pack.pack
3 pack.rev

$ git log --oneline | wc -l
30

$ git cat-file --batch-all-objects --batch-check | wc -l
91

$ git fsck --connectivity-only; print "status $?"
status 0
```

Ninety-one objects, three packs, nine files, a complete thirty-commit history and a clean connectivity check. Nothing is wrong with this repository — it is just that every object lookup now means a binary search in the first pack's index, then the second, then the third, and a command that touches a lot of objects pays that multiple on every one of them.

## One index over all of them

```console runnable
$ git multi-pack-index write

$ ls .git/objects/pack | grep multi
multi-pack-index

$ wc -c < .git/objects/pack/multi-pack-index
3816

$ git multi-pack-index verify; print "status $?"
status 0
```

`git multi-pack-index write` writes a single file, `multi-pack-index`, that lists every object in every pack along with which pack holds it and at what offset. It sits in `.git/objects/pack` beside the packs it describes, not in `objects/info` where the commit-graph lives. Thirty-eight hundred bytes here to index ninety-one objects across three packs.

A lookup now goes to one sorted table instead of three, and — more importantly for a server — counting the objects reachable from a ref no longer means merging three indexes by hand. `git multi-pack-index verify` checks the file against the packs and says nothing when it is happy.

```console runnable
$ git log --oneline | wc -l
30

$ git -c core.multiPackIndex=false log --oneline | wc -l
30

$ git cat-file --batch-all-objects --batch-check | wc -l
91
```

The same test as the commit-graph deserves: with the index switched off, every answer is identical. A multi-pack index is a cache over data the packs already hold, so deleting it is safe and rewriting it is always possible.

## A bitmap that spans packs

The last lesson's `git repack -b` has a hard requirement: a pack bitmap describes objects by their position in *one* pack, so writing one means putting every object in that pack. On a large repository that is the expensive thing you were trying to avoid.

A multi-pack index gives every object a position in a single global ordering, and a bitmap can be written against that instead.

```console runnable
$ git multi-pack-index write --bitmap

$ ls .git/objects/pack | grep multi
multi-pack-index
multi-pack-index-24e3f6fbb568905b107dbfbd0c60ce8b71e65a62.bitmap

$ git multi-pack-index verify; print "status $?"
status 0

$ git rev-list --test-bitmap HEAD 2>&1 | grep -v Verifying
Bitmap v1 test (30 entries loaded, 30 total)
Found bitmap for '6e91a7839efebeab81d9dcdd8dfd74b17abd71c4'. 128 bits / e72f07a3 checksum
Located via MIDX '24e3f6fbb568905b107dbfbd0c60ce8b71e65a62'.
OK!
```

`--bitmap` adds a second file, `multi-pack-index-<hash>.bitmap`, named after the multi-pack index it belongs to — if the index is rewritten, the bitmap that went with it is stale and is replaced. `git rev-list --test-bitmap` confirms where it came from: thirty commits have entries, `HEAD` is one of them, its bitmap is a hundred and twenty-eight bits wide for ninety-one objects, and the line that matters is `Located via MIDX`. The same reachability acceleration, without the single-pack constraint.

## Repack, then expire

Pack count still matters, though, and the multi-pack index comes with its own way to reduce it — one that never rewrites the whole store in a single step.

```console runnable
$ git multi-pack-index repack --batch-size=0

$ ls .git/objects/pack | grep -c "\.pack$"
4

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 182
packs: 4

$ git cat-file --batch-all-objects --batch-check | wc -l
91

$ git multi-pack-index verify; print "status $?"
status 0
```

`git multi-pack-index repack` selects packs whose total size is at least `--batch-size` and writes their objects into a new pack, then updates the multi-pack index so the objects are read from the new pack. `--batch-size=0` is the special case meaning all of them.

Look at what the repository holds now: four packs, a hundred and eighty-two pack entries, and ninety-one objects. Every object exists twice — once in its original pack, once in the new one — and the multi-pack index points at the new copies. Nothing has been deleted, and that is deliberate: another Git process may be halfway through reading one of the old packs, and the index it loaded still names them.

```console runnable
$ git multi-pack-index expire

$ ls .git/objects/pack | grep -c "\.pack$"
1

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 91
packs: 1

$ git multi-pack-index verify; print "status $?"
status 0

$ git log --oneline | wc -l
30

$ git fsck --connectivity-only; print "status $?"
status 0
```

`git multi-pack-index expire` is the other half. It deletes the packs that the multi-pack index no longer refers to — the three originals, now that every one of their objects is read from the new pack — and rewrites the index without them. One pack, ninety-one objects, a verified index, thirty commits, connectivity intact.

```console runnable
$ ls .git/objects/pack
multi-pack-index
pack-4733328ecd8ed4475236498aa49b874bc3112e69.idx
pack-4733328ecd8ed4475236498aa49b874bc3112e69.pack
pack-4733328ecd8ed4475236498aa49b874bc3112e69.rev

$ git multi-pack-index write --bitmap

$ ls .git/objects/pack | grep bitmap | wc -l
1

$ git rev-list --test-bitmap HEAD 2>&1 | grep -E "MIDX|^OK"
Located via MIDX '05e3bbda87ded0f52d7024dd285d1431cbbc58f7'.
OK!

$ git cat-file --batch-all-objects --batch-check | wc -l
91
```

One thing does not survive the cycle: the bitmap. The listing after the expire has no `.bitmap` file in it, because the multi-pack index was rewritten and a bitmap only belongs to the index it was built for. Writing it again is one command, and worth remembering if you are automating this.

`git maintenance` runs this pair as its `incremental-repack` task, and runs them in the other order: `expire` first, to clean up the packs the last run superseded, then `repack` to select a new batch. That way no pack is created and deleted in the same run, and a concurrent reader always has at least one full cycle to notice the change. The default batch size there is zero as well, which the manual spells out as the special case that tries to repack everything into one pack — the same thing we just did by hand, scheduled, with the expiry lagging one run behind. The schedules themselves are in [[maintenance-and-integrity]].

## Practice

```task
id: midx-write-and-verify
title: Index three packs at once
goal: |
  Work in `~/lab/packs-and-performance/midx/yard`, whose objects live in three packs.

  Write a multi-pack index, verify it, and show it changes nothing. Write four files in the directory above the yard:

  - `../packs.txt`: a tally of the file names in `.git/objects/pack` with each pack's hash removed, as the count then the name, sorted, with no leading spaces;
  - `../files.txt`: the names in `.git/objects/pack` that contain `multi`, after the write;
  - `../verify.txt`: the exit status of `git multi-pack-index verify`;
  - `../same.txt`: three lines — the number of commits `git log --oneline` prints, the same with `core.multiPackIndex` set to `false`, and the number of objects in the store.
hints:
  - '`sed "s/pack-[0-9a-f]*\./pack./"` turns every pack file name into `pack.<extension>`.'
  - 'The index is written into `.git/objects/pack`, not `.git/objects/info`.'
  - '`git cat-file --batch-all-objects --batch-check` lists every object once.'
checks:
  - name: Three packs, three files each
    run: "cd /home/learner/lab/packs-and-performance/midx && cat packs.txt"
    expect: |
      3 pack.idx
      3 pack.pack
      3 pack.rev
  - name: One index over all of them
    run: "cd /home/learner/lab/packs-and-performance/midx && cat files.txt"
    expect: "multi-pack-index"
  - name: And it verifies
    run: "cd /home/learner/lab/packs-and-performance/midx && cat verify.txt"
    expect: "0"
  - name: The answers are unchanged
    run: "cd /home/learner/lab/packs-and-performance/midx && cat same.txt"
    expect: |
      30
      30
      91
setup: |
  MIDX_DIR=/home/learner/lab/packs-and-performance/midx
  @include shared/midx-start.sh
solution: |
  cd ~/lab/packs-and-performance/midx/yard
  ls .git/objects/pack | sed 's/pack-[0-9a-f]*\./pack./' | sort | uniq -c | sed 's/^ *//' > ../packs.txt
  git multi-pack-index write
  ls .git/objects/pack | grep multi > ../files.txt
  git multi-pack-index verify
  echo $? > ../verify.txt
  git log --oneline | wc -l > ../same.txt
  git -c core.multiPackIndex=false log --oneline | wc -l >> ../same.txt
  git cat-file --batch-all-objects --batch-check | wc -l >> ../same.txt
  cat ../packs.txt ../files.txt ../verify.txt ../same.txt
```

```task
id: midx-write-a-bitmap
title: Bitmap the multi-pack index
goal: |
  Work in `~/lab/packs-and-performance/midxbit/yard`.

  Write a multi-pack index with a reachability bitmap, then test the bitmap. Write four files in the directory above the yard:

  - `../files.txt`: the number of names in `.git/objects/pack` containing `multi`;
  - `../located.txt`: the number of lines in the `git rev-list --test-bitmap HEAD` report that begin with `Located via MIDX`;
  - `../ok.txt`: the last line of that report;
  - `../objects.txt`: the number of objects in the store.
hints:
  - 'The flag is `--bitmap`, on `git multi-pack-index write`.'
  - '`git rev-list --test-bitmap` writes its whole report to standard error.'
  - 'Its last line is the verdict.'
checks:
  - name: An index and a bitmap
    run: "cd /home/learner/lab/packs-and-performance/midxbit && cat files.txt"
    expect: "2"
  - name: The bitmap came from the MIDX
    run: "cd /home/learner/lab/packs-and-performance/midxbit && cat located.txt"
    expect: "1"
  - name: And it verifies
    run: "cd /home/learner/lab/packs-and-performance/midxbit && cat ok.txt"
    expect: "OK!"
  - name: Ninety-one objects, as before
    run: "cd /home/learner/lab/packs-and-performance/midxbit && cat objects.txt"
    expect: "91"
setup: |
  MIDX_DIR=/home/learner/lab/packs-and-performance/midxbit
  @include shared/midx-start.sh
solution: |
  cd ~/lab/packs-and-performance/midxbit/yard
  git multi-pack-index write --bitmap
  ls .git/objects/pack | grep -c multi > ../files.txt
  git rev-list --test-bitmap HEAD 2>&1 | grep -c '^Located via MIDX' > ../located.txt
  git rev-list --test-bitmap HEAD 2>&1 | tail -1 > ../ok.txt
  git cat-file --batch-all-objects --batch-check | wc -l > ../objects.txt
  cat ../files.txt ../located.txt ../ok.txt ../objects.txt
```

```task
id: midx-repack-and-expire
title: Repack a batch, then expire
goal: |
  Work in `~/lab/packs-and-performance/batch/yard`.

  Write a multi-pack index, repack every pack into one with a batch size of zero, then expire the packs the index no longer refers to. Write four files in the directory above the yard:

  - `../repacked.txt`: three lines after the repack — the `in-pack:` and `packs:` lines of `git count-objects -v`, then the number of objects in the store;
  - `../expired.txt`: the same three lines after the expire;
  - `../verify.txt`: the exit status of `git multi-pack-index verify` at the end;
  - `../log.txt`: the number of commits `git log --oneline` prints at the end.
hints:
  - '`git multi-pack-index repack --batch-size=0` selects every pack.'
  - 'The repack does not delete anything; `git multi-pack-index expire` does.'
  - '`git count-objects -v | grep -E "^(in-pack|packs):"` picks the two lines.'
checks:
  - name: Every object twice after the repack
    run: "cd /home/learner/lab/packs-and-performance/batch && cat repacked.txt"
    expect: |
      in-pack: 182
      packs: 4
      91
  - name: One pack after the expire
    run: "cd /home/learner/lab/packs-and-performance/batch && cat expired.txt"
    expect: |
      in-pack: 91
      packs: 1
      91
  - name: The index still verifies
    run: "cd /home/learner/lab/packs-and-performance/batch && cat verify.txt"
    expect: "0"
  - name: And the history is whole
    run: "cd /home/learner/lab/packs-and-performance/batch && cat log.txt"
    expect: "30"
setup: |
  MIDX_DIR=/home/learner/lab/packs-and-performance/batch
  @include shared/midx-start.sh
solution: |
  cd ~/lab/packs-and-performance/batch/yard
  git multi-pack-index write
  git multi-pack-index repack --batch-size=0
  git count-objects -v | grep -E '^(in-pack|packs):' > ../repacked.txt
  git cat-file --batch-all-objects --batch-check | wc -l >> ../repacked.txt
  git multi-pack-index expire
  git count-objects -v | grep -E '^(in-pack|packs):' > ../expired.txt
  git cat-file --batch-all-objects --batch-check | wc -l >> ../expired.txt
  git multi-pack-index verify
  echo $? > ../verify.txt
  git log --oneline | wc -l > ../log.txt
  cat ../repacked.txt ../expired.txt ../verify.txt ../log.txt
```

```task
id: midx-bitmap-lifecycle
title: Follow the bitmap through the cycle
goal: |
  Work in `~/lab/packs-and-performance/across/yard`.

  Write a multi-pack index with a bitmap, then run the repack and expire pair, then write the bitmap again. Count the `.bitmap` files at each stage, and check that reachability survives. Write four files in the directory above the yard:

  - `../before.txt`: the number of `.bitmap` files in `.git/objects/pack` after the first write;
  - `../after.txt`: the number after the repack and the expire;
  - `../again.txt`: the number after writing the index with `--bitmap` once more;
  - `../reach.txt`: two lines — the exit status of `git fsck --connectivity-only`, and the number of objects reachable from all refs.
hints:
  - '`ls .git/objects/pack | grep -c "\.bitmap$"` counts them; it prints 0 and fails when there are none, which is fine.'
  - 'Run the repack and the expire in that order.'
  - '`git rev-list --objects --all` lists reachable objects.'
checks:
  - name: A bitmap to begin with
    run: "cd /home/learner/lab/packs-and-performance/across && cat before.txt"
    expect: "1"
  - name: Gone after the index was rewritten
    run: "cd /home/learner/lab/packs-and-performance/across && cat after.txt"
    expect: "0"
  - name: And back when asked for again
    run: "cd /home/learner/lab/packs-and-performance/across && cat again.txt"
    expect: "1"
  - name: Nothing lost along the way
    run: "cd /home/learner/lab/packs-and-performance/across && cat reach.txt"
    expect: |
      0
      91
setup: |
  MIDX_DIR=/home/learner/lab/packs-and-performance/across
  @include shared/midx-start.sh
solution: |
  cd ~/lab/packs-and-performance/across/yard
  git multi-pack-index write --bitmap
  ls .git/objects/pack | grep -c '\.bitmap$' > ../before.txt
  git multi-pack-index repack --batch-size=0
  git multi-pack-index expire
  ls .git/objects/pack | grep -c '\.bitmap$' > ../after.txt
  git multi-pack-index write --bitmap
  ls .git/objects/pack | grep -c '\.bitmap$' > ../again.txt
  git fsck --connectivity-only
  echo $? > ../reach.txt
  git rev-list --objects --all | wc -l >> ../reach.txt
  cat ../before.txt ../after.txt ../again.txt ../reach.txt
```

## Check yourself

```quiz
id: midx-what-it-indexes
question: "What does a multi-pack index record?"
options:
  - id: a
    text: "For every object in every pack, which pack holds it and at what offset"
    correct: true
  - id: b
    text: "The objects themselves, so the individual pack indexes can be deleted"
  - id: c
    text: "Which packs are safe to delete on the next maintenance run"
  - id: d
    text: "A list of the packs, with their sizes and creation times"
explanation: |
  It is one sorted table of object names over the whole pack directory, with a pack reference and an offset for each. That turns a lookup across N packs into a single binary search, and gives every object a position in one global ordering — which is what makes a bitmap over several packs possible. The per-pack `.idx` files stay where they are; the multi-pack index is an addition, not a replacement.
```

```quiz
id: midx-bitmap-advantage
question: "Why can a bitmap be written over a multi-pack index when a pack bitmap needs a single pack?"
options:
  - id: a
    text: "A bitmap addresses objects by position in an ordering, and the multi-pack index provides one that spans every pack"
    correct: true
  - id: b
    text: "The multi-pack index copies the objects into one place first"
  - id: c
    text: "Multi-pack bitmaps store object names instead of bit positions"
  - id: d
    text: "A multi-pack bitmap covers only commits, which are always in the newest pack"
explanation: |
  A bitmap is a bit per object, so it needs an agreed order for the objects. A pack supplies that order for its own contents, which is why a pack bitmap forces everything into one pack. The multi-pack index supplies the same thing across all the packs, so a bitmap can be written without repacking the repository first.
```

```quiz
id: midx-repack-then-expire
question: "`git multi-pack-index repack --batch-size=0` leaves four packs where there were three, and `git count-objects -v` reports every object twice. Why does it not delete the old packs?"
options:
  - id: a
    text: "Because a concurrent Git process may still be reading them through the index it loaded; `expire` deletes them on a later pass"
    correct: true
  - id: b
    text: "Because the old packs may contain objects the new one is missing"
  - id: c
    text: "Because deleting a pack requires `git prune`, which has its own expiry window"
  - id: d
    text: "Because the duplication is the point: it gives the repository a second copy of every object"
explanation: |
  The repack writes a new pack and repoints the index at it, which is enough to make the old packs unnecessary but not enough to make deleting them safe — another process may be partway through reading one. `git multi-pack-index expire` removes the packs the current index no longer refers to, and `git maintenance` runs the two in the order expire-then-repack so that the deletion always lags a run behind the replacement.
```

```quiz
id: midx-bitmap-after-expire
question: "After `git multi-pack-index repack` and `expire`, the `.bitmap` file is gone. What happened?"
options:
  - id: a
    text: "The multi-pack index was rewritten, and a bitmap belongs to one specific index — so it has to be written again"
    correct: true
  - id: b
    text: "`expire` deleted it as an unreferenced file"
  - id: c
    text: "The bitmap was merged into the new pack's own `.bitmap`"
  - id: d
    text: "Bitmaps are only kept while more than one pack exists"
explanation: |
  The file is named `multi-pack-index-<hash>.bitmap` after the index it describes, because the bit positions are the index's object order. Rewrite the index and those positions no longer mean anything, so the old bitmap is discarded rather than kept as a trap. Any automation that repacks and expires should write the bitmap again at the end.
```
