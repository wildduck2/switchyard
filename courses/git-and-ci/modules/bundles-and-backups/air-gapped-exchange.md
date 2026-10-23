---
id: air-gapped-exchange
title: "Air-gapped exchange"
summary: "Nothing travels between the two sites except a bag of files. This lesson clones a repository out of a complete bundle, applies two incremental shipments in order, watches a third refuse to land out of order, unpacks a bundle's objects without its refs, and sends a commit back the other way."
minutes: 100
objectives:
  - "Clone a repository from a bundle file and find out what `origin` ends up pointing at"
  - "Verify a shipment before applying it, and read the answer as a statement about this repository"
  - "Apply an incremental bundle with `git fetch` and fast-forward from `FETCH_HEAD`"
  - "Point `origin` at a bundle with `git remote set-url` so the clone's own refspec moves the tracking branch"
  - "Watch a repository refuse an incremental applied out of order, and prove that nothing was written"
  - "Explain why an incremental bundle is not a clone source"
  - "Unpack a bundle's objects without its refs using `git bundle unbundle`, then place a ref by hand"
  - "Send a change the other way: bundle `origin/main..main` and fetch it at the far end under a new name"
  - "Recognise the refusals: a missing file, a ref the bundle never carried, and a shipment that has already landed"
sources:
  - title: "git-bundle(1)"
    url: https://git-scm.com/docs/git-bundle
  - title: "git-clone(1)"
    url: https://git-scm.com/docs/git-clone
  - title: "git-fetch(1)"
    url: https://git-scm.com/docs/git-fetch
resources:
  - title: "gitformat-bundle(5)"
    url: https://git-scm.com/docs/gitformat-bundle
    kind: reference
    note: "The header grammar behind the prerequisite line that decides whether a shipment lands."
  - title: "git-remote(1)"
    url: https://git-scm.com/docs/git-remote
    kind: reference
    note: "set-url, used here to make a bundle file the remote a clone fetches from."
---

## The bag is the network

```console runnable
$ ls
courier
hq

$ ls courier
full.bundle
ship2.bundle
ship3.bundle

$ git -C hq log --oneline --all
9bb9d29 yard: entry 6
7addc8f yard: entry 5
b7fc59c yard: entry 4
685ff0f yard: the rota
d903c96 yard: entry 3
c144726 yard: entry 2
ba1f4ae yard: entry 1

$ for f in courier/*.bundle; do printf "%6d  %s\n" "$(wc -c < $f)" "$f"; done
  1246  courier/full.bundle
   671  courier/ship2.bundle
   406  courier/ship3.bundle

$ git bundle list-heads courier/full.bundle
d903c96e7b6a1e7eb530c88ca9f59dba2cab2014 refs/heads/main
685ff0fc7c932020bc49f24b50db34c157370842 refs/heads/rota
650cfb0be741958955f7e9b3a696fb3e4149f1f2 refs/tags/v1
d903c96e7b6a1e7eb530c88ca9f59dba2cab2014 HEAD

$ git bundle list-heads courier/ship2.bundle
7addc8f92a711746d8599c26452bde790859b12c refs/heads/main

$ git bundle list-heads courier/ship3.bundle
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main

$ sed -n "1,3p" courier/ship2.bundle
# v2 git bundle
-d903c96e7b6a1e7eb530c88ca9f59dba2cab2014 yard: entry 3
7addc8f92a711746d8599c26452bde790859b12c refs/heads/main
```

Two sites, no wire between them. `hq` is the repository: six entries on `main`, a `rota` branch that left after the third, and an annotated tag on the second. `courier` is the bag — the only thing that ever moves — and it holds three shipments from three courier runs.

Read them from the files alone. `full.bundle` lists four refs: `main` at `d903c96`, which is the third entry, `rota`, the tag `v1`, and `HEAD`. That is a complete bundle made when `main` was three entries long, and the fourth line is the one that makes it usable as a clone source: it records which branch to check out. `ship2.bundle` and `ship3.bundle` list one ref each, both called `refs/heads/main`, pointing at the fifth and sixth entries. No `HEAD`, no tag, no `rota`.

The sizes tell the same story from the other side. Twelve hundred bytes for the first three entries and everything under them; six hundred and seventy-one for the two entries after that; four hundred and six for the last one. An incremental shipment is small because it leaves out what the other end already has, and the header is where it says so — the second line of `ship2.bundle` starts with a minus sign, names `d903c96`, and prints that commit's subject so a person with the file and no repository can tell what is expected of the receiving end.

The rest of this lesson is the receiving end. [[hosting-and-transports]] used a bundle as a backup of a server; this is the other reason bundles exist, and it is the only Git transport that works when the two ends never speak.

## A clone whose remote is a file

```console runnable
$ git clone courier/full.bundle site
Cloning into 'site'...

$ git -C site log --oneline --all
685ff0f yard: the rota
d903c96 yard: entry 3
c144726 yard: entry 2
ba1f4ae yard: entry 1

$ git -C site config get remote.origin.url
/home/learner/lab/bundles-and-backups/swap/courier/full.bundle

$ git -C site branch -a
* main
  remotes/origin/HEAD -> origin/main
  remotes/origin/main
  remotes/origin/rota

$ git -C site tag
v1

$ git -C site status --short --branch
## main...origin/main

$ git -C site count-objects -v | sed -n "1p;3p"
count: 0
in-pack: 13
```

`git clone` takes the bundle as a source and says nothing else: one line, no counting, no compressing, because the pack is already made and there is nothing to negotiate. What comes out is an ordinary repository. The log shows the four commits the bundle carried, including `685ff0f` on `rota`, which arrived because the bundle listed that ref.

The remote is the interesting part. `remote.origin.url` is the bundle file itself, by absolute path, and `git branch -a` shows the three remote-tracking refs the clone built from the bundle's ref list — `origin/main`, `origin/rota` and the symbolic `origin/HEAD` that points at `origin/main`, which the bundle's `HEAD` line is what made possible. The tag came too. `git status` reports a clean tree in step with `origin/main`, and the object store is one pack of thirteen objects: exactly the pack that was inside the file, copied in whole.

So the clone believes it has a remote called `origin`, and that remote is a file that will never change. Fetching from it again would be a no-op forever. That leaves two ways to run the exchange, and the next two sections are both of them.

## Ask before you apply

```console runnable
$ git -C site bundle verify ../courier/ship2.bundle; print "status $?"
../courier/ship2.bundle is okay
The bundle contains this ref:
7addc8f92a711746d8599c26452bde790859b12c refs/heads/main
The bundle requires this ref:
d903c96e7b6a1e7eb530c88ca9f59dba2cab2014
The bundle uses this hash algorithm: sha1
status 0

$ git -C site bundle verify ../courier/ship3.bundle; print "status $?"
error: Repository lacks these prerequisite commits:
error: 7addc8f92a711746d8599c26452bde790859b12c
status 1

$ git ls-remote courier/ship2.bundle
7addc8f92a711746d8599c26452bde790859b12c	refs/heads/main
```

`git bundle verify` is the pre-flight for a shipment, and it answers for *this* repository. `ship2.bundle` is okay here: it contains `main` at the fifth entry, it requires `d903c96` — the third entry, with no name beside it, because a prerequisite is an object name and nothing more — and the clone has that commit. Status 0.

`ship3.bundle` fails in the same breath: the repository lacks the prerequisite `7addc8f`, which is the fifth entry, and the status is 1. Nothing is wrong with the file. Verified in a repository that had already taken `ship2.bundle`, the same file would pass. This is the question to ask when a bag arrives with several files in it and no note saying which order they go in — and `git ls-remote` works on a bundle too, printing what a fetch would find in it, because as far as the ref-advertising side of Git is concerned a bundle is a remote.

## Applying a shipment

```console runnable
$ git -C site fetch ../courier/ship2.bundle main; print "status $?"
From ../courier/ship2.bundle
 * branch            main       -> FETCH_HEAD
status 0

$ git -C site log --oneline -1 FETCH_HEAD
7addc8f yard: entry 5

$ git -C site status --short --branch
## main...origin/main

$ git -C site merge --ff-only FETCH_HEAD
Updating d903c96..7addc8f
Fast-forward
 entry4.md | 1 +
 entry5.md | 1 +
 2 files changed, 2 insertions(+)
 create mode 100644 entry4.md
 create mode 100644 entry5.md

$ git -C site log --oneline -1
7addc8f yard: entry 5

$ git -C site count-objects -v | sed -n "1p;3p"
count: 0
in-pack: 19
```

`git fetch <file> main` treats the bundle as a remote and the argument as a refspec with no destination, so the only thing updated is `FETCH_HEAD`, which now names the fifth entry. The line Git prints is the one any fetch prints for a branch with no local destination: a star, the word branch, and the arrow to `FETCH_HEAD`.

Nothing else moved, and `git status` proves it: still `## main...origin/main`, no ahead, no behind, because `origin/main` is a tracking ref for `full.bundle` and that file still says the third entry. The merge is what advances the branch — `git merge --ff-only FETCH_HEAD` fast-forwards `main` from `d903c96` to `7addc8f` and writes the two files those commits added. The object count goes from thirteen to nineteen: the six objects of the shipment, unpacked beside the first pack.

A one-off fetch from a one-off file is the honest shape of this workflow. The shipment is not a remote you will see again, so it gets no tracking ref and the branch is moved by hand.

## Or make the bag the remote

```console runnable
$ git -C site remote set-url origin ../courier/ship3.bundle

$ git -C site fetch origin; print "status $?"
From ../courier/ship3.bundle
   d903c96..9bb9d29  main       -> origin/main
status 0

$ git -C site status --short --branch
## main...origin/main [behind 1]

$ git -C site merge --ff-only
Updating 7addc8f..9bb9d29
Fast-forward
 entry6.md | 1 +
 1 file changed, 1 insertion(+)
 create mode 100644 entry6.md

$ git -C site log --oneline -1
9bb9d29 yard: entry 6

$ git -C site config get remote.origin.url
../courier/ship3.bundle
```

The other shape. `git remote set-url origin ../courier/ship3.bundle` points the existing remote at the new file, and now a plain `git fetch origin` uses the refspec the clone was born with — `+refs/heads/*:refs/remotes/origin/*` — so `origin/main` moves, from the third entry straight to the sixth, and Git prints it as the range update `d903c96..9bb9d29`.

With the tracking ref moved, the rest is the everyday workflow: `git status` says the branch is behind 1, and `git merge --ff-only` with no argument takes its upstream and fast-forwards onto the sixth entry. The url is left pointing at the shipment, which is the one wrinkle — a relative path to a file that the next run will replace or supersede.

That suggests the practice that makes this bearable: write every shipment to the *same* path, say `courier/incoming.bundle`, and the far site never touches its config again. `git fetch` and `git pull` work exactly as they do over a network for as long as the bag keeps arriving. [[protocols-and-negotiation]] is where the wire version of this conversation happens; here the negotiation is a person with a file.

## Out of order

```console runnable
$ git clone -q courier/full.bundle site2

$ git -C site2 fetch ../courier/ship3.bundle main; print "status $?"
error: Repository lacks these prerequisite commits:
error: 7addc8f92a711746d8599c26452bde790859b12c
status 1

$ git -C site2 log --oneline -1
d903c96 yard: entry 3

$ git -C site2 count-objects -v | sed -n "1p;3p"
count: 0
in-pack: 13

$ git -C site2 fetch -q ../courier/ship2.bundle main && git -C site2 merge -q --ff-only FETCH_HEAD; print "status $?"
status 0

$ git -C site2 fetch ../courier/ship3.bundle main; print "status $?"
From ../courier/ship3.bundle
 * branch            main       -> FETCH_HEAD
status 0

$ git -C site2 merge --ff-only FETCH_HEAD
Updating 7addc8f..9bb9d29
Fast-forward
 entry6.md | 1 +
 1 file changed, 1 insertion(+)
 create mode 100644 entry6.md

$ git -C site2 log --oneline -1
9bb9d29 yard: entry 6

$ git -c init.defaultBranch=main clone -q courier/ship2.bundle fromship; print "status $?"
error: Repository lacks these prerequisite commits:
error: d903c96e7b6a1e7eb530c88ca9f59dba2cab2014
fatal: remote transport reported error
status 128
```

A fresh clone from the complete bundle, at the third entry again, and this time the third shipment goes first. The refusal is the same two lines `git bundle verify` printed, now coming out of `git fetch`, and the status is 1 rather than 128 — a rejection, not a crash. The tip is unchanged and the object count is still thirteen, so the fetch stopped before writing anything: the prerequisite check happens when the bundle is opened, not after the objects are in.

Apply the second shipment, then the third, and both land. That is the whole rule for a chain of incrementals: each one's prerequisite is the previous one's tip, so they go on in the order they were cut, and the receiving end is what enforces it. Nobody at `hq` can make an out-of-order shipment work.

The last command is the other half of that rule. Cloning from `ship2.bundle` cannot work — a clone starts from nothing, so the prerequisite is missing by definition — and the error says so twice: the prerequisite line from the bundle code, then `fatal: remote transport reported error` from the clone, status 128. The `-c init.defaultBranch=main` is there to keep the output short: an incremental bundle carries no `HEAD` line, so Git has nothing to tell it which branch the clone should be on and it would otherwise add its advice about the default branch name on top of the failure. Only a complete bundle is a clone source.

## Objects without refs

```console runnable
$ git init -q -b main plain

$ git -C plain bundle unbundle ../courier/full.bundle; print "status $?"
d903c96e7b6a1e7eb530c88ca9f59dba2cab2014 refs/heads/main
685ff0fc7c932020bc49f24b50db34c157370842 refs/heads/rota
650cfb0be741958955f7e9b3a696fb3e4149f1f2 refs/tags/v1
d903c96e7b6a1e7eb530c88ca9f59dba2cab2014 HEAD
status 0

$ git -C plain for-each-ref | wc -l
0

$ git -C plain count-objects -v | sed -n "1p;3p"
count: 0
in-pack: 13

$ git -C plain cat-file -t d903c96e7b6a1e7eb530c88ca9f59dba2cab2014
commit

$ git -C plain log --oneline -1 d903c96
d903c96 yard: entry 3

$ git -C plain bundle unbundle ../courier/ship3.bundle; print "status $?"
error: Repository lacks these prerequisite commits:
error: 7addc8f92a711746d8599c26452bde790859b12c
status 1

$ git -C plain bundle unbundle ../courier/ship2.bundle; print "status $?"
7addc8f92a711746d8599c26452bde790859b12c refs/heads/main
status 0

$ git -C plain update-ref refs/heads/main 7addc8f

$ git -C plain log --oneline -1
7addc8f yard: entry 5

$ git -C plain rev-list --count main
5
```

`git bundle unbundle` is the lower half of a fetch. In an empty repository it reads the pack into the object store and prints the bundle's ref list on the way out — and then stops. `git for-each-ref` counts zero refs: not one of those four names was created. The objects are there, all thirteen of them in one pack, and `git cat-file -t` and `git log` reach the third entry by object name, but nothing points at it. In a repository with no refs at all, every object is unreachable, which means the next `git gc` would be entitled to delete the lot.

Unbundle is subject to the same prerequisite check as everything else — `ship3.bundle` is refused here with status 1, `ship2.bundle` goes in with status 0 — and the one ref line it prints is the material for the next step. `git update-ref refs/heads/main 7addc8f` is the upper half of the fetch, done by hand, and the repository becomes an ordinary one with five commits on `main`.

That is the tool for the case where you want the objects but not the sender's names: a bundle whose `main` would clobber yours, or a restore where every branch has to land under a different prefix. Everywhere else, `git fetch` with a refspec does both halves and does them atomically.

## The return leg

```console runnable
$ git -C site config set user.name Site

$ git -C site config set user.email site@example.invalid

$ cd site

$ printf "the swap\n" > swap.md; git add swap.md

$ GIT_AUTHOR_DATE="2026-09-07T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-07T07:00:00+00:00" git commit -q -m "site: the swap"; print "status $?"
status 0

$ git log --oneline -1
193dd27 site: the swap

$ git bundle create ../courier/back.bundle origin/main..main

$ git bundle verify ../courier/back.bundle; print "status $?"
../courier/back.bundle is okay
The bundle contains this ref:
193dd275bde392288a4970dff388f3ecc0f4fdac refs/heads/main
The bundle requires this ref:
9bb9d2935ab5278f900b83e50fa41c5a11c4856f
The bundle uses this hash algorithm: sha1
status 0

$ cd ..

$ git -C hq fetch ../courier/back.bundle main:refs/heads/fromsite; print "status $?"
From ../courier/back.bundle
 * [new branch]      main       -> fromsite
status 0

$ git -C hq log --oneline -2 fromsite
193dd27 site: the swap
9bb9d29 yard: entry 6

$ git -C hq branch
  fromsite
* main
  rota
```

Traffic in the other direction is the same mechanism with the roles swapped. First, an identity: a clone carries no `user.name`, and this one was made from a file by a site that has never configured Git, so the commit would be refused without the two `config set` commands. Then an ordinary commit — the dates are pinned here so the commit comes out with the same object name in every run of this lab.

`git bundle create ../courier/back.bundle origin/main..main` is the shipment, and the range is the point. `origin/main` is this clone's record of what the far end had at the last exchange, so `origin/main..main` is *exactly* the work done since, and the bundle's own verify says as much: it contains `main` at `193dd27`, and it requires `9bb9d29`, the sixth entry — the commit `hq` is standing on.

At `hq`, the fetch names its destination: `main:refs/heads/fromsite` takes the bundle's `main` and writes it to a local branch called `fromsite`, reported as a new branch. Nothing was merged, nothing was reviewed in a hurry, and `hq`'s own `main` is untouched — `git branch` lists all three. The site's commit sits on top of the sixth entry, which is what makes it a fast-forward whenever somebody at `hq` decides to take it. Choosing the local ref name at the receiving end is the whole safety margin of an offline exchange: incoming history lands somewhere you can look at it. [[undo-and-recovery]] is the module for when that discipline slips.

## When it does not work

```console runnable
$ git -C site fetch ../courier/missing.bundle main; print "status $?"
fatal: '../courier/missing.bundle' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
status 128

$ git -C site fetch ../courier/ship2.bundle rota; print "status $?"
fatal: couldn't find remote ref rota
status 128

$ git -C site fetch ../courier/ship2.bundle main; print "status $?"
From ../courier/ship2.bundle
 * branch            main       -> FETCH_HEAD
status 0

$ git -C site bundle verify ../courier/ship3.bundle; print "status $?"
../courier/ship3.bundle is okay
The bundle contains this ref:
9bb9d2935ab5278f900b83e50fa41c5a11c4856f refs/heads/main
The bundle requires this ref:
7addc8f92a711746d8599c26452bde790859b12c
The bundle uses this hash algorithm: sha1
status 0
```

Three refusals and a non-event, all worth recognising.

A path that is not there is not a missing bundle, it is a missing *remote*: `fatal: '../courier/missing.bundle' does not appear to be a git repository`, then the generic advice about access rights and status 128. Git had no way to know you meant a file rather than a directory with a repository in it.

A ref the shipment never carried gives `fatal: couldn't find remote ref rota` with status 128. `rota` exists at `hq` and travelled in the complete bundle, but the incremental shipments were cut from a range on `main` and carry one ref each. What the sender selected is what the receiver can ask for, and `git bundle list-heads` is how you find out before you ask.

Re-fetching a shipment that has already landed is a non-event: `FETCH_HEAD` is written again, nothing else changes, status 0. Shipments are safe to replay, which matters when a bag arrives twice or you cannot remember what you did last week.

And the file that was refused earlier now verifies, with `ship3.bundle` reporting its prerequisite `7addc8f` as satisfied, because the repository it is being asked about has moved on. A bundle is not valid or invalid; it is applicable or not, here, now. [[maintenance-and-integrity]] has the checks for the other question — whether the objects you ended up with are sound.

```task
id: age-clone-the-bag
title: Clone out of the courier bag
goal: |
  `~/lab/bundles-and-backups/arrive` holds `hq` and a `courier` directory with three bundles in it. Only one of them is a complete history.

  Clone that one into a directory called `site` inside the lab directory, then describe what arrived. Write four files in the lab directory:

  - `tip.txt`: the one-line log of the clone's checked-out commit;
  - `remote.txt`: the file name at the end of the clone's `origin` url, with no directories;
  - `tags.txt`: the tags that came with it;
  - `heads.txt`: how many remote-tracking refs the clone has.
hints:
  - '`git bundle list-heads` reads each file''s ref list without a repository; the complete one is the file with four refs and a HEAD.'
  - '`git clone courier/full.bundle site` is the whole clone — a bundle is a source like any other.'
  - '`git -C site config get remote.origin.url` prints the url, and `basename` cuts it down to the file name.'
  - '`git -C site for-each-ref refs/remotes` lists the tracking refs, including `origin/HEAD`.'
checks:
  - name: The clone is at the third entry
    run: "cd /home/learner/lab/bundles-and-backups/arrive && cat tip.txt"
    expect: "d903c96 yard: entry 3"
  - name: And its remote is the bundle file
    run: "cd /home/learner/lab/bundles-and-backups/arrive && cat remote.txt"
    expect: "full.bundle"
  - name: The tag travelled in the bundle
    run: "cd /home/learner/lab/bundles-and-backups/arrive && cat tags.txt"
    expect: "v1"
  - name: Three tracking refs, counting origin/HEAD
    run: "cd /home/learner/lab/bundles-and-backups/arrive && cat heads.txt"
    expect: "3"
setup: |
  SWAP_DIR=/home/learner/lab/bundles-and-backups/arrive
  @include shared/swap-start.sh
solution: |
  cd ~/lab/bundles-and-backups/arrive
  git clone -q courier/full.bundle site
  git -C site log --oneline -1 > tip.txt
  basename "$(git -C site config get remote.origin.url)" > remote.txt
  git -C site tag > tags.txt
  git -C site for-each-ref refs/remotes | wc -l > heads.txt
  cat tip.txt remote.txt tags.txt heads.txt
```

```task
id: age-apply-the-chain
title: Apply the chain in order
goal: |
  `~/lab/bundles-and-backups/order` holds `hq` and the same three bundles. Bring a clone all the way up to the yard's sixth entry using nothing but the files in `courier`.

  Clone the complete bundle into `site`, apply the two incremental shipments in the order they were cut, and fast-forward the branch each time. Then write three files in the lab directory:

  - `tip.txt`: the one-line log of the site's `main`;
  - `count.txt`: how many commits are reachable from the site's `main`;
  - `entries.txt`: how many `entry*.md` files are in the site's working tree.
hints:
  - '`git bundle verify` inside the clone tells you which shipment can go on next, and which one is still waiting for a prerequisite.'
  - 'A fetch with a bare branch name only writes FETCH_HEAD: `git -C site fetch ../courier/ship2.bundle main`, then `git -C site merge --ff-only FETCH_HEAD`.'
  - 'The second shipment has to land before the third one will be accepted at all.'
  - '`git -C site rev-list --count main` counts the commits, and `ls site/entry*.md | wc -l` counts the files on disk.'
checks:
  - name: The site is at the sixth entry
    run: "cd /home/learner/lab/bundles-and-backups/order && cat tip.txt"
    expect: "9bb9d29 yard: entry 6"
  - name: Six commits, not a truncated history
    run: "cd /home/learner/lab/bundles-and-backups/order && cat count.txt"
    expect: "6"
  - name: And the working tree followed the branch
    run: "cd /home/learner/lab/bundles-and-backups/order && cat entries.txt"
    expect: "6"
  - name: Same commit as hq is standing on
    run: "cd /home/learner/lab/bundles-and-backups/order && test \"$(git -C site rev-parse main)\" = \"$(git -C hq rev-parse main)\" && echo same"
    expect: "same"
setup: |
  SWAP_DIR=/home/learner/lab/bundles-and-backups/order
  @include shared/swap-start.sh
solution: |
  cd ~/lab/bundles-and-backups/order
  git clone -q courier/full.bundle site
  git -C site fetch -q ../courier/ship2.bundle main
  git -C site merge -q --ff-only FETCH_HEAD
  git -C site fetch -q ../courier/ship3.bundle main
  git -C site merge -q --ff-only FETCH_HEAD
  git -C site log --oneline -1 > tip.txt
  git -C site rev-list --count main > count.txt
  ls site/entry*.md | wc -l > entries.txt
  cat tip.txt count.txt entries.txt
```

```task
id: age-refuse-out-of-order
title: Record the refusal and prove it changed nothing
goal: |
  `~/lab/bundles-and-backups/misorder` holds `hq` and the bag. Clone the complete bundle into `site`, then try the *third* shipment on it straight away, which cannot work.

  Capture the refusal instead of fixing it. Write four files in the lab directory:

  - `error.txt`: everything the failing fetch printed, both streams;
  - `status.txt`: the exit status of that fetch;
  - `missing.txt`: the object name the bundle wanted and did not find, on its own;
  - `tip.txt`: the one-line log of the site's `main` afterwards.
hints:
  - 'Redirect both streams and read the status straight after: `git -C site fetch ../courier/ship3.bundle main > error.txt 2>&1; printf "%s\n" "$?" > status.txt`.'
  - 'The object name is the second field of the line that starts with the word error and a hexadecimal digit.'
  - 'Do not apply the second shipment first — the point of the task is the repository that cannot take this file yet.'
checks:
  - name: The refusal names a prerequisite
    run: "cd /home/learner/lab/bundles-and-backups/misorder && grep -c prerequisite error.txt"
    expect: "1"
  - name: A rejection, not a crash
    run: "cd /home/learner/lab/bundles-and-backups/misorder && cat status.txt"
    expect: "1"
  - name: The missing commit is the fifth entry
    run: "cd /home/learner/lab/bundles-and-backups/misorder && cat missing.txt"
    expect: "7addc8f92a711746d8599c26452bde790859b12c"
  - name: And the clone was left where it was
    run: "cd /home/learner/lab/bundles-and-backups/misorder && cat tip.txt"
    expect: "d903c96 yard: entry 3"
setup: |
  SWAP_DIR=/home/learner/lab/bundles-and-backups/misorder
  @include shared/swap-start.sh
solution: |
  cd ~/lab/bundles-and-backups/misorder
  git clone -q courier/full.bundle site
  git -C site fetch ../courier/ship3.bundle main > error.txt 2>&1; printf '%s\n' "$?" > status.txt
  grep "^error: [0-9a-f]" error.txt | awk '{ print $2 }' > missing.txt
  git -C site log --oneline -1 > tip.txt
  cat error.txt status.txt missing.txt tip.txt
```

```task
id: age-ship-back
title: Send the work home
goal: |
  `~/lab/bundles-and-backups/back` holds `hq`, the bag, and a `site` clone that is already up to date with the yard's sixth entry. The site has one file, `swap.md`, that has never been committed.

  Send it home. Commit `swap.md` with the message `site: the swap`, bundle exactly the work `hq` does not have into `courier/back.bundle`, and apply it at `hq` as a new branch called `fromsite` without moving `hq`'s own `main`. Then write one file in the lab directory:

  - `prereq.txt`: the object name your bundle requires of the receiving repository, on its own.
hints:
  - 'The site''s `origin/main` is its record of what the far end already has, so `origin/main..main` is the range to bundle.'
  - 'The requirement is printed by `git bundle verify`, on the line after the one that says the bundle requires a ref — and that output needs both streams redirected to be read by a pipe.'
  - 'A fetch chooses the name it writes to: `git -C hq fetch ../courier/back.bundle main:refs/heads/fromsite`.'
checks:
  - name: The branch arrived at hq
    run: "cd /home/learner/lab/bundles-and-backups/back && git -C hq log -1 --format=%s fromsite"
    expect: "site: the swap"
  - name: Sitting on top of the sixth entry
    run: "cd /home/learner/lab/bundles-and-backups/back && git -C hq log -1 --format=\"%h %s\" fromsite^"
    expect: "9bb9d29 yard: entry 6"
  - name: And nothing else at hq moved
    run: "cd /home/learner/lab/bundles-and-backups/back && git -C hq for-each-ref --format=\"%(refname:short)\" refs/heads | paste -sd\" \" -"
    expect: "fromsite main rota"
  - name: The shipment is incremental, not a whole repository
    run: "cd /home/learner/lab/bundles-and-backups/back && cat prereq.txt"
    expect: "9bb9d2935ab5278f900b83e50fa41c5a11c4856f"
setup: |
  SWAP_DIR=/home/learner/lab/bundles-and-backups/back
  SWAP_SITE=1
  @include shared/swap-start.sh
solution: |
  cd ~/lab/bundles-and-backups/back
  git -C site add swap.md
  git -C site commit -q -m "site: the swap"
  git -C site bundle create ../courier/back.bundle origin/main..main
  git -C site bundle verify ../courier/back.bundle 2>&1 | grep -A1 "requires" | tail -1 | awk '{ print $1 }' > prereq.txt
  git -C hq fetch ../courier/back.bundle main:refs/heads/fromsite
  cat prereq.txt
```

```quiz
id: age-fetch-head-only
question: "You run `git fetch ../courier/ship2.bundle main` in a clone made from a bundle, and it reports a branch arriving at `FETCH_HEAD`. Why does `git status` still show the branch in step with `origin/main`?"
options:
  - id: a
    text: "The refspec had no destination, so only FETCH_HEAD was written — `origin/main` is a tracking ref for the file the clone came from, and that file has not changed"
    correct: true
  - id: b
    text: "The fetch failed silently because a bundle cannot update tracking refs"
  - id: c
    text: "`git status` does not read tracking refs after a fetch until the next `git gc`"
  - id: d
    text: "The shipment only contained the prerequisite, so there was nothing to be behind by"
explanation: |
  A bare branch name on a fetch command line means *bring this and leave it in FETCH_HEAD*, which is why the next step is a merge from `FETCH_HEAD` rather than from a tracking branch. If you would rather the tracking ref moved, give the fetch a destination — a refspec like `refs/heads/*:refs/remotes/origin/*` — or point `origin` at the shipment with `git remote set-url` and let the clone's configured refspec do it.
```

```quiz
id: age-order-enforcement
question: "A bag arrives with two incremental bundles and no note about order. You apply the later one first. What happens?"
options:
  - id: a
    text: "The fetch is refused with a prerequisite error and a status of 1, and nothing is written to the repository — the receiving end checks the header before unpacking"
    correct: true
  - id: b
    text: "The objects are unpacked and left dangling until the earlier bundle fills the gap"
  - id: c
    text: "The fetch succeeds and the history is created with a gap in it"
  - id: d
    text: "Git reorders the bundles automatically by reading both headers"
explanation: |
  Each incremental bundle's prerequisite is the tip of the shipment before it, so a chain only goes on in the order it was cut, and the repository receiving it is what enforces that. The check happens when the bundle is opened: the tip is unchanged and the object count is unchanged after a refusal. `git bundle verify` asks the same question without the fetch, which is the civilised way to work out the order from the files themselves.
```

```quiz
id: age-unbundle-scope
question: "`git bundle unbundle full.bundle` in an empty repository prints four ref lines and exits 0, but `git for-each-ref` then counts no refs. What was created?"
options:
  - id: a
    text: "The objects only — unbundle is the object half of a fetch, and the ref lines it prints are the names it did *not* create, left for you to place with `git update-ref`"
    correct: true
  - id: b
    text: "Nothing: unbundle is a dry run and the status of 0 only means the file parsed"
  - id: c
    text: "The refs were created but are invisible until the repository is repacked"
  - id: d
    text: "The objects and the refs, but under a `refs/bundle/` prefix that `for-each-ref` hides"
explanation: |
  Unbundle reads the pack into the object store and stops. That is useful when the sender's names are not the names you want — an incoming `main` that would clobber yours, or a restore that must land under a different prefix — and it is a trap otherwise: a repository with objects and no refs has nothing reachable, so the next `git gc` is entitled to remove them. `git fetch` with an explicit refspec does both halves, which is what you want almost every time.
```

```quiz
id: age-not-a-clone-source
question: "Why can `git clone` not use an incremental bundle, no matter how the command is written?"
options:
  - id: a
    text: "A clone starts from an empty object store, so a bundle with a prerequisite can never have it satisfied — and a range bundle carries no HEAD line to say what to check out either"
    correct: true
  - id: b
    text: "Clone only accepts bundles written in version 3 of the format"
  - id: c
    text: "Clone refuses any bundle that contains fewer refs than the source repository had"
  - id: d
    text: "It can, as long as the prerequisite commit is named on the command line"
explanation: |
  The prerequisite is a demand on the receiving repository, and a brand new one has nothing in it. The failure says both parts: the prerequisite line from the bundle reader, then `fatal: remote transport reported error` from the clone, with a status of 128. Clone from the complete bundle, then apply the incrementals with `git fetch` — which is the shape of every air-gapped exchange: one big file once, small files thereafter.
```
