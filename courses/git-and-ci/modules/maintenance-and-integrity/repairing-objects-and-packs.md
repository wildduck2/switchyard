---
id: repairing-objects-and-packs
title: "Repairing objects and packs"
summary: "Damage in a repository is either in something Git can rebuild or in something only a backup can give back. This lesson takes a store with one pack and three loose objects, breaks each of the three layers in turn — the pack data, a loose object, the pack index — and repairs them with `git index-pack`, a drop-in copy and `git hash-object`, checking the backup before trusting it and proving each repair byte for byte."
minutes: 95
objectives:
  - "Read `git verify-pack -v` output: the object list, the delta rows and the chain-length statistics"
  - "Corrupt a pack and collect the three different reports `verify-pack`, `fsck` and `log` give"
  - "Check a backup with `git fsck --full` and `git verify-pack` before repairing from it"
  - "Replace a damaged pack with the backup's copy of the same pack and verify the result"
  - "Explain why `git hash-object -w` does not repair a corrupt loose object that is still on disk"
  - "Restore one loose object from a backup and prove the bytes match"
  - "Rebuild a deleted pack index with `git index-pack` and show it is byte for byte the file that was lost"
  - "Distinguish derived files a repair can regenerate from object data only a backup holds"
sources:
  - title: "git-verify-pack(1)"
    url: https://git-scm.com/docs/git-verify-pack
  - title: "git-index-pack(1)"
    url: https://git-scm.com/docs/git-index-pack
  - title: "git-hash-object(1)"
    url: https://git-scm.com/docs/git-hash-object
resources:
  - title: "git-fsck(1)"
    url: https://git-scm.com/docs/git-fsck
    kind: reference
    note: "The exit status is a bit field, so different damage adds up to different numbers."
  - title: "gitformat-pack(5)"
    url: https://git-scm.com/docs/gitformat-pack
    kind: reference
    note: "What the index holds, and why it can always be rebuilt from the pack."
---

## The store this lesson breaks

```console runnable
$ git count-objects -v
count: 3
size: 12
in-pack: 43
packs: 1
size-pack: 5
prune-packable: 0
garbage: 0
size-garbage: 0

$ ls .git/objects/pack
pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.idx
pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.pack
pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.rev

$ git log --oneline | wc -l
13
```

Forty-three objects in one pack, three loose on top of it from a commit made after the repack, thirteen commits of history. Beside it, at `../backup`, is a copy of the whole directory taken while nothing was running — the kind of backup a nightly file copy produces, with the identical pack inside it.

Three layers can break here, and they are not equally serious. The pack index is derived from the pack and can be rebuilt. A loose object file is the only copy of that object's bytes. The pack data is the only copy of forty-three of them. Each one gets broken and repaired below.

## Reading a pack before anything is wrong

```console runnable
$ git verify-pack -v .git/objects/pack/*.idx | head -4
ec2089efdaacdc604997a285687aeb42fba43fb2 commit 219 151 12
49863b94320d1de268b2df989d6a4cde8c568e54 commit 219 152 163
8e8f3f3b24dcf7dd385b42a9c399e80f1149a175 commit 218 151 315
7baa7df95aedcc24823d6372667ac71660ba0ec8 commit 218 150 466

$ git verify-pack -v .git/objects/pack/*.idx | sed -n "40,43p"
f212cd0916b43800db2c8d6052bdf4ee369961be tree   35 46 3336
e7e920b8f77baaca53cf7eab9b2714bec118987f blob   18 28 3382
77585612d5c8428065d43a0f01ebb5b066410c30 tree   104 110 3410
33ce8e47bb4ccea5304907c98272a9f3901478dd blob   9 18 3520

$ git verify-pack -v .git/objects/pack/*.idx | awk "NF == 7"
1b0e543d33709bf6e3d7b784084a900423803489 tree   25 38 2081 1 a58b1ccdc614f45d7c2150ea729123bd636990a3
124444038b7b2000bf5938f2b04b107eb8e294ca tree   25 38 2497 1 a6c8761ac084ae2fad4c43d26deed746c99cc87e
978f32407916fbc65cbe1c127eb4bb0df59c08ac tree   25 38 2904 1 5af41ac86493f53d068120e75f1ceb529afbed2d
9238d891f4587bc80373eafb078d6a9d6d0332fe tree   25 38 3298 1 2188cb3544a1700d26e78524b5b7314eca5247a6

$ git verify-pack -s .git/objects/pack/*.idx; print "status $?"
non delta: 39 objects
chain length = 1: 4 objects
status 0
```

`git verify-pack -v` lists every object in the pack. The columns are the object name, its type, its size when expanded, the number of bytes it takes in the pack, and its offset. Most rows stop there. A row with two extra columns is a delta: the depth of its delta chain and the object it is a delta against — four of them here, all trees, each twenty-five bytes expanded into thirty-eight bytes of instructions against another tree.

`-s` prints only the summary: thirty-nine objects stored whole and four at chain length one. A deep chain is slower to read, which is what [[packs-and-performance]] spends its repack settings on; here the numbers only matter as a before picture.

Verification is not a formality. Reading the pack this way checks every object's CRC and the pack's trailing checksum, which is exactly what the next section breaks.

## A damaged pack

```console runnable
$ cp -r ../yard ../packdmg; cd ../packdmg

$ P=$(ls .git/objects/pack/*.pack); print "$P"
.git/objects/pack/pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.pack

$ chmod u+w "$P"; printf "XXXXXXXX" | dd of="$P" bs=1 seek=900 conv=notrunc status=none

$ git verify-pack -s "$P"; print "status $?"
error: inflate: data stream error (incorrect data check)
fatal: pack has bad object at offset 768: inflate returned -3
.git/objects/pack/pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.pack: bad
status 1

$ git fsck 2>&1 | head -4
error: .git/objects/pack/pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.pack pack checksum mismatch
error: index CRC mismatch for object 950f1bd28f4aa6bd7d43d6e57191c68085afbd35 from .git/objects/pack/pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.pack at offset 768
error: inflate: data stream error (incorrect data check)
error: cannot unpack 950f1bd28f4aa6bd7d43d6e57191c68085afbd35 from .git/objects/pack/pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.pack at offset 768

$ git fsck >/dev/null 2>&1; print "status $?"
status 6

$ git log --oneline 2>/dev/null | wc -l
5

$ git log --oneline >/dev/null 2>&1; print "status $?"
status 128
```

Eight bytes overwritten in the middle of the pack, and three commands tell three different stories.

`git verify-pack` fails at the first object it cannot inflate: it names the offset, says the pack is bad, and exits 1. `git fsck` is broader — it reports the trailing checksum mismatch first, then the CRC mismatch for the object at that offset, then the inflate failure, then everything downstream that cannot be reached — and exits 6. The exit status is a bit field, and a damaged pack sets different bits than the missing and malformed objects of the previous lesson; a script that cares should test for non-zero, not for a number.

`git log` is the one to watch. It prints five commits and then dies. Nothing warned anybody before this: the repository worked for every command that did not happen to need the bytes at offset 768. Damage in a pack is silent until something reads it, which is the argument for running a check on a schedule rather than when somebody complains.

## Check the backup before you trust it

```console runnable
$ git -C ../backup fsck --full; print "status $?"
status 0

$ git -C ../backup verify-pack -s ../backup/.git/objects/pack/*.idx; print "status $?"
non delta: 39 objects
chain length = 1: 4 objects
status 0

$ ls ../backup/.git/objects/pack
pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.idx
pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.pack
pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.rev
```

A backup nobody has verified is a hope, not a backup. Both checks pass here, and the third command is the one that makes the repair simple: the backup holds a pack with the same name. Pack names are the hash of their contents, so a pack with that name either is the same pack or does not verify.

## Putting the pack back

```console runnable
$ N=$(basename "$P" .pack); print "$N"
pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4

$ rm -f .git/objects/pack/$N.pack .git/objects/pack/$N.idx .git/objects/pack/$N.rev

$ cp ../backup/.git/objects/pack/$N.pack ../backup/.git/objects/pack/$N.idx ../backup/.git/objects/pack/$N.rev .git/objects/pack/

$ git verify-pack -s .git/objects/pack/$N.idx; print "status $?"
non delta: 39 objects
chain length = 1: 4 objects
status 0

$ git fsck; print "status $?"
status 0

$ git log --oneline | wc -l
13
```

Remove the damaged three files, copy the backup's three in, and the repository is whole: the pack verifies, `git fsck` is silent, and the full thirteen commits read again. The `.rev` file is derived, like the index — copying it saves Git from writing it again, and deleting it would have cost nothing.

This works because the repair is at the file level and the object store is content-addressed. There is no merge, no reconstruction and no judgement call: a pack is either the bytes that hash to its name or it is garbage.

## A damaged loose object

```console runnable
$ cd ../yard; cp -r ../yard ../loosedmg; cd ../loosedmg

$ L=$(git rev-parse HEAD:ledger.md); F=.git/objects/$(echo "$L" | cut -c1-2)/$(echo "$L" | cut -c3-); print "$F"
.git/objects/0b/6addcc158a7c268cb84191b970da165acb57e2

$ chmod u+w "$F"; printf "ZZZZ" | dd of="$F" bs=1 seek=12 conv=notrunc status=none

$ git fsck 2>&1 | head -4
error: inflate: data stream error (invalid distance too far back)
error: unable to unpack header of .git/objects/0b/6addcc158a7c268cb84191b970da165acb57e2
error: 0b6addcc158a7c268cb84191b970da165acb57e2: object corrupt or missing: .git/objects/0b/6addcc158a7c268cb84191b970da165acb57e2
missing blob 0b6addcc158a7c268cb84191b970da165acb57e2

$ git fsck >/dev/null 2>&1; print "status $?"
status 3

$ git show HEAD:ledger.md >/dev/null 2>&1; print "status $?"
status 128
```

Same four bytes of vandalism, this time in the loose object holding the newest version of `ledger.md`. `git fsck` reports it the way the previous lesson's corrupt object was reported — an inflate error, an unreadable header, and the connectivity walk calling it missing — and exits 3.

## The repair that does nothing

```console runnable
$ git -C ../backup cat-file -p "$L" | git hash-object -w -t blob --stdin
0b6addcc158a7c268cb84191b970da165acb57e2

$ git fsck >/dev/null 2>&1; print "status $?"
status 3

$ cmp ../backup/$F "$F"; print "status $?"
../backup/.git/objects/0b/6addcc158a7c268cb84191b970da165acb57e2 .git/objects/0b/6addcc158a7c268cb84191b970da165acb57e2 differ: char 13, line 1
status 1
```

This is the trap. Asking the backup for the object and writing it into the damaged repository prints the right object name, and changes nothing: `git fsck` still exits 3, and the file on disk still differs from the backup's copy at byte 13.

`git hash-object -w` hashes its input, sees that an object with that name is already in the store, and does not write. That check is what makes writing objects cheap, and it has no idea the existing file is rubbish — the name is all it compares. Every object-writing command in Git behaves this way, so a repair that only adds the good copy is a repair that never happened.

## The repair that works

```console runnable
$ rm -f "$F"

$ git -C ../backup cat-file -p "$L" | git hash-object -w -t blob --stdin
0b6addcc158a7c268cb84191b970da165acb57e2

$ cmp ../backup/$F "$F"; print "status $?"
status 0

$ git fsck; print "status $?"
status 0

$ git show HEAD:ledger.md | tail -1
a late entry
```

Delete the damaged file first, then write the object. Now there is nothing to skip: the file appears, `cmp` finds it identical to the backup's copy, `git fsck` is silent and the content reads back.

The bytes match because both sides are the same object compressed the same way by the same Git. What the check really proves is that the restored object is the one the history asked for — it hashes to the name the tree points at, or `git fsck` would still be complaining.

## The index is not data

```console runnable
$ cd ../yard; cp -r ../yard ../noidx; cd ../noidx

$ I=$(ls .git/objects/pack/*.idx); sha1sum "$I"
58996e8ea366e191d1b43f81930d5eecaa5152d2  .git/objects/pack/pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.idx

$ mv "$I" ../idx.saved; ls .git/objects/pack
pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.pack
pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.rev

$ git log --oneline 2>&1 | head -1
error: Could not read ec2089efdaacdc604997a285687aeb42fba43fb2

$ git log --oneline >/dev/null 2>&1; print "status $?"
status 128

$ git count-objects -v 2>&1 | head -6
warning: no corresponding .idx: .git/objects/pack/pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.pack
warning: no corresponding .idx: .git/objects/pack/pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.rev
count: 3
size: 12
in-pack: 0
packs: 0

$ git fsck >/dev/null 2>&1; print "status $?"
status 10

$ git index-pack .git/objects/pack/*.pack
4aa693409d57bcf73beb2ee53fbbdc523435fcd4

$ sha1sum .git/objects/pack/*.idx
58996e8ea366e191d1b43f81930d5eecaa5152d2  .git/objects/pack/pack-4aa693409d57bcf73beb2ee53fbbdc523435fcd4.idx

$ cmp ../idx.saved .git/objects/pack/*.idx; print "status $?"
status 0

$ git index-pack --verify .git/objects/pack/*.pack; print "status $?"
status 0

$ git log --oneline | wc -l
13
```

Deleting the pack index blinds the store completely. `git count-objects` reports zero objects in zero packs and counts the pack and its reverse index as two files of garbage, because without an index Git cannot tell what is inside a pack. `git log` cannot read the commit it was pointed at, `git fsck` exits 10, and nothing is actually lost.

`git index-pack` reads the pack, writes the index back, and prints the pack's name. The new file has the same SHA-1 checksum as the one that was deleted, `cmp` says it is byte for byte the same file, and `--verify` confirms the pack and index agree. Thirteen commits again, with no backup involved.

That is the division worth remembering. Indexes, reverse indexes, commit-graphs and multi-pack indexes are derived — any of them can be deleted and rebuilt from the objects. Objects cannot be derived from anything, and for those the only repair is a copy somebody kept.

## Practice

```task
id: repair-read-the-pack
title: Read the pack
goal: |
  Work in `~/lab/maintenance-and-integrity/reading/yard`.

  Describe the store without changing it. Write four files in the directory above the yard:

  - `../objects.txt`: the number of object lines `git verify-pack -v` prints for the pack;
  - `../chain.txt`: the chain-length line from `git verify-pack -s`;
  - `../status.txt`: the exit status of `git verify-pack -s`;
  - `../loose.txt`: the `count:` line of `git count-objects -v`.
hints:
  - 'The last two lines of the verbose output are statistics, not objects.'
  - 'An object line starts with a forty-character object name, and so does one of the statistics lines; `grep -c "^[0-9a-f]\{40\} "` is the safe count.'
  - 'The pack index is the argument `git verify-pack` wants.'
checks:
  - name: Every object in the pack
    run: "cd /home/learner/lab/maintenance-and-integrity/reading && cat objects.txt"
    expect: "43"
  - name: Four deltas, one deep
    run: "cd /home/learner/lab/maintenance-and-integrity/reading && cat chain.txt"
    expect: "chain length = 1: 4 objects"
  - name: Nothing wrong with it
    run: "cd /home/learner/lab/maintenance-and-integrity/reading && cat status.txt"
    expect: "0"
  - name: And three objects outside it
    run: "cd /home/learner/lab/maintenance-and-integrity/reading && cat loose.txt"
    expect: "count: 3"
setup: |
  REPAIR_DIR=/home/learner/lab/maintenance-and-integrity/reading
  @include shared/repair-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/reading/yard
  git verify-pack -v .git/objects/pack/*.idx | grep -c "^[0-9a-f]\{40\} " > ../objects.txt
  git verify-pack -s .git/objects/pack/*.idx | grep "chain length" > ../chain.txt
  git verify-pack -s .git/objects/pack/*.idx > /dev/null 2>&1
  echo $? > ../status.txt
  git count-objects -v | grep "^count:" > ../loose.txt
  cat ../objects.txt ../chain.txt ../status.txt ../loose.txt
```

```task
id: repair-classify-pack-damage
title: Classify pack damage
goal: |
  Work in `~/lab/maintenance-and-integrity/damage/yard`.

  Overwrite eight bytes at offset 900 of the pack with `X`, then collect what each tool says. Write four files in the directory above the yard:

  - `../verify.txt`: the exit status of `git verify-pack -s` on the pack;
  - `../fsck.txt`: the exit status of `git fsck`;
  - `../checksum.txt`: the number of lines of `git fsck` output that mention `pack checksum mismatch`;
  - `../log.txt`: the exit status of `git log --oneline`.
hints:
  - 'Pack files are read-only; `chmod u+w` first.'
  - '`printf "XXXXXXXX" | dd of=<pack> bs=1 seek=900 conv=notrunc status=none` overwrites in place.'
  - '`git fsck` writes its report on standard error, so redirect with `2>&1` before counting lines.'
checks:
  - name: The pack does not verify
    run: "cd /home/learner/lab/maintenance-and-integrity/damage && cat verify.txt"
    expect: "1"
  - name: A different status than a bad object
    run: "cd /home/learner/lab/maintenance-and-integrity/damage && cat fsck.txt"
    expect: "6"
  - name: The trailing checksum is reported once
    run: "cd /home/learner/lab/maintenance-and-integrity/damage && cat checksum.txt"
    expect: "1"
  - name: And history stops reading
    run: "cd /home/learner/lab/maintenance-and-integrity/damage && cat log.txt"
    expect: "128"
setup: |
  REPAIR_DIR=/home/learner/lab/maintenance-and-integrity/damage
  @include shared/repair-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/damage/yard
  P=$(ls .git/objects/pack/*.pack)
  chmod u+w "$P"
  printf 'XXXXXXXX' | dd of="$P" bs=1 seek=900 conv=notrunc status=none
  git verify-pack -s "$P" > /dev/null 2>&1
  echo $? > ../verify.txt
  git fsck > /dev/null 2>&1
  echo $? > ../fsck.txt
  git fsck 2>&1 | grep -c "pack checksum mismatch" > ../checksum.txt
  git log --oneline > /dev/null 2>&1
  echo $? > ../log.txt
  cat ../verify.txt ../fsck.txt ../checksum.txt ../log.txt
```

```task
id: repair-restore-one-object
title: Restore one object from the backup
goal: |
  Work in `~/lab/maintenance-and-integrity/restore/yard`, with the verified copy at `../backup`.

  Overwrite four bytes at offset 12 of the loose object holding the current content of `ledger.md`, then restore that object from the backup until `git fsck` is silent again. Write four files in the directory above the yard:

  - `../before.txt`: the exit status of `git fsck` while the object is damaged;
  - `../same.txt`: `yes` if the object name the restore wrote back is the one the tree asks for, `no` otherwise;
  - `../after.txt`: the exit status of `git fsck` after the repair;
  - `../line.txt`: the last line of `git show HEAD:ledger.md`.
hints:
  - '`git -C ../backup cat-file -p <object>` prints the content the backup holds.'
  - '`git hash-object -w -t blob --stdin` writes it back and prints the name it got.'
  - 'Writing an object Git already has is a no-op, whatever state the file on disk is in.'
checks:
  - name: Damaged
    run: "cd /home/learner/lab/maintenance-and-integrity/restore && cat before.txt"
    expect: "3"
  - name: The same object came back
    run: "cd /home/learner/lab/maintenance-and-integrity/restore && cat same.txt"
    expect: "yes"
  - name: Repaired
    run: "cd /home/learner/lab/maintenance-and-integrity/restore && cat after.txt"
    expect: "0"
  - name: And the content reads
    run: "cd /home/learner/lab/maintenance-and-integrity/restore && cat line.txt"
    expect: "a late entry"
setup: |
  REPAIR_DIR=/home/learner/lab/maintenance-and-integrity/restore
  @include shared/repair-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/restore/yard
  L=$(git rev-parse HEAD:ledger.md)
  F=.git/objects/$(echo "$L" | cut -c1-2)/$(echo "$L" | cut -c3-)
  chmod u+w "$F"
  printf 'ZZZZ' | dd of="$F" bs=1 seek=12 conv=notrunc status=none
  git fsck > /dev/null 2>&1
  echo $? > ../before.txt
  rm -f "$F"
  NEW=$(git -C ../backup cat-file -p "$L" | git hash-object -w -t blob --stdin)
  if [ "$NEW" = "$L" ]; then echo yes > ../same.txt; else echo no > ../same.txt; fi
  git fsck > /dev/null 2>&1
  echo $? > ../after.txt
  git show HEAD:ledger.md | tail -1 > ../line.txt
  cat ../before.txt ../same.txt ../after.txt ../line.txt
```

```task
id: repair-rebuild-the-index
title: Rebuild the index
goal: |
  Work in `~/lab/maintenance-and-integrity/rebuild/yard`.

  Move the pack index out of the repository to `../idx.saved`, confirm the store is blind without it, then rebuild it from the pack. Write four files in the directory above the yard:

  - `../blind.txt`: the `in-pack:` line of `git count-objects -v` while the index is gone;
  - `../identical.txt`: `identical` if the rebuilt index is byte for byte the file that was moved away, `different` otherwise;
  - `../verify.txt`: the exit status of `git index-pack --verify` on the pack;
  - `../log.txt`: the number of commits `git log --oneline` prints afterwards.
hints:
  - '`git index-pack <pack>` writes the index beside the pack it reads.'
  - '`cmp` exits 0 when two files are identical.'
  - 'The index is derived from the pack, so nothing here needs the backup.'
checks:
  - name: Blind without the index
    run: "cd /home/learner/lab/maintenance-and-integrity/rebuild && cat blind.txt"
    expect: "in-pack: 0"
  - name: Rebuilt exactly
    run: "cd /home/learner/lab/maintenance-and-integrity/rebuild && cat identical.txt"
    expect: "identical"
  - name: Pack and index agree
    run: "cd /home/learner/lab/maintenance-and-integrity/rebuild && cat verify.txt"
    expect: "0"
  - name: History reads again
    run: "cd /home/learner/lab/maintenance-and-integrity/rebuild && cat log.txt"
    expect: "13"
setup: |
  REPAIR_DIR=/home/learner/lab/maintenance-and-integrity/rebuild
  @include shared/repair-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/rebuild/yard
  I=$(ls .git/objects/pack/*.idx)
  mv "$I" ../idx.saved
  git count-objects -v 2>/dev/null | grep "^in-pack:" > ../blind.txt
  git index-pack .git/objects/pack/*.pack > /dev/null
  if cmp -s ../idx.saved .git/objects/pack/*.idx; then echo identical > ../identical.txt; else echo different > ../identical.txt; fi
  git index-pack --verify .git/objects/pack/*.pack > /dev/null 2>&1
  echo $? > ../verify.txt
  git log --oneline | wc -l > ../log.txt
  cat ../blind.txt ../identical.txt ../verify.txt ../log.txt
```

## Check yourself

```quiz
id: repair-hash-object-noop
question: "A corrupt loose object is still on disk. You pipe the correct content from a verified backup into `git hash-object -w -t blob --stdin`, and it prints exactly the object name you wanted. `git fsck` still reports the object as corrupt. Why?"
options:
  - id: a
    text: "An object with that name already exists, so Git wrote nothing — it compares the name, not the file"
    correct: true
  - id: b
    text: "The content from the backup differs, so a different object was written"
  - id: c
    text: "`--stdin` writes to the index, not to the object store"
  - id: d
    text: "`git fsck` caches its previous report and needs `--no-cache` to look again"
explanation: |
  Writing an object Git already has is a no-op by design, and that decision is made on the object name alone. The damaged file is never examined, so it is never replaced. Delete it first, then write the object, and the repair takes effect.
```

```quiz
id: repair-what-is-derived
question: "Someone deletes every `.idx`, `.rev` and `commit-graph` file in a repository, keeping the packs and loose objects. What has been lost?"
options:
  - id: a
    text: "Nothing — all three are derived from the objects and can be rebuilt, by `git index-pack` and the commands that wrote them"
    correct: true
  - id: b
    text: "The packs, since Git cannot read a pack whose index is missing and will garbage-collect it"
  - id: c
    text: "The delta chains, which have to be recomputed by a full repack"
  - id: d
    text: "Reachability, which can only be restored from a backup of the index files"
explanation: |
  Indexes, reverse indexes and graph files are accelerators derived from object data. A repository without them is slow to read and, until the pack index is rebuilt, unable to see inside its packs at all — `git count-objects` even calls the pack garbage — but nothing is gone. Object data is the only thing a backup is really for.
```

```quiz
id: repair-pack-name
question: "A damaged pack is replaced by a file of the same name taken from a backup. Why is that safe without comparing contents first?"
options:
  - id: a
    text: "A pack's name is the hash of its contents, so a file with that name either verifies or is itself damaged — and `git verify-pack` says which"
    correct: true
  - id: b
    text: "Git reconstructs any mismatched objects from the loose object store when it opens the pack"
  - id: c
    text: "The pack index records the expected pack name, and Git refuses to use a pack that disagrees"
  - id: d
    text: "Packs are append-only, so an older copy of a pack is always a prefix of a newer one"
explanation: |
  Pack file names come from a hash over their contents, which is why the backup's copy has the same name as the one it replaces. The copy still gets verified after the swap, and `git fsck` is the final word — but there is no risk of silently pulling in a pack that belongs to a different history.
```

```quiz
id: repair-silent-until-read
question: "A pack is damaged in the middle. `git status` and `git commit` keep working for days, and then `git log` dies partway through the history. What does that tell you about detecting corruption?"
options:
  - id: a
    text: "Damage is only noticed when something reads the damaged bytes, so integrity checks have to be scheduled rather than waited for"
    correct: true
  - id: b
    text: "The damage happened the moment `git log` was run, and earlier commands were safe"
  - id: c
    text: "Only read-only commands notice corruption; writing commands repair it as they go"
  - id: d
    text: "`git status` verifies the pack checksum on every run, so the damage must be in the index instead"
explanation: |
  Nothing in Git checks a pack it does not need to read, which is why a repository can appear healthy long after it stopped being so. A periodic `git fsck` — the scheduled maintenance of the earlier lessons in this module — is what turns a silent problem into a dated report, while a verified backup from before the damage still exists.
```
