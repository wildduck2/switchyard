---
id: reflog-policy-and-expiration
title: "Reflog policy and expiration"
summary: "Every ref that moves leaves a line in a log file under `.git/logs`, and that log is the only record of where the ref used to point. This lesson reads those logs with `git reflog show`, addresses commits through them, previews every expiry decision with `--dry-run --verbose`, separates the reachable rule from the unreachable one, and sets the policy in config instead of guessing at it."
minutes: 90
objectives:
  - "Tell the `HEAD` reflog apart from a branch reflog, and read both"
  - "Put real dates on the entries with `--date=iso` and `--date=short`"
  - "Format a log with `%gd`, `%gn`, `%ge` and `%gs`, and find the same fields in the raw file"
  - "Address a commit as `main@{1}` or by a date, and read the warning when the log does not reach that far back"
  - "Test for a log with `git reflog exists` and use its exit status"
  - "Preview every decision with `git reflog expire --dry-run --verbose` before running it for real"
  - "Separate `--expire` from `--expire-unreachable`, and see which entries each one takes"
  - "Set `gc.reflogExpire`, `gc.reflogExpireUnreachable` and a per-ref policy, and watch the preview change"
  - "Follow a log through a branch rename and a branch delete"
  - "Explain `core.logAllRefUpdates`, and why a bare repository keeps no logs by default"
  - "Remove one entry with `git reflog delete`, and know what `--updateref` moves"
sources:
  - title: "git-reflog(1)"
    url: https://git-scm.com/docs/git-reflog
  - title: "gitrevisions(7)"
    url: https://git-scm.com/docs/gitrevisions
  - title: "git-config(1) — core.logAllRefUpdates"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-corelogAllRefUpdates
resources:
  - title: "gitrepository-layout(5)"
    url: https://git-scm.com/docs/gitrepository-layout
    kind: reference
    note: "Where `logs/` sits in the repository, and what one line of it looks like."
  - title: "git-gc(1)"
    url: https://git-scm.com/docs/git-gc
    kind: reference
    note: "The command that normally runs the expiry, and the configuration it reads to do it."
---

## Two logs, not one

A ref is a name holding one object name. When it moves, the old value is gone — unless something wrote it down. Something does: every update to `HEAD` and to a branch appends a line to a log under `.git/logs`, and `git reflog` reads those lines back.

The repository below is a small book with three commits on `main`, a branch called `night` carrying one more, a switch back, two resets, and a branch called `winter` made by hand.

```console runnable
$ git reflog
d382c36 HEAD@{0}: reset: moving to ORIG_HEAD
56494d8 HEAD@{1}: reset: moving to HEAD~2
d382c36 HEAD@{2}: checkout: moving from night to main
fe40b19 HEAD@{3}: commit: bakery: cakes on friday
d382c36 HEAD@{4}: checkout: moving from main to night
d382c36 HEAD@{5}: commit: book: the mill
29a9f8d HEAD@{6}: commit: book: an earlier opening
56494d8 HEAD@{7}: commit (initial): book: the opening page

$ git reflog show main
d382c36 main@{0}: reset: moving to ORIG_HEAD
56494d8 main@{1}: reset: moving to HEAD~2
d382c36 main@{2}: commit: book: the mill
29a9f8d main@{3}: commit: book: an earlier opening
56494d8 main@{4}: commit (initial): book: the opening page
```

Two different logs, printed by two different commands with the same output format.

`git reflog` with no arguments is `git reflog show HEAD`. The `HEAD` log records every move of the current position, whatever caused it: a commit, a checkout, a reset, a merge. Reading it from the bottom up is the session as it happened — the initial commit, two more commits, a switch to `night`, a commit there, a switch back to `main`, a reset two commits back, and a reset to `ORIG_HEAD` that undid it. Eight moves, eight lines, newest first.

`git reflog show main` is a different file. It holds only the moves of `main` itself, so the two checkouts are missing — switching branches does not move `main`. Five entries: three commits and the two resets, which moved `main` because `main` was checked out at the time.

The `main@{0}` spelling in the second column is both a label and an address. It means the value `main` had zero moves ago, which is its current value; `main@{1}` is the value before the most recent move, and so on back through the file. The object name in the first column is the value the ref took in that entry, and the text after the colon is the reason, written by whichever command did the move.

## When, not just what

The ordinal spelling is useful for counting backwards and useless for answering what the branch pointed at on Tuesday. `--date` swaps the ordinal for the entry's timestamp.

```console runnable
$ git reflog show --date=iso main
d382c36 main@{2026-09-07 07:00:00 +0000}: reset: moving to ORIG_HEAD
56494d8 main@{2026-09-06 07:00:00 +0000}: reset: moving to HEAD~2
d382c36 main@{2026-09-03 07:00:00 +0000}: commit: book: the mill
29a9f8d main@{2026-09-02 07:00:00 +0000}: commit: book: an earlier opening
56494d8 main@{2026-09-01 07:00:00 +0000}: commit (initial): book: the opening page

$ git reflog show --date=short -n 3 main
d382c36 main@{2026-09-07}: reset: moving to ORIG_HEAD
56494d8 main@{2026-09-06}: reset: moving to HEAD~2
d382c36 main@{2026-09-03}: commit: book: the mill
```

With `--date=iso` the second column becomes `main@{2026-09-07 07:00:00 +0000}`, the moment the entry was written, with the offset of the timezone it was written in. These are real addresses as well as labels: anything that takes a revision takes that spelling. `--date=short` trims it to the day, and `-n 3` limits the output to the newest three entries the way it does for `git log`.

The timestamp belongs to the log entry, not to the commit. An entry written by a reset carries the time of the reset, while the commit it points at keeps the date it was authored and committed — which is why the reset entries above are dated the sixth and seventh while the commit they moved to was made on the third.

## The fields, and where they come from

The reflog is a log, so `git log` can print it with `-g` and the same format placeholders, and `git reflog show` accepts `--format` directly.

```console runnable
$ git reflog show --format="%gd %h %gs" -n 3 main
main@{0} d382c36 reset: moving to ORIG_HEAD
main@{1} 56494d8 reset: moving to HEAD~2
main@{2} d382c36 commit: book: the mill

$ git log -g --format="%gD|%gn|%ge|%gs" -1 main
main@{0}|Day Baker|day@yard.example|reset: moving to ORIG_HEAD
```

Four placeholders carry the reflog fields. `%gd` is the short selector, `main@{0}`, honouring whatever `--date` is in force; `%gD` is the long form that spells the ref out in full. `%gn` and `%ge` are the name and address of the person who made the move — the identity in the log line, not the author of the commit. `%gs` is the subject: the reason text. Everything else in a format string still refers to the commit the entry points at, so `%h` is that commit's abbreviated name and `%s` would be its message, not the reflog reason.

## The files behind it

There is no index and no database here. Each log is a plain file whose path mirrors the ref name.

```console runnable
$ find .git/logs -type f | sort
.git/logs/HEAD
.git/logs/refs/heads/main
.git/logs/refs/heads/night
.git/logs/refs/heads/winter

$ cat .git/logs/refs/heads/main
0000000000000000000000000000000000000000 56494d86e21d9cbc61c1971192bfd813d732ea61 Day Baker <day@yard.example> 1788246000 +0000	commit (initial): book: the opening page
56494d86e21d9cbc61c1971192bfd813d732ea61 29a9f8dab29878728dcc96dd9466e1a91d778f84 Day Baker <day@yard.example> 1788332400 +0000	commit: book: an earlier opening
29a9f8dab29878728dcc96dd9466e1a91d778f84 d382c36e2247d971aa504b7b5f0682a4f3c95608 Day Baker <day@yard.example> 1788418800 +0000	commit: book: the mill
d382c36e2247d971aa504b7b5f0682a4f3c95608 56494d86e21d9cbc61c1971192bfd813d732ea61 Day Baker <day@yard.example> 1788678000 +0000	reset: moving to HEAD~2
56494d86e21d9cbc61c1971192bfd813d732ea61 d382c36e2247d971aa504b7b5f0682a4f3c95608 Day Baker <day@yard.example> 1788764400 +0000	reset: moving to ORIG_HEAD
```

Four files: one for `HEAD`, one per branch. A tag has no log, because a tag is not expected to move; `refs/remotes` logs exist only once a fetch has written one.

One line per move, oldest first — the opposite order from the command, which reads the file and prints it backwards. Each line is five fields: the object name before the move, the object name after it, the identity, the time as seconds since the epoch with a timezone offset, and then a tab followed by the reason. The first line's old value is forty zeros, the spelling Git uses for nothing at all, because before the initial commit the ref did not exist.

Reading the pairs down the file reconstructs the chain: each line's old value is the previous line's new value. The fourth line goes from the mill commit back to the opening page, which is the reset two commits back; the fifth goes forward again, which is the reset to `ORIG_HEAD`. Nothing is deleted when a ref moves backwards — a line is appended.

## Addressing through the log

Because the log records values the ref no longer holds, the `@{}` spelling reaches commits that nothing else points at.

```console runnable
$ git rev-parse "main@{1}"
56494d86e21d9cbc61c1971192bfd813d732ea61

$ git show -s --format=%s "main@{3}"
book: an earlier opening

$ git rev-parse "main@{2026-09-02T12:00:00}"
29a9f8dab29878728dcc96dd9466e1a91d778f84

$ git rev-parse "main@{2026-08-01T12:00:00}"
warning: log for 'main' only goes back to Tue, 1 Sep 2026 07:00:00 +0000
56494d86e21d9cbc61c1971192bfd813d732ea61
```

`main@{1}` resolves to the full object name of the value before the last move. `git show -s --format=%s` on `main@{3}` prints the subject of the commit that entry points at. A date in the braces asks a different question — where was this ref at that moment — and Git answers with the value from the newest entry written at or before that time.

Ask for a time before the log starts and Git still answers, with the oldest value it has, after warning that the log for `main` only goes back to the first of September. That warning is the important half: the answer is a guess bounded by what was recorded, not a fact about the repository. Note also that the warning went to standard error and the object name to standard output, so a script that captures the output of the command gets the object name alone.

A reflog address is per-repository. Nothing in `main@{1}` is shared with anybody else, because logs are not fetched, not pushed, and not cloned. Your `main@{1}` and a colleague's `main@{1}` are unrelated.

## Asking whether a log exists

Before a script reaches for `main@{1}` it should know whether there is a log to read.

```console runnable
$ git reflog exists refs/heads/main; print "status $?"
status 0

$ git reflog exists refs/heads/nope; print "status $?"
status 1
```

`git reflog exists` prints nothing and answers with its exit status: zero when the named ref has a log, one when it does not. It takes a full ref name, so `refs/heads/main` rather than `main`. This is the test to use in a hook or a maintenance script, rather than looking for a file under `.git/logs`, because it also gives the right answer for a repository using a ref backend that keeps its logs somewhere else.

## Previewing an expiry

Logs grow forever unless something trims them. `git reflog expire` is that something, and it is destructive in a way that is easy to underestimate: the entries it removes are the only record of where those refs used to point. It therefore takes `--dry-run`, and `--verbose` prints one line per entry with the decision.

```console runnable
$ git reflog expire --dry-run --verbose --expire=never --expire-unreachable=never --all
keep commit (initial): book: the opening page
keep commit: book: an earlier opening
keep commit: book: the mill
keep checkout: moving from main to night
keep commit: bakery: cakes on friday
keep checkout: moving from night to main
keep reset: moving to HEAD~2
keep reset: moving to ORIG_HEAD
keep commit (initial): book: the opening page
keep commit: book: an earlier opening
keep commit: book: the mill
keep reset: moving to HEAD~2
keep reset: moving to ORIG_HEAD
keep branch: Created from HEAD
keep commit: bakery: cakes on friday
keep book: winter opens here
```

Here the two expiry rules are both switched off, so every entry is kept and the run is a listing: sixteen entries across four logs, in file order — the eight of `HEAD`, the five of `main`, the two of `night`, and the single hand-made entry on `winter`. The opposite setting prunes all of them.

```console runnable
$ git reflog expire --dry-run --verbose --expire=now --all
would prune commit (initial): book: the opening page
would prune commit: book: an earlier opening
would prune commit: book: the mill
would prune checkout: moving from main to night
would prune commit: bakery: cakes on friday
would prune checkout: moving from night to main
would prune reset: moving to HEAD~2
would prune reset: moving to ORIG_HEAD
would prune commit (initial): book: the opening page
would prune commit: book: an earlier opening
would prune commit: book: the mill
would prune reset: moving to HEAD~2
would prune reset: moving to ORIG_HEAD
would prune branch: Created from HEAD
would prune commit: bakery: cakes on friday
would prune book: winter opens here

$ git reflog show main | wc -l
5
```

`--expire=now` means entries older than this instant, which is all of them. The wording is the tell that nothing happened: a dry run over `--all` says it would prune, and the count after it is still five, unchanged. The same preview on a single named ref says prune rather than would prune, which looks alarming and is still a dry run — `--dry-run` is honoured either way, and only the verb differs.

## The default is not the one you expect

The manual for `--expire` says that without the option the time comes from `gc.reflogExpire`, which defaults to ninety days. Nothing is set in this repository, and the entries are seven weeks old, so a run with no expiry at all should keep every one of them.

```console runnable
$ git reflog expire --dry-run --verbose refs/heads/main
prune commit (initial): book: the opening page
prune commit: book: an earlier opening
prune commit: book: the mill
prune reset: moving to HEAD~2
prune reset: moving to ORIG_HEAD
```

It does not. Asked with no expiry and no configuration, the command marks every entry for pruning. The ninety-day and thirty-day numbers are what `git gc` passes in when it runs the expiry on your behalf; typed by hand with neither an option nor a configured value, `git reflog expire` has no age to compare against and takes everything.

Two habits follow. Always pass `--dry-run --verbose` first and read the verdict, and never run the expiry without saying what you mean — either an explicit `--expire=<time>` on the command line, or a `gc.reflogExpire` in the configuration, which the next section sets.

## Reachable and unreachable

The two expiry rules exist because reflog entries are not all worth the same. An entry pointing at a commit still reachable from the branch tip is a record of a route; an entry pointing at a commit nothing else references is the only thing keeping that commit alive. Make one.

```console runnable
$ printf "Scrapped.\n" > scrap.md; git add scrap.md

$ GIT_AUTHOR_DATE=2026-09-09T07:00:00+00:00 GIT_COMMITTER_DATE=2026-09-09T07:00:00+00:00 git commit -q -m "book: a scrapped page"

$ SC=$(git rev-parse HEAD)

$ git reset -q --hard HEAD~1

$ git reflog show --format="%gd %h %gs" -n 3 main
main@{0} d382c36 reset: moving to HEAD~1
main@{1} 2c25ced commit: book: a scrapped page
main@{2} d382c36 reset: moving to ORIG_HEAD

$ git log --oneline --all
fe40b19 bakery: cakes on friday
d382c36 book: the mill
29a9f8d book: an earlier opening
56494d8 book: the opening page
```

A commit, then a reset one commit back. `main` is where it was, the scrapped commit is in the branch log as `main@{1}`, and `git log --oneline --all` does not list it — no branch, no tag and no `HEAD` reaches it. The reflog is holding it.

```console runnable
$ git reflog expire --dry-run --verbose --expire=never --expire-unreachable=now refs/heads/main
keep commit (initial): book: the opening page
keep commit: book: an earlier opening
keep commit: book: the mill
keep reset: moving to HEAD~2
keep reset: moving to ORIG_HEAD
prune commit: book: a scrapped page
prune reset: moving to HEAD~1

$ git reflog expire --expire=never --expire-unreachable=now refs/heads/main

$ git reflog show --format="%gd %h %gs" main
main@{0} d382c36 reset: moving to ORIG_HEAD
main@{1} 56494d8 reset: moving to HEAD~2
main@{2} d382c36 commit: book: the mill
main@{3} 29a9f8d commit: book: an earlier opening
main@{4} 56494d8 commit (initial): book: the opening page

$ git cat-file -t $SC; print "status $?"
commit
status 0
```

`--expire=never` turns off the rule for entries whose commits are still reachable from the tip, and `--expire-unreachable=now` takes the others immediately. The preview is explicit: five keeps and two prunes, and the two are exactly the scrapped commit and the reset that abandoned it — the reset entry goes too, because its old value is the commit being dropped.

After the real run `main` has its original five entries back and the scrapped commit is unaddressable. The object itself is still in the object store, as `git cat-file -t` confirms, because expiring a reflog entry does not delete objects. That happens later, when `git gc` prunes objects that nothing reaches — and the reflog entry was the thing that reached it. Recovering a commit after the entry is gone means `git fsck --lost-found`, which [[undo-and-recovery]] covers; recovering it after the prune means a backup.

## Policy in the config

Options on the command line are for one run. The policy lives in configuration, where `git gc` reads it.

```console runnable
$ git config set --local gc.reflogExpire now

$ git config set --local "gc.refs/heads/night.reflogExpire" never

$ git reflog expire --dry-run --verbose --all
would prune commit (initial): book: the opening page
would prune commit: book: an earlier opening
would prune commit: book: the mill
would prune checkout: moving from main to night
would prune commit: bakery: cakes on friday
would prune checkout: moving from night to main
would prune reset: moving to HEAD~2
would prune reset: moving to ORIG_HEAD
would prune commit: book: a scrapped page
would prune reset: moving to HEAD~1
would prune commit (initial): book: the opening page
would prune commit: book: an earlier opening
would prune commit: book: the mill
would prune reset: moving to HEAD~2
would prune reset: moving to ORIG_HEAD
keep branch: Created from HEAD
keep commit: bakery: cakes on friday
would prune book: winter opens here

$ git config unset gc.reflogExpire; git config unset "gc.refs/heads/night.reflogExpire"
```

Two keys. `gc.reflogExpire` is the fall-back for `--expire`, and `gc.reflogExpireUnreachable` for `--expire-unreachable`; both take the same values, including `never` and `now`. Setting the first to `now` and running the preview with no options reproduces the prune-everything run from before, which is the proof that the command does read the key.

The third key is the interesting one. `gc.<pattern>.reflogExpire` applies only to refs matching the pattern, and a pattern that is a full ref name matches exactly one ref. With `never` set for `refs/heads/night`, the preview keeps that branch's two entries and still prunes the other sixteen. That is how a repository protects one branch's history from its own maintenance: a release branch, or a branch an automated job rewrites and might need to walk back.

Patterns beat the general key for the refs they match, and an explicit option on the command line beats both. Both keys were removed again at the end, so the rest of the lesson runs with nothing configured.

## Renames, deletes and the log that follows

A log is tied to the ref name, so anything that changes the name has to decide what happens to the file.

```console runnable
$ git branch -m night evening

$ git reflog show evening
fe40b19 evening@{0}: Branch: renamed refs/heads/night to refs/heads/evening
fe40b19 evening@{1}: commit: bakery: cakes on friday
d382c36 evening@{2}: branch: Created from HEAD

$ test -f .git/logs/refs/heads/night; print "old log $?"
old log 1

$ git branch -D winter
Deleted branch winter (was 29a9f8d).

$ ls .git/logs/refs/heads
evening
main
```

A rename moves the log with the branch and appends an entry recording the rename, so the history survives under the new name and nothing is left behind at the old path. A delete removes the log along with the ref: there is no log for `winter` any more, and no file for it under `.git/logs/refs/heads`. Recreating a branch of the same name starts an empty log.

This is worth knowing before deleting a branch you think you might want back. The branch tip is recoverable from the `HEAD` log if you ever had it checked out, and from nothing at all if you did not.

## Where logs are not kept

Logging is a setting, and the default depends on what kind of repository this is.

```console runnable
$ git clone -q --bare . ../bare.git

$ git -C ../bare.git config get core.logAllRefUpdates; print "status $?"
status 1

$ test -d ../bare.git/logs; print "logs dir $?"
logs dir 1

$ git -C ../bare.git update-ref refs/heads/copy refs/heads/main

$ test -d ../bare.git/logs; print "logs dir $?"
logs dir 1

$ git -C ../bare.git config set core.logAllRefUpdates true

$ git -C ../bare.git update-ref refs/heads/copytwo refs/heads/main

$ find ../bare.git/logs -type f | sort
../bare.git/logs/refs/heads/copytwo
```

`core.logAllRefUpdates` is unset in the fresh bare clone, and unset means on for a repository with a working tree and off for a bare one. The `logs` directory is absent and stays absent through a ref update: no log, nothing recorded. Set the key to true and the next update creates the directory and the file.

The reasoning is that a bare repository is a destination. It is written by pushes from elsewhere, each of which is recorded on the client that pushed, and the reflog of a server-side ref has no one to read it. Hosting services turn the key on anyway, because the reflog is how a force-push is undone — [[maintenance-and-integrity]] returns to this with the retention side of it.

The last entry in that listing also shows what a log entry looks like when nobody wrote a reason: `git update-ref` without `-m` records the move with an empty message.

## Removing one entry

Expiry works on ages. To drop one specific entry, `git reflog delete` takes the address.

```console runnable
$ git reflog show --format="%gd %h %gs" main
main@{0} d382c36 reset: moving to ORIG_HEAD
main@{1} 56494d8 reset: moving to HEAD~2
main@{2} d382c36 commit: book: the mill
main@{3} 29a9f8d commit: book: an earlier opening
main@{4} 56494d8 commit (initial): book: the opening page

$ git reflog delete --updateref --rewrite "main@{0}"

$ git reflog show --format="%gd %h %gs" main
main@{0} 56494d8 reset: moving to HEAD~2
main@{1} d382c36 commit: book: the mill
main@{2} 29a9f8d commit: book: an earlier opening
main@{3} 56494d8 commit (initial): book: the opening page

$ git rev-parse --short main
56494d8
```

The entry at `main@{0}` is gone and everything below it has shifted up by one. Two options change what else happens. `--rewrite` repairs the chain: the entry that is now on top has its old value rewritten to match the entry that now precedes it, so the file stays a connected sequence rather than a broken one. `--updateref` moves the ref itself to the value of the new top entry — which is why `main` now points at the opening-page commit rather than the mill.

That combination is a blunt instrument, and the reason to know it is that `git reflog delete --updateref --rewrite HEAD@{1}` is sometimes suggested as a way to make an action disappear. It does not undo the action; it removes the evidence and moves the ref, which is a different and usually worse thing. Prefer a reset to a named object, which leaves a log entry of its own.

## Practice

```task
id: reflog-read-the-log
title: Read a branch log four ways
goal: |
  Work in `~/lab/refs-and-storage/read/book`.

  Write four files in the directory above the book:

  - `../entries.txt`: the whole log of `main`, formatted as the selector, the abbreviated commit and the reason, separated by single spaces;
  - `../iso.txt`: the whole log of `main` as `git reflog show` prints it with ISO dates;
  - `../third.txt`: the subject line of the commit at `main@{3}`;
  - `../files.txt`: the number of log files under `.git/logs`.
hints:
  - '`git reflog show --format="%gd %h %gs" main` prints the first file.'
  - 'Braces mean something to the shell; quote `main@{3}` when you pass it.'
  - '`find .git/logs -type f | wc -l` counts the files.'
checks:
  - name: The log, formatted
    run: "cd /home/learner/lab/refs-and-storage/read && cat entries.txt"
    expect: |
      main@{0} d382c36 reset: moving to ORIG_HEAD
      main@{1} 56494d8 reset: moving to HEAD~2
      main@{2} d382c36 commit: book: the mill
      main@{3} 29a9f8d commit: book: an earlier opening
      main@{4} 56494d8 commit (initial): book: the opening page
  - name: The same log with dates
    run: "cd /home/learner/lab/refs-and-storage/read && cat iso.txt"
    expect: |
      d382c36 main@{2026-09-07 07:00:00 +0000}: reset: moving to ORIG_HEAD
      56494d8 main@{2026-09-06 07:00:00 +0000}: reset: moving to HEAD~2
      d382c36 main@{2026-09-03 07:00:00 +0000}: commit: book: the mill
      29a9f8d main@{2026-09-02 07:00:00 +0000}: commit: book: an earlier opening
      56494d8 main@{2026-09-01 07:00:00 +0000}: commit (initial): book: the opening page
  - name: Addressed through the log
    run: "cd /home/learner/lab/refs-and-storage/read && cat third.txt"
    expect: "book: an earlier opening"
  - name: One file per logged ref
    run: "cd /home/learner/lab/refs-and-storage/read && cat files.txt"
    expect: "4"
setup: |
  REFLOG_DIR=/home/learner/lab/refs-and-storage/read
  @include shared/reflog-start.sh
solution: |
  cd ~/lab/refs-and-storage/read/book
  git reflog show --format="%gd %h %gs" main > ../entries.txt
  git reflog show --date=iso main > ../iso.txt
  git show -s --format=%s "main@{3}" > ../third.txt
  find .git/logs -type f | wc -l > ../files.txt
  cat ../entries.txt ../iso.txt ../third.txt ../files.txt
```

```task
id: reflog-preview-the-expiry
title: Preview before pruning
goal: |
  Work in `~/lab/refs-and-storage/preview/book`. Run no expiry for real — every command in this task is a dry run.

  Write four files in the directory above the book:

  - `../keep.txt`: the number of lines starting with the word `keep` in a verbose dry run over all refs with both rules switched off;
  - `../prune.txt`: the number of lines starting with `would prune` in a verbose dry run over all refs with `--expire=now`;
  - `../naked.txt`: the output of a verbose dry run over `refs/heads/main` with no expiry given at all;
  - `../after.txt`: the number of entries in the log of `main` once all three dry runs have been made.
hints:
  - 'Both rules off is `--expire=never --expire-unreachable=never`.'
  - '`grep -c` counts matching lines, and `^keep` anchors the match to the start.'
  - 'The last file is the point of the task: a dry run changes nothing.'
checks:
  - name: Everything kept
    run: "cd /home/learner/lab/refs-and-storage/preview && cat keep.txt"
    expect: "16"
  - name: Everything taken
    run: "cd /home/learner/lab/refs-and-storage/preview && cat prune.txt"
    expect: "16"
  - name: No expiry given means all of them
    run: "cd /home/learner/lab/refs-and-storage/preview && cat naked.txt"
    expect: |
      prune commit (initial): book: the opening page
      prune commit: book: an earlier opening
      prune commit: book: the mill
      prune reset: moving to HEAD~2
      prune reset: moving to ORIG_HEAD
  - name: And the log is untouched
    run: "cd /home/learner/lab/refs-and-storage/preview && cat after.txt"
    expect: "5"
setup: |
  REFLOG_DIR=/home/learner/lab/refs-and-storage/preview
  @include shared/reflog-start.sh
solution: |
  cd ~/lab/refs-and-storage/preview/book
  git reflog expire --dry-run --verbose --expire=never --expire-unreachable=never --all | grep -c '^keep' > ../keep.txt
  git reflog expire --dry-run --verbose --expire=now --all | grep -c '^would prune' > ../prune.txt
  git reflog expire --dry-run --verbose refs/heads/main > ../naked.txt
  git reflog show main | wc -l > ../after.txt
  cat ../keep.txt ../prune.txt ../naked.txt ../after.txt
```

```task
id: reflog-expire-the-unreachable
title: Drop the unreachable entries only
goal: |
  Work in `~/lab/refs-and-storage/unreach/book`.

  Add a file called `scrap.md` containing the single line `Scrapped.`, commit it with the message `book: a scrapped page`, record its object name in `../scrap.txt`, then reset `main` one commit back so the new commit is unreachable.

  Write `../before.txt`: the number of entries in the log of `main` at that point, with the scrapped commit still in it.

  Then expire the log of `refs/heads/main` so that reachable entries are kept forever and unreachable ones go immediately, and write three more files in the directory above the book:

  - `../left.txt`: the reasons of the entries still in the log of `main`, one per line, with nothing else on the line;
  - `../object.txt`: the type of the scrapped commit, asked for by the object name you recorded;
  - `../reachable.txt`: the number of commits `git log --oneline --all` lists afterwards.
hints:
  - '`git rev-parse HEAD > ../scrap.txt` before the reset, while the commit is still addressable.'
  - 'Keeping the reachable ones forever is `--expire=never`; taking the others now is `--expire-unreachable=now`.'
  - '`%gs` on its own prints the reason and nothing else.'
checks:
  - name: The commit and the reset were both logged
    run: "cd /home/learner/lab/refs-and-storage/unreach && cat before.txt"
    expect: "7"
  - name: The reachable entries survived
    run: "cd /home/learner/lab/refs-and-storage/unreach && cat left.txt"
    expect: |
      reset: moving to ORIG_HEAD
      reset: moving to HEAD~2
      commit: book: the mill
      commit: book: an earlier opening
      commit (initial): book: the opening page
  - name: The object outlived its entry
    run: "cd /home/learner/lab/refs-and-storage/unreach && cat object.txt"
    expect: "commit"
  - name: Nothing reaches it
    run: "cd /home/learner/lab/refs-and-storage/unreach && cat reachable.txt"
    expect: "4"
setup: |
  REFLOG_DIR=/home/learner/lab/refs-and-storage/unreach
  @include shared/reflog-start.sh
solution: |
  cd ~/lab/refs-and-storage/unreach/book
  echo "Scrapped." > scrap.md
  git add scrap.md
  git commit -q -m "book: a scrapped page"
  git rev-parse HEAD > ../scrap.txt
  git reset -q --hard HEAD~1
  git reflog show main | wc -l > ../before.txt
  git reflog expire --expire=never --expire-unreachable=now refs/heads/main
  git reflog show --format="%gs" main > ../left.txt
  git cat-file -t $(cat ../scrap.txt) > ../object.txt
  git log --oneline --all | wc -l > ../reachable.txt
  cat ../before.txt ../left.txt ../object.txt ../reachable.txt
```

```task
id: reflog-policy-in-config
title: Put the policy in the configuration
goal: |
  Work in `~/lab/refs-and-storage/policy/book`.

  In this repository's own configuration, set the general reflog expiry to `now`, the unreachable expiry to `now`, and an expiry of `never` for `refs/heads/night` alone. Then run one verbose dry run over all refs with no options beyond `--dry-run --verbose --all`, and write four files in the directory above the book:

  - `../kept.txt`: the lines of that run that start with `keep`;
  - `../pruned.txt`: the number of lines of that run that start with `would prune`;
  - `../night.txt`: the value `git config get` reports for the per-ref key;
  - `../logall.txt`: the value `git config get` reports for `core.logAllRefUpdates` in this repository.
hints:
  - 'The per-ref key is `gc.refs/heads/night.reflogExpire`; quote it, it contains slashes.'
  - '`git config set --local` writes to this repository only.'
  - 'Run the dry run once and tee it, or run it twice — it changes nothing either way.'
checks:
  - name: The protected branch was kept
    run: "cd /home/learner/lab/refs-and-storage/policy && cat kept.txt"
    expect: |
      keep branch: Created from HEAD
      keep commit: bakery: cakes on friday
  - name: Everything else was taken
    run: "cd /home/learner/lab/refs-and-storage/policy && cat pruned.txt"
    expect: "14"
  - name: The per-ref key reads back
    run: "cd /home/learner/lab/refs-and-storage/policy && cat night.txt"
    expect: "never"
  - name: Logging is on in a repository with a working tree
    run: "cd /home/learner/lab/refs-and-storage/policy && cat logall.txt"
    expect: "true"
setup: |
  REFLOG_DIR=/home/learner/lab/refs-and-storage/policy
  @include shared/reflog-start.sh
solution: |
  cd ~/lab/refs-and-storage/policy/book
  git config set --local gc.reflogExpire now
  git config set --local gc.reflogExpireUnreachable now
  git config set --local "gc.refs/heads/night.reflogExpire" never
  git reflog expire --dry-run --verbose --all > ../run.txt
  grep '^keep' ../run.txt > ../kept.txt
  grep -c '^would prune' ../run.txt > ../pruned.txt
  git config get "gc.refs/heads/night.reflogExpire" > ../night.txt
  git config get core.logAllRefUpdates > ../logall.txt
  cat ../kept.txt ../pruned.txt ../night.txt ../logall.txt
```

## Check yourself

```quiz
id: reflog-head-versus-branch
question: "You switch from `main` to `night` and back, making no commits. Which logs gained entries?"
options:
  - id: a
    text: "Only the `HEAD` log, with one entry per switch"
    correct: true
  - id: b
    text: "The `HEAD` log and both branch logs"
  - id: c
    text: "Only the log of the branch you switched to"
  - id: d
    text: "Neither, because no object name changed"
explanation: |
  A checkout moves `HEAD` and nothing else, so it is recorded in `.git/logs/HEAD` alone. The branch logs record moves of the branches themselves — a commit, a reset, a merge, a `git update-ref`. This is why the `HEAD` log in the lesson has eight entries where `main` has five: the two checkouts belong to `HEAD` only.
```

```quiz
id: reflog-naked-expire
question: "`git reflog expire --dry-run --verbose refs/heads/main` in a repository with no reflog configuration marks every entry for pruning. Why is the ninety-day default not protecting them?"
options:
  - id: a
    text: "Ninety days is what `git gc` passes in; the command run by hand with neither an option nor a configured value has no age to compare against"
    correct: true
  - id: b
    text: "Because `--dry-run` always reports the worst case and the real run would keep them"
  - id: c
    text: "Because entries whose commits are reachable are always pruned first"
  - id: d
    text: "Because `--verbose` changes the expiry time to the current instant"
explanation: |
  The ninety-day and thirty-day figures are the defaults of `gc.reflogExpire` and `gc.reflogExpireUnreachable`, which `git gc` reads before invoking the expiry. Typed directly with neither key set nor an explicit `--expire`, the command takes everything. Always preview, and always say what you mean with `--expire` or with the configuration.
```

```quiz
id: reflog-unreachable-rule
question: "What makes a reflog entry unreachable for the purposes of `--expire-unreachable`?"
options:
  - id: a
    text: "The commit it points at cannot be reached from the current tip of the ref whose log it is"
    correct: true
  - id: b
    text: "The entry is older than the newest entry in the log"
  - id: c
    text: "The commit it points at has no parent in common with the tip"
  - id: d
    text: "The entry was written by a command other than `git commit`"
explanation: |
  Reachability here is the ordinary graph question, asked from the tip of that one ref. An entry recording a commit that is still an ancestor of the tip is covered by `--expire`; an entry recording a commit the tip can no longer reach — an amended commit, a dropped commit, the far side of a reset — is covered by `--expire-unreachable`, which usually has the shorter lifetime because those entries are the ones holding objects alive.
```

```quiz
id: reflog-bare-logging
question: "A fresh bare repository has no `logs` directory and gains none when a ref is updated. What turns logging on?"
options:
  - id: a
    text: "Setting `core.logAllRefUpdates` to true; unset means on for a repository with a working tree and off for a bare one"
    correct: true
  - id: b
    text: "Creating the `logs` directory by hand, after which Git writes to it"
  - id: c
    text: "Nothing — a bare repository cannot keep reflogs"
  - id: d
    text: "Setting `gc.reflogExpire` to never"
explanation: |
  The key is three-valued in effect: unset follows the kind of repository, false disables logging everywhere, and true enables it under `refs/heads`, `refs/remotes`, `refs/notes` and for `HEAD`. Hosting services set it to true on bare repositories precisely so that a force-push can be walked back; the expiry policy then decides how long that window stays open.
```
