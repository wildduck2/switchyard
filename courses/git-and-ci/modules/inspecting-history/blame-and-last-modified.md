---
id: blame-and-last-modified
title: Attribution without blame
summary: "A default blame credits whoever last reformatted the file. Fix it: ignore whitespace with -w, follow lines that moved with -M, find lines copied from another file with -C -C, skip a bulk reformat for good with --ignore-revs-file, read the machine-readable --porcelain fields, and answer which commit last touched each path with the experimental git last-modified."
minutes: 40
objectives:
  - Read every column of a blame line, including the caret that marks a boundary commit
  - Trim a blame with -L, -s, -e and --date, and blame an older revision instead of the working tree
  - Recover attribution across a whitespace-only change with -w
  - Follow lines that moved inside a file with -M, and explain why -M needs a numeric bound for short lines
  - Find lines copied from another file with -C and -C -C, and read the filename column that appears
  - Record a reformat in a blame ignore file, wire it up with blame.ignoreRevsFile, and compare git annotate and --porcelain
  - List the commit that last modified each path with git last-modified, including --recursive and --show-trees
sources:
  - title: "Pro Git, 7.10 Debugging with Git"
    url: https://git-scm.com/book/en/v2/Git-Tools-Debugging-with-Git
  - title: "git-blame"
    url: https://git-scm.com/docs/git-blame
  - title: "git-annotate"
    url: https://git-scm.com/docs/git-annotate
  - title: "git-last-modified"
    url: https://git-scm.com/docs/git-last-modified
  - title: "Pro Git, 7.2 Searching"
    url: https://git-scm.com/book/en/v2/Git-Tools-Searching
resources:
  - title: "git-blame: the porcelain format"
    url: https://git-scm.com/docs/git-blame#_the_porcelain_format
    kind: reference
    note: "Field by field, the output a script should read instead of parsing the human listing."
  - title: "git-blame: specifying ranges"
    url: https://git-scm.com/docs/git-blame#_specifying_ranges
    kind: reference
    note: "Every form of -L, including the regex and relative-offset spellings this lesson does not use."
  - title: "git-config: blame.ignoreRevsFile"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-blameignoreRevsFile
    kind: reference
    note: "The setting that makes an ignore file automatic, and the markers blame uses for lines it cannot reattribute."
---

## Six commits, each one a different kind of edit

`git blame` answers *which commit last changed this line*, and people read it as *who is responsible for this line*. Those are different questions, and the gap between them is filled by reformats, moves, renames and copies — edits that change every line without changing anything at all.

Build a file that has been through four of those, with fixed dates and three identities so that every listing below is reproducible, down to the hashes.

```console runnable
$ mkdir -p ~/lab/inspecting-history/attribution

$ cd ~/lab/inspecting-history/attribution

$ mkdir orders

$ cd orders

$ git init -b main -q

$ printf 'sourdough 12\nrye 8\nolive 3\nspelt 6\n' > recipes.txt

$ printf 'Weekly order sheet\nDeliveries start at six\nThe second oven needs service\nStaff meeting on Mondays\n' > notes.md

$ git add .

$ GIT_AUTHOR_DATE='2026-07-01T09:00:00+02:00' GIT_COMMITTER_DATE='2026-07-01T09:00:00+02:00' git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Record the order sheet and the notes'

$ printf 'sourdough   12\nrye          8\nolive        3\nspelt        6\n' > recipes.txt

$ GIT_AUTHOR_DATE='2026-07-05T11:30:00+02:00' GIT_COMMITTER_DATE='2026-07-05T11:30:00+02:00' git -c user.name='Night Baker' -c user.email=night@example.com commit -q -a -m 'Line up the quantities'

$ printf 'baguette    20\nfocaccia     4\n' >> recipes.txt

$ GIT_AUTHOR_DATE='2026-07-09T08:15:00+02:00' GIT_COMMITTER_DATE='2026-07-09T08:15:00+02:00' git -c user.name='Day Baker' -c user.email=day@example.com commit -q -a -m 'Add the baguette and the focaccia'

$ printf 'olive        3\nspelt        6\nbaguette    20\nfocaccia     4\nsourdough   12\nrye          8\n' > recipes.txt

$ GIT_AUTHOR_DATE='2026-07-14T16:45:00+02:00' GIT_COMMITTER_DATE='2026-07-14T16:45:00+02:00' git -c user.name='Night Baker' -c user.email=night@example.com commit -q -a -m 'Put the two staples at the bottom'

$ printf 'Deliveries start at six\nThe second oven needs service\nOpen at seven\n' > menu.md

$ git add menu.md

$ GIT_AUTHOR_DATE='2026-07-20T10:05:00+02:00' GIT_COMMITTER_DATE='2026-07-20T10:05:00+02:00' git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Start a menu from the notes'

$ printf 'olive,3\nspelt,6\nbaguette,20\nfocaccia,4\nsourdough,12\nrye,8\n' > recipes.txt

$ GIT_AUTHOR_DATE='2026-07-27T07:40:00+02:00' GIT_COMMITTER_DATE='2026-07-27T07:40:00+02:00' git -c user.name='Day Baker' -c user.email=day@example.com commit -q -a -m 'Convert the order sheet to CSV'

$ git log --oneline
1d5f6d1 Convert the order sheet to CSV
090c2ad Start a menu from the notes
ecd4b49 Put the two staples at the bottom
e8df400 Add the baguette and the focaccia
bf2b204 Line up the quantities
b2c3f23 Record the order sheet and the notes
```

Six commits. Hillside Bakery wrote the original four products and the notes. Night Baker aligned the columns, changing nothing but spaces, and later moved two products to the bottom. Day Baker added two products, and finally converted the whole file to CSV. Only two of those commits decided what a line *says*.

## What a blame line is made of

```console runnable
$ git blame recipes.txt
1d5f6d17 (Day Baker 2026-07-27 07:40:00 +0200 1) olive,3
1d5f6d17 (Day Baker 2026-07-27 07:40:00 +0200 2) spelt,6
1d5f6d17 (Day Baker 2026-07-27 07:40:00 +0200 3) baguette,20
1d5f6d17 (Day Baker 2026-07-27 07:40:00 +0200 4) focaccia,4
1d5f6d17 (Day Baker 2026-07-27 07:40:00 +0200 5) sourdough,12
1d5f6d17 (Day Baker 2026-07-27 07:40:00 +0200 6) rye,8

$ git blame -s recipes.txt
1d5f6d17 1) olive,3
1d5f6d17 2) spelt,6
1d5f6d17 3) baguette,20
1d5f6d17 4) focaccia,4
1d5f6d17 5) sourdough,12
1d5f6d17 6) rye,8

$ git blame -e -L 1,2 recipes.txt
1d5f6d17 (<day@example.com> 2026-07-27 07:40:00 +0200 1) olive,3
1d5f6d17 (<day@example.com> 2026-07-27 07:40:00 +0200 2) spelt,6

$ git blame --date=short -L 1,2 recipes.txt
1d5f6d17 (Day Baker 2026-07-27 1) olive,3
1d5f6d17 (Day Baker 2026-07-27 2) spelt,6

$ git blame -L 5,6 recipes.txt
1d5f6d17 (Day Baker 2026-07-27 07:40:00 +0200 5) sourdough,12
1d5f6d17 (Day Baker 2026-07-27 07:40:00 +0200 6) rye,8
```

A line of default output is four fields and the content: the abbreviated commit, the author, the author date, the line number in parentheses, then the line itself. The commit is eight characters here rather than seven, because `git blame` abbreviates independently of `git log`.

And the answer is useless. Day Baker converted the file to CSV and now owns every line, including four products they did not choose and two they did not move. This is the default that gives the command its bad name, and the rest of the lesson is the options that fix it.

The trimming options are worth knowing first, because a blame of a real file is long. `-s` drops the author and date, leaving commit and line number — the form to use when you are going to look the commits up anyway. `-e` prints email addresses instead of names, which disambiguates two people with the same name. `--date` takes the same formats as `git log`, so `--date=short` cuts the time and the offset. `-L` takes the same line ranges as `git log -L`, including `-L :funcname:` when a diff driver is configured.

## Whitespace, and the caret that marks a boundary

```console runnable
$ git blame notes.md
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 1) Weekly order sheet
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 2) Deliveries start at six
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 3) The second oven needs service
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 4) Staff meeting on Mondays

$ git blame HEAD~4 -- recipes.txt
bf2b2047 (Night Baker 2026-07-05 11:30:00 +0200 1) sourdough   12
bf2b2047 (Night Baker 2026-07-05 11:30:00 +0200 2) rye          8
bf2b2047 (Night Baker 2026-07-05 11:30:00 +0200 3) olive        3
bf2b2047 (Night Baker 2026-07-05 11:30:00 +0200 4) spelt        6

$ git blame -w HEAD~4 -- recipes.txt
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 1) sourdough   12
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 2) rye          8
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 3) olive        3
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 4) spelt        6
```

`notes.md` was written once and never touched, so its blame is honest — and it introduces the caret. `^b2c3f23` means a **boundary commit**: the traversal stopped there. Here it stopped because that commit is the root and has no parent to look at. Give blame a revision range and the caret marks the commits at the far end of it instead. A caret is not a warning; it means *this is as far back as the walk was asked to go*.

The second listing blames the file as it stood four commits ago, which is a thing you can do: a revision before the path, or after it with `--`, blames that snapshot instead of the working tree. At that point the file was four lines of aligned text, and Night Baker owned all four — for having inserted spaces.

`-w` tells blame to ignore whitespace when deciding whether a line changed, and the attribution snaps back to Hillside Bakery, who chose those products. The flag is the single highest-value option in the command, because reformats are the most common kind of line churn in any codebase. It also covers reindentation after a brace change, and a file converted from tabs to spaces.

## Lines that moved inside the file

```console runnable
$ git blame HEAD~2 -- recipes.txt
bf2b2047 (Night Baker 2026-07-05 11:30:00 +0200 1) olive        3
bf2b2047 (Night Baker 2026-07-05 11:30:00 +0200 2) spelt        6
e8df4003 (Day Baker   2026-07-09 08:15:00 +0200 3) baguette    20
e8df4003 (Day Baker   2026-07-09 08:15:00 +0200 4) focaccia     4
ecd4b49a (Night Baker 2026-07-14 16:45:00 +0200 5) sourdough   12
ecd4b49a (Night Baker 2026-07-14 16:45:00 +0200 6) rye          8

$ git blame -w -M HEAD~2 -- recipes.txt
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 1) olive        3
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 2) spelt        6
e8df4003 (Day Baker       2026-07-09 08:15:00 +0200 3) baguette    20
e8df4003 (Day Baker       2026-07-09 08:15:00 +0200 4) focaccia     4
ecd4b49a (Night Baker     2026-07-14 16:45:00 +0200 5) sourdough   12
ecd4b49a (Night Baker     2026-07-14 16:45:00 +0200 6) rye          8

$ git blame -w -M5 HEAD~2 -- recipes.txt
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 1) olive        3
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 2) spelt        6
e8df4003 (Day Baker       2026-07-09 08:15:00 +0200 3) baguette    20
e8df4003 (Day Baker       2026-07-09 08:15:00 +0200 4) focaccia     4
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 5) sourdough   12
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 6) rye          8
```

`HEAD~2` is the commit that moved `sourdough` and `rye` to the bottom. In the first listing, Night Baker owns those two lines for having moved them, and the first four lines are attributed to the two commits that actually wrote them, because blame's diff matched that block in place.

Adding `-w` fixes lines 1 and 2, as before. Lines 5 and 6 do not move, and that is the lesson in the second listing: **`-M` has a numeric bound, and its default is 20 alphanumeric characters.** `sourdough   12` carries eleven; even the pair falls short, so Git declines to call it a detected move. The option is designed to avoid claiming that every reappearing `return true` is the same line of code.

`-M5` lowers the bound to five, the detection fires, and the two staples go back to Hillside Bakery. For short, data-like lines a low bound is right; for code, the default is the safer setting, because a low bound invents relationships between unrelated lines.

Also note the author column widened to fit `Hillside Bakery`. Blame pads to the widest value in the listing, so its output is aligned but not fixed-width — one of several reasons scripts should read `--porcelain`, two sections down.

## Lines that came from another file

```console runnable
$ git blame menu.md
090c2ada (Hillside Bakery 2026-07-20 10:05:00 +0200 1) Deliveries start at six
090c2ada (Hillside Bakery 2026-07-20 10:05:00 +0200 2) The second oven needs service
090c2ada (Hillside Bakery 2026-07-20 10:05:00 +0200 3) Open at seven

$ git blame -C menu.md
090c2ada (Hillside Bakery 2026-07-20 10:05:00 +0200 1) Deliveries start at six
090c2ada (Hillside Bakery 2026-07-20 10:05:00 +0200 2) The second oven needs service
090c2ada (Hillside Bakery 2026-07-20 10:05:00 +0200 3) Open at seven

$ git blame -C -C menu.md
^b2c3f23 notes.md (Hillside Bakery 2026-07-01 09:00:00 +0200 1) Deliveries start at six
^b2c3f23 notes.md (Hillside Bakery 2026-07-01 09:00:00 +0200 2) The second oven needs service
090c2ada menu.md  (Hillside Bakery 2026-07-20 10:05:00 +0200 3) Open at seven
```

`menu.md` was created by copying two lines out of `notes.md` and adding one. A default blame says the creating commit wrote all three, which is true about the file and false about the lines.

`-C` repeats at three strengths, and the first one is weaker than it looks:

- `-C` looks for copies inside the files that the commit **also modified**. That commit only added `menu.md`, so there is nothing to find, and the listing is unchanged.
- `-C -C` additionally looks in **every file of the commit that created the file**. Now the two copied lines are found in `notes.md` and attributed to the commit that wrote them there.
- `-C -C -C` looks in every file of every commit it walks, which is slow on a large history and finds copies the first two miss.

Note the new column: with copy detection on, blame prints the **file the line came from** between the commit and the author. Line 3 says `menu.md` because it was written there; lines 1 and 2 say `notes.md`. That column is how you tell a copy from an original without reading the diff.

`-M` and `-C` are also the only way to see through a rename plus a rewrite, and `git log --follow` from the previous lesson is their counterpart for whole files.

## git annotate, and the format for scripts

```console runnable
$ git annotate -L 1,2 recipes.txt
1d5f6d17	( Day Baker	2026-07-27 07:40:00 +0200	1)olive,3
1d5f6d17	( Day Baker	2026-07-27 07:40:00 +0200	2)spelt,6

$ git blame --porcelain -L 1,1 recipes.txt
1d5f6d17b6080b9610cf1519306b26dbcc439e82 1 1 1
author Day Baker
author-mail <day@example.com>
author-time 1785130800
author-tz +0200
committer Day Baker
committer-mail <day@example.com>
committer-time 1785130800
committer-tz +0200
summary Convert the order sheet to CSV
previous 090c2adaf458cda33d8c668d4714ee9bb072fcf2 recipes.txt
filename recipes.txt
	olive,3
```

`git annotate` is the same engine with a different layout: tab-separated fields instead of aligned columns. It exists because other version control systems called this command `annotate`, and people arriving from them typed that word. It takes the same options as `git blame`, so everything in this lesson applies to it — pick whichever output you prefer reading, and know that colleagues may use either name.

`--porcelain` is the output for programs. The header line is the full commit hash, the line number in the original file, the line number in the final file, and the number of lines in this group. Then one field per line: author, author-mail, author-time as a Unix timestamp, author-tz as an offset, the same four for the committer, the commit's subject as `summary`, the `previous` commit and filename for this line, the `filename` it currently lives in, and finally the line's content, indented by a single tab.

Two things make this the right choice for a script. The fields are named, so adding an option cannot shift a column you were counting on. And the timestamps are numeric, with the offset separate, so no date parsing is needed. `--line-porcelain` repeats the full block for every line instead of only for the first line of each group, which costs output and saves bookkeeping.

## Ignoring a reformat, for everybody

The CSV conversion is a real change — the text is genuinely different — so `-w` cannot help. For a one-off reformat like that, Git lets you name the commit and have blame skip it.

```console runnable
$ git log --format='%h %s' -1
1d5f6d1 Convert the order sheet to CSV

$ git blame --ignore-rev HEAD -- recipes.txt
bf2b2047 (Night Baker 2026-07-05 11:30:00 +0200 1) olive,3
bf2b2047 (Night Baker 2026-07-05 11:30:00 +0200 2) spelt,6
e8df4003 (Day Baker   2026-07-09 08:15:00 +0200 3) baguette,20
e8df4003 (Day Baker   2026-07-09 08:15:00 +0200 4) focaccia,4
ecd4b49a (Night Baker 2026-07-14 16:45:00 +0200 5) sourdough,12
ecd4b49a (Night Baker 2026-07-14 16:45:00 +0200 6) rye,8

$ git rev-parse HEAD > .git-blame-ignore-revs

$ git blame --ignore-revs-file .git-blame-ignore-revs -- recipes.txt
bf2b2047 (Night Baker 2026-07-05 11:30:00 +0200 1) olive,3
bf2b2047 (Night Baker 2026-07-05 11:30:00 +0200 2) spelt,6
e8df4003 (Day Baker   2026-07-09 08:15:00 +0200 3) baguette,20
e8df4003 (Day Baker   2026-07-09 08:15:00 +0200 4) focaccia,4
ecd4b49a (Night Baker 2026-07-14 16:45:00 +0200 5) sourdough,12
ecd4b49a (Night Baker 2026-07-14 16:45:00 +0200 6) rye,8

$ git config set blame.ignoreRevsFile .git-blame-ignore-revs

$ git blame -w -M recipes.txt
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 1) olive,3
^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 2) spelt,6
e8df4003 (Day Baker       2026-07-09 08:15:00 +0200 3) baguette,20
e8df4003 (Day Baker       2026-07-09 08:15:00 +0200 4) focaccia,4
ecd4b49a (Night Baker     2026-07-14 16:45:00 +0200 5) sourdough,12
ecd4b49a (Night Baker     2026-07-14 16:45:00 +0200 6) rye,8

$ git config unset --local blame.ignoreRevsFile
```

`--ignore-rev` takes one revision and hands each of its lines back to the commit that last changed that line before it. The text is still CSV — nothing is undone — but the attribution is the pre-reformat one: Night Baker's alignment for the first two lines, the additions and the move for the rest.

`--ignore-revs-file` reads a list instead, one full hash per line, with `#` comments allowed. The conventional name is `.git-blame-ignore-revs` at the top of the repository, and the point of the convention is that the file is **committed**: everyone who clones gets the same corrected attribution, and the next bulk reformat is one more line in it.

`blame.ignoreRevsFile` makes it automatic, so a plain `git blame` uses the list. Set it per repository as above, and the last listing shows the combination worth putting in your own configuration: `-w -M` for the mechanical edits, the ignore file for the deliberate ones.

Two cautions. The hashes in an ignore file are absolute, so a rewritten history — a rebase of those commits — makes the entries stale and silently useless; add entries only for commits that are already public. And when blame cannot attribute a line it ignored, it marks it rather than guessing: `?` in the human listing, and a line that still points at the ignored commit. Nothing in this repository triggers that, which is the ordinary case for a pure reformat.

## Which commit last touched each path

`git blame` works a line at a time and a file at a time. The question *what is stale in this repository* is about whole paths, and answering it with blame means one invocation per file. Git 2.52 added an experimental command for it.

```console runnable
$ git last-modified
1d5f6d17b6080b9610cf1519306b26dbcc439e82	recipes.txt
090c2adaf458cda33d8c668d4714ee9bb072fcf2	menu.md
b2c3f23dacbbba03bd623069049e1776b87a659c	notes.md

$ git last-modified --recursive
1d5f6d17b6080b9610cf1519306b26dbcc439e82	recipes.txt
090c2adaf458cda33d8c668d4714ee9bb072fcf2	menu.md
b2c3f23dacbbba03bd623069049e1776b87a659c	notes.md

$ git last-modified -- recipes.txt
1d5f6d17b6080b9610cf1519306b26dbcc439e82	recipes.txt

$ mkdir -p docs

$ printf 'the long version\n' > docs/history.md

$ git add docs/history.md

$ GIT_AUTHOR_DATE='2026-08-03T12:00:00+02:00' GIT_COMMITTER_DATE='2026-08-03T12:00:00+02:00' git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Start the long version'

$ git last-modified
e52bdf1cd153087ab95c3d685656e4944a38a0fa	docs
1d5f6d17b6080b9610cf1519306b26dbcc439e82	recipes.txt
090c2adaf458cda33d8c668d4714ee9bb072fcf2	menu.md
b2c3f23dacbbba03bd623069049e1776b87a659c	notes.md

$ git last-modified --recursive
e52bdf1cd153087ab95c3d685656e4944a38a0fa	docs/history.md
1d5f6d17b6080b9610cf1519306b26dbcc439e82	recipes.txt
090c2adaf458cda33d8c668d4714ee9bb072fcf2	menu.md
b2c3f23dacbbba03bd623069049e1776b87a659c	notes.md

$ git last-modified --recursive --show-trees
e52bdf1cd153087ab95c3d685656e4944a38a0fa	docs/history.md
e52bdf1cd153087ab95c3d685656e4944a38a0fa	docs
1d5f6d17b6080b9610cf1519306b26dbcc439e82	recipes.txt
090c2adaf458cda33d8c668d4714ee9bb072fcf2	menu.md
b2c3f23dacbbba03bd623069049e1776b87a659c	notes.md
```

One line per path: a full commit hash, a tab, the path. It walks history once and reports, for every entry in the tree, the newest commit that changed it — which is why it is a single command rather than a loop, and why it is fast on a large repository.

Before the `docs` directory exists, the three listings differ only in the pathspec. Afterwards the shape is visible: by default `git last-modified` reports **top-level entries**, so `docs` appears as one row, standing for whatever inside it changed most recently. `--recursive` descends into trees and reports files instead, and `--show-trees` adds the directory rows back alongside them.

The output is deliberately plain, tab-separated and hash-first, for piping into something else: `cut -f2` for the paths, or a loop that resolves each hash with `git show --no-patch --format=%s`. There is no `--format` option — this command is a building block, not a report generator.

It is marked experimental, which means the interface may change and it may not be present on an older Git. Check with `git last-modified -h` before putting it in a script somebody else will run, and fall back to `git log -1 --format=%H -- <path>` per file when it is missing.

```quiz
id: blame-w-recovers
question: A blame credits the author of a commit that only aligned columns. Which option fixes the attribution?
options:
  - "-M, because aligning columns moves the content of every line"
  - text: "-w, because it ignores whitespace when deciding whether a line changed"
    correct: true
  - "--ignore-rev, because the commit has to be named explicitly"
  - "-C -C, because the aligned lines are copies of the originals"
explain: "A whitespace-only change is exactly what -w is for, and it needs no list to maintain. Keep --ignore-rev and an ignore file for reformats that genuinely change the text, like a conversion to CSV."
```

```quiz
id: blame-m-threshold
question: git blame -w -M leaves two moved lines credited to the commit that moved them. Why?
options:
  - "Because -M only detects moves between files, not inside one"
  - text: "Because -M requires at least 20 alphanumeric characters by default, and the lines are shorter"
    correct: true
  - "Because -w and -M cannot be combined in one invocation"
  - "Because a move is only detected when the two lines are adjacent"
explain: "-M takes an optional number, the lower bound on the alphanumeric characters it will call a move. The default is 20, which protects code from spurious matches. -M5 lowers it, and in the lesson the attribution then goes back to the original author."
```

```quiz
id: blame-ignore-file-committed
question: What is the point of keeping the ignored revisions in a committed .git-blame-ignore-revs instead of typing --ignore-rev?
options:
  - "It makes the reformat commit unreachable, so blame cannot see it at all"
  - text: "Everyone who clones gets the same corrected attribution, and the next reformat is one more line in the file"
    correct: true
  - "A committed file lets Git rewrite the reformat commit out of history automatically"
  - "It is the only way to ignore more than one commit"
explain: "--ignore-rev and --ignore-revs-file produce the same blame; the file is about sharing the decision. Point blame.ignoreRevsFile at it once and a plain git blame is correct for the whole team. The hashes are absolute, so only add commits that are already public."
```

```mistakes
- mistake: "Reading a default blame as a statement about who wrote a line."
  fix: "It says which commit last changed the line. Add -w for whitespace, -M for moves, -C -C for copies, and an ignore file for bulk reformats before drawing a conclusion about a person."
- mistake: "Assuming -M failed because the moved lines are credited to the moving commit."
  fix: "-M defaults to a 20 alphanumeric character bound. Short or data-like lines need -M5 or similar; code is usually better served by the default."
- mistake: "Expecting a single -C to find lines copied from a file the commit did not touch."
  fix: "-C searches only the files that commit modified. -C -C adds every file of the creating commit, and -C -C -C searches every commit walked — slower, and the one that finds copies across a refactor."
- mistake: "Parsing the human blame output in a script by counting columns."
  fix: "Use --porcelain or --line-porcelain. The human format pads the author column to the widest value in the listing and changes shape with -s, -e, -C and --date."
- mistake: "Adding a commit to .git-blame-ignore-revs and then rebasing it."
  fix: "Ignore entries are full hashes, so rewriting the commit leaves a stale line that does nothing. Add entries only for commits that are already published."
- mistake: "Running git blame once per file to find out what is stale."
  fix: "git last-modified reports every path in one walk. Use --recursive for files rather than top-level entries, and keep the git log -1 per path fallback for a Git that does not have it."
- mistake: "Treating git annotate as a different tool with different options."
  fix: "It is git blame with a tab-separated layout; -w, -M, -C and -L all work. Choose one and stay with it."
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own copy of the attribution history, with the same fixed dates, so every hash in an expected listing is the one you will see.

```task
id: blame-before-the-reformat
title: Attribute the lines as they stood before the reformat
goal: |
  The button below creates `~/lab/inspecting-history/blame-moves`. Its history is the lesson's: four products written once, an alignment commit, two additions, a move of two products to the bottom, a menu copied out of the notes, a conversion to CSV, and a documentation commit on top.

  Blame `recipes.txt` **as it stood at the commit that moved the two staples to the bottom** — not as it stands now — ignoring whitespace changes and detecting moves of five or more alphanumeric characters. Save that listing as `aligned.txt`.

  Name the commit with a selector rather than a pasted hash.
setup: |
  BLAME_DIR=/home/learner/lab/inspecting-history/blame-moves
  @include shared/blame-start.sh
hints:
  - 'A revision before the path, or after it with `--`, blames that snapshot instead of the working tree.'
  - 'The message search form from the revisions lesson is `:/some words`, and it needs quoting.'
  - 'Two options: one ignores whitespace, the other takes a number for the move threshold.'
checks:
  - name: aligned.txt holds the corrected attribution of the aligned file
    run: cd /home/learner/lab/inspecting-history/blame-moves && cat aligned.txt
    expect: |
      ^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 1) olive        3
      ^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 2) spelt        6
      e8df4003 (Day Baker       2026-07-09 08:15:00 +0200 3) baguette    20
      e8df4003 (Day Baker       2026-07-09 08:15:00 +0200 4) focaccia     4
      ^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 5) sourdough   12
      ^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 6) rye          8
  - name: The file is untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/blame-moves && git status --short && git rev-list --count HEAD
    expect: |
      ?? aligned.txt
      7
solution: |
  cd /home/learner/lab/inspecting-history/blame-moves
  git log --oneline
  git blame -w -M5 ':/Put the two staples' -- recipes.txt > aligned.txt
  cat aligned.txt
```

```task
id: blame-find-the-copy
title: Find where the copied lines were written
goal: |
  In `~/lab/inspecting-history/blame-copies`, `menu.md` was created by copying two lines out of `notes.md` and adding one of its own. A plain blame credits all three to the commit that created the file.

  Write two files:

  - `copied.txt` — a blame of `menu.md` that finds the copied lines in the file they came from, including the filename column
  - `origin.txt` — one line, the subject of the commit that created `notes.md`

  Do not commit the files.
setup: |
  BLAME_DIR=/home/learner/lab/inspecting-history/blame-copies
  @include shared/blame-start.sh
hints:
  - 'A single -C searches only the files the commit modified, which is not enough here.'
  - 'The second -C adds every file of the commit that created the file being blamed.'
  - '`--diff-filter=A` keeps the change that added a path, and `-1` keeps the newest.'
checks:
  - name: copied.txt attributes the two lines to the notes
    run: cd /home/learner/lab/inspecting-history/blame-copies && cat copied.txt
    expect: |
      ^b2c3f23 notes.md (Hillside Bakery 2026-07-01 09:00:00 +0200 1) Deliveries start at six
      ^b2c3f23 notes.md (Hillside Bakery 2026-07-01 09:00:00 +0200 2) The second oven needs service
      090c2ada menu.md  (Hillside Bakery 2026-07-20 10:05:00 +0200 3) Open at seven
  - name: origin.txt names the commit that created the notes
    run: cd /home/learner/lab/inspecting-history/blame-copies && cat origin.txt
    expect: |
      Record the order sheet and the notes
  - name: Both files are untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/blame-copies && git status --short && git rev-list --count HEAD
    expect: |
      ?? copied.txt
      ?? origin.txt
      7
solution: |
  cd /home/learner/lab/inspecting-history/blame-copies
  git blame -C -C menu.md > copied.txt
  git log --format=%s --diff-filter=A -1 -- notes.md > origin.txt
  cat copied.txt
  cat origin.txt
```

```task
id: blame-ignore-the-reformat
title: Retire the reformat from every blame
goal: |
  The repository at `~/lab/inspecting-history/blame-ignore` still credits the CSV conversion with every line of `recipes.txt`. Fix it for good rather than per command:

  1. Write the conversion commit's **full** hash into `.git-blame-ignore-revs`, found with a selector rather than copied by hand.
  2. Point this repository's `blame.ignoreRevsFile` at that file.
  3. Save the output of a plain `git blame -w -M5 recipes.txt` as `blame.txt`.

  Leave the ignore file untracked; committing it is the right move in a real project, but here the check expects to see it in the status.
setup: |
  BLAME_DIR=/home/learner/lab/inspecting-history/blame-ignore
  @include shared/blame-start.sh
hints:
  - '`git rev-parse` prints a full hash, and it takes the same `:/words` selector.'
  - '`git config set blame.ignoreRevsFile <path>` writes to this repository only.'
  - 'Once the setting is in place, no --ignore option is needed on the command line.'
checks:
  - name: The ignore file holds the conversion commit
    run: cd /home/learner/lab/inspecting-history/blame-ignore && test "$(cat .git-blame-ignore-revs)" = "$(git rev-parse HEAD~1)" && echo ignore-file-matches
    expect: |
      ignore-file-matches
  - name: The repository is configured to use it
    run: cd /home/learner/lab/inspecting-history/blame-ignore && git config get --local blame.ignoreRevsFile
    expect: |
      .git-blame-ignore-revs
  - name: blame.txt shows the pre-reformat attribution
    run: cd /home/learner/lab/inspecting-history/blame-ignore && cat blame.txt
    expect: |
      ^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 1) olive,3
      ^b2c3f23 (Hillside Bakery 2026-07-01 09:00:00 +0200 2) spelt,6
      e8df4003 (Day Baker       2026-07-09 08:15:00 +0200 3) baguette,20
      e8df4003 (Day Baker       2026-07-09 08:15:00 +0200 4) focaccia,4
      ecd4b49a (Night Baker     2026-07-14 16:45:00 +0200 5) sourdough,12
      ecd4b49a (Night Baker     2026-07-14 16:45:00 +0200 6) rye,8
  - name: Both files are untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/blame-ignore && git status --short && git rev-list --count HEAD
    expect: |
      ?? .git-blame-ignore-revs
      ?? blame.txt
      7
solution: |
  cd /home/learner/lab/inspecting-history/blame-ignore
  git rev-parse ':/Convert the order sheet' > .git-blame-ignore-revs
  git config set blame.ignoreRevsFile .git-blame-ignore-revs
  git blame -w -M5 recipes.txt > blame.txt
  cat blame.txt
```

```task
id: blame-stale-paths
title: Ask which commit last touched each path
goal: |
  The repository at `~/lab/inspecting-history/blame-stale` has four files, one of them in a subdirectory. Answer the whole-repository question in two commands rather than one blame per file.

  Write two files:

  - `paths.txt` — every path in the repository, files not directories, in the order the experimental command reports them, with the hashes stripped off
  - `recipes.txt.subject` — one line, the subject of the commit that last modified `recipes.txt`

  Do not commit the files.
setup: |
  BLAME_DIR=/home/learner/lab/inspecting-history/blame-stale
  @include shared/blame-start.sh
hints:
  - 'The command is `git last-modified`, and one option makes it report files instead of top-level entries.'
  - 'Its output is hash, tab, path — so `cut -f2` keeps the paths.'
  - 'Feed the hash of one path into `git show --no-patch --format=%s`.'
checks:
  - name: paths.txt lists the four files
    run: cd /home/learner/lab/inspecting-history/blame-stale && cat paths.txt
    expect: |
      docs/history.md
      recipes.txt
      menu.md
      notes.md
  - name: The subject file names the conversion
    run: cd /home/learner/lab/inspecting-history/blame-stale && cat recipes.txt.subject
    expect: |
      Convert the order sheet to CSV
  - name: Both files are untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/blame-stale && git status --short && git rev-list --count HEAD
    expect: |
      ?? paths.txt
      ?? recipes.txt.subject
      7
solution: |
  cd /home/learner/lab/inspecting-history/blame-stale
  git last-modified --recursive
  git last-modified --recursive | cut -f2 > paths.txt
  git show --no-patch --format=%s "$(git last-modified -- recipes.txt | cut -f1)" > recipes.txt.subject
  cat paths.txt
  cat recipes.txt.subject
```
