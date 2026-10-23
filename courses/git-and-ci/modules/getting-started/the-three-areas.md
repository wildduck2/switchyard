---
id: the-three-areas
title: The working tree, the index and HEAD
summary: "Keep three different versions of menu.txt at once: one committed, one staged and one on disk. Read each version directly, account for the three diff comparisons and both status columns, then commit the staged version and unstage a later change without losing the working file."
minutes: 35
objectives:
  - Read a file from the working tree, the index and HEAD separately
  - Predict what git diff, git diff --cached and git diff HEAD compare
  - Explain how one file can have staged and unstaged changes at the same time
  - Verify that an ordinary commit records the index and preserves later working edits
  - Unstage a change while retaining the edited working file
sources:
  - title: "Pro Git, 2.2 Recording Changes to the Repository"
    url: https://git-scm.com/book/en/v2/Git-Basics-Recording-Changes-to-the-Repository
  - title: "Pro Git, 2.8 Summary"
    url: https://git-scm.com/book/en/v2/Git-Basics-Summary
  - title: "git-diff"
    url: https://git-scm.com/docs/git-diff
  - title: "git-ls-files"
    url: https://git-scm.com/docs/git-ls-files
  - title: "gitglossary"
    url: https://git-scm.com/docs/gitglossary
resources:
  - title: "A Visual Git Reference"
    url: https://marklodato.github.io/visual-git-guide/index-en.html
    kind: reference
    note: "Arrows between the working directory, index and history make it easy to check which pair a command reads or changes."
  - title: "Git from the Bottom Up: The index"
    url: https://jwiegley.github.io/git-from-the-bottom-up/2-The-Index/1-meet-the-middle-man.html
    kind: book
    note: "John Wiegley's account of the index as the proposed next tree, with the underlying objects kept in view."
  - title: "Pro Git, Reset Demystified"
    url: https://git-scm.com/book/en/v2/Git-Tools-Reset-Demystified
    kind: book
    note: "The three-tree model applied to undoing work; read after you can predict the three diffs in this lesson."
  - title: "git-restore"
    url: https://git-scm.com/docs/git-restore
    kind: reference
    note: "Which source and destination restore uses, including why --staged changes the index without replacing the working file."
---

## One path, three versions

A file is not simply saved or unsaved. In Git, the file you are editing can differ from the version selected for the next commit, and both can differ from the last committed version. This is why a status listing has two columns. It is also why an empty `git diff` does not necessarily mean you have nothing to commit.

Pro Git demonstrates editing a file again after staging it in [Recording Changes to the Repository](https://git-scm.com/book/en/v2/Git-Basics-Recording-Changes-to-the-Repository). This lesson makes that situation small enough to read every version: one menu, growing one line at a time.

Set the identity this fresh lesson needs, then make a one-line first commit:

```console runnable
$ mkdir -p ~/lab/getting-started/the-three-areas

$ cd ~/lab/getting-started/the-three-areas

$ git config set --global user.name "John Doe"

$ git config set --global user.email john@example.com

$ mkdir bakery

$ cd bakery

$ git init -b main
Initialized empty Git repository in /home/learner/lab/getting-started/the-three-areas/bakery/.git/

$ printf 'sourdough\n' > menu.txt

$ git add menu.txt

$ git commit -m "Start the menu"
[main (root-commit) 3f761a7] Start the menu
 1 file changed, 1 insertion(+)
 create mode 100644 menu.txt

$ git status
On branch main
nothing to commit, working tree clean
```

The first two commands create and enter this lesson's directory. The global name and email give Git an identity for the commits; *Setting up Git* explains their scope. The nested `bakery` directory is the project. `git init -b main` reports its new `.git` directory, and `printf` writes `sourdough` with a final newline into `menu.txt`.

`git add` stages that file. The commit summary says **`main`**, **`(root-commit)`** and **`3f761a7`**: the branch, the fact that this commit has no parent, and its abbreviated name in this capture. **`1 file changed, 1 insertion(+)`** counts the new line, and **`create mode 100644 menu.txt`** records a regular non-executable file. The message is **`Start the menu`**. Status then says the working tree is clean.

At this point the three versions agree. That agreement is something you can inspect, not something to infer from the word *clean*.

## Read each area directly

```console runnable
$ cat menu.txt
sourdough

$ git show :menu.txt
sourdough

$ git show HEAD:menu.txt
sourdough

$ git ls-files --stage
100644 fe40ee0dad69e1217e6b5cd32f78d045994c7dd3 0	menu.txt
```

Each of the first three commands prints the same single line, but each reads a different place:

| Command | Reads | Role |
| --- | --- | --- |
| `cat menu.txt` | The working file on disk | What you are editing |
| `git show :menu.txt` | The index entry for this path | The content selected for the next ordinary commit |
| `git show HEAD:menu.txt` | This path in the current commit's snapshot | What is already recorded |

The leading colon in `:menu.txt` selects the index. `HEAD:menu.txt` puts a revision before the colon, so it reads the path from that revision instead. These are Git's names for content, not shell filenames. There is no file named `:menu.txt` beside your menu.

**HEAD** normally names the current branch; the branch names its current commit. The phrase *the HEAD version of a file* means the file in that commit's snapshot. HEAD is not the file you just edited, and saving in an editor does not move it. The reference itself comes back into view after the next two commits.

The fourth command opens the index listing. `git ls-files --stage` prints one row:

- **`100644`** is the recorded mode: a regular non-executable file.
- **`fe40ee0dad69e1217e6b5cd32f78d045994c7dd3`** is the blob name for the staged content, which here is `sourdough` and a newline.
- **`0`** is the index stage number for a normal entry. It is not a count of changes or of commits. Conflicted paths can have other stage numbers; [[index-and-tree-plumbing]] reads those entries.
- **`menu.txt`**, after a tab, is the path the entry belongs to.

The index is therefore more than a list of filenames to commit. It associates each path with specific content and a mode. `git add` can write content into Git's object database and point an index entry at it, but it does not create a commit linking that content into history. The index remains a proposal you can change before committing.

## An edit changes only the working tree

Append a second line and run all three comparisons:

```console runnable
$ printf 'rye\n' >> menu.txt

$ git status --short
 M menu.txt

$ git diff
diff --git a/menu.txt b/menu.txt
index fe40ee0..7d780ff 100644
--- a/menu.txt
+++ b/menu.txt
@@ -1 +1,2 @@
 sourdough
+rye

$ git diff --cached

$ git diff HEAD
diff --git a/menu.txt b/menu.txt
index fe40ee0..7d780ff 100644
--- a/menu.txt
+++ b/menu.txt
@@ -1 +1,2 @@
 sourdough
+rye
```

`>>` appends to the existing file; it does not replace `sourdough`. Status prints **` M menu.txt`**: the first column is blank, so the index agrees with HEAD; the second is **M**, so the working file differs from the index.

The three diff commands answer three separate questions:

| Command | Before → after | Question |
| --- | --- | --- |
| `git diff` | Index → working tree | What tracked edits have I not staged? |
| `git diff --cached` | HEAD → index | What change would an ordinary commit record? |
| `git diff HEAD` | HEAD → working tree | How does the working content differ from the current commit? |

The first patch adds `rye`. Read each part:

- **`diff --git a/menu.txt b/menu.txt`** names the path on the two sides. The `a/` and `b/` prefixes are labels.
- **`index fe40ee0..7d780ff 100644`** names the before and after content by abbreviated blob IDs, with the unchanged mode. The header word `index` is part of the diff format; by itself it does not tell you which areas were compared.
- **`--- a/menu.txt`** and **`+++ b/menu.txt`** identify the old and new sides.
- **`@@ -1 +1,2 @@`** says the hunk starts at line 1 on both sides, with one old line and two new lines. An omitted count means one.
- **The space before `sourdough`** marks unchanged context; **`+rye`** is the inserted line.

`git diff --cached` prints nothing because the index still contains the same one-line menu as HEAD. Silence is an equality result for that pair, not a claim about all three areas. `git diff HEAD` prints the same patch as plain `git diff` here because HEAD and the index currently agree. The two commands have different meanings even when their output happens to be identical.

## Staging changes the middle version

```console runnable
$ git add menu.txt

$ git status --short
M  menu.txt

$ git diff

$ git diff --cached
diff --git a/menu.txt b/menu.txt
index fe40ee0..7d780ff 100644
--- a/menu.txt
+++ b/menu.txt
@@ -1 +1,2 @@
 sourdough
+rye

$ git show :menu.txt
sourdough
rye
```

`git add menu.txt` takes the content as it stands now and updates the index entry. Status changes from **` M`** to **`M `**: the change is now between HEAD and the index, with no later working edit.

Plain `git diff` is empty because the index and working tree both contain two lines. `git diff --cached` now contains the `rye` patch: its before side is the one-line HEAD snapshot, and its after side is the two-line index. The header still names `fe40ee0` and `7d780ff`, and the hunk still grows one line to two, because those are the same two contents as before. What changed is where they live.

Finally, `git show :menu.txt` prints `sourdough` and `rye`, proving what the index holds. No commit has happened. HEAD still names the original commit, with only `sourdough` in its menu.

Staging is a copy of content at a moment, not a subscription to every future edit of that path.

```quiz
id: areas-empty-diff
question: Plain git diff prints nothing, but git diff --cached shows the rye line. What is true?
options:
  - There are no changes to commit
  - text: The working file matches the index, and the index differs from HEAD
    correct: true
  - HEAD already contains rye
  - The file is untracked
explain: Each diff compares a pair. Plain diff checks the working file against the index; --cached checks the index against HEAD.
```

## Edit again before committing

Append a third line without adding the file again:

```console runnable
$ printf 'spelt\n' >> menu.txt

$ git status --short
MM menu.txt

$ git diff
diff --git a/menu.txt b/menu.txt
index 7d780ff..9cf48d2 100644
--- a/menu.txt
+++ b/menu.txt
@@ -1,2 +1,3 @@
 sourdough
 rye
+spelt

$ git diff --cached
diff --git a/menu.txt b/menu.txt
index fe40ee0..7d780ff 100644
--- a/menu.txt
+++ b/menu.txt
@@ -1 +1,2 @@
 sourdough
+rye

$ git diff HEAD
diff --git a/menu.txt b/menu.txt
index fe40ee0..9cf48d2 100644
--- a/menu.txt
+++ b/menu.txt
@@ -1 +1,3 @@
 sourdough
+rye
+spelt
```

Status prints **`MM menu.txt`**. Both letters describe the same path. The first **M** says the index differs from HEAD. The second **M** says the working file differs from the index. There is no contradiction and no duplicate file: there are two differences between three versions.

The three patches now differ, so each comparison can be identified by its content:

- **Plain `git diff` adds only `spelt`.** The header changes `7d780ff` to `9cf48d2`, and `@@ -1,2 +1,3 @@` grows two lines to three. `sourdough` and `rye` are unchanged context. The before side already has the staged `rye` line.
- **`git diff --cached` adds only `rye`.** Its header is still `fe40ee0..7d780ff`; `@@ -1 +1,2 @@` grows one line to two. Staging did not notice the later `spelt` edit.
- **`git diff HEAD` adds both `rye` and `spelt`.** Its header is `fe40ee0..9cf48d2`, comparing the original committed content with the current disk content. `@@ -1 +1,3 @@` grows one line to three, with two `+` lines below the unchanged `sourdough`.

Every patch uses the same `---` and `+++` path labels and the same mode. The differing blob names and hunk lengths account for the different versions.

Read the content without asking Git to compute any patches:

```console runnable
$ git show HEAD:menu.txt
sourdough

$ git show :menu.txt
sourdough
rye

$ cat menu.txt
sourdough
rye
spelt
```

HEAD prints one line; the index prints two; the working file prints three. You have not made three copies in the directory. Two versions are named through Git, while the third is the ordinary file your editor sees.

For these simple additions, the combined diff visibly contains both edits. Do not turn that observation into a rule that diffs are concatenated. If a later working edit cancels a staged edit, the overall HEAD-to-working-tree difference can disappear even while each side of the index still differs. The commands compare content at their endpoints.

```quiz
id: areas-which-version-commits
question: HEAD has sourdough, the index has sourdough and rye, and the working file also has spelt. What will an ordinary git commit -m record now?
options:
  - Only sourdough
  - text: Sourdough and rye
    correct: true
  - Sourdough, rye and spelt
  - Nothing, because MM is an error
explain: An ordinary commit takes the index's snapshot. The later spelt edit remains in the working file until you stage it too.
```

## A commit records the index

Commit now, without another add:

```console runnable
$ git commit -m "Add rye"
[main b890f8c] Add rye
 1 file changed, 1 insertion(+)

$ git show HEAD:menu.txt
sourdough
rye

$ cat menu.txt
sourdough
rye
spelt

$ git status --short
 M menu.txt

$ git diff --cached

$ git diff
diff --git a/menu.txt b/menu.txt
index 7d780ff..9cf48d2 100644
--- a/menu.txt
+++ b/menu.txt
@@ -1,2 +1,3 @@
 sourdough
 rye
+spelt
```

The new commit is **`b890f8c`**, on `main`, with message **`Add rye`**. Its summary counts **one insertion in one file**. That is already evidence that it did not include both pending lines.

The two content reads settle the question. `git show HEAD:menu.txt` now prints `sourdough` and `rye`; `cat menu.txt` still prints all three lines. Committing did not overwrite the file with the older staged version.

Status changes from **`MM`** to **` M`**. The first difference has been recorded: HEAD and the index now agree. The second difference remains: `spelt` is still unstaged. Accordingly, `git diff --cached` is empty, while plain `git diff` still shows the two-to-three-line patch with `+spelt`, the `7d780ff..9cf48d2` content names and the unchanged first two lines.

The index did not become empty after the commit. It still names the two-line menu, now matching the new HEAD snapshot. What became empty was the *difference* between those two areas. If the index were literally empty, the next snapshot would have no menu.

Stage and record the remaining line:

```console runnable
$ git add menu.txt

$ git commit -m "Add spelt"
[main 6df75ce] Add spelt
 1 file changed, 1 insertion(+)

$ git status
On branch main
nothing to commit, working tree clean

$ git diff HEAD

$ git ls-files --stage
100644 9cf48d2988bb79498539c225fda3061fa73d5747 0	menu.txt

$ git symbolic-ref HEAD
refs/heads/main

$ git rev-parse HEAD
6df75ceb12375b5a0fc6de5f0673b544b1d8c2f9
```

`git add` updates the index to the three-line menu; `git commit` records **`6df75ce`**, **`Add spelt`**, with one insertion in one file. Status is clean and `git diff HEAD` is empty: all three versions now agree for the tracked file.

The index row still has mode **`100644`**, stage **`0`** and path **`menu.txt`**. Its blob is now **`9cf48d2988bb79498539c225fda3061fa73d5747`**, the three-line content named by the earlier patches.

The last two commands distinguish a reference from the object it resolves to. `git symbolic-ref HEAD` prints **`refs/heads/main`**, the full name of the current branch. `git rev-parse HEAD` follows that reference to **`6df75ceb12375b5a0fc6de5f0673b544b1d8c2f9`**, the commit just created. That is why committing changes what HEAD resolves to without changing the branch's name. [[refs-and-storage]] studies the references, and [[branches-and-merging]] covers the detached case where HEAD directly names a commit.

## Diff does not list every file on disk

There is one important limit to the three-comparison table:

```console runnable
$ printf 'Try oat bread\n' > ideas.txt

$ git status --short
?? ideas.txt

$ git diff HEAD
```

`ideas.txt` is a new untracked file, so status prints **`?? ideas.txt`**. `git diff HEAD` prints nothing. The tracked menu still agrees with HEAD, and an ordinary diff does not bring an untracked file into the comparison just because it is on disk.

Use status to discover untracked paths. Use the diffs to inspect changes to paths Git is considering. Those questions complement each other; a blank diff cannot replace a status check.

## Unstage without discarding the edit

Suppose another menu change is not ready for the next commit. Add an `oat` line, stage it, then take it back out of the proposed snapshot:

```console runnable
$ printf 'oat\n' >> menu.txt

$ git add menu.txt

$ git status --short
M  menu.txt
?? ideas.txt

$ git restore --staged menu.txt

$ git status --short
 M menu.txt
?? ideas.txt

$ git show :menu.txt
sourdough
rye
spelt

$ cat menu.txt
sourdough
rye
spelt
oat

$ git diff --cached
```

The first status has **`M  menu.txt`** and **`?? ideas.txt`**. The menu's change is staged; the note remains untracked.

`git restore --staged menu.txt` copies this path's version from HEAD into the index. With `--staged`, the default source is HEAD and the destination is the index. The command prints nothing on success. It does not change the working file or move HEAD.

The second status has **` M menu.txt`** instead: now the change is unstaged. The note's `??` line is unchanged. The two reads show exactly what was preserved and what was restored:

- `git show :menu.txt` prints the committed three lines, ending with `spelt`.
- `cat menu.txt` prints those same lines followed by `oat`. Your working edit is still present.
- `git diff --cached` is empty because the index again matches HEAD.

The `--staged` option is the important choice. Plain `git restore menu.txt` has a different destination: it replaces the working file from the index and can discard an unstaged edit. [[undo-and-recovery]] examines those source and destination choices systematically. Here you have changed only what the next commit would include.

```quiz
id: areas-unstaging
question: After staging oat, you run git restore --staged menu.txt. What happens to the oat line?
options:
  - It is removed from the working file and the index
  - It is committed automatically
  - text: It stays in the working file but is removed from the staged version
    correct: true
  - HEAD is moved to the previous commit
explain: With --staged, restore copies the HEAD version into the index. It leaves the working file and HEAD alone.
```

```mistakes
- **Thinking add keeps watching the file.** It stages the content at that moment. A later edit can make the same path modified in both status columns.
- **Reading an empty diff as no pending work.** Name the pair being compared. There can be staged changes while plain diff is empty, or untracked files while every diff is empty.
- **Treating MM as a conflict.** Here it means modified in the index and modified again in the working tree. Both versions are readable without any conflict resolution.
- **Assuming a commit takes the latest disk content.** The ordinary commit in this lesson takes the index. The spelt line remained outside the Add rye commit.
- **Believing the index empties after a commit.** Its entries remain; they now agree with HEAD, so there is no staged difference.
- **Leaving --staged out of restore.** That changes the destination. Unstaging preserves the working edit; restoring the working file can discard it.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own repository and local commit identity.

```task
id: areas-make-three-versions
title: Keep three versions of one file
goal: |
  The button below creates `~/lab/getting-started/the-three-areas/split` with `sourdough` committed in menu.txt, plus an unchanged hours.txt.

  Leave HEAD at that first commit. Make the index's menu contain `sourdough` and `rye`, while the working menu contains `sourdough`, `rye` and `spelt`, one item per line. Leave hours.txt alone and make no new commit.
setup: |
  BAKERY_START=/home/learner/lab/getting-started/the-three-areas/split
  @include shared/bakery-start.sh
hints:
  - 'Append rye, add menu.txt, then append spelt without adding again.'
  - 'Read the three versions with `git show HEAD:menu.txt`, `git show :menu.txt` and `cat menu.txt`.'
  - 'The short status should have two M letters on one line.'
checks:
  - name: The index holds the two-line menu
    run: git -C /home/learner/lab/getting-started/the-three-areas/split show :menu.txt
    expect: |
      sourdough
      rye
  - name: The working file holds all three lines
    run: cat /home/learner/lab/getting-started/the-three-areas/split/menu.txt
    expect: |
      sourdough
      rye
      spelt
  - name: The original commit remains and only the menu differs on both sides of the index
    run: cd /home/learner/lab/getting-started/the-three-areas/split && git rev-list --count HEAD && git show HEAD:menu.txt && git status --short | sed 's/^/|/'
    expect: |
      1
      sourdough
      |MM menu.txt
solution: |
  cd /home/learner/lab/getting-started/the-three-areas/split
  printf 'rye\n' >> menu.txt
  git add menu.txt
  printf 'spelt\n' >> menu.txt
  git diff
  git diff --cached
  git diff HEAD
```

```task
id: areas-commit-the-middle
title: Commit the staged version and keep the later edit
goal: |
  In the prepared repository at `~/lab/getting-started/the-three-areas/commit-middle`, add rye and spelt to the one-line menu, but record only rye in a second commit with the message `Add rye`.

  Leave spelt as an unstaged third line in the working file. The index must agree with the new commit, and hours.txt must remain untouched.
setup: |
  BAKERY_START=/home/learner/lab/getting-started/the-three-areas/commit-middle
  @include shared/bakery-start.sh
hints:
  - 'Stage after adding rye and before adding spelt.'
  - 'Use an ordinary `git commit -m` after the second edit; do not add again or use -a.'
  - 'Afterward, --cached should be empty while plain diff shows spelt.'
checks:
  - name: HEAD contains rye and the index matches that snapshot
    run: cd /home/learner/lab/getting-started/the-three-areas/commit-middle && git diff --cached --quiet && git show HEAD:menu.txt
    expect: |
      sourdough
      rye
  - name: The third line remains only as an unstaged menu edit
    run: cd /home/learner/lab/getting-started/the-three-areas/commit-middle && cat menu.txt && git status --short | sed 's/^/|/'
    expect: |
      sourdough
      rye
      spelt
      | M menu.txt
  - name: The second commit has the intended message and retains the first menu as its parent
    run: cd /home/learner/lab/getting-started/the-three-areas/commit-middle && git rev-list --count HEAD && git log -1 --format=%s && git show HEAD~1:menu.txt
    expect: |
      2
      Add rye
      sourdough
solution: |
  cd /home/learner/lab/getting-started/the-three-areas/commit-middle
  printf 'rye\n' >> menu.txt
  git add menu.txt
  printf 'spelt\n' >> menu.txt
  git commit -m 'Add rye'
  git diff --cached
  git diff
```

```task
id: areas-unstage-preserve
title: Remove an edit from the next snapshot without losing it
goal: |
  The button below creates `~/lab/getting-started/the-three-areas/unstage` with sourdough committed and a second line, rye, already staged in menu.txt.

  Unstage the rye change. Keep both lines in the working file, retain the original commit and leave hours.txt unchanged.
setup: |
  BAKERY_START=/home/learner/lab/getting-started/the-three-areas/unstage
  BAKERY_STAGE_RYE=1
  @include shared/bakery-start.sh
hints:
  - '`git restore --staged menu.txt` chooses the index as the destination.'
  - 'Compare `git show :menu.txt` with `cat menu.txt` after unstaging.'
checks:
  - name: The index is back at the original committed snapshot
    run: cd /home/learner/lab/getting-started/the-three-areas/unstage && test "$(git rev-list --count HEAD)" = 1 && git diff --cached --quiet && test "$(git rev-parse :menu.txt)" = "$(git rev-parse HEAD:menu.txt)" && echo restored
    expect: restored
  - name: Both working lines survive and the only change is the unstaged menu
    run: cd /home/learner/lab/getting-started/the-three-areas/unstage && cat menu.txt && git status --short | sed 's/^/|/'
    expect: |
      sourdough
      rye
      | M menu.txt
solution: |
  cd /home/learner/lab/getting-started/the-three-areas/unstage
  git restore --staged menu.txt
  git show :menu.txt
  cat menu.txt
  git status --short
```
