---
id: mailbox-application-and-recovery
title: "Applying mailboxes and recovering"
summary: "git am reads a mailbox of formatted patches and turns each one back into a commit, keeping the author, the date and the message. This lesson applies a clean mailbox, keeps and rewrites authorship, reads the session directory git am leaves behind when a patch fails, inspects the failing patch with --show-current-patch, and recovers with --skip, --abort, --quit, --reject and a resolved --3way --continue."
minutes: 75
objectives:
  - "Apply a mailbox with git am and show that the author, the author date and the message survive"
  - "Add a sign-off and align the committer date with git am -s --committer-date-is-author-date"
  - "Read a failure: which patch stopped, what git status says, and what .git/rebase-apply holds"
  - "Inspect the stopped patch with git am --show-current-patch and --show-current-patch=diff"
  - "Finish a stopped session with --skip, --abort or --quit, and know what each one leaves behind"
  - "Resolve a three-way conflict and carry on with git add and git am --continue"
  - "Collect rejected hunks with git am --reject"
  - "Recognise a patch whose change the branch already has"
sources:
  - title: "git-am(1)"
    url: https://git-scm.com/docs/git-am
  - title: "Pro Git, chapter 5.3, applying patches from email"
    url: https://git-scm.com/book/en/v2/Distributed-Git-Maintaining-a-Project
  - title: "git-apply(1)"
    url: https://git-scm.com/docs/git-apply
resources:
  - title: "git-am(1), --3way"
    url: https://git-scm.com/docs/git-am#Documentation/git-am.txt---3way
    kind: reference
    note: "am.threeWay makes it the default for a repository."
  - title: "git-am(1), --show-current-patch"
    url: https://git-scm.com/docs/git-am#Documentation/git-am.txt---show-current-patchltchoicegt
    kind: reference
    note: "With no argument the whole mail, with =diff only the diff."
  - title: "git-status(1)"
    url: https://git-scm.com/docs/git-status
    kind: reference
    note: "Reads the session directories and says which operation is in progress."
---

## From mail back to commits

`git format-patch` turns commits into mail. `git am` — apply mailbox — turns mail back into commits. It reads a file in mbox format, and for each message it finds it extracts the author, the date, the subject and body, applies the diff and commits the result. Nothing about the sender is kept: the commits are authored by whoever wrote them and committed by whoever applied them.

The interesting half of `git am` is what happens when a patch does not apply, because then it stops in the middle of a series with state on disk and four different ways out.

## What the lab holds

```console runnable
$ pwd
/home/learner/lab/email-and-patches/mailbox/book

$ ls -1A ..
book
supplied

$ ls -1 ../supplied
already.mbox
cold.mbox
series.mbox
stalls.mbox

$ git log --oneline --no-decorate --all
c9c3ec3 Open the yard at six
5f92476 Note the steam time
48ba3fd Start the yard book

$ grep -c "^From [0-9a-f]" ../supplied/series.mbox
3

$ head -14 ../supplied/series.mbox
From 0e1d1726f900436a549340e64678a9955cd76426 Mon Sep 17 00:00:00 2001
From: Day Baker <day@yard.example>
Date: Mon, 21 Sep 2026 07:00:00 +0000
Subject: [PATCH 1/3] Add the stall list

---
 stalls.md | 2 ++
 1 file changed, 2 insertions(+)
 create mode 100644 stalls.md

diff --git a/stalls.md b/stalls.md
new file mode 100644
index 0000000..246281c
--- /dev/null
```

A repository whose `main` has moved on since the patches were written, and four mailboxes. `series.mbox` holds three patches, concatenated: one `From ` line starts each message, which is all an mbox is. The tag `start` marks where `main` was when the lab was built, so any experiment can be undone.

## A mailbox that applies

```console runnable
$ git am ../supplied/stalls.mbox
Applying: Add the stall list
Applying: Add the cheese stall

$ git log --oneline --no-decorate -3
25de383 Add the cheese stall
44c35dc Add the stall list
c9c3ec3 Open the yard at six

$ git log -2 --format='%h  author %an %ad  committer %cn' --date=short
25de383  author Night Baker 2026-09-22  committer Day Baker
44c35dc  author Day Baker 2026-09-21  committer Day Baker

$ git status --short

$ git reset -q --hard start
```

Two messages, two commits, one line of output each. The commits land on the current branch in the order they appear in the file.

Look at what survived. The second patch was written by Night Baker, and the commit is still authored by them, with their author date from September. The committer is whoever ran `git am`, with today's date. That split is the whole point of the author and committer fields: the author wrote it, the committer applied it.

## Sign-offs and dates

```console runnable
$ git am -s --committer-date-is-author-date ../supplied/cold.mbox
Applying: Check the cold store

$ git log -1 --format=%B
Check the cold store

The fitter asked for it in writing.

Signed-off-by: Night Baker <night@yard.example>
Signed-off-by: Day Baker <day@yard.example>


$ git log -1 --format='%an %ad / %cn %cd' --date=iso
Night Baker 2026-09-26 07:00:00 +0000 / Day Baker 2026-09-26 07:00:00 +0000

$ git reset -q --hard start
```

`-s` adds the applier's `Signed-off-by:` line under the author's own, which is how a maintainer records that they took responsibility for the patch. The author's sign-off is left where it was.

`--committer-date-is-author-date` sets the committer date to the author date, so the two agree. Some projects want the timeline of the commits to be the timeline of the writing, not of the applying; most do not care.

## A patch that does not apply

```console runnable
$ git am ../supplied/series.mbox
Applying: Add the stall list
Applying: Add the cheese stall
Applying: Open the yard earlier
error: patch failed: yard.md:1
error: yard.md: patch does not apply
Patch failed at 0003 Open the yard earlier
hint: Use 'git am --show-current-patch=diff' to see the failed patch
hint: When you have resolved this problem, run "git am --continue".
hint: If you prefer to skip this patch, run "git am --skip" instead.
hint: To restore the original branch and stop patching, run "git am --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ git log --oneline --no-decorate -3
25de383 Add the cheese stall
44c35dc Add the stall list
c9c3ec3 Open the yard at six

$ git status
On branch main
You are in the middle of an am session.
  (fix conflicts and then run "git am --continue")
  (use "git am --skip" to skip this patch)
  (use "git am --abort" to restore the original branch)

nothing to commit, working tree clean
```

The first two applied and are committed. The third collides with `Open the yard at six`, which changed the same line after the patch was written, so `git am` stops and says which patch stopped it: `Patch failed at 0003 Open the yard earlier`. The hints spell out the ways out, and the exit status is not zero.

Two things to notice. The branch has moved — the first two commits are really there — and the working tree is clean: the failed patch was not applied at all, so there is nothing half-written on disk.

## The session on disk

```console runnable
$ ls -1 .git/rebase-apply
0001
0002
0003
abort-safety
apply-opt
applying
author-script
final-commit
info
keep
last
messageid
msg
next
patch
quiet
quoted-cr
scissors
sign
threeway
utf8

$ cat .git/rebase-apply/next
3

$ cat .git/rebase-apply/last
3

$ cat .git/rebase-apply/final-commit
Open the yard earlier

$ head -4 .git/rebase-apply/author-script
GIT_AUTHOR_NAME='Day Baker'
GIT_AUTHOR_EMAIL='day@yard.example'
GIT_AUTHOR_DATE='Wed, 23 Sep 2026 07:00:00 +0000'
```

`git am` is not holding anything in memory between commands. Everything it needs is in `.git/rebase-apply`:

- `0001`, `0002`, `0003` — the mail messages, split out of the mailbox, one file each.
- `next` and `last` — the number it is working on and how many there are.
- `final-commit` and `msg` — the commit message for the current patch.
- `author-script` — the author's name, address and date, as shell assignments, ready to be read back when the commit is finally made.
- `patch` — the diff of the current message.
- `apply-opt`, `threeway`, `sign`, `keep`, `scissors`, `utf8` — the options the session was started with, so `--continue` behaves the same way.

That is also how `git status` knows to say that an am session is in progress: the directory is there.

## Looking at the patch that stopped

```console runnable
$ git am --show-current-patch | head -8
From 252c1e52426aba02692fc89ac83b29a95fff3d15 Mon Sep 17 00:00:00 2001
From: Day Baker <day@yard.example>
Date: Wed, 23 Sep 2026 07:00:00 +0000
Subject: [PATCH 3/3] Open the yard earlier

---
 yard.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git am --show-current-patch=diff
---
 yard.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

diff --git a/yard.md b/yard.md
index 06e5293..7d62536 100644
--- a/yard.md
+++ b/yard.md
@@ -1,3 +1,3 @@
-The yard opens at five.
+The yard opens at half past four.
 The gate is locked at nine.
 The compost goes out on Thursday.
-- 
2.53.0
```

`git am --show-current-patch` prints the whole message — headers, body and diff — exactly as it sits in `.git/rebase-apply`. `=diff` prints only the part below the three dashes, which is the half you want when the question is why it did not apply.

The diff names the line it needs: `The yard opens at five.`, which this branch no longer has.

## Skipping

```console runnable
$ git am --skip

$ git log --oneline --no-decorate -3
25de383 Add the cheese stall
44c35dc Add the stall list
c9c3ec3 Open the yard at six

$ git status --short

$ ls -1 .git/rebase-apply
ls: cannot access '.git/rebase-apply': No such file or directory

$ git reset -q --hard start
```

`--skip` throws the current patch away and carries on with the rest of the mailbox. There is no rest here, so the session ends: the two applied commits stay, the third is simply not applied, the tree is clean and the session directory is gone.

This is the right answer when the patch is already in the branch by another route, or when it is wrong and the sender will send another.

## Three-way, and finishing by hand

```console runnable
$ git am --3way ../supplied/series.mbox
Applying: Add the stall list
Applying: Add the cheese stall
Applying: Open the yard earlier
Using index info to reconstruct a base tree...
M	yard.md
Falling back to patching base and 3-way merge...
Auto-merging yard.md
CONFLICT (content): Merge conflict in yard.md
error: Failed to merge in the changes.
Patch failed at 0003 Open the yard earlier
hint: Use 'git am --show-current-patch=diff' to see the failed patch
hint: When you have resolved this problem, run "git am --continue".
hint: If you prefer to skip this patch, run "git am --skip" instead.
hint: To restore the original branch and stop patching, run "git am --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ git status --short
UU yard.md

$ cat yard.md
<<<<<<< HEAD
The yard opens at six.
=======
The yard opens at half past four.
>>>>>>> Open the yard earlier
The gate is locked at nine.
The compost goes out on Thursday.
```

`--3way` makes `git am` fall back to a merge, exactly as `git apply --3way` does, using the blob hashes in the patch's index line. The output narrates it: it reconstructs a base tree from the index information, patches that base, and merges. Here the two sides changed the same line, so the merge conflicts and the file is left with markers and an unmerged index entry.

```console runnable
$ printf 'The yard opens at half past four.\nThe gate is locked at nine.\nThe compost goes out on Thursday.\n' > yard.md

$ git add yard.md

$ git am --continue
Applying: Open the yard earlier

$ git log --oneline --no-decorate -4
d765a38 Open the yard earlier
25de383 Add the cheese stall
44c35dc Add the stall list
c9c3ec3 Open the yard at six

$ git log -1 --format='%an %ad %s' --date=short
Day Baker 2026-09-23 Open the yard earlier

$ git status --short

$ git reset -q --hard start
```

The way out is the ordinary conflict way out: make the file say what it should, `git add` it to mark it resolved, and `git am --continue`. The commit is then made from the message and authorship the session kept, which is why the new commit still carries the author and the author date from the mail rather than anything about the person resolving it.

## Abort, quit and the difference between them

```console runnable
$ git am ../supplied/series.mbox
Applying: Add the stall list
Applying: Add the cheese stall
Applying: Open the yard earlier
error: patch failed: yard.md:1
error: yard.md: patch does not apply
Patch failed at 0003 Open the yard earlier
hint: Use 'git am --show-current-patch=diff' to see the failed patch
hint: When you have resolved this problem, run "git am --continue".
hint: If you prefer to skip this patch, run "git am --skip" instead.
hint: To restore the original branch and stop patching, run "git am --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ git am --abort

$ git log --oneline --no-decorate -1
c9c3ec3 Open the yard at six

$ git status --short
```

`--abort` puts everything back: the branch returns to where it was before the mailbox was opened, the applied commits are undone, and the session directory goes. It is the "pretend this never happened" button.

```console runnable
$ git am ../supplied/series.mbox
Applying: Add the stall list
Applying: Add the cheese stall
Applying: Open the yard earlier
error: patch failed: yard.md:1
error: yard.md: patch does not apply
Patch failed at 0003 Open the yard earlier
hint: Use 'git am --show-current-patch=diff' to see the failed patch
hint: When you have resolved this problem, run "git am --continue".
hint: If you prefer to skip this patch, run "git am --skip" instead.
hint: To restore the original branch and stop patching, run "git am --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ git am --quit

$ git log --oneline --no-decorate -3
25de383 Add the cheese stall
44c35dc Add the stall list
c9c3ec3 Open the yard at six

$ ls -1 .git/rebase-apply
ls: cannot access '.git/rebase-apply': No such file or directory

$ git status --short

$ git reset -q --hard start
```

`--quit` ends the session and keeps what was applied. The two commits stay on the branch, the third is not applied, and nothing is in progress any more. Use it when you want to finish the rest by hand.

## Rejected hunks

```console runnable
$ git am --reject ../supplied/series.mbox
Applying: Add the stall list
Checking patch stalls.md...
Applied patch stalls.md cleanly.
Applying: Add the cheese stall
Checking patch stalls.md...
Applied patch stalls.md cleanly.
Applying: Open the yard earlier
Checking patch yard.md...
error: while searching for:
The yard opens at five.
The gate is locked at nine.
The compost goes out on Thursday.

error: patch failed: yard.md:1
Applying patch yard.md with 1 reject...
Rejected hunk #1.
Patch failed at 0003 Open the yard earlier
hint: Use 'git am --show-current-patch=diff' to see the failed patch
hint: When you have resolved this problem, run "git am --continue".
hint: If you prefer to skip this patch, run "git am --skip" instead.
hint: To restore the original branch and stop patching, run "git am --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ git status --short
?? yard.md.rej

$ cat yard.md.rej
diff a/yard.md b/yard.md	(rejected hunks)
@@ -1,3 +1,3 @@
-The yard opens at five.
+The yard opens at half past four.
 The gate is locked at nine.
 The compost goes out on Thursday.

$ git am --abort

$ rm -f yard.md.rej

$ git status --short
```

`--reject` is passed down to `git apply`: every hunk that fits is applied, and the ones that do not are written to a `.rej` file. The session still stops at the failing patch, but now there is something on disk to work from — the `.rej` file is a patch in its own right, and the error message shows the text Git was searching for and could not find.

Note that `--abort` leaves the `.rej` file behind. It is not tracked and Git will not clean it up for you.

## A patch the branch already has

```console runnable
$ git am ../supplied/already.mbox
Applying: Note the steam time
error: patch failed: oven.md:1
error: oven.md: patch does not apply
Patch failed at 0001 Note the steam time
hint: Use 'git am --show-current-patch=diff' to see the failed patch
hint: When you have resolved this problem, run "git am --continue".
hint: If you prefer to skip this patch, run "git am --skip" instead.
hint: To restore the original branch and stop patching, run "git am --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ git am --abort

$ git am --3way ../supplied/already.mbox
Applying: Note the steam time
Using index info to reconstruct a base tree...
M	oven.md
Falling back to patching base and 3-way merge...
No changes -- Patch already applied.

$ git log --oneline --no-decorate -1
c9c3ec3 Open the yard at six

$ git status --short
```

Plain `git am` refuses: the patch expects the old content, and the file no longer has it. With `--3way` the merge produces nothing new and `git am` says so — `No changes -- Patch already applied.` — and ends the session without committing anything.

This is a normal thing to see when a contributor sends a series and one of the patches has already been taken from somebody else.

## Where things ended up

```console runnable
$ git log --oneline --no-decorate --all
c9c3ec3 Open the yard at six
5f92476 Note the steam time
48ba3fd Start the yard book

$ git status --short

$ ls -1A ../supplied
already.mbox
cold.mbox
series.mbox
stalls.mbox
```

Back where we started, with the four mailboxes untouched. Every experiment in this lesson was undone by `git reset --hard start`, which works because a tag was put there before anything was applied.

The next lesson takes the same mailboxes apart with the plumbing underneath `git am` — `git mailsplit` and `git mailinfo` — and the conflict markers above are the same ones [[merge-engine]] explains in detail.

## The whole loop

1. `git am <mbox>` applies each message in a mailbox as a commit, keeping the author, the author date and the message; the committer is you.
2. `-s` adds your sign-off; `--committer-date-is-author-date` makes the committer date match the author's.
3. A patch that does not apply stops the run, names itself — `Patch failed at 0003 …` — and leaves the earlier commits in place.
4. The whole session lives in `.git/rebase-apply`: the split messages, `next` and `last`, the message, the author script and the options.
5. `git am --show-current-patch` shows the stopped message; `=diff` shows only its diff.
6. `--skip` drops the patch and carries on, `--abort` undoes everything, `--quit` keeps what was applied and ends the session.
7. `--3way` falls back to a merge and can leave conflict markers; resolve, `git add`, then `git am --continue`.
8. `--reject` writes the hunks that did not fit into `.rej` files beside the originals.
9. A patch whose change is already present ends, under `--3way`, with `No changes -- Patch already applied.`

```quiz
id: am-author-committer
question: "You apply a mailbox from another person. What does `git log` show for the new commits?"
options:
  - text: "Them as author with their original date, you as committer with today's date"
    correct: true
  - "You as both author and committer"
  - "Them as both author and committer"
  - "You as author, them as committer"
explain: "`git am` restores the author from the mail headers; the committer is whoever ran the command."
```

```quiz
id: am-skip-vs-quit
question: "Three patches, the third fails, and you want to keep the two that applied without applying the third. Which ends the session that way?"
options:
  - text: "Either --skip or --quit here, since the third is the last one"
    correct: true
  - "Only --abort"
  - "Only --continue"
  - "None of them; you must finish the series"
explain: "`--skip` drops the current patch and goes on to the rest; with no rest left, that is the same result as `--quit`. `--abort` would also undo the two."
```

```quiz
id: am-session-dir
question: "`git status` says you are in the middle of an am session. What is it reading?"
options:
  - text: "The .git/rebase-apply directory, which holds the split messages and the session's state"
    correct: true
  - "A lock file in .git/index.lock"
  - "The reflog of the current branch"
  - "An environment variable set by git am"
explain: "The whole session is files on disk; that is why `--continue` works in a new shell."
```

```quiz
id: am-already-applied
question: "`git am --3way` prints `No changes -- Patch already applied.` What is the state of the branch?"
options:
  - text: "Unchanged, and the session has ended"
    correct: true
  - "A new empty commit was made"
  - "The session is waiting for --continue"
  - "The patch was applied with conflict markers"
explain: "The three-way merge produced nothing, so there is nothing to commit and nothing left in progress."
```

```task
id: am-apply-the-pair
title: Apply the clean mailbox
goal: |
  Apply `supplied/stalls.mbox` to `book`, so that its two patches become the two newest commits on `main`.

  Then write `who.txt` in the lab folder with one line per new commit, oldest first, holding the author's name and the subject separated by two spaces.
hints:
  - 'git am takes the path to the mailbox.'
  - "git log --format can print '%an' and '%s' on one line, and --reverse turns the order round."
  - 'start is a tag at the tip as the lab was built, so start..main is what you applied.'
setup: |
  AM_DIR=/home/learner/lab/email-and-patches/am-pair
  @include shared/am-start.sh
checks:
  - name: Both patches are commits now
    run: cd /home/learner/lab/email-and-patches/am-pair/book && git log --format='%s' start..main --reverse
    expect: |
      Add the stall list
      Add the cheese stall
  - name: The authors were kept, and written down
    run: cat /home/learner/lab/email-and-patches/am-pair/who.txt
    expect: |
      Day Baker  Add the stall list
      Night Baker  Add the cheese stall
solution: |
  cd ~/lab/email-and-patches/am-pair/book
  git am ../supplied/stalls.mbox
  git log --format='%an  %s' --reverse start..main > ../who.txt
  cat ../who.txt
```

```task
id: am-report-the-failure
title: Report the patch that stopped
goal: |
  Apply `supplied/series.mbox` to `book`. The third patch will not apply.

  While the session is open, write the subject of the patch that stopped into `failing.txt` and its diff into `failing.diff`, both in the lab folder. Then put the repository back the way it was, with no session in progress and `main` where it started.
hints:
  - 'git am has a flag that prints the message it is stopped on, and it takes an argument that narrows it to the diff.'
  - 'The session directory keeps the current message in a file named after what it will become.'
  - 'Of the three ways out, one of them rewinds the branch.'
setup: |
  AM_DIR=/home/learner/lab/email-and-patches/am-report
  @include shared/am-start.sh
checks:
  - name: The failing patch is named and its diff is kept
    run: cd /home/learner/lab/email-and-patches/am-report && cat failing.txt && grep -c '^+The yard opens at half past four.$' failing.diff
    expect: |
      Open the yard earlier
      1
  - name: The diff was taken on its own, and the repository is back as it was
    run: cd /home/learner/lab/email-and-patches/am-report && head -1 failing.diff && cd book && test ! -d .git/rebase-apply && echo no session && git log --format='%s' start..main | wc -l && git status --short | wc -l
    expect: |
      ---
      no session
      0
      0
solution: |
  cd ~/lab/email-and-patches/am-report/book
  git am ../supplied/series.mbox || true
  cat .git/rebase-apply/final-commit > ../failing.txt
  git am --show-current-patch=diff > ../failing.diff
  git am --abort
  git status --short
```

```task
id: am-keep-two-of-three
title: Keep the two that fit
goal: |
  Apply `supplied/series.mbox` to `book` and, when the third patch fails, end the session so that the two patches that did apply stay as commits and nothing is left in progress.

  Do not resolve the third patch, and do not apply it some other way.
hints:
  - 'Two of the three ways out keep what was applied; one undoes it.'
  - 'There are no patches after the one that failed.'
  - 'git status tells you whether a session is still open.'
setup: |
  AM_DIR=/home/learner/lab/email-and-patches/am-keep
  @include shared/am-start.sh
checks:
  - name: Two commits applied, the third left out, nothing in progress
    run: cd /home/learner/lab/email-and-patches/am-keep/book && git log --format='%s' start..main --reverse && sed -n '1p' yard.md && test ! -d .git/rebase-apply && echo no session
    expect: |
      Add the stall list
      Add the cheese stall
      The yard opens at six.
      no session
  - name: Exactly two commits were kept, and the tree is clean
    run: cd /home/learner/lab/email-and-patches/am-keep/book && git log --format='%s' start..main | wc -l && git status --porcelain | wc -l
    expect: |
      2
      0
solution: |
  cd ~/lab/email-and-patches/am-keep/book
  git am ../supplied/series.mbox || true
  git am --skip
  git log --oneline --no-decorate -3
  git status --short
```

```task
id: am-finish-the-series
title: Finish the whole series
goal: |
  Apply all three patches of `supplied/series.mbox` to `book`, falling back to a three-way merge so that the last one can be merged rather than refused.

  Resolve the conflict in favour of the patch — the first line of `yard.md` is to read `The yard opens at half past four.` — and let the series finish, so that `main` has three new commits and the last one is still authored by the person who wrote it.
hints:
  - 'One flag makes git am fall back to a merge using the blob hashes in the patch.'
  - 'A resolved file is marked resolved with git add.'
  - 'git am --continue makes the commit from the message and author the session kept.'
setup: |
  AM_DIR=/home/learner/lab/email-and-patches/am-finish
  @include shared/am-start.sh
checks:
  - name: Three commits, the resolution kept, and nothing in progress
    run: cd /home/learner/lab/email-and-patches/am-finish/book && git log --format='%s' start..main --reverse && sed -n '1p' yard.md && git status --porcelain | wc -l
    expect: |
      Add the stall list
      Add the cheese stall
      Open the yard earlier
      The yard opens at half past four.
      0
  - name: The last commit keeps the author and the author date from the mail
    run: cd /home/learner/lab/email-and-patches/am-finish/book && git log -1 --format='%an %ad' --date=short
    expect: |
      Day Baker 2026-09-23
solution: |
  cd ~/lab/email-and-patches/am-finish/book
  git am --3way ../supplied/series.mbox || true
  printf 'The yard opens at half past four.\nThe gate is locked at nine.\nThe compost goes out on Thursday.\n' > yard.md
  git add yard.md
  git am --continue
  git log --oneline --no-decorate -4
```
