---
id: retention-and-alternates
title: "Retention, alternates and shared objects"
summary: "A repository can read objects it does not own. `git clone --shared` and `--reference` set that up, `--dissociate` and `git repack -a` undo it, and the difference matters the day the donor runs a prune. This lesson builds a donor and four borrowers, measures exactly how many objects each one keeps, then deletes a branch in the donor and sees which borrowers notice."
minutes: 95
objectives:
  - "Show that an ordinary local clone hardlinks the donor's pack rather than copying it"
  - "Create an alternates link with `git clone --shared` and read the file it writes"
  - "Count what a borrowing repository owns against what it can see"
  - "Use `git clone --reference` over `file://` and measure the objects the transfer skipped"
  - "Contrast `--dissociate`, which borrows only during the clone"
  - "Cut an existing borrower loose with `git repack -a -d` and by removing the alternates file"
  - "Delete a branch in the donor, prune it, and classify the damage in each borrower"
  - "Repair a borrower whose only loss was a stale remote-tracking ref"
sources:
  - title: "git-clone(1)"
    url: https://git-scm.com/docs/git-clone
  - title: "gitrepository-layout(5)"
    url: https://git-scm.com/docs/gitrepository-layout
  - title: "git-repack(1)"
    url: https://git-scm.com/docs/git-repack
resources:
  - title: "git-relink(1)"
    url: https://git-scm.com/docs/git-relink
    kind: reference
    note: "The other way of sharing object files between local repositories: hardlinks, after the fact."
  - title: "objects/info/alternates"
    url: https://git-scm.com/docs/gitrepository-layout#Documentation/gitrepository-layout.txt-objectsinfoalternates
    kind: reference
    note: "One absolute or relative object-directory path per line."
---

## A donor and what it holds

```console runnable
$ git -C donor log --oneline --all | wc -l
11

$ git -C donor branch
* main
  spare

$ git -C donor count-objects -v | head -4
count: 0
size: 0
in-pack: 34
packs: 1
```

Eleven commits across `main` and `spare`, thirty-four objects in one pack. Every repository in this lesson borrows from this one, and at the end it deletes a branch to see who was depending on it.

## An ordinary local clone already shares

```console runnable
$ git clone -q donor plain

$ git -C plain count-objects -v | head -4
count: 0
size: 0
in-pack: 34
packs: 1

$ ls plain/.git/objects/info
packs

$ test "$(stat -c %i donor/.git/objects/pack/*.pack)" = "$(stat -c %i plain/.git/objects/pack/*.pack)"; print "same file $?"
same file 0
```

A clone from a path on the same filesystem does not copy object files. It hardlinks them: the pack in the clone and the pack in the donor are the same inode, so the second copy cost nothing but a directory entry. There is no alternates file — `objects/info` holds only `packs` — and the two repositories are independent all the same. Delete anything in the donor and the pack survives, because a file does not go away while another name points at it.

This is the cheap sharing nobody has to configure, and it is why a local `git clone` of a large repository is nearly instant. It stops working across filesystems and across machines, and it is not what `--shared` does.

## Borrowing instead of copying

```console runnable
$ git clone --shared donor borrower
Cloning into 'borrower'...
done.

$ cat borrower/.git/objects/info/alternates
/home/learner/lab/maintenance-and-integrity/alt/donor/.git/objects

$ git -C borrower count-objects -v | head -4
count: 0
size: 0
in-pack: 0
packs: 0

$ git -C borrower log --oneline | wc -l
10

$ git -C borrower cat-file --batch-all-objects --batch-check="%(objectname)" | wc -l
34

$ git -C borrower fsck; print "status $?"
status 0

$ S=$(git -C donor rev-parse spare); print "$S"
a7fb7bf28ba69f09cf4d952163612ffbe4a45b56

$ git -C borrower cat-file -t "$S"
commit
```

`--shared` writes one line into `objects/info/alternates`: the absolute path of the donor's object directory. The clone has no objects at all — zero loose, zero packs — and yet ten commits of history read fine, and it can see all thirty-four objects.

Look at the last command. The borrower has no branch, no tag and no remote-tracking ref pointing at the donor's `spare` commit, and it reads that commit anyway. An alternates entry is not a subset of what you cloned: it makes the whole donor store readable, including objects that are unreachable there.

## Borrowing only what is already there

```console runnable
$ git clone --reference "$PWD/donor" "file://$PWD/upstream" ref 2>&1 | tail -2
Cloning into 'ref'...

$ cat ref/.git/objects/info/alternates
/home/learner/lab/maintenance-and-integrity/alt/donor/.git/objects

$ git -C ref count-objects -v | head -4
count: 0
size: 0
in-pack: 3
packs: 1

$ git -C ref cat-file --batch-all-objects --batch-check="%(objectname)" | wc -l
37

$ git -C ref log --oneline | wc -l
11

$ git -C ref fsck; print "status $?"
dangling commit a7fb7bf28ba69f09cf4d952163612ffbe4a45b56
status 0
```

`--reference` is the version that still fetches. The source here is `upstream`, one commit ahead of the donor, over a `file://` URL so the clone negotiates the way it would with any remote rather than hardlinking — the distinction [[hosting-and-transports]] draws between a path and a URL.

The result is three objects of its own: the commit, the tree and the blob that the donor did not already have. Thirty-seven are visible, which is the donor's thirty-four plus those three. This is what `--reference` is for — a mirror of a big project on a build machine, cloned once, with every later clone transferring only the new commits.

`git fsck` reports `dangling commit` for the donor's `spare` tip. Nothing is wrong: the borrower can see that commit through the alternates link and has no ref for it, which is the definition of dangling. Expect noise like this in any repository that borrows.

## Borrowing only during the clone

```console runnable
$ git clone --reference "$PWD/donor" --dissociate "file://$PWD/upstream" own 2>&1 | tail -2
Cloning into 'own'...

$ ls own/.git/objects/info
packs

$ git -C own count-objects -v | head -4
count: 0
size: 0
in-pack: 34
packs: 1

$ git -C own log --oneline | wc -l
11
```

`--dissociate` asks for the same shortcut and then pays it back: the clone uses the reference to avoid the transfer, copies the objects it actually needs into its own store, and deletes the alternates file before finishing. `objects/info` has no alternates, thirty-four objects are local, and the eleven commits read from its own pack.

Note that thirty-four, against the thirty-seven the borrowing clone could see. The dissociated repository took the history it cloned, not everything the donor happened to be holding.

## Cutting a borrower loose afterwards

```console runnable
$ git clone -q --shared donor keeper

$ git -C keeper count-objects -v | sed -n "3p;4p"
in-pack: 0
packs: 0

$ git -C keeper repack -a -d

$ git -C keeper count-objects -v | sed -n "3p;4p"
in-pack: 34
packs: 1

$ cat keeper/.git/objects/info/alternates
/home/learner/lab/maintenance-and-integrity/alt/donor/.git/objects

$ rm keeper/.git/objects/info/alternates

$ git -C keeper fsck; print "status $?"
status 0
```

A repository that already borrows can be made independent at any time. `git repack -a -d` packs everything the repository can reach — including objects that came from the alternates — into one new pack, and then the alternates file is just a line pointing at a directory nothing needs any more. Remove it and `git fsck` is still silent.

Order matters: remove the file first and the repack has nothing to read.

## The day the donor forgets

```console runnable
$ git -C donor branch -D spare
Deleted branch spare (was a7fb7bf).

$ git -C donor reflog expire --expire=now --all

$ git -C donor gc --prune=now -q

$ git -C donor count-objects -v | sed -n "3p;4p"
in-pack: 31
packs: 1

$ git -C borrower cat-file -t "$S"; print "status $?"
fatal: git cat-file: could not get object info
status 128

$ git -C borrower fsck; print "status $?"
error: refs/remotes/origin/spare: invalid sha1 pointer a7fb7bf28ba69f09cf4d952163612ffbe4a45b56
status 2

$ git -C borrower log --oneline | wc -l
10

$ git -C keeper cat-file -t "$S"; print "status $?"
commit
status 0

$ git -C keeper fsck; print "status $?"
status 0
```

The donor deletes `spare`, expires its reflogs and prunes. Thirty-one objects left, and the three that made up that branch tip are gone from the only place they existed.

`borrower`, which is still borrowing, cannot read the commit any more. `git fsck` exits 2 and names the ref that points into the hole: `refs/remotes/origin/spare`, which the clone wrote and the donor has since dropped. Its own `main` history still reads, because those objects are still reachable in the donor and so survived the prune.

`keeper`, which cut the cord ten minutes earlier, has the commit in its own pack and does not care what the donor does.

That is the whole risk in one line: a borrower's history is only as durable as the donor's retention policy. Nothing in the donor knows it has borrowers. `git gc` in the donor makes its own decisions about reachability, and objects that only a borrower needs are unreachable from the donor's point of view.

## Repairing what the prune broke

```console runnable
$ git -C borrower show-ref; print "status $?"
fatal: git show-ref: bad ref refs/remotes/origin/spare (a7fb7bf28ba69f09cf4d952163612ffbe4a45b56)
1a63f0f211c0e3c34420592662b631441048a0f0 refs/heads/main
1a63f0f211c0e3c34420592662b631441048a0f0 refs/remotes/origin/HEAD
1a63f0f211c0e3c34420592662b631441048a0f0 refs/remotes/origin/main
status 128

$ git -C borrower remote prune origin
Pruning origin
URL: /home/learner/lab/maintenance-and-integrity/alt/donor
 * [pruned] origin/spare

$ git -C borrower fsck; print "status $?"
status 0

$ git -C borrower log --oneline | wc -l
10
```

Here the loss was survivable. `git show-ref` refuses to list anything while one ref is unreadable, which is the loudest symptom. `git remote prune origin` deletes the remote-tracking refs that no longer exist on the other side, the broken pointer goes with them, and the repository is clean.

It worked because the missing objects were only ever reachable through a remote-tracking ref. Had the borrower committed its own work on top of a borrowed commit, that commit would be gone and no amount of pruning refs would bring it back — only a copy from somewhere else. Before you depend on a borrowed store, decide which of the two situations you are in.

## Practice

```task
id: alt-clone-shared
title: Borrow a whole store
goal: |
  Work in `~/lab/maintenance-and-integrity/shared`, where `donor` is waiting.

  Clone it with `--shared` into `borrower`, then describe what the clone owns. Write four files in `~/lab/maintenance-and-integrity/shared`:

  - `alt.txt`: the content of the clone's alternates file;
  - `own.txt`: the `in-pack:` line of `git count-objects -v` in the clone;
  - `sees.txt`: the number of objects the clone can list with `git cat-file --batch-all-objects`;
  - `fsck.txt`: the exit status of `git fsck` in the clone.
hints:
  - 'The file is `.git/objects/info/alternates`.'
  - '`git cat-file --batch-all-objects --batch-check="%(objectname)"` lists every object a repository can see, borrowed ones included.'
  - 'A borrowing clone owns nothing, and that is not an error.'
checks:
  - name: One line pointing at the donor
    run: "cd /home/learner/lab/maintenance-and-integrity/shared && cat alt.txt"
    expect: "/home/learner/lab/maintenance-and-integrity/shared/donor/.git/objects"
  - name: Nothing of its own
    run: "cd /home/learner/lab/maintenance-and-integrity/shared && cat own.txt"
    expect: "in-pack: 0"
  - name: Everything in sight
    run: "cd /home/learner/lab/maintenance-and-integrity/shared && cat sees.txt"
    expect: "34"
  - name: And a clean check
    run: "cd /home/learner/lab/maintenance-and-integrity/shared && cat fsck.txt"
    expect: "0"
setup: |
  ALT_DIR=/home/learner/lab/maintenance-and-integrity/shared
  @include shared/alt-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/shared
  git clone -q --shared donor borrower
  cat borrower/.git/objects/info/alternates > alt.txt
  git -C borrower count-objects -v | grep "^in-pack:" > own.txt
  git -C borrower cat-file --batch-all-objects --batch-check="%(objectname)" | wc -l > sees.txt
  git -C borrower fsck > /dev/null 2>&1
  echo $? > fsck.txt
  cat alt.txt own.txt sees.txt fsck.txt
```

```task
id: alt-reference-clone
title: Skip the transfer
goal: |
  Work in `~/lab/maintenance-and-integrity/reference`, where `donor` and `upstream` are waiting.

  Clone `upstream` over a `file://` URL into `ref`, using `donor` as a reference, and measure what the transfer avoided. Write four files in `~/lab/maintenance-and-integrity/reference`:

  - `own.txt`: the `in-pack:` line of `git count-objects -v` in the clone;
  - `sees.txt`: the number of objects the clone can list;
  - `log.txt`: the number of commits `git log --oneline` prints in the clone;
  - `alt.txt`: `yes` if the clone has an alternates file, `no` otherwise.
hints:
  - '`git clone --reference "$PWD/donor" "file://$PWD/upstream" ref`.'
  - 'A plain path would hardlink instead of negotiating, and the measurement would be meaningless.'
  - 'Upstream is one commit ahead of the donor.'
checks:
  - name: Only the new commit arrived
    run: "cd /home/learner/lab/maintenance-and-integrity/reference && cat own.txt"
    expect: "in-pack: 3"
  - name: The donor's objects are visible too
    run: "cd /home/learner/lab/maintenance-and-integrity/reference && cat sees.txt"
    expect: "37"
  - name: The whole history reads
    run: "cd /home/learner/lab/maintenance-and-integrity/reference && cat log.txt"
    expect: "11"
  - name: Still borrowing
    run: "cd /home/learner/lab/maintenance-and-integrity/reference && cat alt.txt"
    expect: "yes"
setup: |
  ALT_DIR=/home/learner/lab/maintenance-and-integrity/reference
  @include shared/alt-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/reference
  git clone -q --reference "$PWD/donor" "file://$PWD/upstream" ref
  git -C ref count-objects -v | grep "^in-pack:" > own.txt
  git -C ref cat-file --batch-all-objects --batch-check="%(objectname)" | wc -l > sees.txt
  git -C ref log --oneline | wc -l > log.txt
  if [ -f ref/.git/objects/info/alternates ]; then echo yes > alt.txt; else echo no > alt.txt; fi
  cat own.txt sees.txt log.txt alt.txt
```

```task
id: alt-cut-the-cord
title: Cut a borrower loose
goal: |
  Work in `~/lab/maintenance-and-integrity/cut`, where `donor` is waiting.

  Make a `--shared` clone called `keeper`, then make it independent: pack everything it can reach into its own store and remove the alternates link. Write four files in `~/lab/maintenance-and-integrity/cut`:

  - `before.txt`: the `in-pack:` line in the clone right after cloning;
  - `after.txt`: the `in-pack:` line once it owns its objects;
  - `alt.txt`: `gone` if the alternates file no longer exists, `there` otherwise;
  - `fsck.txt`: the exit status of `git fsck` at the end.
hints:
  - '`git repack -a -d` packs everything reachable, including objects read through the alternates link.'
  - 'Remove the alternates file after the repack, not before.'
  - 'The donor is untouched by any of this.'
checks:
  - name: Owns nothing at first
    run: "cd /home/learner/lab/maintenance-and-integrity/cut && cat before.txt"
    expect: "in-pack: 0"
  - name: Owns the lot afterwards
    run: "cd /home/learner/lab/maintenance-and-integrity/cut && cat after.txt"
    expect: "in-pack: 34"
  - name: The link is gone
    run: "cd /home/learner/lab/maintenance-and-integrity/cut && cat alt.txt"
    expect: "gone"
  - name: And it still checks out
    run: "cd /home/learner/lab/maintenance-and-integrity/cut && cat fsck.txt"
    expect: "0"
setup: |
  ALT_DIR=/home/learner/lab/maintenance-and-integrity/cut
  @include shared/alt-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/cut
  git clone -q --shared donor keeper
  git -C keeper count-objects -v | grep "^in-pack:" > before.txt
  git -C keeper repack -a -d
  git -C keeper count-objects -v | grep "^in-pack:" > after.txt
  rm -f keeper/.git/objects/info/alternates
  if [ -f keeper/.git/objects/info/alternates ]; then echo there > alt.txt; else echo gone > alt.txt; fi
  git -C keeper fsck > /dev/null 2>&1
  echo $? > fsck.txt
  cat before.txt after.txt alt.txt fsck.txt
```

```task
id: alt-donor-prunes
title: Let the donor prune
goal: |
  Work in `~/lab/maintenance-and-integrity/risk`, where `donor` is waiting.

  Make a `--shared` clone called `borrower`, note the object name of the donor's `spare` branch, then in the donor delete that branch, expire every reflog and prune immediately. Classify the damage in the borrower and then repair what can be repaired. Write four files in `~/lab/maintenance-and-integrity/risk`:

  - `type.txt`: the exit status of `git cat-file -t` on that object in the borrower;
  - `fsck.txt`: the exit status of `git fsck` in the borrower;
  - `after.txt`: the exit status of `git fsck` in the borrower after pruning its stale remote-tracking refs;
  - `log.txt`: the number of commits `git log --oneline` prints in the borrower at the end.
hints:
  - '`git reflog expire --expire=now --all` then `git gc --prune=now` in the donor.'
  - 'The borrower keeps a remote-tracking ref for every branch it cloned.'
  - '`git remote prune origin` deletes the ones the other side no longer has.'
checks:
  - name: The object is unreadable
    run: "cd /home/learner/lab/maintenance-and-integrity/risk && cat type.txt"
    expect: "128"
  - name: A ref points into the hole
    run: "cd /home/learner/lab/maintenance-and-integrity/risk && cat fsck.txt"
    expect: "2"
  - name: Pruning the ref fixes the check
    run: "cd /home/learner/lab/maintenance-and-integrity/risk && cat after.txt"
    expect: "0"
  - name: The history was never at risk
    run: "cd /home/learner/lab/maintenance-and-integrity/risk && cat log.txt"
    expect: "10"
setup: |
  ALT_DIR=/home/learner/lab/maintenance-and-integrity/risk
  @include shared/alt-start.sh
solution: |
  cd ~/lab/maintenance-and-integrity/risk
  git clone -q --shared donor borrower
  S=$(git -C donor rev-parse spare)
  git -C donor branch -q -D spare
  git -C donor reflog expire --expire=now --all
  git -C donor gc --prune=now -q
  git -C borrower cat-file -t "$S" > /dev/null 2>&1
  echo $? > type.txt
  git -C borrower fsck > /dev/null 2>&1
  echo $? > fsck.txt
  git -C borrower remote prune origin > /dev/null 2>&1
  git -C borrower fsck > /dev/null 2>&1
  echo $? > after.txt
  git -C borrower log --oneline | wc -l > log.txt
  cat type.txt fsck.txt after.txt log.txt
```

## Check yourself

```quiz
id: alt-shared-scope
question: "A `--shared` clone is made of a repository that holds an unreachable commit left over from an abandoned branch. Can the clone read that commit?"
options:
  - id: a
    text: "Yes — an alternates entry makes the donor's entire object directory readable, reachable or not"
    correct: true
  - id: b
    text: "No — the clone can only read objects reachable from the refs it copied"
  - id: c
    text: "Only after `git fetch origin`, which imports the missing objects"
  - id: d
    text: "Only if the donor has run `git gc`, which moves unreachable objects into a cruft pack the clone can index"
explanation: |
  Alternates work at the store level, not the reachability level: Git looks for an object by name in its own directory and then in every alternate. That is why a borrowing repository can hand you an object it has no ref for, and why `git fsck` in one often reports dangling objects that belong to the donor.
```

```quiz
id: alt-local-clone-hardlinks
question: "`git clone /path/to/repo copy` on the same filesystem finishes instantly and `copy` has no alternates file. What happened to the objects?"
options:
  - id: a
    text: "The object files were hardlinked, so both repositories name the same inodes and neither depends on the other"
    correct: true
  - id: b
    text: "They were copied; local clones are fast because there is no network"
  - id: c
    text: "They were borrowed through a `--shared` link that `git clone` writes by default for local paths"
  - id: d
    text: "They were symlinked, so deleting the original breaks the clone"
explanation: |
  A local clone hardlinks what it can. Both directory entries point at one copy of the data, deleting either name leaves the other working, and a later repack in one repository writes new files rather than modifying shared ones. `--no-hardlinks` forces real copies; `--shared` is the different, riskier thing this lesson measures.
```

```quiz
id: alt-cut-order
question: "You remove `objects/info/alternates` from a borrowing repository and then run `git repack -a -d`. What is the result?"
options:
  - id: a
    text: "A repository that cannot see most of its history — the repack had nothing to pack, because the link it needed was already gone"
    correct: true
  - id: b
    text: "The same as doing it in the other order; `git repack` rereads the donor path from the config"
  - id: c
    text: "An error from `git repack`, which refuses to run when refs point at missing objects"
  - id: d
    text: "A working repository, since `-a` re-fetches missing objects from `origin` before packing"
explanation: |
  The repack is what copies borrowed objects into the local store, and it can only read them while the alternates entry is still there. Pack first, then remove the file, then check with `git fsck`. If the order was wrong, restoring the alternates line puts everything back — the donor has not changed.
```

```quiz
id: alt-prune-damage
question: "A donor prunes objects a `--shared` borrower was using. In which case is the borrower's loss permanent?"
options:
  - id: a
    text: "When the borrower had its own commits built on the pruned objects — those parents exist nowhere else now"
    correct: true
  - id: b
    text: "Whenever `git fsck` exits non-zero in the borrower, since a non-zero status means objects were destroyed"
  - id: c
    text: "Only if the donor also deleted its reflogs; otherwise the objects are still recoverable from the borrower"
  - id: d
    text: "Never — the borrower can always re-fetch from the donor, which is still the authority for that history"
explanation: |
  If the only pointers into the hole were remote-tracking refs, `git remote prune` tidies them up and nothing of the borrower's own work is gone. If the borrower built on top of borrowed objects, those objects were never anywhere else, and a prune in a repository that did not know it had borrowers has destroyed them. That asymmetry is the reason to prefer `--dissociate`, or to cut the cord with `git repack -a -d` as soon as the borrower starts holding work of its own.
```
