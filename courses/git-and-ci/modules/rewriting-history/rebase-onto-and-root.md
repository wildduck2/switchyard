---
id: rebase-onto-and-root
title: Moving commit ranges
summary: "git rebase takes one argument for two different questions — which commits to replay, and where to put them — and most rebase accidents come from that. --onto separates them, so you can name the new base and the cut point independently: move a topic off a branch that was never merged, drop a commit out of the middle of a series, restack one topic on another. --root goes the other way and brings the very first commit of a repository into reach, so the message, the author or the contents of the initial commit can be fixed like any other."
minutes: 55
objectives:
  - "Read git rebase <upstream> <branch> as a range plus a destination, and name the range Git will replay"
  - "Explain why a plain rebase drags in commits from a branch below yours, and why one of them was skipped"
  - "Transplant a topic with git rebase --onto <newbase> <upstream> <branch>, and on the current branch with two arguments"
  - "Drop a commit out of the middle of a series by excluding it from the range"
  - "Confirm a move left the patches alone with git range-diff, and undo one with ORIG_HEAD"
  - "Bring the initial commit into a rebase with git rebase -i --root and amend it"
  - "Say what rewriting a root commit costs: every commit after it is rebuilt"
sources:
  - title: "git-rebase"
    url: https://git-scm.com/docs/git-rebase
  - title: "git-rebase, --onto"
    url: https://git-scm.com/docs/git-rebase#Documentation/git-rebase.txt---ontoltnewbasegt
resources:
  - title: "git-reflog"
    url: https://git-scm.com/docs/git-reflog
    kind: reference
    note: "Where the commits a rebase replaced can still be found afterwards."
---

## A branch on the wrong base

`git rebase <upstream>` is usually explained as "move my commits on top of `<upstream>`", and that works until the branch below yours turns out not to be where you want to start from.

The classic shape: an urgent fix went onto a branch of its own, you started your feature on top of that branch because you needed the fix, and then the fix was taken into `main` on its own terms. Now your feature sits on a branch nobody is going to merge, and rebasing it the obvious way brings along commits you never wanted to send.

Build exactly that.

```console runnable
$ mkdir -p ~/lab/rewriting-history/onto

$ cd ~/lab/rewriting-history/onto

$ git init -q -b main

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the oven list'

$ git switch -c hotfix
Switched to a new branch 'hotfix'

$ printf 'Deck oven: 45 minutes\nRack oven: 25 minutes\n' > oven.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Fix the deck oven timing'

$ printf 'The deck oven runs long.\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -a -m 'Note the fix in the yard book'

$ git switch -c feature
Switched to a new branch 'feature'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -m 'Add the rota'

$ printf 'Front: Open at five\n' > signs.md

$ git add signs.md

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q -m 'Add the signs'

$ git switch main
Switched to branch 'main'

$ GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' git cherry-pick hotfix~1
[main 82b7afc] Fix the deck oven timing
 Date: Tue Sep 22 07:00:00 2026 +0000
 1 file changed, 1 insertion(+), 1 deletion(-)

$ printf 'The counter opens at seven.\n' > hours.md

$ git add hours.md

$ GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' git commit -q -m 'Post the opening hours'

$ git switch -c drafts
Switched to a new branch 'drafts'

$ printf 'Sourdough: 1000g flour, 700g water, 20g salt.\n' > recipes.md

$ git add recipes.md

$ GIT_AUTHOR_DATE='2026-09-28T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-28T07:00:00+00:00' git commit -q -m 'Draft the sourdough recipe'

$ printf 'Ask about the flour delivery.\n' > notes.md

$ git add notes.md

$ GIT_AUTHOR_DATE='2026-09-29T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-29T07:00:00+00:00' git commit -q -m 'Scribble a note to self'

$ printf 'Rye: 800g rye flour, 200g wheat, 750g water.\n' >> recipes.md

$ GIT_AUTHOR_DATE='2026-09-30T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-30T07:00:00+00:00' git commit -q -a -m 'Draft the rye recipe'

$ git switch main
Switched to branch 'main'

$ git log --oneline --graph --all
* 60d1c27 Draft the rye recipe
* cdb2dcf Scribble a note to self
* 079c5e9 Draft the sourdough recipe
* c92e83a Post the opening hours
* 82b7afc Fix the deck oven timing
| * ecfab9c Add the signs
| * 7956c79 Add the rota
| * 11a16b1 Note the fix in the yard book
| * 8e2cd68 Fix the deck oven timing
|/  
* 9a50de4 Add the oven list
* f49d96f Start the yard book
```

Four branches. `main` has the oven fix — applied to `main` as its own commit, with its own hash — and the opening hours after it. `hotfix` still has the original fix and a note about it. `feature` hangs off `hotfix` and adds the rota and the signs. `drafts` hangs off `main` and has a scribble in the middle of it that should never be committed anywhere.

## What is actually on the branch

```console runnable
$ git log --oneline main..feature
ecfab9c Add the signs
7956c79 Add the rota
11a16b1 Note the fix in the yard book
8e2cd68 Fix the deck oven timing

$ git merge-base main feature
9a50de4fcda90a5d833460d4cf69860f77f1d14d

$ git log --oneline -1 $(git merge-base main feature)
9a50de4 Add the oven list
```

`main..feature` means "commits reachable from `feature` that are not reachable from `main`", and there are four of them: the two you wrote, plus the two on `hotfix` underneath. Git cuts at the merge base — the newest commit both branches share, `9a50de4` — because that is where the two histories part.

That range is what a plain `git rebase main feature` will try to replay, and it is the problem.

## What a plain rebase does

```console runnable
$ git rebase main feature
warning: skipped previously applied commit 8e2cd68
hint: use --reapply-cherry-picks to include skipped commits
hint: Disable this message with "git config set advice.skippedCherryPicks false"
Successfully rebased and updated refs/heads/feature.

$ git log --oneline main..feature
c736c87 Add the signs
37e5a0e Add the rota
f63e016 Note the fix in the yard book

$ git log --oneline -1
c736c87 Add the signs

$ git reset --hard ORIG_HEAD
HEAD is now at ecfab9c Add the signs

$ git log --oneline main..feature
ecfab9c Add the signs
7956c79 Add the rota
11a16b1 Note the fix in the yard book
8e2cd68 Fix the deck oven timing
```

Three commits came out. One was dropped: `8e2cd68`, the oven fix, because `main` already has a commit with the same patch — Git compares patch identities when it replays and skips what has already landed, saying so. The hint tells you how to get it back if the skip was wrong.

But `Note the fix in the yard book` came through, and it should not have. Nobody asked for it on `main`; it belonged to the hotfix branch. The rebase was not wrong — it replayed the range it was given. The range was wrong.

`git reset --hard ORIG_HEAD` puts the branch back. Every rebase sets `ORIG_HEAD` to where the branch was before it started, which makes undoing one a single command as long as you do it before the next rebase overwrites it.

## Naming the new base yourself

```console runnable
$ git rebase --onto main hotfix feature
Successfully rebased and updated refs/heads/feature.

$ git log --oneline main..feature
6592ea6 Add the signs
e4a9050 Add the rota

$ git log --oneline --graph --all
* 6592ea6 Add the signs
* e4a9050 Add the rota
| * 60d1c27 Draft the rye recipe
| * cdb2dcf Scribble a note to self
| * 079c5e9 Draft the sourdough recipe
|/  
* c92e83a Post the opening hours
* 82b7afc Fix the deck oven timing
| * 11a16b1 Note the fix in the yard book
| * 8e2cd68 Fix the deck oven timing
|/  
* 9a50de4 Add the oven list
* f49d96f Start the yard book
```

`git rebase --onto <newbase> <upstream> <branch>` reads as three separate answers:

- `<branch>` — which branch is being moved. `feature`.
- `<upstream>` — where to cut. Everything in `<upstream>..<branch>` is replayed; everything up to and including `<upstream>` is left behind. `hotfix`, so the two hotfix commits stay where they are.
- `<newbase>` — where the replayed commits land. `main`.

Without `--onto`, `<upstream>` has to answer the last two questions at once, and the cut point and the destination are forced to be the same commit. That is the whole difference.

Leave the branch argument off and Git uses the branch you are on, which is the two-argument form `git rebase --onto <newbase> <upstream>`.

## Proving the patches came through unchanged

```console runnable
$ git range-diff hotfix..ORIG_HEAD main..feature
1:  7956c79 = 1:  e4a9050 Add the rota
2:  ecfab9c = 2:  6592ea6 Add the signs

$ git reflog -4 feature
6592ea6 feature@{0}: rebase (finish): refs/heads/feature onto c92e83a7cc1413af0e952af8876c7933e1e10c71
ecfab9c feature@{1}: reset: moving to ORIG_HEAD
c736c87 feature@{2}: rebase (finish): refs/heads/feature onto c92e83a7cc1413af0e952af8876c7933e1e10c71
ecfab9c feature@{3}: commit: Add the signs

$ git log --oneline hotfix
11a16b1 Note the fix in the yard book
8e2cd68 Fix the deck oven timing
9a50de4 Add the oven list
f49d96f Start the yard book
```

`ORIG_HEAD` is still the old tip, so `git range-diff hotfix..ORIG_HEAD main..feature` compares the series as it was against the series as it is: two pairs, both `=`. The move changed the base and nothing else.

The reflog holds the same story in order, and `hotfix` is untouched — its two commits are exactly where they were. Nothing was deleted; `feature` simply points somewhere else now.

## Dropping a commit out of the middle

The same trick removes a commit, because a commit that is not in the replayed range is a commit that does not come back.

```console runnable
$ git switch drafts
Switched to branch 'drafts'

$ git log --oneline -3
60d1c27 Draft the rye recipe
cdb2dcf Scribble a note to self
079c5e9 Draft the sourdough recipe

$ git rebase --onto drafts~2 drafts~1
Successfully rebased and updated refs/heads/drafts.

$ git log --oneline -3
0a91733 Draft the rye recipe
079c5e9 Draft the sourdough recipe
c92e83a Post the opening hours

$ git status --short

$ ls
hours.md
oven.md
recipes.md
yard.md
```

`drafts~1` is the scribble, so `drafts~1..drafts` is the single commit above it, and `--onto drafts~2` puts that commit directly on the one below the scribble. No branch argument, so the branch in hand is the one that moves.

Notice what `ls` says: `notes.md` is gone from the working tree, because the commit that created it is no longer in the history. The revision names were resolved before the rebase started, so `drafts~1` and `drafts~2` still mean what they meant when you typed them.

An interactive rebase with `drop` on one line does the same job and is easier to read for more than one commit. `--onto` is the one to reach for when the commits you want to lose are a contiguous run at the bottom of a branch.

## Reaching the first commit

Every rebase so far needed an `<upstream>` to cut at, and the very first commit of a repository has nothing below it. That is why the initial commit has a reputation for being unfixable.

```console runnable
$ cd ~/lab/rewriting-history

$ git init -q -b main roots

$ cd roots

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Ad the yard book'

$ printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the oven list'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Post the rota'

$ printf 'drafts/\n' > .gitignore

$ git log --oneline
da243e5 Post the rota
663ac74 Add the oven list
18fda03 Ad the yard book

$ git status --short
?? .gitignore

$ GIT_SEQUENCE_EDITOR=cat git rebase -i --root
pick 18fda03 # Ad the yard book
pick 663ac74 # Add the oven list
pick da243e5 # Post the rota

# Rebase da243e5 onto 9c78ae8 (3 commands)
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
Successfully rebased and updated refs/heads/main.
```

`--root` means "all the way back", and the todo list proves it: three commits for a three-commit repository, including the first. Each line is a command, a hash, and the subject after a `#`.

This run changed nothing — `cat` printed the list and left it alone — and the hashes afterwards are the ones from before, because a rebase that produces identical commits fast-forwards instead of rebuilding them.

## Editing the root commit

The first commit's message is missing a letter, and the `.gitignore` that should have been in it from the start is sitting untracked in the working tree. One pass fixes both.

```console runnable
$ GIT_SEQUENCE_EDITOR='sed -i 1s/^pick/edit/' git rebase -i --root
Stopped at 18fda03...  # Ad the yard book
You can amend the commit now, with

  git commit --amend 

Once you are satisfied with your changes, run

  git rebase --continue

$ git status
interactive rebase in progress; onto 9c78ae8
Last command done (1 command done):
   edit 18fda03 # Ad the yard book
Next commands to do (2 remaining commands):
   pick 663ac74 # Add the oven list
   pick da243e5 # Post the rota
  (use "git rebase --edit-todo" to view and edit)
You are currently editing a commit while rebasing branch 'main' on '9c78ae8'.
  (use "git commit --amend" to amend the current commit)
  (use "git rebase --continue" once you are satisfied with your changes)

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	.gitignore

nothing added to commit but untracked files present (use "git add" to track)

$ git add .gitignore

$ git commit --amend -m 'Add the yard book'
[detached HEAD 99204fd] Add the yard book
 Date: Sun Sep 20 07:00:00 2026 +0000
 2 files changed, 2 insertions(+)
 create mode 100644 .gitignore
 create mode 100644 yard.md

$ git rebase --continue
Successfully rebased and updated refs/heads/main.

$ git log --oneline
d784174 Post the rota
ef9f231 Add the oven list
99204fd Add the yard book

$ git show --stat --oneline $(git rev-list --max-parents=0 HEAD)
99204fd Add the yard book
 .gitignore | 1 +
 yard.md    | 1 +
 2 files changed, 2 insertions(+)

$ git log --oneline --name-only --format="%h %s"
d784174 Post the rota

rota.md
ef9f231 Add the oven list

oven.md
99204fd Add the yard book

.gitignore
yard.md
```

`edit` on the first line stops the rebase right after that commit is replayed, with the working tree and index exactly as that commit left them — which is why the untracked `.gitignore` is still sitting there, as `git status` shows along with the rebase's own state and the two commands still to come.

From there it is ordinary work: stage the file, amend the commit, continue. The amended root got a new hash, so the two commits above it were rebuilt on top of it and got new hashes too. That is the cost of touching a root commit, and it is the same cost as touching any commit: everything after it is a different commit afterwards.

The last command is the point of the exercise. `.gitignore` is in the first commit, so it is in every commit — there is no longer a stretch of history where the file does not exist.

## Where that leaves things

```console runnable
$ git status --short

$ cd ../onto

$ git log --oneline --graph --all
* 0a91733 Draft the rye recipe
* 079c5e9 Draft the sourdough recipe
| * 6592ea6 Add the signs
| * e4a9050 Add the rota
|/  
* c92e83a Post the opening hours
* 82b7afc Fix the deck oven timing
| * 11a16b1 Note the fix in the yard book
| * 8e2cd68 Fix the deck oven timing
|/  
* 9a50de4 Add the oven list
* f49d96f Start the yard book

$ git branch -v
* drafts  0a91733 Draft the rye recipe
  feature 6592ea6 Add the signs
  hotfix  11a16b1 Note the fix in the yard book
  main    c92e83a Post the opening hours
```

Four branches, two of them moved, one commit gone, and no merges anywhere.

## What to remember

`git rebase <upstream> <branch>` replays `<upstream>..<branch>` onto `<upstream>`: one argument, two jobs. When the commits you want and the base you want are not the same cut, use `git rebase --onto <newbase> <upstream> <branch>` and answer the questions separately — and leave `<branch>` off to move the branch you are on.

A plain rebase of a branch that sits on another branch replays everything back to the merge base. Commits already applied upstream are skipped by patch identity, with a warning; commits that are merely unwanted are not, and will arrive on your new base.

Excluding a commit from the range deletes it from the branch: `git rebase --onto <below> <commit>` keeps everything above `<commit>` and drops `<commit>` itself.

`ORIG_HEAD` is the branch's position before the rebase, so `git reset --hard ORIG_HEAD` undoes the last one; `git range-diff <old-range> <new-range>` proves the patches survived the move. Both are safety nets you should use while the rewrite is still private — recovering from one you pushed is [[undo-and-recovery]] and [[remotes-and-collaboration]].

`git rebase -i --root` brings the initial commit into the todo list, so it can be reworded, amended or split like any other. Rewriting a root rebuilds every commit in the repository; doing that to a published history is a migration, not a rebase, and belongs in [[migration-and-history-repair]].

```quiz
id: onto-range-reading
question: "What does git rebase --onto A B C replay, and where?"
options:
  - text: "The commits in B..C — reachable from C, not from B — replayed on top of A"
    correct: true
  - "Every commit on C, replayed on top of B"
  - "The commits in A..B, replayed on top of C"
  - "The commits in B..C, replayed on top of their merge base with A"
explain: "B answers where to cut and A answers where to land. Without --onto the two have to be the same commit, which is what makes plain rebases drag in history from below."
```

```quiz
id: onto-why-the-leftover
question: "A plain git rebase main feature kept a commit from the hotfix branch underneath. Why?"
options:
  - text: "The range was cut at the merge base of main and feature, so every commit above it — including the hotfix ones — was in range"
    correct: true
  - "Git always replays the whole branch"
  - "The commit had no patch identity, so it could not be skipped"
  - "feature was not up to date with main"
explain: "The rebase replayed exactly the range it was given. One hotfix commit was skipped because its patch was already in main; the other was not already applied, so it came through."
```

```quiz
id: onto-drop-by-range
question: "On a branch whose top three commits are X, Y, Z — oldest first — which command removes Y and keeps Z?"
options:
  - text: "git rebase --onto HEAD~2 HEAD~1"
    correct: true
  - "git rebase --onto HEAD~1 HEAD~2"
  - "git reset --hard HEAD~2"
  - "git rebase HEAD~2"
explain: "HEAD~1 is Y, so HEAD~1..HEAD is just Z, and --onto HEAD~2 puts Z straight onto X. Resetting would throw Z away as well."
```

```quiz
id: onto-root-cost
question: "You amend the initial commit of a repository during git rebase -i --root. What happens to the commits after it?"
options:
  - text: "They are all rebuilt on the new root and get new hashes, although their patches and messages are unchanged"
    correct: true
  - "They keep their hashes, because only the root changed"
  - "They are deleted and have to be cherry-picked back"
  - "Only the commits that touch the same files are rebuilt"
explain: "A commit's hash covers its parent, so a new root means a new child, and so on to the tip. The content is the same; the identities are not."
```

```task
id: onto-move-the-topic
title: Move the topic onto main
goal: |
  `~/lab/rewriting-history/topic/` holds the yard repository. `feature` has two commits of its own — the rota and the signs — but it was branched off `hotfix`, so it carries the two hotfix commits underneath as well. `main` already has the oven fix as a commit of its own.

  Move `feature` so that it sits directly on `main` and contains only its own two commits. Leave `hotfix` exactly where it is.
hints:
  - 'git rebase --onto takes three arguments: where to land, where to cut, which branch.'
  - 'The commits you want are the ones in hotfix..feature.'
  - 'git log --oneline main..feature tells you whether you got it right.'
setup: |
  ONTO_DIR=/home/learner/lab/rewriting-history/topic
  @include shared/onto-start.sh
checks:
  - name: Only the two feature commits are above main, and nothing else moved
    run: cd /home/learner/lab/rewriting-history/topic && git log --format=%s main..feature && git merge-base --is-ancestor main feature && echo on-main && git log --format=%h -1 hotfix && git log --format=%s -1 main
    expect: |
      Add the signs
      Add the rota
      on-main
      11a16b1
      Post the opening hours
  - name: The branch has main's files as well as its own
    run: cd /home/learner/lab/rewriting-history/topic && git ls-tree --name-only feature
    expect: |
      hours.md
      oven.md
      rota.md
      signs.md
      yard.md
solution: |
  cd /home/learner/lab/rewriting-history/topic
  git log --oneline main..feature
  git rebase --onto main hotfix feature
  git log --oneline main..feature
```

```task
id: onto-drop-the-scribble
title: Drop the scribble
goal: |
  `~/lab/rewriting-history/scribble/` holds the same repository. The `drafts` branch has three commits on top of `main`, and the middle one — `Scribble a note to self` — should never have been committed.

  Remove that commit from `drafts`, keeping the two recipe drafts, without starting an interactive rebase. When you are done `notes.md` must be gone from the working tree and the branch must be clean.
hints:
  - 'Switch to drafts first; with two arguments, git rebase --onto moves the branch you are on.'
  - 'The commits worth keeping are the ones above the scribble: drafts~1..drafts.'
  - 'Land them on the commit below the scribble, drafts~2.'
setup: |
  ONTO_DIR=/home/learner/lab/rewriting-history/scribble
  @include shared/onto-start.sh
checks:
  - name: The two drafts are left, in order, on main
    run: cd /home/learner/lab/rewriting-history/scribble && git log --format=%s -3 drafts && git rev-list --count drafts
    expect: |
      Draft the rye recipe
      Draft the sourdough recipe
      Post the opening hours
      6
  - name: The note is gone from the tree and the branch is clean
    run: cd /home/learner/lab/rewriting-history/scribble && git ls-tree --name-only drafts && git status --short
    expect: |
      hours.md
      oven.md
      recipes.md
      yard.md
  - name: No branch still reaches the scribble
    run: cd /home/learner/lab/rewriting-history/scribble && git log --all --format=%s | grep -c Scribble
    expect: |
      0
solution: |
  cd /home/learner/lab/rewriting-history/scribble
  git switch drafts
  git log --oneline -3
  git rebase --onto drafts~2 drafts~1
  git log --oneline -3
  ls
```

```task
id: onto-restack-the-drafts
title: Restack the drafts on the feature
goal: |
  `~/lab/rewriting-history/restack/` holds the same repository again. The recipe drafts were started on `main`, but they belong on top of `feature`.

  Move all three `drafts` commits so that they sit on `feature` instead, keeping their order and leaving `feature` itself where it is.
hints:
  - 'The commits to move are the ones in main..drafts.'
  - 'git rebase --onto feature main drafts says where to land, where to cut and what to move.'
  - 'git log --oneline feature..drafts should then show three commits.'
setup: |
  ONTO_DIR=/home/learner/lab/rewriting-history/restack
  @include shared/onto-start.sh
checks:
  - name: The three drafts now sit on feature, which did not move
    run: cd /home/learner/lab/rewriting-history/restack && git log --format=%s feature..drafts && git merge-base --is-ancestor feature drafts && echo on-feature && git log --format=%h -1 feature && git log --format=%h -1 main
    expect: |
      Draft the rye recipe
      Scribble a note to self
      Draft the sourdough recipe
      on-feature
      ecfab9c
      c92e83a
  - name: The branch now carries both sets of files
    run: cd /home/learner/lab/rewriting-history/restack && git ls-tree --name-only drafts
    expect: |
      notes.md
      oven.md
      recipes.md
      rota.md
      signs.md
      yard.md
solution: |
  cd /home/learner/lab/rewriting-history/restack
  git log --oneline main..drafts
  git rebase --onto feature main drafts
  git log --oneline feature..drafts
```

```task
id: onto-fix-the-first-commit
title: Fix the first commit
goal: |
  `~/lab/rewriting-history/first/` holds a three-commit repository. The first commit's message says `Ad the yard book`, and the `.gitignore` that should have been part of it is sitting untracked beside it.

  Repair that commit: the message must read `Add the yard book`, and `.gitignore` must be part of it rather than a later addition. The two commits above it must still be there, with their messages unchanged, and the working tree must end up clean.
hints:
  - 'A rebase needs something to cut at; --root means the whole history, first commit included.'
  - "GIT_SEQUENCE_EDITOR='sed -i 1s/^pick/edit/' git rebase -i --root stops on the first commit."
  - 'Stage the file, amend with the corrected message, then git rebase --continue.'
setup: |
  ONTO_DIR=/home/learner/lab/rewriting-history/first
  ONTO_SHAPE=rooted
  @include shared/onto-start.sh
checks:
  - name: Three commits, with the first one corrected
    run: cd /home/learner/lab/rewriting-history/first && git log --format=%s && git rev-list --count HEAD
    expect: |
      Post the rota
      Add the oven list
      Add the yard book
      3
  - name: The ignore file is part of the first commit
    run: cd /home/learner/lab/rewriting-history/first && git ls-tree --name-only "$(git rev-list --max-parents=0 HEAD)" && git show "$(git rev-list --max-parents=0 HEAD)":.gitignore
    expect: |
      .gitignore
      yard.md
      drafts/
  - name: Nothing was left behind in the working tree
    run: cd /home/learner/lab/rewriting-history/first && git status --short && git log --format=%s -1 HEAD~2
    expect: |
      Add the yard book
solution: |
  cd /home/learner/lab/rewriting-history/first
  git status --short
  GIT_SEQUENCE_EDITOR='sed -i 1s/^pick/edit/' git rebase -i --root
  git add .gitignore
  git commit --amend -m 'Add the yard book'
  git rebase --continue
  git log --oneline
```
