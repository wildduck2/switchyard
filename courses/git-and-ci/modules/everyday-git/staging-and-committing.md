---
id: staging-and-committing
title: Staging and committing
summary: "Choose what a commit contains: whole files with git add, everything tracked with -u, the whole tree with -A, and single hunks with -p. Review the selection with git diff --cached before recording it, then correct the commit you just made with git commit --amend and watch the reflog keep the version you replaced."
minutes: 35
objectives:
  - Predict which paths git add, git add -u and git add -A select from a subdirectory
  - Stage a deletion and read it in both status columns
  - Stage one hunk of a file with git add -p and leave the rest unstaged
  - Review a proposed commit with git diff --cached and git show :path before recording it
  - Add a forgotten file or correct a message with git commit --amend
  - Explain why an amended commit is a new object and where the replaced one remains
sources:
  - title: "Pro Git, 2.2 Recording Changes to the Repository"
    url: https://git-scm.com/book/en/v2/Git-Basics-Recording-Changes-to-the-Repository
  - title: "Pro Git, 2.4 Undoing Things"
    url: https://git-scm.com/book/en/v2/Git-Basics-Undoing-Things
  - title: "Pro Git, 7.2 Interactive Staging"
    url: https://git-scm.com/book/en/v2/Git-Tools-Interactive-Staging
  - title: "git-add"
    url: https://git-scm.com/docs/git-add
  - title: "git-commit"
    url: https://git-scm.com/docs/git-commit
resources:
  - title: "git-add: interactive mode"
    url: https://git-scm.com/docs/git-add#_interactive_mode
    kind: reference
    note: "Every answer the hunk prompt accepts, including the splitting and manual editing commands this lesson only mentions."
  - title: "Pro Git, Rewriting History"
    url: https://git-scm.com/book/en/v2/Git-Tools-Rewriting-History
    kind: book
    note: "Where amend belongs in the larger family of history edits, and what changes once a commit has been shared."
  - title: "git-commit: discussion"
    url: https://git-scm.com/docs/git-commit#_discussion
    kind: reference
    note: "Git's own notes on writing a message, including why a short subject line and a separate body are worth the habit."
---

## Add is a selection, not a save

An ordinary commit records the index, so the useful question before committing is not *did I save my work* but *which changes did I select*. This lesson covers the four selections you will make every day, the review that confirms them, and the repair for a commit you have just made badly.

*The working tree, the index and HEAD* established the three versions a path can have. Here the same machinery becomes a working habit. Pro Git introduces the staging commands in [Recording Changes to the Repository](https://git-scm.com/book/en/v2/Git-Basics-Recording-Changes-to-the-Repository) and the interactive selection in [Interactive Staging](https://git-scm.com/book/en/v2/Git-Tools-Interactive-Staging).

Every lesson starts with Git installed and nothing configured, so set an identity, then build a small order sheet:

```console runnable
$ mkdir -p ~/lab/everyday-git/staging-and-committing

$ cd ~/lab/everyday-git/staging-and-committing

$ git config set --global user.name "John Doe"

$ git config set --global user.email john@example.com

$ mkdir orders

$ cd orders

$ git init -b main
Initialized empty Git repository in /home/learner/lab/everyday-git/staging-and-committing/orders/.git/

$ mkdir docs

$ printf 'sourdough 12\nrye 8\nspelt 6\nbaguette 20\nfocaccia 4\nbrioche 5\nciabatta 7\npretzel 9\nbagel 11\ncroissant 15\ndanish 6\nscone 10\nmuffin 8\n' > recipes.txt

$ printf 'Weekly order sheet\n' > docs/notes.md

$ git add .

$ git commit -m "Record the first order sheet"
[main (root-commit) c0ee334] Record the first order sheet
 2 files changed, 14 insertions(+)
 create mode 100644 docs/notes.md
 create mode 100644 recipes.txt
```

The identity commands and the file-writing commands are silent. One `printf` writes thirteen order lines into `recipes.txt`, because a file with some length is what makes a later selection interesting. The commit summary names the root commit **`c0ee334`**, counts **14 insertions** across two files, and lists each new path with mode **`100644`**.

A final `git status --short` after this prints nothing at all: short status lists only paths with something to report, so an empty result means the tracked files, the index and the commit agree.

Now make three different kinds of change at once, which is the normal state of a working project:

```console runnable
$ printf 'olive 3\n' >> recipes.txt

$ printf 'Deliveries start at six\n' >> docs/notes.md

$ printf 'sourdough,3.20\nrye,2.80\n' > prices.csv

$ git status --short
 M docs/notes.md
 M recipes.txt
?? prices.csv
```

Two tracked files are modified and one new file exists. Short status sorts them and prints two columns before each path: **` M`** twice, where the blank first column means nothing is staged and **M** means the working file differs from the index, and **`??`** for the untracked `prices.csv`. Nothing has been selected yet.

## A path argument limits the selection

`git add .` is often typed as though it meant *everything*. It means *everything under this path*, and the path is wherever you are:

```console runnable
$ cd docs

$ git add .

$ git status --short
M  notes.md
 M ../recipes.txt
?? ../prices.csv
```

Running add from `docs` selected only what is under `docs`. The listing proves it twice over. **`M  notes.md`** has moved its **M** into the first column: that change is staged. The other two rows are unchanged, and their paths are now written **`../recipes.txt`** and **`../prices.csv`**.

Those `../` prefixes are not new files. Short status prints paths relative to your current directory, so from inside `docs` the sibling paths are spelled with a leading `../`. The repository stores one spelling, `recipes.txt`, relative to the project root. *The command line and paths* covers the option that always prints the root-relative spelling.

This is the first selection, and it is an easy source of surprise: a command typed from a subdirectory can silently leave the rest of your change out of the commit.

## Everything tracked, or everything

Two options ignore your current directory and describe the whole project instead:

```console runnable
$ cd ..

$ git add -A

$ git status --short
M  docs/notes.md
A  prices.csv
M  recipes.txt

$ git diff --cached --stat
 docs/notes.md | 1 +
 prices.csv    | 2 ++
 recipes.txt   | 1 +
 3 files changed, 4 insertions(+)
```

`git add -A` selects every change in the whole working tree, whatever directory you run it from. All three rows now have their status in the first column: **`M  docs/notes.md`**, **`A  prices.csv`** and **`M  recipes.txt`**. **A** means a path added to the index that was not in the previous commit, so the formerly untracked file is now tracked and staged.

`git diff --cached --stat` is the review of that selection. It compares HEAD with the index, so it describes exactly the commit you would make now: one inserted line in the notes, two in the new prices file, one in the recipes, and the total **`3 files changed, 4 insertions(+)`**. The `+` characters are a bar chart of each file's change, not part of the count.

Now take the selection back and make the narrower one:

```console runnable
$ git restore --staged .

$ git status --short
 M docs/notes.md
 M recipes.txt
?? prices.csv

$ git add -u

$ git status --short
M  docs/notes.md
M  recipes.txt
?? prices.csv
```

`git restore --staged .` resets the index entries under this path to HEAD, which puts the listing back to one modified-in-the-working-tree pair and one untracked file. It changed no working file.

`git add -u` then selects **updates to paths Git already tracks**, across the whole project. The two tracked files move to the first column, and `prices.csv` keeps its **`??`**: an untracked file is not an update to a tracked path, so `-u` leaves it alone. That is the difference worth remembering between the two options — `-A` would adopt the new file, `-u` never does.

```quiz
id: staging-which-option
question: You are in the docs subdirectory. One tracked file under docs is modified, one tracked file in the project root is modified, and an untracked file sits in the root. Which command stages exactly the two tracked modifications?
options:
  - '`git add .`'
  - text: '`git add -u`'
    correct: true
  - '`git add -A`'
  - '`git add docs`'
explain: A path argument limits the selection to that path, so add . would miss the root file. -A would also adopt the untracked file. -u covers tracked updates across the whole project and ignores untracked paths.
```

## A deletion is a change to select

Removing a file leaves the previous commit unchanged until you select the removal too:

```console runnable
$ git add -A

$ git commit -m "Add prices and the olive loaf"
[main 4779435] Add prices and the olive loaf
 3 files changed, 4 insertions(+)
 create mode 100644 prices.csv

$ rm docs/notes.md

$ git status --short
 D docs/notes.md

$ git add -u

$ git status --short
D  docs/notes.md

$ git commit -m "Retire the order sheet notes"
[main 7b25fc1] Retire the order sheet notes
 1 file changed, 2 deletions(-)
 delete mode 100644 docs/notes.md

$ git log --oneline
7b25fc1 Retire the order sheet notes
4779435 Add prices and the olive loaf
c0ee334 Record the first order sheet
```

The first commit records all three pending changes and reports **`create mode 100644 prices.csv`** for the newly tracked file. The other two paths already existed in the previous snapshot, so only their line counts appear.

`rm docs/notes.md` is the ordinary shell removal; it deletes the working file and tells Git nothing. Status answers **` D docs/notes.md`**: **D** in the second column means the working tree no longer has a file the index still lists. `git add -u` stages that fact, and the letter moves to the first column as **`D  docs/notes.md`**.

The commit then reports **`1 file changed, 2 deletions(-)`** and **`delete mode 100644 docs/notes.md`**. The two deleted lines are the notes file's content, and the `delete mode` line records that the path is gone from the new snapshot. Both earlier commits still contain the file. Removing a path affects the next snapshot, not the recorded ones; [[inspecting-history]] reads a deleted file out of an older commit.

`git rm docs/notes.md` is the one-step spelling for the same result: it deletes the working file and stages the removal together. *Moving and removing files* compares it with `git rm --cached`, which stages a removal while keeping the file on disk.

## Part of a file

A single file often holds two changes that belong in different commits. Make two edits far apart in the recipes:

```console runnable
$ printf 'sourdough 14\nrye 8\nspelt 6\nbaguette 20\nfocaccia 4\nbrioche 5\nciabatta 7\npretzel 9\nbagel 11\ncroissant 15\ndanish 6\nscone 10\nmuffin 8\nolive 9\n' > recipes.txt

$ git diff
diff --git a/recipes.txt b/recipes.txt
index 151d3a1..d3cfab6 100644
--- a/recipes.txt
+++ b/recipes.txt
@@ -1,4 +1,4 @@
-sourdough 12
+sourdough 14
 rye 8
 spelt 6
 baguette 20
@@ -11,4 +11,4 @@ croissant 15
 danish 6
 scone 10
 muffin 8
-olive 3
+olive 9
```

The sourdough order went up, and so did the olive order. The patch contains **two hunks**, each introduced by its own `@@` header. The first covers lines 1 to 4; the second covers lines 11 to 14 and carries **`croissant 15`** after its header, which is the nearest preceding line Git found to help you place the hunk. Two hunks appear because the edits are further apart than the three lines of context Git shows around a change; closer edits are presented as one hunk.

Select the first change only:

```console runnable
$ printf '?\ny\nn\n' | git add -p recipes.txt
diff --git a/recipes.txt b/recipes.txt
index 151d3a1..d3cfab6 100644
--- a/recipes.txt
+++ b/recipes.txt
@@ -1,4 +1,4 @@
-sourdough 12
+sourdough 14
 rye 8
 spelt 6
 baguette 20
(1/2) Stage this hunk [y,n,q,a,d,k,K,j,J,g,/,e,p,P,?]? y - stage this hunk
n - do not stage this hunk
q - quit; do not stage this hunk or any of the remaining ones
a - stage this hunk and all later hunks in the file
d - do not stage this hunk or any of the later hunks in the file
j - go to the next undecided hunk, roll over at the bottom
J - go to the next hunk, roll over at the bottom
k - go to the previous undecided hunk, roll over at the top
K - go to the previous hunk, roll over at the top
g - select a hunk to go to
/ - search for a hunk matching the given regex
e - manually edit the current hunk
p - print the current hunk
P - print the current hunk using the pager
? - print help
(1/2) Stage this hunk [y,n,q,a,d,k,K,j,J,g,/,e,p,P,?]? @@ -11,4 +11,4 @@ croissant 15
 danish 6
 scone 10
 muffin 8
-olive 3
+olive 9
(2/2) Stage this hunk [y,n,q,a,d,K,J,g,/,e,p,P,?]? 
```

`git add -p` shows one hunk at a time and asks what to do with it. The three answers above were supplied through a pipe so that this transcript is reproducible; when you run it yourself you type them, and each keystroke appears right after the prompt. That is also why the help text here looks like a continuation of the prompt line: the `?` that requested it was not echoed back.

The prompt itself carries the information you need:

- **`(1/2)`** is the position: hunk one of two in this file.
- **`Stage this hunk`** is the question, asked once per hunk.
- **The bracketed letters** are the answers this prompt accepts, and the legend `?` printed explains each one. **`y`** stages the hunk and **`n`** skips it, which is all you need today. **`a`** and **`d`** decide the current hunk and every later one in the file, **`q`** stops the whole session, **`j`**, **`J`**, **`k`**, **`K`** and **`g`** move between hunks without deciding them, **`/`** finds a hunk by pattern, **`p`** reprints the current hunk, and **`e`** opens the hunk in an editor so you can stage individual lines.
- **`(2/2)`'s shorter list** has lost the lowercase `j` and `k`: those answers only appear when there is another undecided hunk to move to. The prompt advertises the answers that apply right now.

An important option is missing from this particular prompt. When a hunk contains two changes close enough to be shown together, the answer **`s`** splits it into smaller hunks, and the list includes it. These two hunks are already minimal, so Git does not offer to split them.

## Confirm the selection before recording it

```console runnable
$ git status --short
MM recipes.txt

$ git diff --cached
diff --git a/recipes.txt b/recipes.txt
index 151d3a1..8280409 100644
--- a/recipes.txt
+++ b/recipes.txt
@@ -1,4 +1,4 @@
-sourdough 12
+sourdough 14
 rye 8
 spelt 6
 baguette 20

$ git diff
diff --git a/recipes.txt b/recipes.txt
index 8280409..d3cfab6 100644
--- a/recipes.txt
+++ b/recipes.txt
@@ -11,4 +11,4 @@ croissant 15
 danish 6
 scone 10
 muffin 8
-olive 3
+olive 9

$ git show :recipes.txt
sourdough 14
rye 8
spelt 6
baguette 20
focaccia 4
brioche 5
ciabatta 7
pretzel 9
bagel 11
croissant 15
danish 6
scone 10
muffin 8
olive 3
```

Status prints **`MM recipes.txt`**: one path, staged and modified again. That is the expected outcome of a partial selection, not a problem to repair.

The two diffs now divide the work. **`git diff --cached`** holds only the sourdough hunk, so that is what a commit would record. **Plain `git diff`** holds only the olive hunk, the part left for later. Their headers show the three contents involved: the committed `151d3a1`, the staged `8280409`, and the working `d3cfab6`. The index content is a version that exists in no file on disk — Git built it from the one hunk you accepted.

`git show :recipes.txt` reads that index version out in full. It has **`sourdough 14`** on the first line and **`olive 3`** on the last: the accepted change, without the rejected one. Reading the staged file is the strongest confirmation available, because it shows content rather than a summary of differences.

```quiz
id: staging-partial-result
question: You stage one of two hunks in a file with git add -p, then run an ordinary git commit -m. What does the commit contain, and what is left?
options:
  - Both hunks, because they are in the same file
  - text: Only the staged hunk; the other remains as an unstaged working-tree change
    correct: true
  - Neither, because the file is in both status columns
  - Only the staged hunk, and the other edit is discarded
explain: The commit records the index, which holds the accepted hunk. The rejected hunk is still in the working file, which is why status showed the path in both columns.
```

## Commit, then correct the commit

```console runnable
$ git commit -m "Raise the sourdough order"
[main c8f9821] Raise the sourdough order
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git status --short
 M recipes.txt

$ git log --oneline
c8f9821 Raise the sourdough order
7b25fc1 Retire the order sheet notes
4779435 Add prices and the olive loaf
c0ee334 Record the first order sheet
```

The commit took the staged hunk. Status keeps **` M recipes.txt`**, the olive edit, exactly where it was. A partial commit does not disturb the part you held back.

Suppose a file that belongs with this change was left out. `--amend` replaces the commit you just made rather than adding a second one on top:

```console runnable
$ printf 'deliveries,six\n' > docs/schedule.csv

$ git add docs/schedule.csv

$ git commit --amend --no-edit
[main accc1bd] Raise the sourdough order
 Date: Mon Oct 19 19:54:31 2026 +0000
 2 files changed, 2 insertions(+), 1 deletion(-)
 create mode 100644 docs/schedule.csv

$ git log --oneline
accc1bd Raise the sourdough order
7b25fc1 Retire the order sheet notes
4779435 Add prices and the olive loaf
c0ee334 Record the first order sheet

$ git show --stat HEAD
commit accc1bde04eacf1ebfb2a8d5689e527f43664892
Author: John Doe <john@example.com>
Date:   Mon Oct 19 19:54:31 2026 +0000

    Raise the sourdough order

 docs/schedule.csv | 1 +
 recipes.txt       | 2 +-
 2 files changed, 2 insertions(+), 1 deletion(-)
```

`git commit --amend` makes a commit from the current index with the previous commit's parent, and moves the branch to it. `--no-edit` keeps the existing message instead of opening an editor.

The summary has gained a line. **`Date: Mon Oct 19 19:54:31 2026 +0000`** appears because amending preserves the original author date while writing a new commit, and Git prints the date it kept. Below it, **`2 files changed`** now counts both the schedule file and the recipes change, and **`create mode 100644 docs/schedule.csv`** records the added path.

`git log --oneline` still has four rows. The top row's name has changed from `c8f9821` to **`accc1bd`**, and no fifth row appeared: the commit was replaced, not followed. `git show --stat HEAD` reads the replacement back, with the kept message, the kept author and date, and both files in its change summary. In `recipes.txt       | 2 +-` the `+-` means one inserted and one deleted line, the single-line edit this commit still carries.

A message can be corrected the same way:

```console runnable
$ git commit --amend -m "Raise the sourdough order and record deliveries"
[main 1ce0192] Raise the sourdough order and record deliveries
 Date: Mon Oct 19 19:54:31 2026 +0000
 2 files changed, 2 insertions(+), 1 deletion(-)
 create mode 100644 docs/schedule.csv

$ git log --oneline
1ce0192 Raise the sourdough order and record deliveries
7b25fc1 Retire the order sheet notes
4779435 Add prices and the olive loaf
c0ee334 Record the first order sheet

$ git rev-list --count HEAD
4
```

This amend changed nothing on disk and nothing in the index; only the message is different. The commit name changed anyway, to **`1ce0192`**, because a commit's name is computed from its content and its metadata, and the message is part of that metadata. *Git history and design* derived those names from content.

**`git rev-list --count HEAD`** prints **`4`**, counting the commits reachable from HEAD. Two amends did not add two commits.

## The commit you replaced is still there

An amend writes a new object and leaves the old one in the repository:

```console runnable
$ git reflog -4
1ce0192 HEAD@{0}: commit (amend): Raise the sourdough order and record deliveries
accc1bd HEAD@{1}: commit (amend): Raise the sourdough order
c8f9821 HEAD@{2}: commit: Raise the sourdough order
7b25fc1 HEAD@{3}: commit: Retire the order sheet notes

$ git status --short
 M recipes.txt

$ git diff
diff --git a/recipes.txt b/recipes.txt
index 8280409..d3cfab6 100644
--- a/recipes.txt
+++ b/recipes.txt
@@ -11,4 +11,4 @@ croissant 15
 danish 6
 scone 10
 muffin 8
-olive 3
+olive 9
```

`git reflog` lists where HEAD has been, newest first, with `-4` limiting it to four entries. Read one row as three parts: the commit it pointed at, its position as **`HEAD@{0}`**, **`HEAD@{1}`** and so on, and what moved it.

Three rows describe the same piece of work. **`HEAD@{2}`** is `c8f9821`, the commit originally made, labelled **`commit:`**. **`HEAD@{1}`** is `accc1bd`, labelled **`commit (amend):`**, the version with the schedule file. **`HEAD@{0}`** is `1ce0192`, the current one with the corrected message. All three objects exist; only the last is reachable from the branch. [[undo-and-recovery]] uses these entries to return to a commit replaced by mistake, and [[maintenance-and-integrity]] explains when unreachable objects are eventually removed.

The final two commands confirm the olive edit is still only in the working tree. Amending the last commit twice did not touch it.

That reachability is also the limit of this command. Replacing a commit that only exists in your repository is a local correction. Replacing one that other people have already fetched gives them a different history from yours, and that is a different operation with a different cost; [[rewriting-history]] and [[remotes-and-collaboration]] cover it. The habit worth keeping is simple: amend freely before sharing, and treat a shared commit as published.

```quiz
id: staging-amend-identity
question: You amend the last commit to fix only its message. What does git log --oneline show?
options:
  - The same commit name, because only the message changed
  - text: A new commit name in the top row, with the number of commits unchanged
    correct: true
  - One more commit than before
  - The old commit name, with the new message beside it
explain: A commit's name is computed from its content and metadata, including the message, so the replacement has a different name. Amend replaces the tip rather than adding to it, so the count stays the same.
```

```mistakes
- **Reading `git add .` as everything.** It selects what is under your current directory. From a subdirectory it can leave the rest of the change out of the commit; `-A` describes the whole project.
- **Expecting `-u` to pick up a new file.** It stages updates to tracked paths only. A file Git has never recorded stays untracked until you name it or use `-A`.
- **Deleting a file and assuming Git followed.** A shell removal leaves the index listing the path. Stage the deletion with `git add -u`, or delete and stage in one step with `git rm`.
- **Treating MM as a mistake.** After `git add -p` it is the normal result: part of the file is staged and part is not.
- **Committing without reading `git diff --cached`.** It is the only diff that describes the commit you are about to make. Plain `git diff` shows what you are leaving out.
- **Amending a commit other people already have.** Amend makes a different commit. Before sharing it is a correction; after sharing it is a history change that affects everyone who fetched the original.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own repository with a local commit identity.

```task
id: staging-tracked-changes-only
title: Commit the tracked changes and leave the new file out
goal: |
  The button below creates `~/lab/everyday-git/staging-and-committing/mixed`. In it, `recipes.txt` has an extra line, `docs/notes.md` has been deleted, and `prices.csv` is a new untracked file.

  Record the recipes edit and the deletion in one commit with the message `Retire the notes and add the olive loaf`. Leave `prices.csv` untracked and present on disk.
setup: |
  ORDERS_DIR=/home/learner/lab/everyday-git/staging-and-committing/mixed
  ORDERS_SHAPE=mixed
  @include shared/orders-start.sh
hints:
  - 'One option stages updates to tracked paths across the whole project without adopting new files.'
  - 'A deletion is a change like any other: it has to be staged before it can be committed.'
  - 'Check your selection with `git diff --cached --stat` before committing.'
checks:
  - name: The commit records the edit and the deletion
    run: cd /home/learner/lab/everyday-git/staging-and-committing/mixed && git ls-tree --name-only -r HEAD && git show HEAD:recipes.txt | tail -1
    expect: |
      recipes.txt
      olive 3
  - name: The new file is still untracked and nothing is staged
    run: cd /home/learner/lab/everyday-git/staging-and-committing/mixed && git diff --cached --quiet && git status --porcelain
    expect: '?? prices.csv'
  - name: A second commit carries the requested message
    run: cd /home/learner/lab/everyday-git/staging-and-committing/mixed && git rev-list --count HEAD && git log -1 --format=%s
    expect: |
      2
      Retire the notes and add the olive loaf
solution: |
  cd /home/learner/lab/everyday-git/staging-and-committing/mixed
  git add -u
  git diff --cached --stat
  git commit -m 'Retire the notes and add the olive loaf'
  git status --short
```

```task
id: staging-one-hunk-of-two
title: Stage one hunk and leave the other
goal: |
  The prepared repository at `~/lab/everyday-git/staging-and-committing/split` has one committed `recipes.txt` with two edits in the working tree: the sourdough line now reads `sourdough 14`, and the olive line now reads `olive 9`.

  Stage only the sourdough hunk. Leave the olive change in the working file, unstaged, and make no commit.
setup: |
  ORDERS_DIR=/home/learner/lab/everyday-git/staging-and-committing/split
  ORDERS_SHAPE=split
  @include shared/orders-start.sh
hints:
  - '`git add -p recipes.txt` asks about each hunk in turn; answer the first and refuse the second.'
  - 'The hunks are offered in file order, so the sourdough hunk comes first.'
  - 'Afterwards `git show :recipes.txt` should start with sourdough 14 and end with olive 3.'
checks:
  - name: The index holds the sourdough change while the working file keeps both edits
    run: cd /home/learner/lab/everyday-git/staging-and-committing/split && git show :recipes.txt | sed -n '1p;14p' && sed -n '1p;14p' recipes.txt
    expect: |
      sourdough 14
      olive 3
      sourdough 14
      olive 9
  - name: One path is staged and modified again, with no new commit
    run: cd /home/learner/lab/everyday-git/staging-and-committing/split && git rev-list --count HEAD && git status --porcelain
    expect: |
      2
      MM recipes.txt
solution: |
  cd /home/learner/lab/everyday-git/staging-and-committing/split
  printf 'y\nn\n' | git add -p recipes.txt
  git diff --cached
  git diff
  git show :recipes.txt
```

```task
id: staging-amend-the-last-commit
title: Repair the last commit
goal: |
  The prepared repository at `~/lab/everyday-git/staging-and-committing/amend` has a last commit whose subject is misspelled as `Rase the sourdough order`, and `docs/schedule.csv` was left out of it.

  Put that file into the same commit and correct the subject to `Raise the sourdough order`, without adding a commit on top. The repository must still have two commits, and the first one must stay as it is.
setup: |
  ORDERS_DIR=/home/learner/lab/everyday-git/staging-and-committing/amend
  ORDERS_SHAPE=amend
  @include shared/orders-start.sh
hints:
  - 'Stage the forgotten file first; amend commits whatever the index holds.'
  - '`git commit --amend -m MESSAGE` replaces both the snapshot and the subject in one step.'
  - '`git rev-list --count HEAD` should still print 2 afterwards.'
checks:
  - name: The last commit contains both files and the corrected subject, with nothing added on top
    run: cd /home/learner/lab/everyday-git/staging-and-committing/amend && git ls-tree --name-only -r HEAD && git log -1 --format=%s && git rev-list --count HEAD
    expect: |
      docs/notes.md
      docs/schedule.csv
      recipes.txt
      Raise the sourdough order
      2
  - name: The repaired commit keeps the sourdough edit over an untouched first commit, with a clean tree
    run: cd /home/learner/lab/everyday-git/staging-and-committing/amend && test -z "$(git status --porcelain)" && git show HEAD:recipes.txt | sed -n 1p && git log -1 --format=%s HEAD~1 && git show HEAD~1:recipes.txt | sed -n 1p
    expect: |
      sourdough 14
      Record the first order sheet
      sourdough 12
solution: |
  cd /home/learner/lab/everyday-git/staging-and-committing/amend
  git add docs/schedule.csv
  git commit --amend -m 'Raise the sourdough order'
  git log --oneline
  git rev-list --count HEAD
```
