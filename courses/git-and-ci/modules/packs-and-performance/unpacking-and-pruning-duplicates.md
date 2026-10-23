---
id: unpacking-and-pruning-duplicates
title: "Unpacking and pruning duplicates"
summary: "`git unpack-objects` takes a pack apart into loose objects, which is useful for recovery and expensive in disk. This lesson expands a pack into an empty store, measures what that costs, then creates the loose-plus-packed duplication deliberately and clears it with `git prune-packed`."
minutes: 90
objectives:
  - "Expand a pack into an empty object store with `git unpack-objects`"
  - "Preview an expansion with `-n` and confirm nothing was written"
  - "Read the loose object layout: the two-character fan-out directories and their contents"
  - "Compare the `size` and `size-pack` fields of `git count-objects -v`"
  - "Explain why running `git unpack-objects` twice changes nothing"
  - "Recognise `prune-packable` as the count of loose objects that are also in a pack"
  - "Preview removals with `git prune-packed -n` and read its `rm -f` lines"
  - "Remove duplicate loose objects with `git prune-packed`"
  - "Explain why a loose object that is in no pack survives both `prune-packed` and `repack`"
  - "Name the command that does the pruning for you in ordinary use"
sources:
  - title: "git-unpack-objects(1)"
    url: https://git-scm.com/docs/git-unpack-objects
  - title: "git-prune-packed(1)"
    url: https://git-scm.com/docs/git-prune-packed
  - title: "git-count-objects(1)"
    url: https://git-scm.com/docs/git-count-objects
resources:
  - title: "git-repack(1)"
    url: https://git-scm.com/docs/git-repack
    kind: reference
    note: "`-d` runs `git prune-packed` for you, which is why you rarely type it."
  - title: "Git Internals — Packfiles"
    url: https://git-scm.com/book/en/v2/Git-Internals-Packfiles
    kind: article
    note: "The loose-to-packed story from the other end."
---

## The other direction

`git index-pack` installs a pack as a pack. `git unpack-objects` does the opposite: it reads a pack and writes every object in it as a loose file, leaving no pack behind. It is the command behind `git clone`'s handling of a tiny fetch, the command you reach for when a pack is damaged and you want whatever objects can still be read out of it, and the command to avoid on anything large.

It reads only from standard input — there is no filename argument — so every invocation has a redirect in it. The dry run comes first.

```console runnable
$ git unpack-objects -n < ../all.pack; print "status $?"
status 0

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 0
packs: 0
```

`-n` does everything except write: the pack is read and checked, and the object store is still empty afterwards. On a terminal you would also see a progress meter on standard error, which the capture here leaves out.

```console runnable
$ git unpack-objects < ../all.pack; print "status $?"
status 0

$ git count-objects -v
count: 39
size: 156
in-pack: 0
packs: 0
size-pack: 0
prune-packable: 0
garbage: 0
size-garbage: 0

$ find objects -type f | wc -l
39

$ find objects -type d -name "??" | wc -l
38

$ find objects -type d -name "??" | sort | head -3
objects/07
objects/15
objects/1a

$ ls objects/73
0eefddf067e01fa03d6f6fab27fe1e64df758b
aef0597a022bf12ee9b8e64bd12679cdaf6887
```

Thirty-nine objects, thirty-nine files, and the store has gained no packs at all. The files sit in directories named after the first two characters of each object's name, which is the fan-out that keeps any one directory small; there are thirty-eight of them for thirty-nine objects because two objects happen to start with the same byte, and `objects/73` holds both.

The `size` field is where the cost shows. It is disk usage in kibibytes, not content size, and a loose object occupies at least one filesystem block however little it holds — four kibibytes here. Thirty-nine objects of a few hundred bytes each therefore cost a hundred and fifty-six kibibytes on disk, against five for the pack holding exactly the same content. Loose objects also compress individually, with no deltas between them, so even without block rounding they would lose.

What they buy is directness: one object, one file, readable and writable without touching anything else. That is why Git writes new objects loose and packs them later, and why an interrupted operation can leave objects behind without corrupting a pack.

```console runnable
$ H=$(git --git-dir=../book/.git rev-parse HEAD)

$ git update-ref refs/heads/main $H

$ git log --oneline | wc -l
13

$ git cat-file -p HEAD:mill.md
The mill runs on Tuesday.
```

The same rule as the last lesson: objects plus a ref is history. Nothing about the loose form changes what `git log` and `git cat-file` can do — the object layer is below them, and they cannot tell.

```console runnable
$ git unpack-objects < ../all.pack; print "status $?"
status 0

$ git count-objects -v | head -4
count: 39
size: 156
in-pack: 0
packs: 0
```

Running it again is a no-op. `git unpack-objects` checks whether each object already exists before writing it, so a second pass over the same pack writes nothing and reports success. That is also what makes it safe to use for recovery: expanding a pack over a store that already has most of it costs reading, not damage.

## Making duplicates on purpose

Now index the same pack into the same repository, so that every object exists twice — once loose, once in the pack.

```console runnable
$ git index-pack --stdin < ../all.pack
pack	15671805a33d1a08fc796b144317c76ed3cdb1e1

$ git count-objects -v
count: 39
size: 156
in-pack: 39
packs: 1
size-pack: 5
prune-packable: 39
garbage: 0
size-garbage: 0
```

`git count-objects -v` reports both populations: thirty-nine loose, thirty-nine in a pack, and a third field that names the overlap. `prune-packable` is the number of loose objects that also exist in a pack, and it is exactly the garbage this lesson is about. A hundred and fifty-six kibibytes of files that answer no question the five-kibibyte pack cannot answer.

This situation is not contrived. It is what `git gc` and `git repack` produce halfway through their work: objects are packed first and the redundant loose copies are removed afterwards. Interrupt one, or run `git repack` without `-d`, and this is the state you are left in.

```console runnable
$ git prune-packed -n | head -3
rm -f ./objects/07/7902b42bf8bd2ec616f42758734e7c2b40b5d7
rm -f ./objects/15/271c2956f4cf6e771ae6b7a742683e752e4fda
rm -f ./objects/1a/40b11920311c45156cadf567bb90c7fac834fe

$ git prune-packed -n | wc -l
39

$ git prune-packed -n | grep -c "^rm -f ./objects/"
39

$ git count-objects -v | head -2
count: 39
size: 156
```

`git prune-packed -n` prints what it would delete, one `rm -f` line per object, in the form of a shell command you could run yourself. Thirty-nine lines, thirty-nine objects, every one of them a path under `objects/`. Nothing is removed: the count is unchanged afterwards.

```console runnable
$ git prune-packed; print "status $?"
status 0

$ git count-objects -v
count: 0
size: 0
in-pack: 39
packs: 1
size-pack: 5
prune-packable: 0
garbage: 0
size-garbage: 0

$ find objects -type d -name "??" | wc -l
0

$ git log --oneline | wc -l
13
```

Without `-n` the loose copies go, the count drops to zero, and the fan-out directories go with them — `prune-packed` removes a directory once it has emptied it. In-pack is still thirty-nine, the history is still thirteen commits, and the repository has gone from a hundred and sixty-one kibibytes of objects to five.

## What it will not touch

`prune-packed` only removes a loose object when the same object is in a pack. A loose object that is in no pack is the only copy there is, and it stays.

```console runnable
$ L=$(print "A loose note." | git hash-object -w --stdin)

$ print $L
4e599d1cf68141d9a5376bff7ff8672ae22f6b95

$ git count-objects -v | head -2
count: 1
size: 4

$ git prune-packed; print "status $?"
status 0

$ git count-objects -v | head -2
count: 1
size: 4

$ git cat-file -p $L
A loose note.
```

The note is written, the count goes to one, and `git prune-packed` leaves it exactly where it is — nothing in a pack matches it, so there is nothing redundant to remove. That is the safety property that makes the command uninteresting to think about: it can never lose data, because everything it deletes exists somewhere else.

```console runnable
$ git repack -adq

$ git count-objects -v | head -4
count: 1
size: 4
in-pack: 39
packs: 1

$ git cat-file -p $L; print "status $?"
A loose note.
status 0

$ git log --oneline | wc -l
13
```

Even a full `git repack -ad` leaves it alone. Repacking packs what is reachable from the refs, and this blob is reachable from nothing: no commit mentions it, no ref points at it. So it is not packed, and `-d`, which deletes redundant packs and loose copies, finds nothing redundant about it. Removing an unreachable object is a different command with a different safety argument — `git prune`, with its expiry window — and that belongs with the rest of maintenance in [[maintenance-and-integrity]].

In ordinary use you will not type `git prune-packed` at all. `git repack -d` runs it for you once the new pack is in place, and `git gc` runs `git repack -d`. Knowing it exists matters for the two cases where the automatic path does not apply: an interrupted repack that left the duplicates behind, and a deliberate `git unpack-objects` that you now want to undo.

## Practice

```task
id: unpack-expand-a-pack
title: Expand a pack into an empty store
goal: |
  Work in `~/lab/packs-and-performance/expand`, where `book` is a repository and `all.pack` is a pack of everything in it.

  Make an empty bare repository `loose.git` whose initial branch is `main`. Preview the expansion with `git unpack-objects -n`, then do it for real, then point `refs/heads/main` at the commit `book` has at `HEAD`.

  Write four files in `~/lab/packs-and-performance/expand`:

  - `dry.txt`: two lines — the exit status of the dry run, and the number after `count:` in `git count-objects -v` once it has finished;
  - `after.txt`: the `count:`, `in-pack:` and `packs:` lines of `git count-objects -v` after the real expansion, in that order;
  - `dirs.txt`: the number of two-character directories under `objects`;
  - `log.txt`: the number of commits reachable from `main` once the ref is set.
hints:
  - '`git unpack-objects` has no filename argument; feed it `< ../all.pack`.'
  - '`git count-objects -v | grep -E "^(count|in-pack|packs):"` picks the three lines.'
  - '`find objects -type d -name "??"` lists the fan-out directories.'
checks:
  - name: The dry run wrote nothing
    run: "cd /home/learner/lab/packs-and-performance/expand && cat dry.txt"
    expect: |
      0
      0
  - name: Thirty-nine loose objects and no pack
    run: "cd /home/learner/lab/packs-and-performance/expand && cat after.txt"
    expect: |
      count: 39
      in-pack: 0
      packs: 0
  - name: Two objects share a fan-out directory
    run: "cd /home/learner/lab/packs-and-performance/expand && cat dirs.txt"
    expect: "38"
  - name: And the history is all there
    run: "cd /home/learner/lab/packs-and-performance/expand && cat log.txt"
    expect: "13"
setup: |
  PACK_DIR=/home/learner/lab/packs-and-performance/expand
  @include shared/pack-start.sh
  cd /home/learner/lab/packs-and-performance/expand/book
  git rev-list --objects --all | git pack-objects --stdout --delta-base-offset > ../all.pack
solution: |
  cd ~/lab/packs-and-performance/expand
  H=$(git -C book rev-parse HEAD)
  git init -q --bare -b main loose.git
  cd loose.git
  git unpack-objects -n < ../all.pack
  echo $? > ../dry.txt
  git count-objects -v | grep '^count:' | cut -d' ' -f2 >> ../dry.txt
  git unpack-objects < ../all.pack
  git count-objects -v | grep -E '^(count|in-pack|packs):' > ../after.txt
  find objects -type d -name "??" | wc -l > ../dirs.txt
  git update-ref refs/heads/main "$H"
  git log --oneline | wc -l > ../log.txt
  cat ../dry.txt ../after.txt ../dirs.txt ../log.txt
```

```task
id: unpack-find-the-duplicates
title: Count what is stored twice
goal: |
  Work in `~/lab/packs-and-performance/both`, which holds `book` and `all.pack`.

  Build a bare repository `twice.git` on `main` that holds every object both ways: expand the pack into it with `git unpack-objects`, then index the same pack into it with `git index-pack --stdin`. Then preview the duplicate removal without doing it.

  Write four files in `~/lab/packs-and-performance/both`:

  - `state.txt`: the `count:`, `in-pack:`, `packs:` and `prune-packable:` lines of `git count-objects -v`, in that order;
  - `lines.txt`: the number of lines `git prune-packed -n` prints;
  - `rm.txt`: how many of those lines begin with `rm -f ./objects/`;
  - `still.txt`: the number after `count:` once the preview has run.
hints:
  - 'Expand first, then index — the order does not matter, but both must happen.'
  - '`git count-objects -v | grep -E "^(count|in-pack|packs|prune-packable):"` picks the four lines.'
  - '`grep -c` counts matching lines.'
checks:
  - name: Every object is stored twice
    run: "cd /home/learner/lab/packs-and-performance/both && cat state.txt"
    expect: |
      count: 39
      in-pack: 39
      packs: 1
      prune-packable: 39
  - name: One line per redundant object
    run: "cd /home/learner/lab/packs-and-performance/both && cat lines.txt"
    expect: "39"
  - name: Each one an rm of a loose object
    run: "cd /home/learner/lab/packs-and-performance/both && cat rm.txt"
    expect: "39"
  - name: And the preview removed nothing
    run: "cd /home/learner/lab/packs-and-performance/both && cat still.txt"
    expect: "39"
setup: |
  PACK_DIR=/home/learner/lab/packs-and-performance/both
  @include shared/pack-start.sh
  cd /home/learner/lab/packs-and-performance/both/book
  git rev-list --objects --all | git pack-objects --stdout --delta-base-offset > ../all.pack
solution: |
  cd ~/lab/packs-and-performance/both
  git init -q --bare -b main twice.git
  cd twice.git
  git unpack-objects < ../all.pack
  git index-pack --stdin < ../all.pack
  git count-objects -v | grep -E '^(count|in-pack|packs|prune-packable):' > ../state.txt
  git prune-packed -n | wc -l > ../lines.txt
  git prune-packed -n | grep -c '^rm -f \./objects/' > ../rm.txt
  git count-objects -v | grep '^count:' | cut -d' ' -f2 > ../still.txt
  cat ../state.txt ../lines.txt ../rm.txt ../still.txt
```

```task
id: unpack-prune-the-duplicates
title: Clear the duplicates
goal: |
  Work in `~/lab/packs-and-performance/clean`, which holds `book` and `all.pack`.

  Build `clean.git`, a bare repository on `main` holding every object both loose and packed, exactly as in the previous task, and point `refs/heads/main` at `book`'s `HEAD`. Then remove the redundant loose copies.

  Write four files in `~/lab/packs-and-performance/clean`:

  - `after.txt`: the `count:`, `in-pack:`, `packs:` and `prune-packable:` lines of `git count-objects -v` afterwards, in that order;
  - `dirs.txt`: the number of two-character directories left under `objects`;
  - `log.txt`: the number of commits reachable from `main`;
  - `mill.txt`: the content of `mill.md` at that commit.
hints:
  - '`git prune-packed` with no options does the removal.'
  - 'It deletes the fan-out directories it empties.'
  - 'Nothing about the history should change.'
checks:
  - name: The loose copies are gone
    run: "cd /home/learner/lab/packs-and-performance/clean && cat after.txt"
    expect: |
      count: 0
      in-pack: 39
      packs: 1
      prune-packable: 0
  - name: Along with their directories
    run: "cd /home/learner/lab/packs-and-performance/clean && cat dirs.txt"
    expect: "0"
  - name: The history is untouched
    run: "cd /home/learner/lab/packs-and-performance/clean && cat log.txt"
    expect: "13"
  - name: And still readable
    run: "cd /home/learner/lab/packs-and-performance/clean && cat mill.txt"
    expect: "The mill runs on Tuesday."
setup: |
  PACK_DIR=/home/learner/lab/packs-and-performance/clean
  @include shared/pack-start.sh
  cd /home/learner/lab/packs-and-performance/clean/book
  git rev-list --objects --all | git pack-objects --stdout --delta-base-offset > ../all.pack
solution: |
  cd ~/lab/packs-and-performance/clean
  H=$(git -C book rev-parse HEAD)
  git init -q --bare -b main clean.git
  cd clean.git
  git unpack-objects < ../all.pack
  git index-pack --stdin < ../all.pack
  git update-ref refs/heads/main "$H"
  git prune-packed
  git count-objects -v | grep -E '^(count|in-pack|packs|prune-packable):' > ../after.txt
  find objects -type d -name "??" | wc -l > ../dirs.txt
  git log --oneline | wc -l > ../log.txt
  git cat-file -p HEAD:mill.md > ../mill.txt
  cat ../after.txt ../dirs.txt ../log.txt ../mill.txt
```

```task
id: unpack-keep-the-unique
title: Watch an unpacked object survive
goal: |
  Work in `~/lab/packs-and-performance/survive/book`, a repository whose objects are all in one pack.

  Write the text `A loose note.` into the object database as a loose blob, then run `git prune-packed`, then run `git repack -adq`. The blob is reachable from nothing, and should still be there at the end of all three.

  Write four files in the directory above the book:

  - `../before.txt`: the `count:` and `prune-packable:` lines of `git count-objects -v` after writing the blob;
  - `../after.txt`: the same two lines after `git prune-packed`;
  - `../packed.txt`: the `count:` and `in-pack:` lines after `git repack -adq`;
  - `../content.txt`: the blob's content, read back out of the object database by its object name.
hints:
  - '`echo "A loose note." | git hash-object -w --stdin` writes it and prints its name.'
  - 'Capture that name in a variable; nothing else will tell you what it is.'
  - '`git cat-file -p` prints a blob''s content.'
checks:
  - name: One loose object, redundant with nothing
    run: "cd /home/learner/lab/packs-and-performance/survive && cat before.txt"
    expect: |
      count: 1
      prune-packable: 0
  - name: Pruning leaves it alone
    run: "cd /home/learner/lab/packs-and-performance/survive && cat after.txt"
    expect: |
      count: 1
      prune-packable: 0
  - name: And so does a full repack
    run: "cd /home/learner/lab/packs-and-performance/survive && cat packed.txt"
    expect: |
      count: 1
      in-pack: 39
  - name: The content reads back
    run: "cd /home/learner/lab/packs-and-performance/survive && cat content.txt"
    expect: "A loose note."
setup: |
  PACK_DIR=/home/learner/lab/packs-and-performance/survive
  @include shared/pack-start.sh
solution: |
  cd ~/lab/packs-and-performance/survive/book
  L=$(echo "A loose note." | git hash-object -w --stdin)
  git count-objects -v | grep -E '^(count|prune-packable):' > ../before.txt
  git prune-packed
  git count-objects -v | grep -E '^(count|prune-packable):' > ../after.txt
  git repack -adq
  git count-objects -v | grep -E '^(count|in-pack):' > ../packed.txt
  git cat-file -p "$L" > ../content.txt
  cat ../before.txt ../after.txt ../packed.txt ../content.txt
```

## Check yourself

```quiz
id: unpack-size-field
question: "`git count-objects -v` reports `size: 156` loose and `size-pack: 5` for the same thirty-nine objects. Why the difference?"
options:
  - id: a
    text: "Each loose object takes a whole filesystem block and is compressed alone, while the pack shares one file and uses deltas"
    correct: true
  - id: b
    text: "Loose objects are stored uncompressed; packing compresses them"
  - id: c
    text: "`size` counts the objects twice because they are also in the pack"
  - id: d
    text: "`size-pack` excludes the index, which holds most of the data"
explanation: |
  Both fields are disk usage in kibibytes. Thirty-nine files at a four-kibibyte block each is a hundred and fifty-six, whatever the objects actually hold; the pack puts all thirty-nine in one file and deltifies ten of them. Loose objects are zlib-compressed too — the difference is per-file overhead and the absence of deltas, not the absence of compression.
```

```quiz
id: unpack-prune-packable
question: "What does the `prune-packable` field of `git count-objects -v` count?"
options:
  - id: a
    text: "Loose objects that also exist in a pack, and can therefore be deleted safely"
    correct: true
  - id: b
    text: "Objects that no ref reaches, and that `git prune` would remove"
  - id: c
    text: "Objects in packs that are no longer reachable and could be dropped on the next repack"
  - id: d
    text: "Loose objects old enough to pass the two-week expiry window"
explanation: |
  It is the overlap between the loose store and the packs, which is exactly what `git prune-packed` removes. Unreachability is a different question with a different command — `git prune` — and a different risk profile, because removing the only copy of an object is not the same as removing the second one.
```

```quiz
id: unpack-survivor
question: "You write a blob with `git hash-object -w`, reference it from nothing, then run `git prune-packed` and `git repack -ad`. What happens to it?"
options:
  - id: a
    text: "It stays loose: nothing in a pack duplicates it, and repacking only packs what the refs reach"
    correct: true
  - id: b
    text: "`git prune-packed` removes it, since no ref needs it"
  - id: c
    text: "`git repack -ad` packs it and then deletes the loose copy"
  - id: d
    text: "It is moved into a cruft pack with its creation time recorded"
explanation: |
  `prune-packed` deletes only objects that exist in a pack as well, and this one does not. `repack -a` packs objects reachable from the refs, and nothing reaches this blob, so it is not a candidate; `-d` then finds nothing redundant. Removing it takes `git prune`, which has an expiry window precisely because unreachable-and-recent is what an in-progress operation looks like.
```

```quiz
id: unpack-who-prunes
question: "When does `git prune-packed` normally run?"
options:
  - id: a
    text: "As part of `git repack -d`, which `git gc` runs"
    correct: true
  - id: b
    text: "On every commit, to keep the loose store small"
  - id: c
    text: "Never automatically — it must always be run by hand"
  - id: d
    text: "Whenever a fetch installs a new pack"
explanation: |
  `git repack -d` removes the packs its new pack made redundant and runs `git prune-packed` to remove the loose copies as well, so the ordinary maintenance path cleans up after itself. Typing it by hand is for the two cases the automatic path misses: a repack that was interrupted between the two steps, and a `git unpack-objects` you want to undo.
```
