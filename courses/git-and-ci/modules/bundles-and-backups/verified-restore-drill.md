---
id: verified-restore-drill
title: "Verified restoration after total loss"
summary: "The server, its submodule source and every working copy are gone, and all that is left is last night's backup set. This lesson rebuilds the server from a bundle, restores the settings, the hook and the description that no bundle carries, brings back the submodule source and the LFS objects, and then proves the result by cloning it offline and pushing to it."
minutes: 110
objectives:
  - "Read a backup set and say which piece restores which part of a repository"
  - "Rebuild a bare server from a bundle with `git clone --mirror` and compare its refs against a manifest taken at backup time"
  - "Run `git fsck --full` on the restored repository and say what it proves"
  - "Restore local config from a key list, and explain why the restored repository's `origin` has to go"
  - "Put back the hook and the description, with the executable bit"
  - "Restore a submodule's source repository so a relative submodule url resolves again"
  - "Clone the restored server offline with `--recurse-submodules` and verify the submodule checkout"
  - "Restore LFS objects into a clone and turn a pointer back into content with `git lfs checkout`"
  - "Finish a drill by proving the restored server enforces policy: a push that is logged, and a force-push that is refused"
sources:
  - title: "git-fsck(1)"
    url: https://git-scm.com/docs/git-fsck
  - title: "git-clone(1), --recurse-submodules"
    url: https://git-scm.com/docs/git-clone#Documentation/git-clone.txt---recurse-submodulesltpathspecgt
  - title: "git-lfs-checkout(1)"
    url: https://github.com/git-lfs/git-lfs/blob/main/docs/man/git-lfs-checkout.adoc
resources:
  - title: "git-config(1), receive.denyNonFastForwards"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-receivedenyNonFastForwards
    kind: reference
    note: "The setting the drill ends by proving: a restored server that has forgotten it accepts a rewind."
  - title: "gitsubmodules(7)"
    url: https://git-scm.com/docs/gitsubmodules
    kind: reference
    note: "How a relative submodule url is resolved against the superproject's url, which is why the layout of a restore matters."
---

## What is left

```console runnable
$ ls
backup

$ find backup -type f | sort
backup/config.txt
backup/dep.bundle
backup/description
backup/history.bundle
backup/hooks/pre-receive
backup/lfs/objects/a9/3c/a93cefb9636396c4eb9d97c57361a0ae0c227e91121ff1ff6d966bde268ffcb1
backup/manifest.txt

$ cat backup/manifest.txt
1eb2620e1ee6c35d8ac05fddbd67c0180ce5c3d7 refs/heads/main
dd20f1241ce639fb34b151c2db20e2f00cbe5cbb refs/notes/commits
ce3bd909d7554bf1c3306badbb48c7a1c3db0419 refs/tags/v1

$ cat backup/config.txt
core.logallrefupdates=true
receive.denynonfastforwards=true
gc.auto=0

$ cat backup/description; cat backup/hooks/pre-receive
The yard, canonical copy
#!/bin/sh
printf "yard: every push is logged\n"

$ wc -c backup/history.bundle backup/dep.bundle
1990 backup/history.bundle
 343 backup/dep.bundle
2333 total

$ du -sk backup/lfs/objects
208	backup/lfs/objects
```

A drill starts from what you actually have. The lab holds one directory, `backup`, taken the night before the loss, and seven files in it:

- `history.bundle` is a complete bundle of the server — every object, every ref;
- `dep.bundle` is the same for the submodule's own repository, which is a separate repository and therefore a separate backup;
- `manifest.txt` records what the refs were at backup time: three of them, a branch, a notes ref and a tag;
- `config.txt` holds the three local settings somebody chose deliberately, one per line in `key=value` form. The format is `git config list` output, which is what makes it cheap to take and cheap to restore;
- `description` and `hooks/pre-receive` are the two files on the server that are not config and not objects;
- under `lfs/objects` is one file, named for its own hash and stored in the two-level fan-out LFS uses. Two hundred and eight kilobytes of it, which is the large file the pointer in the history refers to.

Nothing here is a Git repository. There is no `srv.git`, no `dep.git`, no working copy, and nowhere to clone from. Every command below builds something out of that directory.

## Rebuilding the history

```console runnable
$ git clone --mirror backup/history.bundle srv.git
Cloning into bare repository 'srv.git'...

$ git -C srv.git for-each-ref --format="%(objectname) %(refname)" > restored.txt; diff backup/manifest.txt restored.txt && print identical
identical

$ git -C srv.git fsck --full; print "status $?"
status 0

$ git -C srv.git log --oneline -1
1eb2620 work: a large file through LFS
```

`git clone --mirror` on the bundle is the first step, and the reason is the lesson before this one: an ordinary clone's refspec would have dropped `refs/notes/commits` without saying so. The restored repository is bare, has all three refs, and sits at the same commit the manifest names.

Then two verifications, and they are different in kind:

- `diff backup/manifest.txt restored.txt` compares the restored ref list against the one recorded at backup time, and says `identical`. That is a *completeness* check: nothing is missing and nothing has drifted;
- `git fsck --full` walks every object reachable from every ref, plus the loose and packed object stores, and exits 0 with nothing to say. That is a *consistency* check: every object a ref points at is present and every object hashes to its own name. [[maintenance-and-integrity]] is the module for the rest of what it reports.

Both matter, and neither covers the other. A bundle restored from a truncated file would fail `fsck`. A bundle made from a repository that had already lost a branch would pass `fsck` and fail the manifest comparison. The manifest costs one line in the backup script, and this is what it buys.

## The settings

```console runnable
$ git -C srv.git config list --local
core.repositoryformatversion=0
core.filemode=true
core.bare=true
remote.origin.url=/home/learner/lab/bundles-and-backups/restore/backup/history.bundle
remote.origin.tagopt=--no-tags
remote.origin.fetch=+refs/*:refs/*
remote.origin.mirror=true

$ while IFS= read -r line; do git -C srv.git config set "${line%%=*}" "${line#*=}"; done < backup/config.txt

$ git -C srv.git remote remove origin
Note: A branch outside the refs/remotes/ hierarchy was not removed;
to delete it, use:
  git branch -d main

$ git -C srv.git config list --local
core.repositoryformatversion=0
core.filemode=true
core.bare=true
core.logallrefupdates=true
receive.denynonfastforwards=true
gc.auto=0

$ cp backup/description srv.git/description; cp backup/hooks/pre-receive srv.git/hooks/pre-receive; chmod +x srv.git/hooks/pre-receive

$ cat srv.git/description; ls -l srv.git/hooks/pre-receive | cut -c1-10
The yard, canonical copy
-rwxr-xr-x
```

Look at the config the restore starts with. `core.bare` is right, and then there are four `remote.origin.*` keys that describe the bundle file: a mirror clone records where it came from, and where it came from was a backup. If you left that in place, a later `git fetch` on the server would try to read a bundle that is no longer there, and `git remote` output would name a path nobody should be relying on.

The restore is three steps, one per kind of state:

- the config loop reads `key=value` a line at a time and calls `git config set` for each. Shell parameter expansion does the splitting: `${line%%=*}` is everything before the first `=`, and `${line#*=}` is everything after it;
- `git remote remove origin` drops the bundle. It prints a note worth reading: *A branch outside the refs/remotes/ hierarchy was not removed*. That is the mirror refspec talking. Because `+refs/*:refs/*` mapped the remote's `refs/heads/main` onto the local `refs/heads/main`, Git counts `main` as a ref belonging to that remote and will not quietly delete a branch while removing a remote. It is being careful, and it is right to be — the branch is the restore;
- the two files are copied back, and `chmod +x` on the hook is not optional. A `pre-receive` without the executable bit is not run and does not complain. A backup that stores hooks in a tar keeps the mode for you; one that stores them in a Git repository or an object store usually does not, so the restore has to set it. [[hooks-and-policy]] is the module for what the hook itself can do.

The config after the restore is six lines: the three `core.*` keys the format requires, and the three settings from `config.txt`. No remote, nothing left over.

## The submodule's source

```console runnable
$ git -C srv.git show main:.gitmodules
[submodule "dep"]
	path = dep
	url = ../dep.git

$ git clone --mirror backup/dep.bundle dep.git
Cloning into bare repository 'dep.git'...

$ git -C dep.git log --oneline -1
672eff7 dep: first

$ git -C dep.git for-each-ref --format="%(refname)"
refs/heads/main
```

The superproject's `.gitmodules` names the submodule's url as `../dep.git` — relative to wherever the superproject itself was cloned from. Relative urls are the sane choice for a repository that moves between servers, and they are also the reason a restore has to think about layout: `../dep.git` resolves against the url of `srv.git`, so `dep.git` has to sit beside it. Restore the two repositories into different directories and the clone in the next section fails.

The restore itself is the same one command, and `--mirror` for the same reason, even though this repository has only one ref.

## Cloning the restored server, offline

```console runnable
$ git -c protocol.file.allow=always clone --recurse-submodules srv.git fresh
Cloning into 'fresh'...
done.
Submodule 'dep' (/home/learner/lab/bundles-and-backups/restore/dep.git) registered for path 'dep'
Cloning into '/home/learner/lab/bundles-and-backups/restore/fresh/dep'...
done.
Submodule path 'dep': checked out '672eff73c7bbe96a5c976d0ca238dfecf447eb12'

$ git -C fresh log --oneline
1eb2620 work: a large file through LFS
479c58d work: add the dependency
d903c96 yard: entry 3
c144726 yard: entry 2
ba1f4ae yard: entry 1

$ git -C fresh submodule status
 672eff73c7bbe96a5c976d0ca238dfecf447eb12 dep (heads/main)

$ ls -A fresh/dep
.git
dep.md

$ git -C fresh status --short; print "status $?"
status 0

$ ls -A fresh/.git | grep lfs; print "status $?"
status 1
```

This is the first real test. `git clone --recurse-submodules` against a path on disk, with no network of any kind, and the output narrates the whole sequence: the superproject is cloned, the submodule is registered with the absolute url its relative url resolved to, the submodule is cloned, and its checkout is moved to the commit the superproject records.

`-c protocol.file.allow=always` is there because Git refuses the `file` transport for submodules by default — a restriction from a security advisory, covered in [[submodules-and-vendoring]]. For a restore on a machine where you placed both repositories by hand, allowing it for the one command is the right call.

Then the verifications: five commits, the submodule at the recorded commit with its content on disk, and `git status` clean. The last line is the one to notice — `.git/lfs` does not exist. This clone has no idea the repository uses LFS.

## The content

```console runnable
$ git -C fresh lfs ls-files; wc -c < fresh/blob.bin
a93cefb963 - blob.bin
131

$ ls -A fresh/.git | grep lfs
lfs

$ git -C fresh lfs install --local
Updated Git hooks.
Git LFS initialized.

$ cp -a backup/lfs/objects fresh/.git/lfs/

$ find fresh/.git/lfs/objects -type f
fresh/.git/lfs/objects/a9/3c/a93cefb9636396c4eb9d97c57361a0ae0c227e91121ff1ff6d966bde268ffcb1

$ git -C fresh lfs ls-files
a93cefb963 - blob.bin

$ git -C fresh lfs checkout
Checking out LFS objects: 100% (1/1), 200 KB | 0 B/s, done.

$ git -C fresh lfs ls-files; wc -c < fresh/blob.bin
a93cefb963 * blob.bin
200000

$ head -c 20 fresh/blob.bin
yard
yard
yard
yard

$ git -C fresh status --short; print "status $?"
status 0

$ git -C fresh lfs fsck; print "status $?"
Git LFS fsck OK
status 0
```

`git lfs ls-files` works anyway, because the pointer and the `.gitattributes` entry are committed like any other file, and it reports what the working copy actually holds: `a93cefb963 - blob.bin`, a hundred and thirty-one bytes on disk. The manual is precise about the marker — *an asterisk (\*) after the OID indicates a full object, a minus (-) indicates an LFS pointer* — and running any `git lfs` command is also what creates the empty `.git/lfs` directory.

The restore is three steps:

- `git lfs install --local` writes the four `filter.lfs.*` keys and the four hooks into this clone only. Without the filters, nothing would ever replace a pointer with content;
- the store is copied in. The fan-out path under `.git/lfs/objects` is part of the format, so a `cp -a` of the backed-up directory lands every object where LFS will look for it;
- `git lfs checkout` reads the working copy's pointers, finds the objects in the local store, and writes the content over them. Two hundred thousand bytes, `yard` repeated, and `git status` still clean, because the content is what the pointer always meant.

Note what the middle step did not do on its own: after the copy, `git lfs ls-files` still printed a minus. Objects in the store and content in the working copy are two different things, and only the checkout bridges them. `git lfs fsck` is the store's own check — it hashes what is there against the pointers it should match, and says `Git LFS fsck OK`.

If the LFS backup had been lost, this is where the drill would stop. The history would be perfect and `blob.bin` would be three lines of metadata forever. There is no reconstructing an LFS object from a repository that only ever held its pointer, which is the reason [[monorepo-operations]] treats the LFS store as a second thing to back up.

## The ref the clone did not take

```console runnable
$ git -C fresh for-each-ref --format="%(refname)"
refs/heads/main
refs/remotes/origin/HEAD
refs/remotes/origin/main
refs/tags/v1

$ git -C fresh fetch origin "refs/notes/*:refs/notes/*"
From /home/learner/lab/bundles-and-backups/restore/srv
 * [new ref]         refs/notes/commits -> refs/notes/commits

$ git -C fresh notes show main~2
checked by hand

$ git -C srv.git notes list
c5c80d1c8e7e69f1d47f080a7d17a5a20c563cb7 d903c96e7b6a1e7eb530c88ca9f59dba2cab2014
```

The fresh clone has four refs and none of them is the notes ref, for the refspec reason this module keeps returning to. The server has it — `git notes list` in `srv.git` shows one note attached to the third entry — so a clone can ask for it explicitly, and `refs/notes/*:refs/notes/*` is that request. After the fetch, `git notes show` finds the note on `main~2`.

Worth writing into a restore procedure if your project uses notes, replace refs or any other hierarchy of its own: the server has them, a clone does not ask for them, and nobody notices until somebody goes looking for a review comment that is still exactly where it was.

## Proving the policy

```console runnable
$ git -C fresh config set user.name Fresh; git -C fresh config set user.email fresh@example.invalid

$ printf "after the restore\n" > fresh/after.md; git -C fresh add after.md

$ GIT_AUTHOR_DATE="2026-09-10T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-10T07:00:00+00:00" git -C fresh commit -q -m "fresh: after the restore"

$ git -C fresh push origin main; print "status $?"
remote: yard: every push is logged
To /home/learner/lab/bundles-and-backups/restore/srv.git
   1eb2620..5962b46  main -> main
status 0

$ git -C srv.git reflog show main
5962b46 main@{0}: push

$ git -C fresh push --force origin HEAD~1:main; print "status $?"
remote: yard: every push is logged
remote: error: denying non-fast-forward refs/heads/main (you should pull first)
To /home/learner/lab/bundles-and-backups/restore/srv.git
 ! [remote rejected] HEAD~1 -> main (non-fast-forward)
error: failed to push some refs to '/home/learner/lab/bundles-and-backups/restore/srv.git'
status 1

$ git -C srv.git log --oneline -1
5962b46 fresh: after the restore

$ git -C srv.git fsck --full; print "status $?"
status 0
```

A restore is not finished when the history is back. It is finished when the server behaves like the server.

Two pushes prove it. The first is an ordinary fast-forward: the hook fires — `remote: yard: every push is logged` — the ref moves, and the server's reflog has an entry again, because `core.logAllRefUpdates` came back from `config.txt`. The second is a deliberate rewind, `HEAD~1` forced onto `main`, and the server refuses it: *denying non-fast-forward refs/heads/main*, the ref does not move, and `git push` exits 1. That is `receive.denyNonFastForwards`, doing the job somebody configured it to do before the machine died.

Run `git fsck --full` once more at the end, after the pushes, and the drill is done.

## How much the check checked

```console runnable
$ MANWIDTH=78 git help fsck 2>/dev/null | col -bx | sed -n "/^       --full$/,+8p"
       --full
           Check not just objects in GIT_OBJECT_DIRECTORY ($GIT_DIR/objects),
           but also the ones found in alternate object pools listed in
           GIT_ALTERNATE_OBJECT_DIRECTORIES or
           $GIT_DIR/objects/info/alternates, and in packed Git archives found
           in $GIT_DIR/objects/pack and corresponding pack subdirectories in
           alternate object pools. This is now default; you can turn it off
           with --no-full.


$ MANWIDTH=78 git help fsck 2>/dev/null | col -bx | sed -n "/^       --connectivity-only$/,+8p"
       --connectivity-only
           Check only the connectivity of reachable objects, making sure that
           any objects referenced by a reachable tag, commit, or tree are
           present. This speeds up the operation by avoiding reading blobs
           entirely (though it does still check that referenced blobs exist).
           This will detect corruption in commits and trees, but not do any
           semantic checks (e.g., for format errors). Corruption in blob
           objects will not be detected at all.


$ MANWIDTH=78 git help fsck 2>/dev/null | col -bx | sed -n "/^       --strict$/,+6p"
       --strict
           Enable more strict checking, namely to catch a file mode recorded
           with g+w bit set, which was created by older versions of Git.
           Existing repositories, including the Linux kernel, Git itself, and
           sparse repository have old objects that trigger this check, but it
           is recommended to check new projects with this flag.


$ git -C srv.git fsck --strict; print "status $?"
status 0

$ git -C srv.git count-objects -v
count: 3
size: 12
in-pack: 20
packs: 1
size-pack: 3
prune-packable: 0
garbage: 0
size-garbage: 0

$ git -C srv.git rev-list --all --count; git -C srv.git cat-file --batch-check --batch-all-objects | wc -l
7
23

$ git -C fresh fsck --connectivity-only; print "status $?"
status 0
```

Three option descriptions, and the first one is a correction. `--full` *is* the default in this Git — the manual says so in the entry itself, and offers `--no-full` for turning it off. Writing it out is harmless and says what you meant, but it is not what makes the check thorough. What it adds, when it is not already on, is the alternate object pools and the packs inside them.

The two options that genuinely change the depth of the check are worth knowing before a drill:

- `--connectivity-only` is the fast version. It confirms that everything reachable from a tag, a commit or a tree is present, without reading blob contents — so a corrupted blob passes. On a huge repository that is the difference between minutes and an hour, and for a restore drill it is the wrong trade: the blobs are the thing you are restoring;
- `--strict` adds a check for an old file mode that ancient versions of Git wrote, and the manual recommends it for new projects. On the restored server it passes with nothing to say.

Then the arithmetic, which is its own kind of verification. `git count-objects -v` shows three loose objects and twenty in a single pack: the twenty came out of the bundle, and the three are exactly the commit, tree and blob the push in the previous section added. `git rev-list --all --count` says seven commits are reachable, and `git cat-file --batch-check --batch-all-objects` counts twenty-three objects in the database, which is the twenty plus the three. Nothing is left over and nothing is missing, and the `--connectivity-only` run on the clone finishes instantly for the reason the manual gave.

## The drill, as a list

Everything above in the order a restore procedure should have it written down:

1. restore the history with `git clone --mirror <bundle> srv.git`, and any other repository the project depends on — submodules have their own backups;
2. compare the refs against the manifest, and run `git fsck --full`;
3. restore the local config from the key list, then remove the `origin` the mirror clone invented;
4. restore the hooks with their modes, and the description;
5. check the layout a relative submodule url needs, then clone the server offline with `--recurse-submodules`;
6. restore the LFS store into the clone, `git lfs install --local`, `git lfs checkout`, `git lfs fsck`;
7. fetch the ref hierarchies a clone does not ask for — notes, replace refs, anything of your own;
8. push once to prove the hooks, and force-push once to prove the refusals;
9. write down what was *not* restored: the reflogs from before the backup, any stash anybody had, every untracked file. [[undo-and-recovery]] cannot help with work that was never committed anywhere.

The part people skip is step 8, and it is the only step that tests the half of a server that is not history.

```task
id: vrd-restore-the-history
title: Rebuild the server from the bundle
goal: |
  `~/lab/bundles-and-backups/attempt` holds nothing but `backup`, last night's backup set. `backup/history.bundle` is a complete bundle of the server and `backup/manifest.txt` is the ref listing taken at the same moment.

  Rebuild the bare server as `srv.git` in the lab directory, in the way that keeps every ref hierarchy, and leave no trace of the backup file in its config. Then write one file:

  - `verdict.txt`: the single word `identical` if the restored repository's ref listing, in the same `<objectname> <refname>` format as the manifest, matches `backup/manifest.txt` exactly.

  Leave `srv.git` in place; the checks run against it.
hints:
  - 'An ordinary clone would drop `refs/notes/commits`; the mirror clone keeps every hierarchy.'
  - '`git -C srv.git for-each-ref --format="%(objectname) %(refname)"` is the format the manifest was written in.'
  - '`diff` two files, send its output to `/dev/null`, and test its exit status to decide what to write.'
  - 'A mirror clone records the thing it cloned from as `origin`. Here that is a bundle file, so the restored server should not keep it.'
checks:
  - name: Every ref came back, in the manifest's own terms
    run: "cd /home/learner/lab/bundles-and-backups/attempt && cat verdict.txt"
    expect: "identical"
  - name: The three refs are there
    run: "cd /home/learner/lab/bundles-and-backups/attempt && git -C srv.git for-each-ref --format=\"%(refname)\" | xargs"
    expect: "refs/heads/main refs/notes/commits refs/tags/v1"
  - name: Every object is present and consistent
    run: "cd /home/learner/lab/bundles-and-backups/attempt && git -C srv.git fsck --full && echo clean"
    expect: "clean"
  - name: And the backup file is not the server's remote
    run: "cd /home/learner/lab/bundles-and-backups/attempt && git -C srv.git config get remote.origin.url; echo \"status $?\""
    expect: "status 1"
setup: |
  DRILL_DIR=/home/learner/lab/bundles-and-backups/attempt
  @include shared/drill-start.sh
solution: |
  cd ~/lab/bundles-and-backups/attempt
  git clone -q --mirror backup/history.bundle srv.git
  git -C srv.git remote remove origin
  git -C srv.git for-each-ref --format="%(objectname) %(refname)" > restored.txt
  diff backup/manifest.txt restored.txt > /dev/null && printf 'identical\n' > verdict.txt
```

```task
id: vrd-restore-the-settings
title: Put back the half of the server that is not history
goal: |
  `~/lab/bundles-and-backups/policy` holds the same backup set. Rebuild `srv.git` from `backup/history.bundle` as before, then restore the three things a bundle cannot carry:

  - the local settings listed in `backup/config.txt`, one `key=value` per line;
  - the `pre-receive` hook from `backup/hooks/`, executable;
  - the server's own `description`.

  Remove the `origin` the mirror clone invented as well, so that when you are finished the restored repository's local config is exactly six lines: the three `core.*` keys a bare repository has anyway, and the three from the backup.
hints:
  - 'A loop over the file does it: `while IFS= read -r line; do git -C srv.git config set "${line%%=*}" "${line#*=}"; done < backup/config.txt`.'
  - 'Hooks live in `srv.git/hooks/`, and a hook without the executable bit is skipped in silence.'
  - '`git config list --local` is the thing the last check counts, so look at it before you decide you are finished.'
  - 'Nothing here needs `sudo`, and nothing needs to touch `backup`.'
checks:
  - name: The hook is back and executable
    run: "cd /home/learner/lab/bundles-and-backups/policy && test -x srv.git/hooks/pre-receive && echo executable"
    expect: "executable"
  - name: The force-push refusal is back
    run: "cd /home/learner/lab/bundles-and-backups/policy && git -C srv.git config get receive.denyNonFastForwards"
    expect: "true"
  - name: So is the description
    run: "cd /home/learner/lab/bundles-and-backups/policy && head -1 srv.git/description"
    expect: "The yard, canonical copy"
  - name: And the config is six lines, with no remote left over
    run: "cd /home/learner/lab/bundles-and-backups/policy && git -C srv.git config list --local | wc -l"
    expect: "6"
setup: |
  DRILL_DIR=/home/learner/lab/bundles-and-backups/policy
  @include shared/drill-start.sh
solution: |
  cd ~/lab/bundles-and-backups/policy
  git clone -q --mirror backup/history.bundle srv.git
  git -C srv.git remote remove origin
  while IFS= read -r line; do
    git -C srv.git config set "${line%%=*}" "${line#*=}"
  done < backup/config.txt
  cp backup/hooks/pre-receive srv.git/hooks/pre-receive
  chmod +x srv.git/hooks/pre-receive
  cp backup/description srv.git/description
```

```task
id: vrd-offline-clone
title: Prove a fresh clone builds offline
goal: |
  `~/lab/bundles-and-backups/offline` holds the same backup set. The history references a submodule at `dep`, whose `.gitmodules` url is relative.

  Restore both repositories — `srv.git` from `backup/history.bundle` and `dep.git` from `backup/dep.bundle` — into the lab directory, then clone the restored server into `fresh` with its submodule populated, without any network. Leave `fresh` in place.
hints:
  - 'Both restores are mirror clones of a bundle, and the names matter: a relative submodule url resolves against the superproject url.'
  - '`git -C srv.git show main:.gitmodules` tells you what the url is before you choose where to put the submodule source.'
  - 'Git refuses the `file` transport for submodules unless you allow it: `git -c protocol.file.allow=always clone --recurse-submodules ...`.'
  - 'A populated submodule has its own files in `fresh/dep`, not an empty directory.'
checks:
  - name: The superproject came back whole
    run: "cd /home/learner/lab/bundles-and-backups/offline && git -C fresh log --oneline | wc -l"
    expect: "5"
  - name: The submodule is populated from the restored source
    run: "cd /home/learner/lab/bundles-and-backups/offline && git -C fresh/dep log --oneline -1"
    expect: "672eff7 dep: first"
  - name: Its content is on disk
    run: "cd /home/learner/lab/bundles-and-backups/offline && cat fresh/dep/dep.md"
    expect: "the dependency"
  - name: And the relative url resolved to the restored repository
    run: "cd /home/learner/lab/bundles-and-backups/offline && git -C fresh config get submodule.dep.url"
    expect: "/home/learner/lab/bundles-and-backups/offline/dep.git"
setup: |
  DRILL_DIR=/home/learner/lab/bundles-and-backups/offline
  @include shared/drill-start.sh
solution: |
  cd ~/lab/bundles-and-backups/offline
  git clone -q --mirror backup/history.bundle srv.git
  git clone -q --mirror backup/dep.bundle dep.git
  git -c protocol.file.allow=always clone -q --recurse-submodules srv.git fresh
```

```task
id: vrd-restore-the-content
title: Turn the pointer back into the file
goal: |
  `~/lab/bundles-and-backups/pointer` holds the same backup set, including `backup/lfs/objects`, a copy of the LFS object store.

  Restore `srv.git` from `backup/history.bundle`, clone it into `fresh` — the submodule is not needed this time — and then make `fresh/blob.bin` the real two-hundred-thousand-byte file instead of the pointer the history carries. Leave `fresh` in place.
hints:
  - 'A clone of this repository has no LFS configuration at all: `git lfs install --local` writes the filters and hooks into that one clone.'
  - 'The store belongs under `fresh/.git/lfs/`, and `cp -a` keeps the two-level fan-out directories LFS looks the objects up by.'
  - 'Copying the store does not rewrite the working copy; `git lfs checkout` is the command that does.'
  - '`git lfs ls-files` tells you which of the two states you are in: a minus is a pointer, an asterisk is the full object.'
checks:
  - name: The working file is the content
    run: "cd /home/learner/lab/bundles-and-backups/pointer && wc -c < fresh/blob.bin"
    expect: "200000"
  - name: LFS agrees it is a full object
    run: "cd /home/learner/lab/bundles-and-backups/pointer && git -C fresh lfs ls-files"
    expect: "a93cefb963 * blob.bin"
  - name: The restored store is where LFS looks
    run: "cd /home/learner/lab/bundles-and-backups/pointer && find fresh/.git/lfs/objects -type f | wc -l"
    expect: "1"
  - name: And the store checks out against the pointers
    run: "cd /home/learner/lab/bundles-and-backups/pointer && git -C fresh lfs fsck"
    expect: "Git LFS fsck OK"
setup: |
  DRILL_DIR=/home/learner/lab/bundles-and-backups/pointer
  @include shared/drill-start.sh
solution: |
  cd ~/lab/bundles-and-backups/pointer
  git clone -q --mirror backup/history.bundle srv.git
  git clone -q srv.git fresh
  git -C fresh lfs install --local
  cp -a backup/lfs/objects fresh/.git/lfs/
  git -C fresh lfs checkout
```

```quiz
id: vrd-remove-the-origin
question: "A server restored with `git clone --mirror backup/history.bundle srv.git` has four `remote.origin.*` keys in its config. `git remote remove origin` drops them and prints *A branch outside the refs/remotes/ hierarchy was not removed*. What is that note about, and why remove the remote at all?"
options:
  - id: a
    text: "The mirror's refspec `+refs/*:refs/*` makes `refs/heads/main` a ref of that remote, so Git declines to delete the branch while removing the remote. The remote has to go because its url is the backup file, which will not be there next time"
    correct: true
  - id: b
    text: "The note means the removal failed; the keys are still in the config and need editing by hand"
  - id: c
    text: "It means `main` was never restored and has to be recreated with `git branch main`"
  - id: d
    text: "Nothing needs removing: a bare server ignores `remote.origin.url`, and the note is advisory only"
explanation: |
  Removing a remote normally deletes its tracking refs under `refs/remotes/<name>/`, and Git will not extend that to a branch, which is what the mirror refspec has made `main` look like. The branch is the whole point of the restore, so the caution is welcome. The reason to remove the remote is operational: leaving it means the restored server names a bundle in a directory that may be unmounted tomorrow, and anybody reading `git remote -v` on it is told something untrue about where the repository comes from.
```

```quiz
id: vrd-what-fsck-proves
question: "`git fsck --full` on a freshly restored bare repository exits 0 with no output. Which of these does that result establish?"
options:
  - id: a
    text: "That every object reachable from every ref is present and hashes to its own name — and nothing at all about hooks, config, reflogs, LFS objects or submodule repositories"
    correct: true
  - id: b
    text: "That the restore is complete: a repository with a missing branch would fail `fsck`"
  - id: c
    text: "That the backup was taken while nothing was pushing, since a torn copy always passes `fsck`"
  - id: d
    text: "That the working copies cloned from it will have their untracked files back"
explanation: |
  `fsck` is a consistency check over the object database, and it has no opinion about what *should* have been there. A bundle made from a repository that had already lost a branch restores cleanly and passes. That is why the manifest comparison is a separate step: `fsck` answers "is what I have intact?", the manifest answers "do I have what I had?". A torn filesystem copy is the case `fsck` does catch, by naming the ref that points at an absent object.
```

```quiz
id: vrd-marker-and-checkout
question: "In a restored clone, `git lfs ls-files` prints `a93cefb963 - blob.bin`. You copy the backed-up store into `.git/lfs/objects` and run `git lfs ls-files` again: still a minus. What is going on?"
options:
  - id: a
    text: "The marker describes the working copy, not the store: a minus is a pointer and an asterisk is a full object. The objects are in place, and `git lfs checkout` is what writes them over the pointers"
    correct: true
  - id: b
    text: "The copy went to the wrong place; LFS keeps objects in `.git/objects/lfs`"
  - id: c
    text: "The oids in the backup do not match, and `git lfs fsck` would report the mismatch"
  - id: d
    text: "`git lfs ls-files` caches its answer, and the cache clears on the next commit"
explanation: |
  The manual puts it in one sentence: an asterisk after the oid indicates a full object, a minus indicates an LFS pointer. So the marker flips when the file in the working copy is replaced, which is `git lfs checkout`'s job — and that command can only do it if the object is already in the local store or can be fetched from an endpoint. Restoring the store and checking out are two steps, and a drill that stops after the first one leaves every large file as three lines of metadata.
```

```quiz
id: vrd-submodule-layout
question: "The restored history's `.gitmodules` gives the submodule url as `../dep.git`. What does a fresh offline `git clone --recurse-submodules srv.git fresh` need in order to succeed?"
options:
  - id: a
    text: "`dep.git` restored from its own backup, sitting beside `srv.git` so the relative url resolves, and the `file` transport allowed for submodules with `-c protocol.file.allow=always`"
    correct: true
  - id: b
    text: "Nothing extra: the superproject's bundle contains the submodule's objects, since `--all` includes them"
  - id: c
    text: "A `submodule.dep.url` override in the clone's config, because relative submodule urls only work over HTTP"
  - id: d
    text: "`git submodule absorbgitdirs` in the restored server before cloning"
explanation: |
  A gitlink records which commit of another repository the superproject wants, and nothing more: those objects live in that other repository and are backed up separately. The relative url is resolved against the superproject's url, so a restore that puts the two repositories in different directories produces a clone that registers the submodule and then fails to fetch it. The `protocol.file.allow` default of `user` blocks the `file` transport for submodule clones; allowing it for the one command is the usual answer during a restore on a machine where you placed both directories yourself.
```
