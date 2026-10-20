---
id: plumbing-diff-pipeline
title: "The plumbing diff pipeline"
summary: "Underneath `git diff` are three commands that each compare two definite things: `git diff-files` the index against the working tree, `git diff-index` a tree against the index or the working tree, and `git diff-tree` one tree against another. All three speak the raw format — a colon, two modes, two object names, a status letter and a path — and `git diff-pairs` turns that back into a patch, which is the whole pipeline in two commands."
minutes: 90
objectives:
  - "Name which two things each of `git diff-files`, `git diff-index` and `git diff-tree` compares"
  - "Read every field of a raw diff line, including what the all-zero object name means"
  - "Recurse into subdirectories with `-r`, and see what you get without it"
  - "Turn on rename detection with `-M` and read the similarity score"
  - "Diff a single commit against its parent, and the first commit with `--root`"
  - "Read `-z` raw output byte by byte and explain why a script wants it"
  - "Feed `git diff-tree -z --raw` into `git diff-pairs -z` to produce a patch"
  - "Recognise the two ways `git diff-pairs` refuses its input"
  - "Use `--name-status`, `--diff-filter`, `--stat` and `--quiet` from the plumbing side"
sources:
  - title: "git-diff-tree(1)"
    url: https://git-scm.com/docs/git-diff-tree
  - title: "git-diff-index(1)"
    url: https://git-scm.com/docs/git-diff-index
  - title: "git-diff-pairs(1)"
    url: https://git-scm.com/docs/git-diff-pairs
resources:
  - title: "git-diff-files(1)"
    url: https://git-scm.com/docs/git-diff-files
    kind: reference
    note: "The third of the trio, and the shortest manual page of the three."
  - title: "Git Internals — Plumbing and Porcelain"
    url: https://git-scm.com/book/en/v2/Git-Internals-Plumbing-and-Porcelain
    kind: article
    note: "Where the porcelain/plumbing split is drawn."
---

## Three commands, three comparisons

`git diff` is friendly because it guesses: with no arguments it compares the working tree with the index, with `--cached` the index with HEAD, with two commits those two trees. Underneath, three plumbing commands each compare exactly one pair and guess nothing.

| command | left side | right side |
| --- | --- | --- |
| `git diff-files` | the index | the working tree |
| `git diff-index <tree>` | that tree | the index and the working tree |
| `git diff-index --cached <tree>` | that tree | the index |
| `git diff-tree <tree> <tree>` | the first tree | the second |

Here is a repository with one change staged and one change only in the working tree:

```console runnable
$ git log --oneline
713b1ef book: an earlier opening
94ffed2 book: the opening page

$ git status --short
M  yard/bakery/bread.md
 M yard/mill/wheels.md

$ git ls-files --stage
100644 301c323d49bd2c4d8ed85e81beb543f5702e20ce 0	hours.md
100755 cbded7bc679120278accacba46ddc8749f3b4350 0	open.sh
100644 031f079cd4392a525571e3b5b34d845dd56486a1 0	yard/bakery/bread.md
100644 5b1b07f13e2bb7415e817f71692cb426264fee55 0	yard/bakery/pastries.md
100644 59665abdca04372c002c680460823423b980d4cc 0	yard/mill/stones.md
100644 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c 0	yard/mill/wheels.md
```

## The raw format

```console runnable
$ git diff-files
:100644 100644 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c 0000000000000000000000000000000000000000 M	yard/mill/wheels.md

$ git ls-files --stage yard/mill/wheels.md
100644 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c 0	yard/mill/wheels.md

$ git hash-object yard/mill/wheels.md
e1d21d9363a7b015856ad60ae5ecbbb12ef65beb

$ git diff-files hours.md
```

One line, and it is the format every one of these commands prints by default:

```
:100644 100644 2561a004…  0000000000…  M	yard/mill/wheels.md
 ^       ^      ^          ^           ^   ^
 |       |      |          |           |   path
 |       |      |          |           status letter
 |       |      |          destination object name
 |       |      source object name
 |       destination mode
 source mode
```

The colon at the start is there so a reader can tell a raw line from a patch line. The modes are the six-digit octal from the tree format. The status letter is `M` for modified, `A` for added, `D` for deleted, `T` for a change of type, `R` for a rename and `C` for a copy.

The destination object name is forty zeros, and that is the interesting part: `git diff-files` compares the index against *files on disk*, and a file on disk has no object name until someone hashes it. Rather than hash it — which on a big tree would cost more than the diff is worth — Git prints zeros, meaning "look at the file yourself". The `git hash-object` line above shows what the zeros stand for. Note too that `git diff-files hours.md` printed nothing at all: that path is identical in the index and on disk, so there is no line for it.

```console runnable
$ git diff-index --cached HEAD
:100644 100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 031f079cd4392a525571e3b5b34d845dd56486a1 M	yard/bakery/bread.md
```

`--cached` compares the named tree with the index and stops there, so only the staged change shows.

```console runnable
$ git diff-index HEAD
:100644 100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 031f079cd4392a525571e3b5b34d845dd56486a1 M	yard/bakery/bread.md
:100644 100644 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c 0000000000000000000000000000000000000000 M	yard/mill/wheels.md
```

Without `--cached` the same command compares the tree against the working tree, using the index as the source of stat data — so both changes show, and the one that lives only on disk again gets zeros. Those two commands are what `git status` is built from.

## Trees against trees

```console runnable
$ git diff-tree HEAD~1 HEAD
:100644 100644 a73183460a2c58182234890e77c181ef946c474f 301c323d49bd2c4d8ed85e81beb543f5702e20ce M	hours.md
:100644 000000 724ae128765646bb6e018c8971c1c9565417bbb9 0000000000000000000000000000000000000000 D	notes.md
:100644 100755 cbded7bc679120278accacba46ddc8749f3b4350 cbded7bc679120278accacba46ddc8749f3b4350 M	open.sh
:040000 040000 9b2e183de046a8ec8d998221933a30b6aee7baf9 b8cb813aab86d1fceb36c3e738ceb24760eb47a3 M	yard
```

Four lines for a commit that touched six paths, because without `-r` the comparison stops at the top level: everything under `yard` is summarised as one changed tree entry, mode `040000`. That is the cheap diff — comparing two tree object names is one string comparison, and an unchanged subtree is skipped entirely, however much is in it.

```console runnable
$ git diff-tree -r HEAD~1 HEAD
:100644 100644 a73183460a2c58182234890e77c181ef946c474f 301c323d49bd2c4d8ed85e81beb543f5702e20ce M	hours.md
:100644 000000 724ae128765646bb6e018c8971c1c9565417bbb9 0000000000000000000000000000000000000000 D	notes.md
:100644 100755 cbded7bc679120278accacba46ddc8749f3b4350 cbded7bc679120278accacba46ddc8749f3b4350 M	open.sh
:100644 000000 5b1b07f13e2bb7415e817f71692cb426264fee55 0000000000000000000000000000000000000000 D	yard/bakery/cakes.md
:000000 100644 0000000000000000000000000000000000000000 5b1b07f13e2bb7415e817f71692cb426264fee55 A	yard/bakery/pastries.md
:000000 100644 0000000000000000000000000000000000000000 59665abdca04372c002c680460823423b980d4cc A	yard/mill/stones.md
```

`-r` descends. Now the rename shows for what it literally is in the trees: `yard/bakery/cakes.md` deleted, `yard/bakery/pastries.md` added. Trees do not record renames — nothing in Git does.

```console runnable
$ git diff-tree -r -M HEAD~1 HEAD
:100644 100644 a73183460a2c58182234890e77c181ef946c474f 301c323d49bd2c4d8ed85e81beb543f5702e20ce M	hours.md
:100644 000000 724ae128765646bb6e018c8971c1c9565417bbb9 0000000000000000000000000000000000000000 D	notes.md
:100644 100755 cbded7bc679120278accacba46ddc8749f3b4350 cbded7bc679120278accacba46ddc8749f3b4350 M	open.sh
:100644 100644 5b1b07f13e2bb7415e817f71692cb426264fee55 5b1b07f13e2bb7415e817f71692cb426264fee55 R100	yard/bakery/cakes.md	yard/bakery/pastries.md
:000000 100644 0000000000000000000000000000000000000000 59665abdca04372c002c680460823423b980d4cc A	yard/mill/stones.md
```

`-M` turns on rename detection, which pairs up a deletion and an addition after the fact by comparing content. `R100` is the status plus a similarity score out of 100, and the line carries two paths: source, then destination. The score here is 100 because the content is byte-identical. Rename detection is a guess, it costs time, and [[merge-engine]] is where that guess starts to matter.

```console runnable
$ git diff-tree -r HEAD
713b1ef032159826e6d8ff5184ea06019a4357ba
:100644 100644 a73183460a2c58182234890e77c181ef946c474f 301c323d49bd2c4d8ed85e81beb543f5702e20ce M	hours.md
:100644 000000 724ae128765646bb6e018c8971c1c9565417bbb9 0000000000000000000000000000000000000000 D	notes.md
:100644 100755 cbded7bc679120278accacba46ddc8749f3b4350 cbded7bc679120278accacba46ddc8749f3b4350 M	open.sh
:100644 000000 5b1b07f13e2bb7415e817f71692cb426264fee55 0000000000000000000000000000000000000000 D	yard/bakery/cakes.md
:000000 100644 0000000000000000000000000000000000000000 5b1b07f13e2bb7415e817f71692cb426264fee55 A	yard/bakery/pastries.md
:000000 100644 0000000000000000000000000000000000000000 59665abdca04372c002c680460823423b980d4cc A	yard/mill/stones.md

$ git diff-tree -r --root HEAD~1
94ffed2f0444f913beda8f058dae0e6e5878253c
:000000 100644 0000000000000000000000000000000000000000 a73183460a2c58182234890e77c181ef946c474f A	hours.md
:000000 100644 0000000000000000000000000000000000000000 724ae128765646bb6e018c8971c1c9565417bbb9 A	notes.md
:000000 100644 0000000000000000000000000000000000000000 cbded7bc679120278accacba46ddc8749f3b4350 A	open.sh
:000000 100644 0000000000000000000000000000000000000000 6fcb3fa9811daf40a18595ff4b46c871736abc7f A	yard/bakery/bread.md
:000000 100644 0000000000000000000000000000000000000000 5b1b07f13e2bb7415e817f71692cb426264fee55 A	yard/bakery/cakes.md
:000000 100644 0000000000000000000000000000000000000000 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c A	yard/mill/wheels.md
```

Given one commit, `git diff-tree` prints the commit's own object name on a line of its own and then diffs it against its parent. `--root` makes the first commit in a history diff against nothing, so everything in it comes out as `A`. That one-commit form, with the leading object name, is exactly what `git log --raw` is printing for each commit.

## Why `-z` exists

```console runnable
$ git diff-tree -z -r HEAD~1 HEAD | od -c | sed -n "1,8p"
0000000   :   1   0   0   6   4   4       1   0   0   6   4   4       a
0000020   7   3   1   8   3   4   6   0   a   2   c   5   8   1   8   2
0000040   2   3   4   8   9   0   e   7   7   c   1   8   1   e   f   9
0000060   4   6   c   4   7   4   f       3   0   1   c   3   2   3   d
0000100   4   9   b   d   2   c   4   d   8   e   d   8   5   e   8   1
0000120   b   e   b   5   4   3   f   5   7   0   2   e   2   0   c   e
0000140       M  \0   h   o   u   r   s   .   m   d  \0   :   1   0   0
0000160   6   4   4       0   0   0   0   0   0       7   2   4   a   e
```

With `-z` the status letter is followed by a NUL instead of a tab, the path is followed by a NUL instead of a newline, and the path is never quoted or escaped. A path can contain a space, a tab, a newline or a quote; the default output escapes such names, and a script that splits on whitespace will get them wrong. NUL is the one byte a path cannot contain, so `-z` output can be parsed with no quoting rules at all. [[debugging-and-automation]] treats that as a rule rather than an option.

## From pairs back to a patch

Everything so far has been names and statuses — nothing has read a blob. `git diff-pairs` is the other half: it takes raw pairs on standard input and produces the actual diff.

```console runnable
$ git diff-tree -z -r HEAD~1 HEAD | git diff-pairs -z -p
diff --git a/hours.md b/hours.md
index a731834..301c323 100644
--- a/hours.md
+++ b/hours.md
@@ -1 +1 @@
-The yard opens at five.
+The yard opens at four.
diff --git a/notes.md b/notes.md
deleted file mode 100644
index 724ae12..0000000
--- a/notes.md
+++ /dev/null
@@ -1 +0,0 @@
-Old notes.
diff --git a/open.sh b/open.sh
old mode 100644
new mode 100755
diff --git a/yard/bakery/cakes.md b/yard/bakery/cakes.md
deleted file mode 100644
index 5b1b07f..0000000
--- a/yard/bakery/cakes.md
+++ /dev/null
@@ -1 +0,0 @@
-Cakes on Friday.
diff --git a/yard/bakery/pastries.md b/yard/bakery/pastries.md
new file mode 100644
index 0000000..5b1b07f
--- /dev/null
+++ b/yard/bakery/pastries.md
@@ -0,0 +1 @@
+Cakes on Friday.
diff --git a/yard/mill/stones.md b/yard/mill/stones.md
new file mode 100644
index 0000000..59665ab
--- /dev/null
+++ b/yard/mill/stones.md
@@ -0,0 +1 @@
+Stones from the quarry.
```

That is a complete patch for the two commits, produced by two commands that each do one thing. The point is not brevity — `git diff HEAD~1 HEAD` would have printed the same — but separation: a script can take the raw list, filter it, reorder it, drop paths it does not care about, and only then pay for the text of the ones that remain. Notice `open.sh`, which produced `old mode 100644 / new mode 100755` and no hunk at all, because its content never changed.

```console runnable
$ git diff-tree -z -r HEAD~1 HEAD | git diff-pairs -z --name-status | tr "\0" "\n"
M
hours.md
D
notes.md
M
open.sh
D
yard/bakery/cakes.md
A
yard/bakery/pastries.md
A
yard/mill/stones.md

$ git diff-tree -z -r HEAD~1 HEAD | git diff-pairs -z --numstat | tr "\0" "\n"
1	1	hours.md
0	1	notes.md
0	0	open.sh
0	1	yard/bakery/cakes.md
1	0	yard/bakery/pastries.md
1	0	yard/mill/stones.md
```

`diff-pairs` accepts the whole diff output family, so the same input can come out as a patch, as `--name-status`, as `--numstat`, as a diffstat. With `-z` the records it prints are NUL-terminated too, which is why `tr` is needed to make them readable here.

```console runnable
$ git diff-tree -r HEAD~1 HEAD | git diff-pairs
usage: working without -z is not supported

$ git diff-tree -r HEAD~1 HEAD | git diff-pairs -z
fatal: got EOF while reading path
```

It is strict about its input, in two different ways. Without `-z` it refuses outright — `usage: working without -z is not supported`, exit status 129 — because it would have to guess at quoted paths. Given `-z` but fed tab-and-newline input it starts parsing, runs off the end of the first record and dies with `fatal: got EOF while reading path`, exit status 128. The `-z` has to be on *both* commands.

## The rest of the family

```console runnable
$ git diff-tree -r --name-status HEAD~1 HEAD
M	hours.md
D	notes.md
M	open.sh
D	yard/bakery/cakes.md
A	yard/bakery/pastries.md
A	yard/mill/stones.md

$ git diff-tree -r --diff-filter=D --name-only HEAD~1 HEAD
notes.md
yard/bakery/cakes.md

$ git diff-tree -r --stat HEAD~1 HEAD
 hours.md                | 2 +-
 notes.md                | 1 -
 open.sh                 | 0
 yard/bakery/cakes.md    | 1 -
 yard/bakery/pastries.md | 1 +
 yard/mill/stones.md     | 1 +
 6 files changed, 3 insertions(+), 3 deletions(-)
```

`--name-status`, `--diff-filter` and `--stat` work on the plumbing commands just as they do on `git diff`, because they are all the same diff machinery with different front doors. `--diff-filter=D` selected only the deletions.

```console runnable
$ git diff-index --quiet HEAD

$ git diff-files --quiet hours.md
```

`--quiet` prints nothing and answers with the exit status: 1 when there is a difference, 0 when there is none. That is the cheapest question a script can ask, and it is how a hook decides whether there is anything staged at all — [[hooks-and-policy]] uses it that way.

```console runnable
$ git rev-parse HEAD^{tree}
28c6710b2edbb114eb5587e9175f7f9f8a412720

$ git diff-index --cached 28c6710b2edbb114eb5587e9175f7f9f8a412720
:100644 100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 031f079cd4392a525571e3b5b34d845dd56486a1 M	yard/bakery/bread.md
```

`git diff-index` wants a tree, and a commit is accepted because it names one. Giving it the tree object directly works just as well, which matters when what you have is a tree you built by hand rather than a commit.

```console runnable
$ rm open.sh

$ ln -s hours.md open.sh

$ git add open.sh

$ git diff-index --cached -r HEAD
:100755 120000 cbded7bc679120278accacba46ddc8749f3b4350 7ec9b2233f8f7e9b5a970dc10ebe6108b5e6e785 T	open.sh
:100644 100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 031f079cd4392a525571e3b5b34d845dd56486a1 M	yard/bakery/bread.md

$ git reset -q -- open.sh

$ rm open.sh

$ git checkout-index -f open.sh

$ git status --short
M  yard/bakery/bread.md
 M yard/mill/wheels.md
```

And there is the sixth status letter. Replacing the script with a symlink changed the mode from `100755` to `120000`, and Git calls that `T` — a type change, which is neither a modification of the content nor a delete-and-add. The last three commands put the file back, and the working tree is as it was.

## Practice

```task
id: diff-three-comparisons
title: Three comparisons, three files
goal: |
  Work in `~/lab/index-and-tree-plumbing/diffthree/book`.

  There is one change staged and one change only in the working tree. Using the three plumbing commands — not `git diff` and not `git status` — write their raw output into three files beside the book:

  - `../files.txt`: the index against the working tree;
  - `../cached.txt`: HEAD against the index;
  - `../both.txt`: HEAD against the working tree.
hints:
  - '`git diff-files` takes no arguments here.'
  - '`git diff-index` needs a tree to compare against, and `--cached` to stop at the index.'
  - 'Redirect each one into its file; do not add anything else to them.'
checks:
  - name: The index against the working tree
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffthree && cat files.txt"
    expect: |
      :100644 100644 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c 0000000000000000000000000000000000000000 M	yard/mill/wheels.md
  - name: HEAD against the index
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffthree && cat cached.txt"
    expect: |
      :100644 100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 031f079cd4392a525571e3b5b34d845dd56486a1 M	yard/bakery/bread.md
  - name: HEAD against the working tree
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffthree && cat both.txt"
    expect: |
      :100644 100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 031f079cd4392a525571e3b5b34d845dd56486a1 M	yard/bakery/bread.md
      :100644 100644 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c 0000000000000000000000000000000000000000 M	yard/mill/wheels.md
  - name: One line, one line, two lines
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffthree && test -s both.txt && cat files.txt cached.txt both.txt | wc -l"
    expect: "4"
setup: |
  DIFF_DIR=/home/learner/lab/index-and-tree-plumbing/diffthree
  @include shared/diff-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/diffthree/book
  git diff-files > ../files.txt
  git diff-index --cached HEAD > ../cached.txt
  git diff-index HEAD > ../both.txt
  cat ../files.txt ../cached.txt ../both.txt
```

```task
id: diff-find-the-rename
title: Make the rename appear
goal: |
  Work in `~/lab/index-and-tree-plumbing/diffrename/book`.

  Compare the two commits with `git diff-tree`, recursively, and write into `../names.txt` the name-and-status output **with rename detection on**. Then write into `../deleted.txt` just the names of the paths the commit deleted, with rename detection **off**.
hints:
  - '`-M` turns rename detection on; `--name-status` is the shape you want.'
  - 'Without `-M`, a rename is a delete plus an add.'
  - '`--diff-filter=D --name-only` gives the deletions and nothing else.'
checks:
  - name: The rename is one line now
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffrename && cat names.txt"
    expect: |
      M	hours.md
      D	notes.md
      M	open.sh
      R100	yard/bakery/cakes.md	yard/bakery/pastries.md
      A	yard/mill/stones.md
  - name: Five lines with detection, six without
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffrename && test -s names.txt && cd book && git diff-tree -r -M --name-status HEAD~1 HEAD | wc -l && git diff-tree -r --name-status HEAD~1 HEAD | wc -l"
    expect: |
      5
      6
  - name: The deletions, seen plainly
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffrename && cat deleted.txt"
    expect: |
      notes.md
      yard/bakery/cakes.md
  - name: And the similarity score says identical
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffrename && test -s deleted.txt && grep -c '^R100' names.txt"
    expect: "1"
setup: |
  DIFF_DIR=/home/learner/lab/index-and-tree-plumbing/diffrename
  @include shared/diff-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/diffrename/book
  git diff-tree -r -M --name-status HEAD~1 HEAD > ../names.txt
  git diff-tree -r --diff-filter=D --name-only HEAD~1 HEAD > ../deleted.txt
  cat ../names.txt ../deleted.txt
```

```task
id: diff-run-the-pipeline
title: Raw pairs in, patch out
goal: |
  Work in `~/lab/index-and-tree-plumbing/diffpairs/book`.

  Produce the patch between the two commits by piping `git diff-tree` into `git diff-pairs`, and save it in `../patch.txt`.

  Then collect the two ways `diff-pairs` refuses bad input into `../refusals.txt`, one line each, in this order: the last line it prints when you leave `-z` off it entirely, then the last line it prints when `-z` is given to it but not to `git diff-tree`.
hints:
  - 'The producing command needs `-z -r` and the raw format; `diff-pairs` needs `-z -p`.'
  - 'The refusals go to standard error: `2>&1 | tail -1`.'
  - 'Append the second one rather than overwriting the first.'
checks:
  - name: The patch starts with the hours change
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffpairs && sed -n '1,6p' patch.txt"
    expect: |
      diff --git a/hours.md b/hours.md
      index a731834..301c323 100644
      --- a/hours.md
      +++ b/hours.md
      @@ -1 +1 @@
      -The yard opens at five.
  - name: Six files in it
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffpairs && grep -c '^diff --git' patch.txt"
    expect: "6"
  - name: Including the mode change with no hunk
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffpairs && test -s patch.txt && grep -c 'old mode 100644' patch.txt"
    expect: "1"
  - name: The two refusals
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffpairs && cat refusals.txt"
    expect: |
      usage: working without -z is not supported
      fatal: got EOF while reading path
setup: |
  DIFF_DIR=/home/learner/lab/index-and-tree-plumbing/diffpairs
  @include shared/diff-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/diffpairs/book
  git diff-tree -z -r HEAD~1 HEAD | git diff-pairs -z -p > ../patch.txt
  git diff-tree -r HEAD~1 HEAD | git diff-pairs 2>&1 | tail -1 > ../refusals.txt
  git diff-tree -r HEAD~1 HEAD | git diff-pairs -z 2>&1 | tail -1 >> ../refusals.txt
  cat ../refusals.txt
```

```task
id: diff-account-for-the-zeros
title: Account for the zeros
goal: |
  Work in `~/lab/index-and-tree-plumbing/diffzeros/book`.

  For `yard/mill/wheels.md`, write three one-line files beside the book:

  - `../indexed.txt`: the object name the index holds for it;
  - `../worktree.txt`: the object name its current contents would have;
  - `../zeros.txt`: the destination object name `git diff-files` prints for it.

  Take each one from a command, not from reading a number off the screen and typing it.
hints:
  - '`git ls-files --stage` gives the index entry; the object name is its second field.'
  - '`git hash-object` on the path hashes what is on disk without writing anything.'
  - 'The raw line has six fields; the destination object name is the fourth.'
checks:
  - name: What the index holds
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffzeros && cat indexed.txt"
    expect: "2561a0045b0e6ed8e800fe56f0cedcaa08f9625c"
  - name: What is on disk
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffzeros && cat worktree.txt"
    expect: "e1d21d9363a7b015856ad60ae5ecbbb12ef65beb"
  - name: And what the diff printed instead
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffzeros && cat zeros.txt"
    expect: "0000000000000000000000000000000000000000"
  - name: The hash was never written to the store
    run: "cd /home/learner/lab/index-and-tree-plumbing/diffzeros && test -s zeros.txt && cd book && git cat-file -t e1d21d9363a7b015856ad60ae5ecbbb12ef65beb 2>&1 | tail -1"
    expect: "fatal: git cat-file: could not get object info"
setup: |
  DIFF_DIR=/home/learner/lab/index-and-tree-plumbing/diffzeros
  @include shared/diff-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/diffzeros/book
  git ls-files --stage yard/mill/wheels.md | awk '{print $2}' > ../indexed.txt
  git hash-object yard/mill/wheels.md > ../worktree.txt
  git diff-files yard/mill/wheels.md | awk '{print $4}' > ../zeros.txt
  cat ../indexed.txt ../worktree.txt ../zeros.txt
```

## Check yourself

```quiz
id: diff-which-pair
question: "Which two things does `git diff-index --cached HEAD` compare?"
options:
  - id: a
    text: "HEAD's tree against the index"
    correct: true
  - id: b
    text: "HEAD's tree against the working tree"
  - id: c
    text: "The index against the working tree"
  - id: d
    text: "HEAD against its parent"
explanation: |
  Drop the `--cached` and the right-hand side becomes the working tree instead. The index-against-working-tree comparison is `git diff-files`, and tree-against-tree is `git diff-tree`; between the three of them every pair is covered, and none of them guesses which you meant.
```

```quiz
id: diff-the-zeros
question: "A raw line from `git diff-files` has `0000000000000000000000000000000000000000` where the destination object name goes. What do the zeros mean?"
options:
  - id: a
    text: "The file on disk has not been hashed, so there is no object name to print — read the file if you need one"
    correct: true
  - id: b
    text: "The file is empty"
  - id: c
    text: "The file was deleted"
  - id: d
    text: "The object is missing from the object store and the repository is damaged"
explanation: |
  Hashing every changed file just to print its name would make the diff cost as much as reading the whole working tree. Zeros are the format's way of saying "this side is a file, not an object". A deletion is shown by the destination *mode* being `000000` as well, which is how you tell the two apart.
```

```quiz
id: diff-recursive
question: "`git diff-tree HEAD~1 HEAD` prints a line with mode `040000` on both sides and the path `yard`. Why?"
options:
  - id: a
    text: "Without `-r` the comparison stops at the top level, so a changed subtree is reported as one changed entry"
    correct: true
  - id: b
    text: "The directory's permissions changed"
  - id: c
    text: "A submodule lives at `yard`"
  - id: d
    text: "The subtree is corrupt and could not be read"
explanation: |
  `040000` is the mode a tree entry has in its parent tree. Stopping there is the cheap comparison: two subtrees with the same object name are identical, whatever they contain, so an unchanged directory is dismissed with one string comparison. `-r` says to open the changed ones and keep going.
```

```quiz
id: diff-pairs-z
question: "`git diff-tree -r HEAD~1 HEAD | git diff-pairs -z` dies with `fatal: got EOF while reading path`. What is wrong?"
options:
  - id: a
    text: "The producing side was not given `-z`, so its records are tab- and newline-separated and `diff-pairs` runs off the end of the first one"
    correct: true
  - id: b
    text: "`diff-pairs` cannot read from a pipe"
  - id: c
    text: "`-r` and `-z` cannot be used together"
  - id: d
    text: "One of the commits is missing from the object store"
explanation: |
  `-z` is a property of the data, so both ends have to agree on it: `git diff-tree -z` to produce NUL-separated records and `git diff-pairs -z` to read them. Left off the reading end entirely, `diff-pairs` refuses up front instead, with `usage: working without -z is not supported`.
```
