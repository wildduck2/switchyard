---
id: sequencer-and-conflict-recovery
title: Recovering interrupted rewrites
summary: "A rebase, a cherry-pick and a revert are all run by the same machinery: a to-do list on disk that Git works through one command at a time. When a conflict stops it, everything about where you are is in files you can read. This lesson reads them, then separates the three ways out — continue, abort and quit — and shows what each one leaves behind."
minutes: 50
objectives:
  - "Read a stopped rewrite from git status: what is in progress, what is done and what is left"
  - "Find the same information in the sequencer state, including head-name, onto, orig-head and the todo list"
  - "Print the commit that could not be applied with git rebase --show-current-patch"
  - "Resolve a conflict and continue, more than once in the same rebase"
  - "Keep a rescue ref before a rewrite, and use the reflog when you did not"
  - "Separate --abort, --skip and --quit, and say exactly what each leaves in the repository"
sources:
  - title: "git-rebase, incompatible options and the state directory"
    url: https://git-scm.com/docs/git-rebase
  - title: "git-cherry-pick, --abort, --quit and --skip"
    url: https://git-scm.com/docs/git-cherry-pick#Documentation/git-cherry-pick.txt---quit
resources:
  - title: "git-status, the in-progress sections"
    url: https://git-scm.com/docs/git-status
    kind: reference
    note: "What status prints while a rebase, cherry-pick, revert or merge is unfinished."
---

## One machine behind three commands

A rebase replays commits. So does a cherry-pick of a range, and so does a revert of several commits. All three are run by the same component, the sequencer: it writes a to-do list of commands into the repository and works through it, one at a time, updating the list as it goes.

That design is why a stopped rewrite is recoverable. Nothing is held in the memory of a running process — the process has exited. Everything about where you are is in files, and the first skill is reading them.

Build a branch whose commits conflict, so that every replay of it stops.

```console runnable
$ mkdir -p ~/lab/rewriting-history/sequencer

$ cd ~/lab/rewriting-history/sequencer

$ git init -q -b main

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Post the rota'

$ git switch -c topic
Switched to a new branch 'topic'

$ printf 'Wednesday: Night Baker\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -a -m 'Put the night shift on Wednesday'

$ printf 'Night loaves: 20\n' > night.md

$ git add night.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Add the night loaves list'

$ printf 'Thursday: Night Baker\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -a -m 'Put the night shift on Thursday'

$ git switch main
Switched to branch 'main'

$ printf 'Wednesday: Day Baker\nThursday: Day Baker\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Fill in the rest of the week'

$ git switch topic
Switched to branch 'topic'

$ git log --oneline --graph --all
* 95146f6 Fill in the rest of the week
| * 69953ed Put the night shift on Thursday
| * 81eda15 Add the night loaves list
| * e262917 Put the night shift on Wednesday
|/  
* ab60521 Post the rota
```

`topic` has three commits, two of which touch the same lines of the rota that `main` has since filled in. Rebasing it will stop twice.

## Stopping on a conflict

```console runnable
$ git rebase main
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
error: could not apply e262917... Put the night shift on Wednesday
hint: Resolve all conflicts manually, mark them as resolved with
hint: "git add/rm <conflicted_files>", then run "git rebase --continue".
hint: You can instead skip this commit: run "git rebase --skip".
hint: To abort and get back to the state before "git rebase", run "git rebase --abort".
hint: Disable this message with "git config set advice.mergeConflict false"
Could not apply e262917... # Put the night shift on Wednesday

$ git status
interactive rebase in progress; onto 95146f6
Last command done (1 command done):
   pick e262917 # Put the night shift on Wednesday
Next commands to do (2 remaining commands):
   pick 81eda15 # Add the night loaves list
   pick 69953ed # Put the night shift on Thursday
  (use "git rebase --edit-todo" to view and edit)
You are currently rebasing branch 'topic' on '95146f6'.
  (fix conflicts and then run "git rebase --continue")
  (use "git rebase --skip" to skip this patch)
  (use "git rebase --abort" to check out the original branch)

Unmerged paths:
  (use "git restore --staged <file>..." to unstage)
  (use "git add <file>..." to mark resolution)
	both modified:   rota.md

no changes added to commit (use "git add" and/or "git commit -a")

$ git status --short
UU rota.md
```

The first thing to read is `git status`, and it answers four questions at once: what operation is in progress, which commands it has already done, which are still to come, and what the three ways out are.

Underneath that is the familiar conflict: one file with both sides in it, unmerged in the index, shown as `UU` in the short form.

Note that it says interactive rebase even though no `-i` was given. Every modern rebase runs through the same sequencer, so the state and the recovery are identical whether the list was shown to you or not.

## What the sequencer wrote down

```console runnable
$ ls .git/rebase-merge
author-script
done
drop_redundant_commits
end
git-rebase-todo
git-rebase-todo.backup
head-name
interactive
message
msgnum
no-reschedule-failed-exec
onto
orig-head
patch
stopped-sha

$ cat .git/rebase-merge/head-name
refs/heads/topic

$ cat .git/rebase-merge/onto
95146f645bbbacab38cbf0563ed5299106c3ad67

$ cat .git/rebase-merge/orig-head
69953ed78b5185f0c4136b66b7266c6606a15884

$ cat .git/rebase-merge/stopped-sha
e262917df80ccbbf5462eff815118635c4c343ce

$ cat .git/rebase-merge/done
pick e262917df80ccbbf5462eff815118635c4c343ce # Put the night shift on Wednesday

$ cat .git/rebase-merge/git-rebase-todo
pick 81eda159b83eeba87592b2ea61b83b21cbbd7016 # Add the night loaves list
pick 69953ed78b5185f0c4136b66b7266c6606a15884 # Put the night shift on Thursday

$ git rebase --show-current-patch
commit e262917df80ccbbf5462eff815118635c4c343ce
Author: Hillside Bakery <bakery@example.com>
Date:   Mon Sep 21 07:00:00 2026 +0000

    Put the night shift on Wednesday

diff --git a/rota.md b/rota.md
index 7b34ed3..6befbca 100644
--- a/rota.md
+++ b/rota.md
@@ -1,2 +1,3 @@
 Monday: Day Baker
 Tuesday: Day Baker
+Wednesday: Night Baker
```

The state lives in one directory, and the interesting files are small.

`head-name` is the branch that is being rebased, which is how an abort knows what to put back. `onto` is the commit the replay is building on. `orig-head` is where the branch was before any of this started — the single most valuable file in the directory. `stopped-sha` is the commit that could not be applied.

`done` and `git-rebase-todo` are the two halves of the to-do list: what has been run and what is left. Between them they are the same information status printed, in the form the sequencer actually keeps it.

`git rebase --show-current-patch` prints the commit it is stuck on, message and diff together, which is usually more useful than hunting for its hash.

Read these files; do not edit them. The supported way to change the rest of the list is `git rebase --edit-todo`, which opens the remaining commands in an editor and writes them back safely.

## Way out one: abort

```console runnable
$ git rebase --abort

$ git rev-parse --abbrev-ref HEAD
topic

$ git log --oneline -1
69953ed Put the night shift on Thursday

$ git status --short

$ git log --oneline -1 ORIG_HEAD
69953ed Put the night shift on Thursday
```

`git rebase --abort` reads `head-name` and `orig-head`, puts the branch back where it was, checks it out, and deletes the state directory. The working tree is clean and the branch is exactly as it started.

`ORIG_HEAD` points at the same commit. It is written by operations that move HEAD a long way — rebase, merge, reset, pull — so after a rebase it is a free second copy of where the branch was. It is only one deep, though: the next such operation overwrites it.

## Way out two: continue

```console runnable
$ git branch rescue topic

$ git rebase main
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
error: could not apply e262917... Put the night shift on Wednesday
hint: Resolve all conflicts manually, mark them as resolved with
hint: "git add/rm <conflicted_files>", then run "git rebase --continue".
hint: You can instead skip this commit: run "git rebase --skip".
hint: To abort and get back to the state before "git rebase", run "git rebase --abort".
hint: Disable this message with "git config set advice.mergeConflict false"
Could not apply e262917... # Put the night shift on Wednesday

$ printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker and Night Baker\n' > rota.md

$ git add rota.md

$ GIT_EDITOR=true git rebase --continue
[detached HEAD 3d45aca] Put the night shift on Wednesday
 1 file changed, 1 insertion(+), 2 deletions(-)
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
error: could not apply 69953ed... Put the night shift on Thursday
hint: Resolve all conflicts manually, mark them as resolved with
hint: "git add/rm <conflicted_files>", then run "git rebase --continue".
hint: You can instead skip this commit: run "git rebase --skip".
hint: To abort and get back to the state before "git rebase", run "git rebase --abort".
hint: Disable this message with "git config set advice.mergeConflict false"
Could not apply 69953ed... # Put the night shift on Thursday

$ printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker and Night Baker\nThursday: Day Baker and Night Baker\n' > rota.md

$ git add rota.md

$ GIT_EDITOR=true git rebase --continue
[detached HEAD c28cfc3] Put the night shift on Thursday
 1 file changed, 1 insertion(+)
Successfully rebased and updated refs/heads/topic.

$ git log --oneline
c28cfc3 Put the night shift on Thursday
bad34f6 Add the night loaves list
3d45aca Put the night shift on Wednesday
95146f6 Fill in the rest of the week
ab60521 Post the rota

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker and Night Baker
Thursday: Day Baker and Night Baker

$ git log --oneline rescue
69953ed Put the night shift on Thursday
81eda15 Add the night loaves list
e262917 Put the night shift on Wednesday
ab60521 Post the rota
```

Three things happened there.

A rescue branch was made first. It costs nothing, it survives anything the rewrite does, and `git branch -d rescue` throws it away afterwards. `ORIG_HEAD` would have done the same job here, but a name you chose is not overwritten by the next merge.

The resolution is ordinary: write the file as it should be, `git add` it, then `git rebase --continue`. That opens an editor on the commit message, which is why the capture sets `GIT_EDITOR=true` to accept it unchanged — in a terminal with an editor configured, it opens, and you save and close it.

And the rebase stopped again. A rebase stops once per conflicting commit, so the same three options come back as many times as it takes. When the list runs out it reports success and moves the branch.

Afterwards both versions exist: the rebased commits on `topic`, and the originals, still reachable by the rescue branch.

## Way out three: quit

```console runnable
$ git switch main
Switched to branch 'main'

$ git cherry-pick rescue~1 rescue~2 rescue
[main 18426dc] Add the night loaves list
 Date: Tue Sep 22 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)
 create mode 100644 night.md
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
error: could not apply e262917... Put the night shift on Wednesday
hint: After resolving the conflicts, mark them with
hint: "git add/rm <pathspec>", then run
hint: "git cherry-pick --continue".
hint: You can instead skip this commit with "git cherry-pick --skip".
hint: To abort and get back to the state before "git cherry-pick",
hint: run "git cherry-pick --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ git status --short
UU rota.md

$ cat .git/sequencer/todo
pick e262917 Put the night shift on Wednesday
pick 69953ed Put the night shift on Thursday

$ git log --oneline -2
18426dc Add the night loaves list
95146f6 Fill in the rest of the week

$ git cherry-pick --quit

$ ls .git/sequencer
ls: cannot access '.git/sequencer': No such file or directory

$ git status --short
UU rota.md

$ git log --oneline -2
18426dc Add the night loaves list
95146f6 Fill in the rest of the week
```

A cherry-pick of a range keeps its list in `.git/sequencer` rather than `.git/rebase-merge`, and the remaining picks are right there to read.

`git cherry-pick --quit` is the one to be careful with. It forgets the operation: the state directory goes away, nothing is undone, the commits already made stay on the branch, and the conflicted file stays conflicted in the working tree and the index. It is for the case where you want to keep what has landed and finish the rest by hand.

It is not an undo. The repository afterwards is halfway through a job nobody is doing any more.

## Undoing a quit

```console runnable
$ git reflog -4
18426dc HEAD@{0}: cherry-pick: Add the night loaves list
95146f6 HEAD@{1}: checkout: moving from topic to main
c28cfc3 HEAD@{2}: rebase (finish): returning to refs/heads/topic
c28cfc3 HEAD@{3}: rebase (continue): Put the night shift on Thursday

$ git reset --hard 95146f6
HEAD is now at 95146f6 Fill in the rest of the week

$ git status --short

$ git log --oneline -1
95146f6 Fill in the rest of the week

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker
Thursday: Day Baker
```

Nothing records where the branch was before a cherry-pick, so the reflog is what tells you — every move of HEAD, most recent first, with the operation that made it. The commit before the cherry-pick is the one to reset to, and a hard reset to it throws away both the extra commit and the conflicted file.

This is the moment the rescue branch would have saved: with one, the recovery is `git reset --hard rescue` and no reading.

## Skip, and what abort really covers

```console runnable
$ git cherry-pick rescue~1 rescue~2 rescue
[main 18426dc] Add the night loaves list
 Date: Tue Sep 22 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)
 create mode 100644 night.md
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
error: could not apply e262917... Put the night shift on Wednesday
hint: After resolving the conflicts, mark them with
hint: "git add/rm <pathspec>", then run
hint: "git cherry-pick --continue".
hint: You can instead skip this commit with "git cherry-pick --skip".
hint: To abort and get back to the state before "git cherry-pick",
hint: run "git cherry-pick --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ git cherry-pick --skip
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
error: could not apply 69953ed... Put the night shift on Thursday
hint: After resolving the conflicts, mark them with
hint: "git add/rm <pathspec>", then run
hint: "git cherry-pick --continue".
hint: You can instead skip this commit with "git cherry-pick --skip".
hint: To abort and get back to the state before "git cherry-pick",
hint: run "git cherry-pick --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ git log --oneline -2
18426dc Add the night loaves list
95146f6 Fill in the rest of the week

$ git cherry-pick --abort

$ git log --oneline -1
95146f6 Fill in the rest of the week

$ git status --short

$ git cherry-pick --abort
error: no cherry-pick or revert in progress
fatal: cherry-pick failed
```

`--skip` drops the commit the sequencer is stuck on and carries straight on to the next one. It is right when the change has already arrived some other way, and wrong whenever the conflict means something.

The abort at the end is the point of the block. It did not undo only the pick that was stuck: it undid the whole sequence, including the commit that had landed cleanly before the trouble started. That is what abort means for a sequence — back to before the command, not back one step.

And with nothing in progress, abort has nothing to work with and says so, with a non-zero exit.

## Where that leaves things

```console runnable
$ git log --oneline --graph --all
* c28cfc3 Put the night shift on Thursday
* bad34f6 Add the night loaves list
* 3d45aca Put the night shift on Wednesday
* 95146f6 Fill in the rest of the week
| * 69953ed Put the night shift on Thursday
| * 81eda15 Add the night loaves list
| * e262917 Put the night shift on Wednesday
|/  
* ab60521 Post the rota

$ git branch -v
* main   95146f6 Fill in the rest of the week
  rescue 69953ed Put the night shift on Thursday
  topic  c28cfc3 Put the night shift on Thursday

$ git status --short
```

Three branches: `main` as it was, `topic` rebased, and `rescue` holding the commits the rebase replaced.

## What to remember

A rebase, a cherry-pick of a range and a revert of several commits all run through the sequencer, which keeps its to-do list in `.git/rebase-merge` or `.git/sequencer`. `git status` prints what is in progress, what is done and what is left.

`head-name`, `onto`, `orig-head` and `stopped-sha` describe the stop. `git rebase --show-current-patch` prints the commit that would not apply. Change the remaining list with `git rebase --edit-todo`, never with an editor on the file.

`--continue` resolves and carries on, and can be needed several times in one rebase. `--skip` drops the current commit. `--abort` undoes the entire operation and restores the branch. `--quit` deletes the state and leaves everything else exactly as it is, conflict included.

Make a rescue branch before a rewrite. When you did not, `ORIG_HEAD` covers the last big move and the reflog covers the rest; how long and how far back that goes is [[undo-and-recovery]].

Resolving the conflicts themselves, rather than escaping them, is [[merge-engine]].

```quiz
id: seq-abort-knows
question: "A rebase has stopped on a conflict. Which part of the sequencer state lets --abort put the branch back?"
options:
  - text: "head-name and orig-head, which record the branch being rebased and the commit it pointed at"
    correct: true
  - "The reflog, which abort replays backwards"
  - "stopped-sha, which is the commit the branch was on"
  - "Nothing; abort resets to the upstream branch"
explain: "They are two short files in the state directory. stopped-sha is the commit that could not be applied, which is a different thing entirely."
```

```quiz
id: seq-quit-leaves
question: "A cherry-pick of three commits lands the first, conflicts on the second, and you run git cherry-pick --quit. What is the repository like afterwards?"
options:
  - text: "The first commit is still on the branch, the conflicted file is still conflicted, and the sequencer state is gone"
    correct: true
  - "The branch is back where it started with a clean tree"
  - "The first two commits are on the branch and the third is dropped"
  - "The sequencer state is kept so the pick can be resumed later"
explain: "--quit forgets the operation without undoing anything. It is the right tool when you want to keep what landed; it is never the way to get back to the start."
```

```quiz
id: seq-abort-scope
question: "The same cherry-pick of three commits has landed one and is stuck on the second. You run git cherry-pick --abort. What happens to the commit that already landed?"
options:
  - text: "It is undone with everything else; abort returns the branch to where it was before the command"
    correct: true
  - "It stays, because it was committed cleanly"
  - "It stays but is left uncommitted in the working tree"
  - "Git refuses to abort because part of the sequence succeeded"
explain: "Abort is defined against the whole operation, not the current step. Keeping what landed is what --quit is for."
```

```quiz
id: seq-skip-meaning
question: "What does git rebase --skip do?"
options:
  - text: "Drops the commit the rebase is stuck on and carries on with the rest of the list"
    correct: true
  - "Leaves the conflict markers in place and commits them"
  - "Skips the rest of the to-do list and finishes the rebase"
  - "Pauses the rebase so it can be resumed later"
explain: "The commit is not applied at all, so whatever it changed is simply not in the result. That is right when the change arrived another way and wrong when the conflict was telling you something."
```

```task
id: seq-read-the-stop
title: Read a stopped rebase
goal: |
  `~/lab/rewriting-history/stopped/` holds a repository that somebody walked away from. A rebase is halfway through it.

  Work out what is going on without undoing anything, and write three lines into `report.txt` in the repository, in this order:

  - the name of the branch being rebased;
  - the subject of the commit that could not be applied;
  - how many commands the rebase still has left to do.

  Leave the rebase exactly as it is.
hints:
  - 'git status describes an unfinished operation before it describes the working tree.'
  - 'git rebase --show-current-patch prints the commit that is stuck, message and all.'
  - 'The same facts are in .git/rebase-merge, in head-name, stopped-sha and git-rebase-todo.'
setup: |
  SEQ_DIR=/home/learner/lab/rewriting-history/stopped
  SEQ_SHAPE=stopped
  @include shared/seq-start.sh
checks:
  - name: The report says what is going on
    run: cd /home/learner/lab/rewriting-history/stopped && cat report.txt
    expect: |
      topic
      Put the night shift on Wednesday
      2
  - name: The rebase was left alone
    run: cd /home/learner/lab/rewriting-history/stopped && wc -l < report.txt && (test -d .git/rebase-merge && echo stopped) && git rev-parse --abbrev-ref HEAD
    expect: |
      3
      stopped
      HEAD
solution: |
  cd /home/learner/lab/rewriting-history/stopped
  git status
  git rebase --show-current-patch
  cat .git/rebase-merge/git-rebase-todo
  printf 'topic\nPut the night shift on Wednesday\n2\n' > report.txt
```

```task
id: seq-back-to-the-start
title: Put the branch back
goal: |
  `~/lab/rewriting-history/back/` holds the same stopped rebase.

  The rebase was a bad idea. Undo it completely: `topic` back on its own commits, the working tree clean, and nothing in progress.
hints:
  - 'One option on git rebase does all of it.'
  - 'It uses head-name and orig-head from the state directory, so it needs nothing from you.'
  - 'git rev-parse --abbrev-ref HEAD says HEAD while a rebase is stopped, and the branch name when it is not.'
setup: |
  SEQ_DIR=/home/learner/lab/rewriting-history/back
  SEQ_SHAPE=stopped
  @include shared/seq-start.sh
checks:
  - name: The branch is checked out again at its own tip
    run: cd /home/learner/lab/rewriting-history/back && git rev-parse --abbrev-ref HEAD && git log --format=%s -1 && git rev-list --count HEAD
    expect: |
      topic
      Put the night shift on Thursday
      4
  - name: Nothing is in progress and the tree is the branch's own
    run: cd /home/learner/lab/rewriting-history/back && (test -d .git/rebase-merge && echo stuck || echo finished) && cat rota.md && git status --short
    expect: |
      finished
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Night Baker
      Thursday: Night Baker
  - name: Neither branch moved
    run: cd /home/learner/lab/rewriting-history/back && git rev-parse --abbrev-ref HEAD && git log --format=%s main..topic && git log --format=%s -1 main
    expect: |
      topic
      Put the night shift on Thursday
      Add the night loaves list
      Put the night shift on Wednesday
      Fill in the rest of the week
solution: |
  cd /home/learner/lab/rewriting-history/back
  git status
  git rebase --abort
  git log --oneline --graph --all
```

```task
id: seq-see-it-through
title: See the rebase through
goal: |
  `~/lab/rewriting-history/through/` holds the same stopped rebase, and this time the rebase is wanted.

  Finish it. The yard has decided both bakers are on the late days, so wherever the two sides disagree the line should name both, in the order `Day Baker and Night Baker`. When the rebase is done, `rota.md` should have Monday and Tuesday on `Day Baker` as they are now, and Wednesday and Thursday reading `Day Baker and Night Baker`.

  `topic` should end up sitting on top of `main` with its three commits.
hints:
  - 'Write the file as it should be, git add it, then git rebase --continue.'
  - 'It will stop a second time, on the other conflicting commit; the same three steps apply.'
  - 'git rebase --continue opens an editor on the commit message. GIT_EDITOR=true in front of the command accepts the message as it stands.'
setup: |
  SEQ_DIR=/home/learner/lab/rewriting-history/through
  SEQ_SHAPE=stopped
  @include shared/seq-start.sh
checks:
  - name: The rota has both names on the late days
    run: cd /home/learner/lab/rewriting-history/through && cat rota.md
    expect: |
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker and Night Baker
      Thursday: Day Baker and Night Baker
  - name: The branch is rebased, with its three commits
    run: cd /home/learner/lab/rewriting-history/through && git merge-base --is-ancestor main topic && echo on-main && git log --format=%s main..topic && git rev-list --count main..topic
    expect: |
      on-main
      Put the night shift on Thursday
      Add the night loaves list
      Put the night shift on Wednesday
      3
  - name: Nothing is left in progress
    run: cd /home/learner/lab/rewriting-history/through && (test -d .git/rebase-merge && echo stuck || echo finished) && git rev-parse --abbrev-ref HEAD && git status --short
    expect: |
      finished
      topic
solution: |
  cd /home/learner/lab/rewriting-history/through
  git status
  printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker and Night Baker\nThursday: Day Baker\n' > rota.md
  git add rota.md
  GIT_EDITOR=true git rebase --continue
  printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker and Night Baker\nThursday: Day Baker and Night Baker\n' > rota.md
  git add rota.md
  GIT_EDITOR=true git rebase --continue
  git log --oneline --graph --all
```

```task
id: seq-clean-up-after-a-quit
title: Clean up after a quit
goal: |
  `~/lab/rewriting-history/quit/` holds a repository where somebody cherry-picked three commits onto `main`, hit a conflict on the second, and got out of it with `git cherry-pick --quit`.

  That left a mess: one commit landed that nobody wanted, and `rota.md` still has conflict markers in it. Nothing recorded where `main` was before all this.

  Put `main` back on `Fill in the rest of the week` with a clean working tree, and leave `topic` alone.
hints:
  - 'git reflog lists every recent position of HEAD, newest first, with the operation that caused it.'
  - 'The entry just before the cherry-pick is the commit to go back to.'
  - 'A hard reset moves the branch and makes the working tree match it in one step.'
setup: |
  SEQ_DIR=/home/learner/lab/rewriting-history/quit
  SEQ_SHAPE=halfway
  @include shared/seq-start.sh
checks:
  - name: main is back where it was
    run: cd /home/learner/lab/rewriting-history/quit && git log --format=%s -1 && git rev-list --count main
    expect: |
      Fill in the rest of the week
      2
  - name: The unwanted commit and the conflict are gone
    run: cd /home/learner/lab/rewriting-history/quit && ls && cat rota.md && git status --short
    expect: |
      rota.md
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker
      Thursday: Day Baker
  - name: The topic branch was not touched
    run: cd /home/learner/lab/rewriting-history/quit && git log --format=%s -1 topic && git rev-list --count topic && git rev-list --count main && git branch --format='%(refname:short)'
    expect: |
      Put the night shift on Thursday
      4
      2
      main
      topic
solution: |
  cd /home/learner/lab/rewriting-history/quit
  git status
  git log --oneline -2
  git reflog -4
  git reset --hard 95146f6
  git status --short
  git log --oneline -1
```
