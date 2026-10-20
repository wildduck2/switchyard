---
id: transport-errors-and-security
title: "Transport errors and security"
summary: "Every transfer in this module has worked. This lesson breaks them on purpose: a push refused for being behind, a ref the server will not advertise, a filter the server will not honour, an address nothing answers on, and two transfers cut off in the middle. Each failure is read from the machine-readable report rather than the prose, and the lesson ends by repairing the configuration and proving with `git fsck` that nothing was left half-written."
minutes: 115
objectives:
  - "Read `git push --porcelain` and name the four status characters it uses"
  - "Use `git fetch --verbose` to see the up-to-date refs an ordinary fetch hides"
  - "Hide a ref with `uploadpack.hideRefs` and show what hiding does and does not protect"
  - "Recognise the refusal for an unadvertised object and the setting that lifts it"
  - "Tell an invalid filter-spec from a filter the server declined"
  - "Diagnose a remote that cannot be reached and a broken `GIT_SSH_COMMAND`"
  - "Interrupt a transfer twice over and show that the destination keeps nothing"
  - "Repair the configuration and verify both repositories with `git fsck`"
sources:
  - title: "git-push(1), --porcelain"
    url: https://git-scm.com/docs/git-push#Documentation/git-push.txt---porcelain
  - title: "git-config(1), uploadpack.hideRefs"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-uploadpackhideRefs
  - title: "gitnamespaces(7), SECURITY"
    url: https://git-scm.com/docs/gitnamespaces#_security
  - title: "git(1), GIT_SSH_COMMAND and GIT_SSH_VARIANT"
    url: https://git-scm.com/docs/git#Documentation/git.txt-codeGITSSHCOMMANDcode
resources:
  - title: "git-config(1), uploadpack.allowTipSHA1InWant"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-uploadpackallowTipSHA1InWant
    kind: reference
    note: "The three settings that let a client ask for an object by name."
  - title: "git-fsck(1)"
    url: https://git-scm.com/docs/git-fsck
    kind: reference
    note: "What a clean repository prints, and what it does not."
---

## The lab

```console runnable
$ ls
bin
srv.git
work

$ git -C srv.git for-each-ref --format="%(refname)  %(objectname:short)"
refs/heads/internal  dbf8da9
refs/heads/main  b7fc59c
refs/tags/v1  9e4147d

$ git -C work log --oneline -1
f2283c8 yard: entry 5

$ git -C work log --oneline -1 behind
d903c96 yard: entry 3

$ git -C work remote -v
origin	/home/learner/lab/protocols-and-negotiation/errors/srv.git (fetch)
origin	/home/learner/lab/protocols-and-negotiation/errors/srv.git (push)
upstream	ssh://127.0.0.1:2244/srv.git (fetch)
upstream	ssh://127.0.0.1:2244/srv.git (push)
```

Three pieces. A bare `srv.git` with two branches and an annotated tag; a clone `work` with one commit of its own and a branch `behind` deliberately parked a commit back; and `bin`, holding two stand-ins for `git upload-pack` that we will come to.

Note the second remote. `upstream` points at an SSH address on port 2244, and nothing in this machine listens there — that is the broken remote this lesson diagnoses and repairs at the end.

## The push report a script can read

```console runnable
$ git clone -q --bare srv.git p1.git

$ git -C work push --porcelain ../p1.git main
To ../p1.git
 	refs/heads/main:refs/heads/main	b7fc59c..f2283c8
Done

$ git -C work push --porcelain ../p1.git main; print "status $?"
To ../p1.git
=	refs/heads/main:refs/heads/main	[up to date]
Done
status 0

$ git -C work push --porcelain ../p1.git behind:main; print "status $?"
error: failed to push some refs to '../p1.git'
hint: Updates were rejected because the tip of your current branch is behind
hint: its remote counterpart. If you want to integrate the remote changes,
hint: use 'git pull' before pushing again.
hint: See the 'Note about fast-forwards' in 'git push --help' for details.
To ../p1.git
!	refs/heads/behind:refs/heads/main	[rejected] (non-fast-forward)
Done
status 1

$ git -C work push --porcelain --delete ../p1.git internal; print "status $?"
To ../p1.git
-	:refs/heads/internal	[deleted]
Done
status 0

$ git -C p1.git for-each-ref --format="%(refname)" refs/heads
refs/heads/main
```

`git push` writes for a person. `git push --porcelain` writes for a program: one line per ref, three tab-separated fields, and a first field that is a single character saying what happened. The four you will meet are here — a space for an update that went through, `=` for a ref already at that value, `!` for a refusal, and `-` for a deletion — and the block ends with `Done`.

Read the refused push carefully. The human-readable hints still go to standard error, the porcelain line still arrives, and the status is 1. That combination is the point: a script that only looks at the exit status knows *something* failed, and a script that parses the porcelain lines knows *which ref* failed and why. The server copy ends with one branch, `main`, still at the commit the first push put there — the refusal changed nothing, and the deletion that followed it did.

## What verbose adds

```console runnable
$ git -C work fetch -v origin; print "status $?"
From /home/learner/lab/protocols-and-negotiation/errors/srv
 = [up to date]      main       -> origin/main
 = [up to date]      internal   -> origin/internal
status 0

$ git -C work fetch -v origin main
From /home/learner/lab/protocols-and-negotiation/errors/srv
 * branch            main       -> FETCH_HEAD
 = [up to date]      main       -> origin/main

$ git -C work fetch -v ../srv.git refs/heads/nope; print "status $?"
fatal: couldn't find remote ref refs/heads/nope
status 128
```

An ordinary fetch prints only what changed, which is usually what you want and occasionally what hides the problem. `--verbose` adds a line per ref it considered, so the up-to-date ones become visible — useful when you are asking *why did my branch not move* and the answer is that the remote-tracking ref was already there.

The last command is the shape of most transport trouble: a ref that is not on the server at all. The message names the ref it could not find and the status is 128, and no amount of verbosity changes either.

## Hiding a ref

```console runnable
$ git clone -q --bare srv.git h.git

$ git -C h.git config set uploadpack.hideRefs refs/heads/internal

$ git ls-remote h.git
b7fc59c37f6d209a50d4435290d2b8b374628c19	HEAD
b7fc59c37f6d209a50d4435290d2b8b374628c19	refs/heads/main
9e4147da2dfdb26fc7dbbb522c8993c24ff2f6f3	refs/tags/v1
b7fc59c37f6d209a50d4435290d2b8b374628c19	refs/tags/v1^{}

$ git -C work fetch -v ../h.git refs/heads/internal; print "status $?"
fatal: couldn't find remote ref refs/heads/internal
status 128

$ git -C srv.git rev-parse refs/heads/internal
dbf8da9d15a7f1c0c8876b0dc92b45b31ab570d8

$ git init -q -b main ask

$ git -c protocol.version=0 -C ask fetch ../h.git dbf8da9d15a7f1c0c8876b0dc92b45b31ab570d8; print "status $?"
error: Server does not allow request for unadvertised object dbf8da9d15a7f1c0c8876b0dc92b45b31ab570d8
status 1

$ git -c protocol.version=2 -C ask fetch ../h.git dbf8da9d15a7f1c0c8876b0dc92b45b31ab570d8; print "status $?"
From ../h
 * branch            dbf8da9d15a7f1c0c8876b0dc92b45b31ab570d8 -> FETCH_HEAD
status 0

$ git -C ask log --oneline -1 FETCH_HEAD
dbf8da9 yard: the rota

$ MANWIDTH=78 git help namespaces | col -bx | sed -n "/^SECURITY/,+8p"
SECURITY
       The fetch and push protocols are not designed to prevent one side from
       stealing data from the other repository that was not intended to be
       shared. If you have private data that you need to protect from a
       malicious peer, your best option is to store it in another repository.
       This applies to both clients and servers. In particular, namespaces on
       a server are not effective for read access control; you should only
       grant read access to a namespace to clients that you would trust with
       read access to the entire repository.

$ git -C h.git config set uploadpack.allowTipSHA1InWant true

$ git init -q -b main ask0

$ git -c protocol.version=0 -C ask0 fetch ../h.git dbf8da9d15a7f1c0c8876b0dc92b45b31ab570d8; print "status $?"
From ../h
 * branch            dbf8da9d15a7f1c0c8876b0dc92b45b31ab570d8 -> FETCH_HEAD
status 0
```

`uploadpack.hideRefs` takes a prefix and leaves every matching ref out of the advertisement. `git ls-remote` no longer lists `internal` — the tag and its peeled line are untouched — and a fetch of that branch by name fails the same way a fetch of a branch that never existed does, because from the client's side the two are indistinguishable.

Then the part worth knowing. Ask for the branch's *object* rather than its name and protocol v0 refuses — the message is that the server does not allow a request for an unadvertised object — while protocol v2, the default since Git 2.26, hands it over and the commit lands in `FETCH_HEAD`. Git's own documentation says why, in the SECURITY section printed above: the fetch and push protocols are not built to stop one side taking data the other did not mean to share, and the advice is to keep private data in another repository. `uploadpack.hideRefs` tidies an advertisement; it is not an access control.

The last pair shows the knob that opens the v0 door too. `uploadpack.allowTipSHA1InWant` tells upload-pack to accept a want for the tip of a hidden ref, and after it is set the v0 fetch succeeds as well. Set it when a workflow genuinely needs to fetch by object name, and leave it alone otherwise. [[hosting-and-transports]] is where this server lives; this is the lesson that says what it will and will not keep to itself.

## A filter that is wrong, and a filter that is declined

```console runnable
$ git -C work fetch --filter=blob:nope ../srv.git main; print "status $?"
fatal: invalid filter-spec 'blob:nope'
status 128

$ git -C srv.git config set uploadpack.allowFilter false

$ git init -q -b main cl

$ git -C cl -c uploadpack.allowFilter=true fetch --filter=blob:none ../srv.git main; print "status $?"
warning: filtering not recognized by server, ignoring
From ../srv
 * branch            main       -> FETCH_HEAD
status 0

$ git -C cl count-objects -v | sed -n "3p"
in-pack: 12

$ git -C srv.git config set uploadpack.allowFilter true

$ git init -q -b main cl2

$ git -C cl2 fetch -q --filter=blob:none ../srv.git main; print "status $?"
status 0

$ git -C cl2 count-objects -v | sed -n "3p"
in-pack: 8
```

Two failures that look alike and are not. A filter-spec Git cannot parse is fatal and local: nothing is sent, the message names the spec, and the status is 128. A filter the *server* will not honour is a warning: the fetch goes ahead unfiltered, the status is 0, and twelve objects arrive where eight were expected.

The middle command is the mistake that follows from that. `uploadpack.allowFilter` is read by the server, so setting it on the client — here with `-c` on the fetching repository — changes nothing at all. Check the object count, not the command line; the same advice as in [[sparse-and-partial]], arrived at from the error messages instead.

## An address nothing answers on

```console runnable
$ git -C work remote get-url upstream
ssh://127.0.0.1:2244/srv.git

$ ss -ltn "sport = :2244" | tail -n +2 | wc -l
0

$ git -C work fetch -v upstream main; print "status $?"
ssh: connect to host 127.0.0.1 port 2244: Connection refused
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
status 128

$ GIT_SSH_COMMAND=/bin/false git -C work fetch -v upstream main; print "status $?"
fatal: ssh variant 'simple' does not support setting port
status 128

$ GIT_SSH_VARIANT=ssh GIT_SSH_COMMAND=/bin/false git -C work fetch -v upstream main; print "status $?"
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
status 128
```

`upstream` resolves, connects and fails: `ssh` reports the refused connection with the host and port it tried, and Git adds its own two-part complaint about access rights and the repository existing. That second message is generic by necessity — Git cannot tell a wrong path from a wrong key from a closed port — so the line above it is the one that carries the diagnosis.

Which is why the next two commands matter. Replacing `ssh` with a command that simply fails removes that line, and Git's complaint is identical for a refused connection, a rejected key and a program that does nothing. The first attempt does not even get that far: Git guesses how to drive the command from its name, decides `/bin/false` is of the simple variety that takes no port argument, and refuses to build a command line. `GIT_SSH_VARIANT=ssh` overrides the guess and the attempt proceeds to the same dead end. When a fetch over SSH fails, run the SSH command by hand before suspecting Git.

## Two transfers cut off

```console runnable
$ cat bin/drop-upload-pack
#!/bin/sh
git upload-pack --advertise-refs "$@"

$ git clone --upload-pack="$PWD/bin/drop-upload-pack" "file://$PWD/srv.git" drop1; print "status $?"
Cloning into 'drop1'...
fatal: expected flush after ref listing
status 128

$ cat bin/cut-upload-pack
#!/bin/sh
exec python3 "$(dirname "$0")/cut.py" "$@"

$ git clone --upload-pack="$PWD/bin/cut-upload-pack" "file://$PWD/srv.git" cut1; print "status $?"
Cloning into 'cut1'...
fetch-pack: unexpected disconnect while reading sideband packet
fatal: early EOF
fatal: fetch-pack: invalid index-pack output
status 128

$ ls -A | grep -c "^cut1$"; print "status $?"
0
status 1

$ git init -q -b main cut2

$ git -C cut2 fetch --verbose --upload-pack="$PWD/bin/cut-upload-pack" ../srv.git main; print "status $?"
fetch-pack: unexpected disconnect while reading sideband packet
fatal: protocol error: bad pack header
status 128

$ ls -A cut2/.git/objects/pack | wc -l
0

$ git -C cut2 count-objects -v | head -1
count: 0

$ git -C cut2 fsck; print "status $?"
notice: No default references
status 0
```

Both wrappers stand in for `git upload-pack` with `--upload-pack`, and both stop early on purpose. The first answers the advertisement and exits; the client has read the refs, expects the flush packet that ends the listing, gets end-of-file instead, and says so.

The second goes further. It forwards the server's answer until the pack has started and then drops the connection with the pack a few hundred bytes in. That produces the trio you will see in the wild: an unexpected disconnect while reading a side-band packet, an early end-of-file, and `index-pack` finishing with nothing usable. A fetch through the same wrapper reports the same disconnect but a different second line, because that attempt lost the connection while reading the pack header rather than the pack body.

Now the part that is easy to take on trust and worth seeing. The failed clone left no directory. The failed fetch left a repository with no objects, nothing in the pack directory, and a clean `git fsck` — the notice is only Git saying the repository has no refs yet. A transfer that dies mid-pack is written to a temporary file and indexed before anything is moved into place, so an interrupted transfer costs you the transfer and nothing else. [[maintenance-and-integrity]] is where `fsck` earns its keep; here it is the proof that there is nothing to clean up.

## Putting it back

```console runnable
$ git -C h.git config unset uploadpack.hideRefs; print "status $?"
status 0

$ git -C h.git config unset uploadpack.allowTipSHA1InWant; print "status $?"
status 0

$ git -C h.git config list --local | grep uploadpack; print "status $?"
status 1

$ git ls-remote h.git | grep -c refs/heads
2

$ git -C work remote set-url upstream "$PWD/srv.git"

$ git -C work fetch -v upstream; print "status $?"
From /home/learner/lab/protocols-and-negotiation/errors/srv
 * [new branch]      internal   -> upstream/internal
 * [new branch]      main       -> upstream/main
status 0

$ git -C work fsck; print "status $?"
status 0

$ git -C srv.git fsck --connectivity-only; print "status $?"
status 0
```

Four repairs, in the order the lesson broke things. The two `uploadpack` settings come off `h.git` — `config unset` says nothing when it succeeds, and listing the local configuration for them afterwards prints nothing and exits 1, which is how you prove a setting is gone rather than merely overridden. The advertisement carries both branches again.

Then the remote: `git remote set-url` points `upstream` at the repository it should have named all along, and the fetch that failed twice brings in two branches. Both repositories answer `git fsck` with silence and a zero status, the bare one checked with `--connectivity-only` because that is the cheap question — are the objects I have joined up — rather than the expensive one.

That silence is the end of the module. You have driven every transport Git has, read the packets both ways, watched negotiation narrow a transfer, filtered one, cut one in half, and broken and repaired the configuration around them. What is left is the one thing a transport cannot do for you: a copy that lives somewhere else, which is where [[bundles-and-backups]] begins.

## Practice

```task
id: te-read-the-porcelain
title: Read a push report a script could parse
goal: |
  `~/lab/protocols-and-negotiation/report` holds the bare `srv.git`, the clone `work` with a commit of its own, and `work`'s branch `behind`, which sits one commit back from the server's `main`.

  Make a private copy of the server to push into, then push three times with `--porcelain`: the clone's `main`, then `behind` onto the server's `main`, then a deletion of `internal`. Write four files in the lab directory, with every tab turned into a single space:

  - `rejected.txt`: the porcelain line for the refused push;
  - `status.txt`: the exit status of that refused push;
  - `deleted.txt`: the porcelain line for the deletion;
  - `left.txt`: the full names of the branches left on the copy afterwards.
hints:
  - '`git clone --bare srv.git copy.git` gives you a server of your own to push into.'
  - 'The porcelain lines are the ones that start with a status character; `grep "refs/" out.txt` picks them out of the report.'
  - '`tr "\t" " "` turns the tab-separated fields into a line you can compare, and `for-each-ref --format="%(refname)" refs/heads` lists what the copy ended up with.'
checks:
  - name: The refusal names the ref and the reason
    run: "cd /home/learner/lab/protocols-and-negotiation/report && cat rejected.txt"
    expect: "! refs/heads/behind:refs/heads/main [rejected] (non-fast-forward)"
  - name: And the status is one
    run: "cd /home/learner/lab/protocols-and-negotiation/report && cat status.txt"
    expect: "1"
  - name: A deletion reports the ref it removed
    run: "cd /home/learner/lab/protocols-and-negotiation/report && cat deleted.txt"
    expect: "- :refs/heads/internal [deleted]"
  - name: One branch is left standing
    run: "cd /home/learner/lab/protocols-and-negotiation/report && cat left.txt"
    expect: "refs/heads/main"
setup: |
  ERR_DIR=/home/learner/lab/protocols-and-negotiation/report
  @include shared/err-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/report
  rm -rf copy.git
  git clone -q --bare srv.git copy.git
  git -C work push --porcelain ../copy.git main > first.txt 2>&1
  git -C work push --porcelain ../copy.git behind:main > rej.txt 2>&1
  st=$?
  printf '%s\n' "$st" > status.txt
  git -C work push --porcelain --delete ../copy.git internal > del.txt 2>&1
  grep "refs/" rej.txt | tr "\t" " " > rejected.txt
  grep "refs/" del.txt | tr "\t" " " > deleted.txt
  git -C copy.git for-each-ref --format="%(refname)" refs/heads > left.txt
  cat rejected.txt status.txt deleted.txt left.txt
```

```task
id: te-hidden-is-not-secret
title: Hide a branch and then ask for it anyway
goal: |
  `~/lab/protocols-and-negotiation/hidden` holds the bare `srv.git` with branches `main` and `internal`, and the clone `work`.

  Make a copy of the server, tell it not to advertise `refs/heads/internal`, and then try three ways to get that branch out of it: by name, by object name over protocol v0, and by object name over protocol v2. Each fetch needs a repository that does not already have the objects. Write four files in the lab directory:

  - `heads.txt`: how many `refs/heads` lines the copy advertises once the branch is hidden;
  - `byname.txt`: the message from fetching `refs/heads/internal` by name;
  - `v0.txt`: the message from asking for its object name with `protocol.version=0`;
  - `v2.txt`: the subject of the commit that the same request over `protocol.version=2` brought back.
hints:
  - '`git -C copy.git config set uploadpack.hideRefs refs/heads/internal` hides the branch from the advertisement.'
  - '`git rev-parse refs/heads/internal` in the original server gives you the object name to ask for.'
  - 'A clone already holds the objects, so a fetch from it proves nothing; `git init` a fresh repository for each attempt and read the subject out of `FETCH_HEAD`.'
checks:
  - name: One branch is advertised
    run: "cd /home/learner/lab/protocols-and-negotiation/hidden && cat heads.txt"
    expect: "1"
  - name: By name it cannot be found
    run: "cd /home/learner/lab/protocols-and-negotiation/hidden && cat byname.txt"
    expect: "fatal: couldn't find remote ref refs/heads/internal"
  - name: Protocol v0 refuses the object
    run: "cd /home/learner/lab/protocols-and-negotiation/hidden && cat v0.txt"
    expect: "error: Server does not allow request for unadvertised object dbf8da9d15a7f1c0c8876b0dc92b45b31ab570d8"
  - name: Protocol v2 hands it over
    run: "cd /home/learner/lab/protocols-and-negotiation/hidden && cat v2.txt"
    expect: "yard: the rota"
setup: |
  ERR_DIR=/home/learner/lab/protocols-and-negotiation/hidden
  @include shared/err-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/hidden
  rm -rf copy.git byname v0 v2
  git clone -q --bare srv.git copy.git
  git -C copy.git config set uploadpack.hideRefs refs/heads/internal
  git ls-remote copy.git | grep -c refs/heads > heads.txt
  git init -q -b main byname
  git -C byname fetch ../copy.git refs/heads/internal > out.txt 2>&1
  grep "fatal:" out.txt > byname.txt
  INT=$(git -C srv.git rev-parse refs/heads/internal)
  git init -q -b main v0
  git -c protocol.version=0 -C v0 fetch ../copy.git "$INT" > out0.txt 2>&1
  grep "^error:" out0.txt > v0.txt
  git init -q -b main v2
  git -c protocol.version=2 -C v2 fetch -q ../copy.git "$INT"
  git -C v2 log --no-walk --format=%s FETCH_HEAD > v2.txt
  cat heads.txt byname.txt v0.txt v2.txt
```

```task
id: te-cut-the-transfer
title: Cut two transfers off and audit the wreckage
goal: |
  `~/lab/protocols-and-negotiation/cut` holds the bare `srv.git` and `bin`, with two stand-ins for `git upload-pack`: `drop-upload-pack` stops after the advertisement, and `cut-upload-pack` stops in the middle of the pack.

  Clone through each of them with `--upload-pack` and a `file://` URL, then fetch through the cutting one into a fresh repository and audit what it left. Write four files in the lab directory:

  - `drop.txt`: the fatal message from the clone that lost the server after the advertisement;
  - `cut.txt`: the last fatal message from the clone that lost it mid-pack;
  - `packs.txt`: how many files are in the fetching repository's `.git/objects/pack` afterwards;
  - `fsck.txt`: the word clean if `git fsck` in that repository exits 0, or broken if it does not.
hints:
  - '`git clone --upload-pack="$PWD/bin/drop-upload-pack" "file://$PWD/srv.git" dropped` is the shape; a filter or a wrapper needs the `file://` form, not a bare path.'
  - 'The cut clone prints three lines; `grep "^fatal:" out.txt | tail -1` is the last of them.'
  - '`ls -A cut/.git/objects/pack | wc -l` counts what is left, and an `if` around `git fsck` gives you the word.'
checks:
  - name: The advertisement ended without its flush
    run: "cd /home/learner/lab/protocols-and-negotiation/cut && cat drop.txt"
    expect: "fatal: expected flush after ref listing"
  - name: And the pack was never indexed
    run: "cd /home/learner/lab/protocols-and-negotiation/cut && cat cut.txt"
    expect: "fatal: fetch-pack: invalid index-pack output"
  - name: Nothing was left in the pack directory
    run: "cd /home/learner/lab/protocols-and-negotiation/cut && cat packs.txt"
    expect: "0"
  - name: And the repository is consistent
    run: "cd /home/learner/lab/protocols-and-negotiation/cut && cat fsck.txt"
    expect: "clean"
setup: |
  ERR_DIR=/home/learner/lab/protocols-and-negotiation/cut
  @include shared/err-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/cut
  rm -rf dropped cutshort part
  git clone --upload-pack="$PWD/bin/drop-upload-pack" "file://$PWD/srv.git" dropped > d.txt 2>&1
  grep "^fatal:" d.txt > drop.txt
  git clone --upload-pack="$PWD/bin/cut-upload-pack" "file://$PWD/srv.git" cutshort > c.txt 2>&1
  grep "^fatal:" c.txt | tail -1 > cut.txt
  git init -q -b main part
  git -C part fetch --upload-pack="$PWD/bin/cut-upload-pack" ../srv.git main > f.txt 2>&1
  ls -A part/.git/objects/pack | wc -l > packs.txt
  if git -C part fsck > /dev/null 2>&1; then printf 'clean\n' > fsck.txt; else printf 'broken\n' > fsck.txt; fi
  cat drop.txt cut.txt packs.txt fsck.txt
```

```task
id: te-repair-the-remote
title: Diagnose a remote nothing answers on
goal: |
  `~/lab/protocols-and-negotiation/repair` holds the bare `srv.git` and the clone `work`, whose `upstream` remote points at an SSH address on port 2244 that nothing listens on.

  Fetch from it and keep the diagnosis, then point `upstream` at the repository beside it and fetch again. Write four files in the lab directory:

  - `refused.txt`: the line that says the connection was refused, naming the host and port;
  - `url.txt`: the URL `upstream` has after the repair;
  - `branches.txt`: the remote-tracking branches the repaired fetch created, on one line separated by a space;
  - `fsck.txt`: the word clean if `git fsck` in `work` exits 0, or broken if it does not.
hints:
  - 'The refused line comes from `ssh`, not from Git: it is the one above Git''s own two-part complaint.'
  - '`git remote set-url upstream "$PWD/srv.git"` repairs it, and `git remote get-url upstream` reads it back.'
  - '`git for-each-ref --format="%(refname:short)" refs/remotes/upstream` lists what the fetch created — including the remote''s HEAD, which is not a branch — and `paste -sd" " -` joins the lines.'
checks:
  - name: The port was closed
    run: "cd /home/learner/lab/protocols-and-negotiation/repair && cat refused.txt"
    expect: "ssh: connect to host 127.0.0.1 port 2244: Connection refused"
  - name: The remote points at the repository beside it
    run: "cd /home/learner/lab/protocols-and-negotiation/repair && cat url.txt"
    expect: "/home/learner/lab/protocols-and-negotiation/repair/srv.git"
  - name: Two branches came in
    run: "cd /home/learner/lab/protocols-and-negotiation/repair && cat branches.txt"
    expect: "upstream/internal upstream/main"
  - name: And the clone is consistent
    run: "cd /home/learner/lab/protocols-and-negotiation/repair && cat fsck.txt"
    expect: "clean"
setup: |
  ERR_DIR=/home/learner/lab/protocols-and-negotiation/repair
  @include shared/err-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/repair
  git -C work fetch -v upstream main > out.txt 2>&1
  grep "^ssh:" out.txt > refused.txt
  git -C work remote set-url upstream "$PWD/srv.git"
  git -C work remote get-url upstream > url.txt
  git -C work fetch -q upstream
  git -C work for-each-ref --format="%(refname:short)" refs/remotes/upstream | grep "upstream/" | paste -sd" " - > branches.txt
  if git -C work fsck > /dev/null 2>&1; then printf 'clean\n' > fsck.txt; else printf 'broken\n' > fsck.txt; fi
  cat refused.txt url.txt branches.txt fsck.txt
```

```quiz
id: te-porcelain-characters
question: "In `git push --porcelain` output, what do the first fields of a line mean?"
options:
  - id: a
    text: "One character per ref: a space for an update that went through, `=` for already up to date, `!` for a refusal and `-` for a deletion"
    correct: true
  - id: b
    text: "The protocol version the push used, one digit per ref"
  - id: c
    text: "The number of objects sent for that ref"
  - id: d
    text: "A severity, where `!` means a warning and the push still succeeded"
explanation: |
  The porcelain form gives one tab-separated line per ref with a status character, the source and destination refspec, and the result — a range for an update, or a bracketed reason for anything else — then a final `Done`. A refused push still prints its line and exits 1, so a script can report which ref was refused instead of only that the push failed.
```

```quiz
id: te-hiderefs-limits
question: "You set `uploadpack.hideRefs` for a branch holding data you do not want clients to see. What have you actually done?"
options:
  - id: a
    text: "Removed the ref from the advertisement — so it cannot be fetched by name — while the objects behind it remain reachable by object name, which is why Git's documentation says to keep private data in another repository"
    correct: true
  - id: b
    text: "Encrypted the ref so that only authenticated clients can read it"
  - id: c
    text: "Made the branch and all of its objects unreachable over every protocol version"
  - id: d
    text: "Nothing: hideRefs only affects `git ls-remote`, not fetches"
explanation: |
  Hiding is about the advertisement. A fetch by name fails as if the branch never existed, but a client that knows the object name can ask for it directly, and protocol v2 serves it; v0 refuses unless `uploadpack.allowTipSHA1InWant` is set. The SECURITY section of gitnamespaces(7) states the rule: the protocols are not designed to stop one side taking data the other did not mean to share, so private data belongs in a separate repository.
```

```quiz
id: te-filter-ignored
question: "A fetch with `--filter=blob:none` exits 0 but brings every blob. What is the most likely cause, and how would you tell?"
options:
  - id: a
    text: "The server declined the filter and warned instead of failing, so check the object count rather than the exit status — and remember `uploadpack.allowFilter` is read by the server, not the client"
    correct: true
  - id: b
    text: "The filter-spec was invalid, which Git reports as a warning"
  - id: c
    text: "The blobs were backfilled immediately because the filter only delays them by one fetch"
  - id: d
    text: "`blob:none` excludes only blobs over the pack window size"
explanation: |
  An unparsable filter-spec is fatal and local, with a status of 128 and nothing sent. A filter the server will not honour is a warning with a status of 0 and a full transfer — and setting `uploadpack.allowFilter` on the fetching repository changes nothing, because the server decides. Measure the result: `git count-objects -v` is the honest answer.
```

```quiz
id: te-interrupted-leftovers
question: "A clone dies with an early end-of-file and `index-pack` finishing with nothing usable. What is left behind?"
options:
  - id: a
    text: "Nothing to clean up: the clone directory is removed, and a fetch interrupted the same way leaves a repository with no objects and a clean `git fsck`"
    correct: true
  - id: b
    text: "A partial pack that must be deleted by hand before the next attempt"
  - id: c
    text: "Loose objects for the part that arrived, which `git gc` will pack later"
  - id: d
    text: "A repository that `git fsck` reports as corrupt until it is refetched"
explanation: |
  An incoming pack is written to a temporary file and indexed before anything is moved into the object store, so a transfer that dies mid-pack costs the transfer and nothing else. That is worth proving rather than assuming: count the files in the pack directory and run `git fsck`, which stays silent with a zero status.
```
