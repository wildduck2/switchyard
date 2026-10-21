---
id: backup-scope-and-mirror-hazards
title: "Backup scope and mirror hazards"
summary: "A mirror clone and a complete bundle both carry every object and every ref, and neither carries a hook, a config setting, a reflog, an untracked file, a stash, an LFS object or a submodule's repository. This lesson inventories what each method takes, tears a filesystem copy in half to see what an unquiesced backup looks like, and restores a working copy from a bundle to find out exactly what is missing."
minutes: 105
objectives:
  - "Separate a repository's objects and refs from the state that lives beside them: hooks, local config, the description, reflogs and notes"
  - "Make a mirror clone with `git clone --mirror` and prove which parts of the server it did not copy"
  - "Make a complete bundle with `git bundle create --all` and explain why `--bare` drops the notes ref a `--mirror` restore keeps"
  - "Verify a quiesced filesystem copy with `diff -r` and `git fsck`"
  - "Recognise a torn backup: a ref pointing at an object the copy does not contain, and the `git fsck` output that names it"
  - "Inventory what a working copy holds that no clone of it carries: staged and untracked files, ignored files, a stash, LFS objects and a submodule's own repository"
  - "Restore a working copy from a bundle and find the stash commit sitting in the pack with nothing pointing at it"
  - "Choose a backup method from what the thing being backed up actually holds"
sources:
  - title: "git-clone(1), --mirror"
    url: https://git-scm.com/docs/git-clone#Documentation/git-clone.txt---mirror
  - title: "git-bundle(1)"
    url: https://git-scm.com/docs/git-bundle
  - title: "git-fsck(1)"
    url: https://git-scm.com/docs/git-fsck
resources:
  - title: "git-stash(1)"
    url: https://git-scm.com/docs/git-stash
    kind: reference
    note: "Where `refs/stash` lives and why it is a ref like any other, even though no clone asks for it."
  - title: "Git LFS: installation and hooks"
    url: https://github.com/git-lfs/git-lfs/blob/main/docs/man/git-lfs-install.adoc
    kind: reference
    note: "What `git lfs install --local` writes into a repository, and why a restore does not have it."
---

## What a repository is, beside its objects

```console runnable
$ ls
dep.git
srv.git
work
yard

$ git -C srv.git for-each-ref --format="%(objectname:short) %(refname)"
7addc8f refs/heads/main
0c904f6 refs/heads/rota
df7e68b refs/notes/commits
217b36d refs/tags/v1

$ git -C srv.git reflog show main
7addc8f main@{0}: push

$ cat srv.git/description
The yard, canonical copy

$ cat srv.git/hooks/pre-receive
#!/bin/sh
printf "yard: every push is logged\n"

$ git -C srv.git config list --local
core.repositoryformatversion=0
core.filemode=true
core.bare=true
core.logallrefupdates=true
remote.origin.url=/home/learner/lab/bundles-and-backups/scope/yard
receive.denynonfastforwards=true
gc.auto=0
```

Four refs, one reflog entry, a description, a hook and five lines of local config. None of those five things is an object, and three of them cannot be derived from the objects at all.

Go through them, because the rest of the lesson is about which backup method carries which:

- the four refs are `main`, `rota`, the annotated tag `v1`, and `refs/notes/commits`, which is where `git notes` keeps its commentary. Notes are ordinary objects under an unusual ref;
- the reflog says `main` moved once, by a push. A reflog is a local file under `.git/logs`, written because `core.logAllRefUpdates` is on — bare repositories do not log ref updates unless you ask, and this one asks;
- `description` is the one-line label some hosting front ends display;
- `hooks/pre-receive` is policy. It runs on the server for every push, and the yard's copy announces itself. [[hooks-and-policy]] is the module for what else belongs there;
- the config carries `receive.denyNonFastForwards`, which refuses a force-push, and `gc.auto = 0`, which stops automatic repacking. Both are decisions somebody made deliberately.

A backup that restores the objects and loses the rest leaves you with a repository that *has* the history and has stopped enforcing anything.

## The mirror clone

```console runnable
$ git clone --mirror srv.git mirror.git
Cloning into bare repository 'mirror.git'...
done.

$ git -C srv.git for-each-ref --format="%(objectname) %(refname)" > a.txt; git -C mirror.git for-each-ref --format="%(objectname) %(refname)" > b.txt; diff a.txt b.txt && print identical
identical

$ ls mirror.git/hooks | grep -v sample; print "status $?"
status 1

$ head -1 mirror.git/description
Unnamed repository; edit this file 'description' to name the repository.

$ git -C mirror.git config list --local
core.repositoryformatversion=0
core.filemode=true
core.bare=true
remote.origin.url=/home/learner/lab/bundles-and-backups/scope/srv.git
remote.origin.tagopt=--no-tags
remote.origin.fetch=+refs/*:refs/*
remote.origin.mirror=true

$ git -C mirror.git reflog show main; print "status $?"
status 0
```

`git clone --mirror` is the strongest copy Git itself can make. The ref lists are byte-identical — `diff` on the two listings says so — and that includes `refs/notes/commits`, which an ordinary clone would not have taken. The mirror's own config shows why: `remote.origin.fetch = +refs/*:refs/*` copies every ref in any hierarchy, forced, and `remote.origin.mirror = true` makes a later `git push` write them all back the same way.

Now what it did not bring:

- no hooks. The listing of non-sample hooks is empty, so `grep` found nothing and exited 1. The yard's `pre-receive` is gone, and with it the policy;
- the description is back to the stock sentence Git ships;
- the config is the mirror's own, not the server's. `receive.denyNonFastForwards` and `gc.auto` are absent — the one force-push the server refuses would be accepted here;
- the reflog for `main` is empty. `git reflog show` exits 0 and prints nothing, because the mirror's `main` was created once and has never moved.

This is not a defect. A clone is a conversation about objects and refs over a protocol that has no way to send a shell script, and you would not want a protocol that did — a server that could install hooks on your machine by being cloned is a different and much worse kind of software. It does mean that "we take a mirror every night" and "we can restore the server" are two different claims.

## The complete bundle

```console runnable
$ git -C srv.git bundle create ../srv.bundle --all; print "status $?"
status 0

$ git bundle list-heads srv.bundle
7addc8f92a711746d8599c26452bde790859b12c refs/heads/main
0c904f64794127285fc4da3ef9ca6cdec06cb0ff refs/heads/rota
df7e68bd1c747a17ac79a41070624ebe2273ed6f refs/notes/commits
217b36d75c40f8860f94d93dd815b723002d9ece refs/tags/v1
7addc8f92a711746d8599c26452bde790859b12c HEAD

$ git clone --bare srv.bundle restored.git
Cloning into bare repository 'restored.git'...

$ git -C restored.git for-each-ref --format="%(refname)"
refs/heads/main
refs/heads/rota
refs/tags/v1

$ ls restored.git/hooks | grep -v sample; print "status $?"
status 1

$ git -C restored.git config list --local
core.repositoryformatversion=0
core.filemode=true
core.bare=true
remote.origin.url=/home/learner/lab/bundles-and-backups/scope/srv.bundle

$ git clone -q --mirror srv.bundle rest2.git; git -C rest2.git for-each-ref --format="%(refname)"
refs/heads/main
refs/heads/rota
refs/notes/commits
refs/tags/v1
```

A complete bundle is the same set of objects and refs in a single file, and `git bundle list-heads` shows the same four refs plus `HEAD`. `refs/notes/commits` is in there.

Then watch the restore. `git clone --bare srv.bundle restored.git` produces three refs: `main`, `rota` and `v1`. The notes ref is in the file and is not in the clone. Nothing failed, and nothing warned. The reason is the refspec, not the bundle: a plain clone fetches `refs/heads/*` and tags, and `refs/notes/*` is in neither hierarchy. The second restore proves it — `git clone --mirror srv.bundle rest2.git` takes all four, because its refspec is `+refs/*:refs/*`.

That is the single most useful habit in this lesson. **Restore a bundle you intend as a backup with `--mirror`, not `--bare`.** The two commands differ by one word and by every ref outside the two hierarchies a normal clone cares about: notes, replace refs, stashes, remote-tracking refs, anything a tool of your own invented.

The restored repository's config is four lines and no hooks — the same losses as the mirror clone, for the same reason. A bundle is a pack and a ref list in a file; there is nowhere in the format for a hook to live.

## The filesystem copy

```console runnable
$ cp -a srv.git fscopy.git

$ diff -r srv.git fscopy.git && print identical
identical

$ ls -l fscopy.git/hooks/pre-receive | cut -c1-10
-rwxr-xr-x

$ git -C fscopy.git config get receive.denyNonFastForwards
true

$ head -1 fscopy.git/description
The yard, canonical copy

$ git -C fscopy.git reflog show main
7addc8f main@{0}: push

$ git -C fscopy.git fsck; print "status $?"
status 0
```

`cp -a` is the only method so far that copies the repository rather than its contents. `diff -r` reports no differences at all, the hook is still executable, `receive.denyNonFastForwards` is still true, the description is the yard's, the reflog still remembers the push, and `git fsck` is quiet and exits 0.

So the filesystem copy wins on scope, and it is the method every other part of this module exists to work around, because of the sentence it comes with: the repository must not change while you are copying it. A tar of a live server, an rsync of a repository somebody is pushing to, a volume snapshot taken while `git gc` is halfway through writing a pack — each of those can produce a directory that passes a visual inspection and is not a repository.

## A torn copy

```console runnable
$ cp -a srv.git torn.git

$ printf "entry 6\n" > yard/entry6.md; git -C yard add entry6.md

$ GIT_AUTHOR_DATE="2026-09-07T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-07T07:00:00+00:00" git -C yard commit -q -m "yard: entry 6"; git -C yard push ../srv.git main
remote: yard: every push is logged
To ../srv.git
   7addc8f..67299fe  main -> main

$ cp -a srv.git/refs torn.git/

$ git -C torn.git rev-parse main
67299fe71649b3858ca375c756d12422cc5a2055

$ git -C torn.git log --oneline -1; print "status $?"
fatal: bad object HEAD
status 128

$ git -C torn.git fsck; print "status $?"
error: refs/heads/main: invalid sha1 pointer 67299fe71649b3858ca375c756d12422cc5a2055
error: HEAD: invalid sha1 pointer 67299fe71649b3858ca375c756d12422cc5a2055
status 2
```

This is the failure, built deliberately. `torn.git` is a copy taken before the push. The push then lands on `srv.git`, moving `main` from `7addc8f` to `67299fe`, and the hook announces it. Copying `refs` over the torn directory afterwards simulates the ordinary shape of an unquiesced backup — the backup read some parts of the tree before a write and some parts after.

The result is a repository whose ref points at an object it does not have. `git rev-parse main` answers happily with `67299fe`, because resolving a ref only reads a file. `git log` fails with `fatal: bad object HEAD` and exits 128. `git fsck` names both the broken ref and the broken `HEAD`, and exits 2.

Three things to take from it:

- the damage is silent until something reads an object. A monitoring check that runs `git rev-parse` or lists refs will pass on this repository;
- the direction matters. Refs copied *after* objects give you a ref pointing at a missing object, which is what happened here; objects copied after refs give you unreferenced objects, which is harmless and gets swept up by the next `gc`. You do not get to choose the order a backup tool reads a directory in;
- `git fsck` is the test. It is the only command in this lesson that reads every object a ref points at and tells you when one is absent. [[maintenance-and-integrity]] is the module for what else it checks and how long it takes on a large repository.

The quiesced version of the same copy is the `fscopy.git` above: nothing was pushing, `diff -r` matched, `fsck` passed.

## Everything a working copy holds

```console runnable
$ git -C work status --short
M  entry1.md
?? notes.txt

$ git -C work status --short --ignored
M  entry1.md
?? notes.txt
!! build/

$ git -C work stash list
stash@{0}: On main: work in progress

$ git -C work submodule status
 672eff73c7bbe96a5c976d0ca238dfecf447eb12 dep (heads/main)

$ git -C work lfs ls-files
a93cefb963 * blob.bin

$ du -sk work/.git/lfs/objects
208	work/.git/lfs/objects

$ git -C work for-each-ref --format="%(refname)"
refs/heads/main
refs/remotes/origin/HEAD
refs/remotes/origin/main
refs/remotes/origin/rota
refs/stash
refs/tags/v1

$ ls work/.git/hooks | grep -v sample
post-checkout
post-commit
post-merge
pre-push

$ git -C work config list --local | grep -v "^core\.\|^remote\.\|^branch\."
user.name=Work
user.email=work@example.invalid
submodule.dep.url=/home/learner/lab/bundles-and-backups/scope/dep.git
submodule.dep.active=true
lfs.repositoryformatversion=0
filter.lfs.process=git-lfs filter-process
filter.lfs.required=true
filter.lfs.clean=git-lfs clean -- %f
filter.lfs.smudge=git-lfs smudge -- %f
```

The server copy was the easy half. A developer's working copy accumulates state that has no representation in any Git protocol at all, and this one has been loaded with a day's worth of it:

- `entry1.md` is modified and staged — the `M` is in the left column, the index column;
- `notes.txt` is untracked. Nothing has ever recorded it;
- `build/` is ignored, so it takes a second flag to see it at all. `git status --short --ignored` adds the `!!` line;
- there is a stash, which is a commit under `refs/stash`;
- there is a submodule at `dep`, registered and populated. The leading space in `git submodule status` means its checkout is at the commit the superproject records;
- `blob.bin` is tracked through LFS. The `*` in `git lfs ls-files` means the file on disk is the full object rather than a pointer — two hundred thousand bytes of it, kept in this repository's LFS store under `.git/lfs/objects`;
- the ref list has six entries, and two of them are interesting for backups: `refs/stash`, and the three `refs/remotes/origin/*` refs that record where the server was;
- four hooks are installed, none of them samples. `git lfs install --local` wrote them: `post-checkout`, `post-commit`, `post-merge` and `pre-push`. Without the `pre-push` hook, pushing from this repository uploads nothing to the LFS endpoint;
- the local config holds the identity, the submodule's url and active flag, and the four `filter.lfs.*` keys that make LFS work. Those filters are why `blob.bin` is readable as a file at all.

[[submodules-and-vendoring]] and [[monorepo-operations]] are the modules for the submodule and LFS mechanisms themselves. Here they are only interesting as things a backup either carries or does not.

## Restoring a working copy from a bundle

```console runnable
$ git -C work bundle create ../work.bundle --all; print "status $?"
status 0

$ git bundle list-heads work.bundle
0b0a4c5f64b1c769a1fd4d7908871d332414d524 refs/heads/main
7addc8f92a711746d8599c26452bde790859b12c refs/remotes/origin/HEAD
7addc8f92a711746d8599c26452bde790859b12c refs/remotes/origin/main
0c904f64794127285fc4da3ef9ca6cdec06cb0ff refs/remotes/origin/rota
927512669dfa2381cba67931c0445f0d72ee5ce2 refs/stash
217b36d75c40f8860f94d93dd815b723002d9ece refs/tags/v1
0b0a4c5f64b1c769a1fd4d7908871d332414d524 HEAD

$ git clone work.bundle wrestored
Cloning into 'wrestored'...

$ git -C wrestored status --short; print "status $?"
status 0

$ git -C wrestored stash list; print "status $?"
status 0

$ git -C wrestored for-each-ref --format="%(refname)"
refs/heads/main
refs/remotes/origin/HEAD
refs/remotes/origin/main
refs/tags/v1

$ git -C wrestored cat-file -t "$(git -C work rev-parse refs/stash)"
commit

$ git -C wrestored log --oneline -1 "$(git -C work rev-parse refs/stash)"
9275126 On main: work in progress

$ git -C wrestored fsck; print "status $?"
dangling commit 0c904f64794127285fc4da3ef9ca6cdec06cb0ff
dangling commit 927512669dfa2381cba67931c0445f0d72ee5ce2
status 0

$ git -C wrestored submodule status
-672eff73c7bbe96a5c976d0ca238dfecf447eb12 dep

$ git -C wrestored cat-file -t "$(git -C work rev-parse HEAD:dep)"; print "status $?"
fatal: git cat-file: could not get object info
status 128
```

A complete bundle of the working copy carries more than you might expect. `git bundle list-heads` shows `refs/heads/main`, all three remote-tracking refs, `refs/tags/v1` and **`refs/stash`**. `--all` means every ref, and the stash is a ref.

Then the restore, and the losses:

- `git status` in the restore is clean. The staged change to `entry1.md` is not staged, `notes.txt` does not exist, `build/out.log` does not exist. A commit is the only thing a bundle can carry, and none of those three had been committed;
- `git stash list` is empty, and the ref list has four entries with no `refs/stash` among them — the clone's refspec dropped it, exactly as it dropped the notes ref earlier;
- but `git cat-file -t` on the stash commit's id says `commit`, and `git log` prints its subject. **The stash travelled and the ref did not.** `git fsck` finds it as a dangling commit, next to the `rota` commit that `origin/rota` used to point at. Both are recoverable by hand from the id — which is a thin kind of safety, since the id was only knowable because the original still exists. [[undo-and-recovery]] is the module for digging commits out of that position;
- the submodule is registered and empty. `git submodule status` prints a leading `-`, meaning not initialised, and `git cat-file -t` on the gitlink's commit fails with `fatal: git cat-file: could not get object info` and exits 128. The superproject records which commit of `dep` it wants; the objects of `dep` live in a different repository and were never in this bundle. A backup of a superproject is not a backup of its submodules.

## The LFS pointer

```console runnable
$ ls -A wrestored/.git | grep lfs; print "status $?"
status 1

$ git -C wrestored config list --local | grep -c filter.lfs; print "status $?"
0
status 1

$ git -C wrestored lfs ls-files
a93cefb963 - blob.bin

$ wc -c < work/blob.bin; wc -c < wrestored/blob.bin
200000
131

$ head -1 wrestored/blob.bin
version https://git-lfs.github.com/spec/v1
```

The LFS losses deserve their own look, because this is the one case where the restore produces a file that *looks* right.

There is no `lfs` directory in the restored repository, and `git config list --local` has no `filter.lfs.*` keys — the `grep -c` prints 0 and exits 1. `git lfs ls-files` still lists `blob.bin`, because the pointer is committed and the attribute is committed, but the marker is `-` instead of `*` — the manual defines an asterisk as a full object and a minus as a pointer. The content is not here.

And look at the file. The original is two hundred thousand bytes; the restored one is a hundred and thirty-one, and its first line is the LFS pointer header. That is what was always in the commit. The large object lives on an LFS server, and `git bundle`, `git clone` and `git push` have never had anything to do with it.

An editor opening that file shows three lines of metadata. A build reading it gets three lines of metadata. Nothing says "restore incomplete" anywhere — which is why `git lfs fetch --all` against a surviving LFS endpoint, or a separate backup of `.git/lfs/objects`, is part of a restore plan for any repository that uses LFS.

## The copy that keeps everything

```console runnable
$ cp -a work workcopy

$ git -C workcopy status --short
M  entry1.md
?? notes.txt

$ git -C workcopy stash list
stash@{0}: On main: work in progress

$ git -C workcopy submodule status
 672eff73c7bbe96a5c976d0ca238dfecf447eb12 dep (heads/main)

$ git -C workcopy lfs ls-files
a93cefb963 * blob.bin

$ ls -A workcopy/dep
.git
dep.md

$ git -C workcopy config get submodule.dep.url
/home/learner/lab/bundles-and-backups/scope/dep.git
```

For completeness, the same working copy as a filesystem copy. The staged change is staged, the untracked file is untracked, the stash is in the list, the submodule is populated with its own `.git` inside it, and `git lfs ls-files` shows the `*`: the LFS content is there, because `.git/lfs/objects` is a directory like any other and `cp -a` copies directories.

One wrinkle, visible in the last line: `submodule.dep.url` is an absolute path. A filesystem copy carries absolute paths with it, and a copy restored somewhere else needs its remote urls, submodule urls, worktree paths and hook paths looked over. Scope and portability pull in opposite directions.

## The inventory

Everything above, in one table. The question a backup plan has to answer is which column it needs.

| What | `clone --mirror` | `bundle --all` + `clone --mirror` | `bundle --all` + `clone --bare` | `cp -a` (quiesced) |
| --- | --- | --- | --- | --- |
| Objects | yes | yes | yes | yes |
| `refs/heads/*`, tags | yes | yes | yes | yes |
| `refs/notes/*`, `refs/stash`, other hierarchies | yes | yes | **no** | yes |
| Remote-tracking refs | as `refs/remotes/*` | as `refs/remotes/*` | no | yes |
| Reflogs | no | no | no | yes |
| Local config | no | no | no | yes |
| Hooks | no | no | no | yes |
| `description` | no | no | no | yes |
| Staged, untracked and ignored files | no | no | no | yes |
| LFS objects | no | no | no | yes |
| Submodule repositories | no | no | no | yes |
| Safe while the repository is being written to | yes | yes | yes | **no** |

The last row is the trade. The three Git-level methods ask the repository politely and get a consistent answer even under load; the filesystem copy takes everything and needs the repository to hold still. Most real backup plans use both: a mirror or a bundle for the history, a configuration-management system for the hooks and config, and a filesystem snapshot of a quiesced server for the rest.

```task
id: bsm-mirror-what-travels
title: Find out what a mirror clone leaves behind
goal: |
  `~/lab/bundles-and-backups/drift` holds `yard`, the working repository, and `srv.git`, the canonical bare copy with a `pre-receive` hook, a description of its own, a reflog and two deliberate config settings.

  Make the strongest copy Git can make of `srv.git`, called `mirror.git`, and then write three files in the lab directory that say what arrived and what did not:

  - `refs.txt`: the mirror's ref names, all on one line, separated by single spaces;
  - `hooks.txt`: how many hooks the mirror has that are not Git's samples;
  - `policy.txt`: the single word `present` if `receive.denyNonFastForwards` is set in the mirror's own config, or `absent` if it is not.
hints:
  - '`git clone --mirror` is the one that copies every ref hierarchy, not just branches and tags.'
  - '`git for-each-ref --format="%(refname)" | xargs` joins the names onto one line.'
  - 'Git ships its sample hooks with a `.sample` suffix, so `ls | grep -v sample` leaves only the real ones.'
  - '`git config get <key>` exits non-zero when the key is unset, which is what the `if` in your script should test.'
checks:
  - name: Every ref travelled, the notes ref included
    run: "cd /home/learner/lab/bundles-and-backups/drift && cat refs.txt"
    expect: "refs/heads/main refs/heads/rota refs/notes/commits refs/tags/v1"
  - name: No hooks travelled
    run: "cd /home/learner/lab/bundles-and-backups/drift && cat hooks.txt"
    expect: "0"
  - name: The force-push refusal did not travel
    run: "cd /home/learner/lab/bundles-and-backups/drift && cat policy.txt"
    expect: "absent"
  - name: And the reflog is empty in the copy
    run: "cd /home/learner/lab/bundles-and-backups/drift && test -d mirror.git && git -C mirror.git reflog show main | wc -l"
    expect: "0"
setup: |
  SCOPE_DIR=/home/learner/lab/bundles-and-backups/drift
  @include shared/scope-start.sh
solution: |
  cd ~/lab/bundles-and-backups/drift
  git clone -q --mirror srv.git mirror.git
  git -C mirror.git for-each-ref --format="%(refname)" | xargs > refs.txt
  ls mirror.git/hooks | grep -v sample | wc -l > hooks.txt
  if git -C mirror.git config get receive.denyNonFastForwards > /dev/null 2>&1; then
    printf 'present\n' > policy.txt
  else
    printf 'absent\n' > policy.txt
  fi
```

```task
id: bsm-restore-a-bundle-whole
title: Restore a bundle without losing a ref
goal: |
  `~/lab/bundles-and-backups/lost` holds `srv.git`, which has four refs: two branches, a tag, and `refs/notes/commits` holding a note on the fourth entry.

  Make a complete bundle of it called `srv.bundle`, then restore it twice — once into a bare repository called `bare.git` the obvious way, and once into `mirror.git` the way that keeps every ref. Write three files in the lab directory, each a one-line space-separated list:

  - `bundled.txt`: the names in the bundle's own head list, in the order the bundle prints them;
  - `bare.txt`: the refs the first restore ended up with;
  - `mirror.txt`: the refs the second restore ended up with.
hints:
  - '`git bundle create <file> --all` from inside `srv.git`, or `git -C srv.git bundle create ../srv.bundle --all` from outside.'
  - '`git bundle list-heads` prints an object id and a name per line; `cut -d" " -f2` keeps the name.'
  - 'A bundle is a transport Git can clone from, so both restores are `git clone` with the bundle file as the url.'
  - 'The refspec is what drops a ref, so the second restore needs the clone option whose refspec is every ref.'
checks:
  - name: The bundle holds all four refs and HEAD
    run: "cd /home/learner/lab/bundles-and-backups/lost && cat bundled.txt"
    expect: "refs/heads/main refs/heads/rota refs/notes/commits refs/tags/v1 HEAD"
  - name: The ordinary restore dropped the notes ref
    run: "cd /home/learner/lab/bundles-and-backups/lost && cat bare.txt"
    expect: "refs/heads/main refs/heads/rota refs/tags/v1"
  - name: The mirror restore kept it
    run: "cd /home/learner/lab/bundles-and-backups/lost && cat mirror.txt"
    expect: "refs/heads/main refs/heads/rota refs/notes/commits refs/tags/v1"
  - name: So the note is readable in the second restore
    run: "cd /home/learner/lab/bundles-and-backups/lost && git -C mirror.git notes show main~1"
    expect: "checked by hand"
setup: |
  SCOPE_DIR=/home/learner/lab/bundles-and-backups/lost
  @include shared/scope-start.sh
solution: |
  cd ~/lab/bundles-and-backups/lost
  git -C srv.git bundle create ../srv.bundle --all
  git bundle list-heads srv.bundle | cut -d" " -f2 | xargs > bundled.txt
  git clone -q --bare srv.bundle bare.git
  git clone -q --mirror srv.bundle mirror.git
  git -C bare.git for-each-ref --format="%(refname)" | xargs > bare.txt
  git -C mirror.git for-each-ref --format="%(refname)" | xargs > mirror.txt
```

```task
id: bsm-prove-the-copy
title: Prove a filesystem copy is a repository
goal: |
  `~/lab/bundles-and-backups/sound` holds `srv.git`, and nothing is pushing to it, so a filesystem copy of it right now is quiesced.

  Copy it to `fscopy.git`, keeping permissions and timestamps, then prove the copy is sound rather than merely present. Write two files in the lab directory:

  - `verdict.txt`: the single word `identical` if a recursive comparison of the two directories reports no differences at all;
  - `fsck.txt`: the single word `clean` if `git fsck` on the copy reports nothing and exits 0.

  Leave the copy in place: the checks also look at its hook and its reflog.
hints:
  - '`cp -a` is the copy that keeps modes, timestamps and symlinks.'
  - '`diff -r a b` compares two directory trees; send its output to `/dev/null` and test its exit status.'
  - 'Both files want `printf` under a test of the previous command, for example `cmd > /dev/null && printf "word\n" > file.txt`.'
  - 'Nothing here needs `sudo`, and nothing needs to touch `srv.git`.'
checks:
  - name: The copy matches the original exactly
    run: "cd /home/learner/lab/bundles-and-backups/sound && cat verdict.txt"
    expect: "identical"
  - name: And it passes a full object check
    run: "cd /home/learner/lab/bundles-and-backups/sound && cat fsck.txt"
    expect: "clean"
  - name: The hook came with it, still executable
    run: "cd /home/learner/lab/bundles-and-backups/sound && test -x fscopy.git/hooks/pre-receive && echo executable"
    expect: "executable"
  - name: And so did the reflog
    run: "cd /home/learner/lab/bundles-and-backups/sound && git -C fscopy.git reflog show main | wc -l"
    expect: "1"
setup: |
  SCOPE_DIR=/home/learner/lab/bundles-and-backups/sound
  @include shared/scope-start.sh
solution: |
  cd ~/lab/bundles-and-backups/sound
  cp -a srv.git fscopy.git
  diff -r srv.git fscopy.git > /dev/null && printf 'identical\n' > verdict.txt
  git -C fscopy.git fsck > /dev/null 2>&1 && printf 'clean\n' > fsck.txt
```

```task
id: bsm-restore-loses-the-stash
title: Find what a restored working copy is missing
goal: |
  `~/lab/bundles-and-backups/keeps` holds `work`, a working copy with a stash, a submodule at `dep`, a file tracked through LFS, a staged change and an untracked file.

  Make a complete bundle of it called `work.bundle`, clone that bundle into `wrestored` the ordinary way, and then report on two of the things that did and did not survive. Write two files in the lab directory:

  - `stashtype.txt`: the object type the restored repository reports for the id that `refs/stash` points at in the original;
  - `refs.txt`: the restored repository's ref names, on one line, separated by single spaces.
hints:
  - '`git -C work rev-parse refs/stash` gives you the id; `git -C wrestored cat-file -t <id>` asks the restore what it has under that id.'
  - 'Command substitution lets you do it in one line without copying the id by hand.'
  - '`git for-each-ref --format="%(refname)" | xargs` again for the ref list.'
  - 'Leave `wrestored` in place and do not run `git lfs fetch` or `git submodule update` in it — the checks are about what the bundle brought.'
checks:
  - name: The stash commit is in the restore
    run: "cd /home/learner/lab/bundles-and-backups/keeps && cat stashtype.txt"
    expect: "commit"
  - name: But no ref points at it
    run: "cd /home/learner/lab/bundles-and-backups/keeps && cat refs.txt"
    expect: "refs/heads/main refs/remotes/origin/HEAD refs/remotes/origin/main refs/tags/v1"
  - name: The large file is a pointer, not content
    run: "cd /home/learner/lab/bundles-and-backups/keeps && head -1 wrestored/blob.bin"
    expect: "version https://git-lfs.github.com/spec/v1"
  - name: And the submodule is uninitialised
    run: "cd /home/learner/lab/bundles-and-backups/keeps && git -C wrestored submodule status | cut -c1"
    expect: "-"
setup: |
  SCOPE_DIR=/home/learner/lab/bundles-and-backups/keeps
  @include shared/scope-start.sh
solution: |
  cd ~/lab/bundles-and-backups/keeps
  git -C work bundle create ../work.bundle --all
  git clone -q work.bundle wrestored
  git -C wrestored cat-file -t "$(git -C work rev-parse refs/stash)" > stashtype.txt
  git -C wrestored for-each-ref --format="%(refname)" | xargs > refs.txt
```

```quiz
id: bsm-bare-drops-notes
question: "`git bundle create srv.bundle --all` lists `refs/notes/commits` among its heads, but `git clone --bare srv.bundle restored.git` produces a repository without that ref — with no warning. Why?"
options:
  - id: a
    text: "The refspec, not the bundle: a clone fetches `refs/heads/*` and tags, and `refs/notes/*` is in neither hierarchy. `git clone --mirror`, whose refspec is `+refs/*:refs/*`, takes it"
    correct: true
  - id: b
    text: "`--all` writes the notes ref into the head list but leaves its objects out, so the clone had nothing to point at"
  - id: c
    text: "Notes are stored outside the object database and cannot be transferred by any Git command"
  - id: d
    text: "The bundle format can only represent two ref hierarchies, so the third was silently discarded on read"
explanation: |
  The objects are all in the file — the second restore in the lesson proves it by producing all four refs from the same bundle. What differs is which refs the restoring clone asks for. This is the reason to restore a backup bundle with `--mirror`: anything outside `refs/heads/*` and `refs/tags/*` — notes, replace refs, a stash, remote-tracking refs, a ref some tool of yours invented — travels in the bundle and is dropped by an ordinary clone.
```

```quiz
id: bsm-torn-backup
question: "A nightly `tar` of a busy server produced a repository where `git rev-parse main` prints an id happily but `git log` says `fatal: bad object HEAD`. What happened, and which command would have caught it?"
options:
  - id: a
    text: "The backup read the refs after the objects, so `main` names a commit the copy does not contain. `git fsck` reports it as an invalid sha1 pointer and exits 2"
    correct: true
  - id: b
    text: "The reflog is corrupt; `git reflog expire --all` rebuilds it from the refs"
  - id: c
    text: "`main` is packed and unpacked at the same time; `git gc` resolves the duplicate"
  - id: d
    text: "Nothing is wrong: `git log` needs a worktree, and a bare repository always answers that way"
explanation: |
  Resolving a ref only reads a file, so every cheap health check — `rev-parse`, `for-each-ref`, `ls-remote` — passes on this repository. The damage only surfaces when something reads an object. `git fsck` is the command that walks from every ref into the object database and names what is missing, which is why a restore drill runs it before anyone trusts the copy. The opposite ordering, objects after refs, leaves unreferenced objects instead, and those are harmless.
```

```quiz
id: bsm-stash-in-the-pack
question: "A complete bundle of a working copy listed `refs/stash` among its heads. After `git clone work.bundle wrestored`, `git stash list` in the restore is empty, yet `git cat-file -t` on the original stash commit's id answers `commit`. Where is the stash?"
options:
  - id: a
    text: "In the restore's pack, with nothing pointing at it: the clone's refspec did not create `refs/stash`, so the commit is dangling and `git fsck` lists it"
    correct: true
  - id: b
    text: "Nowhere: `cat-file` is reporting the type recorded in the bundle's head list, not an object the restore has"
  - id: c
    text: "In `.git/stash`, a file the clone wrote but `git stash list` cannot read without a worktree"
  - id: d
    text: "Still in the original only; the id resolved because short ids are guessed from the ref list"
explanation: |
  The objects and the refs travel separately, and a clone decides for itself which refs to create. That is a rescue of last resort rather than a backup strategy: recovering the stash means knowing its id, and the id was only knowable here because the original still exists. Treat a stash as work that has not been backed up — it has not been — and either commit it on a scratch branch or accept losing it.
```

```quiz
id: bsm-lfs-pointer-restore
question: "After restoring a repository from a bundle, `blob.bin` is on disk and readable, but it is a hundred and thirty-one bytes long and starts with `version https://git-lfs.github.com/spec/v1`. What does that mean for the restore?"
options:
  - id: a
    text: "Only the pointer was ever committed, so only the pointer was in the bundle. The large object has to come from an LFS endpoint or a separate backup of `.git/lfs/objects`"
    correct: true
  - id: b
    text: "The bundle was truncated; re-creating it with `--all` will include the file's real content"
  - id: c
    text: "The checkout is incomplete and `git checkout -- blob.bin` will write the real content from the pack"
  - id: d
    text: "LFS content is stored in the bundle but compressed, and `git lfs install` will decompress it in place"
explanation: |
  The pointer is the whole of what Git tracks for an LFS file, and `git lfs ls-files` marks the difference: an asterisk means the file on disk is the full object, a minus means it is still a pointer. The restore also has no `filter.lfs.*` config and no `.git/lfs` directory, so nothing even tries to replace the pointer on checkout. A restore plan for a repository that uses LFS has a second half: `git lfs fetch --all` against a surviving endpoint, or a copy of the LFS store taken alongside the history.
```
