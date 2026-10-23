---
id: reading-history
title: Reading history
summary: "Interrogate a seven-commit history four ways: list it with git log and draw its shape with --graph --all, open one commit with git show, attribute each line of a file with git blame, and find the commit that introduced a string with git log -S. Learn why -S misses an edit that -G finds."
minutes: 35
objectives:
  - Read every field of a default log entry, including a merge's second parent
  - Summarize history with --oneline, --stat and --format, and choose a useful level of detail
  - Draw branch and merge structure with --graph --oneline --all, and follow the mainline with --first-parent
  - Open one commit with git show, and read a file as it was in an older commit
  - Attribute lines to commits and authors with git blame and git blame -L
  - Find the commit that introduced or removed a string with git log -S, and distinguish it from -G
sources:
  - title: "Pro Git, 2.3 Viewing the Commit History"
    url: https://git-scm.com/book/en/v2/Git-Basics-Viewing-the-Commit-History
  - title: "Pro Git, 7.1 Revision Selection"
    url: https://git-scm.com/book/en/v2/Git-Tools-Revision-Selection
  - title: "git-log"
    url: https://git-scm.com/docs/git-log
  - title: "git-blame"
    url: https://git-scm.com/docs/git-blame
  - title: "git-show"
    url: https://git-scm.com/docs/git-show
resources:
  - title: "git-log: commit formatting"
    url: https://git-scm.com/docs/git-log#_commit_formatting
    kind: reference
    note: "Every placeholder --format accepts, which is how a log line becomes input for another program."
  - title: "gitrevisions"
    url: https://git-scm.com/docs/gitrevisions
    kind: reference
    note: "The grammar behind HEAD~2, HEAD^2 and ranges; worth reading once, then keeping nearby."
  - title: "git-blame: incremental and porcelain formats"
    url: https://git-scm.com/docs/git-blame#_the_porcelain_format
    kind: reference
    note: "The machine-readable blame output this lesson samples, field by field."
---

## A history worth reading

Reading history is a search problem, not a browsing problem. The questions that come up in real work are specific: when did this value change, who wrote this line, what did this file look like before the rewrite, which commit removed that option. Git answers each with a different command, and knowing which one to reach for is most of the skill.

Pro Git introduces the listing options in [Viewing the Commit History](https://git-scm.com/book/en/v2/Git-Basics-Viewing-the-Commit-History). This lesson builds a history with answers hidden in it, then asks the questions.

Set an identity and build it. The commands below are the ones from earlier lessons, plus two that belong to [[branches-and-merging]]: `git switch -c` starts a parallel line of work, and `git merge` brings it back. They are here to give the history a real shape; the branching module explains them properly.

```console runnable
$ mkdir -p ~/lab/everyday-git/reading-history

$ cd ~/lab/everyday-git/reading-history

$ git config set --global user.name "John Doe"

$ git config set --global user.email john@example.com

$ mkdir orders

$ cd orders

$ git init -b main -q

$ mkdir docs

$ printf 'sourdough 12\nrye 8\nspelt 6\nbaguette 20\n' > recipes.txt

$ printf 'Weekly order sheet\n' > docs/notes.md

$ git add .

$ git commit -q -m "Record the first order sheet"

$ printf 'olive 3\n' >> recipes.txt

$ git -c user.name="Night Baker" -c user.email=night@example.com commit -q -a -m "Add the olive loaf"

$ sed -i 's/^sourdough 12$/sourdough 14/' recipes.txt

$ git commit -q -a -m "Raise the sourdough order"

$ printf 'sourdough,3.20\nrye,2.80\n' > prices.csv

$ git add prices.csv

$ git commit -q -m "Publish the first price list"

$ git switch -q -c weekend

$ printf 'cinnamon 6\nbrioche 5\n' > specials.txt

$ git add specials.txt

$ git -c user.name="Night Baker" -c user.email=night@example.com commit -q -m "Add the weekend specials"

$ git switch -q main

$ printf 'Deliveries start at six\n' >> docs/notes.md

$ git commit -q -a -m "Note the delivery time"

$ git merge -q --no-ff -m "Merge the weekend specials" weekend

$ git log --oneline
98e459d Merge the weekend specials
dfac7a4 Note the delivery time
af8f832 Add the weekend specials
7eea8ca Publish the first price list
a7b64e5 Raise the sourdough order
5251d17 Add the olive loaf
890ba46 Record the first order sheet
```

Three options in that script are worth naming. `-q` asks a command to work quietly, which is why almost nothing printed. `git commit -a` stages every tracked file's current content and commits it in one step, so it is a shortcut for `git add -u` followed by a commit; it never picks up an untracked file. `git -c user.name=... -c user.email=...` supplies an identity for that one invocation, as *Setting up Git* showed, which is how two authors appear in a history built in one sitting.

`git log --oneline` is the summary to start from: seven commits, newest first, each an abbreviated name and a subject. Your names will differ, because they are computed from content, authors and times.

## Every field of a log entry

The default format is longer, and nothing in it is decoration:

```console runnable
$ git log -2
commit 98e459d870679c212a52a19d74a48e3b175d9003
Merge: dfac7a4 af8f832
Author: John Doe <john@example.com>
Date:   Mon Oct 19 20:00:56 2026 +0000

    Merge the weekend specials

commit dfac7a42551ad9d46896669adb1ff595a58388ff
Author: John Doe <john@example.com>
Date:   Mon Oct 19 20:00:56 2026 +0000

    Note the delivery time
```

`-2` limits the listing to two entries; any number works, and `-1` is the common case of *just the current commit*.

The first entry has one field the second does not:

- **`commit 98e459d8...`** is the full object name. The `--oneline` listing abbreviated this same value.
- **`Merge: dfac7a4 af8f832`** lists the abbreviated names of both parents, in order. Only a commit with more than one parent has this line, so its presence is how you recognize a merge in a default listing. The first name is the commit that was checked out when the merge ran; the second is the branch that was merged in.
- **`Author: John Doe <john@example.com>`** is the recorded identity, as configured when the commit was made.
- **`Date:   Mon Oct 19 20:00:56 2026 +0000`** is the author date with its offset from UTC. Every commit here shares a timestamp because the script made them in the same second; a real history spreads out.
- **The indented line** is the message. A message can have many lines; the first is the subject that `--oneline` prints.

A commit also records a committer, which is usually the same person and so is not shown by default. [[rewriting-history]] uses histories where the two differ.

## Choose how much detail to print

```console runnable
$ git log --oneline --stat -2
98e459d Merge the weekend specials
dfac7a4 Note the delivery time
 docs/notes.md | 1 +
 1 file changed, 1 insertion(+)
```

`--stat` adds a per-file summary under each entry, and the two options combine: a one-line header plus a file list. The `Note the delivery time` commit changed one file by one line.

The merge above it has no file list at all. A merge has two parents, so there is no single pair of snapshots to summarize, and a plain log omits diff output for it rather than guessing which comparison you meant. [[branches-and-merging]] covers the options that ask for a merge's changes explicitly.

For anything beyond reading, pick the fields yourself:

```console runnable
$ git log --format="%h %an %s" -3
98e459d John Doe Merge the weekend specials
dfac7a4 John Doe Note the delivery time
af8f832 Night Baker Add the weekend specials
```

`--format` takes placeholders: **`%h`** is the abbreviated commit name, **`%an`** the author name, **`%s`** the subject. The literal spaces between them are kept, so the result is three predictable columns with no headers or blank lines. This is the form to use when another program reads the output; [[debugging-and-automation]] builds on it.

## The shape of the history

A list cannot show that two lines of work happened in parallel. A graph can:

```console runnable
$ git log --graph --oneline --all
*   98e459d Merge the weekend specials
|\  
| * af8f832 Add the weekend specials
* | dfac7a4 Note the delivery time
|/  
* 7eea8ca Publish the first price list
* a7b64e5 Raise the sourdough order
* 5251d17 Add the olive loaf
* 890ba46 Record the first order sheet
```

Three options each do one thing. **`--graph`** draws the parent relationships in the left margin, **`--oneline`** keeps each commit to a single row, and **`--all`** includes every branch instead of only the current one.

Read the drawing from the bottom up, because that is the direction history was made in:

- The four **`*`** rows at the bottom are a single column: four commits in a straight line, each the parent of the one above.
- **`|/`** is where the line divides, going upward: two commits were made starting from `7eea8ca`.
- **`* | dfac7a4`** is on the left column and **`| * af8f832`** on the right: `Note the delivery time` and `Add the weekend specials` are siblings, neither one an ancestor of the other.
- **`|\`** under the top row shows two lines arriving at one commit, and **`*   98e459d`** is that merge.

The same structure is what the `Merge:` line reported in the previous section, drawn instead of listed. When you want only the trunk, ask for the first parent of each commit:

```console runnable
$ git log --oneline --first-parent
98e459d Merge the weekend specials
dfac7a4 Note the delivery time
7eea8ca Publish the first price list
a7b64e5 Raise the sourdough order
5251d17 Add the olive loaf
890ba46 Record the first order sheet
```

Six rows instead of seven. `--first-parent` follows only the left-hand parent at each merge, so the work that arrived from `weekend` is represented by the merge itself rather than by its own commit. That is the view that answers *what happened on this branch*, with each merge as one event.

```quiz
id: history-graph-reading
question: In the graph above, what is the relationship between dfac7a4 and af8f832?
options:
  - af8f832 is the parent of dfac7a4
  - text: Neither is an ancestor of the other; they were made in parallel and the merge above joins them
    correct: true
  - They are the same commit shown twice
  - dfac7a4 is a merge of af8f832
explain: The two rows sit in separate columns under a merge that has both as parents. Parallel columns mean neither commit is reachable from the other.
```

## Open one commit

```console runnable
$ git show --stat HEAD
commit 98e459d870679c212a52a19d74a48e3b175d9003
Merge: dfac7a4 af8f832
Author: John Doe <john@example.com>
Date:   Mon Oct 19 20:00:56 2026 +0000

    Merge the weekend specials

 specials.txt | 2 ++
 1 file changed, 2 insertions(+)

$ git show HEAD~1
commit dfac7a42551ad9d46896669adb1ff595a58388ff
Author: John Doe <john@example.com>
Date:   Mon Oct 19 20:00:56 2026 +0000

    Note the delivery time

diff --git a/docs/notes.md b/docs/notes.md
index 4c00588..2a74f33 100644
--- a/docs/notes.md
+++ b/docs/notes.md
@@ -1 +1,2 @@
 Weekly order sheet
+Deliveries start at six
```

`git show` prints one object. For a commit it prints the same header as `git log`, then its changes.

The first command asks about the merge and does get a summary: **`specials.txt | 2 ++`**, the file that came in from the other line of work. Where the log listing printed no file list for this commit, `show` summarized it against the first parent. The two commands make different default choices for a merge, so read the command you ran rather than assuming one answer.

The second command shows an ordinary commit in full, header then patch. Its hunk adds `Deliveries start at six` below the unchanged `Weekly order sheet` line. **`HEAD~1`** means one commit back along the first parent, which is the same commit the log listed second.

A revision and a path together read a file as it was:

```console runnable
$ git show HEAD~2:recipes.txt
sourdough 14
rye 8
spelt 6
baguette 20
olive 3

$ git show --oneline --name-status HEAD~3
a7b64e5 Raise the sourdough order
M	recipes.txt
```

**`HEAD~2:recipes.txt`** is the revision, a colon, then the path — the same spelling *The working tree, the index and HEAD* used for `HEAD:menu.txt`. The output is the file's whole content at that commit, not a patch. This is the command for *what did this look like before*, and it never changes your working file.

**`--name-status`** replaces the patch with one row per path and a letter: **`M	recipes.txt`** for modified, with **`A`** for added and **`D`** for deleted in other commits. With `--oneline` it is a compact answer to *which files did this commit touch*.

## Who wrote this line

```console runnable
$ git blame recipes.txt
a7b64e5e (John Doe    2026-10-19 20:00:56 +0000 1) sourdough 14
^890ba46 (John Doe    2026-10-19 20:00:56 +0000 2) rye 8
^890ba46 (John Doe    2026-10-19 20:00:56 +0000 3) spelt 6
^890ba46 (John Doe    2026-10-19 20:00:56 +0000 4) baguette 20
5251d17a (Night Baker 2026-10-19 20:00:56 +0000 5) olive 3
```

`git blame` answers a different question from the log: for each line *as it is now*, which commit last changed it. Every row has five parts:

- **The commit name**, abbreviated. Three different commits are responsible for these five lines.
- **The `^` before `890ba46`** marks a boundary commit: the oldest commit in the range being examined, here the first commit of the project. The caret means *this line was already there when the examined history began*, so blame did not look further back.
- **The author name**, padded to a common width. `John Doe   ` is padded to match `Night Baker`, which is why the dates line up.
- **The author date and offset.**
- **The line number**, then `)` and the line's content.

The useful reading is the differences. Line 1 belongs to `a7b64e5`, `Raise the sourdough order`, not to the commit that first wrote the sourdough line: blame reports the last change, and that line was edited from `12` to `14`. Lines 2 to 4 have never been touched since the first commit. Line 5 is the only line by `Night Baker`.

Blame is about one file at a time, and it has nothing to say about a line that was deleted — that line is not in the file any more. For deletions, the pickaxe in the next section is the right tool.

Narrow it when the file is long, and make it machine-readable when a script needs it:

```console runnable
$ git blame -L 1,2 recipes.txt
a7b64e5e (John Doe 2026-10-19 20:00:56 +0000 1) sourdough 14
^890ba46 (John Doe 2026-10-19 20:00:56 +0000 2) rye 8

$ git blame --porcelain -L 1,1 recipes.txt
a7b64e5eae6de99a1ab7798bd4a449853f3da22f 1 1 1
author John Doe
author-mail <john@example.com>
author-time 1792440056
author-tz +0000
committer John Doe
committer-mail <john@example.com>
committer-time 1792440056
committer-tz +0000
summary Raise the sourdough order
previous 5251d17a6d1783db4ce995a22a0d1a3b2a3ea484 recipes.txt
filename recipes.txt
	sourdough 14
```

**`-L 1,2`** limits the output to a line range. The names are padded less here, because padding is computed for the lines actually printed — `Night Baker` is not among them. A column width is a display choice, not data.

**`--porcelain`** prints the same information as labelled fields, which is what to parse in a script:

- **The first row** is the commit's full name, then the line's number in the original commit, its number in the final file, and how many lines this group covers.
- **`author`, `author-mail`, `author-time`, `author-tz`** are the author's name, address, Unix timestamp and zone offset, with the same four fields for the committer.
- **`summary`** is the commit's subject line.
- **`previous 5251d17a... recipes.txt`** names the commit and filename this line's history continues from — the reference blame would follow to keep going back.
- **`filename`** is the path in that commit, and the final tab-indented row is the line's content.

## Which commit touched this string

The pickaxe searches history by content rather than by message or author:

```console runnable
$ git log --oneline -S 'olive'
5251d17 Add the olive loaf

$ git log --oneline -S 'sourdough'
7eea8ca Publish the first price list
890ba46 Record the first order sheet

$ git log --oneline -G 'sourdough'
7eea8ca Publish the first price list
a7b64e5 Raise the sourdough order
890ba46 Record the first order sheet
```

**`-S 'olive'`** finds one commit, the one that introduced the word. That is the ordinary use: *when did this string arrive, or leave*.

The second and third commands look like the same question with the same word, and they return different answers. The difference is what each option tests:

- **`-S`** reports commits where the **number of occurrences** of the string changed. `890ba46` created the sourdough line, taking the count from zero to one. `7eea8ca` added `sourdough,3.20` to `prices.csv`, taking it from one to two.
- **`-G`** reports commits whose **patch text contains a match** anywhere. Its answer includes `a7b64e5`, `Raise the sourdough order`, which `-S` left out.

`a7b64e5` changed `sourdough 12` to `sourdough 14`. That patch removes one line containing `sourdough` and adds another containing `sourdough`, so the number of occurrences before and after is the same — one. `-S` is designed to skip exactly that kind of churn, which is what makes it good at finding where a string came from. `-G` is the one to use when you want every patch that mentions something, including an edit within a line.

Add a patch to see why a result matched:

```console runnable
$ git log -S 'olive' -p
commit 5251d17a6d1783db4ce995a22a0d1a3b2a3ea484
Author: Night Baker <night@example.com>
Date:   Mon Oct 19 20:00:56 2026 +0000

    Add the olive loaf

diff --git a/recipes.txt b/recipes.txt
index 7da9d89..7982a4b 100644
--- a/recipes.txt
+++ b/recipes.txt
@@ -2,3 +2,4 @@ sourdough 12
 rye 8
 spelt 6
 baguette 20
+olive 3
```

**`-p`** prints each matching commit's patch, so the answer carries its own evidence: the single added line `+olive 3`. The hunk header's trailing **`sourdough 12`** is the nearest preceding line for context, and it is the content at *that* commit, before the sourdough line was edited.

This also works for a string that no longer exists anywhere. Blame cannot find a deleted line, because blame starts from the current file; the pickaxe starts from the history.

```quiz
id: history-pickaxe-vs-regex
question: A commit changes the line timeout 30 to timeout 60. Which search lists that commit?
options:
  - '`git log -S timeout`'
  - text: '`git log -G timeout`'
    correct: true
  - Both list it
  - Neither can find a changed line
explain: -S reports commits where the number of occurrences of the string changed. The edit removes one line containing timeout and adds another, so the count is unchanged. -G matches the patch text and reports it.
```

## Who, and where

Two last questions come up constantly: who has been working here, and what happened to one part of the project.

```console runnable
$ git shortlog -sn HEAD
     5	John Doe
     2	Night Baker

$ git log --oneline --author="Night Baker"
af8f832 Add the weekend specials
5251d17 Add the olive loaf

$ git log --oneline -- docs
dfac7a4 Note the delivery time
890ba46 Record the first order sheet

$ git log --oneline -- specials.txt
af8f832 Add the weekend specials
```

`git shortlog` groups commits by author. **`-s`** prints a count instead of the subjects and **`-n`** sorts by that count, giving five commits for `John Doe` and two for `Night Baker`. The explicit `HEAD` matters: given no revision, `git shortlog` expects a list of commits on its standard input, so a plain `git shortlog -sn` in a script can appear to produce nothing.

`--author="Night Baker"` filters by a pattern matched against the author field, and finds the same two commits from the other side.

The last two commands filter by path, with the `--` separator *The command line and paths* explained. `-- docs` lists the two commits that touched anything under that directory; `-- specials.txt` lists the single commit that created that file. Each answer is a subset of the same history, not a different history.

[[inspecting-history]] takes these further: ranges, `--since`, `--grep`, following a file across a rename, and the searches that cross merges.

```mistakes
- **Reading a blame name as the line's original author.** Blame reports the commit that last changed the line. An edit to an existing line moves the attribution to the editor.
- **Expecting blame to find a deleted line.** It starts from the file as it is now. Use `git log -S` or `-G` to find where content left the project.
- **Using -S to find every mention of a word.** It reports changes in the number of occurrences, so an edit within a line is skipped by design. `-G` matches the patch text.
- **Assuming a plain log lists a merge's changes.** A merge has two parents, so diff output is omitted for it unless you ask for a specific comparison.
- **Running git shortlog with no revision in a script.** It then reads commits from standard input and can look silent. Give it `HEAD` or a range.
- **Treating the abbreviated name as the commit's identity.** It is a prefix of the full name, long enough to be unambiguous today in this repository.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own copy of the seven-commit history.

```task
id: history-find-the-string
title: Find where a line came from
goal: |
  The button below creates `~/lab/everyday-git/reading-history/find` with seven commits.

  Two different searches are needed. Write the subject of the commit that introduced the word `olive` into `one-arrival.txt`. Then write the subjects of every commit whose patch mentions `sourdough`, newest first, into `all-mentions.txt`. Put nothing else in either file, and make no commit.
setup: |
  HISTORY_DIR=/home/learner/lab/everyday-git/reading-history/find
  @include shared/history-start.sh
hints:
  - 'One option reports commits where the number of occurrences changed; the other matches the patch text.'
  - '`--format=%s` prints a subject without its hash.'
  - 'Both answers come from the same repository, so run the commands with that repository as your current directory.'
checks:
  - name: The arrival of olive is attributed to one commit
    run: cd /home/learner/lab/everyday-git/reading-history/find && test -s one-arrival.txt && test "$(cat one-arrival.txt)" = "$(git log --format=%s -S olive)" && echo same
    expect: same
  - name: Every patch mentioning sourdough is listed, in history order
    run: cd /home/learner/lab/everyday-git/reading-history/find && test -s all-mentions.txt && test "$(cat all-mentions.txt)" = "$(git log --format=%s -G sourdough)" && echo same
    expect: same
  - name: The two answers are not the same list
    run: cd /home/learner/lab/everyday-git/reading-history/find && test "$(wc -l < one-arrival.txt)" -lt "$(wc -l < all-mentions.txt)" && echo narrower
    expect: narrower
solution: |
  cd /home/learner/lab/everyday-git/reading-history/find
  git log --oneline -S olive
  git log --format=%s -S olive > one-arrival.txt
  git log --format=%s -G sourdough > all-mentions.txt
  cat one-arrival.txt all-mentions.txt
```

```task
id: history-attribute-a-line
title: Attribute two lines of a file
goal: |
  In the prepared repository at `~/lab/everyday-git/reading-history/attribute`, `recipes.txt` has five lines.

  Write the author name of the commit responsible for line 5 into `line5-author.txt`. Write the subject of the commit responsible for line 1 into `line1-subject.txt`. Both files hold one line and nothing else, and the repository stays unchanged.
setup: |
  HISTORY_DIR=/home/learner/lab/everyday-git/reading-history/attribute
  @include shared/history-start.sh
hints:
  - '`git blame -L 5,5 recipes.txt` restricts the output to the line you care about.'
  - 'The porcelain format labels the fields, so `author` and `summary` can be read out of it directly.'
  - 'Line 1 was edited after it was first written, and blame reports the last change.'
checks:
  - name: Line 5 is attributed to its author
    run: cd /home/learner/lab/everyday-git/reading-history/attribute && test "$(cat line5-author.txt)" = "$(git blame --porcelain -L 5,5 recipes.txt | sed -n 's/^author //p')" && echo same
    expect: same
  - name: Line 1 is attributed to the commit that last changed it
    run: cd /home/learner/lab/everyday-git/reading-history/attribute && test "$(cat line1-subject.txt)" = "$(git blame --porcelain -L 1,1 recipes.txt | sed -n 's/^summary //p')" && echo same
    expect: same
  - name: The answers name a different commit for each line, and nothing was committed
    run: cd /home/learner/lab/everyday-git/reading-history/attribute && test "$(cat line1-subject.txt)" != "$(cat line5-author.txt)" && git rev-list --count HEAD
    expect: '7'
solution: |
  cd /home/learner/lab/everyday-git/reading-history/attribute
  git blame recipes.txt
  git blame --porcelain -L 5,5 recipes.txt | sed -n 's/^author //p' > line5-author.txt
  git blame --porcelain -L 1,1 recipes.txt | sed -n 's/^summary //p' > line1-subject.txt
  cat line5-author.txt line1-subject.txt
```

```task
id: history-report-the-shape
title: Report the shape of the history
goal: |
  The prepared repository at `~/lab/everyday-git/reading-history/shape` ends in a merge.

  Write the subjects of the mainline commits, newest first, counting each merge as one event, into `mainline.txt`. Write the two abbreviated parent names of the merge commit, space-separated on one line, into `parents.txt`. Change nothing in the repository.
hints:
  - 'One log option follows only the first parent of each commit.'
  - 'The default log entry already prints a merge''s parents on their own line.'
  - '`--format=%p` prints the abbreviated parents of a commit.'
setup: |
  HISTORY_DIR=/home/learner/lab/everyday-git/reading-history/shape
  @include shared/history-start.sh
checks:
  - name: The mainline report counts the merge as one event
    run: cd /home/learner/lab/everyday-git/reading-history/shape && test -s mainline.txt && test "$(cat mainline.txt)" = "$(git log --format=%s --first-parent)" && echo same
    expect: same
  - name: The mainline report is shorter than the full history
    run: cd /home/learner/lab/everyday-git/reading-history/shape && test "$(wc -l < mainline.txt)" -lt "$(git rev-list --count HEAD)" && echo shorter
    expect: shorter
  - name: Both parents of the merge are reported in order
    run: cd /home/learner/lab/everyday-git/reading-history/shape && test -s parents.txt && test "$(cat parents.txt)" = "$(git log -1 --format=%p HEAD)" && echo same
    expect: same
solution: |
  cd /home/learner/lab/everyday-git/reading-history/shape
  git log --graph --oneline --all
  git log --format=%s --first-parent > mainline.txt
  git log -1 --format=%p HEAD > parents.txt
  cat mainline.txt parents.txt
```
