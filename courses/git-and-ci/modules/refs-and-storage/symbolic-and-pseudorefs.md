---
id: symbolic-and-pseudorefs
title: "Symbolic refs and operation state"
summary: "`HEAD` is a file holding the name of another ref, and the files beside it — `FETCH_HEAD`, `ORIG_HEAD`, `MERGE_HEAD`, `CHERRY_PICK_HEAD` — are how a half-finished operation remembers what it was doing. This lesson reads and rewrites symbolic refs with `git symbolic-ref`, watches each pseudoref appear and disappear, and shows why none of them is listed by `git for-each-ref`."
minutes: 90
objectives:
  - "Read `HEAD` four ways and say what each one reports"
  - "Repoint `HEAD` with `git symbolic-ref` and see that the index and working tree do not move with it"
  - "Tell a symbolic ref from an ordinary one, including the two exit statuses"
  - "Create, inspect and delete a symbolic ref outside `HEAD`, and read `%(symref)`"
  - "Recognise a detached `HEAD` from the file, from `git symbolic-ref -q` and from `git branch --show-current`"
  - "Watch `FETCH_HEAD` be written by a fetch, and read its three columns"
  - "Watch `ORIG_HEAD` be written by a reset, and use it to undo one"
  - "Find `MERGE_HEAD` during a conflicted merge and see it removed by `--abort`"
  - "Find `CHERRY_PICK_HEAD` during a conflicted cherry-pick"
  - "Explain why pseudorefs are absent from `git for-each-ref`, `git show-ref` and `git rev-parse --all`"
sources:
  - title: "git-symbolic-ref(1)"
    url: https://git-scm.com/docs/git-symbolic-ref
  - title: "gitrevisions(7)"
    url: https://git-scm.com/docs/gitrevisions
  - title: "git-merge(1)"
    url: https://git-scm.com/docs/git-merge
resources:
  - title: "gitrepository-layout(5)"
    url: https://git-scm.com/docs/gitrepository-layout
    kind: reference
    note: "Every file this lesson reads, described where it lives."
  - title: "Git Internals — Git References"
    url: https://git-scm.com/book/en/v2/Git-Internals-Git-References
    kind: article
    note: "The chapter that introduces `HEAD` as a file."
---

## HEAD is a file with a name in it

Every other ref holds an object name. `HEAD` holds the name of a ref, and the whole idea of a current branch rests on that one indirection.

```console runnable
$ cat .git/HEAD
ref: refs/heads/main

$ git symbolic-ref HEAD
refs/heads/main

$ git symbolic-ref --short HEAD
main

$ git rev-parse HEAD
63845c69e1b63ec4c0e54a86c57af6eaab88876e

$ git rev-parse --symbolic-full-name HEAD
refs/heads/main

$ git branch --show-current
main
```

Five ways of asking, three different answers. `cat .git/HEAD` shows the file as it is on disk: the four characters `ref:`, a space, and a full ref name. `git symbolic-ref HEAD` reads it properly, through the ref store, and prints the target. `--short` abbreviates the target the way `%(refname:short)` does.

`git rev-parse HEAD` resolves the whole chain and gives the commit, which is what almost every other command wants. `git rev-parse --symbolic-full-name HEAD` stops one step earlier and gives the ref. `git branch --show-current` is the porcelain spelling of `symbolic-ref --short`, with one difference covered below.

Use `git symbolic-ref` rather than reading the file. The file is not always there to read — `HEAD` is per-worktree, so in a linked worktree it lives under `.git/worktrees/<name>/HEAD` and `.git/HEAD` belongs to someone else.

## Moving HEAD without moving anything else

`git symbolic-ref HEAD <ref>` writes the file. That is all it does.

```console runnable
$ git symbolic-ref HEAD refs/heads/night

$ cat .git/HEAD
ref: refs/heads/night

$ git rev-parse HEAD
3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128

$ git status --short
M  hours.md

$ git symbolic-ref HEAD refs/heads/main

$ git status --short
```

`HEAD` now names `refs/heads/night`, and `git rev-parse HEAD` reports that branch's commit. But the index and the working tree were not touched, so `git status` compares the files on disk against a commit they were never checked out from, and reports `hours.md` as staged and modified: `M` in the first column.

Pointing `HEAD` back at `refs/heads/main` makes the repository consistent again and `git status` goes quiet. That is the whole difference between `git symbolic-ref HEAD <ref>` and `git switch <branch>`: the porcelain command writes `HEAD` *and* updates the index and the working tree to match, and refuses when that would destroy work. The plumbing command does the one write and leaves the consequences to you.

There is one place the bare write is the right tool: changing the default branch of a bare repository, which has no working tree to update, with `git symbolic-ref HEAD refs/heads/main`.

## Which refs are symbolic

```console runnable
$ git symbolic-ref refs/heads/main; print "status $?"
fatal: ref refs/heads/main is not a symbolic ref
status 128

$ git symbolic-ref -q refs/heads/main; print "status $?"
status 1
```

Asked about a ref that holds an object name, `git symbolic-ref` fails: `fatal: ref refs/heads/main is not a symbolic ref`, status 128. With `-q` it prints nothing and exits 1 — the same quiet-makes-it-an-ordinary-answer pattern `git show-ref --verify --quiet` uses.

Nothing stops a ref other than `HEAD` from being symbolic.

```console runnable
$ git symbolic-ref refs/heads/current refs/heads/night

$ cat .git/refs/heads/current
ref: refs/heads/night

$ git symbolic-ref refs/heads/current
refs/heads/night

$ git rev-parse refs/heads/current
3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128

$ git show-ref --heads
3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128 refs/heads/current
63845c69e1b63ec4c0e54a86c57af6eaab88876e refs/heads/main
3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128 refs/heads/night

$ git for-each-ref --format='%(refname) %(objectname:short) %(symref)' refs/heads
refs/heads/current 3bf5d1c refs/heads/night
refs/heads/main 63845c6 
refs/heads/night 3bf5d1c 

$ git symbolic-ref --delete refs/heads/current

$ git show-ref --heads
63845c69e1b63ec4c0e54a86c57af6eaab88876e refs/heads/main
3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128 refs/heads/night
```

`git symbolic-ref <name> <target>` creates one anywhere. The file under `.git/refs/heads` holds `ref: refs/heads/night` instead of an object name, and the commands that read refs follow it without comment: `git rev-parse refs/heads/current` gives `night`'s commit, and `git show-ref --heads` lists `current` with that commit's object name as though it were an ordinary branch.

`%(symref)` is the field that tells them apart. It is the target for a symbolic ref and empty for every other one, so `refs/heads/current refs/heads/night` is the only row of the three with anything in the last column.

`--delete` removes a symbolic ref without following it: `refs/heads/current` goes, `refs/heads/night` stays. Deleting it with `git update-ref -d` and no `--no-deref` would have deleted `night` instead, which is the kind of mistake the previous lesson's `symref-delete` exists to avoid.

## A detached HEAD

```console runnable
$ git switch --detach HEAD~1
HEAD is now at d382c36 book: the mill

$ cat .git/HEAD
d382c36e2247d971aa504b7b5f0682a4f3c95608

$ git symbolic-ref -q HEAD; print "status $?"
status 1

$ git branch --show-current; print "status $?"
status 0

$ git rev-parse --abbrev-ref HEAD
HEAD

$ git switch -q main

$ cat .git/HEAD
ref: refs/heads/main
```

`git switch --detach` writes an object name straight into `.git/HEAD`, with no `ref:` prefix. That is the whole of what "detached" means: `HEAD` has stopped being symbolic.

Each of the three questions answers differently. `git symbolic-ref -q HEAD` prints nothing and exits 1, because there is no target. `git branch --show-current` prints nothing but exits **0** — an empty answer is a valid answer to "which branch", and a script that tests the exit status will be told everything is fine. `git rev-parse --abbrev-ref HEAD` prints the literal word `HEAD`, which is the string most prompts end up showing.

Switching back to a branch restores the `ref:` line.

## Files that are not refs

Next to `HEAD` in `.git` sit a handful of files with the same shape, written by operations that need to remember something. They are called pseudorefs: `git rev-parse` resolves them by name, but they are not in the ref store, they are not namespaced under `refs/`, and they are per-worktree.

```console runnable
$ ls .git/FETCH_HEAD; print "status $?"
ls: cannot access '.git/FETCH_HEAD': No such file or directory
status 2

$ git fetch origin
From ../origin
   d382c36..f2d1413  main       -> origin/main

$ cat .git/FETCH_HEAD
f2d1413a00a812a59189587b35cd9e5cc181fbad	not-for-merge	branch 'main' of ../origin

$ git rev-parse FETCH_HEAD
f2d1413a00a812a59189587b35cd9e5cc181fbad

$ git log --oneline -1 FETCH_HEAD
f2d1413 book: the gate is painted

$ git fetch origin main
From ../origin
 * branch            main       -> FETCH_HEAD

$ cat .git/FETCH_HEAD
f2d1413a00a812a59189587b35cd9e5cc181fbad		branch 'main' of ../origin
```

`FETCH_HEAD` does not exist in a repository that has never fetched. `git fetch origin` writes it with one line per ref fetched: the object name, a marker column, and a description of where it came from. The marker says `not-for-merge` here because the fetch brought every branch the remote's refspec covers, and none of them is the configured upstream of the current branch.

Fetching one ref by name instead changes that column: `git fetch origin main` names a single ref, so it is a merge candidate and the middle column is empty. That is the whole mechanism behind `git pull`, which is a fetch followed by a merge of `FETCH_HEAD`, and it is why `git merge FETCH_HEAD` means something sensible right after a fetch.

Each fetch rewrites the file completely. There is no history in it.

```console runnable
$ ls .git/ORIG_HEAD; print "status $?"
ls: cannot access '.git/ORIG_HEAD': No such file or directory
status 2

$ git reset --hard HEAD~1
HEAD is now at d382c36 book: the mill

$ cat .git/ORIG_HEAD
63845c69e1b63ec4c0e54a86c57af6eaab88876e

$ git rev-parse ORIG_HEAD
63845c69e1b63ec4c0e54a86c57af6eaab88876e

$ git reset --hard ORIG_HEAD
HEAD is now at 63845c6 book: a later opening

$ git rev-parse HEAD
63845c69e1b63ec4c0e54a86c57af6eaab88876e

$ cat .git/ORIG_HEAD
d382c36e2247d971aa504b7b5f0682a4f3c95608
```

`ORIG_HEAD` is written by operations that move `HEAD` a long way: reset, merge, rebase, pull. It records where `HEAD` was before, so that `git reset --hard ORIG_HEAD` undoes the last such move — which is exactly what the second reset here does, putting the branch back on `book: a later opening`.

Note the last line. After that second reset, `ORIG_HEAD` holds the commit `HEAD` was at *before the second reset*, not before the first. There is one slot and every qualifying operation overwrites it, so it is good for undoing the thing you just did and useless for anything older. The reflog, two lessons from here, is the one with history.

## State of an unfinished operation

```console runnable
$ git merge night; print "status $?"
Auto-merging hours.md
CONFLICT (content): Merge conflict in hours.md
Automatic merge failed; fix conflicts and then commit the result.
status 1

$ ls .git | sort
AUTO_MERGE
COMMIT_EDITMSG
FETCH_HEAD
HEAD
MERGE_HEAD
MERGE_MODE
MERGE_MSG
ORIG_HEAD
config
description
hooks
index
info
logs
objects
refs

$ cat .git/MERGE_HEAD
3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128

$ cat .git/MERGE_MSG
Merge branch 'night'

# Conflicts:
#	hours.md

$ git rev-parse HEAD MERGE_HEAD
63845c69e1b63ec4c0e54a86c57af6eaab88876e
3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128

$ git log --oneline -1 MERGE_HEAD
3bf5d1c book: the night shift opens
```

A merge that conflicts stops and leaves the repository in a state that can be continued or abandoned, and it writes that state into `.git`. `MERGE_HEAD` holds the commit being merged in — the other parent the commit will get when the merge is completed. `MERGE_MSG` holds the commit message that has been prepared, including the list of conflicted paths as comments. `MERGE_MODE` records whether options like `--no-ff` were given, and `AUTO_MERGE` is the tree the merge machinery produced, kept so that `git diff` can show you the conflict against it.

`git rev-parse HEAD MERGE_HEAD` gives the two parents the merge commit would have, in order. Every command that behaves differently "while a merge is in progress" is testing for `MERGE_HEAD`, including `git status`, `git commit` and the prompt in your shell.

```console runnable
$ git merge --abort

$ ls .git/MERGE_HEAD; print "status $?"
ls: cannot access '.git/MERGE_HEAD': No such file or directory
status 2

$ cat .git/ORIG_HEAD
63845c69e1b63ec4c0e54a86c57af6eaab88876e

$ git status --short
```

`git merge --abort` removes all of them and restores the working tree. `ORIG_HEAD` survives, because the merge set it when it started, and it is now the way back if the abort itself was the mistake.

```console runnable
$ git cherry-pick night; print "status $?"
Auto-merging hours.md
CONFLICT (content): Merge conflict in hours.md
error: could not apply 3bf5d1c... book: the night shift opens
hint: After resolving the conflicts, mark them with
hint: "git add/rm <pathspec>", then run
hint: "git cherry-pick --continue".
hint: You can instead skip this commit with "git cherry-pick --skip".
hint: To abort and get back to the state before "git cherry-pick",
hint: run "git cherry-pick --abort".
hint: Disable this message with "git config set advice.mergeConflict false"
status 1

$ cat .git/CHERRY_PICK_HEAD
3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128

$ git rev-parse CHERRY_PICK_HEAD
3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128

$ git cherry-pick --abort

$ ls .git/CHERRY_PICK_HEAD; print "status $?"
ls: cannot access '.git/CHERRY_PICK_HEAD': No such file or directory
status 2
```

A cherry-pick that conflicts does the same thing with its own name: `CHERRY_PICK_HEAD` holds the commit being applied, and `git cherry-pick --abort` removes it. `REVERT_HEAD`, `BISECT_LOG`, `REBASE_HEAD` and the `rebase-merge` directory are the rest of the family. The pattern never changes: a file in `$GIT_DIR`, written when the operation starts, removed when it finishes or is abandoned.

## Why they are not refs

```console runnable
$ git for-each-ref
63845c69e1b63ec4c0e54a86c57af6eaab88876e commit	refs/heads/main
3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128 commit	refs/heads/night
f2d1413a00a812a59189587b35cd9e5cc181fbad commit	refs/remotes/origin/main

$ git show-ref
63845c69e1b63ec4c0e54a86c57af6eaab88876e refs/heads/main
3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128 refs/heads/night
f2d1413a00a812a59189587b35cd9e5cc181fbad refs/remotes/origin/main

$ git rev-parse --all
63845c69e1b63ec4c0e54a86c57af6eaab88876e
3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128
f2d1413a00a812a59189587b35cd9e5cc181fbad

$ git update-ref ORIG_HEAD $(git rev-parse HEAD~1)

$ cat .git/ORIG_HEAD
d382c36e2247d971aa504b7b5f0682a4f3c95608

$ git rev-parse --verify MERGE_HEAD; print "status $?"
fatal: Needed a single revision
status 128
```

The repository has three refs. `git for-each-ref` lists three, `git show-ref` lists three, and `git rev-parse --all` prints three object names — and `FETCH_HEAD` and `ORIG_HEAD` are in none of them, even though both files exist at that moment. Neither is `HEAD`.

That is the dividing line. A ref lives under `refs/`, is enumerated by the ref store, participates in reachability, and is what `git gc` consults before deleting an object. A pseudoref is a file in `$GIT_DIR` whose name is known to `git rev-parse`; it is per-worktree, it is not enumerated, and most of the family does not count for reachability. The practical consequences are worth stating plainly:

- a pseudoref is found by name, never by listing, so a script that iterates over refs will not see one;
- it belongs to one worktree, so two worktrees can be mid-merge independently;
- `git update-ref` will write one, as the fourth command shows, because it recognises the capitalised names — but it is not creating a ref, it is writing a file;
- asking for one that does not exist fails as an unresolvable revision, `fatal: Needed a single revision`, status 128, rather than as a missing ref.

`HEAD` is the exception that earns its own treatment: it is a pseudoref by location, but it is symbolic, every worktree has one, and reachability very much does count it. Everything else in `$GIT_DIR` with a capitalised name is scaffolding for an operation that has not finished. The storage that *does* enumerate — loose files, `packed-refs`, reftable — is the next two lessons, and recovering from the moves recorded here is [[undo-and-recovery]].

## Practice

```task
id: pseudo-read-head
title: Read HEAD four ways
goal: |
  Work in `~/lab/refs-and-storage/head/book`.

  Without changing a branch, write four files in the directory above the book:

  - `../head-ref.txt`: the full ref name `HEAD` points at, as `git symbolic-ref` reports it;
  - `../head-short.txt`: the short form of the same thing;
  - `../head-raw.txt`: the contents of the file `.git/HEAD`, exactly as they are;
  - `../detached.txt`: two lines — after detaching `HEAD` at `main~1`, the contents of `.git/HEAD`, then the exit status of `git symbolic-ref -q HEAD`.
hints:
  - '`git symbolic-ref HEAD` and `git symbolic-ref --short HEAD`.'
  - '`git switch --detach main~1` detaches without moving any branch.'
  - 'Append the status with `>>` straight after the command that produced it.'
checks:
  - name: The ref HEAD named
    run: "cd /home/learner/lab/refs-and-storage/head && cat head-ref.txt"
    expect: "refs/heads/main"
  - name: Its short form
    run: "cd /home/learner/lab/refs-and-storage/head && cat head-short.txt"
    expect: "main"
  - name: The file itself
    run: "cd /home/learner/lab/refs-and-storage/head && cat head-raw.txt"
    expect: "ref: refs/heads/main"
  - name: And once it is detached
    run: "cd /home/learner/lab/refs-and-storage/head && cat detached.txt"
    expect: |
      d382c36e2247d971aa504b7b5f0682a4f3c95608
      1
setup: |
  PSEUDO_DIR=/home/learner/lab/refs-and-storage/head
  @include shared/pseudo-start.sh
solution: |
  cd ~/lab/refs-and-storage/head/book
  git symbolic-ref HEAD > ../head-ref.txt
  git symbolic-ref --short HEAD > ../head-short.txt
  cat .git/HEAD > ../head-raw.txt
  git switch -q --detach main~1
  cat .git/HEAD > ../detached.txt
  git symbolic-ref -q HEAD; echo $? >> ../detached.txt
  cat ../head-ref.txt ../head-short.txt ../head-raw.txt ../detached.txt
```

```task
id: pseudo-point-head-by-hand
title: Repoint HEAD by hand
goal: |
  Work in `~/lab/refs-and-storage/movehead/book`.

  Use `git symbolic-ref` only — no `git switch`, no `git checkout`:

  - point `HEAD` at `refs/heads/night`, then write `../status-after.txt` with the output of `git status --short` and `../rev.txt` with the object name `HEAD` now resolves to;
  - create a symbolic ref `refs/heads/current` pointing at `refs/heads/main`, and write `../symref.txt` with the one `for-each-ref` row for it, formatted as the ref name, a space, and `%(symref)`;
  - point `HEAD` back at `refs/heads/main`, delete `refs/heads/current` without following it, and write `../heads.txt` with `git show-ref --heads`.
hints:
  - 'Writing `HEAD` does not touch the index, which is the point of the first file.'
  - '`git for-each-ref --format=... refs/heads/current` prints exactly one row.'
  - '`git symbolic-ref --delete` removes the symbolic ref itself.'
checks:
  - name: The working tree disagreed
    run: "cd /home/learner/lab/refs-and-storage/movehead && cat status-after.txt"
    expect: "M  hours.md"
  - name: HEAD resolved to the night branch
    run: "cd /home/learner/lab/refs-and-storage/movehead && cat rev.txt"
    expect: "3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128"
  - name: The symbolic ref and its target
    run: "cd /home/learner/lab/refs-and-storage/movehead && cat symref.txt"
    expect: "refs/heads/current refs/heads/main"
  - name: What is left afterwards
    run: "cd /home/learner/lab/refs-and-storage/movehead && cat heads.txt"
    expect: |
      63845c69e1b63ec4c0e54a86c57af6eaab88876e refs/heads/main
      3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128 refs/heads/night
setup: |
  PSEUDO_DIR=/home/learner/lab/refs-and-storage/movehead
  @include shared/pseudo-start.sh
solution: |
  cd ~/lab/refs-and-storage/movehead/book
  git symbolic-ref HEAD refs/heads/night
  git status --short > ../status-after.txt
  git rev-parse HEAD > ../rev.txt
  git symbolic-ref refs/heads/current refs/heads/main
  git for-each-ref --format='%(refname) %(symref)' refs/heads/current > ../symref.txt
  git symbolic-ref HEAD refs/heads/main
  git symbolic-ref --delete refs/heads/current
  git show-ref --heads > ../heads.txt
  cat ../status-after.txt ../rev.txt ../symref.txt ../heads.txt
```

```task
id: pseudo-watch-them-appear
title: Make each pseudoref appear
goal: |
  Work in `~/lab/refs-and-storage/during/book`.

  Create three pseudorefs, one at a time, and record each:

  - fetch from `origin`, then write `../fetched.txt` with the object name `FETCH_HEAD` resolves to;
  - reset hard to `main~1` and then back to `ORIG_HEAD`, and write `../orig.txt` with the object name `ORIG_HEAD` holds **afterwards**;
  - start a merge of `night`, which will conflict, and write `../merging.txt` with the object name `MERGE_HEAD` holds; then abort the merge and write `../gone.txt` with the exit status of `git rev-parse --verify MERGE_HEAD`.

  When you are done the working tree must be clean and `HEAD` back where it started.
hints:
  - '`git rev-parse FETCH_HEAD` and `git rev-parse MERGE_HEAD` read them like any revision.'
  - 'Every reset overwrites `ORIG_HEAD`, so the answer is the commit you were on before the *second* one.'
  - '`git merge --abort` puts everything back; redirect the stderr of the last `rev-parse` away.'
checks:
  - name: What the fetch brought
    run: "cd /home/learner/lab/refs-and-storage/during && cat fetched.txt"
    expect: "f2d1413a00a812a59189587b35cd9e5cc181fbad"
  - name: Where ORIG_HEAD ended up, and HEAD with it
    run: "cd /home/learner/lab/refs-and-storage/during && cat orig.txt && cd book && git rev-parse HEAD"
    expect: |
      d382c36e2247d971aa504b7b5f0682a4f3c95608
      63845c69e1b63ec4c0e54a86c57af6eaab88876e
  - name: The other parent of the merge that did not happen
    run: "cd /home/learner/lab/refs-and-storage/during && cat merging.txt"
    expect: "3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128"
  - name: And it is gone after the abort
    run: "cd /home/learner/lab/refs-and-storage/during && cat gone.txt && cd book && git status --short | wc -l"
    expect: |
      128
      0
setup: |
  PSEUDO_DIR=/home/learner/lab/refs-and-storage/during
  @include shared/pseudo-start.sh
solution: |
  cd ~/lab/refs-and-storage/during/book
  git fetch origin
  git rev-parse FETCH_HEAD > ../fetched.txt
  git reset -q --hard main~1
  git reset -q --hard ORIG_HEAD
  git rev-parse ORIG_HEAD > ../orig.txt
  git merge night
  git rev-parse MERGE_HEAD > ../merging.txt
  git merge --abort
  git rev-parse --verify MERGE_HEAD 2> /dev/null; echo $? > ../gone.txt
  cat ../fetched.txt ../orig.txt ../merging.txt ../gone.txt
```

```task
id: pseudo-not-ordinary-refs
title: Show they are not in the ref store
goal: |
  Work in `~/lab/refs-and-storage/which/book`.

  Fetch from `origin` first, so that `FETCH_HEAD` exists, then write four files above the book:

  - `../listed.txt`: everything `git show-ref` prints;
  - `../resolved.txt`: the object name `FETCH_HEAD` resolves to;
  - `../absent.txt`: how many of the ref names `git for-each-ref` prints contain the text `HEAD`;
  - `../written.txt`: the contents of `.git/ORIG_HEAD` after you set it yourself with `git update-ref` to the commit `main~2`.
hints:
  - "`git for-each-ref --format='%(refname)' | grep -c HEAD` counts them."
  - '`git update-ref ORIG_HEAD <object name>` writes the file like any other ref.'
  - 'Work out the object name of `main~2` with `git rev-parse` first.'
checks:
  - name: The refs the store knows
    run: "cd /home/learner/lab/refs-and-storage/which && cat listed.txt"
    expect: |
      63845c69e1b63ec4c0e54a86c57af6eaab88876e refs/heads/main
      3bf5d1cb3cdc1ae9b1d5e0796e6249cc1e6e9128 refs/heads/night
      f2d1413a00a812a59189587b35cd9e5cc181fbad refs/remotes/origin/main
  - name: But FETCH_HEAD still resolves
    run: "cd /home/learner/lab/refs-and-storage/which && cat resolved.txt"
    expect: "f2d1413a00a812a59189587b35cd9e5cc181fbad"
  - name: None of the listed names is a pseudoref
    run: "cd /home/learner/lab/refs-and-storage/which && cat absent.txt"
    expect: "0"
  - name: And update-ref wrote the file anyway
    run: "cd /home/learner/lab/refs-and-storage/which && cat written.txt"
    expect: "29a9f8dab29878728dcc96dd9466e1a91d778f84"
setup: |
  PSEUDO_DIR=/home/learner/lab/refs-and-storage/which
  @include shared/pseudo-start.sh
solution: |
  cd ~/lab/refs-and-storage/which/book
  git fetch origin
  git show-ref > ../listed.txt
  git rev-parse FETCH_HEAD > ../resolved.txt
  git for-each-ref --format='%(refname)' | grep -c HEAD > ../absent.txt
  git update-ref ORIG_HEAD $(git rev-parse main~2)
  cat .git/ORIG_HEAD > ../written.txt
  cat ../listed.txt ../resolved.txt ../absent.txt ../written.txt
```

## Check yourself

```quiz
id: pseudo-symbolic-ref-vs-switch
question: "`git symbolic-ref HEAD refs/heads/night` left `git status` reporting a staged modification. Why?"
options:
  - id: a
    text: "It wrote `HEAD` and nothing else — the index and working tree still hold what the old branch had checked out"
    correct: true
  - id: b
    text: "It staged the difference between the two branches on purpose"
  - id: c
    text: "The night branch has uncommitted work in it"
  - id: d
    text: "`status` is wrong after a plumbing command and needs `git update-index --refresh`"
explanation: |
  `git status` compares three things: `HEAD`, the index and the working tree. Changing which commit `HEAD` names, without touching the other two, makes the comparison report a difference that nobody made. `git switch` does the three writes together, which is why it is the command to use when there is a working tree. The bare write belongs in bare repositories and in scripts that know what they are doing.
```

```quiz
id: pseudo-detached-show-current
question: "On a detached `HEAD`, `git branch --show-current` prints nothing and exits 0, while `git symbolic-ref -q HEAD` prints nothing and exits 1. Which should a script test?"
options:
  - id: a
    text: "`git symbolic-ref -q HEAD`, because its exit status distinguishes detached from on-a-branch"
    correct: true
  - id: b
    text: "`git branch --show-current`, because porcelain is always the safer choice in scripts"
  - id: c
    text: "Either — both report the same thing in the status"
  - id: d
    text: "Neither; only `cat .git/HEAD` is reliable"
explanation: |
  A script that runs `git branch --show-current` and tests the status is told everything is fine, then works with an empty branch name. `symbolic-ref -q` answers the question in the status, which is what `if` wants. `cat .git/HEAD` is the one to avoid: in a linked worktree that file is not this worktree's `HEAD`.
```

```quiz
id: pseudo-orig-head-depth
question: "You reset hard twice, then want the commit you were on before the *first* reset. Can `ORIG_HEAD` give it to you?"
options:
  - id: a
    text: "No — there is one slot and the second reset overwrote it; the reflog is where the older position survives"
    correct: true
  - id: b
    text: "Yes, as `ORIG_HEAD@{1}`"
  - id: c
    text: "Yes, as `ORIG_HEAD~1`"
  - id: d
    text: "Only if the two resets were in different worktrees"
explanation: |
  `ORIG_HEAD` is a single object name in a single file, rewritten by every operation that qualifies. `ORIG_HEAD~1` would be the parent of that commit, which is a different thing entirely, and `@{1}` syntax needs a reflog. `git reflog show HEAD` lists every position `HEAD` has held, which is what to reach for once more than one step has happened.
```

```quiz
id: pseudo-not-enumerated
question: "Why does `git for-each-ref` not list `FETCH_HEAD` even while the file exists?"
options:
  - id: a
    text: "Because it is a file in the git directory, not an entry in the ref store, and the ref store is what gets enumerated"
    correct: true
  - id: b
    text: "Because `for-each-ref` hides refs whose names are capitalised"
  - id: c
    text: "Because it would need `--include-pseudorefs`"
  - id: d
    text: "Because it only exists for the duration of the fetch"
explanation: |
  Pseudorefs are found by name and never by listing. `git rev-parse FETCH_HEAD` works because the name is special-cased; nothing iterates over them, and there is no option to make `for-each-ref` do so. That also means a tool that walks every ref to decide what is reachable will not see them, which is exactly why a half-finished operation keeps its state there rather than under `refs/`.
```
