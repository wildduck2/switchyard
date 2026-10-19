---
id: stashing
title: Stashing
summary: "A stash is a place to put unfinished work when something more urgent arrives. Save a staged change, an unstaged change and an untracked file in one entry, read what is in an entry before trusting it, restore it with the staging intact, and turn an entry that no longer applies into a branch instead of fighting a conflict."
minutes: 35
objectives:
  - Save unfinished work with git stash push, including untracked files with -u
  - Read what an entry contains with git stash list and git stash show -p
  - Restore work with pop and apply, and keep the staging with --index
  - Limit an entry to some paths with a pathspec
  - Handle an entry that conflicts, and move one to a new branch with git stash branch
sources:
  - title: "Pro Git, 7.3 Stashing and Cleaning"
    url: https://git-scm.com/book/en/v2/Git-Tools-Stashing-and-Cleaning
  - title: "git-stash"
    url: https://git-scm.com/docs/git-stash
  - title: "gitrevisions: stash@{n}"
    url: https://git-scm.com/docs/gitrevisions#Documentation/gitrevisions.txt-emltrefnamegtltngtemegemmaster1em
resources:
  - title: "git-stash: discussion"
    url: https://git-scm.com/docs/git-stash#_discussion
    kind: reference
    note: "What an entry is made of, in Git's own words: a commit whose parents are your HEAD, your index and, with -u, your untracked files."
  - title: "git-worktree"
    url: https://git-scm.com/docs/git-worktree
    kind: tool
    note: "The alternative when the interruption is large: a second working tree on another branch, instead of setting the first one aside."
---

## A shelf, not a filing cabinet

Something urgent arrives while your work is half done. You cannot commit it — it does not work yet, and a commit saying `wip` is a commit someone will have to read later. You cannot leave it either, because the urgent thing needs a clean tree.

`git stash` records your uncommitted changes, resets the tree to HEAD, and keeps what it took in a list you can restore from. It is a shelf: the right place for something you intend to pick up within the hour, and the wrong place for anything you want to still recognize next month. A stash entry has no branch, no name of its own and no connection to the work it belongs to, so a list of nine of them is nine mysteries. If the interruption is big enough that you will forget, make a branch and commit.

Build three commits and some unfinished work on top:

```console runnable
$ mkdir -p ~/lab/everyday-git/stashing

$ cd ~/lab/everyday-git/stashing

$ git config set --global user.name "John Doe"

$ git config set --global user.email john@example.com

$ mkdir orders

$ cd orders

$ git init -b main -q

$ printf 'sourdough 12\nrye 8\nspelt 6\n' > recipes.txt

$ printf 'seven until two\n' > hours.txt

$ git add recipes.txt hours.txt

$ git commit -q -m "Record the first order sheet"

$ printf 'olive 3\n' >> recipes.txt

$ git commit -q -a -m "Add the olive loaf"

$ printf 'sourdough,3.20\nrye,2.80\n' > prices.csv

$ git add prices.csv

$ git commit -q -m "Publish the first price list"

$ git log --oneline
f9e9ab5 Publish the first price list
dbec77a Add the olive loaf
05a4331 Record the first order sheet
```

## What a plain push takes

Three kinds of change, so that the scope of the command is visible: one staged, one not, and one file Git has never seen.

```console runnable
$ sed -i 's/^rye 8$/rye 9/' recipes.txt

$ printf 'nine until three\n' > hours.txt

$ git add hours.txt

$ printf 'cinnamon 4\n' > specials.txt

$ git status --short
M  hours.txt
 M recipes.txt
?? specials.txt

$ git stash push
Saved working directory and index state WIP on main: f9e9ab5 Publish the first price list

$ git status --short
?? specials.txt

$ git stash list
stash@{0}: WIP on main: f9e9ab5 Publish the first price list

$ cat recipes.txt
sourdough 12
rye 8
spelt 6
olive 3

$ cat hours.txt
seven until two
```

`git stash push` took the staged change and the unstaged change and left the untracked file alone. Both tracked files are back to their committed content, and `git status --short` now shows only `specials.txt`.

The entry is named **`stash@{0}`**, and the message Git wrote for it — **`WIP on main: f9e9ab5 Publish the first price list`** — records the branch and the commit the work was sitting on. That is all the context an automatic message can give you, which is why the next section is about writing your own.

Three spellings do the same thing: `git stash`, `git stash push` and the older `git stash save`. `push` is the one the documentation treats as current, and the only one that takes a pathspec.

## Read before you restore

An entry is a diff, and `git stash show` prints it:

```console runnable
$ git stash show
 hours.txt   | 2 +-
 recipes.txt | 2 +-
 2 files changed, 2 insertions(+), 2 deletions(-)

$ git stash show -p
diff --git a/hours.txt b/hours.txt
index 5566595..a52fac0 100644
--- a/hours.txt
+++ b/hours.txt
@@ -1 +1 @@
-seven until two
+nine until three
diff --git a/recipes.txt b/recipes.txt
index f1e7db7..3834566 100644
--- a/recipes.txt
+++ b/recipes.txt
@@ -1,4 +1,4 @@
 sourdough 12
-rye 8
+rye 9
 spelt 6
 olive 3
```

With no options it prints a diffstat; **`-p`** prints the patch. Both default to `stash@{0}`, and both accept any other entry by name, as in `git stash show -p stash@{2}`.

Notice what the diffstat does **not** tell you: which of those two changes was staged. A stash entry remembers the distinction, but `show` flattens it, and so does the default restore.

## Pop, and the distinction it loses

```console runnable
$ git stash pop
On branch main
Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   hours.txt
	modified:   recipes.txt

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	specials.txt

no changes added to commit (use "git add" and/or "git commit -a")
Dropped refs/stash@{0} (2a5ae93ae61fe8d5a5cf47dcfd47765f6f831e12)

$ git status --short
 M hours.txt
 M recipes.txt
?? specials.txt

$ git stash list
```

Both changes are back, and both are **unstaged**: `hours.txt` was staged when it went in and is not staged now. `git stash pop` applies the entry to the working tree only, then prints a status listing and **`Dropped refs/stash@{0}`** with the full name of the entry it deleted. The list is empty again.

The lost staging is usually harmless and occasionally infuriating, if the staged half was a carefully built partial commit. The fix is one option.

## apply, --index, and drop

```console runnable
$ git add hours.txt

$ git status --short
M  hours.txt
 M recipes.txt
?? specials.txt

$ git stash push -m "evening prices"
Saved working directory and index state On main: evening prices

$ git stash list
stash@{0}: On main: evening prices

$ git stash apply
On branch main
Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   hours.txt
	modified:   recipes.txt

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	specials.txt

no changes added to commit (use "git add" and/or "git commit -a")

$ git status --short
 M hours.txt
 M recipes.txt
?? specials.txt

$ git restore --staged --worktree recipes.txt hours.txt

$ git status --short
?? specials.txt

$ git stash apply --index
On branch main
Changes to be committed:
  (use "git restore --staged <file>..." to unstage)
	modified:   hours.txt

Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   recipes.txt

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	specials.txt


$ git status --short
M  hours.txt
 M recipes.txt
?? specials.txt

$ git stash list
stash@{0}: On main: evening prices

$ git stash drop
Dropped refs/stash@{0} (9d0f06c9be549fdf7d7b9d4f1b58aa004726ae6b)

$ git stash list
```

Four things happened there.

**`-m "evening prices"`** gave the entry a message of your own, and the list line changed shape to match: `On main: evening prices` instead of `WIP on main: <commit>`. One sentence about what the work is turns a shelf into something you can come back to.

**`git stash apply`** restored the changes and left the entry in the list. That is the only difference from `pop`, and it is the safer default when you are not sure the entry will apply the way you want: apply, look, and drop it yourself once you are satisfied.

**`--index`** restored the staging as well. The listing distinguishes `Changes to be committed` from `Changes not staged for commit`, and `git status --short` shows `M  hours.txt` with the letter back in the first column. Both `apply` and `pop` take this option.

**`git stash drop`** deleted the entry and printed its full object name. With no argument it drops `stash@{0}`; `git stash drop stash@{2}` drops a specific one, and `git stash clear` deletes every entry at once, which is rarely what anyone wants.

```quiz
id: stash-apply-vs-pop
question: What is the difference between git stash pop and git stash apply?
options:
  - pop restores the staging, apply does not
  - text: pop deletes the entry after restoring it, apply leaves it in the list
    correct: true
  - apply works on untracked files, pop does not
  - pop can only be used once per branch
explain: Both restore the same content, and both need --index to restore the staging. pop drops the entry when it succeeds, which is why apply is the safer choice when you want to inspect the result first.
```

## Untracked files need asking for

A plain push ignores files Git has never seen, which is the behaviour you want most of the time: build output and editor leftovers do not belong on the shelf. When the new file is part of the work, ask for it:

```console runnable
$ git status --short
M  hours.txt
 M recipes.txt
?? specials.txt

$ git stash push -m "with the specials"
Saved working directory and index state On main: with the specials

$ git status --short
?? specials.txt

$ git stash pop
On branch main
Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   hours.txt
	modified:   recipes.txt

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	specials.txt

no changes added to commit (use "git add" and/or "git commit -a")
Dropped refs/stash@{0} (03fb460b10f86e666a6fa72c14787a611d5ced07)

$ git stash push -u -m "specials included"
Saved working directory and index state On main: specials included

$ git status --short

$ ls
hours.txt
prices.csv
recipes.txt

$ git stash list
stash@{0}: On main: specials included

$ git stash show -p --include-untracked
diff --git a/hours.txt b/hours.txt
index 5566595..a52fac0 100644
--- a/hours.txt
+++ b/hours.txt
@@ -1 +1 @@
-seven until two
+nine until three
diff --git a/recipes.txt b/recipes.txt
index f1e7db7..3834566 100644
--- a/recipes.txt
+++ b/recipes.txt
@@ -1,4 +1,4 @@
 sourdough 12
-rye 8
+rye 9
 spelt 6
 olive 3
diff --git a/specials.txt b/specials.txt
new file mode 100644
index 0000000..86263d1
--- /dev/null
+++ b/specials.txt
@@ -0,0 +1 @@
+cinnamon 4

$ git show --no-patch --format='%h %p %s' stash@{0}
0acde52 f9e9ab5 5458ce2 f3021ad On main: specials included

$ git stash pop
On branch main
Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   hours.txt
	modified:   recipes.txt

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	specials.txt

no changes added to commit (use "git add" and/or "git commit -a")
Dropped refs/stash@{0} (0acde52c29457c672f283fd131ce91e78ed5b574)

$ ls
hours.txt
prices.csv
recipes.txt
specials.txt
```

The first push left `?? specials.txt` behind, as before. The second, with **`-u`**, took it too: `git status --short` prints nothing at all, and `ls` confirms the file is off the disk. That is the one dangerous moment in this lesson — a `-u` push moves a file you have no committed copy of into a stash entry, so dropping that entry destroys it.

`git stash show` hides untracked files by default; **`--include-untracked`** adds them, and `specials.txt` appears as a `new file` with its contents.

The last line before the pop explains why. `git show --no-patch --format='%h %p %s'` prints an entry's own name, then its parents, then its subject, and this entry has **three** parents: `f9e9ab5` is the commit you were on, `5458ce2` holds the index as it was, and `f3021ad` holds the untracked files. A stash entry is an ordinary commit — unreachable from any branch, which is why `git stash list` reads the reflog of `refs/stash` to find them. [[undo-and-recovery]] uses that fact to rescue an entry dropped by mistake.

```quiz
id: stash-untracked
question: You run git stash push on a tree with a modified tracked file and a brand new file. What happens to the new file?
options:
  - It is stashed with the rest
  - text: It stays in the working tree, because untracked files need -u
    correct: true
  - It is deleted
  - The command refuses to run
explain: A plain push takes tracked changes only. Use -u (or --include-untracked) to take new files as well, and remember that the only copy of such a file then lives in the stash entry.
```

## Taking only some paths

A pathspec after `--` limits the entry to the paths you name:

```console runnable
$ git add hours.txt

$ git status --short
M  hours.txt
 M recipes.txt
?? specials.txt

$ git stash push -m "just the recipes" -- recipes.txt
Saved working directory and index state On main: just the recipes

$ git status --short
M  hours.txt
?? specials.txt

$ git stash list
stash@{0}: On main: just the recipes

$ git stash pop
On branch main
Changes to be committed:
  (use "git restore --staged <file>..." to unstage)
	modified:   hours.txt

Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   recipes.txt

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	specials.txt

Dropped refs/stash@{0} (398fb03ca35f146aea6d6d88c17ec59df75efad2)

$ git status --short
M  hours.txt
 M recipes.txt
?? specials.txt
```

Only `recipes.txt` went to the shelf. The staged `hours.txt` was untouched, which is what the status shows between the two commands, and the pop put the one path back.

A related option goes the other way. **`--keep-index`** stashes everything but leaves the staged version in place in the working tree, so you can build and test exactly what you are about to commit:

```console runnable
$ git add hours.txt

$ git status --short
M  hours.txt
 M recipes.txt
?? specials.txt

$ git stash push --keep-index -m "everything but the index"
Saved working directory and index state On main: everything but the index

$ git status --short
M  hours.txt
?? specials.txt

$ git diff --cached --stat
 hours.txt | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ cat recipes.txt
sourdough 12
rye 8
spelt 6
olive 3

$ git stash pop
On branch main
Changes to be committed:
  (use "git restore --staged <file>..." to unstage)
	modified:   hours.txt

Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   recipes.txt

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	specials.txt

Dropped refs/stash@{0} (398fb03ca35f146aea6d6d88c17ec59df75efad2)

$ git status --short
M  hours.txt
 M recipes.txt
?? specials.txt
```

The staged `hours.txt` change survived in both the index and the file, while the unstaged `recipes.txt` change went away: a tree holding your prospective commit and nothing else. Read the entry's contents before relying on this one, though, because the entry still holds **both** changes. Popping it afterwards worked here because the staged content and the stashed content agree, and on a less tidy tree the same pop can conflict.

## When an entry no longer applies

A stash entry is a diff against the commit it was made on. Move the branch on, change the same line, and the entry stops fitting:

```console runnable
$ git stash push -m "rye nine"
Saved working directory and index state On main: rye nine

$ git status --short
?? specials.txt

$ sed -i 's/^rye 8$/rye 11/' recipes.txt

$ git commit -q -a -m "Raise the rye order"

$ git log --oneline -1
54709e4 Raise the rye order

$ git stash pop
Auto-merging recipes.txt
CONFLICT (content): Merge conflict in recipes.txt
On branch main
Changes to be committed:
  (use "git restore --staged <file>..." to unstage)
	modified:   hours.txt

Unmerged paths:
  (use "git restore --staged <file>..." to unstage)
  (use "git add <file>..." to mark resolution)
	both modified:   recipes.txt

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	specials.txt

The stash entry is kept in case you need it again.

$ git status --short
M  hours.txt
UU recipes.txt
?? specials.txt

$ cat recipes.txt
sourdough 12
<<<<<<< Updated upstream
rye 11
=======
rye 9
>>>>>>> Stashed changes
spelt 6
olive 3

$ git stash list
stash@{0}: On main: rye nine

$ git restore --staged --worktree recipes.txt

$ git status --short
M  hours.txt
?? specials.txt

$ git stash drop
Dropped refs/stash@{0} (eb6af8172819461b74605d386b7621ce91456acd)

$ git stash list
```

Git merged the entry into the tree, hit the rye line, and left conflict markers in the file. Three details are worth keeping:

- **`UU recipes.txt`** in the short status means both sides changed it. **`Updated upstream`** labels the content that is in your branch now and **`Stashed changes`** labels what came off the shelf.
- **The entry was not dropped.** `git stash list` still has it, and the message says so in as many words. A failed pop behaves like an apply, so nothing is lost while you decide.
- **The command exited nonzero**, which is what a script should check.

From here you resolve the file like any merge conflict — `git restore --staged --worktree` to abandon the attempt, as above, or edit the markers out and `git add` the result. [[merge-engine]] is the full treatment.

## Turn the entry into a branch

When an entry does not apply, or applies but belongs somewhere else, `git stash branch` is the clean way out: it creates a branch **at the commit the entry was made on**, where the entry is guaranteed to apply, restores it with the staging, and drops it.

```console runnable
$ printf 'brioche 5\n' > specials.txt

$ sed -i 's/^spelt 6$/spelt 7/' recipes.txt

$ git add specials.txt

$ git status --short
M  hours.txt
 M recipes.txt
A  specials.txt

$ git stash push -u -m "weekend trial"
Saved working directory and index state On main: weekend trial

$ git status --short

$ printf 'spelt,2.40\n' >> prices.csv

$ git commit -q -a -m "Add the spelt price"

$ git log --oneline
9cf1502 Add the spelt price
54709e4 Raise the rye order
f9e9ab5 Publish the first price list
dbec77a Add the olive loaf
05a4331 Record the first order sheet

$ git stash branch weekend-trial
Switched to a new branch 'weekend-trial'
On branch weekend-trial
Changes to be committed:
  (use "git restore --staged <file>..." to unstage)
	modified:   hours.txt
	new file:   specials.txt

Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   recipes.txt

Dropped refs/stash@{0} (161f547ab5c33ec338a9a2fe1601f440ad4a5d44)

$ git status --short
M  hours.txt
 M recipes.txt
A  specials.txt

$ git branch
  main
* weekend-trial

$ git log --oneline -1
54709e4 Raise the rye order
```

Read the last command carefully, because it is the whole point. `main` is at `9cf1502`, but the new branch's tip is **`54709e4`** — the commit that was HEAD when the entry was pushed. Git went back there to apply the entry, so there was nothing to conflict with.

The staging came back too, including `A  specials.txt` for the file that was staged and new. From here the work is on a branch with a name, and you can commit it, rebase it onto `main` later, or throw the branch away.

## The commands

| Command | Does |
| --- | --- |
| `git stash push` | save tracked changes, staged and unstaged, and reset to HEAD |
| `git stash push -m "<message>"` | the same, with a message you will understand later |
| `git stash push -u` | also save untracked files |
| `git stash push -- <path>` | save only the paths named |
| `git stash push --keep-index` | save everything, but leave the staged version in the working tree |
| `git stash list` | list the entries, newest as `stash@{0}` |
| `git stash show [-p] [stash@{n}]` | the diffstat, or with `-p` the patch |
| `git stash apply [--index]` | restore an entry and keep it in the list |
| `git stash pop [--index]` | restore an entry and delete it |
| `git stash drop [stash@{n}]` | delete an entry without restoring it |
| `git stash branch <name> [stash@{n}]` | new branch at the entry's own base, restore there, drop |

```mistakes
- **Using the stash as storage.** `WIP on main` is not a description, and nine entries are nine mysteries. Anything you will not finish today belongs on a branch with a name.
- **Forgetting that pop loses the staging.** Pass `--index` when the split between staged and unstaged mattered.
- **Expecting a plain push to take new files.** Untracked files stay behind without `-u`, which is usually right and sometimes the reason a pop brings back only half your work.
- **Dropping a `-u` entry.** For a file that was never committed, the entry is the only copy.
- **Assuming a failed pop lost the entry.** It is kept, and `git stash list` proves it. Resolve the conflict, or abandon the attempt and try `git stash branch` instead.
- **Running git stash clear to tidy up.** It deletes every entry with no confirmation and no listing of what went.
- **Stashing before a long interruption.** An entry applies to the commit it was made from; the further the branch moves, the more likely the pop is a merge. `git stash branch` sidesteps that, and so does committing in the first place.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own repository.

```task
id: stash-save-everything
title: Clear the tree completely
goal: |
  The button below creates `~/lab/everyday-git/stashing/clear` with three commits and unfinished work on top: a staged edit to `hours.txt`, an unstaged edit to `recipes.txt` and an untracked `specials.txt`.

  An urgent fix needs a completely clean tree. Put all three changes on the shelf in a single entry with the message `oven repair`, so that `git status --short` prints nothing at all.
setup: |
  STASH_DIR=/home/learner/lab/everyday-git/stashing/clear
  STASH_SHAPE=pending
  @include shared/stash-start.sh
hints:
  - 'One option is needed for the untracked file, or it will be left behind.'
  - '`-m` sets the message, and the list line will read `On main: ...` rather than `WIP on main: ...`.'
  - 'Check with `git status --short` and `git stash show --include-untracked --name-only`.'
checks:
  - name: The working tree is completely clean
    run: cd /home/learner/lab/everyday-git/stashing/clear && git status --porcelain; echo clean-tree
    expect: |
      clean-tree
  - name: There is one entry, with the message asked for
    run: cd /home/learner/lab/everyday-git/stashing/clear && git stash list; echo end-of-list
    expect: |
      stash@{0}: On main: oven repair
      end-of-list
  - name: The entry holds all three files
    run: cd /home/learner/lab/everyday-git/stashing/clear && git stash show --include-untracked --name-only; echo end-of-entry
    expect: |
      hours.txt
      recipes.txt
      specials.txt
      end-of-entry
solution: |
  cd /home/learner/lab/everyday-git/stashing/clear
  git status --short
  git stash push -u -m 'oven repair'
  git status --short
  git stash list
  git stash show --include-untracked --name-only
```

```task
id: stash-restore-the-staging
title: Restore an entry exactly as it was
goal: |
  The repository at `~/lab/everyday-git/stashing/restore` has a clean tree and one entry, `On main: evening prices`. When it was pushed, the edit to `hours.txt` was staged and the edit to `recipes.txt` was not.

  Bring the work back with that split intact — `hours.txt` staged, `recipes.txt` not — and leave the stash list empty, without making a commit.
setup: |
  STASH_DIR=/home/learner/lab/everyday-git/stashing/restore
  STASH_SHAPE=stashed
  @include shared/stash-start.sh
hints:
  - 'The default restore flattens everything into unstaged changes.'
  - 'One option asks for the index to be restored as well; both apply and pop accept it.'
  - 'Use the form that removes the entry when it succeeds.'
checks:
  - name: The hours edit is staged again
    run: cd /home/learner/lab/everyday-git/stashing/restore && git diff --cached --name-only && git show :hours.txt
    expect: |
      hours.txt
      nine until three
  - name: The recipes edit is unstaged again
    run: cd /home/learner/lab/everyday-git/stashing/restore && git diff --name-only && sed -n 2p recipes.txt && git show :recipes.txt | sed -n 2p
    expect: |
      recipes.txt
      rye 9
      rye 8
  - name: The list is empty and nothing was committed
    run: cd /home/learner/lab/everyday-git/stashing/restore && git rev-list --count HEAD && git stash list; echo no-entries
    expect: |
      3
      no-entries
solution: |
  cd /home/learner/lab/everyday-git/stashing/restore
  git stash list
  git stash show -p
  git stash pop --index
  git status --short
```

```task
id: stash-branch-out
title: Rescue an entry that no longer applies
goal: |
  The repository at `~/lab/everyday-git/stashing/rescue` has one entry, `On main: rye nine`, pushed when `main` was at `Publish the first price list`. Since then a commit on `main` has changed the same line of `recipes.txt`, so popping the entry conflicts.

  Get the stashed work back without resolving a conflict, onto a new branch named `weekend` whose tip is the commit the entry was made on. The staged and unstaged split must come back with it, `main` must be left as it is, and the stash list must end up empty.
setup: |
  STASH_DIR=/home/learner/lab/everyday-git/stashing/rescue
  STASH_SHAPE=diverged
  @include shared/stash-start.sh
hints:
  - 'Try `git stash show -p` and `git log --oneline` first to see why a pop would conflict.'
  - 'One stash subcommand creates a branch at the entry''s own base commit.'
  - 'It restores the index too, and drops the entry when it is done.'
checks:
  - name: The new branch is checked out at the entry's base commit
    run: cd /home/learner/lab/everyday-git/stashing/rescue && git branch --show-current && git log -1 --format=%s
    expect: |
      weekend
      Publish the first price list
  - name: The work came back with its staging
    run: cd /home/learner/lab/everyday-git/stashing/rescue && git diff --cached --name-only && git diff --name-only && sed -n 2p recipes.txt
    expect: |
      hours.txt
      recipes.txt
      rye 9
  - name: The list is empty and main is untouched
    run: cd /home/learner/lab/everyday-git/stashing/rescue && git stash list; echo no-entries; git log -1 --format=%s main
    expect: |
      no-entries
      Raise the rye order
solution: |
  cd /home/learner/lab/everyday-git/stashing/rescue
  git stash list
  git stash show -p
  git log --oneline
  git stash branch weekend
  git status --short
  git branch
```
