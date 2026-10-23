---
id: diffs-for-review
title: Diffs for review
summary: "A reviewer's diff is the default diff with the noise taken out. Split the three scopes with git diff, --cached and HEAD, narrow a reworded line to the words that changed, drop whitespace-only edits, read a rename as the score it really is, see a moved block as a move with --color-moved, let --check and --quiet answer with an exit status, and run a difftool that prints instead of opening a window."
minutes: 45
objectives:
  - Separate unstaged, staged and total changes with git diff, git diff --cached and git diff HEAD
  - "Summarize a change set with --stat, --numstat and --shortstat, and pick the one a script should read"
  - "Narrow a reworded line to the words that changed with --word-diff, --word-diff=porcelain and --word-diff-regex"
  - "Drop whitespace-only noise with -w, --ignore-blank-lines and --ignore-space-at-eol, and say when that is a mistake"
  - "Read a rename as a similarity score, and reject it with --no-renames or a stricter --find-renames"
  - "Compare --diff-algorithm=patience and histogram against the default, and find the file where they disagree"
  - "Answer two review questions by exit status alone with git diff --check and --quiet"
  - "Tell a moved block from a rewritten one with --color-moved=zebra, and explain how plain and blocks differ from it"
  - Run a terminal difftool with --no-prompt, stable labels and the right answer about its exit status
sources:
  - title: "Pro Git, 2.2 Recording Changes to the Repository"
    url: https://git-scm.com/book/en/v2/Git-Basics-Recording-Changes-to-the-Repository
  - title: "git-diff"
    url: https://git-scm.com/docs/git-diff
  - title: "git-difftool"
    url: https://git-scm.com/docs/git-difftool
  - title: "git-config"
    url: https://git-scm.com/docs/git-config
resources:
  - title: "gitattributes"
    url: https://git-scm.com/docs/gitattributes
    kind: reference
    note: "Where a per-file-type word regex and function-name pattern belong, so nobody has to type --word-diff-regex twice."
  - title: "git-apply"
    url: https://git-scm.com/docs/git-apply
    kind: reference
    note: "The whitespace rules git diff --check reports are the ones git apply enforces; this page lists what each one means."
  - title: "Pro Git, 8.1 Git Configuration"
    url: https://git-scm.com/book/en/v2/Customizing-Git-Git-Configuration
    kind: book
    note: "The settings behind the options in this lesson, including core.whitespace, diff.algorithm, diff.colorMoved and diff.tool."
---

## A working tree with every change a reviewer meets

A real review is never one clean hunk. It is a reworded sentence, a number inside a comma-separated line, a function that moved without being touched, an alignment change nobody needs to read, a line with trailing blanks, an insertion among lines that all look alike, and a renamed file — all at once, and `git diff` shows them with the same six-character prefix.

Build exactly that working tree. The dates and the identity are fixed, so every hash below is the one you will see.

```console runnable
$ mkdir -p ~/lab/inspecting-history/review

$ cd ~/lab/inspecting-history/review

$ git init -b main -q

$ git config set --local user.name 'Hillside Bakery'

$ git config set --local user.email bakery@example.com

$ printf '# Yard notes\n\nThe morning delivery leaves the yard at six and reaches the market by seven.\nReturns are counted on arrival and logged by the duty baker.\n' > notes.md

$ printf 'def load_orders(path):\n    with open(path) as fh:\n        return [line.strip() for line in fh]\n\n\ndef total_loaves(orders):\n    return sum(int(o.split()[1]) for o in orders)\n\n\ndef report(orders):\n    return f"{len(orders)} lines, {total_loaves(orders)} loaves"\n' > handlers.py

$ printf 'from handlers import load_orders, report\n\n\ndef main(path):\n    print(report(load_orders(path)))\n' > report.py

$ printf 'def pending(orders):\n    return [o for o in orders if not o.endswith("done")]\n' > queue.py

$ printf 'host = yard.example.com\nport = 8080\nretries = 3\n' > settings.conf

$ git add .

$ GIT_AUTHOR_DATE='2026-09-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' git commit -q -m 'Add the yard notes and the order handlers'

$ printf 'item,price,origin\nsourdough,3.20,yard\nrye,2.80,yard\n' > prices.csv

$ printf 'Sourdough\n  2 kg\nRye\n  2 kg\nOlive\n  2 kg\n' > menu.txt

$ printf 'order received\norder packed\norder received\norder packed\norder received\norder packed\n' > expected-events.txt

$ git add .

$ GIT_AUTHOR_DATE='2026-09-02T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-02T07:00:00+00:00' git commit -q -m 'Record the price list and the weekday menu'

$ git log --oneline
708791b Record the price list and the weekday menu
f0e6d18 Add the yard notes and the order handlers
```

Two commits, `f0e6d18` and `708791b`, and six files. Now make the edits a reviewer would be asked to look at: a rename staged in the index, and seven unstaged changes in the working tree.

```console runnable
$ git mv report.py summary.py

$ printf 'from handlers import load_orders, report\n\n\ndef main(path):\n    print(report(load_orders(path)), flush=True)\n' > summary.py

$ git add summary.py

$ printf '# Yard notes\n\nThe morning delivery leaves the yard at five and reaches the market by seven.\nReturns are counted on arrival and signed off by the duty baker.\n' > notes.md

$ printf 'item,price,origin\nsourdough,3.40,yard\nrye,2.80,yard\n' > prices.csv

$ printf 'def load_orders(path):\n    with open(path) as fh:\n        return [line.strip() for line in fh]\n\n\ndef report(orders):\n    return f"{len(orders)} lines, {total_loaves(orders)} loaves"\n\n\ndef total_loaves(orders):\n    return sum(int(o.split()[1]) for o in orders)\n' > handlers.py

$ printf 'Sourdough\n  2 kg\nSpelt\n  2 kg\nRye\n  2 kg\nOlive\n  2 kg\n' > menu.txt

$ printf 'order received\norder packed\norder received\norder held\norder received\norder packed\norder received\norder packed\n' > expected-events.txt

$ printf 'host  =  yard.example.com\nport = 8080\n\nretries = 3  \n' > settings.conf

$ printf 'def pending(orders):\n    return [o for o in orders if not o.endswith("done")]\n\n\ndef pending_count(orders):  \n    return len(pending(orders))\n' > queue.py

$ git status --short
 M expected-events.txt
 M handlers.py
 M menu.txt
 M notes.md
 M prices.csv
 M queue.py
 M settings.conf
R  report.py -> summary.py
```

`git status --short` prints two columns: the index on the left, the working tree on the right. Seven paths show ` M` — a space for *nothing staged*, an `M` for *modified in the working tree*. One shows `R ` — the rename is in the index and the working tree agrees with it. That split is the first thing to get right, because `git diff` with no arguments does not show you the rename at all.

## Three diffs, and which one the question means

```console runnable
$ git diff --stat
 expected-events.txt | 2 ++
 handlers.py         | 8 ++++----
 menu.txt            | 2 ++
 notes.md            | 4 ++--
 prices.csv          | 2 +-
 queue.py            | 4 ++++
 settings.conf       | 5 +++--
 7 files changed, 18 insertions(+), 9 deletions(-)

$ git diff --cached --stat
 report.py => summary.py | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git diff HEAD --stat
 expected-events.txt     | 2 ++
 handlers.py             | 8 ++++----
 menu.txt                | 2 ++
 notes.md                | 4 ++--
 prices.csv              | 2 +-
 queue.py                | 4 ++++
 settings.conf           | 5 +++--
 report.py => summary.py | 2 +-
 8 files changed, 19 insertions(+), 10 deletions(-)

$ git diff --numstat
2	0	expected-events.txt
4	4	handlers.py
2	0	menu.txt
2	2	notes.md
1	1	prices.csv
4	0	queue.py
3	2	settings.conf

$ git diff --shortstat
 7 files changed, 18 insertions(+), 9 deletions(-)

$ git diff --staged --shortstat
 1 file changed, 1 insertion(+), 1 deletion(-)
```

Three scopes, three answers:

- `git diff` compares the **working tree against the index**: the seven files you just edited, and not the rename, which is already staged.
- `git diff --cached` compares the **index against `HEAD`**: only the rename. `--staged` is a synonym, spelled for people who find *cached* obscure; the last command proves they are the same option.
- `git diff HEAD` compares the **working tree against `HEAD`**: all eight paths, which is what *what have you changed since the last commit* actually means.

The totals differ accordingly: 18 insertions against the index, one more (19) against `HEAD`, because the staged rename carries one changed line of its own. Notice where the rename appears in `git diff HEAD --stat` — last, not in alphabetical place with the others.

The three summary forms answer three different needs:

- `--stat` is for humans. The `|` column is the number of changed lines and the `+`/`-` bar is scaled to the width of the terminal, so it is a picture, not data.
- `--numstat` is for scripts: added, removed, path, separated by tabs, with no scaling and no truncation of long paths. A binary file reports `-` for both counts.
- `--shortstat` is the single line at the bottom of `--stat`, on its own.

`--stat` also takes a width, as in `--stat=200`, when the bar is being squeezed by a narrow terminal, and `--name-only` or `--name-status` answer the smaller question of which paths changed.

## Words instead of lines

A diff is line-based, so changing one word costs two whole lines and the reviewer has to find the difference by eye.

```console runnable
$ git diff -- notes.md
diff --git a/notes.md b/notes.md
index 95046a1..9dacd17 100644
--- a/notes.md
+++ b/notes.md
@@ -1,4 +1,4 @@
 # Yard notes
 
-The morning delivery leaves the yard at six and reaches the market by seven.
-Returns are counted on arrival and logged by the duty baker.
+The morning delivery leaves the yard at five and reaches the market by seven.
+Returns are counted on arrival and signed off by the duty baker.

$ git diff --word-diff -- notes.md
diff --git a/notes.md b/notes.md
index 95046a1..9dacd17 100644
--- a/notes.md
+++ b/notes.md
@@ -1,4 +1,4 @@
# Yard notes

The morning delivery leaves the yard at [-six-]{+five+} and reaches the market by seven.
Returns are counted on arrival and [-logged-]{+signed off+} by the duty baker.

$ git diff --word-diff=porcelain -- notes.md
diff --git a/notes.md b/notes.md
index 95046a1..9dacd17 100644
--- a/notes.md
+++ b/notes.md
@@ -1,4 +1,4 @@
 # Yard notes
~
 
~
 The morning delivery leaves the yard at 
-six
+five
  and reaches the market by seven.
~
 Returns are counted on arrival and 
-logged
+signed off
  by the duty baker.
~

$ git diff --word-diff -- prices.csv
diff --git a/prices.csv b/prices.csv
index 2ab0cf2..1607c1f 100644
--- a/prices.csv
+++ b/prices.csv
@@ -1,3 +1,3 @@
item,price,origin
[-sourdough,3.20,yard-]{+sourdough,3.40,yard+}
rye,2.80,yard

$ git diff --word-diff --word-diff-regex='[^,]+' -- prices.csv
diff --git a/prices.csv b/prices.csv
index 2ab0cf2..1607c1f 100644
--- a/prices.csv
+++ b/prices.csv
@@ -1,3 +1,3 @@
item,price,origin
sourdough,[-3.20-]{+3.40+},yard
rye,2.80,yard
```

`--word-diff` reprints the hunk **once** instead of twice, with `[-removed-]` and `{+added+}` markers around the words that actually changed. The markers are plain ASCII, so a word diff survives being pasted into a review comment or an email. Note what happened to the context lines: in word-diff mode they lose the leading space that marks context in a normal diff, because the markers now carry that information.

`--word-diff=porcelain` is the same analysis laid out for a machine: one word-chunk per line, prefixed `-`, `+` or a space, with `~` standing for the end of a line. It is verbose to read and trivial to parse, which is the trade it is making. The other two modes are `color`, which drops the brackets and marks the words by colour alone, and `none`, which turns word diffing off again.

The default idea of a word is *runs of non-whitespace*, and that is why the `prices.csv` row comes out as one enormous word: `sourdough,3.40,yard` contains no spaces. `--word-diff-regex` replaces the definition — `[^,]+` means *a word is any run of characters that are not commas* — and the same diff narrows to the one field that changed. Give the regex the whole token you want compared, not the separator.

Typing that regex on every run is a mistake waiting to happen; a word regex belongs in a `diff` driver, attached to a file pattern in `.gitattributes`, so `git diff` uses it automatically for every CSV in the repository. That is the subject of [[attributes-and-portability]].

## The whitespace you did not mean to review

Three edits went into `settings.conf`: the spacing around the first `=` changed, a blank line appeared before the last line, and the last line gained two trailing spaces. None of them changes what the file means.

```console runnable
$ git diff -- settings.conf
diff --git a/settings.conf b/settings.conf
index 46144a9..7d5e7db 100644
--- a/settings.conf
+++ b/settings.conf
@@ -1,3 +1,4 @@
-host = yard.example.com
+host  =  yard.example.com
 port = 8080
-retries = 3
+
+retries = 3  

$ git diff -w -- settings.conf
diff --git a/settings.conf b/settings.conf
index 46144a9..7d5e7db 100644
--- a/settings.conf
+++ b/settings.conf
@@ -1,3 +1,4 @@
 host  =  yard.example.com
 port = 8080
+
 retries = 3  

$ git diff -w --ignore-blank-lines -- settings.conf

$ git diff --ignore-space-at-eol -- settings.conf
diff --git a/settings.conf b/settings.conf
index 46144a9..7d5e7db 100644
--- a/settings.conf
+++ b/settings.conf
@@ -1,3 +1,4 @@
-host = yard.example.com
+host  =  yard.example.com
 port = 8080
+
 retries = 3  
```

- `-w` (long form `--ignore-all-space`) ignores whitespace **entirely** when comparing lines. The reindented `host` line becomes a context line, and so does `retries`, trailing blanks and all. The added blank line survives, because it is not a whitespace change inside a line — it is a whole line that was not there before.
- `--ignore-blank-lines` is the option for that last case. Together with `-w` the diff is **empty**, which is the honest answer: nothing in this file changed except its typography.
- `--ignore-space-at-eol` is the narrow one. It forgives only whitespace at the end of a line, so `retries` is context, while the respaced `host` line is still a change. Between the two sits `-b` (`--ignore-space-change`), which treats any run of whitespace as equivalent to any other but still notices whitespace appearing where there was none.

Two warnings. First, these options change what you are reviewing, not what you are committing: the trailing spaces are still there after `git diff -w` says nothing. Second, `-w` is wrong for files where whitespace *is* the content — Python indentation, Makefile tabs, YAML nesting, a fixture whose expected output is byte-exact. Reach for `--ignore-space-at-eol` first, which is almost always safe, and for `-w` only when you already know the change was a reformat.

## A rename is a score, not a fact

```console runnable
$ git diff --cached --summary
 rename report.py => summary.py (54%)

$ git diff --cached --raw
:100644 100644 3d7aade 78dbcfe R054	report.py	summary.py

$ git diff --cached --no-renames --stat
 report.py  | 5 -----
 summary.py | 5 +++++
 2 files changed, 5 insertions(+), 5 deletions(-)

$ git diff --cached --find-renames=60% --stat
 report.py  | 5 -----
 summary.py | 5 +++++
 2 files changed, 5 insertions(+), 5 deletions(-)
```

`git diff` does not record renames; it **detects** them. The pairing of a deleted path with an added path is the output of a similarity calculation, and `--summary` prints the score it arrived at: `54%`. In `--raw` the same number is the `R054` in the status column.

Rename detection is on by default and its threshold is 50%, which `report.py` cleared by four points. Both of the other commands take that away:

- `--no-renames` switches detection off, and the single renamed file becomes a 5-line delete and a 5-line create — twice the diff, for a change of one line.
- `--find-renames=60%` keeps detection on but raises the bar above the score, with the same result. The short spelling is `-M60%`, and `-C` / `--find-copies` runs the same machinery for copies.

That is worth sitting with, because the same score decides things elsewhere: `git log --follow`, earlier in this module, walks through the rename only while detection reports it, and `git blame -M` has its own threshold. A file that was renamed **and** heavily rewritten in one commit is not a rename as far as Git is concerned, and the fix is to make the rename its own commit. On a very large change set, detection gives up entirely once the number of candidate paths passes `diff.renameLimit`, and then Git says so on standard error.

## Three algorithms, and the file where they disagree

`--diff-algorithm` chooses how the removed and added lines are paired up. The default is `myers`, and since Git 2.14 it runs with an indentation heuristic (`diff.indentHeuristic`, on unless you turn it off) that shifts hunk boundaries to the places a person would have chosen.

```console runnable
$ git diff -- menu.txt
diff --git a/menu.txt b/menu.txt
index 2eff3bb..ec3e909 100644
--- a/menu.txt
+++ b/menu.txt
@@ -1,5 +1,7 @@
 Sourdough
   2 kg
+Spelt
+  2 kg
 Rye
   2 kg
 Olive

$ git diff --diff-algorithm=patience -- menu.txt
diff --git a/menu.txt b/menu.txt
index 2eff3bb..ec3e909 100644
--- a/menu.txt
+++ b/menu.txt
@@ -1,5 +1,7 @@
 Sourdough
   2 kg
+Spelt
+  2 kg
 Rye
   2 kg
 Olive

$ git diff --diff-algorithm=histogram -- menu.txt
diff --git a/menu.txt b/menu.txt
index 2eff3bb..ec3e909 100644
--- a/menu.txt
+++ b/menu.txt
@@ -1,5 +1,7 @@
 Sourdough
   2 kg
+Spelt
+  2 kg
 Rye
   2 kg
 Olive

$ git diff -- expected-events.txt
diff --git a/expected-events.txt b/expected-events.txt
index 6c53293..afc3fe3 100644
--- a/expected-events.txt
+++ b/expected-events.txt
@@ -1,6 +1,8 @@
 order received
 order packed
 order received
+order held
+order received
 order packed
 order received
 order packed

$ git diff --diff-algorithm=patience -- expected-events.txt
diff --git a/expected-events.txt b/expected-events.txt
index 6c53293..afc3fe3 100644
--- a/expected-events.txt
+++ b/expected-events.txt
@@ -1,6 +1,8 @@
 order received
 order packed
 order received
+order held
+order received
 order packed
 order received
 order packed

$ git diff --diff-algorithm=histogram -- expected-events.txt
diff --git a/expected-events.txt b/expected-events.txt
index 6c53293..afc3fe3 100644
--- a/expected-events.txt
+++ b/expected-events.txt
@@ -1,5 +1,7 @@
-order received
-order packed
+order received
+order packed
+order received
+order held
 order received
 order packed
 order received

$ git config set diff.algorithm histogram

$ git diff --shortstat -- expected-events.txt
 1 file changed, 4 insertions(+), 2 deletions(-)

$ git config unset diff.algorithm
```

Read that honestly. On `menu.txt` — an ordinary insertion of two lines into a file of distinct lines — `patience` and `histogram` produce **byte-identical** hunks to the default. The classic argument for `patience`, that it stops a diff from pairing up the wrong closing brace, is mostly an argument against a Myers diff from before the indent heuristic existed.

Where the three do diverge is a file whose lines repeat, and `expected-events.txt` is one: the same two events, three times over. There the default and `patience` agree on the smallest possible hunk, two added lines, while `histogram` splits the file earlier and reports four insertions and two deletions for the same edit — a bigger diff, not a better one. Different is not improved.

So treat the option as a tool for one job: when a specific diff is unreadable, try the other two and keep whichever you can review. `diff.algorithm` makes a choice permanent, which the `--shortstat` above confirms is really in effect, and `git config unset` puts it back. For the opposite complaint — a hunk whose boundaries land one line off — `--indent-heuristic` and `--no-indent-heuristic` are the switches to reach for, not the algorithm.

## Two questions answered by an exit status

Two of the review questions have no useful output at all, only a yes or no.

```console runnable
$ git diff --check; echo "status $?"
queue.py:5: trailing whitespace.
+def pending_count(orders):  
settings.conf:4: trailing whitespace.
+retries = 3  
status 2

$ git diff --cached --check; echo "status $?"
status 0

$ git diff --quiet; echo "status $?"
status 1

$ git diff --quiet -- menu.txt handlers.py; echo "status $?"
status 1

$ git diff --cached --quiet -- notes.md; echo "status $?"
status 0
```

`git diff --check` looks at the **added** lines and reports the whitespace errors in them, two lines per complaint: the location and the offending line. Both complaints here are `trailing whitespace`, one in a file you edited deliberately and one in a configuration file you did not mean to touch. The rules come from `core.whitespace`, which by default catches a line ending in whitespace (`blank-at-eol`), a blank line at the end of a file (`blank-at-eof`) and a space immediately before a tab (`space-before-tab`); the same rules are the ones `git apply` enforces when a patch arrives. The exit status is **2** when it found something, which is what makes it usable in a pre-commit hook — `git diff --cached --check` over the staged change prints nothing and exits 0, and a hook that runs it refuses exactly the commits that would carry whitespace damage. Hooks are the subject of [[hooks-and-policy]].

`--quiet` asks the other question: *is there any difference at all?* It prints nothing and reports through the status — 1 for *yes, something differs*, 0 for *nothing differs*. It implies `--exit-code`, which keeps the output and changes only the status. The last two runs show how useful the pathspec is here: `menu.txt handlers.py` differ, so the status is 1, while `notes.md` has nothing **staged**, so `--cached --quiet` on it exits 0 even though the file is edited in the working tree.

Both are written for scripts, so remember that a non-zero status will stop a shell running under `set -e`. Guard them: `git diff --quiet || echo changed`.

## The block that only moved

The last change in `handlers.py` is the one that wastes the most review time: a function was moved below its caller and not edited at all.

```console runnable
$ git diff -- handlers.py
diff --git a/handlers.py b/handlers.py
index f335963..ee685e1 100644
--- a/handlers.py
+++ b/handlers.py
@@ -3,9 +3,9 @@ def load_orders(path):
         return [line.strip() for line in fh]
 
 
-def total_loaves(orders):
-    return sum(int(o.split()[1]) for o in orders)
-
-
 def report(orders):
     return f"{len(orders)} lines, {total_loaves(orders)} loaves"
+
+
+def total_loaves(orders):
+    return sum(int(o.split()[1]) for o in orders)

$ git diff --color=always -- handlers.py | sed -E "s/\x1b\[([0-9;]*)m/<\1>/g"
<1>diff --git a/handlers.py b/handlers.py<>
<1>index f335963..ee685e1 100644<>
<1>--- a/handlers.py<>
<1>+++ b/handlers.py<>
<36>@@ -3,9 +3,9 @@<> <>def load_orders(path):<>
         return [line.strip() for line in fh]<>
 <>
 <>
<31>-def total_loaves(orders):<>
<31>-    return sum(int(o.split()[1]) for o in orders)<>
<31>-<>
<31>-<>
 def report(orders):<>
     return f"{len(orders)} lines, {total_loaves(orders)} loaves"<>
<32>+<>
<32>+<>
<32>+<><32>def total_loaves(orders):<>
<32>+<><32>    return sum(int(o.split()[1]) for o in orders)<>

$ git diff --color-moved=zebra --color=always -- handlers.py | sed -E "s/\x1b\[([0-9;]*)m/<\1>/g"
<1>diff --git a/handlers.py b/handlers.py<>
<1>index f335963..ee685e1 100644<>
<1>--- a/handlers.py<>
<1>+++ b/handlers.py<>
<36>@@ -3,9 +3,9 @@<> <>def load_orders(path):<>
         return [line.strip() for line in fh]<>
 <>
 <>
<1;35>-def total_loaves(orders):<>
<1;35>-    return sum(int(o.split()[1]) for o in orders)<>
<31>-<>
<31>-<>
 def report(orders):<>
     return f"{len(orders)} lines, {total_loaves(orders)} loaves"<>
<32>+<>
<32>+<>
<1;36>+<><1;36>def total_loaves(orders):<>
<1;36>+<><1;36>    return sum(int(o.split()[1]) for o in orders)<>

$ git diff --color-moved=plain --color=always -- handlers.py | sed -E "s/\x1b\[([0-9;]*)m/<\1>/g"
<1>diff --git a/handlers.py b/handlers.py<>
<1>index f335963..ee685e1 100644<>
<1>--- a/handlers.py<>
<1>+++ b/handlers.py<>
<36>@@ -3,9 +3,9 @@<> <>def load_orders(path):<>
         return [line.strip() for line in fh]<>
 <>
 <>
<1;35>-def total_loaves(orders):<>
<1;35>-    return sum(int(o.split()[1]) for o in orders)<>
<1;35>-<>
<1;35>-<>
 def report(orders):<>
     return f"{len(orders)} lines, {total_loaves(orders)} loaves"<>
<1;36>+<>
<1;36>+<>
<1;36>+<><1;36>def total_loaves(orders):<>
<1;36>+<><1;36>    return sum(int(o.split()[1]) for o in orders)<>

$ git diff --color-moved=blocks --color=always -- handlers.py | sed -E "s/\x1b\[([0-9;]*)m/<\1>/g"
<1>diff --git a/handlers.py b/handlers.py<>
<1>index f335963..ee685e1 100644<>
<1>--- a/handlers.py<>
<1>+++ b/handlers.py<>
<36>@@ -3,9 +3,9 @@<> <>def load_orders(path):<>
         return [line.strip() for line in fh]<>
 <>
 <>
<1;35>-def total_loaves(orders):<>
<1;35>-    return sum(int(o.split()[1]) for o in orders)<>
<31>-<>
<31>-<>
 def report(orders):<>
     return f"{len(orders)} lines, {total_loaves(orders)} loaves"<>
<32>+<>
<32>+<>
<1;36>+<><1;36>def total_loaves(orders):<>
<1;36>+<><1;36>    return sum(int(o.split()[1]) for o in orders)<>
```

A page cannot show colour, so every coloured run above is piped through a `sed` that turns each escape sequence into the parameters it carried. Read `<31>` as *start red*, `<32>` green, `<36>` cyan, `<1>` bold, `<1;35>` bold magenta, `<1;36>` bold cyan, and `<>` as *reset*. That is also a genuinely useful trick on its own: `--color=always` keeps the colour when the output is not a terminal, and a filter like this one tells you what Git decided rather than what your eyes think they see.

In the plain colour run every removed line is red and every added line green, so a moved function looks exactly like a deleted one plus an invented one. `--color-moved=zebra` compares the removed and added blocks and paints the ones that match as moved: bold magenta where the block came from, bold cyan where it went. The two blank lines stay ordinary red and green, and that is the point of zebra — it only marks **blocks** of at least 20 alphanumeric characters, and two blank lines are not a block. When several blocks move, zebra alternates between two colours so you can see where one ends and the next begins.

The other modes trade that precision away. `--color-moved=plain` marks *any* line that was added in one place and removed in another, which is why the blank lines go bold too: individually they do match something. `--color-moved=blocks` uses the same block detection as zebra but one colour pair, so adjacent blocks cannot be told apart — identical to the zebra output here, because there is only one block. `dimmed-zebra` dims the middle of long moved blocks and keeps their borders bright. `diff.colorMoved` makes a mode the default; `--color-moved-ws=allow-indentation-change` is the companion to reach for when the move also changed the indentation, which is what happens when code moves into or out of a loop.

## A difftool that prints

`git difftool` runs the same comparison as `git diff` and hands each pair of versions to an external program. It writes the two sides to temporary files and passes their paths in environment variables: `$LOCAL` for the left side, `$REMOTE` for the right, `$MERGED` for the path in the repository, and `$BASE` where there is a merge base. A graphical tool is no use in this sandbox and the temporary paths change on every run, so configure a tool that prints a unified diff with labels taken from `$MERGED`.

```console runnable
$ git config set difftool.labdiff.cmd 'diff -u --label a/$MERGED --label b/$MERGED "$LOCAL" "$REMOTE"'

$ git config set diff.tool labdiff

$ git difftool --no-prompt -- notes.md; echo "status $?"
--- a/notes.md
+++ b/notes.md
@@ -1,4 +1,4 @@
 # Yard notes
 
-The morning delivery leaves the yard at six and reaches the market by seven.
-Returns are counted on arrival and logged by the duty baker.
+The morning delivery leaves the yard at five and reaches the market by seven.
+Returns are counted on arrival and signed off by the duty baker.
status 0

$ git difftool --no-prompt --cached
--- a/report.py
+++ b/report.py
@@ -2,4 +2,4 @@
 
 
 def main(path):
-    print(report(load_orders(path)))
+    print(report(load_orders(path)), flush=True)

$ git difftool --no-prompt --trust-exit-code -- notes.md; echo "status $?"
--- a/notes.md
+++ b/notes.md
@@ -1,4 +1,4 @@
 # Yard notes
 
-The morning delivery leaves the yard at six and reaches the market by seven.
-Returns are counted on arrival and logged by the duty baker.
+The morning delivery leaves the yard at five and reaches the market by seven.
+Returns are counted on arrival and signed off by the duty baker.
fatal: external diff died, stopping at notes.md
status 128

$ git config set difftool.labdiff.cmd 'diff -u --label a/$MERGED --label b/$MERGED "$LOCAL" "$REMOTE" || true'

$ git difftool --no-prompt --trust-exit-code -- notes.md; echo "status $?"
--- a/notes.md
+++ b/notes.md
@@ -1,4 +1,4 @@
 # Yard notes
 
-The morning delivery leaves the yard at six and reaches the market by seven.
-Returns are counted on arrival and logged by the duty baker.
+The morning delivery leaves the yard at five and reaches the market by seven.
+Returns are counted on arrival and signed off by the duty baker.
status 0

$ git config get difftool.labdiff.cmd
diff -u --label a/$MERGED --label b/$MERGED "$LOCAL" "$REMOTE" || true
```

The first run reproduces `git diff -- notes.md` with stable labels, which is the point: a tool defined this way is reproducible, and a tool that printed `$LOCAL` and `$REMOTE` would show two different temporary paths every time.

The second run uses `--cached`, and shows something easy to misread. The staged change is the rename, and both labels say `report.py` — `$MERGED` holds **one** path, and for a rename the tool is handed the old one, while the content on the right is the new file. If a tool needs both names, read them from `git diff --cached --raw` instead.

The third run explains the `|| true` that the fourth adds. By default `git difftool` ignores the status its tool returns, which is why `diff` exiting 1 for *the files differ* does nothing. `--trust-exit-code` (or `difftool.trustExitCode`) turns that status into Git's own, and then the ordinary exit 1 becomes `fatal: external diff died, stopping at notes.md` and a status of 128 — the message is about the status, not about the diff, which printed perfectly. Appending `|| true` makes the tool report success, and the same run exits 0.

Two more options worth knowing: `--no-prompt` is what skips the *launch tool for this file?* question that would otherwise appear once per path, `-d` compares whole trees in one invocation instead of a file at a time, and `--tool-help` lists the tools your Git knows how to configure. The same machinery backs `git mergetool` for conflicts, in [[branches-and-merging]].

```quiz
id: diff-scope-rename-missing
question: A rename is staged and seven files are edited in the working tree. Why does plain git diff show no rename?
options:
  - "Because git diff never reports renames, only git log --follow does"
  - text: "Because git diff compares the working tree with the index, and the rename is already in the index"
    correct: true
  - "Because a rename needs --find-renames before any command will report it"
  - "Because the renamed file has no unstaged changes, so it is skipped everywhere"
explain: "Three scopes: git diff is working tree against index, git diff --cached is index against HEAD, git diff HEAD is working tree against HEAD. The staged rename appears in the last two and not in the first."
```

```quiz
id: diff-word-regex-csv
question: A one-field change in a comma-separated line still shows the whole line as one replaced word under --word-diff. What fixes it?
options:
  - text: "--word-diff-regex='[^,]+', because the default word is a run of non-whitespace characters"
    correct: true
  - "--word-diff=porcelain, because the plain mode cannot split a line"
  - "-w, because the commas are being treated as whitespace"
  - "--diff-algorithm=patience, because the pairing of the line is wrong"
explain: "Words default to runs of non-whitespace, and a CSV row has no spaces. The regex names what counts as a word; put it in a .gitattributes diff driver so it applies to every file of that type."
```

```quiz
id: diff-rename-threshold
question: git diff --cached --summary reports a rename at 54%. What does --find-renames=60% do to the same diff?
options:
  - "Nothing, because the option only matters with --no-renames"
  - "It reports the rename and adds a warning that the score is low"
  - text: "It reports a delete and a create, because the score is below the threshold it was given"
    correct: true
  - "It raises an error, because the threshold is higher than the score"
explain: "Rename detection is a similarity score compared against a threshold, 50% by default. Above the threshold you get a rename, below it a delete plus a create. --no-renames skips the comparison altogether."
```

```quiz
id: diff-check-status
question: What makes git diff --cached --check the right command for a pre-commit hook?
options:
  - "It rewrites the staged lines to remove the whitespace errors"
  - text: "It inspects the lines about to be committed and exits 2 when it finds whitespace errors, so the hook can refuse the commit"
    correct: true
  - "It exits 1 whenever anything at all is staged, which is what a hook needs"
  - "It is the only command that reads core.whitespace"
explain: "--check reports whitespace errors in added lines and exits 2 when there are any. Pointing it at --cached checks what the commit will contain rather than what the working tree happens to hold; --quiet is the option that answers is there any difference with 1 or 0."
```

```quiz
id: diff-color-moved-blanks
question: Under --color-moved=zebra a moved function is marked as moved but the two blank lines around it stay ordinary red and green. Why?
options:
  - "Because blank lines are always ignored by git diff"
  - text: "Because zebra marks blocks of at least 20 alphanumeric characters, and blank lines do not make a block"
    correct: true
  - "Because the blank lines were edited as well as moved"
  - "Because zebra only marks the first and last line of a moved block"
explain: "zebra uses block detection: at least 20 alphanumeric characters, so short or empty runs are left alone. --color-moved=plain has no such rule and marks any line that was added in one place and removed in another, blank lines included."
```

```mistakes
- mistake: "Running git diff before a commit and concluding nothing is staged wrong."
  fix: "git diff hides everything already in the index. Use git diff --cached for what the commit will contain, or git diff HEAD for both at once."
- mistake: "Reading the + and - bars of --stat as line counts."
  fix: "The bar is scaled to the terminal width. The number before it is the count of changed lines; --numstat gives added and removed separately, unscaled, for anything that has to be parsed."
- mistake: "Reviewing a reworded paragraph line by line."
  fix: "--word-diff prints the hunk once with [-old-]{+new+} markers. For a file with no spaces in it, such as a CSV row, add --word-diff-regex to say what a word is."
- mistake: "Adding -w to every diff because it makes them shorter."
  fix: "-w also hides real changes in files where whitespace is the content: Python, Makefiles, YAML, byte-exact fixtures. --ignore-space-at-eol is the safe default; keep -w for diffs you already know are reformats."
- mistake: "Believing a diff that shows no rename means no rename happened."
  fix: "Detection is a similarity score against a threshold. --summary prints the score, --no-renames and --find-renames=<n>% move the bar, and a rename combined with a rewrite will not score high enough. Rename in its own commit."
- mistake: "Switching to --diff-algorithm=patience as a general improvement."
  fix: "On ordinary edits patience, histogram and the default produce identical hunks, because the indent heuristic already picks the boundaries. Try the others on the one diff that is unreadable, and compare before keeping the change."
- mistake: "Using git diff --check or --quiet in a script under set -e without a guard."
  fix: "Both report through the exit status, 2 and 1 respectively, so the shell will stop. Write git diff --quiet || echo changed, or test the status explicitly."
- mistake: "Configuring difftool.<tool>.cmd with $LOCAL and $REMOTE in the labels."
  fix: "Those are temporary paths that change every run. Label with $MERGED, which is the path in the repository, and remember a rename gives you only the old name."
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own copy of the review repository, with the same fixed dates and the same staged rename, so every listing and every count below is the one you will see.

```task
id: review-split-the-scopes
title: Report the three scopes separately
goal: |
  The button below creates `~/lab/inspecting-history/review-scopes`: two commits, a staged rename of `report.py` to `summary.py`, and seven files edited in the working tree.

  Write three files, none of them committed:

  - `unstaged.txt` — the paths with unstaged changes, one per line, in the order Git reports them
  - `staged.txt` — the paths with staged changes, one per line
  - `counts.txt` — one line, the machine-readable added and removed counts for `notes.md` against the index, exactly as Git prints them

  Use the summary options rather than counting the diff by hand.
setup: |
  REVIEW_DIR=/home/learner/lab/inspecting-history/review-scopes
  @include shared/review-start.sh
hints:
  - 'One option prints paths and nothing else, and the three scopes are plain, --cached and HEAD.'
  - 'The staged change is the rename, so the staged listing is one path: the new name.'
  - 'Added, removed, path, separated by tabs, is --numstat.'
checks:
  - name: unstaged.txt lists the seven edited paths
    run: cd /home/learner/lab/inspecting-history/review-scopes && cat unstaged.txt
    expect: |
      expected-events.txt
      handlers.py
      menu.txt
      notes.md
      prices.csv
      queue.py
      settings.conf
  - name: staged.txt names the renamed file
    run: cd /home/learner/lab/inspecting-history/review-scopes && cat staged.txt
    expect: |
      summary.py
  - name: counts.txt holds the numstat line for notes.md
    run: cd /home/learner/lab/inspecting-history/review-scopes && cut -f1,2 counts.txt | tr '\t' ' '
    expect: |
      2 2
  - name: The three files exist, nothing was committed and the rename is still staged
    run: cd /home/learner/lab/inspecting-history/review-scopes && ls -1 counts.txt staged.txt unstaged.txt && git rev-list --count HEAD && git diff --cached --summary | sed 's/^ //'
    expect: |
      counts.txt
      staged.txt
      unstaged.txt
      2
      rename report.py => summary.py (54%)
solution: |
  cd /home/learner/lab/inspecting-history/review-scopes
  git diff --name-only > unstaged.txt
  git diff --cached --name-only > staged.txt
  git diff --numstat -- notes.md > counts.txt
  cat unstaged.txt
  cat staged.txt
  cat counts.txt
```

```task
id: review-whitespace-only
title: Prove one file changed only its typography
goal: |
  In `~/lab/inspecting-history/review-ws`, `settings.conf` has three edits: respaced `=` signs, an added blank line, and two trailing spaces.

  Answer two questions and write the answers down:

  - `meaningful.txt` — the output of a diff of `settings.conf` that ignores every whitespace difference, including the blank line. If nothing is left, the file is empty.
  - `offenders.txt` — the two locations Git reports as whitespace errors across the whole unstaged change, one per line, as `path:line` and nothing else.

  Do not edit `settings.conf`, and do not commit anything.
setup: |
  REVIEW_DIR=/home/learner/lab/inspecting-history/review-ws
  @include shared/review-start.sh
hints:
  - 'Two options are needed for the first file: one for whitespace inside lines, one for lines that are only whitespace.'
  - 'The whitespace report is git diff --check, and it prints two lines per complaint.'
  - 'The location lines are the ones that contain "trailing whitespace"; cut at the second colon.'
checks:
  - name: meaningful.txt is empty, because nothing but whitespace changed
    run: cd /home/learner/lab/inspecting-history/review-ws && wc -c < meaningful.txt
    expect: |
      0
  - name: offenders.txt names the two locations
    run: cd /home/learner/lab/inspecting-history/review-ws && cat offenders.txt
    expect: |
      queue.py:5
      settings.conf:4
  - name: Both files exist, settings.conf still has its trailing spaces and is still modified
    run: cd /home/learner/lab/inspecting-history/review-ws && ls -1 meaningful.txt offenders.txt && git diff --numstat -- settings.conf | cut -f1,2 | tr '\t' ' ' && sed -n '4p' settings.conf | cat -e
    expect: |
      meaningful.txt
      offenders.txt
      3 2
      retries = 3  $
solution: |
  cd /home/learner/lab/inspecting-history/review-ws
  git diff -w --ignore-blank-lines -- settings.conf > meaningful.txt
  git diff --check
  git diff --check | grep 'trailing whitespace' | cut -d: -f1,2 > offenders.txt
  wc -c < meaningful.txt
  cat offenders.txt
```

```task
id: review-rename-threshold
title: Find the threshold that loses the rename
goal: |
  In `~/lab/inspecting-history/review-rename`, `report.py` is staged as a rename to `summary.py`.

  Write two files:

  - `score.txt` — one line: the similarity percentage Git assigned to the pair, digits only and no percent sign, so a score of 72% is written `72`
  - `strict.txt` — the paths the same staged diff reports when rename detection is required to score higher than that, one path per line

  Read the score from Git rather than guessing it, and do not commit anything.
setup: |
  REVIEW_DIR=/home/learner/lab/inspecting-history/review-rename
  @include shared/review-start.sh
hints:
  - 'git diff --cached --raw puts the score in the status column, as R0NN; --summary prints it in brackets.'
  - 'A threshold above the score turns the pair back into a delete and a create.'
  - '--name-only answers the second question once the threshold is set.'
checks:
  - name: score.txt holds the similarity score
    run: cd /home/learner/lab/inspecting-history/review-rename && cat score.txt
    expect: |
      54
  - name: strict.txt shows the pair broken apart
    run: cd /home/learner/lab/inspecting-history/review-rename && cat strict.txt
    expect: |
      report.py
      summary.py
  - name: Both files exist and the default diff still reports one rename
    run: cd /home/learner/lab/inspecting-history/review-rename && ls -1 score.txt strict.txt && git diff --cached --name-only && git rev-list --count HEAD
    expect: |
      score.txt
      strict.txt
      summary.py
      2
solution: |
  cd /home/learner/lab/inspecting-history/review-rename
  git diff --cached --summary
  git diff --cached --summary | sed 's/.*(\([0-9]*\)%)/\1/' > score.txt
  git diff --cached --find-renames=60% --name-only > strict.txt
  cat score.txt
  cat strict.txt
```

```task
id: review-moved-and-algorithms
title: Separate a move from a rewrite, and an algorithm from a default
goal: |
  In `~/lab/inspecting-history/review-moved`, `handlers.py` has a function that moved and `expected-events.txt` is a file of repeated lines.

  Write three files:

  - `moved.txt` — the colour parameters Git used for the moved lines of `handlers.py`, one per line, deduplicated and sorted, when move detection is on in its block-alternating mode. Reveal the escape sequences the way the lesson does and keep only the parameters, so a line reads `1;35`.
  - `default.txt` — the added and removed counts the default algorithm reports for `expected-events.txt`, separated by a single space
  - `histogram.txt` — the same two counts from the histogram algorithm

  Do not commit anything.
setup: |
  REVIEW_DIR=/home/learner/lab/inspecting-history/review-moved
  @include shared/review-start.sh
hints:
  - 'The mode that alternates colours per block is zebra, and --color=always keeps the colour when the output is not a terminal.'
  - 'The lesson filter is sed -E "s/\x1b\[([0-9;]*)m/<\1>/g"; grep for the two bold codes and pipe through sort -u.'
  - 'The two counts are the first two fields of --numstat; turn the tab into a space with tr.'
checks:
  - name: moved.txt holds the two moved-line colours
    run: cd /home/learner/lab/inspecting-history/review-moved && cat moved.txt
    expect: |
      1;35
      1;36
  - name: default.txt and histogram.txt disagree about the same edit
    run: cd /home/learner/lab/inspecting-history/review-moved && cat default.txt && cat histogram.txt
    expect: |
      2 0
      4 2
  - name: The three files exist, nothing was committed and handlers.py is still modified
    run: cd /home/learner/lab/inspecting-history/review-moved && ls -1 default.txt histogram.txt moved.txt && git rev-list --count HEAD && git diff --numstat -- handlers.py | cut -f1,2 | tr '\t' ' '
    expect: |
      default.txt
      histogram.txt
      moved.txt
      2
      4 4
solution: |
  cd /home/learner/lab/inspecting-history/review-moved
  git diff --color-moved=zebra --color=always -- handlers.py | sed -E "s/\x1b\[([0-9;]*)m/<\1>/g" | grep -o '1;3[56]' | sort -u > moved.txt
  git diff --numstat -- expected-events.txt | cut -f1,2 | tr '\t' ' ' > default.txt
  git diff --diff-algorithm=histogram --numstat -- expected-events.txt | cut -f1,2 | tr '\t' ' ' > histogram.txt
  cat moved.txt
  cat default.txt
  cat histogram.txt
```
