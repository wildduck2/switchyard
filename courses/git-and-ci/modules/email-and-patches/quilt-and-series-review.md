---
id: quilt-and-series-review
title: "Quilt series and final review"
summary: "Before git, and still today in distributions and in a few kernel subsystems, a patch series was a directory: a file called series listing patch files in the order they apply. git quiltimport reads that directory and turns it into commits. This lesson imports one, checks what survived the trip with git log --format, imports a second round beside it, compares the two with git range-diff, and recovers from an import that stops part way."
minutes: 65
objectives:
  - "Read a quilt series: the series file, its comments and order, and the header and diff in each patch"
  - "Check an import before making it with git quiltimport --dry-run"
  - "Import a series with --patches or QUILT_PATCHES, supplying an author for patches that have none"
  - "Verify authors, dates and trailers on the result with git log --format and %(trailers)"
  - "Compare two imports with git range-diff, and pair reworked commits with --creation-factor"
  - "Recover from a failed import, and see what a missing patch in the series does"
sources:
  - title: "git-quiltimport(1)"
    url: https://git-scm.com/docs/git-quiltimport
  - title: "git-range-diff(1)"
    url: https://git-scm.com/docs/git-range-diff
  - title: "git-log(1), pretty formats"
    url: https://git-scm.com/docs/git-log#_pretty_formats
resources:
  - title: "quilt"
    url: https://savannah.nongnu.org/projects/quilt
    kind: tool
    note: "The program the layout is named after, still used to carry distribution patches on top of an upstream release."
  - title: "git-am(1)"
    url: https://git-scm.com/docs/git-am
    kind: reference
    note: "What quiltimport leaves behind when it stops: the same `.git/rebase-apply` directory, cleared the same way."
  - title: "Debian Policy, source package formats"
    url: https://www.debian.org/doc/debian-policy/ch-source.html
    kind: spec
    note: "Where a debian/patches directory in quilt's layout comes from."
---

## A series that was never mail

A quilt series is the oldest shape a patch series takes, and the simplest: a directory holding patch files and one file called `series` that lists them in the order they apply. There is no mailbox, no `Message-ID`, no threading and no envelope — just text files, kept under their own version control or shipped inside a source package, and applied in order on top of whatever release they were written against.

Distributions still work this way. A Debian source package carries `debian/patches` in exactly this layout. `git quiltimport` is the one command that reads it.

```console runnable
$ pwd
/home/learner/lab/email-and-patches/quilt/book

$ ls -1 ..
book
patches
patches-v2

$ ls -1 ../patches
cheese-stall.patch
open-earlier.patch
series
stall-list.patch

$ cat ../patches/series
# the stalls, in the order they were written
stall-list.patch
cheese-stall.patch
open-earlier.patch

$ git log --oneline --no-decorate
b1bdc8f Note the steam time
567c5fa Start the yard book
```

Two directories of patches and a repository with two commits. The `series` file names three patches in the order they go on, and the `#` line at the top is a comment: `git quiltimport` ignores comments and blank lines, and ignores any patch file in the directory that the series does not name.

## What a quilt patch looks like inside

```console runnable
$ cat ../patches/stall-list.patch
From: Day Baker <day@yard.example>
Date: Mon, 21 Sep 2026 07:00:00 +0000
Subject: Add the stall list

Two stalls to start with, so the board has something on it.

Signed-off-by: Day Baker <day@yard.example>
---
 stalls.md | 2 ++
 1 file changed, 2 insertions(+)
 create mode 100644 stalls.md

diff --git a/stalls.md b/stalls.md
new file mode 100644
index 0000000..246281c
--- /dev/null
+++ b/stalls.md
@@ -0,0 +1,2 @@
+Stall 1: bread
+Stall 2: jam

$ head -5 ../patches/open-earlier.patch
Subject: Open the yard earlier

The bread is out of the oven by four, so the gate may as well be open.

Signed-off-by: Yard Keeper <keeper@yard.example>
```

A patch file is a description and a diff, separated by a line of three dashes. The description may start with mail headers — `From:` for the author, `Date:`, `Subject:` for the first line of the commit message — and whatever follows the blank line becomes the rest of the message, trailers and all.

`git quiltimport` reads each file with `git mailinfo`, the same program the last three lessons used on mail, which is why mail headers work in a file that was never mailed. Everything mailinfo understands works here: a `Subject:` with a `[PATCH]` prefix has the prefix stripped, a scissors line cuts, and a file with no headers at all is treated as a message with no subject.

The third patch has no `From:` and no `Date:`. That is normal in a quilt series — the directory often belongs to the project rather than to a person — and it is the one thing an import has to be told about.

## Looking before importing

```console runnable
$ git switch -q -c round1

$ git quiltimport --dry-run --patches ../patches
stall-list.patch
cheese-stall.patch
open-earlier.patch
No author found in open-earlier.patch
```

`--dry-run` reads the whole series, prints each patch file as it goes, and says what would stop it. Here that is one line: `No author found in open-earlier.patch`. Nothing has been applied and nothing has been committed.

This is worth doing every time. Without it the import applies patches until it reaches the problem, and then stops with part of the series committed and the rest not.

## Importing

```console runnable
$ git quiltimport --patches ../patches --author "Yard Keeper <keeper@yard.example>"
stall-list.patch
cheese-stall.patch
open-earlier.patch

$ git log --oneline --no-decorate
ad933c1 Open the yard earlier
2ea4e42 Add the cheese stall
7772403 Add the stall list
b1bdc8f Note the steam time
567c5fa Start the yard book

$ git status --short
```

`--patches` names the directory. Git applies each patch in series order, commits it, and prints the file name as it goes. Three patches, three commits, and a clean working tree at the end.

`--author` supplies the name and address for any patch that does not carry its own. It is not an override: the two patches with a `From:` line kept their own authors, as the next section shows. Without `--author`, and without a `From:` line, git asks at the terminal — and in a script, where there is no terminal to ask, that is a loop rather than an error. Supply it or dry-run first.

## What survived

```console runnable
$ git log -3 --format='%h %an <%ae>  author %ad  committer %cd  %s' --date=short
ad933c1 Yard Keeper <keeper@yard.example>  author 2026-10-20  committer 2026-10-20  Open the yard earlier
2ea4e42 Night Baker <night@yard.example>  author 2026-09-22  committer 2026-10-20  Add the cheese stall
7772403 Day Baker <day@yard.example>  author 2026-09-21  committer 2026-10-20  Add the stall list

$ git log -3 --format='%s%n  signed-off-by: %(trailers:key=Signed-off-by,valueonly,separator=%x2C )%n  acked-by: %(trailers:key=Acked-by,valueonly,separator=%x2C )'
Open the yard earlier
  signed-off-by: Yard Keeper <keeper@yard.example>
  acked-by: 
Add the cheese stall
  signed-off-by: Night Baker <night@yard.example>
  acked-by: Day Baker <day@yard.example>
Add the stall list
  signed-off-by: Day Baker <day@yard.example>
  acked-by: 

$ git log -1 --format=%B HEAD~1
Add the cheese stall

The cheesemonger asked for a corner near the door.

Signed-off-by: Night Baker <night@yard.example>
Acked-by: Day Baker <day@yard.example>
```

Three things to read here.

**Authors.** Day Baker and Night Baker wrote the first two patches and still own them. The third, which had no `From:` line, belongs to the address given on the command line.

**Dates.** The first two patches carried a `Date:` header, so their author dates are the days they were written. The third had none, so its author date is the moment of the import — the same as its committer date. All three committer dates are the import, because that is when these commit objects came into existence. A quilt series that cares about author dates has to carry them.

**Trailers.** `Signed-off-by:` and `Acked-by:` came through as part of the message, and `%(trailers:key=...)` reads them back out by name. They are not a special field in the commit object: they are the last paragraph of the message, and git parses them on request. The whole message of the middle commit shows them where they live.

## A second round, and the environment variable

A quilt directory is a working copy of a series, and a series gets revised. Importing the new round onto a branch of its own is how you compare the two.

```console runnable
$ git switch -q main

$ git switch -q -c round2

$ diff ../patches/open-earlier.patch ../patches-v2/open-earlier.patch
16c16
< +The yard opens at half past four.
---
> +The yard opens at half past three.

$ QUILT_PATCHES=../patches-v2 git quiltimport --author "Yard Keeper <keeper@yard.example>"
stall-list.patch
cheese-stall.patch
open-earlier.patch

$ git show --stat --oneline --no-decorate HEAD
2f00d0c Open the yard earlier
 yard.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
```

`QUILT_PATCHES` in the environment does what `--patches` does on the command line, and is what quilt itself uses, so a shell already set up for quilt work needs neither. The flag wins when both are given.

The two rounds differ by one line in one patch.

## Comparing the two imports

```console runnable
$ git range-diff main..round1 main..round2
1:  7772403 = 1:  8328683 Add the stall list
2:  2ea4e42 = 2:  da20bc1 Add the cheese stall
3:  ad933c1 < -:  ------- Open the yard earlier
-:  ------- > 3:  2f00d0c Open the yard earlier

$ git range-diff --creation-factor=100 main..round1 main..round2
1:  7772403 = 1:  8328683 Add the stall list
2:  2ea4e42 = 2:  da20bc1 Add the cheese stall
3:  ad933c1 ! 3:  2f00d0c Open the yard earlier
    @@ Commit message
      ## yard.md ##
     @@
     -The yard opens at five.
    -+The yard opens at half past four.
    ++The yard opens at half past three.
      The gate is locked at nine.
      The compost goes out on Thursday.
```

`git range-diff` takes two ranges and lines their commits up against each other. The first two are identical in both rounds and are marked `=`. The third is reported twice: `<` for the one that is only in the first range, `>` for the one only in the second.

That is not what we want to read. The commits are plainly two versions of the same change, but git did not pair them, because pairing is a judgement about cost: a one-line patch whose one line changed is a hundred per cent different, and the default creation factor of 60 says anything that different is a new commit rather than a revision of an old one.

`--creation-factor=100` raises the bar to the top, and now the pair is matched with `!` and the difference between them is printed as a diff of diffs. The lines beginning with `-` and `+` inside the indented block are the two versions of the patch, not the two versions of the file. Reading it takes a moment the first time: `-+The yard opens at half past four.` means the first round added that line and the second did not.

Pairing is the whole skill in reading a range-diff. When a reroll looks unpaired, raise the factor before concluding that a commit was dropped and another added. [[rewriting-history]] uses the same command for the series a rebase produces.

## When an import stops

```console runnable
$ git switch -q round1

$ git quiltimport --patches ../patches --author "Yard Keeper <keeper@yard.example>"
stall-list.patch
error: stalls.md: already exists in index

$ ls -1 .git/rebase-apply
info
msg
patch

$ git am --abort

$ git status --short --branch
## round1

$ cp -r ../patches ../broken

$ printf "no-such.patch\n" >> ../broken/series

$ tail -2 ../broken/series
open-earlier.patch
no-such.patch

$ git switch -q -c round3 main

$ git quiltimport --patches ../broken --author "Yard Keeper <keeper@yard.example>"
stall-list.patch
cheese-stall.patch
open-earlier.patch
no-such.patch doesn't exist. Skipping.

$ git log --oneline --no-decorate -1
8d5f90f Open the yard earlier

$ rm -rf ../broken
```

Importing a series that is already applied fails on the first patch: `stalls.md` would be created again, and `git apply` refuses.

What matters is the state it leaves. `git quiltimport` applies patches through the same machinery as `git am`, in the same `.git/rebase-apply` directory, and when it stops it leaves that directory behind. The repository is in the middle of an operation until it is cleared, and `git switch` will say so. `git am --abort` is the cleanup — the same command, because it is the same state.

A patch named in `series` that is not in the directory is not an error at all. Git prints `no-such.patch doesn't exist. Skipping.` and carries on with the rest, so a typo in the series file loses a patch quietly. Read the list of file names the import prints; it is the only confirmation that what you meant to apply is what was applied.

## Where things ended up

```console runnable
$ git switch -q round1

$ git branch --list
  main
* round1
  round2
  round3

$ git diff --stat round1 round3

$ git status --short
```

Three branches off the same two-commit base: `round1` and `round3` from the first series, `round2` from the second. `round1` and `round3` have no difference between them, which is the useful property of this whole arrangement — a quilt directory is a description of a change that can be applied again and again and give the same tree.

What it does not give again is the same commits. Every import makes new objects with new committer dates, and anything the patches do not carry — author dates, author names, the order anybody applied them in before — is supplied at import time or lost. That is the trade for a format that is just files: it travels anywhere, and it remembers only what was written down.

```quiz
id: quilt-series-file
question: "A quilt directory holds five `.patch` files, and `series` names three of them with a `#` comment at the top. What does `git quiltimport` apply?"
options:
  - text: "The three named in series, in that order; the comment and the other two files are ignored"
    correct: true
  - "All five, in the order the series names and then alphabetically"
  - "The three named, in alphabetical order"
  - "Nothing; a comment in series is an error"
explain: "The series file is the list and the order. Files it does not name might as well not be there."
```

```quiz
id: quilt-no-author
question: "A patch in the series has no `From:` line and no `--author` was given, and the import is running in a script with no terminal. What happens?"
options:
  - text: "Git asks for an author and never gets one, so the import does not finish"
    correct: true
  - "Git uses the committer identity from the configuration"
  - "Git skips the patch and carries on"
  - "Git exits with an error straight away"
explain: "It asks at the terminal. `--dry-run` reports the problem instead, which is why it is worth running first."
```

```quiz
id: quilt-dates
question: "A quilt patch carries `From:` but no `Date:`. What author date does the imported commit get?"
options:
  - text: "The moment of the import, the same as its committer date"
    correct: true
  - "The modification time of the patch file"
  - "The author date of the commit it is applied on top of"
  - "No date; the field is left empty"
explain: "Nothing in the file says when it was written, so git uses now. A series that cares has to carry a Date header."
```

```quiz
id: quilt-range-diff-pairing
question: "`git range-diff` shows a commit as `<` on the left and another as `>` on the right, with the same subject. What is the first thing to try?"
options:
  - text: "Raise --creation-factor, because the two are too different for the default to pair them"
    correct: true
  - "Compare the branches with git diff instead"
  - "Re-run with --no-patch"
  - "Nothing; the commit really was dropped and a new one added"
explain: "Pairing is a cost judgement. A small patch whose content changed can easily exceed the default factor of 60."
```

```quiz
id: quilt-failed-import
question: "An import stops part way and `git switch` then refuses with `cannot switch branch while rebasing`. What clears it?"
options:
  - text: "git am --abort, because quiltimport applies through the same machinery and leaves the same state"
    correct: true
  - "git quiltimport --abort"
  - "git reset --hard, which removes .git/rebase-apply"
  - "git rebase --skip"
explain: "`.git/rebase-apply` is the am state directory. The command that made it is the command that clears it."
```

```task
id: quilt-check-before-importing
title: Check the series before importing it
goal: |
  In the lab's `book`, on a new branch called `look` started from `main`, find out what importing `../patches` would do — without applying anything — and write what git says into `../check.txt`.

  The repository must be exactly where it started afterwards: same commit, nothing staged, no branch switched away from `look`.
hints:
  - 'One flag reads the whole series and commits nothing.'
  - 'Both the patch names and the complaint go to the same place; redirect standard output and standard error together.'
  - 'A dry run that found a problem still exits zero.'
setup: |
  QUILT_DIR=/home/learner/lab/email-and-patches/quilt-look
  @include shared/quilt-start.sh
checks:
  - name: The three patches and the one problem
    run: "cat /home/learner/lab/email-and-patches/quilt-look/check.txt"
    expect: |
      stall-list.patch
      cheese-stall.patch
      open-earlier.patch
      No author found in open-earlier.patch
  - name: Nothing was applied
    run: "git -C /home/learner/lab/email-and-patches/quilt-look/book log --oneline --no-decorate look && git -C /home/learner/lab/email-and-patches/quilt-look/book status --short --branch"
    expect: |
      b1bdc8f Note the steam time
      567c5fa Start the yard book
      ## look
solution: |
  cd ~/lab/email-and-patches/quilt-look/book
  git switch -c look
  git quiltimport --dry-run --patches ../patches > ../check.txt 2>&1
  cat ../check.txt
```

```task
id: quilt-import-and-verify
title: Import the series and check what survived
goal: |
  In the lab's `book`, import `../patches` onto a new branch called `round1` started from `main`, giving `Yard Keeper <keeper@yard.example>` as the author for anything that has none.

  Then write three files in the lab folder, all taken from the imported commits rather than typed out:

  `authors.txt` — one line per imported commit, oldest first, as `<author name> <email in angle brackets>` followed by the subject, separated by a single space.

  `dates.txt` — the author dates of the two oldest imported commits, oldest first, in `YYYY-MM-DD` form, one per line.

  `trailers.txt` — the `Acked-by` value of the commit that has one.
hints:
  - '`--author` only fills in what the patch does not say.'
  - '`git log --reverse` prints oldest first, and `--format` takes `%an`, `%ae`, `%ad` and `%s`.'
  - '`%(trailers:key=Acked-by,valueonly)` pulls one trailer out by name.'
setup: |
  QUILT_DIR=/home/learner/lab/email-and-patches/quilt-import
  @include shared/quilt-start.sh
checks:
  - name: The series is on round1
    run: "git -C /home/learner/lab/email-and-patches/quilt-import/book log --format=%s round1 | head -3"
    expect: |
      Open the yard earlier
      Add the cheese stall
      Add the stall list
  - name: The authors came from the patches
    run: "cat /home/learner/lab/email-and-patches/quilt-import/authors.txt"
    expect: |
      Day Baker <day@yard.example> Add the stall list
      Night Baker <night@yard.example> Add the cheese stall
      Yard Keeper <keeper@yard.example> Open the yard earlier
  - name: The two dated patches kept their dates
    run: "cat /home/learner/lab/email-and-patches/quilt-import/dates.txt"
    expect: |
      2026-09-21
      2026-09-22
  - name: The undated one was dated by the import
    run: "cd /home/learner/lab/email-and-patches/quilt-import/book && git log -1 --format=%s round1 && test \"$(git log -1 --format=%ad round1)\" = \"$(git log -1 --format=%cd round1)\" && echo same"
    expect: |
      Open the yard earlier
      same
  - name: The trailer came through
    run: "cat /home/learner/lab/email-and-patches/quilt-import/trailers.txt"
    expect: |
      Day Baker <day@yard.example>
solution: |
  cd ~/lab/email-and-patches/quilt-import/book
  git switch -c round1
  git quiltimport --patches ../patches --author "Yard Keeper <keeper@yard.example>"
  git log --reverse --format='%an <%ae> %s' -3 > ../authors.txt
  git log --reverse --format='%ad' --date=short -3 | head -2 > ../dates.txt
  git log --format='%(trailers:key=Acked-by,valueonly)' -3 | grep . > ../trailers.txt
  cat ../authors.txt ../dates.txt ../trailers.txt
```

```task
id: quilt-compare-the-rounds
title: Compare the two rounds
goal: |
  In the lab's `book`, import `../patches` onto a branch called `first` and `../patches-v2` onto a branch called `second`, both started from `main`, with `Yard Keeper <keeper@yard.example>` as the fallback author. Use the environment variable rather than the flag for the second import.

  Then write a comparison of the two ranges into `../compare.txt`, forcing git to pair the reworked commit with its earlier version rather than reporting it as one dropped and one added.
hints:
  - '`QUILT_PATCHES` is the variable, and it only needs to be set for the one command.'
  - '`git range-diff <range> <range>` takes two ranges, each starting from main.'
  - 'The default creation factor is 60; the highest it goes is 100.'
setup: |
  QUILT_DIR=/home/learner/lab/email-and-patches/quilt-compare
  @include shared/quilt-start.sh
checks:
  - name: Both branches carry the whole series
    run: "git -C /home/learner/lab/email-and-patches/quilt-compare/book log --format=%s first | head -3 && git -C /home/learner/lab/email-and-patches/quilt-compare/book log --format=%s second | head -3"
    expect: |
      Open the yard earlier
      Add the cheese stall
      Add the stall list
      Open the yard earlier
      Add the cheese stall
      Add the stall list
  - name: They differ by the one line
    run: "git -C /home/learner/lab/email-and-patches/quilt-compare/book diff first second | grep -E '^[-+]The yard'"
    expect: |
      -The yard opens at half past four.
      +The yard opens at half past three.
  - name: The comparison pairs all three
    run: "sed -E 's/[0-9a-f]{7}/0000000/g' /home/learner/lab/email-and-patches/quilt-compare/compare.txt | head -3"
    expect: |
      1:  0000000 = 1:  0000000 Add the stall list
      2:  0000000 = 2:  0000000 Add the cheese stall
      3:  0000000 ! 3:  0000000 Open the yard earlier
  - name: And shows the line that moved
    run: "grep -c -F '++The yard opens at half past three.' /home/learner/lab/email-and-patches/quilt-compare/compare.txt"
    expect: |
      1
solution: |
  cd ~/lab/email-and-patches/quilt-compare/book
  git switch -c first
  git quiltimport --patches ../patches --author "Yard Keeper <keeper@yard.example>"
  git switch main
  git switch -c second
  QUILT_PATCHES=../patches-v2 git quiltimport --author "Yard Keeper <keeper@yard.example>"
  git range-diff --creation-factor=100 main..first main..second > ../compare.txt
  cat ../compare.txt
```

```task
id: quilt-recover-from-a-stop
title: Recover from an import that stopped
goal: |
  In the lab's `book`, import `../patches` onto a branch called `round1` started from `main`, with `Yard Keeper <keeper@yard.example>` as the fallback author. Then run the same import again, on the same branch, so that it fails — and write everything it said into `../failed.txt`.

  Clear whatever the failed import left behind, so that the repository is not in the middle of an operation any more and `round1` still has its three commits.
hints:
  - 'A series that is already applied fails on its first patch.'
  - 'The leftovers are in a directory under `.git`; `git status` will tell you something is in progress.'
  - 'quiltimport applies patches the way one other command does, and that command has the flag that cleans up after it.'
setup: |
  QUILT_DIR=/home/learner/lab/email-and-patches/quilt-stop
  @include shared/quilt-start.sh
checks:
  - name: The second import failed where it should
    run: "cat /home/learner/lab/email-and-patches/quilt-stop/failed.txt"
    expect: |
      stall-list.patch
      error: stalls.md: already exists in index
  - name: Nothing is in progress and the branch is intact
    run: "git -C /home/learner/lab/email-and-patches/quilt-stop/book status --short --branch && git -C /home/learner/lab/email-and-patches/quilt-stop/book log --format=%s -3 round1"
    expect: |
      ## round1
      Open the yard earlier
      Add the cheese stall
      Add the stall list
  - name: The leftovers are gone
    run: "cd /home/learner/lab/email-and-patches/quilt-stop/book && git log -1 --format=%s round1 && if [ -e .git/rebase-apply ]; then echo still-there; else echo gone; fi"
    expect: |
      Open the yard earlier
      gone
solution: |
  cd ~/lab/email-and-patches/quilt-stop/book
  git switch -c round1
  git quiltimport --patches ../patches --author "Yard Keeper <keeper@yard.example>"
  git quiltimport --patches ../patches --author "Yard Keeper <keeper@yard.example>" > ../failed.txt 2>&1
  git am --abort
  git status --short --branch
```
