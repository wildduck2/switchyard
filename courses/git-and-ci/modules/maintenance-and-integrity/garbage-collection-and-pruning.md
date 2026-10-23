---
id: garbage-collection-and-pruning
title: "Garbage collection and pruning"
summary: "`git gc` is the command people reach for and the one they understand least. This lesson separates it into its parts: what `git prune` deletes and what holds objects back, why unreachable objects survive a collection, what a cruft pack changes, when `--auto` decides to run, and why `--prune=now` is a promise that nothing else is touching the repository."
minutes: 90
objectives:
  - "Create an unreachable object and find it with `git fsck`"
  - "List what `git prune -n` would delete, and see the grace period keep a fresh object"
  - "Explain why a reset-away commit survives pruning until the reflog is expired"
  - "Account for what one `git gc` run does to objects, refs and the commit-graph"
  - "Recognise that `git gc` moves unreachable objects into a cruft pack rather than deleting them"
  - "Use `git gc --prune=now` and say exactly what it drops"
  - "Explain why `git gc --auto` does nothing on a small repository even below its threshold"
  - "Read the two mitigations that make concurrent collection survivable"
  - "Demonstrate that the grace period is decided by file modification time"
sources:
  - title: "git-gc(1)"
    url: https://git-scm.com/docs/git-gc
  - title: "git-prune(1)"
    url: https://git-scm.com/docs/git-prune
resources:
  - title: "git-fsck(1)"
    url: https://git-scm.com/docs/git-fsck
    kind: reference
    note: "Where dangling objects are reported."
  - title: "git-reflog(1)"
    url: https://git-scm.com/docs/git-reflog
    kind: reference
    note: "The expiry that decides when a reset-away commit becomes prunable."
---

## A repository with nothing collected yet

```console runnable
$ git count-objects -v
count: 33
size: 132
in-pack: 0
packs: 0
size-pack: 0
prune-packable: 0
garbage: 0
size-garbage: 0

$ find .git/refs -type f | wc -l
3

$ git config --get gc.auto; print "status $?"
status 1

$ cp -r ../yard ../spare
```

Thirty-three loose objects, no packs, three loose refs, and no `gc.auto` set — the query exits 1 because the key is absent, not because it is false. A copy is taken now for the last two sections, while everything is still loose.

## An object nothing points at

```console runnable
$ B=$(printf "a loose note\n" | git hash-object -w --stdin); print "$B"
82b78cf1d535457b017ffb413a971ad6f0681a75

$ git cat-file -t "$B"
blob

$ git fsck
dangling blob 82b78cf1d535457b017ffb413a971ad6f0681a75

$ git count-objects -v | head -2
count: 34
size: 136
```

`git hash-object -w` writes a blob into the store and tells nobody about it: no ref, no tree, no index entry. That is exactly the state of an object a crashed command left behind, and `git fsck` reports it as dangling. The store is now thirty-four objects, one of which is unreachable.

## What prune would delete

```console runnable
$ git prune -n
82b78cf1d535457b017ffb413a971ad6f0681a75 blob

$ git prune --expire=2.weeks.ago -n; print "status $?"
status 0
```

`git prune -n` names it, with the type, and deletes nothing. The second run is the interesting one: `--expire=2.weeks.ago` prints nothing at all, because the blob was written seconds ago and the expiry date is a floor on age. An unreachable object younger than the date is kept.

Plain `git prune` has no grace period — it deletes every unreachable loose object it finds, whatever its age.

```console runnable
$ git prune; print "status $?"
status 0

$ git cat-file -t "$B"; print "status $?"
fatal: git cat-file: could not get object info
status 128

$ git count-objects -v | head -2
count: 33
size: 132
```

Gone, with `git cat-file` reporting a fatal error and a status of 128, and the store back to thirty-three. Note what `prune` is: a loose-object deleter. It walks `.git/objects/??`, and nothing else.

## What holds an object back

Unreachability is not what most people think it is. A commit that has been reset away is still reachable — from the reflog.

```console runnable
$ printf "stray\n" >> ledger.md; git commit -qam "yard: a stray entry"

$ C=$(git rev-parse HEAD); git reset -q --hard HEAD~1; git cat-file -t "$C"
commit

$ git prune -n; print "status $?"
status 0

$ git reflog expire --expire=now --all

$ git prune -n | wc -l
3

$ git prune; git cat-file -t "$C"; print "status $?"
fatal: git cat-file: could not get object info
status 128
```

The stray commit is reset away and still readable, and `git prune -n` has nothing to say about it. Reflog entries are references for this purpose, exactly as [[undo-and-recovery]] relies on. Expire them and the same command names three objects: the commit, its tree and the changed blob. Then `git prune` takes all three.

This is the whole answer to *why is this object still here*: something points at it. The manual page's list is worth memorising — branches and tags, the index, remote-tracking branches, reflogs, and anything else under `refs/`.

## One collection run

```console runnable
$ git gc; print "status $?"
status 0

$ git count-objects -v | head -5
count: 0
size: 0
in-pack: 33
packs: 1
size-pack: 4

$ find .git/refs -type f | wc -l
0

$ ls .git/objects/info
commit-graph
packs
```

A silent success, and four things happened at once: the loose objects went into a single pack, the three loose refs went into `packed-refs`, a commit-graph was written, and the reflog was expired under its own ninety-day rule. `git gc` is a front end for all of that, which is why its name undersells it — most of what it does is packing, not collecting.

In a terminal the run prints progress as it counts and compresses; what matters here is the state afterwards and the exit status.

## Unreachable does not mean deleted

```console runnable
$ D=$(printf "a second note\n" | git hash-object -w --stdin)

$ git gc; print "status $?"
status 0

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 34
packs: 2

$ ls .git/objects/pack | grep mtimes | wc -l
1

$ git prune -n | wc -l
0

$ git cat-file -t "$D"
blob
```

A second dangling blob, another `git gc`, and look where it went: two packs now, thirty-four objects in them, and one `.mtimes` file. The unreachable blob was written into a cruft pack — the mechanism from [[packs-and-performance]] — with its modification time recorded so the grace period can still be applied to it later. It is no longer loose, which is why `git prune -n` has nothing to delete: prune only ever looks at loose objects.

So after a collection, the unreachable objects are not gone. They are packed, dated, and waiting for a run that is allowed to drop them.

```console runnable
$ git gc --prune=now; print "status $?"
status 0

$ git cat-file -t "$D"; print "status $?"
fatal: git cat-file: could not get object info
status 128

$ ls .git/objects/pack | grep mtimes | wc -l
0

$ git count-objects -v | head -4
count: 0
size: 0
in-pack: 33
packs: 1
```

That run is `--prune=now`: the cruft pack goes, the blob with it, and the store is back to one pack and thirty-three objects. `git cat-file` on the blob now fails with 128.

## When does `--auto` run?

```console runnable
$ git count-objects -v | head -2
count: 33
size: 132

$ git gc --auto; print "status $?"
status 0

$ git count-objects -v | head -2
count: 33
size: 132

$ MANPAGER=cat MANWIDTH=80 git help gc | grep -A5 "^       gc.auto$"
       gc.auto
           When there are approximately more than this many loose objects in
           the repository, git gc --auto will pack them. Some Porcelain
           commands use this command to perform a light-weight garbage
           collection from time to time. The default value is 6700.


$ ls .git/objects/17 | wc -l
2

$ git -c gc.auto=5 -c gc.autoDetach=false gc --auto; print "status $?"
Auto packing the repository for optimum performance.
See "git help gc" for manual housekeeping.
status 0

$ git count-objects -v | head -5
count: 0
size: 0
in-pack: 33
packs: 1
size-pack: 4

$ find .git/refs -type f | wc -l
3
```

The copy still has its thirty-three loose objects, and `git gc --auto` leaves every one of them alone. The default threshold is 6700 loose objects, so that is unsurprising — but the wording in the manual page is the part to notice: *approximately* more than this many. Git does not count the store. It counts one fan-out directory, `objects/17`, and multiplies by 256, which is why a threshold of five is crossed here by two files in that one directory.

With the threshold lowered, the run fires, announces itself and packs the repository. One thing it does not do: the three loose refs are still loose. The automatic path is the light-weight one, and it leaves work for the real `git gc`.

## Why immediate pruning needs a quiet repository

```console runnable
$ MANPAGER=cat MANWIDTH=80 git help gc | grep -A13 "On the other hand, when git gc runs"
       On the other hand, when git gc runs concurrently with another process,
       there is a risk of it deleting an object that the other process is using
       but hasn't created a reference to. This may just cause the other process
       to fail or may corrupt the repository if the other process later adds a
       reference to the deleted object. Git has two features that significantly
       mitigate this problem:

        1. Any object with modification time newer than the --prune date is
           kept, along with everything reachable from it.

        2. Most operations that add an object to the database update the
           modification time of the object if it is already present so that #1
           applies.


$ E=$(printf "in flight\n" | git hash-object -w --stdin); print "$E"
6373454190c09e39c7c67ce62f16a57092d29678

$ git prune --expire=2.weeks.ago -n; print "status $?"
status 0

$ F=.git/objects/$(echo "$E" | cut -c1-2)/$(echo "$E" | cut -c3-); print "$F"
.git/objects/63/73454190c09e39c7c67ce62f16a57092d29678

$ touch -d "3 weeks ago" "$F"

$ git prune --expire=2.weeks.ago -n
6373454190c09e39c7c67ce62f16a57092d29678 blob

$ git prune --expire=2.weeks.ago

$ git cat-file -t "$E"; print "status $?"
fatal: git cat-file: could not get object info
status 128
```

The manual page is direct about the risk, and about the two things that make it survivable: an object newer than the prune date is kept along with everything reachable from it, and most operations that write an existing object refresh its modification time.

The demonstration is the second half of the block. A fresh loose object is immune to `--expire=2.weeks.ago`. Backdate that one file by three weeks with `touch` and the same command names it, then deletes it — nothing about the object changed, only the timestamp the grace period reads.

That is the whole mechanism, and it is why `--prune=now` is a different kind of command from `git gc`. It removes the only protection a concurrent writer has: a process that has written a blob and not yet referenced it — an `add` in progress, a push being received, a merge building a tree — loses that object. On a repository nobody else is touching, `--prune=now` is just tidying. On a live one, it is the documented way to corrupt it.

## Practice

```task
id: gc-prune-the-loose
title: Prune an unreachable blob
goal: |
  Work in `~/lab/maintenance-and-integrity/prune/yard`.

  Write an unreachable blob with the exact content `a loose note` and a trailing newline, then prune it. Write four files in the directory above the yard:

  - `../fsck.txt`: the number of lines `git fsck` prints;
  - `../dry.txt`: the number of lines `git prune -n` prints, then the type `git prune -n` reports for the object, on two lines;
  - `../grace.txt`: the number of lines `git prune --expire=2.weeks.ago -n` prints;
  - `../gone.txt`: the exit status of `git cat-file -t` on the blob after a plain `git prune`.
hints:
  - '`printf "a loose note\n" | git hash-object -w --stdin` writes it and prints its name.'
  - '`git prune -n` prints one line per object: the name, then the type.'
  - 'A plain `git prune` has no grace period; `--expire` adds one.'
checks:
  - name: One dangling object
    run: "cd /home/learner/lab/maintenance-and-integrity/prune && cat fsck.txt"
    expect: "1"
  - name: Which prune would take
    run: "cd /home/learner/lab/maintenance-and-integrity/prune && cat dry.txt"
    expect: |
      1
      blob
  - name: But not within the grace period
    run: "cd /home/learner/lab/maintenance-and-integrity/prune && cat grace.txt"
    expect: "0"
  - name: Gone after the prune
    run: "cd /home/learner/lab/maintenance-and-integrity/prune && cat gone.txt"
    expect: "128"
setup: |
  GC_DIR=/home/learner/lab/maintenance-and-integrity/prune
  @include shared/gc-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/prune/yard
  B=$(printf 'a loose note\n' | git hash-object -w --stdin)
  git fsck | wc -l > ../fsck.txt
  git prune -n | wc -l > ../dry.txt
  git prune -n | awk '{print $2}' >> ../dry.txt
  git prune --expire=2.weeks.ago -n | wc -l > ../grace.txt
  git prune
  git cat-file -t "$B" > /dev/null 2>&1
  echo $? > ../gone.txt
  cat ../fsck.txt ../dry.txt ../grace.txt ../gone.txt
```

```task
id: gc-the-reflog-holds-it
title: Find out what is holding a commit
goal: |
  Work in `~/lab/maintenance-and-integrity/reflog/yard`.

  Commit a change, reset it away, and establish what keeps the commit alive. Write four files in the directory above the yard:

  - `../held.txt`: the number of lines `git prune -n` prints while the reflog still has the entry;
  - `../freed.txt`: the number of lines it prints after `git reflog expire --expire=now --all`;
  - `../gone.txt`: the exit status of `git cat-file -t` on the commit after a plain `git prune`;
  - `../log.txt`: the number of commits `git log --oneline` prints at the end.
hints:
  - 'Record the commit name with `git rev-parse HEAD` before resetting.'
  - 'A reflog entry counts as a reference, so nothing is prunable until the entries are expired.'
  - 'Three objects become prunable: the commit, its tree and the blob it changed.'
checks:
  - name: Nothing to prune at first
    run: "cd /home/learner/lab/maintenance-and-integrity/reflog && cat held.txt"
    expect: "0"
  - name: Three objects once the reflog is expired
    run: "cd /home/learner/lab/maintenance-and-integrity/reflog && cat freed.txt"
    expect: "3"
  - name: And the commit is unreadable
    run: "cd /home/learner/lab/maintenance-and-integrity/reflog && cat gone.txt"
    expect: "128"
  - name: The history is untouched
    run: "cd /home/learner/lab/maintenance-and-integrity/reflog && cat log.txt"
    expect: "10"
setup: |
  GC_DIR=/home/learner/lab/maintenance-and-integrity/reflog
  @include shared/gc-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/reflog/yard
  printf 'stray\n' >> ledger.md
  git commit -qam 'yard: a stray entry'
  C=$(git rev-parse HEAD)
  git reset -q --hard HEAD~1
  git prune -n | wc -l > ../held.txt
  git reflog expire --expire=now --all
  git prune -n | wc -l > ../freed.txt
  git prune
  git cat-file -t "$C" > /dev/null 2>&1
  echo $? > ../gone.txt
  git log --oneline | wc -l > ../log.txt
  cat ../held.txt ../freed.txt ../gone.txt ../log.txt
```

```task
id: gc-cruft-then-prune-now
title: Collect, then drop the cruft
goal: |
  Work in `~/lab/maintenance-and-integrity/cruft/yard`.

  Write an unreachable blob with the exact content `a second note` and a trailing newline, run `git gc`, then run it again with `--prune=now`. Write four files in the directory above the yard:

  - `../gc.txt`: after the first run, the `in-pack:` and `packs:` lines of `git count-objects -v`, then the number of `.mtimes` files in `.git/objects/pack`, on three lines;
  - `../survived.txt`: the type `git cat-file -t` reports for the blob after that run;
  - `../now.txt`: the same three lines as `../gc.txt`, after the `--prune=now` run;
  - `../gone.txt`: the exit status of `git cat-file -t` on the blob at the end.
hints:
  - 'A cruft pack is a pack with a `.mtimes` file beside it.'
  - '`git prune` cannot help here: the object is no longer loose.'
  - '`git gc --prune=now` passes the expiry on to the cruft pack as well.'
checks:
  - name: Collected into a cruft pack
    run: "cd /home/learner/lab/maintenance-and-integrity/cruft && cat gc.txt"
    expect: |
      in-pack: 34
      packs: 2
      1
  - name: The blob is still readable
    run: "cd /home/learner/lab/maintenance-and-integrity/cruft && cat survived.txt"
    expect: "blob"
  - name: Dropped by the second run
    run: "cd /home/learner/lab/maintenance-and-integrity/cruft && cat now.txt"
    expect: |
      in-pack: 33
      packs: 1
      0
  - name: And unreadable
    run: "cd /home/learner/lab/maintenance-and-integrity/cruft && cat gone.txt"
    expect: "128"
setup: |
  GC_DIR=/home/learner/lab/maintenance-and-integrity/cruft
  @include shared/gc-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/cruft/yard
  D=$(printf 'a second note\n' | git hash-object -w --stdin)
  git gc
  git count-objects -v | grep '^in-pack:' > ../gc.txt
  git count-objects -v | grep '^packs:' >> ../gc.txt
  ls .git/objects/pack | grep mtimes | wc -l >> ../gc.txt
  git cat-file -t "$D" > ../survived.txt
  git gc --prune=now
  git count-objects -v | grep '^in-pack:' > ../now.txt
  git count-objects -v | grep '^packs:' >> ../now.txt
  ls .git/objects/pack | grep mtimes | wc -l >> ../now.txt
  git cat-file -t "$D" > /dev/null 2>&1
  echo $? > ../gone.txt
  cat ../gc.txt ../survived.txt ../now.txt ../gone.txt
```

```task
id: gc-auto-threshold
title: Find out when --auto fires
goal: |
  Work in `~/lab/maintenance-and-integrity/auto/yard`.

  Establish what `git gc --auto` does at the default threshold and at a threshold of five. Write four files in the directory above the yard:

  - `../before.txt`: the `count:` line of `git count-objects -v` after a plain `git gc --auto`;
  - `../sample.txt`: the number of files in `.git/objects/17`, the directory the estimate samples;
  - `../after.txt`: the `count:` and `packs:` lines after a run made with `gc.auto` set to 5 and `gc.autoDetach` set to false;
  - `../refs.txt`: the number of files under `.git/refs` at the end.
hints:
  - 'Set both config keys for one command only: `git -c gc.auto=5 -c gc.autoDetach=false gc --auto`.'
  - 'The estimate is one directory multiplied by 256, so the threshold crossed is 5/256 rounded up.'
  - 'The light-weight path does not pack refs.'
checks:
  - name: The default threshold is far away
    run: "cd /home/learner/lab/maintenance-and-integrity/auto && cat before.txt"
    expect: "count: 33"
  - name: Two files in the sampled directory
    run: "cd /home/learner/lab/maintenance-and-integrity/auto && cat sample.txt"
    expect: "2"
  - name: A lower threshold packs them
    run: "cd /home/learner/lab/maintenance-and-integrity/auto && cat after.txt"
    expect: |
      count: 0
      packs: 1
  - name: But leaves the refs loose
    run: "cd /home/learner/lab/maintenance-and-integrity/auto && cat refs.txt"
    expect: "3"
setup: |
  GC_DIR=/home/learner/lab/maintenance-and-integrity/auto
  @include shared/gc-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/auto/yard
  git gc --auto
  git count-objects -v | grep '^count:' > ../before.txt
  ls .git/objects/17 | wc -l > ../sample.txt
  git -c gc.auto=5 -c gc.autoDetach=false gc --auto
  git count-objects -v | grep '^count:' > ../after.txt
  git count-objects -v | grep '^packs:' >> ../after.txt
  find .git/refs -type f | wc -l > ../refs.txt
  cat ../before.txt ../sample.txt ../after.txt ../refs.txt
```

## Check yourself

```quiz
id: gc-what-prune-looks-at
question: "`git gc` has just run. A blob you know is unreachable is still readable, and `git prune -n` prints nothing. Why?"
options:
  - id: a
    text: "The collection moved it into a cruft pack, and `git prune` only deletes loose objects"
    correct: true
  - id: b
    text: "`git prune` ignores blobs; only commits and trees are prunable"
  - id: c
    text: "The blob became reachable when it was packed"
  - id: d
    text: "`git prune -n` only reports objects older than two weeks"
explanation: |
  `git gc` writes unreachable objects into a cruft pack — a pack with a `.mtimes` file recording each object's age — rather than deleting them, so the grace period can still be honoured later. Once they are packed, `git prune` cannot see them: it walks the loose object directories and nothing else. Dropping them is `git gc --prune=now`, or a repack with a cruft expiration.
```

```quiz
id: gc-reflog-keeps-it
question: "A commit you reset away is not prunable. What is the first thing to check?"
options:
  - id: a
    text: "The reflog — its entries count as references, so the commit stays until they are expired"
    correct: true
  - id: b
    text: "The commit's modification time, which must be older than two weeks"
  - id: c
    text: "Whether `gc.pruneExpire` has been set to never"
  - id: d
    text: "Whether the commit was signed; signed commits are never pruned"
explanation: |
  Reflogs are in the manual page's list of things that keep an object alive, along with branches and tags, the index, remote-tracking branches and anything under `refs/`. `git reflog expire --expire=now --all` drops the entries, and only then does the commit — with its tree and blob — become prunable. The modification time matters too, but only once nothing references the object.
```

```quiz
id: gc-auto-estimate
question: "A repository has 33 loose objects. `git gc --auto` with `gc.auto` set to 5 packs it; with `gc.auto` set to 5000 it does nothing. What is being compared?"
options:
  - id: a
    text: "The number of files in `objects/17` against the threshold divided by 256 — an estimate, not a count"
    correct: true
  - id: b
    text: "The total number of loose objects against the threshold"
  - id: c
    text: "The size of the loose objects in kilobytes against the threshold"
  - id: d
    text: "The number of fan-out directories that exist against the threshold"
explanation: |
  Counting every loose object would mean reading 256 directories on every porcelain command that calls `git gc --auto`, so Git samples one — `objects/17` — and treats it as one 256th of the store. The manual page's wording is *approximately* more than this many loose objects. A repository can sit well above a low threshold and never trigger, simply because that one directory happens to be empty.
```

```quiz
id: gc-prune-now-risk
question: "Why is `git gc --prune=now` described as risky on a repository other processes are using?"
options:
  - id: a
    text: "It removes the age-based protection that keeps an object a concurrent writer has written but not yet referenced"
    correct: true
  - id: b
    text: "It takes a lock that makes concurrent commands fail"
  - id: c
    text: "It rewrites existing packs, so readers holding them open get corrupt data"
  - id: d
    text: "It skips `git fsck`, so corruption goes unnoticed"
explanation: |
  Git's two mitigations for concurrent collection are both about time: an object newer than the prune date is kept along with everything reachable from it, and operations that write an object already present refresh its modification time. `--prune=now` sets the date to this instant, so neither mitigation applies. A process that has written a blob and is about to reference it — an `add`, an incoming push, a merge building a tree — can have that object deleted underneath it.
```
