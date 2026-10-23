---
id: log-formatting-and-traversal
title: Log formatting and traversal
summary: "Turn git log into a report generator. Choose the fields with --format, choose a parsable date with --date=iso-strict, learn why format: and tformat: count lines differently, separate author from committer, filter by --author, --committer, --since, --until and --grep, and control which commits are considered at all with --first-parent, --no-merges, --ancestry-path, --topo-order and --date-order."
minutes: 40
objectives:
  - Build a history whose dates and identities are fixed, so every listing in this lesson is reproducible
  - Select fields with --format placeholders, and pick a date format that another program can parse
  - "Distinguish format: from tformat:, and explain the line count that follows from the choice"
  - Separate author from committer, in both name and date, and say which one the date filters use
  - Filter a listing by --author, --committer, --since, --until and --grep, and combine them
  - Control traversal with --first-parent, --no-merges, --merges, --ancestry-path, --skip, --topo-order and --date-order
sources:
  - title: "Pro Git, 2.3 Viewing the Commit History"
    url: https://git-scm.com/book/en/v2/Git-Basics-Viewing-the-Commit-History
  - title: "git-log"
    url: https://git-scm.com/docs/git-log
  - title: "git-log: commit formatting"
    url: https://git-scm.com/docs/git-log#_pretty_formats
  - title: "git-rev-list"
    url: https://git-scm.com/docs/git-rev-list
  - title: "gitrevisions"
    url: https://git-scm.com/docs/gitrevisions
resources:
  - title: "git-log: commit limiting"
    url: https://git-scm.com/docs/git-log#_commit_limiting
    kind: reference
    note: "Every filter that decides which commits are listed, including the date and identity options this lesson uses."
  - title: "git-log: history simplification"
    url: https://git-scm.com/docs/git-log#history-simplification
    kind: reference
    note: "Why a pathspec, --first-parent or --ancestry-path can drop commits that are genuinely in the range; dense reading, worth it once."
  - title: "git-shortlog"
    url: https://git-scm.com/docs/git-shortlog
    kind: reference
    note: "The per-author summary at the end of this lesson, and the one command here that reads standard input when you forget a revision."
---

## A history with dates you can rely on

`git log` prints a default listing nobody asked for: full hashes, a date format no program can parse, and no way to tell at a glance who authored what. Every option in this lesson is about replacing that default with a listing you chose.

To make the listings reproducible, build a history with its dates and identities fixed. `GIT_AUTHOR_DATE` and `GIT_COMMITTER_DATE` set the two timestamps a commit carries; `git -c user.name=... -c user.email=...` sets the identity for one command without touching your configuration. Three people appear: a bakery owner, a night baker, and a contractor whose patch somebody else committed.

```console runnable
$ mkdir -p ~/lab/inspecting-history/reports

$ cd ~/lab/inspecting-history/reports

$ mkdir orders

$ cd orders

$ git init -b main -q

$ printf 'sourdough 12\nrye 8\n' > recipes.txt

$ git add recipes.txt

$ GIT_AUTHOR_DATE='2026-03-02T09:15:00+02:00' GIT_COMMITTER_DATE='2026-03-02T09:15:00+02:00' git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Record the first order sheet'

$ printf 'olive 3\n' >> recipes.txt

$ GIT_AUTHOR_DATE='2026-03-09T11:40:00+02:00' GIT_COMMITTER_DATE='2026-03-09T11:40:00+02:00' git -c user.name='Night Baker' -c user.email=night@example.com commit -q -a -m 'Add the olive loaf'

$ git switch -q -c specials

$ printf 'cinnamon 6\n' > specials.txt

$ git add specials.txt

$ GIT_AUTHOR_DATE='2026-04-06T08:05:00+02:00' GIT_COMMITTER_DATE='2026-04-06T08:05:00+02:00' git -c user.name='Night Baker' -c user.email=night@example.com commit -q -m 'Add the weekend specials'

$ printf 'cinnamon,2.10\n' > specials-prices.csv

$ git add specials-prices.csv

$ GIT_AUTHOR_DATE='2026-04-13T17:20:00+02:00' GIT_COMMITTER_DATE='2026-04-13T17:20:00+02:00' git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Price the weekend specials'

$ git switch -q main

$ printf 'sourdough,3.20\nrye,2.80\n' > prices.csv

$ git add prices.csv

$ GIT_AUTHOR_DATE='2026-04-20T10:00:00+02:00' GIT_COMMITTER_DATE='2026-04-20T10:00:00+02:00' git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Publish the first price list'

$ printf 'Deliveries start at six\n' > delivery.txt

$ git add delivery.txt

$ GIT_AUTHOR_DATE='2026-05-01T18:30:00+09:00' GIT_COMMITTER_DATE='2026-05-04T14:30:00+02:00' git -c user.name='Day Baker' -c user.email=day@example.com -c committer.name='Hillside Bakery' -c committer.email=bakery@example.com commit -q -m 'Note the delivery time'

$ GIT_AUTHOR_DATE='2026-05-11T09:00:00+02:00' GIT_COMMITTER_DATE='2026-05-11T09:00:00+02:00' git -c user.name='Hillside Bakery' -c user.email=bakery@example.com merge -q --no-ff -m 'Merge the weekend specials' specials

$ sed -i 's/^sourdough 12$/sourdough 14/' recipes.txt

$ GIT_AUTHOR_DATE='2026-06-01T07:45:00+02:00' GIT_COMMITTER_DATE='2026-06-01T07:45:00+02:00' git -c user.name='Night Baker' -c user.email=night@example.com commit -q -a -m 'Raise the sourdough order'

$ git log --graph --oneline
* 24c7059 Raise the sourdough order
*   617fb7c Merge the weekend specials
|\  
| * 4e6d737 Price the weekend specials
| * 184e9cb Add the weekend specials
* | fc13c17 Note the delivery time
* | 63ebf35 Publish the first price list
|/  
* 43fa673 Add the olive loaf
* 7b85520 Record the first order sheet
```

Eight commits: six on `main`, two on `specials`, joined by a merge. Unlike every other lesson in this course, **your hashes will be the same as the ones above**. A commit's name is a hash of its content, its parents, its message and its two timestamps, and this build fixed all of them — so `24c7059` on your machine is the same object as `24c7059` here. That is the whole point of a reproducible fixture, and it is also a quiet demonstration that nothing in a commit name is random.

## Choosing the fields

`--format` (spelled `--pretty` in older material, and the two are synonyms) replaces the default entry with a template. A percent placeholder stands for one field.

```console runnable
$ git log --format='%h %an %ad %s'
24c7059 Night Baker Mon Jun 1 07:45:00 2026 +0200 Raise the sourdough order
617fb7c Hillside Bakery Mon May 11 09:00:00 2026 +0200 Merge the weekend specials
fc13c17 Day Baker Fri May 1 18:30:00 2026 +0900 Note the delivery time
63ebf35 Hillside Bakery Mon Apr 20 10:00:00 2026 +0200 Publish the first price list
4e6d737 Hillside Bakery Mon Apr 13 17:20:00 2026 +0200 Price the weekend specials
184e9cb Night Baker Mon Apr 6 08:05:00 2026 +0200 Add the weekend specials
43fa673 Night Baker Mon Mar 9 11:40:00 2026 +0200 Add the olive loaf
7b85520 Hillside Bakery Mon Mar 2 09:15:00 2026 +0200 Record the first order sheet

$ git log --format='%h %ad %s' --date=iso-strict
24c7059 2026-06-01T07:45:00+02:00 Raise the sourdough order
617fb7c 2026-05-11T09:00:00+02:00 Merge the weekend specials
fc13c17 2026-05-01T18:30:00+09:00 Note the delivery time
63ebf35 2026-04-20T10:00:00+02:00 Publish the first price list
4e6d737 2026-04-13T17:20:00+02:00 Price the weekend specials
184e9cb 2026-04-06T08:05:00+02:00 Add the weekend specials
43fa673 2026-03-09T11:40:00+02:00 Add the olive loaf
7b85520 2026-03-02T09:15:00+02:00 Record the first order sheet
```

Four placeholders carry most reports: `%h` the short hash, `%an` the author name, `%ad` the author date, `%s` the subject — the message's first line. Uppercase variants give the long forms: `%H` is the full hash. The full list is in the [pretty formats](https://git-scm.com/docs/git-log#_pretty_formats) section, and the ones worth knowing by heart are `%h`, `%H`, `%an`, `%ae`, `%ad`, `%cn`, `%ce`, `%cd`, `%s`, `%d` and `%n`.

The default date is the one the commit recorded, printed in the author's own offset: `Mon Jun 1 07:45:00 2026 +0200`. It is human-readable and useless to a program — the day name is noise, the month is a word, the field count varies. `--date=iso-strict` prints RFC 3339 instead, `2026-06-01T07:45:00+02:00`: fixed width, sortable as text, parsed by every language's standard library. Make it the default in your own commands and you will never write a date parser again.

Notice `fc13c17`, which carries `+0900`. The offset is part of the stored timestamp, not a rendering choice, and that commit was authored in a different timezone from the rest.

## Dates in the shape you need

```console runnable
$ git log --format='%h %ad %s' --date=short -3
24c7059 2026-06-01 Raise the sourdough order
617fb7c 2026-05-11 Merge the weekend specials
fc13c17 2026-05-01 Note the delivery time

$ git log --format='%h %ad %s' --date=unix -3
24c7059 1780292700 Raise the sourdough order
617fb7c 1778482800 Merge the weekend specials
fc13c17 1777627800 Note the delivery time

$ git log --format='%h %ad %s' --date=format:'%d %B %Y' -3
24c7059 01 June 2026 Raise the sourdough order
617fb7c 11 May 2026 Merge the weekend specials
fc13c17 01 May 2026 Note the delivery time
```

`--date=short` is the date without the time, which is what a changelog wants. `--date=unix` is seconds since 1970, which is what a sort or a subtraction wants. `--date=format:` hands the timestamp to the system's `strftime`, so any arrangement is available — here day, full month name, year.

Two date formats to avoid in anything you keep: `--date=relative` prints *3 months ago*, which changes every day, and `--date=human` drops fields it judges obvious, so its output varies between commits. Both are fine for reading on screen and wrong for a file somebody will compare.

## One line per commit, for another program

```console runnable
$ git log --format='%h|%an|%ae|%s' -3
24c7059|Night Baker|night@example.com|Raise the sourdough order
617fb7c|Hillside Bakery|bakery@example.com|Merge the weekend specials
fc13c17|Day Baker|day@example.com|Note the delivery time

$ git log --format='%h%d %s' -1
24c7059 (HEAD -> main) Raise the sourdough order

$ git log --format='%H%n%an%n%ad%n%s' -1 --date=short
24c7059efab5ec906221e227160503eb2efb33c3
Night Baker
2026-06-01
Raise the sourdough order
```

Anything that is not a placeholder is literal, so a separator is just a character you type. A pipe or a comma is readable; a tab, written `%x09`, survives subjects that contain the separator — and subjects can contain almost anything, which is why a report meant for a machine should use a separator that cannot appear in a message, or quote its fields.

`%d` is the ref decoration: the names pointing at this commit, in parentheses, exactly as `--oneline --decorate` shows them. It is empty for a commit no ref points at, so a line built around it can come out with a double space.

`%n` is a newline, which turns one commit into a block of fields instead of a line. That is the shape to reach for when a field might contain your separator: one field per line, a fixed number of lines per commit.

## The terminator that changes the line count

`--format=<template>` is shorthand for `--format=tformat:<template>`, and there is a second spelling, `format:`, that differs in one way: it puts the template *between* entries instead of after each one.

```console runnable
$ git log -2 --format=format:'%h %s' | wc -l
1

$ git log -2 --format=tformat:'%h %s' | wc -l
2

$ git log -2 --format='%h %s' | wc -l
2
```

Two commits, two lines of text, but `format:` emits no newline after the last one — so `wc -l`, which counts newlines, says 1. Every tool that reads lines will drop or mangle that last entry: a `while read` loop silently skips it, a `sort` is fine, a `diff` against yesterday's report shows a spurious change.

Use the plain `--format=` form, or `tformat:` when you want to be explicit. Reach for `format:` only when the template *is* a separator and you are deliberately joining entries.

## Author and committer are two different people

Every commit records two identities and two timestamps. The author wrote the change; the committer created the commit object. They differ whenever a patch is applied by somebody else, and whenever a commit is rebased, amended or cherry-picked — operations that keep the author and rewrite the committer.

```console runnable
$ git log --format='%h %an %ad | %cn %cd' --date=short
24c7059 Night Baker 2026-06-01 | Night Baker 2026-06-01
617fb7c Hillside Bakery 2026-05-11 | Hillside Bakery 2026-05-11
fc13c17 Day Baker 2026-05-01 | Hillside Bakery 2026-05-04
63ebf35 Hillside Bakery 2026-04-20 | Hillside Bakery 2026-04-20
4e6d737 Hillside Bakery 2026-04-13 | Hillside Bakery 2026-04-13
184e9cb Night Baker 2026-04-06 | Night Baker 2026-04-06
43fa673 Night Baker 2026-03-09 | Night Baker 2026-03-09
7b85520 Hillside Bakery 2026-03-02 | Hillside Bakery 2026-03-02

$ git log --format='%h %ae %ad | %ce %cd' --date=iso-strict -3
24c7059 night@example.com 2026-06-01T07:45:00+02:00 | night@example.com 2026-06-01T07:45:00+02:00
617fb7c bakery@example.com 2026-05-11T09:00:00+02:00 | bakery@example.com 2026-05-11T09:00:00+02:00
fc13c17 day@example.com 2026-05-01T18:30:00+09:00 | bakery@example.com 2026-05-04T14:30:00+02:00
```

Seven of the eight commits agree with themselves. `fc13c17` does not: authored by Day Baker on 1 May and committed by Hillside Bakery on 4 May, the signature of a patch that travelled before it landed. The default `git log` entry shows only the author, so three days and a second person are invisible unless you ask.

Which one a report should use depends on the question. *Who wrote this* is `%an`. *When did this enter the repository* is `%cd`. A changelog usually wants author dates, and anything about build or release timing wants committer dates, because those are the ones that move when history is rewritten.

## Filtering: who, when, and what the message says

```console runnable
$ git log --oneline --author='Night Baker'
24c7059 Raise the sourdough order
184e9cb Add the weekend specials
43fa673 Add the olive loaf

$ git log --oneline --author=night@example.com
24c7059 Raise the sourdough order
184e9cb Add the weekend specials
43fa673 Add the olive loaf

$ git log --oneline --author='Baker'
24c7059 Raise the sourdough order
617fb7c Merge the weekend specials
fc13c17 Note the delivery time
63ebf35 Publish the first price list
4e6d737 Price the weekend specials
184e9cb Add the weekend specials
43fa673 Add the olive loaf
7b85520 Record the first order sheet

$ git log --oneline --committer='Hillside Bakery'
617fb7c Merge the weekend specials
fc13c17 Note the delivery time
63ebf35 Publish the first price list
4e6d737 Price the weekend specials
7b85520 Record the first order sheet

$ git log --oneline --since=2026-05-01
24c7059 Raise the sourdough order
617fb7c Merge the weekend specials
fc13c17 Note the delivery time

$ git log --oneline --since=2026-05-01 --until=2026-05-31
617fb7c Merge the weekend specials
fc13c17 Note the delivery time

$ git log --format='%h %ad %cd %s' --date=short --since=2026-05-02 --until=2026-05-06
fc13c17 2026-05-01 2026-05-04 Note the delivery time

$ git log --oneline --no-merges --since=2026-04-01 --until=2026-06-01
24c7059 Raise the sourdough order
fc13c17 Note the delivery time
63ebf35 Publish the first price list
4e6d737 Price the weekend specials
184e9cb Add the weekend specials

$ git log --oneline --grep='price' -i
63ebf35 Publish the first price list
4e6d737 Price the weekend specials
```

`--author` matches the author field — name *and* email together — as a regular expression, not as a literal name. That is why `--author=night@example.com` finds the same three commits as the full name, and why `--author='Baker'` finds all eight: *Baker* is a substring of Night Baker, Day Baker and Hillside Bakery. Anchor it when you mean a person: `--author='^Night Baker <'` is the careful form.

`--committer` is the same filter on the other identity, which is why it lists five commits here rather than three — including `fc13c17`, which Hillside Bakery committed but did not write.

`--since` and `--until` take almost any date spelling, and have the synonyms `--after` and `--before`. Use absolute dates in anything you keep: `--since='2 weeks ago'` is a different query every day. The subtle part is which timestamp they read, and the fourth listing above settles it — the window 2 May to 6 May contains `fc13c17`, whose *author* date is 1 May and whose *committer* date is 4 May. **The date filters read the committer date.** If you need a window over author dates, format both and filter afterwards.

`--grep` searches commit messages, also as a regular expression, with `-i` for case-insensitive — here `price` matches both *Publish the first price list* and *Price the weekend specials*. Add `--invert-grep` for everything that does not match, and note that repeating `--grep` means *or* while adding `--all-match` turns the set into *and*.

Filters combine, and the combination is an *and*: the last-but-one listing is non-merge commits in a date window, and an `--author` added to it would narrow the result further. When a combination surprises you, split it into two commands and compare the two listings.

## Traversal: which commits are considered at all

Filters decide what is printed from the commits Git walked. Traversal options decide what it walks.

```console runnable
$ git log --oneline --first-parent
24c7059 Raise the sourdough order
617fb7c Merge the weekend specials
fc13c17 Note the delivery time
63ebf35 Publish the first price list
43fa673 Add the olive loaf
7b85520 Record the first order sheet

$ git log --oneline --merges
617fb7c Merge the weekend specials

$ git log --oneline --no-merges
24c7059 Raise the sourdough order
fc13c17 Note the delivery time
63ebf35 Publish the first price list
4e6d737 Price the weekend specials
184e9cb Add the weekend specials
43fa673 Add the olive loaf
7b85520 Record the first order sheet

$ git log --oneline main~3..main
24c7059 Raise the sourdough order
617fb7c Merge the weekend specials
fc13c17 Note the delivery time
4e6d737 Price the weekend specials
184e9cb Add the weekend specials

$ git log --oneline --ancestry-path main~3..main
24c7059 Raise the sourdough order
617fb7c Merge the weekend specials
fc13c17 Note the delivery time

$ git log --oneline --reverse --ancestry-path main~3..main
fc13c17 Note the delivery time
617fb7c Merge the weekend specials
24c7059 Raise the sourdough order

$ git log --oneline -n 2 --skip=1
617fb7c Merge the weekend specials
fc13c17 Note the delivery time

$ git log --graph --format='%h %an %s' --first-parent
* 24c7059 Night Baker Raise the sourdough order
* 617fb7c Hillside Bakery Merge the weekend specials
* fc13c17 Day Baker Note the delivery time
* 63ebf35 Hillside Bakery Publish the first price list
* 43fa673 Night Baker Add the olive loaf
* 7b85520 Hillside Bakery Record the first order sheet
```

`--first-parent` walks only the first parent of every merge, which on a branch that integrates work is the list of *things that landed*, one line per merge or direct commit — six entries instead of eight. `--merges` and `--no-merges` keep or drop the merge commits themselves, by parent count.

Then the one that is easy to want and hard to name. `main~3..main` is the range from *Publish the first price list* to the tip: five commits, including the two from `specials` — they are reachable from `main` and not from `main~3`, so they belong in the range, even though they are not on the path between the two ends. `--ancestry-path` narrows a range to the commits that are **both** descendants of the left end and ancestors of the right end: three commits, the actual path. That is the option for *what happened between this release and that one, along the line that connects them*, and for *is this bug fix an ancestor of that tag*.

`--reverse` turns any listing round, oldest first, which is what a changelog wants. It is applied after the limits, so `-n 3 --reverse` is the three newest commits printed oldest first, not the three oldest.

`-n` and `--skip` page a listing: `-n 2 --skip=1` is the second and third commits. `--graph` composes with `--format`, so a custom template can still carry the shape on its left.

## A report you can regenerate

```console runnable
$ git log --no-merges --reverse --format='%ad %an %s' --date=short --since=2026-04-01 --until=2026-07-01
2026-04-06 Night Baker Add the weekend specials
2026-04-13 Hillside Bakery Price the weekend specials
2026-04-20 Hillside Bakery Publish the first price list
2026-05-01 Day Baker Note the delivery time
2026-06-01 Night Baker Raise the sourdough order
```

That is one command with five decisions in it: no merge commits, oldest first, three fields, a sortable date, an absolute window on both ends. Run it again next year against the same history and it prints the same five lines — which is the difference between a report and a screenshot.

## Ordering, and counting by author

The default order is reverse chronological by committer date, with one caveat: it is not a pure sort, because a commit is never listed before one of its children.

```console runnable
$ git log --oneline --date-order
24c7059 Raise the sourdough order
617fb7c Merge the weekend specials
fc13c17 Note the delivery time
63ebf35 Publish the first price list
4e6d737 Price the weekend specials
184e9cb Add the weekend specials
43fa673 Add the olive loaf
7b85520 Record the first order sheet

$ git log --oneline --topo-order
24c7059 Raise the sourdough order
617fb7c Merge the weekend specials
4e6d737 Price the weekend specials
184e9cb Add the weekend specials
fc13c17 Note the delivery time
63ebf35 Publish the first price list
43fa673 Add the olive loaf
7b85520 Record the first order sheet

$ git shortlog -sn --no-merges HEAD
     3	Hillside Bakery
     3	Night Baker
     1	Day Baker

$ git log --format='%h %s' --since=2026-05-01 --author=night --no-merges
24c7059 Raise the sourdough order
```

`--date-order` interleaves the two lines of work by date, which is how the default behaves here. `--topo-order` keeps each line of work together: the two `specials` commits come out directly after the merge that brought them in, before the `main` commits they are older than. For reading a merge-heavy history, `--topo-order --graph` is the combination that makes the shape legible; for *what happened when*, `--date-order` is the honest one.

`git shortlog -sn` counts commits per author: `-s` for the summary without subjects, `-n` sorted by count. Give it a revision — `HEAD` above. `git shortlog` with no revision reads *standard input*, which means it hangs in an interactive shell and prints nothing at all in a script, a confusing failure for a command that looks complete. The mailmap lesson at the end of this module returns to it, where the names it counts get normalized.

The last line is the whole lesson in one command: a filter on identity, a filter on dates, a traversal decision, and a chosen format. One commit matches.

```quiz
id: logfmt-date-filter-field
question: A commit was authored on 1 May and committed on 4 May. Does git log --since=2026-05-02 list it?
options:
  - "No, because --since compares the author date, which is earlier than the window"
  - text: "Yes, because --since compares the committer date, which falls inside the window"
    correct: true
  - "No, because a commit is filtered out unless both of its dates are inside the window"
  - "Yes, but only when --date=iso-strict is given as well"
explain: "The date filters read the committer date. The listing in the lesson proves it: the window 2 May to 6 May returns that commit, whose author date is 1 May. If you need a window over author dates, print both with %ad and %cd and filter afterwards."
```

```quiz
id: logfmt-format-terminator
question: Why does git log -2 --format=format:'%h %s' | wc -l print 1?
options:
  - "Because format: prints only the first commit, and tformat: prints all of them"
  - text: "Because format: separates entries instead of terminating them, so the last line has no newline"
    correct: true
  - "Because wc -l cannot count lines that contain a short hash"
  - "Because -2 limits the output to one line plus a header"
explain: "Both forms print two entries. format: puts the template between entries, so the final entry ends without a newline and wc -l, which counts newlines, sees one. The plain --format= form is tformat:, which terminates every entry."
```

```quiz
id: logfmt-ancestry-path
question: main~3..main lists five commits but --ancestry-path main~3..main lists three. What did the option remove?
options:
  - "The merge commit, because a merge is not on any ancestry path"
  - text: "The two side-branch commits, which are reachable from main but are not descendants of main~3"
    correct: true
  - "The two oldest commits in the range, because --ancestry-path implies a limit"
  - "The commits whose author and committer differ, which cannot be placed on a path"
explain: "A range is defined by reachability, so commits merged in from a branch that started earlier are included. --ancestry-path keeps only commits that are both descendants of the left end and ancestors of the right end, which is the path between the two."
```

```mistakes
- mistake: "Parsing the default date format in a script, or sorting it as text."
  fix: "Choose a format first: --date=iso-strict for a timestamp another program will read, --date=short for a changelog, --date=unix for arithmetic. The default is written for a human reading one entry."
- mistake: "Using --date=relative or --date=human in a file that gets committed or compared."
  fix: "Both are computed against the current time, so the same commit prints differently tomorrow. Keep them for reading on screen."
- mistake: "Writing --format=format:'...' out of habit, then losing the last entry in a while read loop."
  fix: "Use --format='...', which is tformat: and terminates every entry with a newline. Check with wc -l when a count looks one short."
- mistake: "Treating --author='Jane' as an exact match."
  fix: "It is a regular expression matched against name and email together, so it also matches Janet and jane.doe@example.com. Anchor it when it matters: --author='^Jane Doe <'."
- mistake: "Reporting on who changed what with %cn, or on release timing with %ad."
  fix: "The author wrote it; the committer landed it. Rebase, amend and cherry-pick rewrite the committer and keep the author, so the two answer different questions and only one of them is stable."
- mistake: "Expecting A..B to list only the commits between A and B, then being surprised by commits from a side branch."
  fix: "Add --ancestry-path when you mean the path between the two ends. A plain range is a set defined by reachability, and a merge pulls in everything on the side it joined."
- mistake: "Running git shortlog -sn with no revision in a script and getting empty output."
  fix: "Name a revision: git shortlog -sn HEAD. Without one it reads standard input, which is empty in a script and blocks at a terminal."
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own copy of the dated history above, so every expected date, name and count is fixed.

```task
id: logfmt-april-report
title: Report one quarter, oldest first
goal: |
  The button below creates `~/lab/inspecting-history/report-april`, the same eight-commit history as the lesson: fixed dates from March to June 2026, three authors, one merge.

  Write a file `april.txt` in that repository holding one line per commit that **entered the repository during April 2026**, excluding the merge, oldest first, in this exact shape:

  ```
  2026-04-06|Night Baker|Add the weekend specials
  ```

  That is the short author date, a pipe, the author name, a pipe, the subject. Do not commit the file.
setup: |
  REPORT_DIR=/home/learner/lab/inspecting-history/report-april
  @include shared/report-start.sh
hints:
  - 'Two options bound a window, and they read the committer date; April is 2026-04-01 to 2026-05-01.'
  - '`--format` takes literal characters between placeholders, so the pipes are just typed.'
  - '`--reverse` turns the listing round, and `--no-merges` drops the merge commit.'
checks:
  - name: april.txt holds the three April commits, oldest first
    run: cd /home/learner/lab/inspecting-history/report-april && cat april.txt
    expect: |
      2026-04-06|Night Baker|Add the weekend specials
      2026-04-13|Hillside Bakery|Price the weekend specials
      2026-04-20|Hillside Bakery|Publish the first price list
  - name: Every entry is terminated, so the line count matches
    run: cd /home/learner/lab/inspecting-history/report-april && wc -l < april.txt
    expect: |
      3
  - name: The file is untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/report-april && git status --short && git rev-list --count HEAD
    expect: |
      ?? april.txt
      8
solution: |
  cd /home/learner/lab/inspecting-history/report-april
  git log --no-merges --reverse --format='%ad|%an|%s' --date=short --since=2026-04-01 --until=2026-05-01 > april.txt
  cat april.txt
  wc -l < april.txt
```

```task
id: logfmt-author-vs-committer
title: Find the patch somebody else landed
goal: |
  The repository at `~/lab/inspecting-history/report-identity` holds one commit whose author is not its committer. Find it with filters rather than by reading the whole log.

  Write two files:

  - `landed.txt` — one line, the subject of the commit that Hillside Bakery committed but did not author
  - `dates.txt` — one line, that commit's short author date and short committer date, separated by a single space

  Do not commit the files.
setup: |
  REPORT_DIR=/home/learner/lab/inspecting-history/report-identity
  @include shared/report-start.sh
hints:
  - 'There is a filter for each identity, and they combine as an and.'
  - 'The author of that commit is Day Baker; the committer is Hillside Bakery.'
  - '`%ad` and `%cd` are the two dates, and `--date=short` prints both without the time.'
checks:
  - name: landed.txt names the commit
    run: cd /home/learner/lab/inspecting-history/report-identity && cat landed.txt
    expect: |
      Note the delivery time
  - name: dates.txt holds the author date and the committer date
    run: cd /home/learner/lab/inspecting-history/report-identity && cat dates.txt
    expect: |
      2026-05-01 2026-05-04
  - name: Both files are untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/report-identity && git status --short && git rev-list --count HEAD
    expect: |
      ?? dates.txt
      ?? landed.txt
      8
solution: |
  cd /home/learner/lab/inspecting-history/report-identity
  git log --format='%h %an | %cn %s' --date=short
  git log --author='Day Baker' --committer='Hillside Bakery' --format=%s > landed.txt
  git log --author='Day Baker' --committer='Hillside Bakery' --format='%ad %cd' --date=short > dates.txt
  cat landed.txt
  cat dates.txt
```

```task
id: logfmt-path-between
title: List only the path between two points
goal: |
  In the repository at `~/lab/inspecting-history/report-path`, `main~3` is *Publish the first price list* and `main` is the tip. The plain range between them includes commits that arrived through the merge.

  Write three files:

  - `range.txt` — the number of commits in `main~3..main`
  - `path.txt` — the subjects of the commits on the ancestry path from `main~3` to `main`, oldest first, one per line
  - `landed.txt` — the subjects along the first-parent line of `main`, newest first, one per line

  Do not commit the files.
setup: |
  REPORT_DIR=/home/learner/lab/inspecting-history/report-path
  @include shared/report-start.sh
hints:
  - '`git rev-list --count` prints the size of a range without listing it.'
  - 'One option narrows a range to the commits that are both descendants of the left end and ancestors of the right end.'
  - 'The first-parent listing of this history has six entries, the merge among them.'
checks:
  - name: range.txt counts the whole range
    run: cd /home/learner/lab/inspecting-history/report-path && cat range.txt
    expect: |
      5
  - name: path.txt holds the three commits on the path, oldest first
    run: cd /home/learner/lab/inspecting-history/report-path && cat path.txt
    expect: |
      Note the delivery time
      Merge the weekend specials
      Raise the sourdough order
  - name: landed.txt holds the six first-parent commits, newest first
    run: cd /home/learner/lab/inspecting-history/report-path && cat landed.txt
    expect: |
      Raise the sourdough order
      Merge the weekend specials
      Note the delivery time
      Publish the first price list
      Add the olive loaf
      Record the first order sheet
  - name: The three files are untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/report-path && git status --short && git rev-list --count HEAD
    expect: |
      ?? landed.txt
      ?? path.txt
      ?? range.txt
      8
solution: |
  cd /home/learner/lab/inspecting-history/report-path
  git rev-list --count main~3..main > range.txt
  git log --ancestry-path --reverse --format=%s main~3..main > path.txt
  git log --first-parent --format=%s main > landed.txt
  cat range.txt
  cat path.txt
  cat landed.txt
```

```task
id: logfmt-export-every-commit
title: Export every commit as a record a program can read
goal: |
  The repository at `~/lab/inspecting-history/report-export` is the same history once more. Produce an export that another program could load without guessing.

  Write `export.txt` holding one line per commit — all eight, in **topological** order, newest first — in this shape:

  ```
  24c7059,2026-06-01T07:45:00+02:00,night@example.com,Raise the sourdough order
  ```

  That is the short hash, the author date as RFC 3339, the author email, and the subject, separated by commas. Every line must be terminated, including the last.
setup: |
  REPORT_DIR=/home/learner/lab/inspecting-history/report-export
  @include shared/report-start.sh
hints:
  - 'The strict ISO date format is one word after `--date=`.'
  - 'Keeping each line of work together instead of interleaving by date is one option.'
  - 'If `wc -l` reports seven for eight commits, the template form you chose separates entries instead of terminating them.'
checks:
  - name: export.txt holds all eight records in topological order
    run: cd /home/learner/lab/inspecting-history/report-export && cat export.txt
    expect: |
      24c7059,2026-06-01T07:45:00+02:00,night@example.com,Raise the sourdough order
      617fb7c,2026-05-11T09:00:00+02:00,bakery@example.com,Merge the weekend specials
      4e6d737,2026-04-13T17:20:00+02:00,bakery@example.com,Price the weekend specials
      184e9cb,2026-04-06T08:05:00+02:00,night@example.com,Add the weekend specials
      fc13c17,2026-05-01T18:30:00+09:00,day@example.com,Note the delivery time
      63ebf35,2026-04-20T10:00:00+02:00,bakery@example.com,Publish the first price list
      43fa673,2026-03-09T11:40:00+02:00,night@example.com,Add the olive loaf
      7b85520,2026-03-02T09:15:00+02:00,bakery@example.com,Record the first order sheet
  - name: The last line is terminated
    run: cd /home/learner/lab/inspecting-history/report-export && wc -l < export.txt
    expect: |
      8
  - name: The file is untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/report-export && git status --short && git rev-list --count HEAD
    expect: |
      ?? export.txt
      8
solution: |
  cd /home/learner/lab/inspecting-history/report-export
  git log --topo-order --format='%h,%ad,%ae,%s' --date=iso-strict > export.txt
  cat export.txt
  wc -l < export.txt
```
