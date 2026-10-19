---
id: following-code-through-time
title: Following code through time
summary: "Four questions history can answer about a piece of code, and the option for each. Follow a file across a rename with --follow, find the commits that changed how often a string appears with -S, find the ones that touched a line mentioning it with -G, and list the commits that changed one function with -L :name:file."
minutes: 40
objectives:
  - Explain why a plain pathspec log stops at a rename, and continue past it with --follow
  - Find renames in history with --diff-filter=R and read the similarity index in a name-status line
  - Use -S to find commits that changed the number of occurrences of a string
  - Use -G to find commits whose diff touched a line matching a pattern, and say when the two disagree
  - Treat -S as a regular expression with --pickaxe-regex, and list the files it matched with --name-only
  - List and inspect the history of one function with -L :name:file, and of a line range with -L a,b:file
sources:
  - title: "Pro Git, 7.2 Searching"
    url: https://git-scm.com/book/en/v2/Git-Tools-Searching
  - title: "git-log"
    url: https://git-scm.com/docs/git-log
  - title: "git-diff: generating patch text"
    url: https://git-scm.com/docs/git-diff#generate_patch_text_with_p
  - title: "gitattributes"
    url: https://git-scm.com/docs/gitattributes
resources:
  - title: "git-log: commit limiting"
    url: https://git-scm.com/docs/git-log#_commit_limiting
    kind: reference
    note: "The -S, -G, --pickaxe-regex and --pickaxe-all entries, in the one place that states exactly what each compares."
  - title: "git-log: the -L option"
    url: https://git-scm.com/docs/git-log#Documentation/git-log.txt--Lltstartgtltendgtltfilegt
    kind: reference
    note: "Every form of -L, including the regex bounds this lesson does not use."
  - title: "gitattributes: defining a custom hunk header"
    url: https://git-scm.com/docs/gitattributes#_defining_a_custom_hunk_header
    kind: reference
    note: "How diff=python teaches Git where a function starts, which is what -L :name:file depends on."
---

## A module that moved, and a file that moved

A pathspec log answers *which commits touched this path*. Real questions are rarely about a path. They are about a file that used to be called something else, a value that appeared once and now appears twice, a line somebody moved, a function that grew three times. Each of those has an option, and each option compares something different.

Build a small Python project and then do to it what time does to code: add, move, rename, reorder.

The first commit also writes a `.gitattributes` line, `*.py diff=python`. That tells Git to use its built-in Python rules for finding the start of a function, which is what the last section of this lesson needs; [[attributes-and-portability]] covers the file properly.

```console runnable
$ mkdir -p ~/lab/inspecting-history/tracking

$ cd ~/lab/inspecting-history/tracking

$ mkdir orders

$ cd orders

$ git init -b main -q

$ printf '*.py diff=python\n' > .gitattributes

$ printf 'sourdough,3.20\nrye,2.80\nolive,4.10\n' > prices.csv

$ cat > orders.py <<'PY'
TAX_RATE = 0.07


def line_total(quantity, price):
    return quantity * price


def compute_total(order):
    total = 0
    for item in order:
        total += line_total(item.quantity, item.price)
    return total
PY

$ git add .

$ git commit -q -m "Record the order sheet and the totals"

$ sed -i 's/^    return total$/    total += total * TAX_RATE\n    return total/' orders.py

$ git commit -q -a -m "Add tax to the order total"

$ mkdir menu

$ git mv prices.csv menu/prices.csv

$ git commit -q -m "Move the price list under menu"

$ printf 'spelt,3.60\n' >> menu/prices.csv

$ git commit -q -a -m "Add spelt to the price list"

$ cat > orders.py <<'PY'
TAX_RATE = 0.07


def compute_total(order):
    total = 0
    for item in order:
        total += line_total(item.quantity, item.price)
    total += total * TAX_RATE
    return total


def line_total(quantity, price):
    return quantity * price
PY

$ git commit -q -a -m "Reorder the helpers below the entry point"

$ cat > orders.py <<'PY'
TAX_RATE = 0.07


def compute_discount(order):
    if len(order) > 10:
        return 0.05
    return 0.0


def compute_total(order):
    total = 0
    for item in order:
        total += line_total(item.quantity, item.price)
    total -= total * compute_discount(order)
    total += total * TAX_RATE
    return total


def line_total(quantity, price):
    return quantity * price
PY

$ git commit -q -a -m "Give bulk orders a discount"

$ git mv orders.py billing.py

$ sed -i 's/^TAX_RATE = 0.07$/TAX_RATE = 0.08/' billing.py

$ git commit -q -a -m "Rename the module and raise the tax rate"

$ git log --oneline
95daca4 Rename the module and raise the tax rate
420a13a Give bulk orders a discount
20f5572 Reorder the helpers below the entry point
fb50561 Add spelt to the price list
4d1ae84 Move the price list under menu
b7eff08 Add tax to the order total
2177f70 Record the order sheet and the totals
```

Seven commits, and four kinds of change hidden among them: a pure rename (`prices.csv` into `menu`), a rename with an edit in the same commit (`orders.py` to `billing.py`, tax rate raised), a reordering that moved a function without changing a character of it, and one commit that genuinely added code. Your hashes will differ from the ones above; nothing below depends on them.

## Following a file through a rename

```console runnable
$ git log --oneline -- menu/prices.csv
fb50561 Add spelt to the price list
4d1ae84 Move the price list under menu

$ git log --oneline --follow -- menu/prices.csv
fb50561 Add spelt to the price list
4d1ae84 Move the price list under menu
2177f70 Record the order sheet and the totals

$ git log --oneline --name-status --follow -- menu/prices.csv
fb50561 Add spelt to the price list
M	menu/prices.csv
4d1ae84 Move the price list under menu
R100	prices.csv	menu/prices.csv
2177f70 Record the order sheet and the totals
A	prices.csv

$ git log --oneline --name-status --diff-filter=R
95daca4 Rename the module and raise the tax rate
R095	orders.py	billing.py
4d1ae84 Move the price list under menu
R100	prices.csv	menu/prices.csv

$ git log --oneline --follow --format=%s -- billing.py
Rename the module and raise the tax rate
Give bulk orders a discount
Reorder the helpers below the entry point
Add tax to the order total
Record the order sheet and the totals

$ git log --oneline -- billing.py
95daca4 Rename the module and raise the tax rate
```

The first listing is the one that misleads. `menu/prices.csv` has three commits of history, but a pathspec log shows two, because the path did not exist before the move and Git is answering exactly what was asked: which commits changed a path with this name.

`--follow` changes the question to *this content, whatever it was called*. It walks back as usual, and when the path disappears, it looks for a file in the parent commit that is similar enough to be the same file, then continues with that name. The third listing shows the switch happening: `M menu/prices.csv`, then `R100 prices.csv menu/prices.csv`, then `A prices.csv` — modified, renamed, added, each with the name it had at the time.

`R100` is a rename with a similarity index of 100 percent: the content is byte-identical. `R095` on the module rename means 95 percent similar, because that commit also changed the tax rate. Renames are not recorded in a commit — Git stores snapshots, not operations — so every rename you see here was *detected* by comparing content, and the number is how confident the detection is. `--diff-filter=R` keeps only the changes that were detected as renames, which makes it the quickest way to answer *when did this file get its name*.

`--follow` is implemented as a special case inside the traversal rather than as a general option, and it has the rough edges that implies — the last section of this lesson shows two of them. When a script needs rename information rather than a rename-following listing, `--diff-filter=R` with `--name-status` is the sturdier choice, because it states the old name outright.

The fifth listing follows `billing.py` back through its rename, five commits to its creation, when the file was still `orders.py`. Passing `--format=%s` alongside `--oneline` replaces the layout, so what prints is the subjects only. Without `--follow`, the last listing shows what a pathspec really knows about that name: one commit, the rename.

## The pickaxe: counting occurrences against touching lines

`-S` and `-G` both search the *diffs* rather than the snapshots, and they are the tools for *when did this string get here*. They differ in what counts as a hit, and the difference decides which one answers your question.

- `-S<string>` lists commits where the **number of occurrences** of the string changed. Added it, removed it, duplicated it — yes. Moved it, or edited the line around it — no.
- `-G<regex>` lists commits where **some added or removed line matches** the pattern. Moved it, edited around it — yes.

```console runnable
$ git log --oneline -S'discount'
420a13a Give bulk orders a discount

$ git log --oneline -G'discount'
420a13a Give bulk orders a discount

$ git log --oneline -S'def line_total'
2177f70 Record the order sheet and the totals

$ git log --oneline -G'def line_total'
20f5572 Reorder the helpers below the entry point
2177f70 Record the order sheet and the totals

$ git log --oneline -S'TAX_RATE'
b7eff08 Add tax to the order total
2177f70 Record the order sheet and the totals

$ git log --oneline -S'TAX_RATE = 0.0'
2177f70 Record the order sheet and the totals

$ git log --oneline -G'TAX_RATE = 0.0'
95daca4 Rename the module and raise the tax rate
2177f70 Record the order sheet and the totals

$ git log --oneline -S'0.0[78]' --pickaxe-regex
2177f70 Record the order sheet and the totals

$ git log --format=%s -S'discount' --name-only
Give bulk orders a discount

orders.py
```

For `discount` the two agree: one commit introduced the word, so both the count and the lines changed there. That is the common case, and it is why the distinction goes unnoticed until it bites.

`def line_total` is where they part. `-S` finds one commit — the one that created the function. `-G` finds two, adding the reordering: that commit removed the `def line_total` line from the bottom of the file and added it back at the top, so two changed lines match the pattern, while the number of occurrences in the file went from one to one. **A pure move is invisible to `-S` and visible to `-G`.** When you are chasing *who introduced this*, `-S` is the one that ignores the noise. When you are chasing *every commit that handled this code*, `-G` is the one that does not miss the move.

The tax rate shows the same split from the other side. `-S'TAX_RATE'` finds two commits: the one that defined the constant, and the one that added a second use of it — the count went one, two. `-S'TAX_RATE = 0.0'` finds only the definition, because when `0.07` became `0.08` the count of that prefix stayed at one. `-G'TAX_RATE = 0.0'` finds that edit, because the changed line matches.

`-S` takes a literal string by default. `--pickaxe-regex` makes it a regular expression instead, so `-S'0.0[78]' --pickaxe-regex` counts matches of the pattern — and finds only the first commit, since the rename commit turned one match into one match. `-G` is always a regular expression; there is no switch.

`--name-only` with a pickaxe prints the files of each matching commit, which is how you learn *where* the string landed without printing a patch. Note what it printed: `orders.py`, the name the file had then — pickaxe searches are history-aware in a way a path search is not. For the full patch of just the matching change, add `--pickaxe-all` to see every file in the commit, or `-p` to read the diff.

## Following one function

`-L` narrows the question from a file to a part of it, and takes a range in three spellings: `-L <start>,<end>:<file>` for line numbers, and `-L :<funcname>:<file>` for a function. It implies a patch, so `--no-patch` is what turns it into a listing.

```console runnable
$ git log --format='%h %s' -L :compute_total:billing.py --no-patch
420a13a Give bulk orders a discount
20f5572 Reorder the helpers below the entry point
b7eff08 Add tax to the order total
2177f70 Record the order sheet and the totals

$ git log --format='%h %s' -L :compute_discount:billing.py --no-patch
420a13a Give bulk orders a discount

$ git log --format='%h %s' -L 1,2:billing.py --no-patch
95daca4 Rename the module and raise the tax rate
2177f70 Record the order sheet and the totals

$ git log --format='%h %s' -L :compute_discount:billing.py -1
420a13a Give bulk orders a discount

diff --git a/orders.py b/orders.py
--- a/orders.py
+++ b/orders.py
@@ -4,0 +4,6 @@
+def compute_discount(order):
+    if len(order) > 10:
+        return 0.05
+    return 0.0
+
+
```

`compute_total` has four commits in its life: created, given tax, moved up the file, given a discount. Note what is *not* there — the commit that renamed the module and raised the tax rate. That commit changed a constant at the top of the file, outside the function, so it is not part of this function's history. A pathspec log would have shown it; `-L` answers a narrower question honestly.

`compute_discount` has one commit, which is correct: it was created and never touched again.

`-L 1,2:billing.py` takes the first two lines — the constant and the blank line after it — and finds the two commits that changed them: the creation and the tax raise. Line numbers are resolved in the *newest* version of the file and tracked backwards, so you do not have to know where the lines used to be.

The last run drops `--no-patch` and limits to one commit, which is the form to use when you want to read the change rather than list it. Two details in that patch. The header says `a/orders.py b/orders.py`, not `billing.py`: `-L` follows the rename by itself, with no `--follow` needed, and prints each change under the name the file had at the time. And the hunk header is `@@ -4,0 +4,6 @@` — zero lines became six, an insertion, with no `--function-context` noise around it.

Function names come from the diff driver, which is why the first commit set `*.py diff=python`. Without it, Git falls back to a generic rule — a line that starts at column zero with a letter or underscore — which happens to work for Python `def` lines and fails for languages whose functions are indented or declared with symbols. When `-L :name:file` says `no match`, a missing or wrong `diff=` attribute is the first thing to check.

## Two combinations that do not work

```console runnable
$ git log --oneline --follow --reverse -- billing.py
95daca4 Rename the module and raise the tax rate

$ git log --follow --format=%s -- billing.py | tail -1
Record the order sheet and the totals

$ git log --oneline --follow -- billing.py menu/prices.csv
fatal: --follow requires exactly one pathspec

$ git log --oneline -L :compute_total:billing.py --no-patch -- billing.py
fatal: -L<range>:<file> cannot be used with pathspec
```

The first command is the trap. `--follow` with `--reverse` prints **one** entry — the newest — and exits successfully. No warning, no error, just a wrong answer that looks like a right one. If you want the oldest commit of a followed file, take the last line of the normal listing instead, as the second command does.

The other two fail loudly, which is the better kind of failure. `--follow` takes exactly one pathspec and refuses two. `-L` carries its own path inside the range argument, so a pathspec after `--` is a contradiction and Git says so.

The lesson generalizes: these four options are not uniform extensions of `git log`. They are four separate mechanisms — a traversal hack, two diff searches, and a line tracker — that happen to share a command name. Combinations across them deserve a quick check before you trust the output in anything that matters.

```quiz
id: track-follow-stops
question: git log -- menu/prices.csv shows two commits, but the file has three. Why?
options:
  - "The oldest commit is older than the reflog's expiry, so it is no longer listed"
  - text: "The path menu/prices.csv did not exist before the move, and a pathspec log asks only about that name"
    correct: true
  - "The move was committed with git mv, which hides the earlier history on purpose"
  - "A pathspec log skips commits that only moved a file"
explain: "Git stores snapshots, so a rename is not recorded as an operation: before the move there was simply no path by that name. --follow re-asks the question about the content, detects the rename by similarity, and continues under the old name."
```

```quiz
id: track-move-invisible-to-s
question: A commit moves a function from the bottom of a file to the top, changing nothing else. Which search lists it?
options:
  - "-S'def line_total', because two lines changed"
  - text: "-G'def line_total', because an added line and a removed line both match the pattern"
    correct: true
  - "Both, because the pickaxe always compares added and removed lines"
  - "Neither, because the file's content is unchanged"
explain: "-S compares how many times the string occurs before and after: one, then one, so nothing to report. -G matches the changed lines themselves, and a move produces one removal and one addition. Use -S for who introduced this, -G for every commit that handled it."
```

```quiz
id: track-l-excludes
question: Why does -L :compute_total:billing.py omit the commit that raised TAX_RATE from 0.07 to 0.08?
options:
  - "Because that commit also renamed the file, and -L cannot cross a rename"
  - text: "Because the changed line is outside the function, so it is not part of that range's history"
    correct: true
  - "Because a constant assignment is not a function body"
  - "Because --no-patch suppresses commits whose hunks are small"
explain: "-L tracks one range of lines. The constant lives above the function, so the edit falls outside it. That same commit does appear in -L 1,2:billing.py, and -L crosses the rename on its own — the patch it prints is headed a/orders.py."
```

```mistakes
- mistake: "Concluding that a file has no history before its current path, because the log stopped at the move."
  fix: "Add --follow, or run git log --diff-filter=R --name-status to find the rename and its old name. A pathspec log is a question about a name, not about content."
- mistake: "Using -S to find every commit that touched a piece of code."
  fix: "-S only reports commits that changed how many times the string occurs, so moves and edits around it are invisible. Use -G for touched this line, and keep -S for introduced or removed this."
- mistake: "Passing a regular expression to -S and trusting the result."
  fix: "-S takes a literal string unless you add --pickaxe-regex. Without it, a pattern like TAX_[A-Z]+ is searched for character by character and matches nothing."
- mistake: "Expecting -L to list every commit that touched the file."
  fix: "-L is scoped to the lines you named. Changes elsewhere in the file are correctly absent; widen the range or use a pathspec log when you want the whole file."
- mistake: "Reading pages of patch output from -L when you only wanted the commit list."
  fix: "-L implies --patch. Add --no-patch for a listing, then drop it and add -1 or -2 when you want to read the actual change."
- mistake: "Blaming -L when :funcname: finds nothing in a language Git does not recognize."
  fix: "Function detection comes from the diff driver. Set it in .gitattributes — *.py diff=python, *.rs diff=rust — or give -L a line range instead."
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own copy of the seven-commit history above, renames and all.

```task
id: track-across-the-rename
title: Recover the history a rename hid
goal: |
  The button below creates `~/lab/inspecting-history/track-rename`, the seven-commit project from the lesson. Two of its commits contain a rename: the price list moved into `menu/`, and `orders.py` became `billing.py`.

  Write two files in the repository:

  - `moved.txt` — the subjects of **every** commit in the history of `menu/prices.csv`, newest first, including the ones from before the move
  - `renames.txt` — the subjects of the commits that contain a detected rename, newest first

  Do not commit the files.
setup: |
  TRACK_DIR=/home/learner/lab/inspecting-history/track-rename
  @include shared/track-start.sh
hints:
  - 'One option re-asks the question about the content instead of the path, and it accepts exactly one path.'
  - '`--diff-filter` takes a letter per change kind; R is rename.'
  - '`--format=%s` prints subjects and nothing else.'
checks:
  - name: moved.txt has all three commits of the price list
    run: cd /home/learner/lab/inspecting-history/track-rename && cat moved.txt
    expect: |
      Add spelt to the price list
      Move the price list under menu
      Record the order sheet and the totals
  - name: renames.txt names the two renaming commits
    run: cd /home/learner/lab/inspecting-history/track-rename && cat renames.txt
    expect: |
      Rename the module and raise the tax rate
      Move the price list under menu
  - name: Both files are untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/track-rename && git status --short && git rev-list --count HEAD
    expect: |
      ?? moved.txt
      ?? renames.txt
      7
solution: |
  cd /home/learner/lab/inspecting-history/track-rename
  git log --follow --format=%s -- menu/prices.csv > moved.txt
  git log --diff-filter=R --format=%s > renames.txt
  cat moved.txt
  cat renames.txt
```

```task
id: track-pickaxe-pair
title: Tell an introduction from a move
goal: |
  In `~/lab/inspecting-history/track-pickaxe`, the function `line_total` was written once and later moved to the bottom of the file. Two searches answer two different questions about it.

  Write two files:

  - `introduced.txt` — the subjects of the commits that changed how many times the string `def line_total` appears
  - `touched.txt` — the subjects of the commits where an added or removed line matches `def line_total`, newest first

  Then write a third file:

  - `rate.txt` — the subjects of the commits where an added or removed line matches `TAX_RATE = 0.0`, newest first

  Do not commit the files.
setup: |
  TRACK_DIR=/home/learner/lab/inspecting-history/track-pickaxe
  @include shared/track-start.sh
hints:
  - 'One pickaxe option counts occurrences; the other matches the changed lines themselves.'
  - 'The move shows up in exactly one of the two listings.'
  - 'Quote each pattern, so the shell does not touch the spaces or the equals sign.'
checks:
  - name: introduced.txt holds only the commit that created the function
    run: cd /home/learner/lab/inspecting-history/track-pickaxe && cat introduced.txt
    expect: |
      Record the order sheet and the totals
  - name: touched.txt also holds the reordering
    run: cd /home/learner/lab/inspecting-history/track-pickaxe && cat touched.txt
    expect: |
      Reorder the helpers below the entry point
      Record the order sheet and the totals
  - name: rate.txt holds the definition and the raise
    run: cd /home/learner/lab/inspecting-history/track-pickaxe && cat rate.txt
    expect: |
      Rename the module and raise the tax rate
      Record the order sheet and the totals
  - name: The three files are untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/track-pickaxe && git status --short && git rev-list --count HEAD
    expect: |
      ?? introduced.txt
      ?? rate.txt
      ?? touched.txt
      7
solution: |
  cd /home/learner/lab/inspecting-history/track-pickaxe
  git log --format=%s -S'def line_total' > introduced.txt
  git log --format=%s -G'def line_total' > touched.txt
  git log --format=%s -G'TAX_RATE = 0.0' > rate.txt
  cat introduced.txt
  cat touched.txt
  cat rate.txt
```

```task
id: track-one-function
title: List the life of one function
goal: |
  The repository at `~/lab/inspecting-history/track-function` carries `billing.py`, whose `compute_total` was created, taxed, moved and discounted, and whose `compute_discount` was written once.

  Write three files, each holding subjects only, newest first:

  - `total.txt` — the commits that changed `compute_total`
  - `discount.txt` — the commits that changed `compute_discount`
  - `header.txt` — the commits that changed the first two lines of the file

  Do not commit the files, and do not let any patch text into them.
setup: |
  TRACK_DIR=/home/learner/lab/inspecting-history/track-function
  @include shared/track-start.sh
hints:
  - 'The range form for a function is a colon, the name, a colon, then the file.'
  - 'That option implies a patch; one more option suppresses it.'
  - 'A line range is written as two numbers before the colon.'
checks:
  - name: total.txt holds the four commits of compute_total
    run: cd /home/learner/lab/inspecting-history/track-function && cat total.txt
    expect: |
      Give bulk orders a discount
      Reorder the helpers below the entry point
      Add tax to the order total
      Record the order sheet and the totals
  - name: discount.txt holds the one commit of compute_discount
    run: cd /home/learner/lab/inspecting-history/track-function && cat discount.txt
    expect: |
      Give bulk orders a discount
  - name: header.txt holds the two commits that changed the top of the file
    run: cd /home/learner/lab/inspecting-history/track-function && cat header.txt
    expect: |
      Rename the module and raise the tax rate
      Record the order sheet and the totals
  - name: The three files are untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/track-function && git status --short && git rev-list --count HEAD
    expect: |
      ?? discount.txt
      ?? header.txt
      ?? total.txt
      7
solution: |
  cd /home/learner/lab/inspecting-history/track-function
  git log --format=%s -L :compute_total:billing.py --no-patch > total.txt
  git log --format=%s -L :compute_discount:billing.py --no-patch > discount.txt
  git log --format=%s -L 1,2:billing.py --no-patch > header.txt
  cat total.txt
  cat discount.txt
  cat header.txt
```

```task
id: track-module-birth
title: Find where a renamed module began
goal: |
  In `~/lab/inspecting-history/track-birth`, `billing.py` is five commits old but has carried that name for only one of them.

  Write three files:

  - `module.txt` — the subjects of every commit in the module's history, under either name, newest first
  - `birth.txt` — one line, the subject of the commit that created it
  - `name-only.txt` — the subjects of the commits a plain pathspec log attributes to `billing.py`

  Do not commit the files.
setup: |
  TRACK_DIR=/home/learner/lab/inspecting-history/track-birth
  @include shared/track-start.sh
hints:
  - 'The same option that followed the price list follows the module.'
  - 'That option does not combine with `--reverse`; take the last line of the normal listing instead.'
  - 'The third file is what you get without that option at all.'
checks:
  - name: module.txt holds all five commits
    run: cd /home/learner/lab/inspecting-history/track-birth && cat module.txt
    expect: |
      Rename the module and raise the tax rate
      Give bulk orders a discount
      Reorder the helpers below the entry point
      Add tax to the order total
      Record the order sheet and the totals
  - name: birth.txt names the creating commit
    run: cd /home/learner/lab/inspecting-history/track-birth && cat birth.txt
    expect: |
      Record the order sheet and the totals
  - name: name-only.txt shows what the path alone knows
    run: cd /home/learner/lab/inspecting-history/track-birth && cat name-only.txt
    expect: |
      Rename the module and raise the tax rate
  - name: The three files are untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/track-birth && git status --short && git rev-list --count HEAD
    expect: |
      ?? birth.txt
      ?? module.txt
      ?? name-only.txt
      7
solution: |
  cd /home/learner/lab/inspecting-history/track-birth
  git log --follow --format=%s -- billing.py > module.txt
  git log --follow --format=%s -- billing.py | tail -1 > birth.txt
  git log --format=%s -- billing.py > name-only.txt
  cat module.txt
  cat birth.txt
  cat name-only.txt
```
