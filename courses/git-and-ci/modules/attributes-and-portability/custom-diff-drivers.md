---
id: custom-diff-drivers
title: "Custom diff drivers"
summary: "A diff driver changes how Git reads a file when it compares it: which line counts as the start of the thing being changed, and in the strongest form, what the file says at all. This lesson improves the hunk headers of three different formats, writes a function-header pattern for an invented one, and gives Git a program that turns a compressed file into text so that diff, log and grep can all see inside it."
minutes: 75
objectives:
  - "Read the function header in an `@@` line and say which line Git picked"
  - "Point a path at a built-in driver with `diff=<name>`"
  - "Write `diff.<name>.xfuncname` for a format no built-in driver knows"
  - "See a whole function around a change with `git diff -W`, and follow one with `git log -L`"
  - "Make an unreadable file readable with `diff.<name>.textconv`"
  - "Use a textconv from `git log`, `git grep` and `git show`, where it is not automatic"
  - "Cache conversions with `cachetextconv`, and know where the cache lives"
  - "Turn comparison off entirely with the `binary` attribute"
sources:
  - title: "gitattributes(5), generating diff text"
    url: https://git-scm.com/docs/gitattributes#_generating_diff_text
  - title: "git-config(1), diff.<driver>.*"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-diffltdrivergtcommand
  - title: "git-log(1), -L"
    url: https://git-scm.com/docs/git-log#Documentation/git-log.txt--Lltstartgtltendgtltfilegt
resources:
  - title: "gitattributes(5), defining a custom hunk-header"
    url: https://git-scm.com/docs/gitattributes#_defining_a_custom_hunk_header
    kind: reference
    note: "The list of built-in drivers, which is longer than most people expect, and the xfuncname rules."
  - title: "git-diff(1), --textconv and --no-textconv"
    url: https://git-scm.com/docs/git-diff#Documentation/git-diff.txt---textconv
    kind: reference
    note: "Where the conversion is on by default and where it has to be asked for."
  - title: "git-notes(1)"
    url: https://git-scm.com/docs/git-notes
    kind: reference
    note: "What cachetextconv stores its results in, and how to look at or delete them."
---

## The line after the at-signs

Every hunk of a diff begins with a line like `@@ -15,5 +15,5 @@`, and after the second pair of at-signs Git prints a line of context: its guess at the name of the thing the change is inside. That guess is what a diff driver improves.

The default guess is crude and deliberately so: Git walks backwards from the start of the hunk and takes the first line that begins with a letter, an underscore or a dollar sign. For C that is usually a function; for anything indented it is usually wrong.

The lab has four files Git has no idea how to read.

```console runnable
$ git log --oneline
e5183fb The deck oven needs five minutes more
75720a6 Start the yard book

$ git ls-files
oven.py
prices.csv.gz
recipes.md
yard.conf
```

## A built-in driver

```console runnable
$ sed -i "s/^Out on Thursday./Out on Thursday and Sunday./" recipes.md

$ git diff
diff --git a/recipes.md b/recipes.md
index 2c9b1f2..dedb68e 100644
--- a/recipes.md
+++ b/recipes.md
@@ -12,4 +12,4 @@ Stall 2: jam.
 
 ## Compost
 
-Out on Thursday.
+Out on Thursday and Sunday.

$ printf "*.md diff=markdown\n" > .gitattributes

$ git diff
diff --git a/recipes.md b/recipes.md
index 2c9b1f2..dedb68e 100644
--- a/recipes.md
+++ b/recipes.md
@@ -12,4 +12,4 @@ ## Stalls
 
 ## Compost
 
-Out on Thursday.
+Out on Thursday and Sunday.
```

The change is under the heading `## Compost`, and the default guess was the line `Stall 2: jam.` — the nearest line starting with a letter. With `diff=markdown`, the candidates are restricted to headings, and the header becomes `## Stalls`.

`## Stalls` is still not `## Compost`, and that is not a bug. The header names the last matching line **before the hunk starts**, not the section containing the change: the hunk begins at line 12, inside the previous section, and three lines of context carry it into the next one. Read the `@@` line as *where this hunk begins*, and it is always right.

Git ships drivers for around thirty formats — ada, bash, cpp, csharp, css, dts, elixir, fortran, fountain, golang, html, java, kotlin, markdown, matlab, objc, pascal, perl, php, python, ruby, rust, scheme, tex and more — and none of them is switched on by default. A path has to ask, which is one line in `.gitattributes`.

## The driver earns its keep

```console runnable
$ sed -i "s/minutes += 5/minutes += 8/" oven.py

$ git diff -- oven.py
diff --git a/oven.py b/oven.py
index c1223bd..e3f3fea 100644
--- a/oven.py
+++ b/oven.py
@@ -15,5 +15,5 @@ class Oven:
         """Minutes a rack oven needs for this many trays."""
         minutes = 25
         if trays > 6:
-            minutes += 5
+            minutes += 8
         return minutes + trays

$ git log --oneline -L :deck:oven.py
fatal: -L parameter 'deck' starting at line 1: no match

$ printf "*.py diff=python\n" >> .gitattributes

$ git diff -- oven.py
diff --git a/oven.py b/oven.py
index c1223bd..e3f3fea 100644
--- a/oven.py
+++ b/oven.py
@@ -15,5 +15,5 @@ def rack(self, trays):
         """Minutes a rack oven needs for this many trays."""
         minutes = 25
         if trays > 6:
-            minutes += 5
+            minutes += 8
         return minutes + trays
```

The change is inside a method of a class. The default guess found `class Oven:`, which is the only line in the file that starts in the first column near the change; `diff=python` knows an indented `def` is a candidate too.

The failure in the middle is the more interesting half. `git log -L :deck:oven.py` means *show me the history of the function called `deck` in this file*, and Git could not find it, because finding a function is the same job as naming a hunk and it was using the same crude default. Teach Git what a function looks like and both work.

```console runnable
$ git diff -W -- oven.py
diff --git a/oven.py b/oven.py
index c1223bd..e3f3fea 100644
--- a/oven.py
+++ b/oven.py
@@ -14,6 +14,6 @@ def deck(self, loaves):
     def rack(self, trays):
         """Minutes a rack oven needs for this many trays."""
         minutes = 25
         if trays > 6:
-            minutes += 5
+            minutes += 8
         return minutes + trays
```

`git diff -W` — `--function-context` in full — extends every hunk to the whole function it falls in, using the same pattern. The change is three lines bigger and considerably easier to judge.

```console runnable
$ git log --oneline -L :deck:oven.py
e5183fb The deck oven needs five minutes more

diff --git a/oven.py b/oven.py
--- a/oven.py
+++ b/oven.py
@@ -7,7 +7,7 @@
     def deck(self, loaves):
         """Minutes a deck oven needs for this many loaves."""
-        minutes = 40
+        minutes = 45
         if loaves > 12:
             minutes += 10
         return minutes + loaves
 
75720a6 Start the yard book

diff --git a/oven.py b/oven.py
--- /dev/null
+++ b/oven.py
@@ -0,0 +7,7 @@
+    def deck(self, loaves):
+        """Minutes a deck oven needs for this many loaves."""
+        minutes = 40
+        if loaves > 12:
+            minutes += 10
+        return minutes + loaves
+
```

Now `-L` works: two commits, each showing the method as it stood. `:name:file` is one of two forms; the other is a line range, `git log -L 7,12:oven.py`, which needs no driver at all because the lines are given.

```quiz
id: diff-funcname-basis
question: "`git log -L :deck:oven.py` fails with `no match`, but the function is plainly there. What is missing?"
options:
  - text: "A diff driver for the file's language, since -L finds a function with the same pattern that names a hunk"
    correct: true
  - "A commit that touched the function"
  - "The --textconv option"
  - "The function needs to be at the top level of the file"
explain: "`-L :name:` and the `@@` header are the same machinery; teaching one teaches the other."
```

## A format nobody has heard of

```console runnable
$ sed -i "s/^    closes = 12:00/    closes = 11:30/" yard.conf

$ git diff -- yard.conf
diff --git a/yard.conf b/yard.conf
index daccbbf..0459bd3 100644
--- a/yard.conf
+++ b/yard.conf
@@ -8,4 +8,4 @@
 
 [stall "cheese"]
     opens = 07:00
-    closes = 12:00
+    closes = 11:30

$ git config set --local diff.yardconf.xfuncname "^\[.*\]$"

$ printf "*.conf diff=yardconf\n" >> .gitattributes

$ git diff -- yard.conf
diff --git a/yard.conf b/yard.conf
index daccbbf..0459bd3 100644
--- a/yard.conf
+++ b/yard.conf
@@ -8,4 +8,4 @@ [stall "jam"]
 
 [stall "cheese"]
     opens = 07:00
-    closes = 12:00
+    closes = 11:30
```

`yard.conf` is an invented format, so no built-in driver knows it. A driver is made of two halves, and this is the first time both are visible at once.

The **attribute** says which driver a path uses: `*.conf diff=yardconf`. It lives in `.gitattributes` and is committed.

The **configuration** says what that driver is: `diff.yardconf.xfuncname` is a regular expression matching the lines that may be used as a header. It lives in a config file and is not committed.

That split is not an accident, and it matters most for the next section. A `.gitattributes` arriving from somebody else can name a driver; it cannot say what the driver does. Cloning a repository never gives it the ability to run anything on your machine — the command half always has to be set up locally, by the person who owns the machine.

`xfuncname` uses extended POSIX regular expressions. The pattern `^\[.*\]$` matches a whole line that is a bracketed section heading, which is the structure of this format. Git also understands a leading `!` to mean *never use a line like this*, which is how the built-in drivers exclude things like C labels.

```quiz
id: diff-driver-two-halves
question: "Why does Git keep the diff driver's command in the config rather than in `.gitattributes`?"
options:
  - text: "So that cloning a repository cannot make your machine run a command somebody else chose"
    correct: true
  - ".gitattributes cannot hold values with spaces in them"
  - "So the driver can be changed without a commit"
  - "Because attributes are read before the config is loaded"
explain: "The attribute names a driver; your own config decides whether that name means anything and what."
```

## A file Git cannot read

```console runnable
$ gzip -dc prices.csv.gz
stall,item,price
bread,sourdough,4.50
jam,damson,3.00
cheese,tomme,6.00

$ gzip -dc prices.csv.gz | sed "s/damson,3.00/damson,3.25/" | gzip -n > ~/lab/attributes-and-portability/diffdrivers/new.gz

$ mv ~/lab/attributes-and-portability/diffdrivers/new.gz prices.csv.gz

$ git diff -- prices.csv.gz
diff --git a/prices.csv.gz b/prices.csv.gz
index 9d3cc09..0bf01fd 100644
Binary files a/prices.csv.gz and b/prices.csv.gz differ

$ git diff --stat -- prices.csv.gz
 prices.csv.gz | Bin 86 -> 85 bytes
 1 file changed, 0 insertions(+), 0 deletions(-)
```

A gzipped file is bytes, and Git says so. `Binary files a/... and b/... differ` is as much as it can offer, and `--stat` counts the change in bytes rather than lines. Nothing is wrong — Git simply has no way to know that this file has lines at all.

```console runnable
$ git config set --local diff.gz.textconv "gzip -dc"

$ printf "*.gz diff=gz\n" >> .gitattributes

$ git diff -- prices.csv.gz
diff --git a/prices.csv.gz b/prices.csv.gz
index 9d3cc09..0bf01fd 100644
--- a/prices.csv.gz
+++ b/prices.csv.gz
@@ -1,4 +1,4 @@
 stall,item,price
 bread,sourdough,4.50
-jam,damson,3.00
+jam,damson,3.25
 cheese,tomme,6.00

$ git diff --no-textconv -- prices.csv.gz
diff --git a/prices.csv.gz b/prices.csv.gz
index 9d3cc09..0bf01fd 100644
Binary files a/prices.csv.gz and b/prices.csv.gz differ
```

`diff.gz.textconv` names a command. Git runs it once per version with the file as its last argument, and compares the two outputs instead of the two files. `gzip -dc` writes a compressed file to standard output uncompressed, so that is the whole configuration.

The diff is now about prices rather than bytes. Note what has not changed: the `index` line still names the two real blobs, and `--no-textconv` brings the original answer back. Nothing has been converted in the repository; a view was added on top.

This is the technique for every format that is readable with the right program: `pdftotext` for PDFs, `exiftool` for photographs, `unzip -p` for an archive member, `strings` for a last resort. The requirement is only that the command be deterministic — two runs over identical input must produce identical output, or every diff will show spurious changes.

## Where the conversion applies, and where it has to be asked for

```console runnable
$ git log -p --textconv -1 -- prices.csv.gz
commit 75720a672b7d0ed048d9eb961a86066852918062
Author: Day Baker <day@yard.example>
Date:   Sun Sep 20 07:00:00 2026 +0000

    Start the yard book

diff --git a/prices.csv.gz b/prices.csv.gz
new file mode 100644
index 0000000..9d3cc09
--- /dev/null
+++ b/prices.csv.gz
@@ -0,0 +1,4 @@
+stall,item,price
+bread,sourdough,4.50
+jam,damson,3.00
+cheese,tomme,6.00

$ git grep damson HEAD -- prices.csv.gz

$ git grep --textconv damson HEAD -- prices.csv.gz
HEAD:prices.csv.gz:jam,damson,3.00
```

`git diff` uses a textconv automatically once the attribute and the config are in place. Everything else does not.

`git log -p` needs `--textconv`, and so does `git show`. `git grep` needs it too, and the contrast is stark: without the option it searched the compressed bytes and found nothing, which is a quiet and misleading answer rather than an error.

The reason for the asymmetry is cost: a textconv runs a program per version of a file, and a `git log -p` over a long history would run it thousands of times. Which is what the next setting is for.

```console runnable
$ git config set --local diff.gz.cachetextconv true

$ git diff -- prices.csv.gz
diff --git a/prices.csv.gz b/prices.csv.gz
index 9d3cc09..0bf01fd 100644
--- a/prices.csv.gz
+++ b/prices.csv.gz
@@ -1,4 +1,4 @@
 stall,item,price
 bread,sourdough,4.50
-jam,damson,3.00
+jam,damson,3.25
 cheese,tomme,6.00

$ git notes --ref=textconv/gz list
940819001599d52d5b862f7225f2d731ce2ae980 9d3cc092645a7d9d23ce981e4c817cdc18d73151

$ git notes --ref=textconv/gz show $(git rev-parse HEAD:prices.csv.gz)
stall,item,price
bread,sourdough,4.50
jam,damson,3.00
cheese,tomme,6.00

$ git config unset --local diff.gz.cachetextconv
```

`diff.gz.cachetextconv true` tells Git to keep each conversion, keyed by the blob it converted. The results live in a notes ref, `refs/notes/textconv/<driver>`, and `git notes --ref=textconv/gz` reads them like any other notes ref — the note's content is the converted text, and the object it is attached to is the blob.

The cache is local, it is never pushed, and it is safe to throw away: `git notes --ref=textconv/gz prune` or deleting the ref outright costs only the time to convert again.

## Refusing to compare at all

```console runnable
$ printf "recipes.md binary\n" >> .gitattributes

$ git diff -- recipes.md
diff --git a/recipes.md b/recipes.md
index 2c9b1f2..dedb68e 100644
Binary files a/recipes.md and b/recipes.md differ

$ git check-attr --all -- recipes.md
recipes.md: binary: set
recipes.md: diff: unset
recipes.md: merge: unset
recipes.md: text: unset
```

The `binary` attribute is the opposite move, and it is the macro from the first lesson of this module: `-diff -merge -text`. With `diff` unset, Git will not attempt a comparison even for a file that is plainly text, and prints the binary message instead.

That is worth doing for a file where a line-by-line diff is noise rather than information — a minified bundle, a generated lockfile with one enormous line, a dump that changes completely every time. The change still goes into the commit intact; only the display changes.

## Where that leaves the lab

```console runnable
$ git checkout -- recipes.md oven.py yard.conf prices.csv.gz

$ rm -f .gitattributes

$ git status --short

$ git config list --local --name-only | grep "^diff"
diff.yardconf.xfuncname
diff.gz.textconv
```

Every edit is undone and the attributes file is gone. The two config entries remain, because they are local settings rather than part of the project — which is the division to remember.

What to take away. A diff driver has two halves: `diff=<name>` on a path in `.gitattributes`, and `diff.<name>.*` in a config file. `xfuncname` improves the `@@` header and makes `git log -L :function:` and `git diff -W` work. `textconv` replaces the file's content with the output of a command for comparison purposes, and must be asked for explicitly by `log`, `show` and `grep`; `cachetextconv` keeps the results in a notes ref. And the `binary` attribute turns comparison off, for files where a diff would say nothing useful.

Following a change through history with `-L`, `-W` and blame is [[inspecting-history]]; wiring an external program into Git for viewing and editing more generally is [[environments-and-editors]].

## Practice

```task
id: diff-name-the-change
title: Name the thing being changed
goal: |
  In the lab's `book`, make two changes: in `recipes.md`, replace the line `Out on Thursday.` with `Out on Thursday and Sunday.`, and in `oven.py`, replace `minutes += 5` with `minutes += 8`.

  Then add a `.gitattributes` that points both file types at the built-in driver for their format, and write `../headers.txt` with the hunk-header lines of `git diff` — the lines that begin with two at-signs — for the whole repository, in the order Git prints them.

  Finally write `../deck.txt` with the commit lines, and only the commit lines, that `git log --oneline -L :deck:oven.py` prints.
hints:
  - 'The two built-in drivers are named after the formats: `markdown` and `python`.'
  - 'The hunk-header lines all start with `@@`, so `grep` can pick them out.'
  - 'The commit lines in `--oneline` output start with an abbreviated hash; the diff lines do not.'
setup: |
  DIFF_DIR=/home/learner/lab/attributes-and-portability/headers
  @include shared/diffdrv-start.sh
checks:
  - name: Both headers name the right kind of thing
    run: "cat /home/learner/lab/attributes-and-portability/headers/headers.txt"
    expect: |
      @@ -15,5 +15,5 @@ def rack(self, trays):
      @@ -12,4 +12,4 @@ ## Stalls
  - name: And the method's history can be followed
    run: "cat /home/learner/lab/attributes-and-portability/headers/deck.txt"
    expect: |
      e5183fb The deck oven needs five minutes more
      75720a6 Start the yard book
  - name: The drivers were set by attributes, not by hand
    run: "git -C /home/learner/lab/attributes-and-portability/headers/book check-attr diff -- recipes.md oven.py"
    expect: |
      recipes.md: diff: markdown
      oven.py: diff: python
solution: |
  cd ~/lab/attributes-and-portability/headers/book
  sed -i 's/^Out on Thursday./Out on Thursday and Sunday./' recipes.md
  sed -i 's/minutes += 5/minutes += 8/' oven.py
  printf '*.md diff=markdown\n*.py diff=python\n' > .gitattributes
  git diff | grep '^@@' > ../headers.txt
  git log --oneline -L :deck:oven.py | grep -E '^[0-9a-f]{7} ' > ../deck.txt
  cat ../headers.txt ../deck.txt
```

```task
id: diff-teach-a-format
title: Teach Git an invented format
goal: |
  In the lab's `book`, change the line `closes = 12:00` in `yard.conf` to `closes = 11:30`.

  Then make `git diff` name the section the hunk begins in, by writing a function-header pattern for this format in the repository's own configuration and pointing `*.conf` at it in `.gitattributes`. A section heading is a whole line in square brackets.

  Write `../conf.txt` with the hunk-header line of the resulting diff.
hints:
  - 'The config key is `diff.<name>.xfuncname`, and the name is yours to choose.'
  - 'The pattern is an extended regular expression matched against whole lines; anchor it with `^` and `$`.'
  - 'Set it with `--local`, so it lands in this repository rather than in your account settings.'
setup: |
  DIFF_DIR=/home/learner/lab/attributes-and-portability/invented
  @include shared/diffdrv-start.sh
checks:
  - name: The header names the section
    run: "cat /home/learner/lab/attributes-and-portability/invented/conf.txt"
    expect: |
      @@ -8,4 +8,4 @@ [stall "jam"]
  - name: The pattern is in the repository's own config
    run: "git -C /home/learner/lab/attributes-and-portability/invented/book config list --local --name-only | grep -c xfuncname"
    expect: |
      1
  - name: And the path was pointed at it by an attribute
    run: "cat /home/learner/lab/attributes-and-portability/invented/conf.txt; git -C /home/learner/lab/attributes-and-portability/invented/book check-attr diff -- yard.conf | grep -cv 'unspecified'"
    expect: |
      @@ -8,4 +8,4 @@ [stall "jam"]
      1
solution: |
  cd ~/lab/attributes-and-portability/invented/book
  sed -i 's/^    closes = 12:00/    closes = 11:30/' yard.conf
  git config set --local diff.yardconf.xfuncname '^\[.*\]$'
  printf '*.conf diff=yardconf\n' > .gitattributes
  git diff -- yard.conf | grep '^@@' > ../conf.txt
  cat ../conf.txt
```

```task
id: diff-search-inside-the-archive
title: Search inside a compressed file
goal: |
  In the lab's `book`, `prices.csv.gz` is a gzipped CSV that Git treats as bytes. Configure a conversion so that Git can read it as text, and point `*.gz` at it.

  Write `../found.txt` with what `git grep` reports for `damson` in `prices.csv.gz` at `HEAD` when the conversion is used.

  Then write `../notfound.txt` with what the same search reports when the conversion is not used, standard error included, followed by its exit status on a line of its own in the form `exit 1`.
hints:
  - 'The config key is `diff.<name>.textconv`, and the command that writes a gzipped file to standard output is `gzip -dc`.'
  - '`git grep` does not use a conversion unless you ask it to with `--textconv`.'
  - '`$?` holds the exit status of the command that just finished.'
setup: |
  DIFF_DIR=/home/learner/lab/attributes-and-portability/searching
  @include shared/diffdrv-start.sh
checks:
  - name: The conversion found the row
    run: "cat /home/learner/lab/attributes-and-portability/searching/found.txt"
    expect: |
      HEAD:prices.csv.gz:jam,damson,3.00
  - name: Without it the search says nothing at all
    run: "cat /home/learner/lab/attributes-and-portability/searching/notfound.txt"
    expect: |
      exit 1
  - name: The attribute and the command are both in place
    run: "git -C /home/learner/lab/attributes-and-portability/searching/book check-attr diff -- prices.csv.gz | grep -cv unspecified; git -C /home/learner/lab/attributes-and-portability/searching/book config list --local --name-only | grep -c textconv"
    expect: |
      1
      1
solution: |
  cd ~/lab/attributes-and-portability/searching/book
  git config set --local diff.gz.textconv 'gzip -dc'
  printf '*.gz diff=gz\n' > .gitattributes
  git grep --textconv damson HEAD -- prices.csv.gz > ../found.txt
  git grep damson HEAD -- prices.csv.gz > ../notfound.txt 2>&1
  printf 'exit %s\n' $? >> ../notfound.txt
  cat ../found.txt ../notfound.txt
```

```task
id: diff-stop-comparing
title: Stop comparing a file
goal: |
  In the lab's `book`, change the line `closes = 12:00` in `yard.conf` to `closes = 11:30`, then make Git refuse to show a line-by-line difference for that file at all, using the single attribute that does it.

  Write `../refused.txt` with everything `git diff` prints for that file, and `../attrs.txt` with every attribute the file now carries.
hints:
  - 'The attribute is a macro Git defines itself, and its name says what it means.'
  - 'The option that lists every attribute a path carries is `--all`.'
  - 'Do not set `diff` by hand; the macro does it, along with two others.'
setup: |
  DIFF_DIR=/home/learner/lab/attributes-and-portability/stopdiff
  @include shared/diffdrv-start.sh
checks:
  - name: Git declines to compare it
    run: "cat /home/learner/lab/attributes-and-portability/stopdiff/refused.txt"
    expect: |
      diff --git a/yard.conf b/yard.conf
      index daccbbf..0459bd3 100644
      Binary files a/yard.conf and b/yard.conf differ
  - name: One attribute set three others
    run: "cat /home/learner/lab/attributes-and-portability/stopdiff/attrs.txt"
    expect: |
      yard.conf: binary: set
      yard.conf: diff: unset
      yard.conf: merge: unset
      yard.conf: text: unset
  - name: The change itself is still there
    run: "cat /home/learner/lab/attributes-and-portability/stopdiff/refused.txt; git -C /home/learner/lab/attributes-and-portability/stopdiff/book diff --numstat -- yard.conf"
    expect: |
      diff --git a/yard.conf b/yard.conf
      index daccbbf..0459bd3 100644
      Binary files a/yard.conf and b/yard.conf differ
      -	-	yard.conf
solution: |
  cd ~/lab/attributes-and-portability/stopdiff/book
  sed -i 's/^    closes = 12:00/    closes = 11:30/' yard.conf
  printf 'yard.conf binary\n' > .gitattributes
  git diff -- yard.conf > ../refused.txt
  git check-attr --all -- yard.conf > ../attrs.txt
  cat ../refused.txt ../attrs.txt
```
