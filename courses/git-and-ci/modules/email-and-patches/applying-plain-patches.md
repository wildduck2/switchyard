---
id: applying-plain-patches
title: "Applying plain patches"
summary: "A patch is a text file that describes a change, and git apply is the program that puts it into a working tree. This lesson reads a patch header field by field, checks a patch before applying it, applies it to the working tree, the index or both, reverses it, falls back to a three-way merge when the context has moved, collects a rejected hunk, fixes trailing whitespace, carries a binary change with git diff --binary, and strips the right number of path components from a patch written without prefixes."
minutes: 70
objectives:
  - "Read a unified diff header: the diff line, the index line with its blob hashes, the file names and the hunk header"
  - "Inspect a patch with git apply --check, --stat, --numstat and --summary before touching anything"
  - "Apply to the working tree, to the index with --index or --cached, and reverse with -R"
  - "Recognise what git apply means by a patch that does not apply, and fall back to --3way"
  - "Read a three-way conflict and a .rej file from --reject"
  - "Handle trailing whitespace with --whitespace=error and --whitespace=fix"
  - "Carry a binary change with git diff --binary, and know why a plain binary diff cannot apply"
  - "Strip the right number of leading path components with -p"
sources:
  - title: "git-apply(1)"
    url: https://git-scm.com/docs/git-apply
  - title: "git-diff(1), generating patch text"
    url: https://git-scm.com/docs/git-diff#generate_patch_text_with_p
  - title: "Pro Git, chapter 5.3, maintaining a project"
    url: https://git-scm.com/book/en/v2/Distributed-Git-Maintaining-a-Project
resources:
  - title: "git-apply(1), --3way"
    url: https://git-scm.com/docs/git-apply#Documentation/git-apply.txt---3way
    kind: reference
    note: "Falls back to a three-way merge using the blobs named in the index line, so the preimage has to be in the object database."
  - title: "git-apply(1), --whitespace"
    url: https://git-scm.com/docs/git-apply#Documentation/git-apply.txt---whitespaceltactiongt
    kind: reference
    note: "warn, error, fix and nowarn; apply.whitespace sets the default for a repository."
  - title: "gitdiffcore(7)"
    url: https://git-scm.com/docs/gitdiffcore
    kind: reference
    note: "Where the diff that becomes a patch is produced, before it is formatted."
---

## A patch is a file, and applying it is a separate job

Two people who cannot reach each other's repositories can still work together, because a change can be written down. A patch is that writing-down: a text file that says which files changed, where in them, and what the lines were before and after.

Everything in this lesson is about the second half — taking that file and putting the change into a tree. `git apply` is the program for it, and it is deliberately strict. It is not `patch(1)`: it will not guess, it will not apply half of a hunk, and if the file it is looking at is not the file the patch was made from, it stops and says so. That strictness is what makes it safe to run on somebody else's patch.

The patch format itself is worth reading closely, because every field in it does something later.

## What the lab holds

```console runnable
$ pwd
/home/learner/lab/email-and-patches/plain

$ ls -A
book
supplied

$ ls supplied
keys.patch
steam.diff
sweep.patch

$ git -C book log --oneline --all
cbe77de Open the yard earlier
dc35723 Move the compost day
022193d Start the yard book

$ git -C book status --short

$ cat book/yard.md
The yard opens at half past four.
The gate is locked at nine.
The compost goes out on Thursday.
The market starts at seven.
The oven is lit at four.
The board is printed on Monday.

$ od -An -c book/stamp.bin
 211   P   N   G  \r  \n 032  \n  \0 001 002 003  \0 004

$ cd book
```

A repository with two branches that have both moved since they parted, three patches somebody sent, and a small binary file. The clone is on `main`, and `edits` holds a commit that was never merged.

## Writing a patch down

```console runnable
$ sed -i '3s/Thursday/Wednesday/' yard.md

$ git diff > ../compost.patch

$ git restore yard.md

$ git status --short

$ cat ../compost.patch
diff --git a/yard.md b/yard.md
index a67216e..1ba18c1 100644
--- a/yard.md
+++ b/yard.md
@@ -1,6 +1,6 @@
 The yard opens at half past four.
 The gate is locked at nine.
-The compost goes out on Thursday.
+The compost goes out on Wednesday.
 The market starts at seven.
 The oven is lit at four.
 The board is printed on Monday.
```

The change was made, written to a file and then thrown away: the tree is clean again and the change exists only as text. That is the position a contributor is in after sending a patch, and the position a maintainer is in before applying one.

The patch itself has five parts worth naming:

- `diff --git a/yard.md b/yard.md` — the header Git writes, naming the file before and after with the conventional `a/` and `b/` prefixes.
- `index a67216e..1ba18c1 100644` — the blob hash before, the blob hash after, and the file mode. This line is what makes a three-way fallback possible later.
- `--- a/yard.md` and `+++ b/yard.md` — the old and new file names, as `diff -u` writes them.
- `@@ -1,6 +1,6 @@` — the hunk header: six lines starting at line 1 before, six lines starting at line 1 after.
- The hunk body: context lines with a leading space, removals with `-`, additions with `+`.

The three context lines above and below the change are not decoration. They are how `git apply` finds the right place, and how it decides that the file has moved on too far to apply the change at all.

## Looking before leaping

```console runnable
$ git apply --check ../compost.patch

$ git apply --stat ../compost.patch
 yard.md |    2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git apply --numstat ../compost.patch
1	1	yard.md

$ git apply -v --check ../compost.patch
Checking patch yard.md...

$ cat ../supplied/keys.patch
diff --git a/keys.md b/keys.md
new file mode 100644
index 0000000..f350066
--- /dev/null
+++ b/keys.md
@@ -0,0 +1 @@
+The spare key is with the oven fitter.

$ git apply --summary ../supplied/keys.patch
 create mode 100644 keys.md

$ git apply --stat ../supplied/keys.patch
 keys.md |    1 +
 1 file changed, 1 insertion(+)
```

`--check` applies nothing and says nothing when the patch would apply. Silence is the answer. It is the one command to run before any patch from outside.

`--stat`, `--numstat` and `--summary` describe the patch rather than the repository: how many lines, in which files, and what structural changes it makes. The supplied `keys.patch` creates a file that does not exist here, which `--summary` reports as `create mode 100644 keys.md` — `--stat` alone would not have told you that a new file was involved.

`-v` adds a line per file as the work happens, which is how to see where a large patch stopped.

## Applying, and undoing

```console runnable
$ git apply ../compost.patch

$ git status --short
 M yard.md

$ sed -n '3p' yard.md
The compost goes out on Wednesday.

$ git apply --check ../compost.patch
error: patch failed: yard.md:1
error: yard.md: patch does not apply

$ git apply -R ../compost.patch

$ git status --short
```

Plain `git apply` writes to the working tree and nothing else: `git status` shows the file modified but not staged. That is the default on purpose, because the normal next step is to look at what arrived before adding it.

The second `--check` is the lesson inside the lesson. The same patch, the same repository, and now it does not apply — because it has already been applied, so the context the patch expects is not what the file says. A patch is a statement about a specific before-state.

`-R` reverses the patch: every `+` line is removed and every `-` line is put back. It is the clean way to undo an application, and `--check -R` asks whether a patch has already been applied.

## The index, the working tree, or both

```console runnable
$ git apply --index ../compost.patch

$ git status --short
M  yard.md

$ git apply -R --index ../compost.patch

$ git apply --cached ../compost.patch

$ git status --short
MM yard.md

$ git show :yard.md | sed -n '3p'
The compost goes out on Wednesday.

$ sed -n '3p' yard.md
The compost goes out on Thursday.

$ git reset -q --hard
```

Three different jobs, three different flags:

- plain, the working tree only;
- `--index`, the working tree and the index together, so the change arrives staged and `git status` shows `M ` in the first column;
- `--cached`, the index only, leaving the file on disk untouched — which is why `git show :yard.md` and the file itself now disagree, and why `git status` shows `MM`.

`--cached` is what a tool uses when it wants to build a commit without disturbing anybody's working tree. `--index` is what a maintainer uses when the next command is `git commit`.

## When the file has moved on

```console runnable
$ git log --oneline --graph main edits
* cbe77de Open the yard earlier
| * dc35723 Move the compost day
|/  
* 022193d Start the yard book

$ git merge-base main edits
022193db3071d00dcb12769ec06b9fdc4d551dbd

$ git diff main...edits > ../edits.patch

$ cat ../edits.patch
diff --git a/yard.md b/yard.md
index 47ece36..191c846 100644
--- a/yard.md
+++ b/yard.md
@@ -1,6 +1,6 @@
 The yard opens at five.
 The gate is locked at nine.
-The compost goes out on Thursday.
+The compost goes out on Wednesday.
 The market starts at seven.
 The oven is lit at four.
 The board is printed on Monday.

$ git apply ../edits.patch
error: patch failed: yard.md:1
error: yard.md: patch does not apply
```

This is the patch a contributor would actually send. They branched at `022193d` and changed one line, so their patch is the difference between the branch point and their work — `main...edits` with three dots, which is the merge base rather than the current tip.

`main` has changed too, and on a line that the patch carries as context. So the context no longer matches, and `git apply` refuses. Note what it says: `patch failed: yard.md:1` names the line the hunk starts at, and `patch does not apply` is the verdict for the file. Nothing was written.

## The three-way fallback

```console runnable
$ git apply --3way ../edits.patch
Applied patch to 'yard.md' cleanly.

$ git status --short
M  yard.md

$ sed -n '1,4p' yard.md
The yard opens at half past four.
The gate is locked at nine.
The compost goes out on Wednesday.
The market starts at seven.

$ git reset -q --hard
```

`--3way` is the answer, and the reason it works is in the `index` line. The patch names the blob it was made from; Git looks that blob up in its own object database, finds it there — both sides share history — and then does an ordinary three-way merge between the preimage, the patch's result and the current file. Two changes on different lines merge without trouble.

Two consequences worth keeping. The result is staged, as the `M ` in the first column shows, because a three-way merge has to go through the index. And a patch from somebody whose history you do not have cannot be merged this way: without the preimage blob, there is nothing to merge against, and `git apply --3way` can only tell you so.

## When the three-way merge cannot decide

```console runnable
$ sed -i '3s/Thursday./Thursday, early./' yard.md

$ git commit -q -a -m 'Say the compost goes early'

$ git apply --3way ../edits.patch
Applied patch to 'yard.md' with conflicts.
U yard.md

$ git status --short
UU yard.md

$ sed -n '1,8p' yard.md
The yard opens at half past four.
The gate is locked at nine.
<<<<<<< ours
The compost goes out on Thursday, early.
=======
The compost goes out on Wednesday.
>>>>>>> theirs
The market starts at seven.

$ git diff --name-only --diff-filter=U
yard.md

$ git reset -q --hard
```

Now both sides have changed the same line, which no merge can resolve on its own. The patch is applied as far as it can be, the file is left with conflict markers, `git status` shows `UU` — unmerged on both sides — and the exit status is not zero.

`ours` is what the repository had; `theirs` is what the patch wanted. From here it is ordinary conflict work: edit the file, `git add` it, carry on. The important part is that nothing was silently chosen.

## Rejected hunks

```console runnable
$ git apply --reject ../edits.patch
Checking patch yard.md...
error: while searching for:
The yard opens at five.
The gate is locked at nine.
The compost goes out on Thursday.
The market starts at seven.
The oven is lit at four.
The board is printed on Monday.

error: patch failed: yard.md:1
Applying patch yard.md with 1 reject...
Rejected hunk #1.

$ git status --short
?? yard.md.rej

$ cat yard.md.rej
diff a/yard.md b/yard.md	(rejected hunks)
@@ -1,6 +1,6 @@
 The yard opens at five.
 The gate is locked at nine.
-The compost goes out on Thursday.
+The compost goes out on Wednesday.
 The market starts at seven.
 The oven is lit at four.
 The board is printed on Monday.

$ rm -f yard.md.rej
```

The conflicting commit from the last section is still in place, so the same patch still does not fit. `--reject` is the other way out: apply every hunk that fits and write the ones that do not into a `.rej` file beside the original. This patch has one hunk and it does not fit, so nothing was applied and one hunk was rejected.

The `.rej` file is a patch in its own right, in the same format. The old way of working with it is to open both files side by side and make the change by hand; the error message's `while searching for:` block, printed above, shows exactly what Git was looking for and could not find.

## Whitespace

```console runnable
$ cat ../supplied/sweep.patch
diff --git a/yard.md b/yard.md
index a67216e..6dbe366 100644
--- a/yard.md
+++ b/yard.md
@@ -4,3 +4,4 @@ The compost goes out on Thursday.
 The market starts at seven.
 The oven is lit at four.
 The board is printed on Monday.
+The last sweep is at eight.   

$ git apply ../supplied/sweep.patch
../supplied/sweep.patch:9: trailing whitespace.
The last sweep is at eight.   
warning: 1 line adds whitespace errors.

$ tail -1 yard.md | cat -A
The last sweep is at eight.   $

$ git checkout -q -- yard.md

$ git apply --whitespace=error ../supplied/sweep.patch
../supplied/sweep.patch:9: trailing whitespace.
The last sweep is at eight.   
error: 1 line adds whitespace errors.

$ git apply --whitespace=fix ../supplied/sweep.patch
../supplied/sweep.patch:9: trailing whitespace.
The last sweep is at eight.   
warning: 1 line applied after fixing whitespace errors.

$ tail -1 yard.md | cat -A
The last sweep is at eight.$

$ git checkout -q -- yard.md
```

The supplied patch adds a line with three trailing spaces. By default `git apply` applies it and warns, naming the line in the patch file. `--whitespace=error` refuses the patch instead, and `--whitespace=fix` applies it with the trailing whitespace removed — the file ends up with the line, trimmed.

`cat -A` is how to see it: `$` marks the end of each line, so the difference between `eight.   $` and `eight.$` is visible rather than a matter of faith. A repository can set `apply.whitespace` to pick a default for everybody working in it.

## Binary files

```console runnable
$ printf '\211PNG\r\n\032\n\000\005\006\007\000\010' > stamp.bin

$ git diff
diff --git a/stamp.bin b/stamp.bin
index 7eacfe8..9a7a2a9 100644
Binary files a/stamp.bin and b/stamp.bin differ

$ git diff > ../stamp-plain.patch

$ git diff --binary > ../stamp.patch

$ cat ../stamp.patch
diff --git a/stamp.bin b/stamp.bin
index 7eacfe8cac4bd1cb6cf06af41960eb5e18b9a58b..9a7a2a9d002714e0247d0e6d9ddda53d992e372a 100644
GIT binary patch
literal 14
VcmeAS@N?(olHy`uWn*XH000z`0mJ|R

literal 14
VcmeAS@N?(olHy`uWMXDu0RR+T0ki-B


$ git checkout -q -- stamp.bin

$ git apply --check ../stamp-plain.patch
error: cannot apply binary patch to 'stamp.bin' without full index line
error: stamp.bin: patch does not apply

$ git apply --stat ../stamp.patch
 stamp.bin |  Bin
 1 file changed, 0 insertions(+), 0 deletions(-)

$ git apply ../stamp.patch

$ od -An -c stamp.bin
 211   P   N   G  \r  \n 032  \n  \0 005 006  \a  \0  \b

$ git apply -R ../stamp.patch

$ od -An -c stamp.bin
 211   P   N   G  \r  \n 032  \n  \0 001 002 003  \0 004
```

`git diff` on a binary file says only that the files differ, because there is nothing useful to show line by line. A patch like that is a description, not a change: `git apply` reads it, sees that it has no content to install and no full index line to fall back on, and refuses.

`git diff --binary` writes the real thing. The index line now carries full forty-character hashes instead of abbreviations, and the body is a `GIT binary patch` section with two `literal` blocks in base85 — the forward direction and the reverse, which is what makes `-R` work on a binary patch too. `--stat` has nothing to count, so it prints `Bin`.

Applied, the bytes change; reversed, they change back. `od -An -c` is the way to look at a file that is not text.

## Prefixes and -p

```console runnable
$ cat ../supplied/steam.diff
diff --git oven.md oven.md
index f4df13f..16cd9bb 100644
--- oven.md
+++ oven.md
@@ -1,2 +1,3 @@
 Deck oven: 40 minutes
 Rack oven: 25 minutes
+Steam: 3 seconds

$ git apply --check ../supplied/steam.diff
error: git diff header lacks filename information when removing 1 leading pathname component (line 5)

$ git apply -p0 --check ../supplied/steam.diff

$ git apply -p0 ../supplied/steam.diff

$ cat oven.md
Deck oven: 40 minutes
Rack oven: 25 minutes
Steam: 3 seconds

$ git checkout -q -- oven.md
```

The `a/` and `b/` prefixes exist so that a patch can be applied from the top of a tree with one level stripped, which is `-p1`, the default. The supplied `steam.diff` was written with `--no-prefix`, so the paths in it are already relative to the repository root, and stripping one component leaves nothing — which is exactly what the error says.

`-p0` strips nothing and the patch applies. The same flag handles patches made inside a subdirectory or exported from another tool, and `--directory=<dir>` prepends a path when a patch has to land somewhere else entirely.

## Where things ended up

```console runnable
$ git status --short

$ git log --oneline
3447c4d Say the compost goes early
cbe77de Open the yard earlier
022193d Start the yard book

$ ls -A ..
book
compost.patch
edits.patch
stamp-plain.patch
stamp.patch
supplied
```

The repository is clean, and `main` is three commits long — the newest is the one the conflict demonstration committed. The lab folder holds the patches that were written along the way, including the plain binary diff that could not be applied. Everything in this lesson happened without a remote, a network or a second repository, which is the point of patches: the change travels as a file, by any means at all.

The next lesson turns a whole series of commits into numbered patch files with a cover letter, and the one after that applies such a series with `git am`. Hooks that reject a patch's content belong to [[hooks-and-policy]].

## The whole loop

1. A patch is a text file: a `diff --git` header, an `index` line with the blob hashes and mode, the two file names, and one or more hunks with context.
2. `git apply --check` is free and silent when the patch would apply. Run it first on anything from outside.
3. `--stat`, `--numstat` and `--summary` describe the patch; `--summary` is the one that reports new files, deletions, renames and mode changes.
4. Plain `git apply` touches the working tree, `--index` touches both, `--cached` touches the index only.
5. `-R` reverses a patch, and `--check -R` asks whether it is already applied.
6. A patch that no longer matches its context fails outright; `--3way` merges it using the blob named in the index line, when that blob is in the object database, and stages the result.
7. A three-way merge that cannot decide leaves conflict markers and an unmerged index entry; `--reject` instead writes the hunks that did not fit into a `.rej` file.
8. `--whitespace=error` and `--whitespace=fix` decide what happens to whitespace errors a patch introduces.
9. A binary change needs `git diff --binary`; a plain binary diff cannot be applied.
10. `-p<n>` says how many leading path components to strip; `-p1` is the default because of the `a/` and `b/` prefixes.

```quiz
id: patch-check-silence
question: "You run `git apply --check somebody.patch` and nothing is printed. What happened?"
options:
  - text: "Nothing was changed, and the patch would apply to this tree"
    correct: true
  - "The patch was applied, quietly"
  - "The patch is empty"
  - "The check was skipped because the tree is clean"
explain: "`--check` applies nothing. Silence is success; a failure prints the file and the line the hunk starts at."
```

```quiz
id: patch-cached-vs-index
question: "You want the change staged but the file on disk left exactly as it is, so a build that is running is not disturbed. Which flag?"
options:
  - text: "git apply --cached"
    correct: true
  - "git apply --index"
  - "git apply --3way"
  - "git apply -R"
explain: "`--cached` writes the index only. `--index` writes both, which is what you want when the next command is a commit."
```

```quiz
id: patch-3way-requires
question: "`git apply` refuses a patch, and `git apply --3way` of the same patch also fails, saying it cannot fall back. What is most likely missing?"
options:
  - text: "The blob named in the patch's index line is not in this repository's object database"
    correct: true
  - "The patch was made with a different version of Git"
  - "The working tree is clean, so there is nothing to merge"
  - "The patch has no hunk header"
explain: "The three-way fallback merges against the preimage blob. Without any shared history, that object is not there and there is nothing to merge against."
```

```quiz
id: patch-binary-why
question: "Why can a patch that says `Binary files a/stamp.bin and b/stamp.bin differ` not be applied?"
options:
  - text: "It describes that the files differ without carrying the new content, and it has no full index line to reconstruct it from"
    correct: true
  - "Binary patches must always be applied with -p0"
  - "git apply refuses to write any file it considers binary"
  - "The file has to be added with git add --binary first"
explain: "`git diff --binary` is what writes the content, as base85 literal blocks for both directions."
```

```task
id: patch-stage-without-touching-the-file
title: Stage a change the file does not have
goal: |
  In `book`, change the third line of `yard.md` so that the compost goes out on Wednesday, write that change to `compost.patch` in the lab folder beside the repository, and put the working file back the way it was.

  Then apply the patch so that the change is staged and the file on disk still says Thursday.
hints:
  - 'git diff with no arguments describes what the working tree has that the index does not.'
  - 'git restore puts a file back to what the index holds.'
  - 'One of git apply --index and git apply --cached leaves the file on disk alone.'
setup: |
  PATCH_DIR=/home/learner/lab/email-and-patches/patch-stage
  @include shared/patch-start.sh
checks:
  - name: The index has Wednesday and the file on disk still says Thursday
    run: cd /home/learner/lab/email-and-patches/patch-stage/book && git show :yard.md | sed -n '3p' && sed -n '3p' yard.md
    expect: |
      The compost goes out on Wednesday.
      The compost goes out on Thursday.
  - name: The patch beside the repository holds the change
    run: grep -c '^+The compost goes out on Wednesday.$' /home/learner/lab/email-and-patches/patch-stage/compost.patch
    expect: |
      1
solution: |
  cd ~/lab/email-and-patches/patch-stage/book
  sed -i '3s/Thursday/Wednesday/' yard.md
  git diff > ../compost.patch
  git restore yard.md
  git apply --check ../compost.patch
  git apply --cached ../compost.patch
  git status --short
```

```task
id: patch-three-way-merge
title: Apply a patch whose context moved
goal: |
  The branch `edits` holds one commit that `main` does not, and `main` has moved on since the branch left it.

  Write the patch the contributor would have sent — the difference between the point where the branch left `main` and the branch tip — to `edits.patch` in the lab folder. Confirm for yourself that it no longer applies on its own, then apply it with the three-way fallback so that both changes are in `yard.md` and the result is staged.
hints:
  - 'git merge-base names the commit the branch left from, and git diff has a three-dot form that uses it.'
  - 'git apply --check tells you whether a patch applies without changing anything.'
  - 'The fallback uses the blob hashes in the index line, so it needs the preimage object, which this repository has.'
setup: |
  PATCH_DIR=/home/learner/lab/email-and-patches/patch-3way
  @include shared/patch-start.sh
checks:
  - name: Both changes are in the file
    run: cd /home/learner/lab/email-and-patches/patch-3way/book && sed -n '1,3p' yard.md
    expect: |
      The yard opens at half past four.
      The gate is locked at nine.
      The compost goes out on Wednesday.
  - name: The result is staged, not merely in the working tree
    run: cd /home/learner/lab/email-and-patches/patch-3way/book && git status --short
    expect: |
      M  yard.md
  - name: The patch is the branch's change, made from the branch point
    run: cd /home/learner/lab/email-and-patches/patch-3way && grep -c '^+The compost goes out on Wednesday.$' edits.patch && grep -c '^-The yard opens' edits.patch
    expect: |
      1
      0
solution: |
  cd ~/lab/email-and-patches/patch-3way/book
  git diff main...edits > ../edits.patch
  git apply --check ../edits.patch
  git apply --3way ../edits.patch
  git status --short
  sed -n '1,3p' yard.md
```

```task
id: patch-carry-a-binary-change
title: Carry a binary change in a patch
goal: |
  In `book`, replace `stamp.bin` with these bytes:

  `printf '\211PNG\r\n\032\n\000\005\006\007\000\010' > stamp.bin`

  Write a patch that can actually carry that change to `stamp.patch` in the lab folder, put the file back the way the repository has it, and then apply the patch and reverse it again, so that the repository ends up clean and the patch still applies.
hints:
  - 'A plain git diff of a binary file only says that the files differ.'
  - 'git checkout -- <file> restores a file from the index.'
  - 'A patch can be undone with the same command that applied it, plus one flag.'
setup: |
  PATCH_DIR=/home/learner/lab/email-and-patches/patch-binary
  @include shared/patch-start.sh
checks:
  - name: The patch carries the bytes, not just a note that they differ
    run: grep -c 'GIT binary patch' /home/learner/lab/email-and-patches/patch-binary/stamp.patch
    expect: |
      1
  - name: The repository is clean and the patch still applies to it
    run: cd /home/learner/lab/email-and-patches/patch-binary/book && git apply --check ../stamp.patch && git status --porcelain | wc -l && echo it still applies
    expect: |
      0
      it still applies
solution: |
  cd ~/lab/email-and-patches/patch-binary/book
  printf '\211PNG\r\n\032\n\000\005\006\007\000\010' > stamp.bin
  git diff --binary > ../stamp.patch
  git checkout -- stamp.bin
  git apply ../stamp.patch
  od -An -c stamp.bin
  git apply -R ../stamp.patch
  od -An -c stamp.bin
  git status --short
```

```task
id: patch-fix-the-prefix
title: Apply a patch with no prefixes
goal: |
  `supplied/steam.diff` was written without the `a/` and `b/` prefixes, and `git apply` refuses it.

  Write the error it gives by default into `why.txt` in the lab folder, then apply the patch so that `oven.md` in the working tree gains its third line.
hints:
  - 'The error goes to the error stream, so it has to be redirected to land in a file.'
  - 'The default strips one leading path component from every name in the patch.'
  - 'git apply --check lets you try a flag without changing anything.'
setup: |
  PATCH_DIR=/home/learner/lab/email-and-patches/patch-prefix
  @include shared/patch-start.sh
checks:
  - name: The default refusal was written down
    run: grep -c 'leading pathname component' /home/learner/lab/email-and-patches/patch-prefix/why.txt
    expect: |
      1
  - name: The patch was applied with the right number of components stripped
    run: tail -1 /home/learner/lab/email-and-patches/patch-prefix/book/oven.md
    expect: |
      Steam: 3 seconds
solution: |
  cd ~/lab/email-and-patches/patch-prefix/book
  git apply ../supplied/steam.diff > ../why.txt 2>&1 || true
  cat ../why.txt
  git apply -p0 --check ../supplied/steam.diff
  git apply -p0 ../supplied/steam.diff
  cat oven.md
```
