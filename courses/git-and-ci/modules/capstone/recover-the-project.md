---
id: recover-the-project
title: "Recover the project"
summary: "The bare origin was deleted and somebody replaced it with an empty one; the maintainer's clone was reset off the repair, had the release tag deleted, and then pruned every remote-tracking ref it had. This lesson reads `git fsck --full` and the reflog to see what survived, rebuilds the origin from a bundle and a tar of the state no clone carries, puts the lost branch tip, signed tag and notes refs back by hand, pushes the whole repair home in the order the policy demands, and proves the result with a fresh clone and a green run."
minutes: 120
objectives:
  - "Read `git fsck --full` and tell a dangling object from a broken ref"
  - "Say why a prune deleted the notes refs, from the clone's own refspecs"
  - "Check a backup bundle with `git bundle verify`, from inside a repository"
  - "Rebuild a deleted bare repository with `git clone --mirror` from a bundle"
  - "Restore what no clone carries: the hooks, the keyring and the policy log"
  - "Recover a branch tip from the reflog and a signed tag from a dangling object"
  - "Tell dangling notes commits apart and put each one back on its own ref"
  - "Push a recovered project home in policy order, and prove it is whole"
sources:
  - title: "git-fsck"
    url: https://git-scm.com/docs/git-fsck
  - title: "git-bundle"
    url: https://git-scm.com/docs/git-bundle
  - title: "git-reflog"
    url: https://git-scm.com/docs/git-reflog
  - title: "git-update-ref"
    url: https://git-scm.com/docs/git-update-ref
resources:
  - title: "Pro Git: maintenance and data recovery"
    url: https://git-scm.com/book/en/v2/Git-Internals-Maintenance-and-Data-Recovery
    kind: book
    note: "The chapter this lesson is the hard version of. Read it for the small example, then come back for the one with a policy in the way."
  - title: "Pro Git: the refspec"
    url: https://git-scm.com/book/en/v2/Git-Internals-The-Refspec
    kind: book
    note: "Why a prune deletes refs you never thought of as remote-tracking. Six pages, and the reason the notes went missing here."
  - title: "git-gc"
    url: https://git-scm.com/docs/git-gc
    kind: reference
    note: "Read gc.reflogExpire, gc.reflogExpireUnreachable and gc.pruneExpire. They are the clock on everything this lesson recovers."
---

Everything in this lesson is already repaired. The previous lesson found the bad merge, reverted it through the gate, repaired the deployment and released the result as `v0.1.1`. The project is green, the release is signed, production serves what the release note says it serves.

Then the origin was deleted.

Not corrupted, not rewritten: deleted. Somebody noticed the directory was gone, ran `git init --bare` to put something back, and that is what the clones are pointing at now. Somebody else reset the maintainer's clone to the commit before the repair, deleted the release tag, and ran a fetch, which pruned every remote-tracking ref against the empty repository it found. There is a backup, and the backup is stale: it was taken while `main` was still red.

Nothing here is unrecoverable, and almost nothing here needs to be recovered from the backup. That is the real lesson. A git clone is a copy of the object database, so the objects are in the clones; a backup is only needed for what no clone ever had. The work is knowing which is which, and putting it back in an order a policed origin will accept.

## What is left

`~/lab/capstone/recovering` is the lab. The five things in it are the two clones, the throwaway keyring, whatever the origin is now, and a backup directory.

```console runnable
$ ls
ash
backups
day
keyring
origin.git

$ cat backups/taken-at
2026-10-21T19:36:07Z

$ ls -l backups
total 60
-rw-r--r-- 1 learner learner 30720 Oct 21 19:36 policy.tar
-rw-r--r-- 1 learner learner    21 Oct 21 19:36 taken-at
-rw-r--r-- 1 learner learner 22833 Oct 21 19:36 yard.bundle
```

`backups/taken-at` is the only honest piece of documentation in the whole lab: a timestamp, written when the backup was taken. Hold on to it, because the bundle beside it is from the same moment, which is a moment before the repair.

The stand-in origin is worth looking at closely before touching anything, because it is about to be deleted and there is no undoing that.

```console runnable
$ git -C origin.git for-each-ref | wc -l
0

$ git -C origin.git count-objects -v | head -3
count: 0
size: 0
in-pack: 0

$ ls origin.git
HEAD
config
description
hooks
info
objects
refs
```

Three readings, and all three agree. `git for-each-ref` lists every ref in the repository, one per line, and piping it to `wc -l` counts them: zero. `git count-objects -v` reports the object database in detail, and the three lines shown are the loose objects it holds (`count`), the kilobytes they take (`size`) and the objects inside packfiles (`in-pack`): all zero. `ls` shows the skeleton `git init --bare` writes — `HEAD`, `config`, `description`, `hooks`, `info`, `objects`, `refs` — and nothing else. No `policy.log`, no `release-keys`. This repository has never been pushed to and holds nothing anybody could lose.

Now the maintainer's clone, `day`.

```console runnable
$ git -C day for-each-ref
810958a6289debb08464d7deb74d2cddb67ef651 commit	refs/heads/contrib/day/page-shape
5ac86e0f74e72b3529bd7eb30f98e8f54751f32a commit	refs/heads/main
56dff561830e8f01ad4dbaea41f8de38abd29e1b tag	refs/tags/v0.1.0

$ git -C day log --oneline -3
5ac86e0 merge: demand a page of one line
810958a test: refuse an empty page
a683bb0 merge: show the build on the page

$ git -C day config --get-all remote.origin.fetch
+refs/heads/*:refs/remotes/origin/*
+refs/notes/*:refs/notes/*
```

Three refs where there were ten. `refs/heads/main` is at the merge that made `main` red two lessons ago — `merge: demand a page of one line` — and `refs/heads/contrib/day/page-shape` is the contribution that fed it. `v0.1.0` is still here because a tag is an ordinary ref in `refs/tags` and nothing deleted it.

The last command is the explanation for most of the damage. `remote.origin.fetch` holds the refspecs a plain `git fetch origin` uses, and this clone has two: the usual `+refs/heads/*:refs/remotes/origin/*`, and a second one that an earlier lesson added so that notes travel without being asked for every time. A fetch with `--prune` deletes any ref on the left of a refspec's destination that the remote no longer has — and the remote is an empty repository, so it no longer has anything. That took out `refs/remotes/origin/*`, which is unremarkable, and `refs/notes/*`, which is not: those were not copies of somebody else's refs, they were this clone's own notes. Refspecs in [[remotes-and-collaboration]] are the mechanism; this is what it feels like when the mechanism is pointed at an empty repository.

## What `fsck` says

```console runnable
$ git -C day fsck --full || echo "fsck exits $?"
error: refs/remotes/origin/HEAD: invalid sha1 pointer 0000000000000000000000000000000000000000
dangling tag 10a21e2de186c3d76c09d3b222ed3874a42ffc33
dangling commit 6656ef7cfaa23bb1b905bc35aed0beac7e6402ff
dangling commit 8fd64325fbda1889933408b04a3fdc0b29dcab62
dangling commit 9a3f24213a91c621ccccd6e5d478cb4bdf2250d4
fsck exits 2
```

`git fsck` checks every object it can reach for internal consistency, as [[maintenance-and-integrity]] set out; `--full` makes it check the objects inside packfiles too, rather than only the loose ones. It reports two completely different kinds of thing here, and the difference is the whole lesson.

The `error:` line is a *broken ref*. `refs/remotes/origin/HEAD` is a symbolic ref that says which branch the remote considers its default, and it still says `refs/remotes/origin/main` — a ref the prune deleted. A ref pointing at nothing resolves to the null object id, which is the `0000000000000000000000000000000000000000` in the message. Nothing is lost; a pointer is stale.

The `dangling` lines are the opposite: objects that are perfectly intact and that no ref can reach. There are three dangling commits and one dangling tag. `fsck` considers reflogs when it decides what is reachable, so the repaired merge itself is *not* in this list — it is reachable from `main`'s reflog, which is exactly where we will go and get it.

The command ends `|| echo "fsck exits $?"` for one reason: `git fsck` exits 2 when it reports an error, and that matters if you ever put it in a script or a check. Dangling objects alone do not change the exit status; the broken ref does.

## The backup, and what it is for

```console runnable
$ git bundle verify backups/yard.bundle
error: need a repository to verify a bundle

$ git -C day bundle verify ../backups/yard.bundle
../backups/yard.bundle is okay
The bundle contains these 9 refs:
a5e13ef39519c169bff3c7284c0aa19b782a3763 refs/heads/contrib/ash/health-endpoint
602635cc920817b166bcbeb3c8b7df11de4b1987 refs/heads/contrib/ash/version-banner
810958a6289debb08464d7deb74d2cddb67ef651 refs/heads/contrib/day/page-shape
5ac86e0f74e72b3529bd7eb30f98e8f54751f32a refs/heads/main
d2704105a00d4900692d04b99c100a972eb94d60 refs/notes/pipeline
d2df22c55e9e55fbe04ec9a2f2f67d0e00b1ac8a refs/notes/releases
9a3f24213a91c621ccccd6e5d478cb4bdf2250d4 refs/notes/reviews
56dff561830e8f01ad4dbaea41f8de38abd29e1b refs/tags/v0.1.0
5ac86e0f74e72b3529bd7eb30f98e8f54751f32a HEAD
The bundle records a complete history.
The bundle uses this hash algorithm: sha1
```

The first command is the mistake worth making once. A bundle is a packfile with a list of refs stapled to the front, and verifying one means asking whether *this repository* has the objects the bundle expects to build on. Run from the lab directory, where there is no repository at all, git has nothing to answer the question with, and says so: `error: need a repository to verify a bundle`. The second command runs the same check from inside `day`, with `-C` doing the `cd`, and the bundle gets its answer.

What comes back is the bundle's table of contents: nine refs, the three contribution branches, `main`, the three notes refs, `v0.1.0`, and `HEAD`. Then the line that matters most — `The bundle records a complete history` — which means the bundle contains every object needed to build those refs from nothing, with no prerequisites expected from the repository verifying it. A bundle made with `--all` is a whole repository in one file, and [[bundles-and-backups]] is where that was built.

Compare the ref list against the clone. `main` in the bundle is the same bad merge the clone has. The bundle is a backup of a project that was red, because that is when it was taken.

The other half of the backup is a tar.

```console runnable
$ tar -tf backups/policy.tar
hooks/
hooks/check-evidence.py
hooks/post-receive
hooks/check-review.py
hooks/pre-receive
hooks/validate-proposal.py
release-keys/
release-keys/private-keys-v1.d/
release-keys/authorized
release-keys/trustdb.gpg
release-keys/public.asc
release-keys/pubring.kbx
release-keys/pubring.kbx~
policy.log
```

Fourteen entries, and every one of them is something a clone never carries. `hooks/` holds the `pre-receive` that enforces the project's rules, the `post-receive` that prints what happened, and the three Python checkers the hook calls. `release-keys/` is the GnuPG home the hook verifies tags against: the public keyring, the trust database, the exported armour, and `authorized`, which is the one file that decides whose signature counts. `policy.log` is the append-only record of every ref the origin has ever accepted or refused.

Clone a repository and you get its objects and its refs. You do not get its hooks, its keyring or its log. That is what a backup is for, and it is why the stale bundle is a side show: the refs are in the clones, and the policy is only here.

## Rebuilding the origin

```console runnable
$ rm -rf origin.git

$ git clone --mirror backups/yard.bundle origin.git
Cloning into bare repository 'origin.git'...

$ git -C origin.git for-each-ref
a5e13ef39519c169bff3c7284c0aa19b782a3763 commit	refs/heads/contrib/ash/health-endpoint
602635cc920817b166bcbeb3c8b7df11de4b1987 commit	refs/heads/contrib/ash/version-banner
810958a6289debb08464d7deb74d2cddb67ef651 commit	refs/heads/contrib/day/page-shape
5ac86e0f74e72b3529bd7eb30f98e8f54751f32a commit	refs/heads/main
d2704105a00d4900692d04b99c100a972eb94d60 commit	refs/notes/pipeline
d2df22c55e9e55fbe04ec9a2f2f67d0e00b1ac8a commit	refs/notes/releases
9a3f24213a91c621ccccd6e5d478cb4bdf2250d4 commit	refs/notes/reviews
56dff561830e8f01ad4dbaea41f8de38abd29e1b tag	refs/tags/v0.1.0
```

`rm -rf origin.git` is the irreversible step, and it is safe only because of the three readings earlier: no refs, no objects, no policy files. Then `git clone --mirror` turns the bundle into a bare repository.

`--mirror` is doing real work here, and `--bare` would not have done it. A bare clone copies branches and tags; a mirror copies *every* ref the source has, verbatim, into the same names. The eight refs in the new repository include `refs/notes/pipeline`, `refs/notes/releases` and `refs/notes/reviews`, which a bare clone would have left behind — and without the notes there is no evidence, no review record and no release note, which means nothing could ever be pushed to this origin again. Mirror, every time, when the thing you are rebuilding is a server.

Now the state the bundle could not carry.

```console runnable
$ git -C origin.git remote -v
origin	/home/learner/lab/capstone/recovering/backups/yard.bundle (fetch)
origin	/home/learner/lab/capstone/recovering/backups/yard.bundle (push)

$ git -C origin.git config --remove-section remote.origin

$ tar -xf backups/policy.tar -C origin.git

$ rm -f origin.git/hooks/*.sample

$ ls -l origin.git/hooks
total 24
-rw-r--r-- 1 learner learner  901 Oct 21 19:35 check-evidence.py
-rw-r--r-- 1 learner learner  793 Oct 21 19:35 check-review.py
-rwxr-xr-x 1 learner learner  719 Oct 21 19:35 post-receive
-rwxr-xr-x 1 learner learner 5289 Oct 21 19:35 pre-receive
-rw-r--r-- 1 learner learner  819 Oct 21 19:35 validate-proposal.py

$ cat origin.git/release-keys/authorized
C25A17C7A6794A8A2474D420825790758CF6BB42

$ wc -l < origin.git/policy.log; tail -1 origin.git/policy.log
19
2026-10-21T19:36:07Z accept refs/heads/main 5ac86e0f74e7 integrated 810958a6289d approved by ash@yard.example
```

Four things happen here, in order.

`git remote -v` shows what the clone inherited: an `origin` remote pointing at the bundle file. That is correct for a clone and wrong for a server, so the remote has to go. `git config --remove-section remote.origin` deletes the whole `[remote "origin"]` section, which is the URL, the refspec and the `mirror = true` flag, and prints nothing. The obvious alternative, `git remote remove origin`, does the same thing and then prints a paragraph of advice about deleting the branches outside `refs/remotes/`, which in a mirror means `main` and every contribution branch. Taking that advice would be the single most destructive thing you could do in this lesson, so the section is removed by name instead.

`tar -xf backups/policy.tar -C origin.git` unpacks the policy into the new repository: `-x` extracts, `-f` names the archive, and `-C` says which directory to extract into. The archive's paths are relative — `hooks/pre-receive`, not `/home/learner/...` — so they land where they belong.

`rm -f origin.git/hooks/*.sample` cleans up after the clone. Every new repository gets git's fourteen sample hooks, all of them inert, and the tar landed the project's five files among them. Removing the samples leaves the hooks directory looking the way it did before. Note the modes in the listing: `pre-receive` and `post-receive` come out of the tar executable, because tar stores the mode and the hook does not run otherwise, while the three Python files are not executable and do not need to be — the hook calls them with `python3 -I`.

`cat origin.git/release-keys/authorized` prints the one fingerprint this project will accept a release signature from. `wc -l < origin.git/policy.log` counts nineteen accepted pushes, and the last line is the bad merge being integrated. The log stops where the backup stopped.

```console runnable
$ git -C origin.git fsck --full && echo "the origin is whole"
the origin is whole

$ git -C origin.git symbolic-ref HEAD
refs/heads/main

$ git -C origin.git log --oneline -1 main; git -C origin.git tag
5ac86e0 merge: demand a page of one line
v0.1.0
```

`git fsck --full` on the restored origin reports nothing at all, which is why the `&& echo` is there to say so. `symbolic-ref HEAD` confirms the mirror brought `HEAD` across pointing at `refs/heads/main`, so a clone of this repository checks out the right branch. And `main` is where the bundle left it: the bad merge, with one tag, `v0.1.0`. The origin is a working origin again — of a project as it was before the repair.

## Fetching into the clone

```console runnable
$ cd day

$ git fetch origin
From /home/learner/lab/capstone/recovering/origin
 * [new branch]      main                   -> origin/main
 * [new branch]      contrib/ash/health-endpoint -> origin/contrib/ash/health-endpoint
 * [new branch]      contrib/ash/version-banner -> origin/contrib/ash/version-banner
 * [new branch]      contrib/day/page-shape -> origin/contrib/day/page-shape
 * [new ref]         refs/notes/pipeline    -> refs/notes/pipeline
 * [new ref]         refs/notes/releases    -> refs/notes/releases
 * [new ref]         refs/notes/reviews     -> refs/notes/reviews

$ git for-each-ref | wc -l; git fsck --full
11
dangling tag 10a21e2de186c3d76c09d3b222ed3874a42ffc33
dangling commit 6656ef7cfaa23bb1b905bc35aed0beac7e6402ff
dangling commit 8fd64325fbda1889933408b04a3fdc0b29dcab62
```

A single `git fetch origin` repairs most of the clone, because the refspecs that destroyed it rebuild it too. The four branches come back as remote-tracking refs, and the three notes refs come back as `refs/notes/*` — the second refspec writing into the clone's own notes namespace, exactly as it did before. Eleven refs now, and `git fsck --full` has stopped reporting the broken `origin/HEAD`, because `refs/remotes/origin/main` exists again.

What remains is the three dangling objects, and now the clone is a useful place to stand: the notes refs are back at the *origin's* values, which are the pre-repair values, and the dangling objects are everything the repair produced.

```console runnable
$ git tag; git log --oneline -1 main
v0.1.0
5ac86e0 merge: demand a page of one line

$ sh tools/released.sh v0.1.1
released: there is no tag v0.1.1 here

$ sh tools/reviews.sh origin/main
5ac86e0f74e7
  pipeline  nothing published
  review    nobody has read it
```

Three readings of the same hole. `git tag` lists one tag. `main` is the bad merge. `tools/released.sh v0.1.1` says there is no tag `v0.1.1` here and exits 1 — the script resolves the tag before it looks for a release note, and there is nothing to resolve. And `tools/reviews.sh origin/main` reads the notes for the commit the origin calls `main`: nothing published, nobody has read it. That is true and always was. The bad merge was never run and never reviewed; that is how it got to be a bad merge.

## Taking the work back out of the clone

The repair was four objects: a revert commit, a proposal commit, a VERSION commit, and a merge. Every one of them is still in `day`, in the object database, unreachable. The reflog is the index into them.

```console runnable
$ git reflog show main | head -6
5ac86e0 main@{0}: reset: moving to main^1
f9402fd main@{1}: merge origin/contrib/day/page-shape-revert: Merge made by the 'ort' strategy.
5ac86e0 main@{2}: branch: Reset to origin/main
0f4721f main@{3}: revert: Revert "merge: demand a page of one line"
5ac86e0 main@{4}: merge origin/contrib/day/page-shape: Merge made by the 'ort' strategy.
a683bb0 main@{5}: merge origin/contrib/ash/version-banner: Merge made by the 'ort' strategy.

$ git reset --hard main@{1}
HEAD is now at f9402fd merge: revert the page-shape merge and call it 0.1.1

$ git log --oneline -2; cat VERSION
f9402fd merge: revert the page-shape merge and call it 0.1.1
5ac86e0 merge: demand a page of one line
0.1.1
```

`git reflog show main` prints every value `refs/heads/main` has held in this clone, newest first, with the reason it changed. Read it downwards and it is the previous lesson in reverse: `main@{0}` is the reset that caused all this; `main@{1}` is the repaired merge; `main@{2}` is `git branch -f main origin/main`; `main@{3}` is the revert commit that was made on `main` before it was moved to a contribution branch.

`main@{1}` is a ref name, not a sha, and `git reset --hard main@{1}` moves the branch and the working tree back to it in one step. It is safe in exactly this situation and nowhere else: a hard reset discards uncommitted work, and there is none here, and the commit it moves *away* from is in the reflog too. The answer comes back in one line — `HEAD is now at f9402fd merge: revert the page-shape merge and call it 0.1.1` — and `VERSION` says `0.1.1` again. The reflog is the first place to look in [[undo-and-recovery]], and this is the plainest use it has.

The merge brought the contribution's four commits back with it, so the contribution branch does not need recovering so much as re-naming.

```console runnable
$ git branch contrib/day/page-shape-revert main^2

$ git log --oneline -2 contrib/day/page-shape-revert
98be08e release: 0.1.1 is the repaired version
8be69cf propose: revert the merge that made main red
```

`main^2` is the merge's second parent, which is the tip of the branch that was merged. `git branch <name> <commit>` writes a new ref at that commit without checking anything out, and the branch is back with its proposal commit and its VERSION commit underneath. The name matters: the origin's hook only accepts contributions under `refs/heads/contrib/<name>/<topic>`, so the ref has to be called what it was called.

## The signed tag

A tag you can re-create is not a problem. A *signed* tag you re-create is a different object with a different signature at a different time, and if anybody has recorded the old one — the policy log here records exactly that — the new one will not match. The original object is still in the repository.

```console runnable
$ git fsck --full
dangling tag 10a21e2de186c3d76c09d3b222ed3874a42ffc33
dangling commit 6656ef7cfaa23bb1b905bc35aed0beac7e6402ff
dangling commit 8fd64325fbda1889933408b04a3fdc0b29dcab62

$ git cat-file -p 10a21e2de186c3d76c09d3b222ed3874a42ffc33 | head -7
object f9402fd71778bcdbe4a45c949cb600bce9af103b
type commit
tag v0.1.1
tagger Day Baker <day@yard.example> 1792611369 +0000

release v0.1.1: the page shape test main could not keep
-----BEGIN PGP SIGNATURE-----

$ git update-ref refs/tags/v0.1.1 10a21e2de186c3d76c09d3b222ed3874a42ffc33

$ git tag -v v0.1.1
gpg: Signature made Wed Oct 21 19:36:09 2026 UTC
gpg:                using EDDSA key C25A17C7A6794A8A2474D420825790758CF6BB42
gpg: Good signature from "Day Baker <day@yard.example>" [ultimate]
object f9402fd71778bcdbe4a45c949cb600bce9af103b
type commit
tag v0.1.1
tagger Day Baker <day@yard.example> 1792611369 +0000

release v0.1.1: the page shape test main could not keep
```

`git fsck --full` now reports three dangling objects and one of them is a tag. `git cat-file -p` prints any object in the database by id, and for a tag object what comes out is its header and message: the commit it points at, the type of that object, the tag's name, who tagged it and when, the message, and the beginning of the PGP signature. That is the tag the previous lesson made, intact, with nothing but its ref missing.

`git update-ref refs/tags/v0.1.1 <id>` writes a ref at that object and nothing else. There is no high-level command for this — `git tag` makes new tags, it does not adopt old ones — which is why `update-ref` is the plumbing in [[refs-and-storage]] worth remembering. Then `git tag -v v0.1.1` verifies the signature, with the lab's keyring in `GNUPGHOME`, and gpg says `Good signature from "Day Baker <day@yard.example>"` followed by the tag's own text. The key here is the maintainer's own, so gpg calls the trust `[ultimate]`; that changes later in this lesson when the same tag is verified against the origin's public keyring instead.

## Three notes refs, two dangling commits

The notes refs came back from the fetch at the origin's values, so what is missing from each one is whatever the repair added to it. Two dangling commits are left, and they are the tips of two notes refs.

```console runnable
$ git show --stat --format= 6656ef7cfaa23bb1b905bc35aed0beac7e6402ff | head -4
 f9402fd71778bcdbe4a45c949cb600bce9af103b | 25 +++++++++++++++++++++++++
 1 file changed, 25 insertions(+)

$ git show --stat --format= 8fd64325fbda1889933408b04a3fdc0b29dcab62 | head -4
 f9402fd71778bcdbe4a45c949cb600bce9af103b | 8 ++++++++
 1 file changed, 8 insertions(+)

$ git update-ref refs/notes/pipeline 6656ef7cfaa23bb1b905bc35aed0beac7e6402ff

$ git update-ref refs/notes/releases 8fd64325fbda1889933408b04a3fdc0b29dcab62

$ git notes --ref=pipeline show main | head -9
{
  "checks": {
    "build": {
      "at": "2026-10-21T19:36:09Z",
      "conclusion": "success",
      "note": "build: app:f9402fd71778 is sha256:f687f99a1f9601de6917a40884c53af00230a9b147c9094e87fa3312e3dbcab3"
    },
    "lint": {
      "at": "2026-10-21T19:36:08Z",

$ git notes --ref=releases show main
{
  "tag": "v0.1.1",
  "version": "0.1.1",
  "commit": "f9402fd71778bcdbe4a45c949cb600bce9af103b",
  "image": "127.0.0.1:5001/yard/app",
  "digest": "sha256:3056049ee02d6edc819fd79a375a56c7c5129832190ce1e3a5abb6ec27cd3f65",
  "at": "2026-10-21T19:36:10Z"
}
```

A notes ref is an ordinary branch of ordinary commits whose trees hold one file per annotated object, named after that object's full sha. That is all the identification you need. `git show --stat --format=` prints a commit's diffstat with no header, and for a notes commit the file name in that diffstat is the commit the note is *about*: both of these are notes on `f897616`, the repaired merge, one of twenty-five lines and one of eight.

Length is a hint, not evidence. The twenty-five-line note is the pipeline evidence — four checks with their conclusions and their one-line summaries — and the eight-line note is the release record. `git update-ref` puts each one on its ref, as the tag got its ref, and then the notes are readable with the normal commands: `git notes --ref=pipeline show main` prints the evidence, where `conclusion` is what the hook's checker reads, and `git notes --ref=releases show main` prints the release note, with the tag, the version, the commit, the image name and the `digest` that is the only durable record of which image this release published.

Both are fast-forwards. The dangling tips descend from the values the fetch brought back, which is why `update-ref` is enough and no merge is involved.

```console runnable
$ git fsck --full && echo "nothing is dangling"
nothing is dangling

$ git for-each-ref refs/heads refs/tags refs/notes
810958a6289debb08464d7deb74d2cddb67ef651 commit	refs/heads/contrib/day/page-shape
98be08ee819b3106885b050d4937ad41a513ee34 commit	refs/heads/contrib/day/page-shape-revert
f9402fd71778bcdbe4a45c949cb600bce9af103b commit	refs/heads/main
6656ef7cfaa23bb1b905bc35aed0beac7e6402ff commit	refs/notes/pipeline
8fd64325fbda1889933408b04a3fdc0b29dcab62 commit	refs/notes/releases
9a3f24213a91c621ccccd6e5d478cb4bdf2250d4 commit	refs/notes/reviews
56dff561830e8f01ad4dbaea41f8de38abd29e1b tag	refs/tags/v0.1.0
10a21e2de186c3d76c09d3b222ed3874a42ffc33 tag	refs/tags/v0.1.1
```

That is the point where the clone is whole: `git fsck --full` reports nothing, which also means nothing was left behind. Eight refs, where there were three. Note what is *not* recovered: `refs/notes/reviews` is still at the origin's value, because the repair's review was never in this clone. Somebody else wrote it.

## Pushing it home

The origin has rules, the rules are in `policy.log` as much as in the hook, and the restored log stops before the repair. Pushing `main` first is therefore not a mistake you have to be careless to make.

```console runnable
$ git push origin main
remote: policy: the branch merged into main was never accepted here: 98be08ee819b        
To /home/learner/lab/capstone/recovering/origin.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/recovering/origin.git'
```

`policy: the branch merged into main was never accepted here: f2b614d8523e`. The hook looks at the merge's second parent, looks for a line in `policy.log` that says that commit was accepted as a contribution, and finds none. It is reading the file that came out of the tar, and that file is honest: this origin never saw that contribution. [[hooks-and-policy]] built this rule; here it is the thing that tells you what order to work in.

Six pushes, in the only order that works.

```console runnable
$ git push origin contrib/day/page-shape-revert
remote: policy: refs/heads/contrib/day/page-shape-revert accepted as p-day-page-shape-revert        
remote: origin: contrib/day/page-shape-revert is offered; the maintainer sees it with tools/proposals.sh        
To /home/learner/lab/capstone/recovering/origin.git
 * [new branch]      contrib/day/page-shape-revert -> contrib/day/page-shape-revert

$ git push origin refs/notes/pipeline
remote: policy: refs/notes/pipeline accepted        
remote: origin: notes/pipeline is now 6656ef7cfaa2        
To /home/learner/lab/capstone/recovering/origin.git
   d270410..6656ef7  refs/notes/pipeline -> refs/notes/pipeline

$ git -C ../ash push origin refs/notes/reviews
remote: policy: refs/notes/reviews accepted        
remote: origin: notes/reviews is now 4d687697b04a        
To /home/learner/lab/capstone/recovering/origin.git
   9a3f242..4d68769  refs/notes/reviews -> refs/notes/reviews

$ git push origin main
remote: origin: main is now f9402fd71778        
To /home/learner/lab/capstone/recovering/origin.git
   5ac86e0..f9402fd  main -> main

$ git push origin v0.1.1
remote: policy: v0.1.1 accepted, signed by day@yard.example        
remote: origin: v0.1.1 is released, at f9402fd71778        
To /home/learner/lab/capstone/recovering/origin.git
 * [new tag]         v0.1.1 -> v0.1.1

$ git push origin refs/notes/releases
remote: policy: refs/notes/releases accepted        
remote: origin: notes/releases is now 8fd64325fbda        
To /home/learner/lab/capstone/recovering/origin.git
   d2df22c..8fd6432  refs/notes/releases -> refs/notes/releases
```

Read them one at a time.

`contrib/day/page-shape-revert` goes first, and the hook validates the proposal file in the branch and writes an accept line to `policy.log`. That line is what the merge rule will look for later.

`refs/notes/pipeline` goes next, from the clone that ran the pipeline. The hook accepts notes refs by name and refuses to let them move backwards; this one moves forward by two commits.

`refs/notes/reviews` comes from `../ash`, and that is not a stylistic choice. The review of the repair was written in the contributor's clone and pushed from there, and the maintainer's clone never fetched it before everything went wrong. The only surviving copy of somebody else's approval is in their own repository. `git -C ../ash push origin refs/notes/reviews` runs the push from that directory without leaving this one.

`main` is now accepted, and the single line `origin: main is now f89761691714` is the post-receive hook, which only prints when the pre-receive hook has let everything through. The merge rule needed three separate things that the previous three pushes supplied: the contribution accepted in the log, the evidence in `refs/notes/pipeline`, and an approval in `refs/notes/reviews` from somebody other than the author.

`v0.1.1` is accepted as a release, `signed by day@yard.example`. The tag rule checks five things: the tag is annotated and signed, the signature verifies against the origin's own keyring, the fingerprint is in `authorized`, the commit is on `main` with green evidence, and the tree's `VERSION` matches the tag name. All five were restored — four of them from the clones, and the keyring and `authorized` from the tar.

`refs/notes/releases` goes last. The release note is a record of something that already happened, and the origin takes it the way it takes any note.

```console runnable
$ git ls-remote origin
f9402fd71778bcdbe4a45c949cb600bce9af103b	HEAD
a5e13ef39519c169bff3c7284c0aa19b782a3763	refs/heads/contrib/ash/health-endpoint
602635cc920817b166bcbeb3c8b7df11de4b1987	refs/heads/contrib/ash/version-banner
810958a6289debb08464d7deb74d2cddb67ef651	refs/heads/contrib/day/page-shape
98be08ee819b3106885b050d4937ad41a513ee34	refs/heads/contrib/day/page-shape-revert
f9402fd71778bcdbe4a45c949cb600bce9af103b	refs/heads/main
6656ef7cfaa23bb1b905bc35aed0beac7e6402ff	refs/notes/pipeline
8fd64325fbda1889933408b04a3fdc0b29dcab62	refs/notes/releases
4d687697b04af1ec84c395214f5b4b5dca36318c	refs/notes/reviews
56dff561830e8f01ad4dbaea41f8de38abd29e1b	refs/tags/v0.1.0
a008c3500baa4ad271bb79ce6f6dc717aee600cf	refs/tags/v0.1.0^{}
10a21e2de186c3d76c09d3b222ed3874a42ffc33	refs/tags/v0.1.1
f9402fd71778bcdbe4a45c949cb600bce9af103b	refs/tags/v0.1.1^{}

$ tail -6 ../origin.git/policy.log
2026-10-21T19:36:10Z accept refs/heads/contrib/day/page-shape-revert 98be08ee819b p-day-page-shape-revert
2026-10-21T19:36:10Z accept refs/notes/pipeline 6656ef7cfaa2 recorded
2026-10-21T19:36:10Z accept refs/notes/reviews 4d687697b04a recorded
2026-10-21T19:36:10Z accept refs/heads/main f9402fd71778 integrated 98be08ee819b approved by ash@yard.example
2026-10-21T19:36:10Z accept refs/tags/v0.1.1 10a21e2de186 released f9402fd71778 signed by day@yard.example
2026-10-21T19:36:10Z accept refs/notes/releases 8fd64325fbda recorded
```

`git ls-remote origin` asks the remote what refs it has, which is the same question the hook has been answering, and the answer is thirteen lines: ten refs, `HEAD`, and the two `^{}` lines, which are the commits the annotated tags point at — git calls that peeling, and `ls-remote` offers it so a client can tell what a tag resolves to without fetching it.

The tail of `policy.log` is the recovery itself, in six lines, with the accept reason spelled out each time: a contribution accepted under its proposal name, two notes recorded, `main` integrated with the approver named, the tag released against a commit, and the release note recorded. An auditor reading this file later will see a repair that arrived in the right order, which is what actually happened.

## Proving it

A restored repository that nobody has cloned is a claim. Clone it.

```console runnable
$ git -C .. clone origin.git audit
Cloning into 'audit'...
done.

$ cd ../audit

$ git fetch origin "+refs/notes/*:refs/notes/*"
From /home/learner/lab/capstone/recovering/origin
 * [new ref]         refs/notes/pipeline -> refs/notes/pipeline
 * [new ref]         refs/notes/releases -> refs/notes/releases
 * [new ref]         refs/notes/reviews  -> refs/notes/reviews

$ git log --oneline -3; git tag; git status -sb
f9402fd merge: revert the page-shape merge and call it 0.1.1
5ac86e0 merge: demand a page of one line
98be08e release: 0.1.1 is the repaired version
v0.1.0
v0.1.1
## main...origin/main
```

`git clone origin.git audit` is a complete, ordinary clone of the thing that was deleted an hour ago. It brings branches and tags; it does not bring notes, because a fresh clone's only refspec is the branch one — which is the same fact that cost `day` its notes, seen from the other side. One explicit refspec fetches all three notes refs. The clone has both tags, `main` at the repair, and nothing to say in `git status`.

```console runnable
$ sh tools/require.sh HEAD
require: there is no lint status for f9402fd71778; the pipeline has not run on this commit

$ sh tools/reviews.sh main^2
98be08ee819b
  pipeline  build=success lint=success scan=success test=success
  review    approved by ash@yard.example

$ sh tools/event.sh
event: events/push-f9402fd71778.json says f9402fd71778 on main

$ act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD 2>&1 | grep -E "Job succeeded|Job failed|Error:"
[ci/lint] 🏁  Job succeeded
[ci/test] 🏁  Job succeeded
[ci/build] 🏁  Job succeeded
[ci/scan ] 🏁  Job succeeded

$ sh tools/statuses.sh HEAD
f9402fd71778
  build success build: app:f9402fd71778 is sha256:36f89168add98964286320cf12369d2dd24d60d5b7a61af2a021beb303477407
  lint  success lint: 24 scripts parse, 4 proposals are valid JSON, the base image is pinned, VERSION is 0.1.1
  scan  success scan: app:f9402fd71778 has no leftovers, nothing credential-shaped, and a page naming f9402fd71778
  test  success test: the page renders to [app 0.1.1 f9402fd71778 build f9402fd71778 on nginx ] and the health page says ok

$ sh tools/require.sh HEAD
require: f9402fd71778 is green on lint, test, build and scan [build: app:f9402fd71778 is sha256:36f89168add98964286320cf12369d2dd24d60d5b7a61af2a021beb303477407]
```

`tools/require.sh HEAD` fails in this clone, and it should. It reads the status files the pipeline writes into the working tree, and this clone has never run the pipeline. The evidence note is a different thing in a different place, and `tools/reviews.sh main^2` reads exactly that: the four checks and the approval, out of the notes, for the contribution the merge brought in. That is provenance surviving a disaster.

Then the clone runs the pipeline itself. `tools/event.sh` writes the event file act will read, `act` runs the four jobs on the host executor the way [[github-actions]] set it up, and all four say `Job succeeded`. `tools/statuses.sh HEAD` prints what the run recorded, one line per check with its conclusion and its note, and `tools/require.sh HEAD` now passes. The project builds, tests, scans and lints from a clone of the restored origin, which is the strongest statement available that nothing was lost in the restore.

Note the build digest in that run. It is not the digest in the release note, and nothing is wrong: a rebuild of the same commit produces a different image, which is the point the previous lesson made when it repaired the deployment from the note instead of the registry.

```console runnable
$ GNUPGHOME=../origin.git/release-keys git tag -v v0.1.1
gpg: Signature made Wed Oct 21 19:36:09 2026 UTC
gpg:                using EDDSA key C25A17C7A6794A8A2474D420825790758CF6BB42
gpg: Good signature from "Day Baker <day@yard.example>" [unknown]
gpg: WARNING: This key is not certified with a trusted signature!
gpg:          There is no indication that the signature belongs to the owner.
Primary key fingerprint: C25A 17C7 A679 4A8A 2474  D420 8257 9075 8CF6 BB42
object f9402fd71778bcdbe4a45c949cb600bce9af103b
type commit
tag v0.1.1
tagger Day Baker <day@yard.example> 1792611369 +0000

release v0.1.1: the page shape test main could not keep

$ sh tools/released.sh v0.1.1
released: v0.1.1 is f9402fd71778, 127.0.0.1:5001/yard/app at sha256:3056049ee02d6edc819fd79a375a56c7c5129832190ce1e3a5abb6ec27cd3f65

$ sh tools/deployed.sh production
deployed: production serves sha256:3056049ee02d6edc819fd79a375a56c7c5129832190ce1e3a5abb6ec27cd3f65, which is v0.1.1 from f9402fd71778
```

The same signed tag, verified a second time with `GNUPGHOME` pointing at the origin's `release-keys` instead of the lab keyring. gpg reports the same good signature from the same key, and then two lines it did not print before: the key is not certified with a trusted signature, and there is no indication that the signature belongs to the owner. That is not a problem with the tag — it is gpg saying that this keyring holds the public key and no statement about trusting it, which is correct for a verification-only keyring on a server. The signature is valid; who you trust is a separate question, and [[signing-and-releases]] is where it belongs.

`tools/released.sh v0.1.1` reads the release note and prints the commit and the digest. `tools/deployed.sh production` asks the registry what `production` resolves to and looks for a release that claims it, and the two digests are the same one. The deployment was never touched by any of this — the registry was not part of the disaster — but it is worth proving, because a deployment that no release claims is exactly what the previous lesson had to repair.

```console runnable
$ cd ../day

$ git push --dry-run origin --all
Everything up-to-date

$ git fsck --full && git -C ../origin.git fsck --full && echo "both are whole"
both are whole

$ git log --oneline --graph --first-parent -5
* f9402fd merge: revert the page-shape merge and call it 0.1.1
* 5ac86e0 merge: demand a page of one line
* a683bb0 merge: show the build on the page
* a008c35 merge: a health endpoint the deployment can probe
* 244e00a feat: the app, its Dockerfile and the rules for contributing to it
```

Three last readings, from the maintainer's clone. `git push --dry-run origin --all` offers every branch and sends nothing — `Everything up-to-date` means the origin already has what this clone has. `git fsck --full` is silent in both repositories. And `git log --oneline --graph --first-parent -5` walks only first parents, which on this project is the list of merges: the repair, the bad merge, and the two merges before them, down to the first commit.

## What this lesson was actually about

Four separate classes of thing were lost here, and each had exactly one place it could come back from.

Remote-tracking refs and the notes refs that a refspec destroyed came back from a fetch, because the origin had them. The repaired merge, its contribution branch and the signed tag came back from the clone's own object database, found through the reflog and through `fsck`, because a clone is a copy of the objects and deleting a ref does not delete an object. The review note came back from the contributor's clone, because an attestation lives where it was written. And the hooks, the keyring, the `authorized` list and the policy log came back from a tar, because no clone has ever held them.

The stale bundle restored a project that was red, and that was enough, because everything newer was somewhere else. That is the shape of a good backup: it does not have to be current, it has to cover what nothing else covers.
## Tasks

```task
id: recover-rebuild-the-origin
title: Rebuild the origin from the backup
goal: |
  `~/lab/capstone/restoring` holds the lab exactly as this lesson found it: an empty stand-in where the bare origin was, two clones, and a backup taken while `main` was red.

  Rebuild the origin. Satisfy yourself first that the stand-in holds nothing — no refs, no objects, no policy files — and write what you found to `standin.txt` in the lab directory, both streams of whatever commands you used. Then replace it from `backups/yard.bundle` so that every ref the backup holds comes back under its own name, unpack `backups/policy.tar` over it, and leave the hooks directory holding the project's five files and none of git's samples.

  Leave it as a server would be: no remote pointing at the bundle, `HEAD` on `main`, and `git fsck --full` silent. Push nothing, and change nothing in either clone.
hints:
  - 'A bundle is verified from inside a repository, not from the lab directory. `git -C day bundle verify ../backups/yard.bundle`'
  - '`git clone --bare` would leave the notes refs behind, and without them the origin can never accept another push. Use `--mirror`.'
  - '`tar -xf <archive> -C <dir>` extracts into a directory. The archive''s paths are relative to the bare repository.'
  - 'A mirror clone keeps an `origin` remote pointing at the bundle. Remove the config section by name — `git config --remove-section remote.origin` — and do not take the advice `git remote remove` prints.'
checks:
  - name: The origin holds the eight refs the backup carried
    run: 'cd /home/learner/lab/capstone/restoring && git -C origin.git for-each-ref | wc -l'
    expect: "8"
  - name: Main is back where the backup left it, at the bad merge
    run: 'cd /home/learner/lab/capstone/restoring && git -C origin.git log -1 --format=%s main'
    expect: "merge: demand a page of one line"
  - name: The three notes refs came across
    run: 'cd /home/learner/lab/capstone/restoring && git -C origin.git for-each-ref --format="%(refname)" refs/notes | wc -l'
    expect: "3"
  - name: The released tag is still an annotated object
    run: 'cd /home/learner/lab/capstone/restoring && git -C origin.git cat-file -t v0.1.0'
    expect: "tag"
  - name: And it is the only tag, because the backup predates the repair
    run: 'cd /home/learner/lab/capstone/restoring && test "$(git -C origin.git for-each-ref refs/heads | wc -l)" = 4 && git -C origin.git tag'
    expect: "v0.1.0"
  - name: HEAD is a symbolic ref to main, so a clone checks out something
    run: 'cd /home/learner/lab/capstone/restoring && test "$(git -C origin.git for-each-ref | wc -l)" = 8 && git -C origin.git symbolic-ref HEAD'
    expect: "refs/heads/main"
  - name: Nothing in the origin points at the bundle any more
    run: 'cd /home/learner/lab/capstone/restoring && test "$(git -C origin.git for-each-ref | wc -l)" = 8 && git -C origin.git config --get-regexp "^remote\." | wc -l'
    expect: "0"
  - name: Both shell hooks are back and executable
    run: 'cd /home/learner/lab/capstone/restoring && test -x origin.git/hooks/pre-receive && test -x origin.git/hooks/post-receive && echo yes'
    expect: "yes"
  - name: The three checkers the hook calls are there
    run: 'cd /home/learner/lab/capstone/restoring && ls origin.git/hooks/*.py | wc -l'
    expect: "3"
  - name: And none of git's sample hooks were left behind
    run: 'cd /home/learner/lab/capstone/restoring && test -x origin.git/hooks/pre-receive && ls origin.git/hooks | grep -c sample'
    expect: "0"
  - name: The authorized fingerprint is a key the restored keyring holds
    run: 'cd /home/learner/lab/capstone/restoring/origin.git && GNUPGHOME=$PWD/release-keys gpg --with-colons --fingerprint 2>/dev/null | awk -F: "/^fpr/{print \$10}" | grep -cxf release-keys/authorized'
    expect: "1"
  - name: The policy log came back, and it ends where the backup did
    run: 'cd /home/learner/lab/capstone/restoring && tail -1 origin.git/policy.log | grep -c "accept refs/heads/main"'
    expect: "1"
  - name: The rebuilt origin is intact
    run: 'cd /home/learner/lab/capstone/restoring && test "$(git -C origin.git for-each-ref | wc -l)" = 8 && git -C origin.git fsck --full && echo whole'
    expect: "whole"
  - name: The backup is still there, untouched
    run: 'cd /home/learner/lab/capstone/restoring && test "$(git -C origin.git for-each-ref | wc -l)" = 8 && test -f backups/yard.bundle && test -f backups/policy.tar && echo yes'
    expect: "yes"
  - name: What the stand-in held was written down before it was deleted
    run: 'cd /home/learner/lab/capstone/restoring && test -s standin.txt && echo yes'
    expect: "yes"
  - name: Neither clone was touched
    run: 'cd /home/learner/lab/capstone/restoring && test "$(git -C origin.git for-each-ref | wc -l)" = 8 && test "$(git -C day for-each-ref refs/heads refs/tags | wc -l)" = 3 && echo yes'
    expect: "yes"
setup: |
  RECOVER_DIR=/home/learner/lab/capstone/restoring
  @include shared/recover-start.sh
solution: |
  D=/home/learner/lab/capstone/restoring
  cd $D
  git -C origin.git for-each-ref > standin.txt 2>&1
  git -C origin.git count-objects -v >> standin.txt 2>&1
  ls origin.git >> standin.txt 2>&1
  git -C day bundle verify ../backups/yard.bundle >> standin.txt 2>&1
  rm -rf origin.git
  git clone --mirror backups/yard.bundle origin.git
  git -C origin.git config --remove-section remote.origin
  tar -xf backups/policy.tar -C origin.git
  rm -f origin.git/hooks/*.sample
  git -C origin.git fsck --full
  git -C origin.git for-each-ref
```

```task
id: recover-lift-the-work-out
title: Lift the lost work out of the clone
goal: |
  `~/lab/capstone/lifting` has the origin already rebuilt from the backup, and the maintainer's clone already fetched from it. The clone is still on the bad merge.

  Everything the repair produced is still in `day`, unreachable. Put it back: `main` at the repaired merge, the contribution branch at the commit that was merged into it, the original signed `v0.1.1` tag object — the one that was made, not a new one — and the two notes refs that carry the repair's evidence and its release record.

  Use the reflog and `git fsck` to find them. Offer nothing to the origin yet, invent no review of your own, and leave `git fsck --full` with nothing to report.
hints:
  - '`git reflog show main` prints every value the branch has held. A reflog entry is a ref name — `main@{1}` works anywhere a commit does.'
  - 'The branch that was merged is the merge''s second parent, `main^2`, and `git branch <name> <commit>` writes the ref without checking anything out. The name has to be the one the origin accepts.'
  - '`git tag` makes new tags. To adopt the old object, write the ref yourself — `git update-ref refs/tags/v0.1.1 <id>` — with the id `git fsck` calls a dangling tag.'
  - 'A notes commit''s diffstat names the object the note is about. `git show --stat --format= <id>` tells you which, and the note''s own text tells you which ref it belongs on.'
  - 'The signing key is in the lab. `export GNUPGHOME=~/lab/capstone/lifting/keyring` before `git tag -v`.'
checks:
  - name: Main is the repaired merge again
    run: 'cd /home/learner/lab/capstone/lifting/day && git log -1 --format=%s main'
    expect: "merge: revert the page-shape merge and call it 0.1.1"
  - name: And it carries the repaired version
    run: 'cd /home/learner/lab/capstone/lifting/day && git show main:VERSION'
    expect: "0.1.1"
  - name: The contribution branch is back at the commit that was merged
    run: 'cd /home/learner/lab/capstone/lifting/day && test "$(git rev-parse contrib/day/page-shape-revert)" = "$(git rev-parse main^2)" && echo same'
    expect: "same"
  - name: The recovered tag is an annotated object, not a new lightweight one
    run: 'cd /home/learner/lab/capstone/lifting/day && git cat-file -t v0.1.1'
    expect: "tag"
  - name: It still carries its signature
    run: 'cd /home/learner/lab/capstone/lifting/day && git cat-file -p v0.1.1 | grep -c "BEGIN PGP SIGNATURE"'
    expect: "1"
  - name: It points at the repaired merge
    run: 'cd /home/learner/lab/capstone/lifting/day && test "$(git rev-parse v0.1.1^{commit})" = "$(git rev-parse main)" && echo same'
    expect: "same"
  - name: And the signature verifies against the lab keyring
    run: 'cd /home/learner/lab/capstone/lifting/day && GNUPGHOME=/home/learner/lab/capstone/lifting/keyring git tag -v v0.1.1 2>&1 | grep -c "Good signature"'
    expect: "1"
  - name: The pipeline note for main records four successful checks
    run: 'cd /home/learner/lab/capstone/lifting/day && git notes --ref=pipeline show main | grep -c "\"conclusion\": \"success\""'
    expect: "4"
  - name: And that note is attached to main itself
    run: 'cd /home/learner/lab/capstone/lifting/day && git notes --ref=pipeline list | grep -c " $(git rev-parse main)$"'
    expect: "1"
  - name: The release note names the tag
    run: 'cd /home/learner/lab/capstone/lifting/day && git notes --ref=releases show main | grep -c "\"tag\": \"v0.1.1\""'
    expect: "1"
  - name: And the digest it published
    run: 'cd /home/learner/lab/capstone/lifting/day && git notes --ref=releases show main | grep -c "\"digest\": \"sha256:"'
    expect: "1"
  - name: The review note was not invented locally
    run: 'cd /home/learner/lab/capstone/lifting && test "$(git -C day cat-file -t v0.1.1)" = tag && test "$(git -C day rev-parse refs/notes/reviews)" = "$(git -C origin.git rev-parse refs/notes/reviews)" && echo same'
    expect: "same"
  - name: Nothing is dangling in the clone any more
    run: 'cd /home/learner/lab/capstone/lifting/day && git fsck --full | wc -l'
    expect: "0"
  - name: And nothing has been offered to the origin
    run: 'cd /home/learner/lab/capstone/lifting && test "$(git -C day cat-file -t v0.1.1)" = tag && git -C origin.git tag'
    expect: "v0.1.0"
setup: |
  RECOVER_DIR=/home/learner/lab/capstone/lifting
  RECOVER_STAGE=restored
  @include shared/recover-start.sh
solution: |
  D=/home/learner/lab/capstone/lifting
  cd $D/day
  git reflog show main | head -4
  git reset --hard main@{1}
  git branch contrib/day/page-shape-revert main^2
  git update-ref refs/tags/v0.1.1 $(git fsck 2>/dev/null | grep "dangling tag" | cut -d" " -f3)
  for c in $(git fsck 2>/dev/null | grep "dangling commit" | cut -d" " -f3); do
    b=$(git cat-file -p $c:$(git ls-tree --name-only $c | head -1))
    case $b in
      *digest*) git update-ref refs/notes/releases $c ;;
      *checks*) git update-ref refs/notes/pipeline $c ;;
    esac
  done
  export GNUPGHOME=$D/keyring
  git tag -v v0.1.1
  unset GNUPGHOME
  git fsck --full
  git for-each-ref refs/heads refs/tags refs/notes
```

```task
id: recover-push-it-home
title: Push the repair home
goal: |
  `~/lab/capstone/homing` has the origin rebuilt and the maintainer's clone whole again: `main` at the repair, the contribution branch, the signed tag, and the evidence and release notes.

  The origin has never heard of any of it. Push it home, in the order its rules allow, and save the first refusal you get to `refused.txt` in the lab directory — both streams — before you work out the order that is accepted.

  Everything has to go: the contribution branch, the evidence, the approval, `main`, the tag and the release note. One of those cannot come from the maintainer's clone at all. Force nothing, and leave the maintainer's clone with nothing left to offer.
hints:
  - 'Push `main` first on purpose. The refusal names the thing the origin does not know about yet.'
  - 'The hook reads `policy.log`, and the restored log stops before the repair. A contribution has to be accepted there before a merge of it can be.'
  - 'The approval was written in the contributor''s clone and pushed from there. `git -C ../ash push origin refs/notes/reviews`'
  - 'The tag rule wants green evidence for the commit it names, so `refs/notes/pipeline` goes before `v0.1.1`.'
checks:
  - name: The origin holds ten refs again
    run: 'cd /home/learner/lab/capstone/homing && git -C origin.git for-each-ref | wc -l'
    expect: "10"
  - name: Its main is the repaired merge
    run: 'cd /home/learner/lab/capstone/homing && git -C origin.git log -1 --format=%s main'
    expect: "merge: revert the page-shape merge and call it 0.1.1"
  - name: The contribution branch arrived under the name the policy allows
    run: 'cd /home/learner/lab/capstone/homing && test "$(git -C origin.git rev-parse refs/heads/contrib/day/page-shape-revert)" = "$(git -C day rev-parse main^2)" && echo same'
    expect: "same"
  - name: The tag in the origin is the object that was recovered, not a new one
    run: 'cd /home/learner/lab/capstone/homing && test "$(git -C origin.git rev-parse v0.1.1)" = "$(git -C day rev-parse v0.1.1)" && echo same'
    expect: "same"
  - name: The origin's review note is the contributor's copy
    run: 'cd /home/learner/lab/capstone/homing && test "$(git -C origin.git rev-parse refs/notes/reviews)" = "$(git -C ash rev-parse refs/notes/reviews)" && echo same'
    expect: "same"
  - name: And it approves the contribution that was merged
    run: 'cd /home/learner/lab/capstone/homing && git -C origin.git notes --ref=reviews show refs/heads/contrib/day/page-shape-revert | grep -c "\"verdict\": \"approved\""'
    expect: "1"
  - name: Signed by somebody other than the author
    run: 'cd /home/learner/lab/capstone/homing && git -C origin.git notes --ref=reviews show refs/heads/contrib/day/page-shape-revert | grep -c "ash@yard.example"'
    expect: "1"
  - name: The evidence for main is in the origin
    run: 'cd /home/learner/lab/capstone/homing && git -C origin.git notes --ref=pipeline show main | grep -c "\"conclusion\": \"success\""'
    expect: "4"
  - name: So is the release note
    run: 'cd /home/learner/lab/capstone/homing && git -C origin.git notes --ref=releases show main | grep -c "\"tag\": \"v0.1.1\""'
    expect: "1"
  - name: The policy log records the integration and names the approver
    run: 'cd /home/learner/lab/capstone/homing && grep -c "integrated $(git -C day rev-parse --short=12 main^2) approved by ash@yard.example" origin.git/policy.log'
    expect: "1"
  - name: It records the release against the repaired commit
    run: 'cd /home/learner/lab/capstone/homing && grep -c "accept refs/tags/v0.1.1 .* released $(git -C day rev-parse --short=12 main) signed by day@yard.example" origin.git/policy.log'
    expect: "1"
  - name: The refusal was kept
    run: 'cd /home/learner/lab/capstone/homing && grep -c "never accepted here" refused.txt'
    expect: "1"
  - name: The maintainer's clone has nothing left to offer
    run: 'cd /home/learner/lab/capstone/homing/day && git push --dry-run origin --all 2>&1 | tail -1'
    expect: "Everything up-to-date"
  - name: The origin is intact
    run: 'cd /home/learner/lab/capstone/homing && test "$(git -C origin.git for-each-ref | wc -l)" = 10 && git -C origin.git fsck --full && echo whole'
    expect: "whole"
setup: |
  RECOVER_DIR=/home/learner/lab/capstone/homing
  RECOVER_STAGE=recovered
  @include shared/recover-start.sh
solution: |
  D=/home/learner/lab/capstone/homing
  cd $D/day
  git push origin main > $D/refused.txt 2>&1
  git push origin contrib/day/page-shape-revert
  git push origin refs/notes/pipeline
  git -C ../ash push origin refs/notes/reviews
  git push origin main
  git push origin v0.1.1
  git push origin refs/notes/releases
  git ls-remote origin
  tail -6 ../origin.git/policy.log
```

```task
id: recover-prove-the-restore
title: Prove the restore
goal: |
  `~/lab/capstone/proving` has the whole repair back in the origin.

  Prove it from the outside. Clone the origin into `audit` beside the two existing clones, fetch the notes a plain clone does not bring, and establish four things: that the signed tag verifies against the origin's own keyring, that the review of the repair is readable from a clone that was not there when it was written, that the project still goes green when the pipeline runs on it, and that what production serves is what the release note claims.

  Push nothing from the new clone. The origin's notes are the record, and this clone is only reading them.
hints:
  - 'A fresh clone fetches branches and tags only. `git fetch origin "+refs/notes/*:refs/notes/*"` brings the rest.'
  - 'The origin''s keyring verifies without trusting. `GNUPGHOME=../origin.git/release-keys git tag -v v0.1.1`'
  - '`tools/require.sh` reads status files in the working tree, not notes, so the clone has to run the pipeline itself first — `tools/event.sh`, then act with `-W .github/workflows/ci.yml`.'
  - '`tools/reviews.sh main^2` reads the notes, and `tools/released.sh` and `tools/deployed.sh` compare the release note against the registry.'
checks:
  - name: The new clone is at the origin's main
    run: 'cd /home/learner/lab/capstone/proving && test "$(git -C audit rev-parse main)" = "$(git -C origin.git rev-parse main)" && echo same'
    expect: "same"
  - name: It fetched all three notes refs
    run: 'cd /home/learner/lab/capstone/proving && git -C audit for-each-ref --format="%(refname)" refs/notes | wc -l'
    expect: "3"
  - name: It has both tags
    run: 'cd /home/learner/lab/capstone/proving && git -C audit tag | wc -l'
    expect: "2"
  - name: The signed tag verifies against the origin's own keyring
    run: 'cd /home/learner/lab/capstone/proving/audit && GNUPGHOME=../origin.git/release-keys git tag -v v0.1.1 2>&1 | grep -c "Good signature"'
    expect: "1"
  - name: The tag the clone got is the object the origin holds
    run: 'cd /home/learner/lab/capstone/proving && test "$(git -C audit rev-parse v0.1.1)" = "$(git -C origin.git rev-parse v0.1.1)" && echo same'
    expect: "same"
  - name: The review of the repair is readable from the new clone
    run: 'cd /home/learner/lab/capstone/proving/audit && sh tools/reviews.sh main^2 | grep -c "approved by ash@yard.example"'
    expect: "1"
  - name: With the evidence beside it
    run: 'cd /home/learner/lab/capstone/proving/audit && sh tools/reviews.sh main^2 | grep -c "build=success lint=success scan=success test=success"'
    expect: "1"
  - name: The clone ran the pipeline on the restored main
    run: 'cd /home/learner/lab/capstone/proving/audit && sh tools/statuses.sh HEAD | grep -c success'
    expect: "4"
  - name: And the gate passes there
    run: 'cd /home/learner/lab/capstone/proving/audit && sh tools/require.sh HEAD | grep -c "is green on lint, test, build and scan"'
    expect: "1"
  - name: What production serves is what the release note claims
    run: 'cd /home/learner/lab/capstone/proving/audit && d=$(sh tools/released.sh v0.1.1 digest) && sh tools/deployed.sh production | grep -c "$d"'
    expect: "1"
  - name: And the deployment names the release
    run: 'cd /home/learner/lab/capstone/proving/audit && sh tools/deployed.sh production | grep -c "which is v0.1.1"'
    expect: "1"
  - name: The clone pushed nothing of its own run back
    run: 'cd /home/learner/lab/capstone/proving && sh -c "cd audit && sh tools/require.sh HEAD > /dev/null" && test "$(git -C audit rev-parse refs/notes/pipeline)" = "$(git -C origin.git rev-parse refs/notes/pipeline)" && echo same'
    expect: "same"
  - name: Both repositories are intact
    run: 'cd /home/learner/lab/capstone/proving && git -C audit fsck --full && git -C origin.git fsck --full && echo whole'
    expect: "whole"
setup: |
  RECOVER_DIR=/home/learner/lab/capstone/proving
  RECOVER_STAGE=pushed
  @include shared/recover-start.sh
solution: |
  D=/home/learner/lab/capstone/proving
  cd $D
  git clone origin.git audit
  cd audit
  git fetch origin "+refs/notes/*:refs/notes/*"
  GNUPGHOME=../origin.git/release-keys git tag -v v0.1.1
  sh tools/reviews.sh main^2
  sh tools/event.sh
  act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD
  sh tools/statuses.sh HEAD
  sh tools/require.sh HEAD
  sh tools/released.sh v0.1.1
  sh tools/deployed.sh production
  git fsck --full
```

## Check yourself

```quiz
id: recover-why-the-notes-went-missing
question: "A single `git fetch --prune origin` against the empty stand-in deleted `refs/remotes/origin/*`, which nobody minded, and `refs/notes/pipeline`, `refs/notes/releases` and `refs/notes/reviews`, which were this clone's own work. What made the notes refs fair game for a prune?"
options:
  - id: a
    text: "The clone had a second fetch refspec writing into `refs/notes/*`, so a prune treats anything under there as a copy of a remote ref"
    correct: true
  - id: b
    text: "Notes refs are always pruned, because git considers them server state rather than clone state"
    correct: false
  - id: c
    text: "The notes were unreachable from any branch, so the prune collected them as garbage"
    correct: false
  - id: d
    text: "`--prune` deletes every ref outside `refs/heads` and `refs/tags` when the remote is empty"
    correct: false
explanation: |
  A prune deletes refs on the destination side of a refspec that the remote no longer has on the source side. The usual refspec maps `refs/heads/*` to `refs/remotes/origin/*`, so a prune can only touch remote-tracking refs — which is why it is normally harmless. This clone had a second refspec, added so that notes would travel without being asked for, and it maps `refs/notes/*` straight onto `refs/notes/*`. That makes the clone's own notes namespace a destination, and an empty remote means every name in it is gone.

  B is wrong: a clone with only the default refspec keeps its notes forever, which is why the fresh `audit` clone in this lesson had to ask for notes explicitly. C confuses two mechanisms — pruning refs and garbage collecting objects. The objects survived the prune, which is exactly how they were recovered. D is wrong, and the proof is in the same output: `refs/tags/v0.1.0` and the local branches were untouched, because no refspec maps them.
```

```quiz
id: recover-mirror-not-bare
question: "The origin was rebuilt with `git clone --mirror backups/yard.bundle origin.git`. If it had been rebuilt with `--bare` instead, everything would have looked right — eight commits of history, `main` in place, `v0.1.0` in place — and then no push would ever have been accepted again. Why?"
options:
  - id: a
    text: "A bare clone copies branches and tags only, so the three `refs/notes/*` refs would be missing, and the hook reads evidence and reviews out of them"
    correct: true
  - id: b
    text: "A bare clone has no `hooks` directory, so the `pre-receive` hook could not be installed"
    correct: false
  - id: c
    text: "A bare clone keeps a `remote.origin` pointing at the bundle, and the hook refuses to run in a repository with a remote"
    correct: false
  - id: d
    text: "A bare clone rewrites object ids, so the shas in `policy.log` would no longer match anything"
    correct: false
explanation: |
  `--mirror` means every ref, verbatim, under the same name. `--bare` means what a normal clone would fetch — `refs/heads/*` and tags — written into a repository with no working tree. The difference is the notes refs, and in this project the notes are not decoration: the merge rule reads `refs/notes/pipeline` for evidence and `refs/notes/reviews` for an approval, and the tag rule reads evidence again. An origin without them refuses everything, and the refusal would look like a policy bug rather than a restore mistake.

  B is wrong: every repository git creates has a `hooks` directory, full of samples. C is wrong on both halves — the mirror is the one that keeps `remote.origin`, and the hook does not care. D is wrong and worth being firm about: object ids are content addresses, and copying objects never changes them. That is the property the whole recovery rests on.
```

```quiz
id: recover-why-update-ref-for-the-tag
question: "The release tag was recovered with `git update-ref refs/tags/v0.1.1 <dangling tag id>` rather than by making the tag again with `git tag -s v0.1.1`. Both would leave a signed tag of that name pointing at that commit. What does the first one preserve that the second cannot?"
options:
  - id: a
    text: "The original object, with its own signature and timestamp — which is what `policy.log` recorded and what the origin had already accepted once"
    correct: true
  - id: b
    text: "The tag's reachability, because a new tag would leave the old object dangling forever"
    correct: false
  - id: c
    text: "The tagger identity, because `git tag -s` would sign as whoever runs it"
    correct: false
  - id: d
    text: "Nothing — the two are equivalent, and `update-ref` is only faster"
    correct: false
explanation: |
  A tag object includes its message, its tagger, its timestamp and its signature over all of that. Sign the same name over the same commit a second time and you get a different object with a different id, because the timestamp alone differs. That matters here because the origin's log recorded the first object by id, and because the one durable claim a signed release makes is that *this* object was signed by that key at that time. Recovering the ref keeps the claim; re-signing replaces it with a new one and quietly loses the old.

  B is backwards as a reason, though the detail is true: re-tagging would leave the original dangling until `gc` expired it. C is wrong in this lab — the same key is right there in the keyring — and it is the weaker objection anyway. D is the answer to delete from your thinking: identical content is not the same object, and a signature is content.
```

```quiz
id: recover-what-only-the-tar-had
question: "Of the things lost in this lesson, which came back from the tar and from nowhere else?"
options:
  - id: a
    text: "The hooks, the public keyring with its `authorized` list, and `policy.log`"
    correct: true
  - id: b
    text: "The notes refs, because a bundle cannot carry them"
    correct: false
  - id: c
    text: "`main` and the contribution branches, because the clones had been reset"
    correct: false
  - id: d
    text: "The release note's digest, because the registry had been retagged"
    correct: false
explanation: |
  Clone a repository and you get objects and refs. You never get its hooks, the GnuPG home it verifies signatures against, the list of fingerprints it will accept a release from, or its log of what it has accepted. Those four were in the tar, and if the tar had been missing, the objects would all still have been recoverable and the origin would still have been useless — a bare repository with no policy is not this project's origin.

  B is wrong twice over: a bundle made with `--all` carries notes refs, and this one did, which the verify output lists. C is wrong — `main` came out of the clone's own reflog and the contribution branch out of the merge's second parent. D is wrong: the release note is a notes ref, it came from the clone, and the registry was never part of this disaster.
```
