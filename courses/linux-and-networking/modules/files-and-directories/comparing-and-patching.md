---
id: comparing-and-patching
title: Comparing and patching
summary: "cmp says whether two files are the same and where they first part; diff says which lines changed, in its own format or in the unified one that patches are written in; comm compares two sorted lists. Read every line of diff's output, make it ignore case and white space, compare whole directories, merge two people's changes with sdiff and diff3, and send a change as a patch, which patch applies, tests and takes back."
minutes: 45
objectives:
  - Tell whether two files are identical with `cmp`, and find where they first differ
  - Read `diff`'s normal output and its unified output, hunk by hunk
  - Make `diff` ignore case, white space and blank lines, and compare whole directories with `diff -r`
  - Pick out the lines two sorted lists share, or do not, with `comm`
  - Compare side by side with `sdiff` and `diff -y`, and merge two sets of changes with `diff3`
  - Write a patch with `diff -u` or `diff -ruN`, and apply, test and reverse it with `patch`, choosing `-p`
sources:
  - title: "GNU diffutils manual"
    url: https://www.gnu.org/software/diffutils/manual/diffutils.html
  - title: "GNU coreutils: comm invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/comm-invocation.html
  - title: "patch(1)"
    url: https://manpages.debian.org/unstable/patch/patch.1.en.html
  - title: "POSIX: diff"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/diff.html
resources:
  - title: "GNU diffutils manual: Unified Format"
    url: https://www.gnu.org/software/diffutils/manual/html_node/Unified-Format.html
    kind: reference
    note: "The unified format line by line, with the hunk header's numbers and the rules for context."
---

## Two versions of a file

Make two versions of a small settings file, and a copy of the first:

```console runnable
$ mkdir -p ~/lab/files-and-directories/comparing-and-patching

$ cd ~/lab/files-and-directories/comparing-and-patching

$ printf '# app settings\nname = shop\nport = 8080\nworkers = 4\nlog = info\ncache = on\ntimeout = 30\n' > old.conf

$ printf '# app settings\nname = shop\nport = 9090\nworkers = 4\nlog = debug\ntimeout = 30\nretries = 3\n' > new.conf

$ cp old.conf same.conf
```

From `old.conf` to `new.conf`, the port changed, the log level changed, the `cache` line went, and a `retries` line came at the end.

## cmp: the same or not

**`cmp`** compares two files byte by byte, and stops at the first difference:

```console runnable
$ cmp old.conf same.conf

$ cmp old.conf new.conf
old.conf new.conf differ: byte 35, line 3
```

Identical files print nothing. Otherwise `cmp` names the first byte that differs, counting from 1, and the line it is on (in the plain `C` locale, as POSIX asks, it says `char` for `byte`): `# app settings` and its newline are 15 bytes, `name = shop` 12 more, and the `8` of `8080` is the 35th. Like `diff`, `cmp` exits with 0 when the files are the same, 1 when they differ and 2 when it could not read one. **`-s`** prints nothing at all, for scripts that want only the status:

```console runnable
$ cmp -s old.conf new.conf || echo "they differ"
they differ
```

**`-b`** adds the two bytes, as octal numbers and as characters, and **`-l`** lists every byte that differs, not only the first. Both are for files that are not text. Copy a program and change one byte of it:

```console runnable
$ cp /usr/bin/seq seq-copy

$ printf 'Z' | dd of=seq-copy bs=1 seek=5000 conv=notrunc status=none

$ cmp /usr/bin/seq seq-copy
/usr/bin/seq seq-copy differ: byte 5001, line 3

$ cmp -bl /usr/bin/seq seq-copy
 5001 120 P    132 Z
```

Byte 5001 was `P`, octal 120, and is now `Z`, octal 132, with nothing else changed. A program has no lines; `line 3` only counts the newline bytes before that point. When one file is a shorter copy of the other, `cmp` says `EOF on` the shorter one, as `zcmp` did in this module's lesson Archives and compression.

## diff: which lines changed

**`diff`** finds the smallest set of lines to change that turns the first file into the second:

```console runnable
$ diff old.conf new.conf
3c3
< port = 8080
---
> port = 9090
5,6c5
< log = info
< cache = on
---
> log = debug
7a7
> retries = 3
```

Each change starts with a line in the form of an editor's command, the first file's line numbers on the left and the second's on the right:

| Line | Means |
| --- | --- |
| `3c3` | change line 3 of the first file into line 3 of the second |
| `5,6c5` | change lines 5 to 6 into line 5 |
| `7a7` | after line 7 of the first, add line 7 of the second |
| `6d5` | delete line 6 of the first; the second goes on after its line 5 |

Lines from the first file follow with `<`, lines from the second with `>`, and `---` divides the two halves of a change. `diff` exits with 0 when the files are the same, 1 when they differ and 2 on trouble. **`-q`** only says whether they differ, and **`-s`** also says when they are the same:

```console runnable
$ diff -q old.conf new.conf
Files old.conf and new.conf differ

$ diff -s old.conf same.conf
Files old.conf and same.conf are identical
```

### Unified diffs

**`diff -u`** writes the *unified* format, the one patches, code review and `git` use:

```console runnable
$ diff -u old.conf new.conf
--- old.conf	2026-10-28 02:56:42.529172000 +0000
+++ new.conf	2026-10-28 02:56:42.552172000 +0000
@@ -1,7 +1,7 @@
 # app settings
 name = shop
-port = 8080
+port = 9090
 workers = 4
-log = info
-cache = on
+log = debug
 timeout = 30
+retries = 3
```

The two header lines name the old file, with `---`, and the new one, with `+++`, each with its modification time. Then come the *hunks*, each starting with `@@`: `-1,7 +1,7` says the hunk covers 7 lines from line 1 of the old file, and 7 lines from line 1 of the new. In the hunk, a line starting with a space is in both files, `-` only in the old, and `+` only in the new. Read the `-` lines and the space lines for the old file, the `+` lines and the space lines for the new.

The space lines are *context*: three lines around each change by default, which is why this hunk covers the whole file. **`-U N`** sets the context, and changes closer than twice that share a hunk:

```console runnable
$ diff -U0 old.conf new.conf
--- old.conf	2026-10-28 02:56:42.529172000 +0000
+++ new.conf	2026-10-28 02:56:42.552172000 +0000
@@ -3 +3 @@
-port = 8080
+port = 9090
@@ -5,2 +5 @@
-log = info
-cache = on
+log = debug
@@ -7,0 +7 @@
+retries = 3
```

With no context, each change is a hunk. A count of 1 is left out, `-3` meaning line 3 alone, and a count of 0 means the hunk is empty on that side: `-7,0` adds after line 7. **`-c`** writes the older *context* format, with `***` for the old file, `!` for a changed line, and the two versions of each hunk one after the other:

```console runnable
$ diff -c old.conf new.conf
*** old.conf	2026-10-28 02:56:42.529172000 +0000
--- new.conf	2026-10-28 02:56:42.552172000 +0000
***************
*** 1,7 ****
  # app settings
  name = shop
! port = 8080
  workers = 4
! log = info
! cache = on
  timeout = 30
--- 1,7 ----
  # app settings
  name = shop
! port = 9090
  workers = 4
! log = debug
  timeout = 30
+ retries = 3
```

`--color` colours the lines that went and came, when the output is a terminal.

### What to ignore

A copy with a capital letter, extra spaces and a blank line differs on every one of them:

```console runnable
$ printf '# App settings\nname = shop\nport  =  9090   \n\nworkers=4\nlog = debug\ntimeout = 30\nretries = 3\n' > spaced.conf

$ diff new.conf spaced.conf
1c1
< # app settings
---
> # App settings
3,4c3,5
< port = 9090
< workers = 4
---
> port  =  9090   
> 
> workers=4
```

Options tell `diff` what not to count:

```console runnable
$ diff -b new.conf spaced.conf
1c1
< # app settings
---
> # App settings
4c4,5
< workers = 4
---
> 
> workers=4

$ diff -w new.conf spaced.conf
1c1
< # app settings
---
> # App settings
3a4
> 

$ diff -w -B new.conf spaced.conf
1c1
< # app settings
---
> # App settings

$ diff -w -B -i new.conf spaced.conf && echo same
same
```

**`-b`** ignores changes in the amount of white space, and white space at the ends of lines, so `port  =  9090   ` matched, but `workers=4` did not, having none where the other has some. **`-w`** ignores white space altogether. **`-B`** ignores blank lines, and **`-i`** the case of letters. `--strip-trailing-cr` ignores the carriage returns at the ends of lines in files from Windows.

### Side by side

**`diff -y`** prints the two files in two columns, and `-W` sets the total width:

```console runnable
$ diff -y -W 60 old.conf new.conf
# app settings			# app settings
name = shop			name = shop
port = 8080		     |	port = 9090
workers = 4			workers = 4
log = info		     |	log = debug
cache = on		     <
timeout = 30			timeout = 30
			     >	retries = 3

$ diff -y -W 60 --suppress-common-lines old.conf new.conf
port = 8080		     |	port = 9090
log = info		     |	log = debug
cache = on		     <
			     >	retries = 3
```

`|` marks a changed line, `<` a line only on the left and `>` a line only on the right. **`sdiff`** prints the same columns, and **`sdiff -o FILE`** builds a merged file from them, stopping after each difference to ask which side to keep. It prompts with `%`; `l` keeps the left, `r` the right, `e` opens an editor on the two, and `q` quits:

```console
$ sdiff -o merged.conf -w 60 old.conf new.conf
# app settings			# app settings
name = shop			name = shop
port = 8080		     |	port = 9090
%r
workers = 4			workers = 4
log = info		     |	log = debug
cache = on		     <
%l
timeout = 30			timeout = 30
			     >	retries = 3
%r
```

The answers can come from a pipe too, one per line, and the columns can go to `/dev/null`:

```console runnable
$ printf 'r\nl\nr\n' | sdiff -o merged.conf -w 60 old.conf new.conf > /dev/null

$ cat merged.conf
# app settings
name = shop
port = 9090
workers = 4
log = info
cache = on
timeout = 30
retries = 3
```

The new port, the old log lines, and the new `retries`.

## Comparing directories

**`diff -r`** compares two trees, file by file, at every depth:

```console runnable
$ mkdir -p site-v1/css site-v2/css

$ printf '<h1>Shop</h1>\n<p>Open 9 to 5</p>\n' > site-v1/index.html

$ printf '<p>About us</p>\n' > site-v1/about.html

$ printf 'body { color: navy; }\n' > site-v1/css/style.css

$ printf '<h1>Shop</h1>\n<p>Open 8 to 6</p>\n' > site-v2/index.html

$ printf 'body { color: navy; }\n' > site-v2/css/style.css

$ printf '<p>Write to us</p>\n' > site-v2/contact.html

$ diff -r site-v1 site-v2
Only in site-v1: about.html
Only in site-v2: contact.html
diff -r site-v1/index.html site-v2/index.html
2c2
< <p>Open 9 to 5</p>
---
> <p>Open 8 to 6</p>

$ diff -rq site-v1 site-v2
Only in site-v1: about.html
Only in site-v2: contact.html
Files site-v1/index.html and site-v2/index.html differ
```

The files that match, like `css/style.css`, are not mentioned. Each file in only one tree gets an `Only in` line; each pair that differs gets a `diff` line naming it, then the changes. `-q` keeps only the names, a quick way to see what an upgrade touched. **`-x PATTERN`** leaves out names that match, as `-x '*.log'` or `-x .git`, and **`-N`** treats a file missing from one tree as empty, which a patch needs; it comes back below.

## comm: two sorted lists

**`comm`** reads two sorted files and prints three columns: lines only in the first, lines only in the second, and lines in both:

```console runnable
$ printf 'apple\nbread\ncheese\neggs\nmilk\n' > list-a.txt

$ printf 'bread\ncoffee\neggs\nmilk\ntea\n' > list-b.txt

$ comm list-a.txt list-b.txt
apple
		bread
cheese
	coffee
		eggs
		milk
	tea
```

The second column is indented by one tab and the third by two. **`-1`**, **`-2`** and **`-3`** leave out the columns of those numbers, so the one you keep is the answer:

```console runnable
$ comm -12 list-a.txt list-b.txt
bread
eggs
milk

$ comm -23 list-a.txt list-b.txt
apple
cheese

$ comm -3 list-a.txt list-b.txt
apple
cheese
	coffee
	tea
```

`-12` prints the lines in both, `-23` the lines only in the first, and `-3` the lines in one but not the other. `comm` walks the two files side by side, so they must be sorted in the same order, and it says so when they are not:

```console runnable
$ printf 'milk\napple\nbread\n' > unsorted.txt

$ comm unsorted.txt list-b.txt
	bread
	coffee
	eggs
		milk
comm: file 1 is not in sorted order
apple
bread
	tea
comm: input is not in sorted order

$ comm <(sort unsorted.txt) list-b.txt
apple
		bread
	coffee
	eggs
		milk
	tea
```

Out of order, `comm` missed that `bread` is in both, and its complaint, on the error stream, came where it noticed. `<(sort unsorted.txt)` is Bash's *process substitution*: Bash runs the command, and hands `comm` a file name, `/dev/fd/63` or the like, to read its output from. [[text-processing]] teaches `sort`.

## Three versions: diff3

Two people change copies of the same file. **`diff3 MINE OLDER YOURS`** compares both against the version they started from:

```console runnable
$ sed 's/8080/9090/' old.conf > mine.conf

$ sed 's/info/debug/' old.conf > yours.conf

$ diff3 mine.conf old.conf yours.conf
====1
1:3c
  port = 9090
2:3c
3:3c
  port = 8080
====3
1:5c
2:5c
  log = info
3:5c
  log = debug
```

`====1` marks a place where only the first file differs from the other two, and `====3` one where only the third does; `====` alone would mean all three differ. Under each, `1:3c` and the like give each file's lines. **`-m`** merges, taking each change from whichever side made it:

```console runnable
$ diff3 -m mine.conf old.conf yours.conf
# app settings
name = shop
port = 9090
workers = 4
log = debug
cache = on
timeout = 30
```

When both sides changed the same line, `diff3 -m` cannot choose, and writes both with conflict markers:

```console runnable
$ sed 's/8080/7070/' old.conf > theirs.conf

$ diff3 -m mine.conf old.conf theirs.conf
# app settings
name = shop
<<<<<<< mine.conf
port = 9090
||||||| old.conf
port = 8080
=======
port = 7070
>>>>>>> theirs.conf
workers = 4
log = info
cache = on
timeout = 30
```

Mine, then the original after `|||||||`, then theirs after `=======`. You edit the result to what it should be and delete the markers; `diff3` exits with 1 to say there were conflicts. Version control systems merge the same way, with the same markers.

## patch

A **patch** is a diff saved in a file, so that someone else can make the same change to their copy. **`patch`** reads one and edits the files it names. Make one, and apply it to a copy of the old file:

```console runnable
$ diff -u old.conf new.conf > conf.patch

$ cp old.conf live.conf

$ patch --dry-run live.conf < conf.patch
checking file live.conf

$ patch live.conf < conf.patch
patching file live.conf

$ cmp live.conf new.conf
```

`patch FILE < PATCH` applies the patch to that file. **`--dry-run`** checks that every hunk would apply and changes nothing. `cmp` is silent: `live.conf` is now `new.conf`. **`-R`** applies a patch in reverse, taking the change back:

```console runnable
$ patch -R live.conf < conf.patch
patching file live.conf

$ cmp live.conf old.conf
```

### When the file is not what the patch expects

`patch` finds each hunk by its context, so the file may have moved on a little:

```console runnable
$ printf '# deployed by ops\n# do not edit\n' > offset.conf

$ cat old.conf >> offset.conf

$ patch offset.conf < conf.patch
patching file offset.conf
Hunk #1 succeeded at 3 (offset 2 lines).

$ ls offset.conf*
offset.conf  offset.conf.orig
```

The hunk said line 1, and `patch` found its lines two further down. Because the patch did not match exactly, GNU `patch` kept the file as it was in `offset.conf.orig`. **`-b`** keeps a `.orig` every time, and `--no-backup-if-mismatch` never. When a context line has changed, `patch` may still apply the hunk with *fuzz*, ignoring up to two context lines at the start and end of the hunk:

```console runnable
$ sed 's/^# app settings$/# App settings/' old.conf > drift.conf

$ patch drift.conf < conf.patch
patching file drift.conf
Hunk #1 succeeded at 1 with fuzz 1.
```

Check a file patched with fuzz: the hunk went where its other lines matched, which is usually, not always, right. A change inside the hunk is too much:

```console runnable
$ sed 's/^workers = 4$/workers = 8/' old.conf > broken.conf

$ patch broken.conf < conf.patch
patching file broken.conf
Hunk #1 FAILED at 1.
1 out of 1 hunk FAILED -- saving rejects to file broken.conf.rej

$ ls broken.conf*
broken.conf  broken.conf.orig  broken.conf.rej
```

The hunks that failed are saved in `broken.conf.rej`, as a patch, and the others are applied; here there was only the one, so `broken.conf` is unchanged, and the same as its `.orig`. You make a rejected change by hand, reading the `.rej` file.

A patch applied twice finds its new lines already there. **`-N`**, `--forward`, skips it:

```console runnable
$ cp new.conf done.conf

$ patch -N done.conf < conf.patch
patching file done.conf
Reversed (or previously applied) patch detected!  Skipping patch.
1 out of 1 hunk ignored -- saving rejects to file done.conf.rej
```

Without `-N`, `patch` asks instead, at the terminal:

```console
$ patch done.conf < conf.patch
patching file done.conf
Reversed (or previously applied) patch detected!  Assume -R? [n]
Apply anyway? [n]
Skipping patch.
1 out of 1 hunk ignored -- saving rejects to file done.conf.rej
```

Answering `y` to the first question takes the change back out, which is right only if the patch really was made the wrong way round.

### A patch for a tree

A patch for a whole project is a recursive unified diff. **`-N`** makes a file that exists on one side only show as created or deleted:

```console runnable
$ diff -ruN site-v1 site-v2 > site.patch

$ cat site.patch
diff -ruN site-v1/about.html site-v2/about.html
--- site-v1/about.html	2026-10-28 02:56:43.165172000 +0000
+++ site-v2/about.html	1970-01-01 00:00:00.000000000 +0000
@@ -1 +0,0 @@
-<p>About us</p>
diff -ruN site-v1/contact.html site-v2/contact.html
--- site-v1/contact.html	1970-01-01 00:00:00.000000000 +0000
+++ site-v2/contact.html	2026-10-28 02:56:43.256172000 +0000
@@ -0,0 +1 @@
+<p>Write to us</p>
diff -ruN site-v1/index.html site-v2/index.html
--- site-v1/index.html	2026-10-28 02:56:43.144172000 +0000
+++ site-v2/index.html	2026-10-28 02:56:43.213172000 +0000
@@ -1,2 +1,2 @@
 <h1>Shop</h1>
-<p>Open 9 to 5</p>
+<p>Open 8 to 6</p>
```

A missing file is shown as empty, with the time of 1970-01-01, which tells `patch` to create or delete it. Each file's names start with the tree's directory, and whoever applies the patch has their own copy, under some other name. **`-pN`** strips the first N directories from the names, as `tar --strip-components` does:

```console runnable
$ cp -r site-v1 work

$ cd work

$ patch -p1 --dry-run < ../site.patch
checking file about.html
checking file contact.html
checking file index.html

$ patch -p1 < ../site.patch
patching file about.html
patching file contact.html
patching file index.html

$ find . -type f | sort
./contact.html
./css/style.css
./index.html

$ cd ..
```

With no file named on its command line, `patch` takes the names from the patch. `-p1` turned `site-v1/index.html` into `index.html`, found in the current directory, the top of the copy. `about.html` was deleted and `contact.html` created. Patches made by `git`, and many others, name their files `a/…` and `b/…`, and take `-p1` from the top of the project. `-p0` keeps the names whole, for applying from the directory above. With no `-p` at all, `patch` uses only the last part of each name, which works only when every file is in one directory. With the wrong `-p`, it cannot find a file, and asks for one:

```console
$ patch -p1 < site.patch
can't find file to patch at input line 4
Perhaps you used the wrong -p or --strip option?
The text leading up to this was:
--------------------------
|diff -ruN site-v1/about.html site-v2/about.html
|--- site-v1/about.html	2026-10-28 02:56:43.165172000 +0000
|+++ site-v2/about.html	1970-01-01 00:00:00.000000000 +0000
--------------------------
File to patch:
```

Press Enter and answer `y` to skip each file, then run it again from the right directory or with the right `-p`. [[software-and-packages]] applies patches to a program's source before building it.

## Which tool

| Question | Tool |
| --- | --- |
| Are these two files identical? | `cmp -s`, and its exit status |
| Where does a binary file differ? | `cmp -l` |
| Which lines changed? | `diff`, or `diff -u` to read or send |
| What changed between two trees? | `diff -rq`, then `diff -ru` |
| Which lines are in both lists, or in one only? | `comm`, on sorted input |
| How do I merge two people's changes? | `diff3 -m`, or `sdiff -o` by hand |
| How do I make someone else's change? | `patch -pN < file.patch`, after `--dry-run` |

```quiz
id: diff-read-d
question: "diff a.txt b.txt  prints  4d3  and then  < tea . What does that say?"
options:
  - text: "Line 4 of a.txt, tea, is not in b.txt; b.txt goes on after its line 3"
    correct: true
  - "Line 4 of b.txt, tea, was added after line 3 of a.txt"
  - "Lines 3 and 4 of a.txt differ from b.txt"
  - "tea is the fourth difference between the files"
explanation: "d deletes the first file's lines on the left, here line 4, and the number on the right says where the second file is at that point. < shows a line from the first file."
```

```quiz
id: diff-hunk-header
question: "A hunk in a unified diff starts  @@ -10,4 +10,5 @@ . What does it cover?"
options:
  - text: "4 lines from line 10 of the old file, which are 5 lines from line 10 in the new one"
    correct: true
  - "Lines 4 and 5, changed in line 10"
  - "Lines 10 to 4 of the old file"
  - "4 lines removed and 5 added, wherever they are"
explanation: "-START,COUNT is the old file's part, +START,COUNT the new file's. Together with the context lines, the hunk grew by one line: something was added."
```

```quiz
id: patch-p1
question: "A patch names its files  --- a/src/main.c  and  +++ b/src/main.c . You are in the project's top directory, where src/main.c is. Which command applies it?"
options:
  - text: "patch -p1 < fix.patch"
    correct: true
  - "patch -p0 < fix.patch"
  - "patch -p2 < fix.patch"
  - "patch src/main.c -R < fix.patch"
explanation: "-p1 strips one directory, a/, leaving src/main.c, which is there. -p0 looks for a/src/main.c, and -p2 for main.c in the current directory. -R would take the change back out."
```

```mistakes
- **`comm` on unsorted files.** It walks both files in step, and misses lines that are in both. Sort them first, in the same locale.
- **The files in the wrong order.** `diff new old` makes a patch that removes the change. The old file comes first.
- **A patch without `-u`.** The normal format has no context, so `patch` cannot find a hunk that has moved. Send `diff -u`, or `diff -ruN` for a tree.
- **Forgetting `-N` on a tree.** `diff -ru` only says `Only in` about new and removed files, and the patch leaves them out.
- **Guessing `-p`.** Look at the `---` and `+++` names, and count the directories that differ from where you stand. Try it with `--dry-run`.
- **Leaving `.rej` and `.orig` files behind.** A failed hunk is not applied. Read the `.rej` file, make the change by hand, and remove both.
- **Reading `cmp`'s silence as an error.** No output means the files are identical; the exit status is 0.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/files-and-directories/comparing-and-patching`.

```task
id: patch-make
title: Write a patch
goal: |
  `~/lab/files-and-directories/comparing-and-patching/release` holds `app.conf`, the settings in use, and `app.conf.new`, the settings wanted. Write `~/lab/files-and-directories/comparing-and-patching/fix.patch`, a unified diff that `patch` can apply to `app.conf` to turn it into `app.conf.new`. Leave both files as they are.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/comparing-and-patching
  cd /home/learner/lab/files-and-directories/comparing-and-patching && rm -rf release fix.patch && mkdir release && printf '[server]\nhost = 0.0.0.0\nport = 8080\nworkers = 4\n\n[log]\nlevel = info\nfile = /var/log/shop.log\n\n[cache]\nenabled = yes\nsize = 64\nttl = 300\n' > release/app.conf && printf '[server]\nhost = 0.0.0.0\nport = 8443\ntls = on\nworkers = 4\n\n[log]\nlevel = warn\nfile = /var/log/shop.log\n\n[cache]\nenabled = yes\nsize = 64\nttl = 600\n' > release/app.conf.new
hints:
  - '`diff -u OLD NEW` writes a unified diff; the file in use comes first.'
  - '`> fix.patch` after the command saves it; `diff` exits with 1 because the files differ, which is not an error.'
  - 'Test it on a copy: `cp release/app.conf /tmp/try.conf` and `patch --dry-run /tmp/try.conf < fix.patch`.'
checks:
  - name: fix.patch is a unified diff
    run: cd /home/learner/lab/files-and-directories/comparing-and-patching && test -f fix.patch && grep -q '^--- ' fix.patch && grep -q '^+++ ' fix.patch && grep -q '^@@ -' fix.patch && echo unified
    expect: unified
  - name: it turns app.conf into app.conf.new
    run: |
      cd /home/learner/lab/files-and-directories/comparing-and-patching && test -s fix.patch || exit 0
      t=$(mktemp -d)
      cp release/app.conf "$t/app.conf"
      patch -s -N -f -o "$t/out" "$t/app.conf" < fix.patch > /dev/null 2>&1
      if cmp -s "$t/out" release/app.conf.new; then echo applies; else echo "patching app.conf does not give app.conf.new"; fi
      rm -rf "$t"
    expect: applies
  - name: app.conf is as it was
    run: cd /home/learner/lab/files-and-directories/comparing-and-patching && test -s fix.patch && sed -n '3p;7p;13p' release/app.conf
    expect: |
      port = 8080
      level = info
      ttl = 300
solution: |
  cd ~/lab/files-and-directories/comparing-and-patching
  diff -u release/app.conf release/app.conf.new > fix.patch
  cat fix.patch
```

```task
id: patch-apply
title: Apply a colleague's patch
goal: |
  A colleague changed their copy of the project in `~/lab/files-and-directories/comparing-and-patching/project`, and sent `feature.patch`, made with `diff -ruN a b` from the directory above their two copies. Apply it to `project`. When you are done, `project` holds no `.orig` or `.rej` files.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/comparing-and-patching
  cd /home/learner/lab/files-and-directories/comparing-and-patching && rm -rf project feature.patch && mkdir -p project/src && printf 'Greeter\n\nRun src/greet.sh to be greeted.\n' > project/README && printf '#!/bin/sh\necho Hello\n' > project/src/greet.sh && printf '#!/bin/sh\necho old\n' > project/src/old.sh && printf '#!/bin/sh\necho util\n' > project/src/util.sh
  t=$(mktemp -d) && cp -r /home/learner/lab/files-and-directories/comparing-and-patching/project "$t/a" && cp -r "$t/a" "$t/b" && rm "$t/b/src/old.sh" && mkdir "$t/b/docs" && printf '1.1: greet.sh says more, and old.sh is gone\n' > "$t/b/docs/CHANGES" && printf '#!/bin/sh\necho Hello, world\necho Have a good day\n' > "$t/b/src/greet.sh" && printf 'Greeter 1.1\n\nRun src/greet.sh to be greeted.\nSee docs/CHANGES.\n' > "$t/b/README" && find "$t/a" "$t/b" -exec touch -d "2026-10-01 09:00:00" {} + && cd "$t" && { diff -ruN a b > /home/learner/lab/files-and-directories/comparing-and-patching/feature.patch; test $? -eq 1; } && rm -rf "$t"
hints:
  - '`head -3 feature.patch` shows the names: `a/README` and `b/README`.'
  - 'From inside `project`, `-p1` strips the `a/` or `b/`, leaving names like `src/greet.sh`.'
  - 'Try it first with `--dry-run`. If `patch` asks for a file to patch, the `-p` or the directory is wrong.'
checks:
  - name: project holds the patched set of files
    run: cd /home/learner/lab/files-and-directories/comparing-and-patching/project && find . -type f | LC_ALL=C sort
    expect: |
      ./README
      ./docs/CHANGES
      ./src/greet.sh
      ./src/util.sh
  - name: with the colleague's contents
    run: cd /home/learner/lab/files-and-directories/comparing-and-patching/project && test -f docs/CHANGES && cat README src/greet.sh docs/CHANGES
    expect: |
      Greeter 1.1

      Run src/greet.sh to be greeted.
      See docs/CHANGES.
      #!/bin/sh
      echo Hello, world
      echo Have a good day
      1.1: greet.sh says more, and old.sh is gone
solution: |
  cd ~/lab/files-and-directories/comparing-and-patching/project
  head -3 ../feature.patch
  patch -p1 --dry-run < ../feature.patch
  patch -p1 < ../feature.patch
  find . -type f
```

```task
id: comm-both
title: Who is on both teams
goal: |
  `~/lab/files-and-directories/comparing-and-patching/team-a.txt` and `team-b.txt` list two teams' members, one name per line, in no order, and `team-a.txt` has some names twice. Write the names that are on both lists into `~/lab/files-and-directories/comparing-and-patching/both.txt`: sorted, one per line, each once. Leave the two lists as they are.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/comparing-and-patching
  cd /home/learner/lab/files-and-directories/comparing-and-patching && rm -f both.txt && printf 'omar\nkim\nlee\nzara\nomar\nava\nlee\nnoor\n' > team-a.txt && printf 'noor\nben\nomar\nava\ntom\nkim\n' > team-b.txt
hints:
  - '`comm` needs both files sorted; `<(sort team-a.txt)` hands it a sorted copy without changing the file.'
  - '`comm -12` prints only the lines that are in both.'
  - '`sort team-a.txt team-b.txt | uniq -d` looks right, and also prints a name that is twice in one list only.'
checks:
  - name: both.txt holds the four shared names
    run: cat /home/learner/lab/files-and-directories/comparing-and-patching/both.txt
    expect: |
      ava
      kim
      noor
      omar
  - name: the lists are as they were
    run: cd /home/learner/lab/files-and-directories/comparing-and-patching && test -f both.txt && head -3 team-a.txt team-b.txt
    expect: |
      ==> team-a.txt <==
      omar
      kim
      lee

      ==> team-b.txt <==
      noor
      ben
      omar
solution: |
  cd ~/lab/files-and-directories/comparing-and-patching
  comm -12 <(sort team-a.txt) <(sort team-b.txt)
  comm -12 <(sort team-a.txt) <(sort team-b.txt) > both.txt
  cat both.txt
```
