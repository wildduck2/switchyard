---
id: server-backup-and-rejection
title: Server rejection and restoration
summary: "A new bare repository takes a rewritten branch and a deleted one without a word, and keeps no record of what was there. This lesson closes both doors with receive.denyNonFastForwards and receive.denyDeletes, turns on the reflog a server has no business running without, recovers a clobbered branch from an unreachable object and from the reflog, makes a verified bundle, puts a deleted branch back from it, and rebuilds the whole repository from the bundle after deleting it."
minutes: 55
objectives:
  - "Say what a bare repository allows and records by default, and why both are a problem on a server"
  - "Recover a clobbered branch from an unreachable object and from the reflog"
  - "Turn on core.logAllRefUpdates on a server and read the reflog a push leaves"
  - "Explain the difference between a lease rejection and a server rejection"
  - "Set receive.denyNonFastForwards and receive.denyDeletes and read the refusals they produce"
  - "Make a bundle of every ref, verify it against the repository it came from, and list what is in it"
  - "Restore one ref and a whole repository from a bundle, and name what a bundle does not carry"
sources:
  - title: "git-config(1), receive.denyNonFastForwards"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-receivedenyNonFastForwards
  - title: "git-bundle(1)"
    url: https://git-scm.com/docs/git-bundle
  - title: "Pro Git, Maintenance and Data Recovery"
    url: https://git-scm.com/book/en/v2/Git-Internals-Maintenance-and-Data-Recovery
resources:
  - title: "git-config(1), receive.denyDeletes"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-receivedenyDeletes
    kind: reference
    note: "The other half of the pair, and the one a protected branch on a hosted service really is."
  - title: "git-update-ref(1)"
    url: https://git-scm.com/docs/git-update-ref
    kind: reference
    note: "How a ref is set by hand, with -m for the reason the reflog records."
---

## What a new server allows

A bare repository out of the box is trusting and forgetful. It will take a branch that has been rewritten, it will take a branch that has been deleted, and because a bare repository keeps no reflog unless it is told to, it will not remember what was there a minute ago. Nothing about that is a bug: the defaults are meant for a repository on your own disk, where you are the only person who can hurt you.

A repository other people push to needs two things the defaults do not give it: rules about what may happen to a ref, and a record of what did happen. Both are a line of configuration, and this lesson sets them after watching what their absence costs.

## The repository, as it comes

```console runnable
$ pwd
/home/learner/lab/hosting-and-transports/deny

$ ls -A
work

$ git -C /srv/git/deny/yard.git for-each-ref --format="%(refname:short)  %(objectname:short)  %(contents:subject)"
main  e709e20  Note the gate hour
specials  7012ddc  Start the specials board

$ git -C /srv/git/deny/yard.git config get core.logAllRefUpdates

$ ls -A /srv/git/deny/yard.git
HEAD
config
description
hooks
info
objects
refs

$ git -C work log --format="%h  %s"
e709e20  Note the gate hour
aeb0449  Add the oven list
2f5f3fb  Start the yard book
```

Two branches, with `specials` branched off the second commit of `main` — so `main`'s tip is held by nothing but `main`. `core.logAllRefUpdates` is unset, which is why `git config get` prints nothing and comes back unhappy, and there is no `logs` directory for it to write into. The clone has the three commits.

## A rewrite nobody noticed

Somebody rewrites the tip and pushes it:

```console runnable
$ printf 'The yard opens at five.\nThe gate is locked at ten.\n' > work/yard.md

$ git -C work commit -q -a --amend -m "Note the wrong gate hour"

$ git -C work push --force-with-lease
To /srv/git/deny/yard.git
 + e709e20...b86edbe main -> main (forced update)

$ git -C /srv/git/deny/yard.git log --format="%h  %s" -1 main
b86edbe  Note the wrong gate hour

$ git -C /srv/git/deny/yard.git reflog main

$ git -C /srv/git/deny/yard.git fsck --unreachable --no-reflogs
unreachable commit e709e20dbeb50d520057bed8fe01bc6bf329bdbd
unreachable blob 341920d72e9e1ea3d81eab8956ace8100e201cb9
unreachable tree 95165a07241e364175010361fb140305f2be1c10

$ git -C /srv/git/deny/yard.git log --format="%h  %ad  %s" --date=short -1 e709e20dbeb50d520057bed8fe01bc6bf329bdbd
e709e20  2026-09-22  Note the gate hour
```

The push went through on the first try, even though it was asked for with `--force-with-lease`: a lease only objects when the remote branch has moved behind this clone's back, and it had not. The two marks on the line are what a rewrite looks like — a `+` instead of a range of commits, and `(forced update)`. `main` now points at a different commit, with a different message, and the commit that was there is reachable from nothing.

`git reflog main` on the server says nothing at all, because there is no reflog to say it with. What is left is the object itself. `git fsck --unreachable` walks every object and lists the ones no ref can reach, and there it is: the commit, with the blob and the tree that belonged to it. Objects are not removed when a ref moves — they sit there until a `gc` decides they are old enough to go, which is the only reason any of this is recoverable.

A hash and a date are enough to tell whether it is the commit you want, and `git log -1` on an unreachable commit works exactly as it does on any other.

## Putting it back by hand

```console runnable
$ git -C /srv/git/deny/yard.git update-ref refs/heads/main e709e20dbeb50d520057bed8fe01bc6bf329bdbd

$ git -C /srv/git/deny/yard.git log --format="%h  %s" -1 main
e709e20  Note the gate hour
```

`git update-ref` writes a ref to an object name, with no questions about ancestry and no working tree involved. That is the tool for this job on a server: one command, and `main` is back where it was.

It is worth doing with a reason attached. `git update-ref -m 'restoring the gate hour commit' refs/heads/main <hash>` puts that sentence in the reflog, and the next person wondering what happened reads it there. Without `-m` the reflog entry has an empty reason, which you will see below.

## Turning the memory on

```console runnable
$ git -C /srv/git/deny/yard.git config set core.logAllRefUpdates true

$ ls -A /srv/git/deny/yard.git
HEAD
config
description
hooks
info
objects
refs
```

One setting, and nothing visible happens: the `logs` directory appears when the first ref update is recorded, not when the setting is written. `core.logAllRefUpdates` defaults to true in a repository with a working tree and *false in a bare one*, which is backwards for a server and is the first thing to change on one. The cost is a few bytes per push. The benefit is that every ref change becomes a line saying what moved, from what, to what, and when.

## Two different refusals

```console runnable
$ git -C work push --force-with-lease
To /srv/git/deny/yard.git
 ! [rejected]        main -> main (stale info)
error: failed to push some refs to '/srv/git/deny/yard.git'

$ git -C work fetch origin
From /srv/git/deny/yard
 + b86edbe...e709e20 main       -> origin/main  (forced update)

$ git -C work push --force-with-lease
To /srv/git/deny/yard.git
 + e709e20...b86edbe main -> main (forced update)

$ ls /srv/git/deny/yard.git/logs/refs/heads
main

$ git -C /srv/git/deny/yard.git reflog main
b86edbe main@{0}: push

$ git -C /srv/git/deny/yard.git update-ref refs/heads/main "main@{1}"

$ git -C /srv/git/deny/yard.git log --format="%h  %s" -1 main
e709e20  Note the gate hour

$ git -C /srv/git/deny/yard.git reflog main
e709e20 main@{0}: 
b86edbe main@{1}: push
```

Read the first rejection carefully: `(stale info)`, with no `remote:` line in front of it. The server never refused anything — the *client* did. `--force-with-lease` promises to overwrite the remote branch only if the remote branch is still where this clone last saw it, and this time it is not, because the branch was restored by hand in the meantime. That is the whole value of a lease: it turns *I know what I am overwriting* into something Git can check.

A `fetch` makes the clone's idea of the remote current again — note the `(forced update)` on the remote-tracking ref, which is the clone learning that the branch moved backwards — and then the lease holds and the force push goes through.

This time the reflog has it. `main@{0}` is the push, and `main@{1}` is not another entry but *the value `main` had before that entry*, which is how a reflog is read and why the restore is one command with no hash in it. After the restore the log has both lines, and the new entry's reason is empty, because this `update-ref` was run without `-m`.

## Closing the first door

```console runnable
$ git -C /srv/git/deny/yard.git config set receive.denyNonFastForwards true

$ git -C work push --force
remote: error: denying non-fast-forward refs/heads/main (you should pull first)        
To /srv/git/deny/yard.git
 ! [remote rejected] main -> main (non-fast-forward)
error: failed to push some refs to '/srv/git/deny/yard.git'

$ git -C /srv/git/deny/yard.git log --format="%h  %s" -1 main
e709e20  Note the gate hour

$ git -C work fetch -q origin && git -C work reset -q --hard origin/main

$ printf 'Compost goes out on Thursday.\n' >> work/yard.md

$ git -C work commit -q -a -m "Note the compost day"

$ git -C work push
To /srv/git/deny/yard.git
   e709e20..e5323c9  main -> main
```

`receive.denyNonFastForwards` is checked by `git receive-pack` on the server before the ref is updated, and this time there is a `remote:` line: the refusal comes from the other end. `--force` does not help, because force is an instruction to the client and this is a rule on the server — and a lease would not help either, for the same reason.

What the rule stops is exactly one thing: a ref moving to a commit that is not a descendant of the commit it points at. Everything else still works. The last four commands reset the clone to what the server has, make a new commit and push it, and that push is a fast-forward, so nobody minds. A *protected branch* on a hosted service is this setting, plus a few more, applied to a chosen set of branch names.

## A backup before the accident

```console runnable
$ git -C /srv/git/deny/yard.git ls-remote . > refs-before.txt

$ cat refs-before.txt
e5323c9a5d3cac7bf98028804a42cc12c381a033	HEAD
e5323c9a5d3cac7bf98028804a42cc12c381a033	refs/heads/main
7012ddc0871894ffa2ff10de8f1058c247230422	refs/heads/specials

$ git -C /srv/git/deny/yard.git bundle create ~/lab/hosting-and-transports/deny/yard-backup.bundle --all

$ git -C /srv/git/deny/yard.git bundle verify ~/lab/hosting-and-transports/deny/yard-backup.bundle
/home/learner/lab/hosting-and-transports/deny/yard-backup.bundle is okay
The bundle contains these 3 refs:
e5323c9a5d3cac7bf98028804a42cc12c381a033 refs/heads/main
7012ddc0871894ffa2ff10de8f1058c247230422 refs/heads/specials
e5323c9a5d3cac7bf98028804a42cc12c381a033 HEAD
The bundle records a complete history.
The bundle uses this hash algorithm: sha1

$ git bundle list-heads yard-backup.bundle
e5323c9a5d3cac7bf98028804a42cc12c381a033 refs/heads/main
7012ddc0871894ffa2ff10de8f1058c247230422 refs/heads/specials
e5323c9a5d3cac7bf98028804a42cc12c381a033 HEAD
```

A bundle is a single file holding objects and refs — a repository in one file, which `git clone`, `git fetch` and `git pull` can read as if it were a remote. `--all` puts every ref in it, and that is what makes this a backup rather than a transfer of one branch.

`git bundle verify` is the part people skip. It checks that the file is intact *and* that the repository it is run in has everything the bundle needs to be applied, which is why it has to be run inside a repository at all: a bundle can be made as an incremental, holding only the commits after some point, and then it is useless without a repository that already has the rest. `The bundle records a complete history` is the line that says this one needs nothing. `git bundle list-heads` reads only the ref list, and works anywhere, in a plain directory with no repository in sight.

Keep the ref list too. The three lines in `refs-before.txt` are what *restored* will have to mean later.

## Deleting a branch, and what it takes with it

```console runnable
$ git -C work push origin --delete specials
To /srv/git/deny/yard.git
 - [deleted]         specials

$ git -C /srv/git/deny/yard.git for-each-ref --format="%(refname)"
refs/heads/main

$ ls /srv/git/deny/yard.git/logs/refs/heads
main
```

The deletion is accepted: one line, no warning. The branch is gone from the ref list, and the `logs` directory has nothing to say about it — `specials` had not been updated since `core.logAllRefUpdates` was turned on, so no log was ever started for it, and deleting a ref removes its log in any case. The commit is still there in the objects, unreachable, waiting for a `gc` that will not care.

That is why deletion is the worse of the two. A rewrite leaves the branch behind, with a reflog entry naming what it held; a deletion leaves nothing but an object nobody is pointing at.

## Putting the branch back from the bundle

```console runnable
$ git -C /srv/git/deny/yard.git fetch ~/lab/hosting-and-transports/deny/yard-backup.bundle 'refs/heads/specials:refs/heads/specials'
From /home/learner/lab/hosting-and-transports/deny/yard-backup.bundle
 * [new branch]      specials   -> specials

$ git -C /srv/git/deny/yard.git for-each-ref --format="%(refname)  %(objectname:short)  %(contents:subject)"
refs/heads/main  e5323c9  Note the compost day
refs/heads/specials  7012ddc  Start the specials board
```

A bundle is a remote, so this is a `fetch` — and because it is a fetch, the refspec is the ordinary kind: *take `refs/heads/specials` out of that file and write it to `refs/heads/specials` here*. The branch is back at the same commit, with the same objects behind it, and the repository does not know anything happened.

## Closing the second door

```console runnable
$ git -C /srv/git/deny/yard.git config set receive.denyDeletes true

$ git -C work push origin --delete specials
remote: error: denying ref deletion for refs/heads/specials        
To /srv/git/deny/yard.git
 ! [remote rejected] specials (deletion prohibited)
error: failed to push some refs to '/srv/git/deny/yard.git'

$ git -C work push origin :specials
remote: error: denying ref deletion for refs/heads/specials        
To /srv/git/deny/yard.git
 ! [remote rejected] specials (deletion prohibited)
error: failed to push some refs to '/srv/git/deny/yard.git'

$ git -C /srv/git/deny/yard.git for-each-ref --format="%(refname)"
refs/heads/main
refs/heads/specials
```

`(deletion prohibited)` is the refusal, and both ways of asking for a deletion get it: `--delete specials`, and the older `:specials`, which is the same request written as a refspec with nothing on the left. The branches are untouched.

Now the pair is in place. On this repository a ref can only move forward, and no ref can be removed, by anybody pushing over any transport. Finer rules than that — *this* branch may not be rewritten but that one may, by these people and not those — are a `pre-receive` or `update` hook, which is what [[hooks-and-policy]] is about.

## Losing the whole thing

```console runnable
$ rm -rf /srv/git/deny/yard.git

$ git clone --bare yard-backup.bundle /srv/git/deny/yard.git
Cloning into bare repository '/srv/git/deny/yard.git'...

$ git -C /srv/git/deny/yard.git for-each-ref --format="%(refname)  %(objectname:short)"
refs/heads/main  e5323c9
refs/heads/specials  7012ddc

$ git -C /srv/git/deny/yard.git ls-remote . | diff refs-before.txt - && echo identical
identical

$ git -C /srv/git/deny/yard.git config get receive.denyDeletes

$ git -C /srv/git/deny/yard.git config list --local
core.repositoryformatversion=0
core.filemode=true
core.bare=true
remote.origin.url=/home/learner/lab/hosting-and-transports/deny/yard-backup.bundle
```

`git clone --bare` from the bundle, and the repository is back: the same refs at the same object names, which is what the `diff` against the saved ref list proves. That is the test of a backup, and the only one worth trusting — not *does the file exist* but *does what came out match what went in*.

Then read the last two commands, because they are the reason this block is here. `receive.denyDeletes` is gone. So is `receive.denyNonFastForwards`, so is `core.logAllRefUpdates`, and in their place is a `remote.origin.url` pointing at the bundle, left behind by the clone. **A bundle carries objects and refs. It does not carry the configuration, the hooks, the description, or anything else beside the history.** A restored repository is an unprotected repository until somebody puts the rules back.

## Where this leaves the server

```console runnable
$ git -C /srv/git/deny/yard.git remote remove origin

$ git -C /srv/git/deny/yard.git config set core.logAllRefUpdates true

$ git -C /srv/git/deny/yard.git config set receive.denyNonFastForwards true

$ git -C /srv/git/deny/yard.git config set receive.denyDeletes true

$ git -C /srv/git/deny/yard.git config list --local
core.repositoryformatversion=0
core.filemode=true
core.bare=true
core.logallrefupdates=true
receive.denynonfastforwards=true
receive.denydeletes=true

$ ls -A
refs-before.txt
work
yard-backup.bundle
```

The leftover remote is removed, the reflog is on, both doors are closed, and `git config list --local` says so in six lines. That is the whole of what this lesson added to the repository, and it is worth writing down somewhere a restore can be carried out from: a server rebuilt from a bundle needs these lines applied again, and nothing in the bundle will remind you.

Two habits come out of this. Back up with `--all`, and verify what you made against the repository it came from. And keep the configuration of a server repository somewhere other than inside it. [[bundles-and-backups]] goes further into bundles as a transport and as an archive, and [[maintenance-and-integrity]] into what `gc` does to the unreachable objects this lesson leaned on twice.

```quiz
id: deny-bare-defaults
question: "A new bare repository is set up for a team to push to, and nothing else is configured. What does it allow, and what does it record?"
options:
  - text: "Force pushes and deletions are both accepted, and no reflog is kept, because core.logAllRefUpdates is false in a bare repository"
    correct: true
  - "Force pushes are refused, deletions are accepted, and a reflog is kept"
  - "Both are accepted, and a reflog is kept, as in any other repository"
  - "Both are refused until a hook allows them, and a reflog is kept"
explain: "Nothing is refused and nothing is recorded. Each of those is one line of configuration away."
```

```quiz
id: deny-two-refusals
question: "A push comes back with `! [rejected] main -> main (stale info)` and no `remote:` line anywhere in the output. What happened?"
options:
  - text: "The client refused: --force-with-lease found the remote branch somewhere other than where this clone last saw it"
    correct: true
  - "The server refused because receive.denyNonFastForwards is set"
  - "The server refused because deletions are prohibited on that repository"
  - "The transport dropped the connection, so Git could not tell what the remote held"
explain: "A lease is checked by the client against its own remote-tracking ref. A refusal from the server arrives with a remote: line in front of it."
```

```quiz
id: deny-delete-reflog
question: "A branch is deleted on a server that has core.logAllRefUpdates on and has been recording that branch. Where is the commit it pointed at?"
options:
  - text: "In the objects, unreachable, until a gc removes it; the branch's reflog went with the branch"
    correct: true
  - "In the branch's reflog, which survives the deletion for ninety days"
  - "Nowhere: deleting a ref deletes the objects it held"
  - "In HEAD's reflog, which records every ref update made in the repository"
explain: "Deleting a ref deletes its log too. git fsck --unreachable and a backup are what you have left."
```

```quiz
id: deny-bundle-contents
question: "A server repository is rebuilt with `git clone --bare backup.bundle`, from a bundle made with --all. What is missing?"
options:
  - text: "Everything that is not objects and refs: the configuration, the hooks and the description"
    correct: true
  - "Nothing; a bundle made with --all is a complete copy of the repository"
  - "The tags, because a bundle only carries branches"
  - "The reflogs, but the configuration and the hooks come across with it"
explain: "A bundle is a history in a file. The rules you set on a server have to be set again after a restore."
```

```task
id: deny-close-both-doors
title: Close both doors on the server
goal: |
  `/srv/git/deny-doors/yard.git` takes anything. A force push over `main` and a deletion of `specials` are both accepted, and it keeps no record of either.

  Configure it so that a ref can only move forward, no ref can be deleted, and every ref update is recorded.
hints:
  - 'Two receive.* settings refuse the two kinds of push, and both are booleans.'
  - 'The record is core.logAllRefUpdates, which is false in a bare repository.'
  - 'git config set writes them, and nothing has to be restarted afterwards.'
setup: |
  DENY_DIR=/home/learner/lab/hosting-and-transports/deny-doors
  DENY_SHAPE=plain
  @include shared/deny-start.sh
checks:
  - name: A force push over main is refused
    run: cd /home/learner/lab/hosting-and-transports/deny-doors/work && B=/srv/git/deny-doors/yard.git && git fetch -q origin && git reset -q --hard origin/main && git commit -q -a --allow-empty --amend -m 'A rewritten tip' && S=$(git -C "$B" rev-parse refs/heads/main) && git push --force 2>&1 | grep -c 'remote rejected'; git -C "$B" update-ref refs/heads/main "$S"; git -C "$B" log --format=%s -1 main
    expect: |
      1
      Note the gate hour
  - name: A deletion of specials is refused
    run: cd /home/learner/lab/hosting-and-transports/deny-doors/work && B=/srv/git/deny-doors/yard.git && S=$(git -C "$B" rev-parse refs/heads/specials) && git push origin --delete specials 2>&1 | grep -c 'deletion prohibited'; git -C "$B" update-ref refs/heads/specials "$S"; git -C "$B" log --format=%s -1 specials
    expect: |
      1
      Start the specials board
  - name: Ref updates are recorded
    run: git -C /srv/git/deny-doors/yard.git config get core.logAllRefUpdates
    expect: |
      true
solution: |
  B=/srv/git/deny-doors/yard.git
  git -C "$B" config set receive.denyNonFastForwards true
  git -C "$B" config set receive.denyDeletes true
  git -C "$B" config set core.logAllRefUpdates true
  git -C "$B" config list --local
```

```task
id: deny-undo-the-rewrite
title: Undo a force push from the reflog
goal: |
  Somebody has force-pushed over `main` in `/srv/git/deny-rewrite/yard.git`. Its tip is now a commit called `Note the wrong gate hour`, and the commit it replaced is in the server's reflog and nowhere else.

  Put `main` back where it was, and leave `restoring main after a force push` in the reflog as the reason.
hints:
  - 'git reflog main, run in the server repository, shows the entry the push left.'
  - 'main@{1} is the value main had before the newest entry, so no hash has to be typed anywhere.'
  - 'git update-ref takes -m for the reason the reflog records.'
setup: |
  DENY_DIR=/home/learner/lab/hosting-and-transports/deny-rewrite
  DENY_SHAPE=rewritten
  @include shared/deny-start.sh
checks:
  - name: main is back at the commit that was there, with its history behind it
    run: git -C /srv/git/deny-rewrite/yard.git log --format=%s main
    expect: |
      Note the gate hour
      Add the oven list
      Start the yard book
  - name: The newest reflog entry says why
    run: git -C /srv/git/deny-rewrite/yard.git reflog main --format=%gs | head -1
    expect: |
      restoring main after a force push
solution: |
  B=/srv/git/deny-rewrite/yard.git
  git -C "$B" reflog main
  git -C "$B" update-ref -m 'restoring main after a force push' refs/heads/main 'main@{1}'
  git -C "$B" log --format="%h  %s" -1 main
```

```task
id: deny-make-the-backup
title: Make a backup worth having
goal: |
  `/srv/git/deny-backup/yard.git` has two branches and no backup.

  Write a bundle of every ref in it to `yard-backup.bundle` in the lab folder, and check the bundle against the repository it came from.
hints:
  - 'git bundle create takes the file first and then what to put in it, and --all is every ref.'
  - 'git bundle verify needs a repository to check the bundle against, so run it with -C or from inside one.'
  - 'git bundle list-heads reads the ref list out of the file and needs no repository at all.'
setup: |
  DENY_DIR=/home/learner/lab/hosting-and-transports/deny-backup
  DENY_SHAPE=plain
  @include shared/deny-start.sh
checks:
  - name: The bundle is intact and records a complete history
    run: git -C /srv/git/deny-backup/yard.git bundle verify /home/learner/lab/hosting-and-transports/deny-backup/yard-backup.bundle | grep -c 'records a complete history'
    expect: |
      1
  - name: What is in the bundle matches what is in the repository
    run: cd /home/learner/lab/hosting-and-transports/deny-backup && git bundle list-heads yard-backup.bundle | grep refs/heads | sort > bundle-refs.txt && git -C /srv/git/deny-backup/yard.git for-each-ref --format='%(objectname) %(refname)' refs/heads | sort | diff - bundle-refs.txt && echo same
    expect: |
      same
solution: |
  cd ~/lab/hosting-and-transports/deny-backup
  git -C /srv/git/deny-backup/yard.git bundle create ~/lab/hosting-and-transports/deny-backup/yard-backup.bundle --all
  git -C /srv/git/deny-backup/yard.git bundle verify ~/lab/hosting-and-transports/deny-backup/yard-backup.bundle
  git bundle list-heads yard-backup.bundle
```

```task
id: deny-restore-the-branch
title: Put a deleted branch back
goal: |
  `specials` has been deleted from `/srv/git/deny-lost/yard.git`, and no reflog was ever kept for it. The lab folder holds `yard-backup.bundle`, made while the branch was still there.

  Restore `refs/heads/specials` in the server repository from the bundle, without touching `main`.
hints:
  - 'A bundle is a remote, and git fetch can read one.'
  - 'A refspec says where to put what you fetch — source:destination.'
  - 'Run the fetch in the server repository, with git -C, so the branch lands there and not in a clone.'
setup: |
  DENY_DIR=/home/learner/lab/hosting-and-transports/deny-lost
  DENY_SHAPE=lost
  @include shared/deny-start.sh
checks:
  - name: Both branches are there, and main is where it was
    run: git -C /srv/git/deny-lost/yard.git for-each-ref --format='%(refname:short)  %(contents:subject)' refs/heads
    expect: |
      main  Note the gate hour
      specials  Start the specials board
  - name: specials has its whole history, not just a tip
    run: git -C /srv/git/deny-lost/yard.git log --format=%s refs/heads/specials
    expect: |
      Start the specials board
      Add the oven list
      Start the yard book
  - name: The objects came across with the ref
    run: git -C /srv/git/deny-lost/yard.git cat-file -p refs/heads/specials:specials.md
    expect: |
      Monday: rye
solution: |
  B=/srv/git/deny-lost/yard.git
  git -C "$B" fetch ~/lab/hosting-and-transports/deny-lost/yard-backup.bundle 'refs/heads/specials:refs/heads/specials'
  git -C "$B" for-each-ref --format="%(refname)  %(objectname:short)"
```
