---
id: integrity-and-retention-drill
title: "An integrity and retention drill"
summary: "A repository is handed to you in a state nobody can describe: everything loose, a reflog full of work that is not on any branch, and objects nothing points at. This is the drill for that situation — look before touching, find what is not on a branch, make a backup that actually keeps it, dry-run every destructive step, decide what to keep, and only then prune and verify."
minutes: 95
objectives:
  - "Triage an unfamiliar repository with `git fsck --full`, `git count-objects -v`, `git reflog` and `git prune -n`"
  - "Find commits that exist only in the reflog and read what they changed"
  - "Show that a mirror clone over a transport keeps only reachable objects"
  - "Show that a local mirror clone copies whatever files are there, which is luck rather than policy"
  - "Make a verified file copy as the backup, checked with `git fsck --full` in the copy"
  - "Preview reflog expiry with `--dry-run --verbose` and confirm it changed nothing"
  - "Give unreferenced work a ref before expiring anything"
  - "Expire, prune and repack, then verify the result and know when the backup can go"
sources:
  - title: "git-fsck(1)"
    url: https://git-scm.com/docs/git-fsck
  - title: "git-reflog(1)"
    url: https://git-scm.com/docs/git-reflog
  - title: "git-gc(1)"
    url: https://git-scm.com/docs/git-gc
resources:
  - title: "git-prune(1)"
    url: https://git-scm.com/docs/git-prune
    kind: reference
    note: "`-n` is the preview that `git gc` does not have."
  - title: "git-clone(1)"
    url: https://git-scm.com/docs/git-clone
    kind: reference
    note: "`--mirror`, and what a local clone does differently from a URL."
---

## Look before you touch

```console runnable
$ git fsck --full; print "status $?"
dangling blob 5dc8eec4c384385363d8c200cf5224c01694f346
dangling blob fb188b9ecf0563e4e036fa3031d43b6a9387504d
status 0

$ git count-objects -v | head -4
count: 33
size: 132
in-pack: 0
packs: 0

$ git log --oneline | wc -l
8

$ git reflog | wc -l
11

$ git prune -n
5dc8eec4c384385363d8c200cf5224c01694f346 blob
fb188b9ecf0563e4e036fa3031d43b6a9387504d blob
```

Five commands, no changes. Thirty-three objects, none of them packed, no pack at all. Eight commits on `main`. Eleven reflog entries, which is more movement than eight commits explain. Two blobs that nothing refers to, which `git fsck --full` calls dangling and `git prune -n` says it would delete.

What `git fsck` does *not* report is the interesting part. There is no missing object and no corruption here: this repository is untidy, not damaged. The question a drill answers is which of the untidiness is rubbish and which is somebody's afternoon.

## What is not on a branch

```console runnable
$ git reflog --format="%h %gd %gs" | head -4
7fb2906 HEAD@{0} reset: moving to HEAD~2
a17296d HEAD@{1} commit: yard: more of the plan
e15ee6a HEAD@{2} commit: yard: the oven rebuild plan
7fb2906 HEAD@{3} commit: yard: entry 7

$ O=$(git reflog --format="%H %gs" | grep "more of the plan" | head -1 | cut -d" " -f1); print "$O"
a17296d1d4d81a08b44ba8f0f723d241a85f8869

$ git log --oneline "$O" | head -3
a17296d yard: more of the plan
e15ee6a yard: the oven rebuild plan
7fb2906 yard: entry 7

$ git show --stat "$O" | tail -3

 oven.md | 1 +
 1 file changed, 1 insertion(+)
```

The reflog answers it. `HEAD@{0}` is a `reset: moving to HEAD~2`, and the two entries above it are the commits that reset discarded — `yard: the oven rebuild plan` and `yard: more of the plan`. Neither is on a branch, so neither will survive an expiry, and neither shows up as dangling while the reflog still mentions it, exactly as [[undo-and-recovery]] describes.

Take the object name of the newer one and read it like any other commit: ten commits of history behind it, one file changed. Now you know what is at stake — a file called `oven.md` that exists nowhere in the current tree.

## A copy that happens to be complete

```console runnable
$ cd ..; git clone -q --mirror yard copy1.git; cd yard

$ git -C ../copy1.git count-objects -v | sed -n "1p;3p"
count: 33
in-pack: 0

$ git -C ../copy1.git cat-file -t "$O"; print "status $?"
commit
status 0
```

A mirror clone from a path finishes instantly and holds thirty-three loose objects, including the commit that is not on any branch. That looks like a perfect backup, and it is an accident: cloning from a local path copies the object files that happen to be there. Nothing about `--mirror` promised that.

## A copy that is honest about what it keeps

```console runnable
$ cd ..; git clone -q --mirror "file://$PWD/yard" copy2.git; cd yard

$ git -C ../copy2.git count-objects -v | sed -n "1p;3p"
count: 0
in-pack: 25

$ git -C ../copy2.git cat-file -t "$O"; print "status $?"
fatal: git cat-file: could not get object info
status 128
```

The same command against a `file://` URL goes through the transport, which sends what the refs reach — twenty-five objects in a pack, and the orphaned commit is not among them. `git cat-file` exits 128 looking for it.

This is what a mirror is: a copy of every ref and everything reachable from them. For a repository whose refs are in order it is exactly right, and for the repository in this drill it would quietly discard the work you were trying to protect.

## The backup to take here

```console runnable
$ cp -r ../yard ../backup

$ git -C ../backup fsck --full; print "status $?"
dangling blob 5dc8eec4c384385363d8c200cf5224c01694f346
dangling blob fb188b9ecf0563e4e036fa3031d43b6a9387504d
status 0

$ git -C ../backup count-objects -v | head -1
count: 33

$ git -C ../backup cat-file -t "$O"; print "status $?"
commit
status 0
```

While nothing is running, copy the directory. The copy has all thirty-three objects, the orphan among them, and — the step people skip — it passes `git fsck --full` in its own right. A backup nobody checked is not evidence of anything.

The copy is the safety net for everything that follows. Keep it until the repaired repository has been verified and used.

## Preview the destructive step

```console runnable
$ git reflog expire --expire=now --all --dry-run --verbose | head -4
would prune commit (initial): yard: open the books
would prune commit: yard: entry 1
would prune commit: yard: entry 2
would prune commit: yard: entry 3

$ git reflog expire --expire=now --all --dry-run --verbose | wc -l
22

$ git reflog | wc -l
11
```

`git reflog expire --expire=now --all` is the command that turns reflog-only work into unreachable objects. Run it with `--dry-run --verbose` first: twenty-two lines of what it would remove, and the reflog still has its eleven entries afterwards. The dry run is free, and it is the only preview `git gc` gives you for this part of its work.

## Decide retention before expiring

```console runnable
$ git branch rescue "$O"

$ git log --oneline rescue | wc -l
10

$ git show rescue:oven.md
the oven rebuild plan
more of the plan

$ git prune -n | wc -l
2
```

A reflog entry is not a decision. Make it one: a branch named `rescue` pointing at the orphaned tip turns two commits that were about to be collectable into ten commits of reachable history, and `oven.md` reads back with both lines. `git prune -n` still lists only the two scratch blobs, because the rescue changed what is reachable, not what is rubbish.

This is the step the drill exists for. Everything before it was looking; everything after it is cleanup that cannot be undone from inside the repository.

## Now expire

```console runnable
$ git reflog expire --expire=now --all

$ git reflog | wc -l
0

$ git prune -n
5dc8eec4c384385363d8c200cf5224c01694f346 blob
fb188b9ecf0563e4e036fa3031d43b6a9387504d blob

$ git fsck --full; print "status $?"
dangling blob 5dc8eec4c384385363d8c200cf5224c01694f346
dangling blob fb188b9ecf0563e4e036fa3031d43b6a9387504d
status 0
```

The reflog is empty, and nothing else changed: the same two blobs are prunable, `git fsck --full` reports the same two dangling objects, and every commit is still reachable from `main` or `rescue`. Had the branch not been created a minute earlier, this is the command whose output would have looked identical while quietly condemning the oven plan.

## Prune, repack, verify

```console runnable
$ J=$(git prune -n | head -1 | cut -d" " -f1); print "$J"
5dc8eec4c384385363d8c200cf5224c01694f346

$ git gc --prune=now -q

$ git count-objects -v | sed -n "1p;3p;4p"
count: 0
in-pack: 31
packs: 1

$ ls .git/objects/info
commit-graph
packs

$ git fsck --full; print "status $?"
status 0

$ git log --oneline rescue | wc -l
10

$ git log --oneline main | wc -l
8

$ git cat-file -t "$J"; print "status $?"
fatal: git cat-file: could not get object info
status 128
```

`git gc --prune=now` on a repository nobody else is touching: thirty-one objects in one pack, no loose objects, a commit-graph written on the way past. `git fsck --full` is silent, `rescue` still has its ten commits, `main` its eight, and the scratch blob that started the drill is gone for good — `git cat-file` exits 128.

Thirty-three objects became thirty-one. The two that left are the two that every tool in the drill agreed were rubbish, and every tool was asked before anything was deleted.

## The backup goes last

```console runnable
$ git -C ../backup count-objects -v | head -1
count: 33

$ git -C ../backup cat-file -t "$J"; print "status $?"
blob
status 0

$ git -C ../backup fsck --full; print "status $?"
dangling blob 5dc8eec4c384385363d8c200cf5224c01694f346
dangling blob fb188b9ecf0563e4e036fa3031d43b6a9387504d
status 0
```

The backup still holds all thirty-three objects, including the blob that no longer exists anywhere else. That is the point of keeping it a while longer: a prune is the one maintenance step with nothing behind it, and the window where somebody says *actually, that scratch file was a draft* closes slowly.

The whole drill, in order: look with `fsck --full`, `count-objects -v`, `reflog` and `prune -n`; identify what is not on a branch; copy the directory and check the copy; dry-run the expiry; give the work you are keeping a ref; expire; prune and repack; verify; and retire the backup only when the repaired repository has been used in anger.

## Practice

```task
id: drill-triage-the-repository
title: Triage the repository
goal: |
  Work in `~/lab/maintenance-and-integrity/triage/yard`, which somebody has left in an unknown state.

  Describe it without changing anything. Write four files in the directory above the yard:

  - `../fsck.txt`: the number of lines `git fsck --full` prints;
  - `../loose.txt`: the `count:` line of `git count-objects -v`;
  - `../reflog.txt`: the number of reflog entries;
  - `../prune.txt`: the number of objects `git prune -n` says it would remove.
hints:
  - 'Every command in this task is read-only; `git prune -n` reports without removing.'
  - '`git reflog` with no arguments lists `HEAD` movements, one per line.'
  - 'A dangling object and a damaged one are different findings.'
checks:
  - name: Two dangling objects
    run: "cd /home/learner/lab/maintenance-and-integrity/triage && cat fsck.txt"
    expect: "2"
  - name: Everything loose
    run: "cd /home/learner/lab/maintenance-and-integrity/triage && cat loose.txt"
    expect: "count: 33"
  - name: A busy reflog
    run: "cd /home/learner/lab/maintenance-and-integrity/triage && cat reflog.txt"
    expect: "11"
  - name: Two would go
    run: "cd /home/learner/lab/maintenance-and-integrity/triage && cat prune.txt"
    expect: "2"
setup: |
  DRILL_DIR=/home/learner/lab/maintenance-and-integrity/triage
  @include shared/drill-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/triage/yard
  git fsck --full 2>&1 | wc -l > ../fsck.txt
  git count-objects -v | grep "^count:" > ../loose.txt
  git reflog | wc -l > ../reflog.txt
  git prune -n | wc -l > ../prune.txt
  cat ../fsck.txt ../loose.txt ../reflog.txt ../prune.txt
```

```task
id: drill-choose-a-backup
title: Choose a backup
goal: |
  Work in `~/lab/maintenance-and-integrity/copies/yard`.

  Find the commit that the reset discarded — its message is `yard: more of the plan` — then make two copies and compare them: a mirror clone of a `file://` URL at `../mirror.git`, and a plain directory copy at `../backup`. Write four files in the directory above the yard:

  - `../mirror.txt`: the exit status of `git cat-file -t` for that commit in the mirror;
  - `../copy.txt`: what `git cat-file -t` reports for it in the directory copy;
  - `../fsck.txt`: the exit status of `git fsck --full` in the directory copy;
  - `../objects.txt`: the `count:` line of `git count-objects -v` in the directory copy.
hints:
  - '`git reflog --format="%H %gs"` pairs each entry with its message.'
  - 'A `file://` URL makes the clone use the transport instead of copying files.'
  - 'Only one of the two copies keeps objects that no ref reaches.'
checks:
  - name: The mirror does not have it
    run: "cd /home/learner/lab/maintenance-and-integrity/copies && cat mirror.txt"
    expect: "128"
  - name: The copy does
    run: "cd /home/learner/lab/maintenance-and-integrity/copies && cat copy.txt"
    expect: "commit"
  - name: And the copy checks out
    run: "cd /home/learner/lab/maintenance-and-integrity/copies && cat fsck.txt"
    expect: "0"
  - name: With everything in it
    run: "cd /home/learner/lab/maintenance-and-integrity/copies && cat objects.txt"
    expect: "count: 33"
setup: |
  DRILL_DIR=/home/learner/lab/maintenance-and-integrity/copies
  @include shared/drill-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/copies/yard
  O=$(git reflog --format="%H %gs" | grep "more of the plan" | head -1 | cut -d' ' -f1)
  cd ..
  git clone -q --mirror "file://$PWD/yard" mirror.git
  cp -r yard backup
  git -C mirror.git cat-file -t "$O" > /dev/null 2>&1
  echo $? > mirror.txt
  git -C backup cat-file -t "$O" > copy.txt
  git -C backup fsck --full > /dev/null 2>&1
  echo $? > fsck.txt
  git -C backup count-objects -v | grep "^count:" > objects.txt
  cat mirror.txt copy.txt fsck.txt objects.txt
```

```task
id: drill-rescue-then-expire
title: Rescue, then expire
goal: |
  Work in `~/lab/maintenance-and-integrity/rescue/yard`.

  Preview the reflog expiry, then give the discarded work a branch called `rescue`, then expire the reflogs for real. Write four files in the directory above the yard:

  - `../dry.txt`: the number of reflog entries left after the dry run;
  - `../commits.txt`: the number of commits `git log --oneline rescue` prints;
  - `../after.txt`: the number of reflog entries after the real expiry;
  - `../prune.txt`: the number of objects `git prune -n` would remove at the end.
hints:
  - '`git reflog expire --expire=now --all --dry-run --verbose` prints what it would do.'
  - '`git branch rescue <object>` is all it takes to make a commit reachable.'
  - 'If the rescue worked, the expiry does not change what is prunable.'
checks:
  - name: The dry run changed nothing
    run: "cd /home/learner/lab/maintenance-and-integrity/rescue && cat dry.txt"
    expect: "11"
  - name: Ten commits rescued
    run: "cd /home/learner/lab/maintenance-and-integrity/rescue && cat commits.txt"
    expect: "10"
  - name: The reflog is empty now
    run: "cd /home/learner/lab/maintenance-and-integrity/rescue && cat after.txt"
    expect: "0"
  - name: Only the scratch blobs are loose ends
    run: "cd /home/learner/lab/maintenance-and-integrity/rescue && cat prune.txt"
    expect: "2"
setup: |
  DRILL_DIR=/home/learner/lab/maintenance-and-integrity/rescue
  @include shared/drill-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/rescue/yard
  git reflog expire --expire=now --all --dry-run --verbose > /dev/null
  git reflog | wc -l > ../dry.txt
  O=$(git reflog --format="%H %gs" | grep "more of the plan" | head -1 | cut -d' ' -f1)
  git branch rescue "$O"
  git log --oneline rescue | wc -l > ../commits.txt
  git reflog expire --expire=now --all
  git reflog | wc -l > ../after.txt
  git prune -n | wc -l > ../prune.txt
  cat ../dry.txt ../commits.txt ../after.txt ../prune.txt
```

```task
id: drill-finish-and-verify
title: Finish the drill
goal: |
  Work in `~/lab/maintenance-and-integrity/finish/yard`.

  Carry out the whole drill: note the object name of the first prunable blob, rescue the discarded work onto a branch called `rescue`, expire the reflogs, then prune and repack with `git gc --prune=now`. Write four files in the directory above the yard:

  - `../loose.txt`: the `count:` line of `git count-objects -v` at the end;
  - `../inpack.txt`: the `in-pack:` line at the end;
  - `../fsck.txt`: the exit status of `git fsck --full` at the end;
  - `../junk.txt`: the exit status of `git cat-file -t` for that blob at the end.
hints:
  - '`git prune -n | head -1 | cut -d" " -f1` is the object name of the first one it would remove.'
  - 'Rescue before you expire; the order is the whole point of the drill.'
  - '`git gc --prune=now` is safe here because this copy is disposable and nothing else is using it.'
checks:
  - name: Nothing loose left
    run: "cd /home/learner/lab/maintenance-and-integrity/finish && cat loose.txt"
    expect: "count: 0"
  - name: Thirty-one kept
    run: "cd /home/learner/lab/maintenance-and-integrity/finish && cat inpack.txt"
    expect: "in-pack: 31"
  - name: A clean check
    run: "cd /home/learner/lab/maintenance-and-integrity/finish && cat fsck.txt"
    expect: "0"
  - name: The scratch blob is gone
    run: "cd /home/learner/lab/maintenance-and-integrity/finish && cat junk.txt"
    expect: "128"
setup: |
  DRILL_DIR=/home/learner/lab/maintenance-and-integrity/finish
  @include shared/drill-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/finish/yard
  J=$(git prune -n | head -1 | cut -d' ' -f1)
  O=$(git reflog --format="%H %gs" | grep "more of the plan" | head -1 | cut -d' ' -f1)
  git branch rescue "$O"
  git reflog expire --expire=now --all
  git gc --prune=now -q
  git count-objects -v | grep "^count:" > ../loose.txt
  git count-objects -v | grep "^in-pack:" > ../inpack.txt
  git fsck --full > /dev/null 2>&1
  echo $? > ../fsck.txt
  git cat-file -t "$J" > /dev/null 2>&1
  echo $? > ../junk.txt
  cat ../loose.txt ../inpack.txt ../fsck.txt ../junk.txt
```

## Check yourself

```quiz
id: drill-mirror-is-not-a-backup
question: "Before pruning, you take `git clone --mirror https://host/yard.git backup.git`. What does that backup not contain?"
options:
  - id: a
    text: "Everything no ref reaches: reflog-only commits, stashes left behind and unreferenced objects"
    correct: true
  - id: b
    text: "Nothing — `--mirror` copies every object in the source repository"
  - id: c
    text: "The configuration and hooks, but every object is there"
  - id: d
    text: "Objects older than the `gc.pruneExpire` window, which the server excludes from transfers"
explanation: |
  A mirror copies refs and what is reachable from them. That is the right backup for a repository whose refs are in order, and the wrong one before a drill like this, where the thing you are trying not to lose is precisely what no ref points at. Copying the directory keeps everything; cloning keeps what the refs reach.
```

```quiz
id: drill-order-of-operations
question: "Why does the drill create the `rescue` branch before running `git reflog expire`, when both end with the same objects in the repository?"
options:
  - id: a
    text: "Because after the expiry nothing inside the repository names those commits any more — the object names have to come from somewhere, and the reflog was the somewhere"
    correct: true
  - id: b
    text: "Because `git reflog expire` refuses to run while unreferenced commits exist"
  - id: c
    text: "Because a branch created after an expiry points at a cruft pack rather than at the object"
  - id: d
    text: "The order does not matter; `git gc` restores reflog entries for commits that are still on disk"
explanation: |
  The reflog is the index of what you reset away. Expiring it first does not delete the commits, but it removes the only listing of their names, and finding them afterwards means reading raw objects or going back to the backup. Decide what to keep while something still tells you what is there.
```

```quiz
id: drill-fsck-clean-means
question: "`git fsck --full` on the repository at the start of this drill reports two dangling blobs and exits 0. What does that tell you?"
options:
  - id: a
    text: "Nothing is damaged or missing — two objects simply have nothing pointing at them, which is a retention question rather than an integrity one"
    correct: true
  - id: b
    text: "Two objects are corrupt and need restoring from a backup"
  - id: c
    text: "The repository needs `git gc` before `git fsck` can give a meaningful answer"
  - id: d
    text: "Two commits were lost in the reset and can no longer be recovered"
explanation: |
  Dangling means unreferenced, not broken, and a report of dangling objects with exit status 0 is the healthy case. The commits the reset discarded are not even listed, because the reflog still refers to them — which is why the reflog, not `fsck`, is where this drill finds the work at risk.
```

```quiz
id: drill-retire-the-backup
question: "The repaired repository passes `git fsck --full` straight after `git gc --prune=now`. Is the directory copy still worth keeping?"
options:
  - id: a
    text: "Yes — it holds the objects the prune destroyed, and nothing else does; retire it once the repaired repository has been used for real work"
    correct: true
  - id: b
    text: "No — a clean `fsck` proves nothing was lost, so the copy is now redundant"
  - id: c
    text: "No — keeping it risks somebody pushing from the stale copy by mistake"
  - id: d
    text: "Yes, forever — a repository that has been pruned can never be trusted again"
explanation: |
  `git fsck` checks that what remains is consistent, not that what left was unwanted. The copy is the only record of the pruned objects, and the cost of keeping it for a while is a directory. Retire it after the repaired repository has carried real work without anyone missing anything.
```
