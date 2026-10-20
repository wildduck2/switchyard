---
id: atomic-reference-transactions
title: "Atomic reference transactions"
summary: "`git update-ref` is the only supported way to change a ref, and every form of it takes an old value you can be held to. This lesson guards single updates, feeds batches to `--stdin` and watches one bad line roll the whole batch back, drives a transaction by hand with `start`, `prepare`, `commit` and `abort`, and handles symbolic refs with `--no-deref`."
minutes: 95
objectives:
  - "Give `git update-ref` an expected old value and watch it refuse a stale update"
  - "Use the all-zero object name to mean *this ref must not exist yet*"
  - "Delete a ref with a guard, and tell the status 1 failure from the status 128 one"
  - "Write a batch of `create`, `update` and `delete` commands for `git update-ref --stdin`"
  - "Watch one bad line in a batch leave every ref in it unchanged"
  - "Assert a ref's value without changing anything, with `verify`"
  - "Drive a transaction by hand with `start`, `prepare`, `commit` and `abort`"
  - "Create, verify, update and delete symbolic refs from a batch with `--no-deref`"
  - "Turn dereferencing off for one batch with the `option no-deref` line"
  - "Feed NUL-separated input with `-z`, and record a reflog message with `-m`"
sources:
  - title: "git-update-ref(1)"
    url: https://git-scm.com/docs/git-update-ref
  - title: "git-symbolic-ref(1)"
    url: https://git-scm.com/docs/git-symbolic-ref
resources:
  - title: "git-show-ref(1)"
    url: https://git-scm.com/docs/git-show-ref
    kind: reference
    note: "The read-only half of the same question, from the previous lesson."
  - title: "Git Internals — Git References"
    url: https://git-scm.com/book/en/v2/Git-Internals-Git-References
    kind: article
    note: "What a ref update has to write, and why a lock file is involved."
---

## Changing a ref safely

Writing a ref by hand — editing a file under `.git/refs` — is wrong for three reasons: the ref may be packed and not have a file at all, the write is not atomic, and nothing records it in the reflog. `git update-ref` is the supported way, and everything else in Git that moves a branch goes through it.

```console runnable
$ git show-ref --heads
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0

$ M=$(git rev-parse main)

$ P=$(git rev-parse main~1)

$ Q=$(git rev-parse main~2)

$ Z=0000000000000000000000000000000000000000

$ echo $M; echo $P; echo $Q
d382c36e2247d971aa504b7b5f0682a4f3c95608
29a9f8dab29878728dcc96dd9466e1a91d778f84
56494d86e21d9cbc61c1971192bfd813d732ea61
```

Three branches, and three object names to work with: the tip of `main`, the commit before it, and the one before that. `Z` is forty zeros, which `update-ref` reads as "no object" — it will come up shortly.

```console runnable
$ git update-ref refs/heads/winter $P

$ git rev-parse refs/heads/winter
29a9f8dab29878728dcc96dd9466e1a91d778f84

$ git update-ref refs/heads/winter $M $P

$ git rev-parse refs/heads/winter
d382c36e2247d971aa504b7b5f0682a4f3c95608

$ git update-ref refs/heads/winter $P $P; print "status $?"
fatal: update_ref failed for ref 'refs/heads/winter': cannot lock ref 'refs/heads/winter': is at d382c36e2247d971aa504b7b5f0682a4f3c95608 but expected 29a9f8dab29878728dcc96dd9466e1a91d778f84
status 128

$ git rev-parse refs/heads/winter
d382c36e2247d971aa504b7b5f0682a4f3c95608
```

The first form, `git update-ref <ref> <new>`, creates the ref if it is missing and moves it if it is not, with no questions asked. The second form adds an expected old value: `git update-ref refs/heads/winter $M $P` says "set it to `$M`, but only if it is at `$P` right now". It was, so the update went through.

The third attempt is the same command run again, and the old value is now wrong. The command refuses: `fatal: update_ref failed for ref 'refs/heads/winter': cannot lock ref 'refs/heads/winter'`, followed by the value it found and the value it expected, and it exits 128. The ref is untouched afterwards.

That guard is the whole safety mechanism of the ref store. Two processes that both read a ref, decide what to do and then write it back will race; two processes that both pass the value they read as the expected old value cannot, because the second one is told what happened and can start over. Every push, every fetch and every rebase supplies one.

## Saying "it must not exist"

```console runnable
$ git update-ref refs/heads/spring $M $Z

$ git rev-parse refs/heads/spring
d382c36e2247d971aa504b7b5f0682a4f3c95608

$ git update-ref refs/heads/spring $P $Z; print "status $?"
fatal: update_ref failed for ref 'refs/heads/spring': cannot lock ref 'refs/heads/spring': reference already exists
status 128
```

Forty zeros as the old value means "there must be no such ref". The first command creates `refs/heads/spring`; the second, run when the ref already exists, fails with `cannot lock ref 'refs/heads/spring': reference already exists` and status 128.

This is how a tool creates a ref without the risk of clobbering one that appeared in between. It is also why the same forty zeros appear in hook arguments and in push output: in Git's ref protocol, the all-zero object name is the standard spelling of absence, on either side of an update.

## Deleting, and two kinds of failure

```console runnable
$ git update-ref -d refs/heads/spring

$ git rev-parse --verify --quiet refs/heads/spring; print "status $?"
status 1

$ git update-ref -d refs/heads/winter $P; print "status $?"
error: cannot lock ref 'refs/heads/winter': is at d382c36e2247d971aa504b7b5f0682a4f3c95608 but expected 29a9f8dab29878728dcc96dd9466e1a91d778f84
status 1

$ git update-ref -d refs/heads/winter $M; print "status $?"
status 0

$ git show-ref --heads
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
```

`-d` deletes. Without an old value it deletes whatever is there; with one, it deletes only if the ref is at that value.

Look at the two failures side by side. The stale *update* above printed `fatal:` and exited 128. The stale *delete* here prints `error: cannot lock ref ...` — no `fatal:` — and exits **1**. Same cause, different severity, because deletion failures are reported through a path that treats them as ordinary errors. A script that tests for a specific status has to know which of the two it is running.

Deleting with the correct old value succeeds silently, and the branch list is back to the three it started with.

## A batch on standard input

One `update-ref` call changes one ref. `--stdin` reads a list of commands and applies all of them, or none.

```console runnable
$ printf "create refs/heads/a %s\ncreate refs/heads/b %s\n" $M $P > ../batch1.txt

$ cat ../batch1.txt
create refs/heads/a d382c36e2247d971aa504b7b5f0682a4f3c95608
create refs/heads/b 29a9f8dab29878728dcc96dd9466e1a91d778f84

$ git update-ref --stdin < ../batch1.txt

$ git show-ref --heads
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/a
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/b
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
```

Each line is a command, a ref name and the values that command needs, separated by spaces. `create <ref> <new>` makes a ref that must not already exist. The file is ordinary text, which is the point: a program generates it, hands it to one `update-ref`, and either every ref moves or nothing does.

`update <ref> <new> <old>` is the guarded move, and `<old>` is optional in the grammar but almost never omitted on purpose.

```console runnable
$ printf "update refs/heads/a %s %s\nupdate refs/heads/b %s %s\n" $P $M $M $Q > ../batch2.txt

$ cat ../batch2.txt
update refs/heads/a 29a9f8dab29878728dcc96dd9466e1a91d778f84 d382c36e2247d971aa504b7b5f0682a4f3c95608
update refs/heads/b d382c36e2247d971aa504b7b5f0682a4f3c95608 56494d86e21d9cbc61c1971192bfd813d732ea61

$ git update-ref --stdin < ../batch2.txt; print "status $?"
fatal: cannot lock ref 'refs/heads/b': is at 29a9f8dab29878728dcc96dd9466e1a91d778f84 but expected 56494d86e21d9cbc61c1971192bfd813d732ea61
status 128

$ git show-ref --heads
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/a
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/b
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
```

The first line of that batch is fine: `refs/heads/a` really is at `$M`. The second names an old value for `refs/heads/b` that is wrong. The whole batch fails with `fatal: cannot lock ref 'refs/heads/b'` and status 128 — and `refs/heads/a` is still at its original value. The update that could have succeeded did not happen.

```console runnable
$ printf "update refs/heads/a %s %s\ncreate refs/heads/b %s\n" $P $M $M > ../batch3.txt

$ git update-ref --stdin < ../batch3.txt; print "status $?"
fatal: cannot lock ref 'refs/heads/b': reference already exists
status 128

$ git rev-parse refs/heads/a refs/heads/b
d382c36e2247d971aa504b7b5f0682a4f3c95608
29a9f8dab29878728dcc96dd9466e1a91d778f84
```

The same thing with a different cause: `create` on a ref that already exists. `refs/heads/a` is still where it was, and `refs/heads/b` too. Any failure anywhere in the batch is a failure of the batch.

That is the property worth the whole command. Moving three branches with three separate `update-ref` calls can leave you with one, two or three of them moved if something goes wrong halfway. One batch has two outcomes.

```console runnable
$ printf "create refs/heads/c %s\ndelete refs/heads/b %s\n" $Q $P > ../batch4.txt

$ cat ../batch4.txt
create refs/heads/c 56494d86e21d9cbc61c1971192bfd813d732ea61
delete refs/heads/b 29a9f8dab29878728dcc96dd9466e1a91d778f84

$ git update-ref --stdin < ../batch4.txt

$ git show-ref --heads
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/a
56494d86e21d9cbc61c1971192bfd813d732ea61 refs/heads/c
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
```

`delete <ref> <old>` rounds out the set, and commands of different kinds mix freely in one batch: `refs/heads/c` is created and `refs/heads/b` is deleted in the same transaction.

## Asserting without changing

```console runnable
$ printf "verify refs/heads/a %s\n" $M > ../v1.txt

$ git update-ref --stdin < ../v1.txt; print "status $?"
status 0

$ printf "verify refs/heads/a %s\n" $P > ../v2.txt

$ git update-ref --stdin < ../v2.txt; print "status $?"
fatal: cannot lock ref 'refs/heads/a': is at d382c36e2247d971aa504b7b5f0682a4f3c95608 but expected 29a9f8dab29878728dcc96dd9466e1a91d778f84
status 128

$ printf "verify refs/heads/nope %s\n" $Z > ../v3.txt

$ git update-ref --stdin < ../v3.txt; print "status $?"
status 0
```

`verify <ref> <old>` changes nothing. It asserts that the ref is at the value given, and fails the transaction if it is not. On its own it is a slightly awkward way to ask a question — `git rev-parse` is easier — but inside a batch it is a precondition: "move these two refs, but only if that third one has not moved."

The last case is the one to remember: `verify` against forty zeros succeeds when the ref does not exist. The zeros mean absence here exactly as they did for `update`, so `verify refs/heads/nope 0000...` is how a batch says "and this ref must still be missing".

## Driving the transaction by hand

A batch is already a transaction, run from start to finish. Four commands let you open it, hold it and decide later.

```console runnable
$ printf "start\nupdate refs/heads/a %s %s\nprepare\ncommit\n" $P $M > ../tx1.txt

$ cat ../tx1.txt
start
update refs/heads/a 29a9f8dab29878728dcc96dd9466e1a91d778f84 d382c36e2247d971aa504b7b5f0682a4f3c95608
prepare
commit

$ git update-ref --stdin < ../tx1.txt
start: ok
prepare: ok
commit: ok

$ git rev-parse refs/heads/a
29a9f8dab29878728dcc96dd9466e1a91d778f84

$ printf "start\nupdate refs/heads/a %s %s\nprepare\nabort\n" $M $P > ../tx2.txt

$ git update-ref --stdin < ../tx2.txt
start: ok
prepare: ok
abort: ok

$ git rev-parse refs/heads/a
29a9f8dab29878728dcc96dd9466e1a91d778f84
```

`start` opens a transaction explicitly. `prepare` takes the locks and checks every old value, but does not yet move anything. `commit` completes it. Each of the three prints its own `ok` line, so you can see which stage you reached.

`abort` is the other ending: the second batch prepares exactly the same way, then throws the transaction away, and `refs/heads/a` has not moved. Between `prepare` and `commit` the refs are locked but unchanged, which is what a program wants when it must do something else — write a file, call a server — that has to succeed before the refs may move. If that something fails, it aborts and nothing was half done.

Without `start`, a batch is implicitly one transaction that is prepared and committed when standard input ends, which is why every batch above behaved atomically without saying so.

## Symbolic refs in a batch

A symbolic ref holds the name of another ref rather than an object name. `HEAD` is the obvious one. Four batch commands handle them, and all four need dereferencing switched off.

```console runnable
$ printf "symref-create refs/heads/alias refs/heads/main\n" > ../s1.txt

$ git update-ref --no-deref --stdin < ../s1.txt

$ git symbolic-ref refs/heads/alias
refs/heads/main

$ printf "symref-verify refs/heads/alias refs/heads/main\n" > ../s2.txt

$ git update-ref --no-deref --stdin < ../s2.txt; print "status $?"
status 0

$ git update-ref --stdin < ../s2.txt; print "status $?"
fatal: symref-verify: cannot operate with deref mode
status 128

$ printf "symref-update refs/heads/alias refs/heads/release/1.0\n" > ../s3.txt

$ git update-ref --no-deref --stdin < ../s3.txt

$ git symbolic-ref refs/heads/alias
refs/heads/release/1.0
```

`symref-create <ref> <target>` makes one. `git symbolic-ref` confirms that `refs/heads/alias` now points at `refs/heads/main` rather than at a commit.

`symref-verify <ref> <target>` asserts the target, and it only works under `--no-deref`. Run the same batch without that option and it refuses before doing anything: `fatal: symref-verify: cannot operate with deref mode`, status 128. The reason is that in the default mode every ref name is resolved all the way down to an object before the transaction sees it, so a symbolic ref is indistinguishable from the thing it points at — there is nothing left to verify. `symref-update` and `symref-delete` refuse for the same reason.

`symref-update <ref> <target>` repoints it, and the next `git symbolic-ref` shows `refs/heads/release/1.0`.

## One batch, no dereferencing

```console runnable
$ printf "option no-deref\nupdate refs/heads/alias %s\n" $Q > ../s4.txt

$ cat ../s4.txt
option no-deref
update refs/heads/alias 56494d86e21d9cbc61c1971192bfd813d732ea61

$ git update-ref --stdin < ../s4.txt

$ git symbolic-ref -q refs/heads/alias; print "status $?"
status 1

$ git rev-parse refs/heads/alias; git rev-parse refs/heads/release/1.0
56494d86e21d9cbc61c1971192bfd813d732ea61
29a9f8dab29878728dcc96dd9466e1a91d778f84
```

`option no-deref` is `--no-deref` written as a line in the batch instead of as a command-line flag; it applies to the command that follows it. Here it makes an ordinary `update` act on `refs/heads/alias` itself rather than on `refs/heads/release/1.0`, which is what `alias` points at.

The result is that `refs/heads/alias` stops being symbolic: `git symbolic-ref -q` finds nothing there and exits 1, `git rev-parse` reports the commit that was written into it, and `refs/heads/release/1.0` is exactly where it was. Without the option, the same `update` line would have moved `release/1.0` and left `alias` pointing at it — which is the behaviour you want when a branch is checked out and `HEAD` is symbolic, and emphatically not what you want when you are rewriting the symbolic ref itself.

## Input that can hold anything

```console runnable
$ printf "delete refs/heads/alias\0%s\0" $Q > ../z1.txt

$ od -c ../z1.txt | head -3
0000000   d   e   l   e   t   e       r   e   f   s   /   h   e   a   d
0000020   s   /   a   l   i   a   s  \0   5   6   4   9   4   d   8   6
0000040   e   2   1   d   9   c   b   c   6   1   c   1   9   7   1   1

$ git update-ref -z --stdin < ../z1.txt

$ git rev-parse --verify --quiet refs/heads/alias; print "status $?"
status 1
```

With `-z`, the fields are separated by NUL bytes instead of spaces and newlines, exactly as `git ls-files -z` and `xargs -0` do it. `od -c` shows the two fields of this `delete` with a `\0` between them and another at the end. Ref names cannot contain spaces, so the plain format is safe for refs — but the values of an `option` line, and the quoting rules the plain format applies to names, are both easier to get wrong than to get right when the input is generated. A generator that emits `-z` never has to quote anything.

## Leaving a note

```console runnable
$ git update-ref -m "winter opens" refs/heads/winter $P

$ git update-ref -m "winter follows the mill" refs/heads/winter $M $P

$ git reflog show refs/heads/winter
d382c36 refs/heads/winter@{0}: winter follows the mill
29a9f8d refs/heads/winter@{1}: winter opens
```

`-m` records a message in the reflog alongside the change. Without it the reflog entry still happens, with an empty message, which is much less useful six months later when you are trying to work out which tool moved a branch.

`git reflog show` lists the entries newest first with the object name each change produced: `winter follows the mill` at `@{0}`, `winter opens` at `@{1}`. Branch reflogs are kept by default; refs outside `refs/heads` need `--create-reflog` before they get one. Recovering from a reflog is [[undo-and-recovery]]; the policy that decides how long the entries survive is two lessons further on in this module.

## When the input is wrong

```console runnable
$ printf "frobnicate refs/heads/a %s\n" $M > ../e1.txt

$ git update-ref --stdin < ../e1.txt; print "status $?"
fatal: unknown command: frobnicate refs/heads/a d382c36e2247d971aa504b7b5f0682a4f3c95608

status 128

$ printf "create refs/heads/bad..name %s\n" $M > ../e2.txt

$ git update-ref --stdin < ../e2.txt; print "status $?"
fatal: invalid ref format: refs/heads/bad..name
status 128

$ printf "create refs/heads/d\n" > ../e3.txt

$ git update-ref --stdin < ../e3.txt; print "status $?"
fatal: create refs/heads/d: missing <new-oid>
status 128

$ printf "update refs/heads/a %s %s\nupdate refs/heads/a %s %s\n" $P $M $Q $P > ../e4.txt

$ git update-ref --stdin < ../e4.txt; print "status $?"
fatal: multiple updates for ref 'refs/heads/a' not allowed
status 128
```

Four ways a batch can be rejected before anything moves, all with status 128:

- an unrecognised command — the whole line is quoted back after `fatal: unknown command:`;
- a ref name that `git check-ref-format` would reject, reported as `invalid ref format`;
- a command missing an argument it needs, named precisely: `missing <new-oid>`;
- two commands for the same ref in one batch, which is `multiple updates for ref 'refs/heads/a' not allowed` — a transaction has one outcome per ref, so even two updates that would compose are refused.

All four are parse-time or precondition failures, so the transaction never reaches `prepare` and no lock is taken. That is why a generated batch is safe to hand over whole: a typo in line 900 stops lines 1 to 899 from happening.

## Practice

```task
id: tx-guard-every-change
title: Guard every single update
goal: |
  Work in `~/lab/refs-and-storage/guarded/book`.

  Using one `git update-ref` invocation per step, and an expected old value on every one of them:

  - create `refs/heads/winter` at `main~1`, with the reflog message `winter opens`, in a way that would fail if the ref already existed;
  - move it to `main`, guarded on the value it had, with the message `winter follows the mill`;
  - write `../statuses.txt`, three lines, the exit status of: running that same move a second time; `git update-ref -d refs/heads/release/1.0` guarded on **`main`'s** object name; and the same delete guarded on the value `release/1.0` really has.
hints:
  - 'Forty zeros as the old value means the ref must not exist yet.'
  - '`git update-ref -m "<message>" <ref> <new> <old>`.'
  - 'A stale update exits 128; a stale delete exits 1.'
checks:
  - name: Winter ended up on the mill
    run: "cd /home/learner/lab/refs-and-storage/guarded/book && git rev-parse refs/heads/winter"
    expect: "d382c36e2247d971aa504b7b5f0682a4f3c95608"
  - name: The three statuses
    run: "cd /home/learner/lab/refs-and-storage/guarded && cat statuses.txt"
    expect: |
      128
      1
      0
  - name: What is left
    run: "cd /home/learner/lab/refs-and-storage/guarded/book && git show-ref --heads"
    expect: |
      fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
      d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
      d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/winter
  - name: Both changes are in the reflog
    run: "cd /home/learner/lab/refs-and-storage/guarded/book && git reflog show refs/heads/winter"
    expect: |
      d382c36 refs/heads/winter@{0}: winter follows the mill
      29a9f8d refs/heads/winter@{1}: winter opens
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/guarded
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/guarded/book
  M=$(git rev-parse main)
  P=$(git rev-parse main~1)
  Z=0000000000000000000000000000000000000000
  git update-ref -m "winter opens" refs/heads/winter $P $Z
  git update-ref -m "winter follows the mill" refs/heads/winter $M $P
  git update-ref -m "winter follows the mill" refs/heads/winter $M $P; echo $? > ../statuses.txt
  git update-ref -d refs/heads/release/1.0 $M; echo $? >> ../statuses.txt
  git update-ref -d refs/heads/release/1.0 $P; echo $? >> ../statuses.txt
  cat ../statuses.txt
  git show-ref --heads
```

```task
id: tx-one-batch-or-none
title: One batch or none of it
goal: |
  Work in `~/lab/refs-and-storage/batch/book`.

  Write a batch file `../good.txt` that does all three of these in one transaction, then apply it with `git update-ref --stdin`:

  - create `refs/heads/alpha` at `main~2`;
  - update `refs/heads/release/1.0` to `main`, guarded on the value it has;
  - delete `refs/heads/feature/bakery`, guarded on the value it has.

  Then write a second batch `../bad.txt` with two lines: update `refs/heads/alpha` to `main` guarded on its real value, and update `refs/heads/main` to `main~1` guarded on `main~2` — which is wrong. Apply it, putting its error output in `../bad-error.txt` and its exit status in `../bad-status.txt`.
hints:
  - 'Build the files with `printf`, one line per command, values in full.'
  - 'Capture the status straight after the command: `... 2> ../bad-error.txt; echo $? > ../bad-status.txt`.'
  - 'Nothing in the second batch should take effect.'
checks:
  - name: The three refs the good batch left
    run: "cd /home/learner/lab/refs-and-storage/batch/book && git show-ref --heads"
    expect: |
      56494d86e21d9cbc61c1971192bfd813d732ea61 refs/heads/alpha
      d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
      d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/release/1.0
  - name: The bad batch failed
    run: "cd /home/learner/lab/refs-and-storage/batch && cat bad-status.txt"
    expect: "128"
  - name: And said why
    run: "cd /home/learner/lab/refs-and-storage/batch && cat bad-error.txt"
    expect: "fatal: cannot lock ref 'refs/heads/main': is at d382c36e2247d971aa504b7b5f0682a4f3c95608 but expected 56494d86e21d9cbc61c1971192bfd813d732ea61"
  - name: So its other line did not happen either
    run: "cd /home/learner/lab/refs-and-storage/batch && test -s bad-status.txt && cd book && git rev-parse refs/heads/alpha"
    expect: "56494d86e21d9cbc61c1971192bfd813d732ea61"
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/batch
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/batch/book
  M=$(git rev-parse main)
  P=$(git rev-parse main~1)
  Q=$(git rev-parse main~2)
  B=$(git rev-parse refs/heads/feature/bakery)
  printf "create refs/heads/alpha %s\nupdate refs/heads/release/1.0 %s %s\ndelete refs/heads/feature/bakery %s\n" $Q $M $P $B > ../good.txt
  git update-ref --stdin < ../good.txt
  printf "update refs/heads/alpha %s %s\nupdate refs/heads/main %s %s\n" $M $Q $P $Q > ../bad.txt
  git update-ref --stdin < ../bad.txt 2> ../bad-error.txt; echo $? > ../bad-status.txt
  git show-ref --heads
  cat ../bad-status.txt ../bad-error.txt
```

```task
id: tx-assert-and-abort
title: Assert, prepare, commit, abort
goal: |
  Work in `~/lab/refs-and-storage/transaction/book`.

  Three files, in the directory above the book:

  - `../verify.txt`: two lines, the exit status of a batch whose only line is `verify refs/heads/nope` against forty zeros, then the status of a batch whose only line is `verify refs/heads/feature/bakery` against **`main`'s** object name;
  - `../committed.txt`: the output of a batch that opens a transaction explicitly, updates `refs/heads/main` to `main~1` guarded on its old value, prepares it and commits it;
  - `../aborted.txt`: the output of a batch that opens a transaction, updates `refs/heads/main` back to where it started guarded on its new value, prepares it and then throws it away.

  When you are done `main` must be at the commit that was `main~1`.
hints:
  - 'The four transaction commands are `start`, `prepare`, `commit` and `abort`, each on a line of its own.'
  - 'Each of them prints a line of its own, so redirect the whole batch to the file.'
  - 'Work out the object names before you move anything.'
checks:
  - name: What verify answered
    run: "cd /home/learner/lab/refs-and-storage/transaction && cat verify.txt"
    expect: |
      0
      128
  - name: The transaction that was committed
    run: "cd /home/learner/lab/refs-and-storage/transaction && cat committed.txt"
    expect: |
      start: ok
      prepare: ok
      commit: ok
  - name: The one that was thrown away
    run: "cd /home/learner/lab/refs-and-storage/transaction && cat aborted.txt"
    expect: |
      start: ok
      prepare: ok
      abort: ok
  - name: Where main ended up
    run: "cd /home/learner/lab/refs-and-storage/transaction/book && git rev-parse refs/heads/main"
    expect: "29a9f8dab29878728dcc96dd9466e1a91d778f84"
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/transaction
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/transaction/book
  M=$(git rev-parse main)
  P=$(git rev-parse main~1)
  Z=0000000000000000000000000000000000000000
  printf "verify refs/heads/nope %s\n" $Z > ../v1.txt
  git update-ref --stdin < ../v1.txt; echo $? > ../verify.txt
  printf "verify refs/heads/feature/bakery %s\n" $M > ../v2.txt
  git update-ref --stdin < ../v2.txt 2> /dev/null; echo $? >> ../verify.txt
  printf "start\nupdate refs/heads/main %s %s\nprepare\ncommit\n" $P $M > ../tx1.txt
  git update-ref --stdin < ../tx1.txt > ../committed.txt
  printf "start\nupdate refs/heads/main %s %s\nprepare\nabort\n" $M $P > ../tx2.txt
  git update-ref --stdin < ../tx2.txt > ../aborted.txt
  cat ../verify.txt ../committed.txt ../aborted.txt
  git rev-parse refs/heads/main
```

```task
id: tx-symbolic-refs-in-batches
title: Symbolic refs from a batch
goal: |
  Work in `~/lab/refs-and-storage/symref/book`.

  Using `git update-ref --stdin`, one batch per step:

  - create a symbolic ref `refs/heads/current` pointing at `refs/heads/main`;
  - write a batch whose only line is `symref-verify refs/heads/current refs/heads/main` and run it **without** `--no-deref`, putting its exit status in `../deref.txt` and its error output in `../deref-error.txt`;
  - run the same batch with `--no-deref`, which should succeed;
  - repoint `refs/heads/current` at `refs/heads/feature/bakery`, and put what `git symbolic-ref refs/heads/current` prints into `../target.txt`;
  - finally, with a batch that carries an `option no-deref` line, turn `refs/heads/current` into a plain ref at `main~2`.
hints:
  - 'The batch commands are `symref-create`, `symref-verify`, `symref-update` and `symref-delete`.'
  - 'All four need `--no-deref` on the command line.'
  - '`option no-deref` on its own line applies to the command after it.'
checks:
  - name: Where the symbolic ref pointed
    run: "cd /home/learner/lab/refs-and-storage/symref && cat target.txt"
    expect: "refs/heads/feature/bakery"
  - name: What deref mode did to symref-verify
    run: "cd /home/learner/lab/refs-and-storage/symref && cat deref.txt"
    expect: "128"
  - name: The message it gave
    run: "cd /home/learner/lab/refs-and-storage/symref && cat deref-error.txt"
    expect: "fatal: symref-verify: cannot operate with deref mode"
  - name: And it is not symbolic any more
    run: "cd /home/learner/lab/refs-and-storage/symref/book && git rev-parse refs/heads/current && git symbolic-ref -q refs/heads/current; echo $?"
    expect: |
      56494d86e21d9cbc61c1971192bfd813d732ea61
      1
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/symref
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/symref/book
  Q=$(git rev-parse main~2)
  printf "symref-create refs/heads/current refs/heads/main\n" > ../s1.txt
  git update-ref --no-deref --stdin < ../s1.txt
  printf "symref-verify refs/heads/current refs/heads/main\n" > ../s2.txt
  git update-ref --stdin < ../s2.txt 2> ../deref-error.txt; echo $? > ../deref.txt
  git update-ref --no-deref --stdin < ../s2.txt
  printf "symref-update refs/heads/current refs/heads/feature/bakery\n" > ../s3.txt
  git update-ref --no-deref --stdin < ../s3.txt
  git symbolic-ref refs/heads/current > ../target.txt
  printf "option no-deref\nupdate refs/heads/current %s\n" $Q > ../s4.txt
  git update-ref --stdin < ../s4.txt
  cat ../target.txt ../deref.txt ../deref-error.txt
  git rev-parse refs/heads/current
```

## Check yourself

```quiz
id: tx-old-value
question: "Why does nearly every tool that moves a branch pass an expected old value to `git update-ref`?"
options:
  - id: a
    text: "Because without it, two processes that read the ref and then write it can each overwrite the other's change without noticing"
    correct: true
  - id: b
    text: "Because `update-ref` refuses to run without one"
  - id: c
    text: "Because it is the only way to get a reflog entry"
  - id: d
    text: "Because it makes the update faster — Git can skip reading the ref"
explanation: |
  Read-decide-write is a race unless the write can fail when the value changed underneath. The old value turns the write into a compare-and-swap: the loser is told `cannot lock ref ... is at X but expected Y` and can re-read and try again. A push that is rejected as non-fast-forward is this same check, several layers up.
```

```quiz
id: tx-rollback
question: "A batch of five `update` lines is fed to `git update-ref --stdin` and the fourth has a stale old value. What is the state of the refs afterwards?"
options:
  - id: a
    text: "Unchanged — all five, including the three whose guards were correct"
    correct: true
  - id: b
    text: "The first three moved, the fourth and fifth did not"
  - id: c
    text: "All five moved; the stale guard is only a warning"
  - id: d
    text: "Undefined — it depends on how fast the ref store is"
explanation: |
  The whole batch is one transaction. Every old value is checked while the locks are held, in the prepare stage, and a single mismatch aborts the lot before anything is written. That is the reason to generate a batch rather than loop over single `update-ref` calls: a loop that fails halfway leaves a state nobody designed.
```

```quiz
id: tx-prepare
question: "What is true between `prepare` and `commit` in an explicit transaction?"
options:
  - id: a
    text: "The locks are held and every old value has been checked, but no ref has been changed yet"
    correct: true
  - id: b
    text: "The refs have already moved; `commit` only writes the reflog"
  - id: c
    text: "Nothing is locked; `prepare` just validates the syntax"
  - id: d
    text: "The transaction is read-only until `abort` releases it"
explanation: |
  That gap is the point of the explicit form. A program that must do something else — write a file, call out to a server — before the refs may move can `prepare`, do it, and then `commit` or `abort` depending on the outcome. Holding locks is not free, so the gap should be short.
```

```quiz
id: tx-no-deref
question: "`symref-verify` refuses to run unless `--no-deref` is given. Why?"
options:
  - id: a
    text: "In the default mode every ref name is resolved to an object before the transaction sees it, so there is no symbolic ref left to check"
    correct: true
  - id: b
    text: "Because symbolic refs are stored in a different file that needs a separate lock"
  - id: c
    text: "Because `symref-verify` is deprecated and `--no-deref` acknowledges that"
  - id: d
    text: "Because verifying a symbolic ref would otherwise follow it forever"
explanation: |
  Dereferencing is the right default: when you update a checked-out branch through `HEAD`, you mean the branch, not `HEAD` itself. The symref commands operate on the ref as a ref, which only exists before dereferencing, so they insist the mode is off. `option no-deref` is the same switch, written inside a batch and applying to the command that follows it.
```
