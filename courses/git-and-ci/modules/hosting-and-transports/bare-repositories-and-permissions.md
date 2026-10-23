---
id: bare-repositories-and-permissions
title: Bare repositories and shared permissions
summary: "A Git server is a directory, a Unix group and a set of permissions. This lesson looks inside a bare repository, watches a second account be refused for ownership and then let in, pushes as two members of the owning group and as an account outside it, repairs a repository that was created without group sharing, and compares git clone --bare with git clone --mirror."
minutes: 55
objectives:
  - "Describe what a bare repository holds and how it differs from a working clone"
  - "Read the ownership, group and mode of a repository served to several accounts"
  - "Explain the dubious ownership refusal and clear it with safe.directory"
  - "Give a repository to a Unix group with git init --bare --shared=group and the group bits"
  - "Predict whether a given account can read, write or neither, and check it"
  - "Repair a repository that was created without group sharing"
  - "Choose between git clone --bare and git clone --mirror for a copy that is kept up to date"
sources:
  - title: "git-init, the --shared option"
    url: https://git-scm.com/docs/git-init#Documentation/git-init.txt---sharedfalsetrueumaskgroupallworldeverybody0xxx
  - title: "Pro Git, Getting Git on a Server"
    url: https://git-scm.com/book/en/v2/Git-on-the-Server-Getting-Git-on-a-Server
  - title: "git-config, the safe.directory setting"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-safedirectory
resources:
  - title: "git-clone, the --bare and --mirror options"
    url: https://git-scm.com/docs/git-clone#Documentation/git-clone.txt---mirror
    kind: reference
    note: "One copies the branches, the other copies every ref and keeps fetching them."
  - title: "git-config, the core.sharedRepository setting"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-coresharedRepository
    kind: reference
    note: "What --shared writes, and what Git does with it when it creates files later."
---

## A server is a directory

The clone you work in has a working tree and a `.git` directory beside it. A server has no working tree at all: the contents of `.git` are the repository, and the directory is named `yard.git` by convention to say so.

The lab has one of each. `~/lab/hosting-and-transports/sharing/work` is an ordinary repository, and `/srv/git/sharing/yard.git` is the server it pushes to.

```console runnable
$ ls
oven.md
yard.md

$ ls .git
COMMIT_EDITMSG
FETCH_HEAD
HEAD
config
description
hooks
index
info
logs
objects
refs

$ ls /srv/git/sharing/yard.git
HEAD
config
description
hooks
info
objects
refs

$ git -C /srv/git/sharing/yard.git config get core.bare
true

$ git -C /srv/git/sharing/yard.git for-each-ref --format='%(refname)'
refs/heads/main
refs/heads/specials
refs/review/1
refs/tags/v1
```

`ls` in the working repository shows the files of the project; `ls .git` shows the machinery beside them. `ls /srv/git/sharing/yard.git` shows that machinery and nothing else: `HEAD`, `config`, `description`, `hooks`, `info`, `objects` and `refs`. There are no project files to list, because nothing is checked out.

`core.bare` is `true`, which is the setting that tells Git there is no working tree here — commands that would need one refuse. And `for-each-ref` shows this server carries more than branches: two branches, a tag, and a proposal under `refs/review/1` left by the refspec lesson.

A server made this way is a plain directory. Everything that follows is about who may read it and who may write to it, which on one machine is a Unix question rather than a Git one.

## Who owns it, and who may write

```console runnable
$ ls -ld . yard.git yard.git/objects yard.git/refs/heads
drwxrwsr-x  3 root yardteam 4096 Oct 20 04:32 .
drwxrwsr-x  6 root yardteam 4096 Oct 20 04:32 yard.git
drwxrwsr-x 20 root yardteam 4096 Oct 20 04:32 yard.git/objects
drwxrwsr-x  2 root yardteam 4096 Oct 20 04:32 yard.git/refs/heads

$ git -C yard.git config get core.sharedRepository
1

$ id baker
uid=1001(baker) gid=1002(baker) groups=1002(baker),1001(yardteam)

$ id visitor
uid=1003(visitor) gid=1004(visitor) groups=1004(visitor)
```

Read the modes one column at a time. `/srv/git/sharing` and the repository inside it are `drwxrwsr-x`, owned by `root` with the group `yardteam`: the owner may do anything, the **group may write**, everyone else may read and traverse. The `s` where the group's execute bit would be is the **setgid** bit, and on a directory it means every file and directory created inside inherits the group `yardteam` rather than the creator's own group. That one bit is what keeps a shared repository shared as it grows.

`core.sharedRepository` is `1`, which is how `git init --shared=group` records itself. It tells Git to create new files group-writable and new directories group-writable and setgid, so the repository keeps the arrangement without anybody running `chmod` again.

Then the accounts. `id baker` shows `baker` is in the group `yardteam`; `id visitor` shows an account that is not. Nothing in Git decides what those two can do — the directory's mode does.

## The refusal that comes first

Before any of that matters, a second account meets a different obstacle.

```console runnable
$ sudo -H -u baker git clone /srv/git/sharing/yard.git /home/baker/day
Cloning into '/home/baker/day'...
fatal: detected dubious ownership in repository at '/srv/git/sharing/yard.git'
To add an exception for this directory, call:

	git config --global --add safe.directory /srv/git/sharing/yard.git

$ sudo -H -u baker git config set --global --append safe.directory /srv/git/sharing/yard.git

$ sudo -H -u baker git clone /srv/git/sharing/yard.git /home/baker/day
Cloning into '/home/baker/day'...
done.
```

`git clone` as `baker` fails with `fatal: detected dubious ownership in repository at …` and exits 128. This is not a permission error: the directory is world-readable and `baker` could copy it with `cp`. It is Git refusing to run in a repository owned by somebody else, because a repository's config can name programs to run, and running a stranger's config is how a shared machine gets taken over.

The fix is to say that this path is trusted, which is what the message tells you to do. `git config set --global --append safe.directory /srv/git/sharing/yard.git` records the exception in that account's own config, and `--append` keeps any exceptions already there. The next clone works.

This is the first thing anybody hits when they share a repository between accounts on one machine, and it has to be done once per account per repository path. Git also accepts a value of `*` to switch the check off entirely, which is a reasonable thing to do inside a disposable container and a poor thing to do on a shared host. Where that setting lives, and which config file wins, is [[configuration-and-credentials]].

## Two members of the group

```console runnable
$ sudo -H -u baker sh -c 'cd /home/baker/day && printf "Prover: 2 hours\n" >> oven.md && git commit -q -a -m "Add the prover time" && git push origin main'
To /srv/git/sharing/yard.git
   e709e20..9f509e9  main -> main

$ git -C yard.git log --oneline -1 main
9f509e9 Add the prover time

$ stat -c '%a %U:%G %n' yard.git/refs/heads/main
664 baker:yardteam yard.git/refs/heads/main
```

`baker` commits in their own clone and pushes, and the push is accepted: the server's `main` moves, and `git log` in the bare repository reports the new commit without a working tree being involved anywhere.

`stat` on the ref file afterwards is the whole lesson in one line: `664 baker:yardteam`. The file was created by `baker`, so `baker` owns it, but its group is `yardteam` because of the setgid bit, and it is group-writable because of `core.sharedRepository`. The next member of the group can therefore overwrite it.

```console runnable
$ sudo -H -u cook git config set --global --append safe.directory /srv/git/sharing/yard.git

$ sudo -H -u cook git clone -q /srv/git/sharing/yard.git /home/cook/day

$ sudo -H -u cook sh -c 'cd /home/cook/day && printf "Rye needs a longer prove.\n" > notes.md && git add notes.md && git commit -q -m "Add the rye note" && git push origin main'
To /srv/git/sharing/yard.git
   9f509e9..112c233  main -> main

$ git -C yard.git log --oneline -2 main
112c233 Add the rye note
9f509e9 Add the prover time
```

`cook` goes through the same two steps — the exception, then the clone — and pushes a commit of their own on top of baker's. Nothing special was needed for the second account: being in `yardteam` is the whole permission model.

## An account outside the group

```console runnable
$ sudo -H -u visitor git config set --global --append safe.directory /srv/git/sharing/yard.git

$ sudo -H -u visitor git clone -q /srv/git/sharing/yard.git /home/visitor/day

$ sudo -H -u visitor sh -c 'cd /home/visitor/day && printf "Visitor was here.\n" > visit.md && git add visit.md && git commit -q -m "Add a visitor note" && git push origin main'
error: remote unpack failed: unable to create temporary object directory
To /srv/git/sharing/yard.git
 ! [remote rejected] main -> main (unpacker error)
error: failed to push some refs to '/srv/git/sharing/yard.git'

$ ls -ld yard.git/objects
drwxrwsr-x 26 root yardteam 4096 Oct 20 04:32 yard.git/objects
```

`visitor` can clone. The repository's mode ends in `r-x` for others, so reading is allowed, and that is a deliberate choice rather than an accident: drop the `r-x` and the repository becomes private to the group.

The push fails. The message is indirect — `error: remote unpack failed: unable to create temporary object directory`, then `! [remote rejected] main -> main (unpacker error)` — because the server side of a push tries to create a temporary directory under `objects/` before it unpacks anything, and `visitor` has no write permission there. `ls -ld yard.git/objects` shows why: group `yardteam`, group-writable, and `visitor` is in no such group.

Read the error as a Unix refusal wearing Git's clothes. Nothing is wrong with the push; the account simply may not write to the directory.

## A repository that was not shared

The second server in the lab, `/srv/git/tight-server/yard.git`, was created with a plain `git init --bare`.

```console runnable
$ ls -ld yard.git yard.git/objects yard.git/refs/heads
drwxr-sr-x  6 root yardteam 4096 Oct 20 04:32 yard.git
drwxr-sr-x 20 root yardteam 4096 Oct 20 04:32 yard.git/objects
drwxr-sr-x  2 root yardteam 4096 Oct 20 04:32 yard.git/refs/heads

$ git -C yard.git config get core.sharedRepository

$ sudo -H -u baker git config set --global --append safe.directory /srv/git/tight-server/yard.git

$ sudo -H -u baker git clone -q /srv/git/tight-server/yard.git /home/baker/tight

$ sudo -H -u baker sh -c 'cd /home/baker/tight && printf "Prover: 2 hours\n" >> oven.md && git commit -q -a -m "Add the prover time" && git push origin main'
error: remote unpack failed: unable to create temporary object directory
To /srv/git/tight-server/yard.git
 ! [remote rejected] main -> main (unpacker error)
error: failed to push some refs to '/srv/git/tight-server/yard.git'
```

The modes are `drwxr-sr-x`: owner writes, group reads, nobody else writes. `git config get core.sharedRepository` prints nothing and exits 1, because the setting was never written. `baker` can clone it and can commit locally, and the push fails exactly as the visitor's did on the other server — same message, different reason: this time the group is right and the mode is wrong.

```console runnable
$ sudo git -C yard.git config set core.sharedRepository group

$ sudo chgrp -R yardteam yard.git

$ sudo find yard.git -type d -exec chmod 2775 {} +

$ sudo chmod -R g+w yard.git/refs yard.git/HEAD

$ ls -ld yard.git yard.git/objects yard.git/refs/heads
drwxrwsr-x  6 root yardteam 4096 Oct 20 04:32 yard.git
drwxrwsr-x 20 root yardteam 4096 Oct 20 04:32 yard.git/objects
drwxrwsr-x  2 root yardteam 4096 Oct 20 04:32 yard.git/refs/heads

$ sudo -H -u baker sh -c 'cd /home/baker/tight && git push origin main'
To /srv/git/tight-server/yard.git
   e709e20..41db486  main -> main

$ git -C yard.git log --oneline -1 main
41db486 Add the prover time
```

Three commands repair it, and each does one job.

`git config set core.sharedRepository group` tells Git to keep future files group-writable. It does nothing to the files that already exist, which is why it is never enough on its own. Note that the value spelled out as `group` and the `1` written by `--shared=group` mean the same thing.

`chgrp -R yardteam yard.git` gives every existing file and directory to the group. `find yard.git -type d -exec chmod 2775 {} +` makes every existing directory group-writable and setgid, and `chmod -R g+w` on the refs adds write permission to the ref files themselves. Each of these needs `sudo`, because the repository belongs to `root`.

With that done, the same push from the same clone succeeds. The order matters when you set a server up for the first time: create the directory, then give it the group and the setgid bit, then let Git create the rest inside it.

## Copies: bare and mirror

Both of these make a copy with no working tree, and people reach for them interchangeably. They are not the same.

```console runnable
$ git clone --bare /srv/git/sharing/yard.git yard-bare.git
Cloning into bare repository 'yard-bare.git'...
done.

$ git clone --mirror /srv/git/sharing/yard.git yard-mirror.git
Cloning into bare repository 'yard-mirror.git'...
done.

$ git -C yard-bare.git for-each-ref --format='%(refname)'
refs/heads/main
refs/heads/specials
refs/tags/v1

$ git -C yard-mirror.git for-each-ref --format='%(refname)'
refs/heads/main
refs/heads/specials
refs/review/1
refs/tags/v1
```

`git clone --bare` copied the two branches and the tag. `git clone --mirror` copied those **and** `refs/review/1`. A bare clone takes what a normal clone would take, minus the working tree; a mirror takes everything under `refs/`.

```console runnable
$ git -C yard-bare.git config list --local
core.repositoryformatversion=0
core.filemode=true
core.bare=true
remote.origin.url=/srv/git/sharing/yard.git

$ git -C yard-mirror.git config list --local
core.repositoryformatversion=0
core.filemode=true
core.bare=true
remote.origin.url=/srv/git/sharing/yard.git
remote.origin.tagopt=--no-tags
remote.origin.fetch=+refs/*:refs/*
remote.origin.mirror=true
```

The configs say why. The bare clone has `core.bare=true` and a remote URL, and **no fetch refspec at all**. The mirror has `remote.origin.fetch=+refs/*:refs/*`, the refspec that maps every ref to the same name locally, plus `remote.origin.mirror=true`, which makes a push from it mirror the whole ref list back.

```console runnable
$ sudo -H -u baker sh -c 'cd /home/baker/day && git pull -q --ff-only && printf "Cooling rack by the door.\n" > cooling.md && git add cooling.md && git commit -q -m "Note the cooling rack" && git push -q origin main'

$ git -C /srv/git/sharing/yard.git log --oneline -1 main
07b688d Note the cooling rack

$ git -C yard-bare.git fetch
From /srv/git/sharing/yard
 * branch            HEAD       -> FETCH_HEAD

$ git -C yard-bare.git log --oneline -1 main
112c233 Add the rye note

$ git -C yard-mirror.git fetch
From /srv/git/sharing/yard
   112c233..07b688d  main       -> main

$ git -C yard-mirror.git log --oneline -1 main
07b688d Note the cooling rack
```

The difference shows the moment the server moves on. After `baker` pushes another commit, a `git fetch` in the bare clone reports only `* branch HEAD -> FETCH_HEAD` and leaves `main` where it was: with no fetch refspec, there is nothing to update. The same `git fetch` in the mirror reports `112c233..07b688d main -> main` and the branch follows.

So: `--bare` for a snapshot, a starting point for a new server, or something you will push into. `--mirror` for a copy that is meant to keep tracking the original — a backup, a migration, a replica. The backup side of that choice, and the formats that survive a disk going away, is [[bundles-and-backups]].

## Where this leaves the two servers

```console runnable
$ git -C /srv/git/sharing/yard.git for-each-ref --format='%(refname)'
refs/heads/main
refs/heads/specials
refs/review/1
refs/tags/v1

$ ls -ld /srv/git/sharing/yard.git /srv/git/tight-server/yard.git
drwxrwsr-x 6 root yardteam 4096 Oct 20 04:32 /srv/git/sharing/yard.git
drwxrwsr-x 6 root yardteam 4096 Oct 20 04:32 /srv/git/tight-server/yard.git
```

Both servers now carry the same arrangement: owned by `root`, group `yardteam`, group-writable, setgid. Anybody in the group can push; anybody on the machine can read; Git keeps the arrangement for files it creates from here on.

What this setup does not have is any notion of **who** is pushing beyond the Unix account, no way to let somebody in without giving them a login on the machine, and no transport but the filesystem. Each of those is a lesson of its own in this module. What it does have is the thing every one of them keeps: a bare repository in a directory, with a group that owns it. Keeping that directory healthy as it grows — repacking, pruning, checking integrity — is [[maintenance-and-integrity]].

```quiz
id: bare-what-is-bare
question: "What makes a repository bare?"
options:
  - text: "It has no working tree: the contents of what would be .git are the repository itself, and core.bare is true"
    correct: true
  - "It has no history, only refs"
  - "It can only be pushed to, never cloned"
  - "It stores objects in packs rather than loose files"
explain: "A bare repository is the .git directory on its own. Nothing is checked out, so commands that need a working tree refuse."
```

```quiz
id: bare-setgid
question: "Why does a shared repository's directory carry the setgid bit?"
options:
  - text: "So that files and directories created inside it inherit the owning group instead of the creator's own group"
    correct: true
  - "So that anybody who writes to it becomes a member of the group"
  - "So that Git runs its hooks as the group owner"
  - "So that the directory cannot be deleted by non-members"
explain: "Without it, the next object directory a pusher creates belongs to their own group, and the rest of the team cannot write to it."
```

```quiz
id: bare-dubious
question: "git clone of a repository owned by another account fails with detected dubious ownership. What is going on?"
options:
  - text: "Git refuses to run in a repository owned by somebody else, because its config can name programs to run"
    correct: true
  - "The file permissions do not allow reading"
  - "The repository is corrupt and fails its integrity check"
  - "The repository is locked by the other account's running Git process"
explain: "It is a safety check, not a permission error. The fix is an entry in safe.directory for that path, in the config of the account that needs it."
```

```quiz
id: bare-mirror
question: "You need a copy of a server that you will keep up to date with git fetch, including every ref. Which clone?"
options:
  - text: "git clone --mirror, which sets remote.origin.fetch to +refs/*:refs/*"
    correct: true
  - "git clone --bare, which copies the branches and the tags"
  - "git clone --no-checkout, which copies everything but checks nothing out"
  - "git clone --depth 1, since a copy does not need history"
explain: "A bare clone has no fetch refspec at all, so a later fetch only writes FETCH_HEAD. A mirror maps every ref and follows the original."
```

```task
id: bare-create-the-shared-repository
title: Create a repository the group can write to
goal: |
  In `/srv/git/new-server` there is no repository yet. The directory belongs to the group `yardteam`, whose members are `baker` and `cook`; `visitor` is not a member.

  Create a bare repository there called `yard.git`, with `main` as its initial branch, arranged so that every member of `yardteam` can push into it and `visitor` cannot. The server directory belongs to root, so creating anything in it takes `sudo`.
hints:
  - 'git init takes --bare, --shared=group and -b main in one command.'
  - 'Git does not set the group: chgrp -R is a separate step, and so is the setgid bit on the directories.'
  - 'find with -type d and chmod 2775 covers every directory in one go.'
setup: |
  BARE_DIR=/home/learner/lab/hosting-and-transports/new-server
  BARE_SHAPE=empty
  @include shared/bare-start.sh
checks:
  - name: A bare repository owned by the group
    run: cd /srv/git/new-server && git -C yard.git rev-parse --is-bare-repository && stat -c '%a %U:%G' yard.git yard.git/objects yard.git/refs/heads
    expect: |
      true
      2775 root:yardteam
      2775 root:yardteam
      2775 root:yardteam
  - name: The group may write and the outsider may not
    run: cd /srv/git/new-server && sudo -u baker test -w yard.git/objects && sudo -u cook test -w yard.git/refs/heads && echo "members can write" && (sudo -u visitor test -w yard.git/objects || echo "visitor cannot")
    expect: |
      members can write
      visitor cannot
solution: |
  sudo git init -q --bare --shared=group -b main /srv/git/new-server/yard.git
  sudo chgrp -R yardteam /srv/git/new-server/yard.git
  sudo find /srv/git/new-server/yard.git -type d -exec chmod 2775 {} +
  ls -ld /srv/git/new-server/yard.git /srv/git/new-server/yard.git/objects
```

```task
id: bare-open-the-locked-repository
title: Open a repository that was created without sharing
goal: |
  `/srv/git/locked-server/yard.git` was created with a plain `git init --bare`, and `baker` cannot push into it even though they are in `yardteam`.

  Repair it so that members of the group can write, both now and for the files Git creates later. Do not change who owns it, and do not re-create the repository: the history in it must survive.
hints:
  - 'One setting tells Git what to do with files it creates from now on; it does nothing to files that already exist.'
  - 'The existing directories need the group, the group write bit and the setgid bit.'
  - 'The ref files under refs/ need the group write bit too.'
setup: |
  BARE_DIR=/home/learner/lab/hosting-and-transports/locked-server
  BARE_SHAPE=tight
  @include shared/bare-start.sh
checks:
  - name: The repository is group-writable and keeps its history
    run: cd /srv/git/locked-server && git -C yard.git log --format=%s -1 main && stat -c '%a %U:%G' yard.git yard.git/objects
    expect: |
      Note the gate hour
      2775 root:yardteam
      2775 root:yardteam
  - name: Git will keep it that way, and baker can write now
    run: cd /srv/git/locked-server && git -C yard.git config get core.sharedRepository && sudo -u baker test -w yard.git/objects && sudo -u baker test -w yard.git/refs/heads && echo "baker can write"
    expect: |
      group
      baker can write
solution: |
  sudo git -C /srv/git/locked-server/yard.git config set core.sharedRepository group
  sudo chgrp -R yardteam /srv/git/locked-server/yard.git
  sudo find /srv/git/locked-server/yard.git -type d -exec chmod 2775 {} +
  sudo chmod -R g+w /srv/git/locked-server/yard.git/refs
  ls -ld /srv/git/locked-server/yard.git/objects
```

```task
id: bare-let-the-account-in
title: Let one account into a repository it does not own
goal: |
  `/srv/git/let-in/yard.git` belongs to `root`, and `baker` cannot clone it: Git refuses to work in a repository owned by somebody else.

  Let `baker` clone it, without changing the repository's ownership or its permissions, and without turning the check off for every path. `visitor` must still be refused the same way.
hints:
  - 'The refusal names the setting and the exact command that fixes it.'
  - 'The exception belongs in the config of the account that needs it, not in the repository.'
  - 'sudo -H -u baker git config … writes it in baker''s own global config.'
setup: |
  BARE_DIR=/home/learner/lab/hosting-and-transports/let-in
  BARE_SHAPE=served
  @include shared/bare-start.sh
checks:
  - name: baker can clone it now
    run: sudo -H -u baker sh -c 'rm -rf /home/baker/let-in && git clone -q /srv/git/let-in/yard.git /home/baker/let-in && git -C /home/baker/let-in log --format=%s -1'
    expect: |
      Note the gate hour
  - name: the exception is baker's alone, and names the path
    run: sudo -H -u baker git config get --global --all --fixed-value --value /srv/git/let-in/yard.git safe.directory && sudo -H -u visitor sh -c 'rm -rf /home/visitor/let-in && git clone /srv/git/let-in/yard.git /home/visitor/let-in 2>&1 | sed -n 2p'
    expect: |
      /srv/git/let-in/yard.git
      fatal: detected dubious ownership in repository at '/srv/git/let-in/yard.git'
solution: |
  sudo -H -u baker git config set --global --append safe.directory /srv/git/let-in/yard.git
  sudo -H -u baker git clone -q /srv/git/let-in/yard.git /home/baker/let-in
  sudo -H -u baker git -C /home/baker/let-in log --oneline -1
```

```task
id: bare-mirror-for-the-backup
title: Make a copy that keeps tracking the server
goal: |
  In `~/lab/hosting-and-transports/backup` make a copy of `/srv/git/backup/yard.git` called `yard-mirror.git`, for use as a backup that a later `git fetch` can bring up to date.

  It must hold every ref the server has, the proposal under `refs/review/` included, not just the branches and tags.
hints:
  - 'One of the two copying options sets a fetch refspec of +refs/*:refs/*.'
  - 'The other one copies the branches and tags and leaves no refspec behind at all.'
  - 'git -C <copy> config list --local shows which you ended up with.'
setup: |
  BARE_DIR=/home/learner/lab/hosting-and-transports/backup
  BARE_SHAPE=served
  @include shared/bare-start.sh
checks:
  - name: Every ref came across
    run: cd /home/learner/lab/hosting-and-transports/backup && git -C yard-mirror.git for-each-ref --format='%(refname)'
    expect: |
      refs/heads/main
      refs/heads/specials
      refs/review/1
      refs/tags/v1
  - name: It is set up to follow the original
    run: cd /home/learner/lab/hosting-and-transports/backup && git -C yard-mirror.git config get remote.origin.mirror && git -C yard-mirror.git config get remote.origin.fetch && git -C yard-mirror.git rev-parse --is-bare-repository
    expect: |
      true
      +refs/*:refs/*
      true
solution: |
  cd /home/learner/lab/hosting-and-transports/backup
  git clone --mirror /srv/git/backup/yard.git yard-mirror.git
  git -C yard-mirror.git for-each-ref --format='%(refname)'
  git -C yard-mirror.git config list --local
```
