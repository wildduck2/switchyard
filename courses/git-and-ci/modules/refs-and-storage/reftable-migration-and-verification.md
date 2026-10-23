---
id: reftable-migration-and-verification
title: "Reftable migration and verification"
summary: "Reftable is the second way Git can store refs: a stack of binary tables instead of one file per ref plus a packed file. This lesson creates a repository in that format, migrates an existing one with a dry run first, proves that nothing above the backend changes, compacts the table stack, and checks both stores with `git refs verify`."
minutes: 90
objectives:
  - "Create a repository in reftable format and read `git repo info references.format`"
  - "Find the reftable layout on disk, and explain the stub `HEAD` and the empty `refs` directory"
  - "Choose the format at clone time as well as at init time"
  - "Check a store with `git refs verify`, in both its quiet and verbose forms"
  - "Know why `git refs migrate` refuses a repository with linked worktrees"
  - "Preview with `git refs migrate --dry-run` and clean up what it leaves behind"
  - "Migrate for real, and find the two configuration keys that record the choice"
  - "Prove that refs, tags, reflogs and the working tree are unchanged by the migration"
  - "Read `tables.list`, watch it grow, and compact it with `git refs optimize --all`"
  - "Migrate back to the files format, and see that everything lands packed"
  - "Drop the reflogs deliberately with `--no-reflog`, and know what that costs"
sources:
  - title: "git-refs(1)"
    url: https://git-scm.com/docs/git-refs
  - title: "git-repo(1)"
    url: https://git-scm.com/docs/git-repo
  - title: "reftable format"
    url: https://git-scm.com/docs/reftable
resources:
  - title: "git-init(1) — --ref-format"
    url: https://git-scm.com/docs/git-init
    kind: reference
    note: "Where the format is chosen for a new repository."
  - title: "gitrepository-layout(5)"
    url: https://git-scm.com/docs/gitrepository-layout
    kind: reference
    note: "The files layout the reftable store replaces."
---

## A second way to store refs

Everything so far has assumed one storage format: a file per ref under `.git/refs`, a `packed-refs` file for the rest, and a log file per ref under `.git/logs`. That format is simple and it has two structural problems. Writing a ref means renaming a file into place, which is one filesystem operation per ref and no way to make several of them atomic without a lock on the whole store; and packing means rewriting one file that holds every ref.

Reftable is the alternative: a stack of append-only binary tables, each holding a batch of ref updates and their reflog entries together. A transaction is one new table. Compaction merges tables. Nothing is rewritten in place.

```console runnable
$ git init -q -b main --ref-format=reftable fresh

$ git -C fresh repo info --all
layout.bare=false
layout.shallow=false
object.format=sha1
references.format=reftable
```

`--ref-format` chooses the backend when the repository is created, and `git repo info` reads back what was chosen. That command is the supported way to ask: it prints keys and values, `--all` prints every key it knows, and naming keys prints only those. The four here say the repository is not bare, is not shallow, hashes with SHA-1, and stores refs as reftable. Note that `git repo info` is marked experimental in its own manual, so treat the key names as a current spelling rather than a promise.

## The layout

```console runnable
$ ls -A fresh/.git
HEAD
config
description
hooks
info
objects
refs
reftable

$ cat fresh/.git/HEAD
ref: refs/heads/.invalid

$ find fresh/.git/refs | sort
fresh/.git/refs
fresh/.git/refs/heads

$ ls fresh/.git/reftable
0x000000000001-0x000000000001-71f8462e.ref
tables.list

$ cat fresh/.git/reftable/tables.list
0x000000000001-0x000000000001-71f8462e.ref
```

There is no `refs` tree to speak of and no `packed-refs`. `.git/reftable` holds the stack: one `.ref` file per table plus `tables.list`, a plain text file naming the tables in order, oldest first. A table's name encodes the range of update indexes it covers — the two hexadecimal numbers — followed by a generated suffix, so the names in your own repository will differ from these.

Two leftovers from the files format are worth explaining. `.git/HEAD` still exists, because a great deal of software looks for it to decide whether a directory is a repository, but its content points at a deliberately invalid ref name — the real `HEAD` lives in the tables. And `.git/refs` still exists, holding one empty directory, for the same compatibility reason. Neither is read for ref resolution.

## Choosing it at clone time

```console runnable
$ git clone -q --ref-format=reftable book cloned

$ git -C cloned repo info references.format
references.format=reftable

$ git -C cloned show-ref | wc -l
8
```

`git clone` takes the same option, and the local format is independent of the format on the other side. Nothing about the transfer changes: refs travel as names and object names over the wire, and each side stores them however it likes. A clone of a files repository into reftable, or the reverse, is an ordinary clone.

## Look before you migrate

An existing repository is converted with `git refs migrate`. Before converting anything, check the store you have.

```console runnable
$ cd book

$ git repo info --all
layout.bare=false
layout.shallow=false
object.format=sha1
references.format=files

$ git refs verify --strict; print "status $?"
status 0

$ git refs verify --verbose
Checking references consistency
Checking refs/remotes/origin/main
Checking refs/tags/v2.1
Checking refs/tags/v2
Checking refs/tags/v1
Checking refs/heads/release/1.0
Checking refs/heads/feature/bakery
Checking refs/heads/main
Checking HEAD
Checking packed-refs file .git/packed-refs
```

`git refs verify` checks the consistency of the ref database and says nothing when it is happy, which is the usual shape of a checking command: the exit status is the answer. `--verbose` narrates, and here the narration is a tour of the files backend — every loose ref, then `HEAD`, then the packed file, whether or not it exists. `--strict` turns warnings into errors; on a healthy store the status is zero either way, and on a damaged one it is the difference between a complaint and a failure.

Run this first, because a migration reads every ref and writes them all somewhere new. Converting a store that already has a problem turns a local inconsistency into a converted one.

## Worktrees stop it

```console runnable
$ git worktree add -q ../wt feature/bakery

$ git refs migrate --ref-format=reftable --dry-run; print "status $?"
error: migrating repositories with worktrees is not supported yet
status 255

$ git worktree remove ../wt
```

A linked worktree has its own per-worktree refs, and the migration does not yet handle them, so it refuses the whole repository — not only the dry run but the real thing, and before touching anything. The exit status is 255, the shell's rendering of a negative return.

The fix is to be quiescent: remove the linked worktrees, migrate, add them back. That is also the right posture for the rest of it. Nothing should be writing to the repository while the store is being rebuilt, which is why the objective for this kind of work is a quiesced copy rather than a live checkout someone is using.

## The dry run

```console runnable
$ git refs migrate --ref-format=reftable --dry-run
Finished dry-run migration of refs, the result can be found at '.git/ref_migration.LTzxrr'

$ git repo info references.format
references.format=files

$ ls -A .git | grep -c "^ref_migration"
1

$ rm -rf .git/ref_migration.*
```

The dry run builds the whole new store and then does not install it. The result is left in a directory inside `.git` whose name ends in six random characters, so the name in your own run will differ; the format of the repository is untouched, and the new store is there to be inspected or thrown away. It is not cleaned up for you — which is the one unfriendly part of this command, and the reason the listing above counts what was left and the last line removes it.

What the dry run proves is that the conversion can be done: every ref read, every reflog carried across, no name that the new backend rejects. What it cannot prove is that nothing wrote to the repository in the meantime.

## The migration

```console runnable
$ git refs migrate --ref-format=reftable; print "status $?"
status 0

$ git repo info references.format
references.format=reftable

$ git config get core.repositoryformatversion
1

$ git config get extensions.refstorage
reftable

$ ls -A .git
COMMIT_EDITMSG
HEAD
config
description
hooks
index
info
objects
refs
reftable

$ find .git/refs | sort
.git/refs
.git/refs/heads

$ cat .git/HEAD
ref: refs/heads/.invalid
```

Silent, and the format has changed. Two configuration keys record it: `core.repositoryformatversion` goes from 0 to 1, and `extensions.refstorage` is set to the new format. Version 1 is what allows a repository to carry extensions at all — an older Git that does not understand the `refstorage` extension refuses to operate on the repository rather than misreading it, which is exactly the behaviour you want from a format change.

On disk, `.git/logs` is gone, `packed-refs` is gone, `refs` is the empty stub, and `.git/reftable` holds the store. `HEAD` has been replaced by the stub pointing at the invalid name.

## Nothing above the backend changed

```console runnable
$ git show-ref
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/remotes/origin/main
56494d86e21d9cbc61c1971192bfd813d732ea61 refs/tags/v1
dc67111c991eaaea3fa7e625ec508e54795eeb43 refs/tags/v2
88728855a76e62849d106f88b5de087758e23f15 refs/tags/v2.1

$ git for-each-ref --format="%(refname) %(objecttype)"
refs/heads/feature/bakery commit
refs/heads/main commit
refs/heads/release/1.0 commit
refs/remotes/origin/main commit
refs/tags/v1 commit
refs/tags/v2 tag
refs/tags/v2.1 tag

$ git reflog show main
d382c36 main@{0}: commit: book: the mill
29a9f8d main@{1}: commit: book: an earlier opening
56494d8 main@{2}: commit (initial): book: the opening page

$ git rev-parse --abbrev-ref HEAD
main

$ git status --short | wc -l
0
```

Same seven refs, same object names, same types with both annotated tags still peeling to commits. The reflog of `main` came across entry for entry, including the initial commit. `HEAD` resolves to `main`, and the working tree is clean — the migration did not touch the index or any file outside `.git`.

This is the point of the exercise. The ref backend is below every command you have used: `git log`, `git branch`, `git push` and the rest ask the ref store for names and get object names back, and they do not care which store answered. The only things that change are the ones that read the files directly — a script doing `cat .git/refs/heads/main`, a tool globbing `.git/logs`, a prompt parsing `packed-refs`. Those break, and finding them is the real work of a migration.

## Tables and compaction

```console runnable
$ cat .git/reftable/tables.list
0x000000000001-0x00000000000d-644bc9a8.ref

$ git update-ref refs/heads/one main

$ git update-ref refs/heads/two main

$ cat .git/reftable/tables.list
0x000000000001-0x00000000000d-644bc9a8.ref
0x00000000000e-0x00000000000f-bbff8d7d.ref

$ git refs optimize --all

$ cat .git/reftable/tables.list
0x000000000001-0x00000000000f-f1a0faec.ref
```

One table after the migration, covering update indexes 1 to 13. Two `git update-ref` calls append a second table covering 14 to 15 — each write is a new table, which is why writes are cheap and atomic. Left alone the stack grows, and reading a ref means consulting the tables newest-first until it is found.

`git refs optimize --all` merges them: one table covering 1 to 15, with a new generated name. This is the reftable equivalent of `git pack-refs --all`, and in fact the two commands are the same program — `git refs optimize` is documented as an alias for `git pack-refs`. The automatic maintenance in [[maintenance-and-integrity]] calls it with `--auto`, which compacts only when the stack has grown enough to be worth it.

## Verifying the new store

```console runnable
$ git refs verify --strict; print "status $?"
status 0

$ git refs verify --verbose
Checking references consistency
Checking table: 0x000000000001-0x00000000000f-f1a0faec.ref

$ git refs exists refs/heads/one; print "status $?"
status 0

$ git refs exists refs/heads/nope; print "status $?"
error: reference does not exist
status 2
```

The same command, the same silence, and a verbose narration that now names tables rather than files, because there is nothing else to name. `git refs exists` behaves identically across backends: zero when the ref is there, and 2 when it is not, with the complaint on standard error. Two is worth remembering, because it is not the 1 that most commands use for a negative answer — 1 is reserved here for a lookup that failed for some other reason.

## Migrating back

The conversion goes both ways, which is what makes trying it on a copy a low-risk thing to do.

```console runnable
$ git refs migrate --ref-format=files; print "status $?"
status 0

$ git repo info references.format
references.format=files

$ ls -A .git
COMMIT_EDITMSG
HEAD
config
description
hooks
index
info
logs
objects
packed-refs
refs

$ find .git/refs -type f | wc -l
0

$ head -3 .git/packed-refs
# pack-refs with: peeled fully-peeled sorted 
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main

$ ls .git/logs/refs/heads
feature
main
one
release
two

$ git config get core.repositoryformatversion
0

$ git config get extensions.refstorage; print "status $?"
status 1
```

Back to files, and the two configuration keys have been undone: the format version is 0 again and `extensions.refstorage` is gone entirely, so asking for it exits 1.

The interesting detail is where the refs landed. There are no loose ref files at all — the migration wrote them straight into `packed-refs`, header line and all, which is the sensible choice when writing a whole store at once. The reflogs are back as files under `.git/logs`, including the two branches that were created while the repository was in reftable format, so the round trip did not lose them.

## A format that does not exist

```console runnable
$ git init -q --ref-format=bogus ../bad; print "status $?"
fatal: unknown ref storage format 'bogus'
status 128
```

The name is checked before anything is created. The two formats this Git knows are `files` and `reftable`; anything else is refused with that message and status 128.

## Dropping the logs on the way

```console runnable
$ cd ..

$ git clone -q book copy

$ cd copy

$ git reflog show main | wc -l
1

$ git refs migrate --ref-format=reftable --no-reflog; print "status $?"
status 0

$ git reflog show main | wc -l
0

$ git reflog exists refs/heads/main; print "status $?"
status 1

$ git show-ref | wc -l
10
```

`--no-reflog` migrates the refs and leaves the reflogs behind. The clone started with one reflog entry on `main`, the entry a clone writes; after the migration the log is empty and `git reflog exists` says there is no log at all, while all ten refs came across.

That is sometimes what you want — a very large repository whose reflogs are the bulk of the ref store, migrated as part of a maintenance window where the recovery history is not worth the time — and it is irreversible in the sense that matters: the entries are not written anywhere else. Decide deliberately, and prefer the default, which is to carry them. [[undo-and-recovery]] is the argument for keeping them.

## Practice

```task
id: reftable-see-the-format
title: Create one and read it back
goal: |
  Work in `~/lab/refs-and-storage/format/book`, and create a second, empty repository beside it called `fresh`, in the reftable format, with `main` as its initial branch.

  Write four files in the directory above the book:

  - `../before.txt`, written from inside the book: every key `git repo info` knows for the book;
  - `../fresh.txt`: the `references.format` line for the new repository;
  - `../head.txt`: the content of the new repository's `.git/HEAD`;
  - `../stub.txt`: everything `find .git/refs` lists in the new repository, sorted.
hints:
  - '`git init -b main --ref-format=reftable fresh` creates it.'
  - '`git repo info --all` prints every key.'
  - 'Run the last two from inside `fresh`, so the paths come out starting with `.git/`.'
checks:
  - name: The book is in the older format
    run: "cd /home/learner/lab/refs-and-storage/format && cat before.txt"
    expect: |
      layout.bare=false
      layout.shallow=false
      object.format=sha1
      references.format=files
  - name: And the new one is not
    run: "cd /home/learner/lab/refs-and-storage/format && cat fresh.txt"
    expect: "references.format=reftable"
  - name: HEAD is a stub
    run: "cd /home/learner/lab/refs-and-storage/format && cat head.txt"
    expect: "ref: refs/heads/.invalid"
  - name: And so is the refs directory
    run: "cd /home/learner/lab/refs-and-storage/format && cat stub.txt"
    expect: |
      .git/refs
      .git/refs/heads
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/format
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/format/book
  git repo info --all > ../before.txt
  cd ~/lab/refs-and-storage/format
  git init -q -b main --ref-format=reftable fresh
  cd fresh
  git repo info references.format > ../fresh.txt
  cat .git/HEAD > ../head.txt
  find .git/refs | sort > ../stub.txt
  cat ../before.txt ../fresh.txt ../head.txt ../stub.txt
```

```task
id: reftable-dry-run-first
title: Refuse, preview, clean up
goal: |
  Work in `~/lab/refs-and-storage/dryrun/book`. Do not migrate this repository for real.

  Add a linked worktree at `../wt` checked out on `feature/bakery`, try a dry-run migration to reftable while it exists, then remove the worktree and try the dry run again. Write four files in the directory above the book:

  - `../refused.txt`: everything the refused attempt printed, standard error included;
  - `../status.txt`: the exit status of that refused attempt;
  - `../format.txt`: the `references.format` line after the dry run has succeeded;
  - `../left.txt`: the number of entries in `.git` whose name begins with `ref_migration`.
hints:
  - '`git worktree add -q ../wt feature/bakery` and `git worktree remove ../wt`.'
  - 'Redirect with `2>&1` into the file to catch the error text, and read `$?` on the next line.'
  - '`ls -A .git | grep -c "^ref_migration"` counts what the dry run left.'
checks:
  - name: A worktree stops it
    run: "cd /home/learner/lab/refs-and-storage/dryrun && cat refused.txt"
    expect: "error: migrating repositories with worktrees is not supported yet"
  - name: With a status to match
    run: "cd /home/learner/lab/refs-and-storage/dryrun && cat status.txt"
    expect: "255"
  - name: The dry run changed nothing
    run: "cd /home/learner/lab/refs-and-storage/dryrun && cat format.txt"
    expect: "references.format=files"
  - name: But it did leave something
    run: "cd /home/learner/lab/refs-and-storage/dryrun && cat left.txt"
    expect: "1"
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/dryrun
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/dryrun/book
  git worktree add -q ../wt feature/bakery
  git refs migrate --ref-format=reftable --dry-run > ../refused.txt 2>&1
  echo $? > ../status.txt
  git worktree remove ../wt
  git refs migrate --ref-format=reftable --dry-run > /dev/null
  git repo info references.format > ../format.txt
  ls -A .git | grep -c "^ref_migration" > ../left.txt
  cat ../refused.txt ../status.txt ../format.txt ../left.txt
```

```task
id: reftable-migrate-and-verify
title: Migrate, then prove nothing moved
goal: |
  Work in `~/lab/refs-and-storage/migrate/book`. Migrate it to the reftable format, then write four files in the directory above the book:

  - `../fmt.txt`: two lines, the `references.format` line and the value of `extensions.refstorage`;
  - `../verify.txt`: the exit status of `git refs verify --strict` afterwards;
  - `../refs.txt`: the output of `git show-ref`;
  - `../reflog.txt`: the reasons in the reflog of `main`, one per line, with nothing else on the line.
hints:
  - '`git refs migrate --ref-format=reftable` with no other options carries the reflogs across.'
  - '`git config get extensions.refstorage` reads the second line.'
  - '`%gs` on its own prints the reason.'
checks:
  - name: The format and its marker
    run: "cd /home/learner/lab/refs-and-storage/migrate && cat fmt.txt"
    expect: |
      references.format=reftable
      reftable
  - name: The new store is consistent
    run: "cd /home/learner/lab/refs-and-storage/migrate && cat verify.txt"
    expect: "0"
  - name: Every ref came across
    run: "cd /home/learner/lab/refs-and-storage/migrate && cat refs.txt"
    expect: |
      fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
      d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
      29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
      29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/remotes/origin/main
      56494d86e21d9cbc61c1971192bfd813d732ea61 refs/tags/v1
      dc67111c991eaaea3fa7e625ec508e54795eeb43 refs/tags/v2
      88728855a76e62849d106f88b5de087758e23f15 refs/tags/v2.1
  - name: And so did the log
    run: "cd /home/learner/lab/refs-and-storage/migrate && cat reflog.txt"
    expect: |
      commit: book: the mill
      commit: book: an earlier opening
      commit (initial): book: the opening page
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/migrate
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/migrate/book
  git refs migrate --ref-format=reftable
  git repo info references.format > ../fmt.txt
  git config get extensions.refstorage >> ../fmt.txt
  git refs verify --strict
  echo $? > ../verify.txt
  git show-ref > ../refs.txt
  git reflog show --format="%gs" main > ../reflog.txt
  cat ../fmt.txt ../verify.txt ../refs.txt ../reflog.txt
```

```task
id: reftable-round-trip
title: There and back again
goal: |
  Work in `~/lab/refs-and-storage/round/book`. Migrate it to reftable, create two branches called `one` and `two` both pointing at `main` with `git update-ref`, compact the stack, then migrate back to the files format.

  Write four files in the directory above the book:

  - `../tables.txt`: two lines, the number of tables listed in `tables.list` after the two branches were created, and the number after compacting;
  - `../fmt.txt`: the `references.format` line at the end;
  - `../loose.txt`: the number of loose ref files under `.git/refs` at the end;
  - `../logs.txt`: the names in `.git/logs/refs/heads` at the end.
hints:
  - '`wc -l < .git/reftable/tables.list` counts the tables.'
  - '`git refs optimize --all` compacts the stack.'
  - '`find .git/refs -type f | wc -l` counts loose refs, and finds none.'
checks:
  - name: Two tables, then one
    run: "cd /home/learner/lab/refs-and-storage/round && cat tables.txt"
    expect: |
      2
      1
  - name: Back where it started
    run: "cd /home/learner/lab/refs-and-storage/round && cat fmt.txt"
    expect: "references.format=files"
  - name: And everything landed packed
    run: "cd /home/learner/lab/refs-and-storage/round && cat loose.txt"
    expect: "0"
  - name: The logs came back too
    run: "cd /home/learner/lab/refs-and-storage/round && cat logs.txt"
    expect: |
      feature
      main
      one
      release
      two
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/round
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/round/book
  git refs migrate --ref-format=reftable
  git update-ref refs/heads/one main
  git update-ref refs/heads/two main
  wc -l < .git/reftable/tables.list > ../tables.txt
  git refs optimize --all
  wc -l < .git/reftable/tables.list >> ../tables.txt
  git refs migrate --ref-format=files
  git repo info references.format > ../fmt.txt
  find .git/refs -type f | wc -l > ../loose.txt
  ls .git/logs/refs/heads > ../logs.txt
  cat ../tables.txt ../fmt.txt ../loose.txt ../logs.txt
```

## Check yourself

```quiz
id: reftable-what-records-the-choice
question: "A repository has been migrated to reftable. What on disk tells an older Git not to touch it?"
options:
  - id: a
    text: "`core.repositoryformatversion` is 1 and `extensions.refstorage` is set, and a Git that does not know the extension refuses the repository"
    correct: true
  - id: b
    text: "The `.git/reftable` directory, which older versions skip"
  - id: c
    text: "The stub `HEAD` pointing at an invalid ref name"
  - id: d
    text: "Nothing — older versions read reftable as an empty ref store"
explanation: |
  Format version 1 is the mechanism that lets a repository declare extensions, and the rule is that a Git which does not recognise an extension must refuse the repository rather than guess. Without it, an old client would see an empty `refs` directory and no `packed-refs` and conclude the repository has no branches, which is the failure mode the version bump exists to prevent.
```

```quiz
id: reftable-dry-run-leftover
question: "`git refs migrate --ref-format=reftable --dry-run` succeeded. What is the state of the repository?"
options:
  - id: a
    text: "Unchanged in format, with the built store left in a `ref_migration` directory inside `.git` for you to inspect or delete"
    correct: true
  - id: b
    text: "Migrated, because a dry run converts and then converts back"
  - id: c
    text: "Unchanged, with nothing written anywhere"
  - id: d
    text: "Unchanged, with the new store written outside the repository in a temporary directory"
explanation: |
  The dry run does the whole conversion into a directory beside the real store, reports where it put it, and stops. The repository still reports its old format. Nothing removes that directory for you, so a dry run on a real repository should be followed by deleting it — otherwise the next person to look in `.git` finds a second ref store and has to work out which one is live.
```

```quiz
id: reftable-what-breaks
question: "After a migration to reftable, which of these is most likely to break?"
options:
  - id: a
    text: "A deployment script that reads `.git/refs/heads/main` directly to find the deployed commit"
    correct: true
  - id: b
    text: "`git push`, because the wire protocol carries the storage format"
  - id: c
    text: "Annotated tags, because reftable cannot store a tag object name"
  - id: d
    text: "The working tree, because the migration rewrites the index"
explanation: |
  Every command that goes through Git keeps working, because the backend sits below all of them, and the protocol never carried a storage format in the first place. What breaks is code that bypasses Git and reads the files: a script catting a ref file, a prompt parsing `packed-refs`, a tool globbing `.git/logs`. Replace those with `git rev-parse`, `git for-each-ref` and `git reflog` before migrating, not after.
```

```quiz
id: reftable-table-stack
question: "Why does each `git update-ref` in a reftable repository add a table to `tables.list` instead of modifying the existing one?"
options:
  - id: a
    text: "Tables are append-only, so a write is a new table and a compaction merges them later"
    correct: true
  - id: b
    text: "Because `tables.list` has a one-line-per-command format required by the specification"
  - id: c
    text: "Because each table can hold only one ref"
  - id: d
    text: "Because the previous table is locked by the reflog"
explanation: |
  The append-only stack is the whole design: a transaction writes one new table and adds one line to `tables.list`, so a batch of ref updates is atomic without locking the entire store, and no existing bytes are rewritten. Reads consult the stack newest-first. Compaction with `git refs optimize` merges the stack back down, which is the cost that the files format pays on every pack instead.
```
