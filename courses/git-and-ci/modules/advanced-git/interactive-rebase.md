---
id: interactive-rebase
title: Interactive rebase
summary: "The one command that lets you rewrite a series of commits before anybody else sees it. git rebase -i hands you a todo list of picks; changing a pick to reword, edit, squash, fixup or drop, or moving the lines around, changes what the rebuilt branch looks like. Then the part that makes it practical: splitting a commit with git reset HEAD^, filing corrections with git commit --fixup, and letting --autosquash put them where they belong."
minutes: 55
objectives:
  - "Read the todo list git rebase -i writes, and drive it without an interactive editor using GIT_SEQUENCE_EDITOR"
  - "Reword a commit message, drop a commit and reorder two commits from the todo list"
  - "Split one commit into two with edit, git reset HEAD^ and git rebase --continue"
  - "Combine commits with squash and fixup, and explain which message survives"
  - "File a correction with git commit --fixup and fold it in with git rebase -i --autosquash"
  - "Get out of a rebase with git rebase --abort, and undo a finished one with ORIG_HEAD"
sources:
  - title: "git-rebase"
    url: https://git-scm.com/docs/git-rebase
  - title: "git-commit"
    url: https://git-scm.com/docs/git-commit
  - title: "Pro Git, Rewriting History"
    url: https://git-scm.com/book/en/v2/Git-Tools-Rewriting-History
resources:
  - title: "git-config, rebase.autoSquash and sequence.editor"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-rebaseautoSquash
    kind: reference
    note: "The settings that turn --autosquash on for good and choose the program that edits the todo list."
---

## A branch that needs tidying

Work does not arrive tidy. You notice a typo in a message after committing, you put two unrelated changes in one commit because you were in a hurry, and you add a one-line correction to something you did three commits ago. None of that matters while the branch is yours alone — and that is exactly the window in which it can be fixed.

Here is a branch in that state.

```console runnable
$ mkdir -p ~/lab/advanced-git/tidy

$ cd ~/lab/advanced-git/tidy

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf '# Counter prices\n\nSourdough: 4.20\n' > prices.md

$ git add prices.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the price list'

$ git switch -c counter
Switched to a new branch 'counter'

$ printf 'Counter opens at seven.\n' > hours.md

$ git add hours.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Note the opening hours'

$ printf 'Rye: 3.08\nSeeded: 4.50\n' >> prices.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Add the loaf prices'

$ printf 'Cheese pasty: 3.60\nSteak pasty: 4.10\n' >> prices.md

$ printf 'Cheese pasty: milk\nSteak pasty: gluten\n' > allergens.md

$ git add -A

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Add the pasties and start the allergen list'

$ printf 'Carrot slice: 2.90\nLemon slice: 2.80\n' >> prices.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Ad the cake prices'

$ git tag messy

$ git log --oneline
e11bb39 Ad the cake prices
8b6796b Add the pasties and start the allergen list
aaed053 Add the loaf prices
62cd823 Note the opening hours
6bbb1f9 Start the price list

$ cat prices.md
# Counter prices

Sourdough: 4.20
Rye: 3.08
Seeded: 4.50
Cheese pasty: 3.60
Steak pasty: 4.10
Carrot slice: 2.90
Lemon slice: 2.80
```

Four commits on `counter`, each with something wrong with it:

- `Note the opening hours` belongs on a different branch; it has nothing to do with prices.
- `Add the loaf prices` types the rye loaf as `3.08`. It is `3.80`.
- `Add the pasties and start the allergen list` does two unrelated jobs in one commit.
- `Ad the cake prices` is missing a `d`.

The tag `messy` marks the branch tip as it is now. Every example below starts by resetting back to it, so each one is a fresh attempt on the same four commits.

## The todo list

`git rebase -i <base>` does not rewrite anything on its own. It works out which commits are on your branch and not on `<base>`, writes them into a file as a list of instructions, and opens that file in your editor. When you save and exit, Git carries the instructions out from top to bottom.

So the first thing to do is look at the file. `GIT_SEQUENCE_EDITOR` names the program that edits the todo list, and `cat` is a perfectly good program: it prints the file and changes nothing, so the rebase runs the list exactly as written.

```console runnable
$ GIT_SEQUENCE_EDITOR=cat git rebase -i main
pick 62cd823 # Note the opening hours
pick aaed053 # Add the loaf prices
pick 8b6796b # Add the pasties and start the allergen list
pick e11bb39 # Ad the cake prices

# Rebase 6bbb1f9..e11bb39 onto 6bbb1f9 (4 commands)
#
# Commands:
# p, pick <commit> = use commit
# r, reword <commit> = use commit, but edit the commit message
# e, edit <commit> = use commit, but stop for amending
# s, squash <commit> = use commit, but meld into previous commit
# f, fixup [-C | -c] <commit> = like "squash" but keep only the previous
#                    commit's log message, unless -C is used, in which case
#                    keep only this commit's message; -c is same as -C but
#                    opens the editor
# x, exec <command> = run command (the rest of the line) using shell
# b, break = stop here (continue rebase later with 'git rebase --continue')
# d, drop <commit> = remove commit
# l, label <label> = label current HEAD with a name
# t, reset <label> = reset HEAD to a label
# m, merge [-C <commit> | -c <commit>] <label> [# <oneline>]
#         create a merge commit using the original merge commit's
#         message (or the oneline, if no original merge commit was
#         specified); use -c <commit> to reword the commit message
# u, update-ref <ref> = track a placeholder for the <ref> to be updated
#                       to this position in the new commits. The <ref> is
#                       updated at the end of the rebase
#
# These lines can be re-ordered; they are executed from top to bottom.
#
# If you remove a line here THAT COMMIT WILL BE LOST.
#
# However, if you remove everything, the rebase will be aborted.
#
Successfully rebased and updated refs/heads/counter.

$ git log --oneline
e11bb39 Ad the cake prices
8b6796b Add the pasties and start the allergen list
aaed053 Add the loaf prices
62cd823 Note the opening hours
6bbb1f9 Start the price list

$ git status --short
```

The top of the file is the list itself, oldest commit first — the reverse of `git log`, because it is read as a sequence of things to do rather than a history to scroll back through. Each line is a command, a hash, and then `#` and the subject. Git works from the hash; the text after it is there for you to read.

Under the list is the help, which is the authoritative list of what you may put in the first column:

- `pick` — use the commit as it is. This is what every line starts as.
- `reword` — use the commit, but stop to edit its message.
- `edit` — use the commit, then stop with it checked out so you can change it.
- `squash` — fold this commit into the one above it, and edit the two messages into one.
- `fixup` — fold this commit into the one above it, and throw this one's message away.
- `exec` — run a shell command at this point in the replay.
- `break` — stop here, and wait for `git rebase --continue`.
- `drop` — do not use the commit at all. Deleting the line does the same thing.
- `label`, `reset`, `merge`, `update-ref` — the machinery for rebuilding branching history, which [[rewriting-history]] uses.

Two sentences at the bottom are worth reading twice: the lines can be reordered and are executed from top to bottom, and if you remove a line that commit will be lost. Removing *every* line, on the other hand, aborts the rebase — which is how you back out from inside the editor.

Nothing changed here. Every line said `pick`, so the replay produced exactly the commits that were already there, and Git noticed and fast-forwarded instead of building new ones: the hashes after the rebase are the ones from before it. That is worth knowing, because it means an interactive rebase that you escape from without an edit costs you nothing.

In this course the examples always set `GIT_SEQUENCE_EDITOR` to a one-line program, so you can see exactly what edit was made to the todo list. On your own machine you would run `git rebase -i main`, your editor would open with that file, and you would change the words by hand. Both routes are the same rebase.

## Rewording a message

`Ad the cake prices` needs its `d`. The todo line for it has to say `reword` instead of `pick`, which is one `sed` substitution: find the line containing `cake`, and replace `pick` at the start of it.

Then Git stops on that commit and opens the *message* in your editor — a different editor from the one that edited the todo list, named by `GIT_EDITOR`. Here that is a `sed` program too: replace line 1 with the corrected subject.

```console runnable
$ git reset --hard messy
HEAD is now at e11bb39 Ad the cake prices

$ GIT_SEQUENCE_EDITOR='sed -i /cake/s/^pick/reword/' GIT_EDITOR="sed -i '1s/.*/Add the cake prices/'" git rebase -i main
[detached HEAD 4f618d1] Add the cake prices
 Date: Thu Sep 24 07:00:00 2026 +0000
 1 file changed, 2 insertions(+)
Successfully rebased and updated refs/heads/counter.

$ git log --oneline
4f618d1 Add the cake prices
8b6796b Add the pasties and start the allergen list
aaed053 Add the loaf prices
62cd823 Note the opening hours
6bbb1f9 Start the price list

$ git show -s --format='%h %an %ad' --date=short HEAD
4f618d1 Hillside Bakery 2026-09-24
```

`[detached HEAD 4f618d1]` is Git building the new commit. A rebase replays commits onto the base with HEAD detached, and only moves the branch to the result at the end, which is why the branch name does not appear until `Successfully rebased and updated refs/heads/counter.`

The author date is still 24 September: rewriting a commit keeps who wrote it and when. What changes is the committer date, set to the moment of the rebase, and that is why the hash is new. Every commit after a rewritten one is rebuilt on top of it and gets a new hash too — here there were none, because the cake commit was the last.

## Splitting one commit into two

`Add the pasties and start the allergen list` is two jobs. Splitting it is the one operation that needs more than a word in the todo list: mark the commit `edit`, and Git stops with it applied and checked out, waiting.

```console runnable
$ git reset --hard messy
HEAD is now at e11bb39 Ad the cake prices

$ GIT_SEQUENCE_EDITOR='sed -i /pasties/s/^pick/edit/' git rebase -i main
Stopped at 8b6796b...  # Add the pasties and start the allergen list
You can amend the commit now, with

  git commit --amend 

Once you are satisfied with your changes, run

  git rebase --continue

$ git status
interactive rebase in progress; onto 6bbb1f9
Last commands done (3 commands done):
   pick aaed053 # Add the loaf prices
   edit 8b6796b # Add the pasties and start the allergen list
  (see more in file .git/rebase-merge/done)
Next command to do (1 remaining command):
   pick e11bb39 # Ad the cake prices
  (use "git rebase --edit-todo" to view and edit)
You are currently editing a commit while rebasing branch 'counter' on '6bbb1f9'.
  (use "git commit --amend" to amend the current commit)
  (use "git rebase --continue" once you are satisfied with your changes)

nothing to commit, working tree clean

$ git log --oneline -1
8b6796b Add the pasties and start the allergen list

$ git reset HEAD^
Unstaged changes after reset:
M	prices.md

$ git status --short
 M prices.md
?? allergens.md

$ git add prices.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Add the pasty prices'

$ git add allergens.md

$ GIT_AUTHOR_DATE='2026-09-23T07:10:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:10:00+00:00' git commit -q -m 'Start the allergen list'

$ git status --short

$ git rebase --continue
Successfully rebased and updated refs/heads/counter.

$ git log --oneline
5ccfd82 Ad the cake prices
019dea4 Start the allergen list
a1a83e5 Add the pasty prices
aaed053 Add the loaf prices
62cd823 Note the opening hours
6bbb1f9 Start the price list

$ git show --stat --format='%s' HEAD~1
Start the allergen list

 allergens.md | 2 ++
 1 file changed, 2 insertions(+)
```

Read the `git status` output while it is stopped, because it is the clearest description Git gives of where a rebase has got to: the commands already done, the commands still to do, and the file the todo list now lives in. `git rebase --edit-todo` opens that file again, so the rest of the plan can still be changed from here.

`git reset HEAD^` is the move that does the splitting. It takes the branch back one commit while leaving the working tree alone, so the commit's changes are still on disk but no longer committed and no longer staged. `prices.md` shows as modified and `allergens.md` shows as untracked, because that commit is what created it.

From there it is two ordinary commits, staging one file each. The two jobs happened to be in two files, which makes this easy; when one file holds both changes, `git add -p` stages a change at a time and the rest of the split is identical.

`git rebase --continue` then carries on with the rest of the list — the cake commit — and the branch ends with five commits instead of four, each doing one thing.

## Reordering and dropping

The lines can be moved. Moving `Note the opening hours` down one, so the loaf prices come first, is two `sed` instructions: hold the `hours` line and delete it, then append what is held after the `loaf` line.

Deleting a line is simpler still, and it is the whole of `drop`.

```console runnable
$ git reset --hard messy
HEAD is now at e11bb39 Ad the cake prices

$ GIT_SEQUENCE_EDITOR="sed -i -e '/hours/{h;d}' -e '/loaf/{G}'" git rebase -i main
Successfully rebased and updated refs/heads/counter.

$ git log --oneline
7798dac Ad the cake prices
f52bf2a Add the pasties and start the allergen list
0262388 Note the opening hours
7cc9795 Add the loaf prices
6bbb1f9 Start the price list

$ git reset --hard messy
HEAD is now at e11bb39 Ad the cake prices

$ GIT_SEQUENCE_EDITOR='sed -i /hours/d' git rebase -i main
Successfully rebased and updated refs/heads/counter.

$ git log --oneline
4ea5d2e Ad the cake prices
f0553a5 Add the pasties and start the allergen list
7cc9795 Add the loaf prices
6bbb1f9 Start the price list

$ ls
allergens.md
prices.md
```

Both worked without a conflict, because `hours.md` is a file no other commit on this branch touches. That is the thing to check before reordering: two commits can be swapped freely when they do not touch the same lines, and swapping two that do means resolving the conflict in the middle of the rebase.

Look at what the hashes did. In the reordered branch every commit changed, including `Add the loaf prices`, which is now first. Its content is the same but its parent is not, and a commit's hash covers its parent. In the dropped branch, `0ccdd95 Add the loaf prices` is the same hash as in the reordered one, for exactly the same reason: in both of them it sits directly on `6bbb1f9`.

After the drop, `hours.md` is gone from the working tree. Nothing on the branch creates it any more, so nothing restores it. The commit itself is not destroyed — it is still in the reflog, and `messy` still points at the series that contained it — but the branch no longer has it.

## Squashing and fixing up

`squash` and `fixup` both fold a commit into the line above it. The difference is the message.

```console runnable
$ git reset --hard messy
HEAD is now at e11bb39 Ad the cake prices

$ GIT_SEQUENCE_EDITOR='sed -i /cake/s/^pick/squash/' GIT_EDITOR=true git rebase -i main
[detached HEAD 5eb49ce] Add the pasties and start the allergen list
 Date: Wed Sep 23 07:00:00 2026 +0000
 2 files changed, 6 insertions(+)
 create mode 100644 allergens.md
Successfully rebased and updated refs/heads/counter.

$ git log --oneline
5eb49ce Add the pasties and start the allergen list
aaed053 Add the loaf prices
62cd823 Note the opening hours
6bbb1f9 Start the price list

$ git log -1 --format=%B
Add the pasties and start the allergen list

Ad the cake prices


$ git reset --hard messy
HEAD is now at e11bb39 Ad the cake prices

$ GIT_SEQUENCE_EDITOR='sed -i /cake/s/^pick/fixup/' git rebase -i main
Successfully rebased and updated refs/heads/counter.

$ git log --oneline
99f67f1 Add the pasties and start the allergen list
aaed053 Add the loaf prices
62cd823 Note the opening hours
6bbb1f9 Start the price list

$ git log -1 --format=%B
Add the pasties and start the allergen list
```

With `squash`, Git opens an editor holding both messages, one after the other, for you to edit into one. `GIT_EDITOR=true` is a program that exits straight away without changing the file, so the proposed message is kept exactly as offered: both subjects, with a blank line between them. That is almost never what you want to keep; the point of `squash` is that you write the combined message there.

With `fixup`, there is no editor and no choice. The commit above keeps its message and the folded commit's message is thrown away. The resulting tree is identical — `8fe18f8` and `77983fd` have the same content — and only the message differs.

The rule of thumb: `squash` when the second commit is real work that deserves a mention, `fixup` when it is a correction to the first.

## Fixups that file themselves

Having to remember *which* commit a correction belongs to, and then move its line by hand, is the tedious part. Git automates it.

`git commit --fixup <commit>` makes an ordinary commit whose subject is `fixup!` followed by the subject of the commit it belongs to. That prefix is a label: it does nothing on its own, but `git rebase -i --autosquash` reads it, moves the commit to sit directly under its target, and sets its command to `fixup`.

```console runnable
$ git reset --hard messy
HEAD is now at e11bb39 Ad the cake prices

$ sed -i 's/Rye: 3.08/Rye: 3.80/' prices.md

$ git diff --stat
 prices.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git commit -q -a --fixup HEAD~2

$ git log --oneline -3
a4eb937 fixup! Add the loaf prices
e11bb39 Ad the cake prices
8b6796b Add the pasties and start the allergen list

$ GIT_SEQUENCE_EDITOR="grep -v '^#'" git rebase -i --autosquash main
pick 62cd823 # Note the opening hours
pick aaed053 # Add the loaf prices
fixup a4eb937 # fixup! Add the loaf prices
pick 8b6796b # Add the pasties and start the allergen list
pick e11bb39 # Ad the cake prices

Successfully rebased and updated refs/heads/counter.

$ git log --oneline
0d4c15b Ad the cake prices
a36d0d7 Add the pasties and start the allergen list
5c7ad5e Add the loaf prices
62cd823 Note the opening hours
6bbb1f9 Start the price list

$ grep Rye prices.md
Rye: 3.80

$ git show --stat --format='%s' HEAD~2
Add the loaf prices

 prices.md | 2 ++
 1 file changed, 2 insertions(+)
```

The todo list printed here is the interesting part. The lines came out of `--autosquash` already reordered: `fixup 46a5324` is under `pick aaed053`, even though the fixup commit was made last and sits at the tip. Printing it with `grep -v` instead of `cat` leaves out the help text, which is the same every time.

After the rebase there are four commits again, the `fixup!` commit is gone, and `Add the loaf prices` is a two-line change that has the price right the first time. Nobody reading this branch later will know the price was ever wrong.

`git commit --squash <commit>` is the same idea with a `squash!` prefix, for a correction whose message you do want to keep.

```console runnable
$ git reset --hard messy
HEAD is now at e11bb39 Ad the cake prices

$ sed -i 's/Rye: 3.08/Rye: 3.80/' prices.md

$ git commit -q -a --fixup HEAD~2

$ git config set --local rebase.autoSquash true

$ GIT_SEQUENCE_EDITOR="grep -v '^#'" git rebase -i main
pick 62cd823 # Note the opening hours
pick aaed053 # Add the loaf prices
fixup a4eb937 # fixup! Add the loaf prices
pick 8b6796b # Add the pasties and start the allergen list
pick e11bb39 # Ad the cake prices

Successfully rebased and updated refs/heads/counter.

$ git log --oneline
0d4c15b Ad the cake prices
a36d0d7 Add the pasties and start the allergen list
5c7ad5e Add the loaf prices
62cd823 Note the opening hours
6bbb1f9 Start the price list

$ git config unset rebase.autoSquash
```

`rebase.autoSquash` makes it the default, so `git rebase -i` alone does the reordering. The same todo list comes out, with no flag. `--no-autosquash` turns it off again for one run.

A detail worth having: `--autosquash` matches on the subject text, not on the hash it printed. Two commits with the same subject are ambiguous and Git will say so.

## Getting out of a rebase

There are two different accidents, and two different ways out.

The first is a rebase that is still running — stopped at an `edit`, or at a conflict. `git rebase --abort` undoes everything the rebase has done and puts the branch back exactly where it started.

The second is a rebase that finished and produced something wrong. Nothing is lost: `ORIG_HEAD` is written with the branch tip from before the rebase, and `git reset --hard ORIG_HEAD` puts it back.

```console runnable
$ git reset --hard messy
HEAD is now at e11bb39 Ad the cake prices

$ GIT_SEQUENCE_EDITOR='sed -i /pasties/s/^pick/edit/' git rebase -i main
Stopped at 8b6796b...  # Add the pasties and start the allergen list
You can amend the commit now, with

  git commit --amend 

Once you are satisfied with your changes, run

  git rebase --continue

$ git log --oneline -1
8b6796b Add the pasties and start the allergen list

$ git rebase --abort

$ git log --oneline -1
e11bb39 Ad the cake prices

$ git status --short

$ GIT_SEQUENCE_EDITOR='sed -i /cake/s/^pick/fixup/' git rebase -i main
Successfully rebased and updated refs/heads/counter.

$ git log --oneline -1
99f67f1 Add the pasties and start the allergen list

$ git rev-parse --short ORIG_HEAD
e11bb39

$ git reflog -5
99f67f1 HEAD@{0}: rebase (finish): returning to refs/heads/counter
99f67f1 HEAD@{1}: rebase (fixup): Add the pasties and start the allergen list
8b6796b HEAD@{2}: rebase (start): checkout main
e11bb39 HEAD@{3}: rebase (abort): returning to refs/heads/counter
8b6796b HEAD@{4}: rebase: fast-forward

$ git reset --hard ORIG_HEAD
HEAD is now at e11bb39 Ad the cake prices

$ git log --oneline
e11bb39 Ad the cake prices
8b6796b Add the pasties and start the allergen list
aaed053 Add the loaf prices
62cd823 Note the opening hours
6bbb1f9 Start the price list
```

The reflog is the more general answer, and the one to reach for when `ORIG_HEAD` has already been overwritten by something else. Read it from the bottom: `rebase (start): checkout main` is the rebase beginning, `rebase (fixup)` is it building the new commit, `rebase (finish)` is it moving the branch. Every one of those lines is a hash you can reset to, and [[undo-and-recovery]] is built on that.

This is the safety net that makes interactive rebase worth using. The old commits are not deleted when a rebase replaces them; they are unreferenced, and they stay in the repository until `git gc` eventually removes unreachable objects, which does not happen for weeks by default.

## One pass that does all of it

Nothing above has to be a separate rebase. The todo list is a plan, and a plan can say several things.

```console runnable
$ git reset --hard messy
HEAD is now at e11bb39 Ad the cake prices

$ sed -i 's/Rye: 3.08/Rye: 3.80/' prices.md

$ git commit -q -a --fixup HEAD~2

$ GIT_SEQUENCE_EDITOR="sed -i -e '/hours/d' -e '/cake/s/^pick/reword/'" GIT_EDITOR="sed -i '1s/.*/Add the cake prices/'" git rebase -i --autosquash main
[detached HEAD f526b43] Add the cake prices
 Date: Thu Sep 24 07:00:00 2026 +0000
 1 file changed, 2 insertions(+)
Successfully rebased and updated refs/heads/counter.

$ git log --oneline
f526b43 Add the cake prices
c62aa87 Add the pasties and start the allergen list
ddd6b28 Add the loaf prices
6bbb1f9 Start the price list

$ cat prices.md
# Counter prices

Sourdough: 4.20
Rye: 3.80
Seeded: 4.50
Cheese pasty: 3.60
Steak pasty: 4.10
Carrot slice: 2.90
Lemon slice: 2.80

$ ls
allergens.md
prices.md

$ git status --short

$ git log --format='%h %ad %s' --date=short main..counter
f526b43 2026-09-24 Add the cake prices
c62aa87 2026-09-23 Add the pasties and start the allergen list
ddd6b28 2026-09-22 Add the loaf prices
```

One command: drop the hours commit, reword the cake commit, and fold in the price correction that `--autosquash` found. Three commits, each doing one thing, each with a message that says what it does, and the rye price right from the moment it is first written.

The working tree is the same as it would have been had everything been done properly the first time — the prices are all there, `allergens.md` is there, `hours.md` is not, and nothing is uncommitted.

## What to remember

`git rebase -i <base>` writes a todo list of the commits you have that `<base>` does not, and does what the list says. Changing a word changes a commit; moving a line moves a commit; deleting a line removes one.

`edit` plus `git reset HEAD^` is how one commit becomes two. `squash` and `fixup` are how two become one, and the difference is only the message. `git commit --fixup` plus `--autosquash` is how you stop having to think about it.

`git rebase --abort` gets you out of a rebase in progress; `git reset --hard ORIG_HEAD` gets you out of one that finished.

And the condition on all of it: every commit that comes out is a new commit, with a new hash. That is fine for work nobody else has, and it is a problem for work they do — anyone who has the old commits has to be told. Rewriting shared branches has its own rules, and [[rewriting-history]] and [[remotes-and-collaboration]] are where they are.

```quiz
id: rebase-todo-order
question: "In the todo list git rebase -i writes, which commit is on the first line?"
options:
  - text: "The oldest commit of the range, because the list is executed from top to bottom"
    correct: true
  - "The newest commit, the same order as git log"
  - "The base commit the branch is being rebased onto"
  - "Whichever commit Git thinks you are most likely to change"
explain: "The list is a sequence of instructions to replay, so it runs oldest first. That is the opposite of git log, which starts at the tip."
```

```quiz
id: rebase-squash-vs-fixup
question: "What is the difference between squash and fixup in a rebase todo list?"
options:
  - text: "Both fold the commit into the one above; squash offers you both messages to edit, fixup discards the folded commit's message"
    correct: true
  - "squash keeps both commits and fixup replaces them, so the commit counts differ"
  - "fixup only works on the commit directly above, squash can target any earlier commit"
  - "squash keeps the folded commit's message and fixup keeps the earlier one's diff only"
explain: "The resulting tree is identical either way. squash opens an editor with the two messages one after the other; fixup opens nothing and keeps the earlier message."
```

```quiz
id: rebase-split
question: "You marked a commit edit and the rebase has stopped on it. What does git reset HEAD^ do next?"
options:
  - text: "Moves the branch back past that commit, leaving its changes in the working tree uncommitted, so they can be committed in pieces"
    correct: true
  - "Discards the commit and its changes, so the rebase skips it"
  - "Stages the commit's changes so git commit --amend can rewrite it"
  - "Aborts the rebase and returns to the original branch tip"
explain: "A mixed reset is the default: HEAD moves, the index is reset to match, and the working tree is left alone. The changes are back on disk, uncommitted, ready to be staged a file or a hunk at a time."
```

```quiz
id: rebase-autosquash-prefix
question: "What makes git rebase -i --autosquash move a commit under an earlier one?"
options:
  - text: "A subject line beginning fixup! or squash! followed by the earlier commit's subject"
    correct: true
  - "A trailer in the commit message naming the target hash"
  - "The fact that the two commits touch the same file"
  - "An entry Git writes into .git/rebase-merge when --fixup is used"
explain: "git commit --fixup writes that subject for you; --autosquash matches it against the subjects in the range. Nothing else about the commit is special, so a fixup! subject typed by hand works just as well."
```

```task
id: rebase-fix-the-message
title: Fix a message and remove a commit
goal: |
  In `~/lab/advanced-git/tidy-messages/`, the branch `counter` has four commits on top of `main`.

  Two of them are wrong. `Ad the cake prices` is missing a letter: the subject should read `Add the cake prices`. And `Note the opening hours` does not belong on this branch at all — it should not be in the series.

  Rebuild the branch so it has three commits, in the same order as now, with the corrected subject and no trace of the hours commit in the working tree. Do not move `main`, and do not change what any commit does to the files.
setup: |
  REBASE_DIR=/home/learner/lab/advanced-git/tidy-messages
  @include shared/rebase-start.sh
hints:
  - 'git rebase -i main writes the todo list; GIT_SEQUENCE_EDITOR names the program that edits it.'
  - 'Deleting a line removes that commit; changing pick to reword stops the rebase to edit the message.'
  - 'reword opens the message in GIT_EDITOR, so that one needs a program too: sed -i with a substitution on line 1.'
checks:
  - name: Three commits, the typo fixed and the hours commit gone
    run: cd /home/learner/lab/advanced-git/tidy-messages && git log --format=%s main..counter
    expect: |
      Add the cake prices
      Add the pasties and start the allergen list
      Add the loaf prices
  - name: The working tree lost hours.md and nothing else
    run: cd /home/learner/lab/advanced-git/tidy-messages && git rev-list --count main..counter && ls -1 && git status --short
    expect: |
      3
      allergens.md
      prices.md
  - name: main did not move and the prices are untouched
    run: cd /home/learner/lab/advanced-git/tidy-messages && git rev-list --count main..counter && git log --format=%s -1 main && cat prices.md
    expect: |
      3
      Start the price list
      # Counter prices

      Sourdough: 4.20
      Rye: 3.08
      Seeded: 4.50
      Cheese pasty: 3.60
      Steak pasty: 4.10
      Carrot slice: 2.90
      Lemon slice: 2.80
solution: |
  cd /home/learner/lab/advanced-git/tidy-messages
  GIT_SEQUENCE_EDITOR='sed -i -e /hours/d -e /cake/s/^pick/reword/' GIT_EDITOR="sed -i '1s/.*/Add the cake prices/'" git rebase -i main
  git log --oneline
  ls
```

```task
id: rebase-split-a-commit
title: Split a commit in two
goal: |
  In `~/lab/advanced-git/tidy-split/`, the commit `Add the pasties and start the allergen list` does two unrelated jobs: it adds the pasty prices to `prices.md` and it creates `allergens.md`.

  Split it into two commits in its place, leaving the rest of the branch alone. The older of the two must be `Add the pasty prices` and touch only `prices.md`; the newer must be `Start the allergen list` and touch only `allergens.md`.

  When you are done the branch must have five commits and the working tree must be clean.
setup: |
  REBASE_DIR=/home/learner/lab/advanced-git/tidy-split
  @include shared/rebase-start.sh
hints:
  - 'Marking a line edit in the todo list stops the rebase with that commit checked out.'
  - 'git reset HEAD^ puts the commit back into the working tree, uncommitted, so it can be staged a file at a time.'
  - 'git rebase --continue finishes the rest of the list once the two commits are made.'
checks:
  - name: Five commits, the split one in the middle
    run: cd /home/learner/lab/advanced-git/tidy-split && git log --format=%s main..counter
    expect: |
      Ad the cake prices
      Start the allergen list
      Add the pasty prices
      Add the loaf prices
      Note the opening hours
  - name: Each of the two touches one file
    run: cd /home/learner/lab/advanced-git/tidy-split && git show --format= --name-only HEAD~1 && git show --format= --name-only HEAD~2
    expect: |
      allergens.md
      prices.md
  - name: Nothing was lost and nothing is uncommitted
    run: cd /home/learner/lab/advanced-git/tidy-split && git rev-list --count main..counter && cat allergens.md && cat prices.md && git status --short
    expect: |
      5
      Cheese pasty: milk
      Steak pasty: gluten
      # Counter prices

      Sourdough: 4.20
      Rye: 3.08
      Seeded: 4.50
      Cheese pasty: 3.60
      Steak pasty: 4.10
      Carrot slice: 2.90
      Lemon slice: 2.80
solution: |
  cd /home/learner/lab/advanced-git/tidy-split
  GIT_SEQUENCE_EDITOR='sed -i /pasties/s/^pick/edit/' git rebase -i main
  git reset HEAD^
  git status --short
  git add prices.md
  git commit -q -m 'Add the pasty prices'
  git add allergens.md
  git commit -q -m 'Start the allergen list'
  git rebase --continue
  git log --oneline
```

```task
id: rebase-reorder
title: Move a commit to the end
goal: |
  In `~/lab/advanced-git/tidy-order/`, `Note the opening hours` is the oldest commit on `counter`, sitting in front of three commits about prices. It is unrelated to them, and it is going to be split off onto its own branch later, which is easier if it is the newest commit rather than the oldest.

  Reorder the branch so that `Note the opening hours` is the tip of `counter` and the three price commits keep their current order below it. Keep all four commits, and leave `main` where it is.
setup: |
  REBASE_DIR=/home/learner/lab/advanced-git/tidy-order
  @include shared/rebase-start.sh
hints:
  - 'The lines in the todo list are executed from top to bottom, so the tip is the last line.'
  - "sed can move a line: '/hours/{h;d}' holds it and deletes it, '/cake/{G}' appends what is held after the cake line."
  - 'No two of these commits touch the same file, so the reorder cannot conflict.'
checks:
  - name: The hours commit is now the tip
    run: cd /home/learner/lab/advanced-git/tidy-order && git log --format=%s main..counter
    expect: |
      Note the opening hours
      Ad the cake prices
      Add the pasties and start the allergen list
      Add the loaf prices
  - name: Still four commits and a clean tree
    run: cd /home/learner/lab/advanced-git/tidy-order && git log --format=%s -1 counter && git rev-list --count main..counter && ls -1 && git status --short
    expect: |
      Note the opening hours
      4
      allergens.md
      hours.md
      prices.md
  - name: The tip is the commit that adds hours.md, and main did not move
    run: cd /home/learner/lab/advanced-git/tidy-order && git show --format= --name-only HEAD && git log --format=%s -1 main
    expect: |
      hours.md
      Start the price list
solution: |
  cd /home/learner/lab/advanced-git/tidy-order
  GIT_SEQUENCE_EDITOR="sed -i -e '/hours/{h;d}' -e '/cake/{G}'" git rebase -i main
  git log --oneline
```

```task
id: rebase-autosquash
title: File a correction and fold it in
goal: |
  In `~/lab/advanced-git/tidy-price/`, the commit `Add the loaf prices` types the rye loaf as `3.08`. It should be `3.80`.

  Correct it so that the branch ends up looking as though the price was never wrong: four commits, the same four subjects as now, and the change to `prices.md` made by `Add the loaf prices` already carrying `Rye: 3.80`.

  Do it the way the lesson does — make the correction as its own commit that names the commit it belongs to, then fold it in with one rebase. Do not edit the earlier commit by hand.
setup: |
  REBASE_DIR=/home/learner/lab/advanced-git/tidy-price
  @include shared/rebase-start.sh
hints:
  - 'git commit --fixup <commit> writes a commit whose subject is fixup! plus that commit''s subject.'
  - 'The commit to name is two back from the tip of counter.'
  - 'git rebase -i --autosquash main reorders the todo list for you; GIT_SEQUENCE_EDITOR=true accepts it unchanged.'
checks:
  - name: The loaf commit introduces the corrected price
    run: cd /home/learner/lab/advanced-git/tidy-price && git show --format= HEAD~2 -- prices.md | grep '^+Rye'
    expect: |
      +Rye: 3.80
  - name: No fixup commit is left, and the branch is still four commits
    run: "cd /home/learner/lab/advanced-git/tidy-price && git show --format= HEAD~2 -- prices.md | grep '^+Rye: 3.80' && git rev-list --count main..counter && git log --format=%s main..counter"
    expect: |
      +Rye: 3.80
      4
      Ad the cake prices
      Add the pasties and start the allergen list
      Add the loaf prices
      Note the opening hours
  - name: The working tree has the right price and nothing uncommitted
    run: cd /home/learner/lab/advanced-git/tidy-price && grep Rye prices.md && git status --short
    expect: |
      Rye: 3.80
solution: |
  cd /home/learner/lab/advanced-git/tidy-price
  sed -i 's/Rye: 3.08/Rye: 3.80/' prices.md
  git commit -q -a --fixup HEAD~2
  git log --oneline -1
  GIT_SEQUENCE_EDITOR=true git rebase -i --autosquash main
  git log --oneline
  grep Rye prices.md
```
