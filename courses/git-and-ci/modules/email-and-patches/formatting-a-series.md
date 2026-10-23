---
id: formatting-a-series
title: "Formatting a patch series"
summary: "git format-patch turns commits into one mail-shaped file each, keeping the author, the date, the message, the sign-off and the diff. This lesson reads a formatted patch line by line, adds a cover letter with its shortlog and diffstat, writes the subject from the branch description, records the base commit and the prerequisites a maintainer needs, controls numbering and subject prefixes, threads a series, writes an mbox to standard output, and rerolls the series as v2 and v3 with a range-diff and an interdiff."
minutes: 75
objectives:
  - "Turn a range of commits into numbered patch files with git format-patch, and choose where they land"
  - "Read every part of a formatted patch: the From line, the headers, the body, the three dashes, the diffstat and the signature"
  - "Keep a second author's identity and sign-off intact, and rewrite the envelope sender with --from"
  - "Add a cover letter and fill its subject and blurb from the branch description"
  - "Record where the series applies with --base, and read prerequisite-patch-id"
  - "Control numbering and subject prefixes with --start-number, --subject-prefix, --rfc, -v and --numbered-files"
  - "Thread a series with --thread, and write the whole series to standard output as an mbox"
  - "Reroll a series as v2 with --range-diff, and know when --interdiff says more"
sources:
  - title: "git-format-patch(1)"
    url: https://git-scm.com/docs/git-format-patch
  - title: "git-range-diff(1)"
    url: https://git-scm.com/docs/git-range-diff
  - title: "Pro Git, chapter 5.2, contributing to a project"
    url: https://git-scm.com/book/en/v2/Distributed-Git-Contributing-to-a-Project
resources:
  - title: "git-format-patch(1), --base"
    url: https://git-scm.com/docs/git-format-patch#Documentation/git-format-patch.txt---basegtltcommitishgt
    kind: reference
    note: "Records base-commit and, for commits between the base and the series, prerequisite-patch-id."
  - title: "git-patch-id(1)"
    url: https://git-scm.com/docs/git-patch-id
    kind: reference
    note: "The hash of a change's content, independent of its commit; what a prerequisite line carries."
  - title: "git-send-email(1)"
    url: https://git-scm.com/docs/git-send-email
    kind: tool
    note: "The other half of the job: sending the files this lesson writes."
---

## One commit, one file, shaped like mail

A patch series is how a change travels when the two sides share no server. `git format-patch` writes one file per commit, and each file is a complete mail message: headers at the top, the commit message as the body, the diff below. Send them, and the person at the other end can rebuild your commits exactly — author, date, message and all — with `git am`.

That is the difference between `git diff` and `git format-patch`. A diff carries the change; a formatted patch carries the commit.

## What the lab holds

```console runnable
$ pwd
/home/learner/lab/email-and-patches/series/book

$ ls -A ..
book
origin.git

$ git log --oneline --all
fdb48c5 Open the yard earlier
ca2fe5f Add the cheese stall
8e422d1 Add the stall list
016d372 Note the steam time
48ba3fd Start the yard book

$ git log --format='%h  %an  %s' main..series
fdb48c5  Day Baker  Open the yard earlier
ca2fe5f  Night Baker  Add the cheese stall
8e422d1  Day Baker  Add the stall list

$ git status --short --branch
## series
```

A clone of a small shared repository. `main` is two commits long and tracks `origin/main`; the branch `series` holds three commits on top of it, one of them written by somebody else. Nothing has been sent yet.

## Formatting the series

```console runnable
$ git format-patch main..series
0001-Add-the-stall-list.patch
0002-Add-the-cheese-stall.patch
0003-Open-the-yard-earlier.patch

$ ls *.patch
0001-Add-the-stall-list.patch
0002-Add-the-cheese-stall.patch
0003-Open-the-yard-earlier.patch

$ rm -f 0001-*.patch 0002-*.patch 0003-*.patch

$ git format-patch -o ../out/v1 main..series
../out/v1/0001-Add-the-stall-list.patch
../out/v1/0002-Add-the-cheese-stall.patch
../out/v1/0003-Open-the-yard-earlier.patch

$ ls ../out/v1
0001-Add-the-stall-list.patch
0002-Add-the-cheese-stall.patch
0003-Open-the-yard-earlier.patch
```

The argument is a range, and `main..series` is the usual one: every commit on the branch that is not on `main`. One file per commit, numbered in the order they will be applied — oldest first, which is the opposite of how `git log` lists them.

The file names come from the subject lines, lowercased and hyphenated, which makes a directory of patches readable at a glance. Without `-o`, they land in the current directory, which is rarely what you want; `-o` writes them somewhere of their own and creates the directory if it is not there.

## The shape of a patch

```console runnable
$ cat ../out/v1/0001-Add-the-stall-list.patch
From 8e422d17f449cf9439f284094b4da4487a1ce9a8 Mon Sep 17 00:00:00 2001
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
+++ b/stalls.md
@@ -0,0 +1,2 @@
+Stall 1: bread
+Stall 2: jam
-- 
2.53.0
```

Every part of this file does a job:

- `From 8e422d1… Mon Sep 17 00:00:00 2001` — the mbox separator line, carrying the commit's full hash. The date is a fixed, meaningless one that Git has always used here; it marks the file as a formatted patch rather than a real mailbox.
- `From:`, `Date:`, `Subject:` — the author's name and address, the author date, and the commit's subject with `[PATCH 1/3]` in front of it.
- The blank line, then the rest of the commit message, if there is any.
- `---` on a line of its own: three dashes, the boundary mail readers and `git am` use to find where the message stops and the machinery starts. Anything between the three dashes and the diff is commentary that will not be committed.
- The diffstat, then the diff itself.
- `-- ` and the version number: the mail signature, which `git am` strips.

## A second author, kept intact

```console runnable
$ cat ../out/v1/0002-Add-the-cheese-stall.patch
From ca2fe5fc0885752c2c89f8d6b38f4c0c4ef46750 Mon Sep 17 00:00:00 2001
From: Night Baker <night@yard.example>
Date: Tue, 22 Sep 2026 07:00:00 +0000
Subject: [PATCH 2/3] Add the cheese stall

The cheesemonger asked for a corner near the door.

Signed-off-by: Night Baker <night@yard.example>
---
 stalls.md | 1 +
 1 file changed, 1 insertion(+)

diff --git a/stalls.md b/stalls.md
index 246281c..680dcea 100644
--- a/stalls.md
+++ b/stalls.md
@@ -1,2 +1,3 @@
 Stall 1: bread
 Stall 2: jam
+Stall 3: cheese
-- 
2.53.0
```

The second commit was written by somebody else, and the patch says so: the `From:` header is theirs, not the sender's, and the sign-off they wrote is in the body where they put it.

`--from` is for the case where you send somebody else's work from your own address. It puts your address in the header and moves the original author into an in-body `From:` line directly under the subject, which `git am` reads back out — so the commit is still attributed to them when it is applied.

## The cover letter

```console runnable
$ rm -rf ../out/v1

$ git format-patch -o ../out/v1 --cover-letter --base=main main..series
../out/v1/0000-cover-letter.patch
../out/v1/0001-Add-the-stall-list.patch
../out/v1/0002-Add-the-cheese-stall.patch
../out/v1/0003-Open-the-yard-earlier.patch

$ cat ../out/v1/0000-cover-letter.patch
From fdb48c53eb5ac80d723fcb8c598582b0b77d594b Mon Sep 17 00:00:00 2001
From: Day Baker <day@yard.example>
Date: Tue, 20 Oct 2026 08:08:39 +0000
Subject: [PATCH 0/3] *** SUBJECT HERE ***

*** BLURB HERE ***

Day Baker (2):
  Add the stall list
  Open the yard earlier

Night Baker (1):
  Add the cheese stall

 stalls.md | 3 +++
 yard.md   | 2 +-
 2 files changed, 4 insertions(+), 1 deletion(-)
 create mode 100644 stalls.md


base-commit: 016d3728984a4d05ffd62bc1ae91a816035e7d1e
-- 
2.53.0
```

`--cover-letter` adds `0000-cover-letter.patch`: a message with no diff whose job is to explain the series as a whole. Git fills in what it can — a shortlog grouped by author, and the diffstat of the whole range — and leaves two placeholders, `*** SUBJECT HERE ***` and `*** BLURB HERE ***`, which are yours to replace before sending. Leaving them in is the classic first-series mistake.

`--base=main` adds a `base-commit:` trailer at the end: the commit the series applies on top of. It costs nothing and saves the maintainer a guess.

## Writing the cover from the branch description

```console runnable
$ git config set branch.series.description 'Lay out the market stalls

The cheese stall needs a corner, and the opening time moves with it.'

$ git format-patch -o ../out/desc --cover-letter --cover-from-description=auto main..series
../out/desc/0000-cover-letter.patch
../out/desc/0001-Add-the-stall-list.patch
../out/desc/0002-Add-the-cheese-stall.patch
../out/desc/0003-Open-the-yard-earlier.patch

$ head -8 ../out/desc/0000-cover-letter.patch
From fdb48c53eb5ac80d723fcb8c598582b0b77d594b Mon Sep 17 00:00:00 2001
From: Day Baker <day@yard.example>
Date: Tue, 20 Oct 2026 08:08:39 +0000
Subject: [PATCH 0/3] Lay out the market stalls

The cheese stall needs a corner, and the opening time moves with it.

Day Baker (2):

$ rm -rf ../out/desc
```

Every branch can carry a description. `git branch --edit-description` opens an editor for it; the configuration key behind that editor is `branch.<name>.description`, which can be set directly.

`--cover-from-description=auto` then fills the cover letter from it: the first line becomes the subject when the description has a subject-shaped first line, and the rest becomes the blurb. The default is `message`, which puts the whole description in the body and leaves the subject placeholder alone — which is why the cover letters later in this lesson still say `*** SUBJECT HERE ***` while carrying the description underneath.

## Where the series applies

```console runnable
$ git format-patch -o ../out/auto --cover-letter --base=auto main..series
fatal: failed to get upstream, if you want to record base commit automatically,
please use git branch --set-upstream-to to track a remote branch.
Or you could specify base commit by --base=<base-commit-id> manually

$ git branch --set-upstream-to=origin/main series
branch 'series' set up to track 'origin/main'.

$ git format-patch -o ../out/auto --cover-letter --base=auto main..series
../out/auto/0000-cover-letter.patch
../out/auto/0001-Add-the-stall-list.patch
../out/auto/0002-Add-the-cheese-stall.patch
../out/auto/0003-Open-the-yard-earlier.patch

$ tail -5 ../out/auto/0000-cover-letter.patch

base-commit: 016d3728984a4d05ffd62bc1ae91a816035e7d1e
-- 
2.53.0


$ git rev-parse main
016d3728984a4d05ffd62bc1ae91a816035e7d1e

$ rm -rf ../out/auto

$ git format-patch -o ../out/pre --cover-letter --base=main~1 main..series
../out/pre/0000-cover-letter.patch
../out/pre/0001-Add-the-stall-list.patch
../out/pre/0002-Add-the-cheese-stall.patch
../out/pre/0003-Open-the-yard-earlier.patch

$ tail -6 ../out/pre/0000-cover-letter.patch

base-commit: 48ba3fd9672b2a1dc4233d8600dd85af27ade788
prerequisite-patch-id: c30529ef930f8df72175a7446a82fc0f285a37c7
-- 
2.53.0


$ git rev-parse main~1
48ba3fd9672b2a1dc4233d8600dd85af27ade788

$ git diff main~1 main | git patch-id --stable
c30529ef930f8df72175a7446a82fc0f285a37c7 0000000000000000000000000000000000000000

$ rm -rf ../out/pre
```

`--base=auto` works out the base from the branch's upstream, so it needs one; the branch here tracks nothing, and the error says exactly what to do about it. Once `series` tracks `origin/main`, `auto` records the tip of `main`, which is what `--base=main` recorded by hand.

The second half is the interesting one. `--base=main~1` claims the series applies on top of an older commit — one that does not include `Note the steam time`. Git notices the gap and writes a `prerequisite-patch-id:` line for every commit between the stated base and the series: the content hash of that change, as `git patch-id --stable` computes it, and the capture shows the two matching. A maintainer with `git apply` and the patch-ids of what they already have can tell whether they are missing a dependency, without needing to have seen your branch.

## Numbering and prefixes

```console runnable
$ git format-patch -o ../out/n --subject-prefix="PATCH yard" main..series
../out/n/0001-Add-the-stall-list.patch
../out/n/0002-Add-the-cheese-stall.patch
../out/n/0003-Open-the-yard-earlier.patch

$ head -4 ../out/n/0001-Add-the-stall-list.patch
From 8e422d17f449cf9439f284094b4da4487a1ce9a8 Mon Sep 17 00:00:00 2001
From: Day Baker <day@yard.example>
Date: Mon, 21 Sep 2026 07:00:00 +0000
Subject: [PATCH yard 1/3] Add the stall list

$ rm -rf ../out/n

$ git format-patch -o ../out/n --rfc main..series
../out/n/0001-Add-the-stall-list.patch
../out/n/0002-Add-the-cheese-stall.patch
../out/n/0003-Open-the-yard-earlier.patch

$ head -4 ../out/n/0001-Add-the-stall-list.patch
From 8e422d17f449cf9439f284094b4da4487a1ce9a8 Mon Sep 17 00:00:00 2001
From: Day Baker <day@yard.example>
Date: Mon, 21 Sep 2026 07:00:00 +0000
Subject: [RFC PATCH 1/3] Add the stall list

$ rm -rf ../out/n

$ git format-patch -o ../out/n --start-number 7 main..series
../out/n/0007-Add-the-stall-list.patch
../out/n/0008-Add-the-cheese-stall.patch
../out/n/0009-Open-the-yard-earlier.patch

$ ls ../out/n
0007-Add-the-stall-list.patch
0008-Add-the-cheese-stall.patch
0009-Open-the-yard-earlier.patch

$ rm -rf ../out/n

$ git format-patch -o ../out/n --numbered-files main..series
../out/n/1
../out/n/2
../out/n/3

$ ls ../out/n
1
2
3

$ head -4 ../out/n/2
From ca2fe5fc0885752c2c89f8d6b38f4c0c4ef46750 Mon Sep 17 00:00:00 2001
From: Night Baker <night@yard.example>
Date: Tue, 22 Sep 2026 07:00:00 +0000
Subject: [PATCH 2/3] Add the cheese stall

$ rm -rf ../out/n

$ git format-patch -o ../out/n -1 series
../out/n/0001-Open-the-yard-earlier.patch

$ head -4 ../out/n/0001-Open-the-yard-earlier.patch
From fdb48c53eb5ac80d723fcb8c598582b0b77d594b Mon Sep 17 00:00:00 2001
From: Day Baker <day@yard.example>
Date: Wed, 23 Sep 2026 07:00:00 +0000
Subject: [PATCH] Open the yard earlier

$ rm -rf ../out/n
```

Five ways to change the labels, none of which change the patches:

- `--subject-prefix` replaces the word `PATCH` in the brackets, which is how a project with several mailing lists routes a series.
- `--rfc` is a shorthand that puts `RFC` in front of it: this is for discussion, not for applying.
- `--start-number` begins the count somewhere else, and the total moves with it.
- `--numbered-files` drops the subject from the file name and leaves the number, which is what a script wants.
- `-1` (or any count) formats that many commits from the tip instead of a range, and a lone patch gets no `1/1` — just `[PATCH]`.

`-v2` belongs in this list too, and it has a section of its own below.

## Threading

```console runnable
$ git format-patch -o ../out/th --thread --cover-letter main..series
../out/th/0000-cover-letter.patch
../out/th/0001-Add-the-stall-list.patch
../out/th/0002-Add-the-cheese-stall.patch
../out/th/0003-Open-the-yard-earlier.patch

$ grep -i -E "^(Message-ID|In-Reply-To|References):" ../out/th/0000-cover-letter.patch
Message-ID: <cover.1792483719.git.day@yard.example>

$ grep -i -E "^(Message-ID|In-Reply-To|References):" ../out/th/0002-Add-the-cheese-stall.patch
Message-ID: <ca2fe5fc0885752c2c89f8d6b38f4c0c4ef46750.1792483719.git.day@yard.example>
In-Reply-To: <cover.1792483719.git.day@yard.example>
References: <cover.1792483719.git.day@yard.example>

$ rm -rf ../out/th
```

`--thread` adds the headers a mail reader uses to draw a thread: every patch gets a `Message-ID`, and the ones after the cover letter point back at it with `In-Reply-To` and `References`. The default shape is `shallow` — everything replies to the cover letter; `--thread=deep` makes each patch reply to the one before it.

The number in the middle of each id is the moment the series was generated, so a reroll of the same commits gets different ids, as it should.

## One file, many messages

```console runnable
$ git format-patch --stdout main..series | head -5
From 8e422d17f449cf9439f284094b4da4487a1ce9a8 Mon Sep 17 00:00:00 2001
From: Day Baker <day@yard.example>
Date: Mon, 21 Sep 2026 07:00:00 +0000
Subject: [PATCH 1/3] Add the stall list


$ git format-patch --stdout main..series | grep -c "^From [0-9a-f]"
3

$ git format-patch --stdout main..series > ../out/series.mbox

$ wc -l ../out/series.mbox
67 ../out/series.mbox
```

`--stdout` writes the whole series as a single stream in mbox format, which is to say the same files concatenated, each starting with its `From ` line. That is the form `git am` reads, so a series can go from one repository to another through a pipe with no files in between.

## Rerolling

```console runnable
$ git tag v1

$ git commit -q --amend -m 'Open the yard at half past four'

$ git log --oneline main..series
2380402 Open the yard at half past four
ca2fe5f Add the cheese stall
8e422d1 Add the stall list

$ git range-diff main..v1 main..series
1:  8e422d1 = 1:  8e422d1 Add the stall list
2:  ca2fe5f = 2:  ca2fe5f Add the cheese stall
3:  fdb48c5 ! 3:  2380402 Open the yard earlier
    @@ Metadata
     Author: Day Baker <day@yard.example>
     
      ## Commit message ##
    -    Open the yard earlier
    +    Open the yard at half past four
     
      ## yard.md ##
     @@
```

A series rarely lands on the first try. The second round is a new set of patches made from rewritten commits, and the question every reviewer asks is: what changed since last time?

So tag the old tip before rewriting it. With `v1` pointing at what was sent, `git range-diff main..v1 main..series` answers the question directly: it pairs the commits of the two rounds and shows, for each pair, whether it is unchanged (`=`), changed (`!`), or present in only one round. Here the first two are identical and the third has a new subject — and the diff inside the pair is a diff of diffs, so the message change shows up as a changed line in the commit message section.

## Version two

```console runnable
$ git format-patch -o ../out/v2 -v2 --cover-letter --base=main --range-diff=main..v1 main..series
../out/v2/v2-0000-cover-letter.patch
../out/v2/v2-0001-Add-the-stall-list.patch
../out/v2/v2-0002-Add-the-cheese-stall.patch
../out/v2/v2-0003-Open-the-yard-at-half-past-four.patch

$ ls ../out/v2
v2-0000-cover-letter.patch
v2-0001-Add-the-stall-list.patch
v2-0002-Add-the-cheese-stall.patch
v2-0003-Open-the-yard-at-half-past-four.patch

$ cat ../out/v2/v2-0000-cover-letter.patch
From 2380402f4a84c704aaf8e835df6c40384e16901b Mon Sep 17 00:00:00 2001
From: Day Baker <day@yard.example>
Date: Tue, 20 Oct 2026 08:08:39 +0000
Subject: [PATCH v2 0/3] *** SUBJECT HERE ***

Lay out the market stalls

The cheese stall needs a corner, and the opening time moves with it.

Day Baker (2):
  Add the stall list
  Open the yard at half past four

Night Baker (1):
  Add the cheese stall

 stalls.md | 3 +++
 yard.md   | 2 +-
 2 files changed, 4 insertions(+), 1 deletion(-)
 create mode 100644 stalls.md

Range-diff against v1:
1:  8e422d1 = 1:  8e422d1 Add the stall list
2:  ca2fe5f = 2:  ca2fe5f Add the cheese stall
3:  fdb48c5 ! 3:  2380402 Open the yard earlier
    @@ Metadata
     Author: Day Baker <day@yard.example>
     
      ## Commit message ##
    -    Open the yard earlier
    +    Open the yard at half past four
     
      ## yard.md ##
     @@

base-commit: 016d3728984a4d05ffd62bc1ae91a816035e7d1e
-- 
2.53.0
```

`-v2` does three things at once: it writes `[PATCH v2 n/3]` in the subjects, it puts `v2-` in front of the file names so the two rounds can live in one directory, and it marks the series as a reroll for the tools at the other end.

`--range-diff=main..v1` appends the range-diff to the cover letter, under its own heading, exactly where a reviewer will look for it. Passing the old range explicitly — rather than the single tag — keeps the pairing honest when the rewrite touched the first commit of the series.

Note the subject: the branch description set earlier is in the body, but the subject is still the placeholder, because `--cover-from-description` was not passed and the default only fills the body.

## Interdiff, and when it says nothing

```console runnable
$ git format-patch -o ../out/id -v2 --interdiff=v1 main..series
../out/id/v2-0000-cover-letter.patch
../out/id/v2-0001-Add-the-stall-list.patch
../out/id/v2-0002-Add-the-cheese-stall.patch
../out/id/v2-0003-Open-the-yard-at-half-past-four.patch

$ sed -n "/^Interdiff/,$ p" ../out/id/v2-0000-cover-letter.patch
Interdiff against v1:
-- 
2.53.0


$ rm -rf ../out/id
```

`--interdiff` answers a different question: not how the commits changed, but how the end result changed. This reroll only reworded a commit message, so the tree at the tip is identical to the tree at the tip of `v1`, and the interdiff is empty. Empty is the answer — "nothing about the result changed, only the presentation".

Unlike `--range-diff`, `--interdiff` takes a single commit, not a range: it is the old tip you are comparing against.

## Version three, with both

```console runnable
$ git tag v2

$ sed -i '1s/half past four/twenty past four/' yard.md

$ git commit -q --amend -a -m 'Open the yard at twenty past four'

$ git format-patch -o ../out/v3 -v3 --cover-letter --base=main --range-diff=main..v2 --interdiff=v2 main..series
../out/v3/v3-0000-cover-letter.patch
../out/v3/v3-0001-Add-the-stall-list.patch
../out/v3/v3-0002-Add-the-cheese-stall.patch
../out/v3/v3-0003-Open-the-yard-at-twenty-past-four.patch

$ sed -n "/^Interdiff/,$ p" ../out/v3/v3-0000-cover-letter.patch
Interdiff against v2:
diff --git a/yard.md b/yard.md
index 7d62536..33acf3f 100644
--- a/yard.md
+++ b/yard.md
@@ -1,3 +1,3 @@
-The yard opens at half past four.
+The yard opens at twenty past four.
 The gate is locked at nine.
 The compost goes out on Thursday.
Range-diff against v2:
1:  8e422d1 = 1:  8e422d1 Add the stall list
2:  ca2fe5f = 2:  ca2fe5f Add the cheese stall
3:  2380402 ! 3:  82a7048 Open the yard at half past four
    @@ Metadata
     Author: Day Baker <day@yard.example>
     
      ## Commit message ##
    -    Open the yard at half past four
    +    Open the yard at twenty past four
     
      ## yard.md ##
     @@
     -The yard opens at five.
    -+The yard opens at half past four.
    ++The yard opens at twenty past four.
      The gate is locked at nine.
      The compost goes out on Thursday.

base-commit: 016d3728984a4d05ffd62bc1ae91a816035e7d1e
-- 
2.53.0
```

The third round changes a line as well as a message, and now the two tools say different things. The interdiff shows one changed line: that is all a reader who only cares about the result needs. The range-diff shows the same change twice over — once as a different subject, once as a different line inside the third patch's own diff, with the `-+` and `++` prefixes that mark a line removed from and added to a diff rather than to a file.

Both go in the cover letter; a project that wants only one will say which.

## Where things ended up

```console runnable
$ ls ../out
series.mbox
v1
v2
v3

$ ls ../out/v3
v3-0000-cover-letter.patch
v3-0001-Add-the-stall-list.patch
v3-0002-Add-the-cheese-stall.patch
v3-0003-Open-the-yard-at-twenty-past-four.patch

$ git log --oneline --graph --all
* 82a7048 Open the yard at twenty past four
| * 2380402 Open the yard at half past four
|/  
| * fdb48c5 Open the yard earlier
|/  
* ca2fe5f Add the cheese stall
* 8e422d1 Add the stall list
* 016d372 Note the steam time
* 48ba3fd Start the yard book

$ git status --short
```

Three rounds of the same three commits, each in its own directory, plus an mbox of the first round. The branch tip has been rewritten twice, and the two tags still point at what was sent, which is the only reason the range-diffs above were possible.

The next lesson takes these files and applies them with `git am`, including the parts that fail, and sending them to a mail sink running on this machine comes three lessons later. The tags and signatures that go with a release belong to [[signing-and-releases]].

## The whole loop

1. `git format-patch main..series` writes one mail-shaped file per commit, oldest first, named after the subject; `-o <dir>` chooses where.
2. A patch holds the author, the author date, the subject with its `[PATCH n/m]` prefix, the message, three dashes, a diffstat and the diff.
3. A second author's `From:` and sign-off survive; `--from` moves the original author into an in-body `From:` line.
4. `--cover-letter` adds `0000-`, with a shortlog and the whole diffstat, and two placeholders to fill in.
5. `branch.<name>.description` plus `--cover-from-description=auto` fills them from the branch itself.
6. `--base` records where the series applies, and adds `prerequisite-patch-id:` for commits the receiver may not have.
7. `--subject-prefix`, `--rfc`, `--start-number`, `--numbered-files` and `-N` change labels and names, never content.
8. `--thread` adds `Message-ID`, `In-Reply-To` and `References`; `--stdout` writes the series as one mbox.
9. Tag the tip before rewriting it, so `-v2 --range-diff=main..v1` can show the reviewer what moved.
10. `--range-diff` compares the commits; `--interdiff` compares the results, and takes a single commit.

```quiz
id: series-range-direction
question: "`git format-patch main..series` writes three files. In which order are they numbered?"
options:
  - text: "Oldest commit first, so they can be applied in order"
    correct: true
  - "Newest commit first, as git log lists them"
  - "Alphabetically by subject"
  - "By the size of the diff, smallest first"
explain: "The numbering is application order. `git log` shows the newest first, which is the opposite."
```

```quiz
id: series-three-dashes
question: "You want to tell the maintainer something that should not end up in the commit message. Where in the patch file does it go?"
options:
  - text: "After the three dashes and before the diff"
    correct: true
  - "At the very top, above the From line"
  - "In the Subject header, in brackets"
  - "Anywhere; git am strips all of it"
explain: "Everything between the `---` line and the diff is commentary, which `git am` does not commit."
```

```quiz
id: series-base-prerequisite
question: "A cover letter carries a `base-commit:` line and two `prerequisite-patch-id:` lines. What are the prerequisites?"
options:
  - text: "The content hashes of two commits between the stated base and the series, which the receiver may be missing"
    correct: true
  - "The hashes of the first two patches in the series"
  - "The two commits the maintainer must revert first"
  - "Signatures proving who wrote the series"
explain: "They are `git patch-id` values, so the receiver can recognise the change even with a different commit hash."
```

```quiz
id: series-interdiff-empty
question: "A v2 cover letter says `Interdiff against v1:` with nothing after it, but the range-diff shows a changed commit. What happened?"
options:
  - text: "Only the commits changed — the message or the split — while the final tree is the same"
    correct: true
  - "The interdiff failed and should be regenerated"
  - "v1 and v2 have no commits in common"
  - "The series applies to a different base"
explain: "An interdiff compares end results. Rewording a commit changes the range-diff and leaves the result identical."
```

```task
id: series-send-the-first-round
title: Format the first round
goal: |
  Write the three commits of `series` as a patch series into `out/v1` in the lab folder, with a cover letter, recording the commit the series applies on top of so that the maintainer does not have to guess.
hints:
  - 'main..series is the range; -o chooses the directory and creates it.'
  - 'The cover letter is one flag, and the base is another.'
  - 'The base is the tip of main.'
setup: |
  SERIES_DIR=/home/learner/lab/email-and-patches/series-first
  @include shared/series-start.sh
checks:
  - name: Four files, numbered from the cover letter
    run: ls /home/learner/lab/email-and-patches/series-first/out/v1
    expect: |
      0000-cover-letter.patch
      0001-Add-the-stall-list.patch
      0002-Add-the-cheese-stall.patch
      0003-Open-the-yard-earlier.patch
  - name: The cover letter records where the series applies
    run: 'cd /home/learner/lab/email-and-patches/series-first/book && grep -c "^base-commit: $(git rev-parse main)$" ../out/v1/0000-cover-letter.patch'
    expect: |
      1
solution: |
  cd ~/lab/email-and-patches/series-first/book
  git format-patch -o ../out/v1 --cover-letter --base=main main..series
  ls ../out/v1
  tail -5 ../out/v1/0000-cover-letter.patch
```

```task
id: series-name-the-round
title: Write the cover letter from the branch
goal: |
  Give the branch `series` this description, as two paragraphs:

  `Lay out the market stalls`

  `The cheese stall needs a corner, and the opening time moves with it.`

  Then format the series into `out/named` in the lab folder so that the cover letter's subject is the first line of that description instead of the placeholder, and its body is the second.
hints:
  - 'The description lives in a configuration key named after the branch.'
  - 'git config set accepts a value with a newline in it.'
  - 'One value of --cover-from-description takes the subject from the first line.'
setup: |
  SERIES_DIR=/home/learner/lab/email-and-patches/series-named
  @include shared/series-start.sh
checks:
  - name: The cover letter is named after the branch description
    run: grep '^Subject:' /home/learner/lab/email-and-patches/series-named/out/named/0000-cover-letter.patch
    expect: |
      Subject: [PATCH 0/3] Lay out the market stalls
  - name: The rest of the description is the blurb
    run: grep -c '^The cheese stall needs a corner, and the opening time moves with it.$' /home/learner/lab/email-and-patches/series-named/out/named/0000-cover-letter.patch
    expect: |
      1
solution: |
  cd ~/lab/email-and-patches/series-named/book
  git config set branch.series.description "$(printf 'Lay out the market stalls\n\nThe cheese stall needs a corner, and the opening time moves with it.\n')"
  git config get branch.series.description
  git format-patch -o ../out/named --cover-letter --cover-from-description=auto main..series
  head -8 ../out/named/0000-cover-letter.patch
```

```task
id: series-declare-the-dependency
title: Declare a dependency the maintainer may not have
goal: |
  The maintainer has `Start the yard book` but not `Note the steam time`.

  Format the series into `out/pre` in the lab folder with a cover letter that says the series applies on top of `Start the yard book`, so that Git records the missing commit as a prerequisite as well.
hints:
  - '--base takes any commit, not only the branch tip.'
  - 'Start the yard book is one commit before the tip of main.'
  - 'Git works out the prerequisites itself once the base is older than the branch point.'
checks:
  - name: The stated base is the older commit
    run: 'cd /home/learner/lab/email-and-patches/series-pre/book && grep -c "^base-commit: $(git rev-parse main~1)$" ../out/pre/0000-cover-letter.patch'
    expect: |
      1
  - name: The missing commit is recorded by its patch id
    run: 'cd /home/learner/lab/email-and-patches/series-pre/book && grep -c "^prerequisite-patch-id: $(git diff main~1 main | git patch-id --stable | cut -d'' '' -f1)$" ../out/pre/0000-cover-letter.patch'
    expect: |
      1
setup: |
  SERIES_DIR=/home/learner/lab/email-and-patches/series-pre
  @include shared/series-start.sh
solution: |
  cd ~/lab/email-and-patches/series-pre/book
  git format-patch -o ../out/pre --cover-letter --base=main~1 main..series
  tail -6 ../out/pre/0000-cover-letter.patch
```

```task
id: series-reroll-with-a-range-diff
title: Send the second round
goal: |
  Mark the current tip of `series` as `v1` so that it survives being rewritten, then reword the newest commit to `Open the yard at half past four`.

  Format the rewritten branch into `out/v2` in the lab folder as version two, with a cover letter carrying a range-diff against the first round.
hints:
  - 'A tag keeps a commit reachable after the branch moves off it.'
  - 'git commit --amend -m rewords the newest commit without touching the files.'
  - '--range-diff takes the previous round; passing it as a range leaves no doubt which commits are being paired.'
setup: |
  SERIES_DIR=/home/learner/lab/email-and-patches/series-reroll
  @include shared/series-start.sh
checks:
  - name: Four version-two files
    run: ls /home/learner/lab/email-and-patches/series-reroll/out/v2
    expect: |
      v2-0000-cover-letter.patch
      v2-0001-Add-the-stall-list.patch
      v2-0002-Add-the-cheese-stall.patch
      v2-0003-Open-the-yard-at-half-past-four.patch
  - name: The cover letter carries the range-diff, and the third patch is rewritten
    run: "cd /home/learner/lab/email-and-patches/series-reroll/out/v2 && grep -c '^Range-diff against' v2-0000-cover-letter.patch && grep -c '^1:  .* = 1:  .* Add the stall list$' v2-0000-cover-letter.patch && grep '^Subject:' v2-0003-Open-the-yard-at-half-past-four.patch"
    expect: |
      1
      1
      Subject: [PATCH v2 3/3] Open the yard at half past four
solution: |
  cd ~/lab/email-and-patches/series-reroll/book
  git tag v1
  git commit -q --amend -m 'Open the yard at half past four'
  git format-patch -o ../out/v2 -v2 --cover-letter --base=main --range-diff=main..v1 main..series
  ls ../out/v2
  sed -n '/^Range-diff/,$ p' ../out/v2/v2-0000-cover-letter.patch
```
