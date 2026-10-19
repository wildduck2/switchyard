---
id: merge-conflicts
title: Merge conflicts
summary: "A conflict is a state, not an error: the index holds three versions of the file, the working tree holds the markers, and nothing is committed until you say so. Read the three stages with git ls-files -u and git show :1:, :2: and :3:, resolve by editing, by picking a side, or with a tool, finish with git merge --continue, and know the difference between --abort and --quit."
minutes: 45
objectives:
  - "Recognize the conflicted state in git merge's output, git status and git status --short"
  - "Read the base, ours and theirs versions from the index with git ls-files -u and git show :N:path"
  - "Read a conflict as a diff with git diff, --ours and --theirs, and list the unmerged paths"
  - "Resolve by editing the file, or by taking one side with git checkout --ours and --theirs"
  - "Recreate the markers after a wrong resolution with git checkout --merge"
  - "Finish a merge with git merge --continue, and know where the message comes from"
  - "Throw a merge away with git merge --abort, and say why git merge --quit is not the same"
  - "Resolve with a terminal tool through git mergetool, and clean up the backup it leaves"
sources:
  - title: "Pro Git, 3.2 Basic Merge Conflicts"
    url: https://git-scm.com/book/en/v2/Git-Branching-Basic-Branching-and-Merging
  - title: "git-merge"
    url: https://git-scm.com/docs/git-merge
  - title: "git-ls-files"
    url: https://git-scm.com/docs/git-ls-files
  - title: "git-mergetool"
    url: https://git-scm.com/docs/git-mergetool
resources:
  - title: "git-checkout"
    url: https://git-scm.com/docs/git-checkout
    kind: reference
    note: "The --ours, --theirs and --merge forms used on a conflicted path, and what each writes."
  - title: "git-merge-file"
    url: https://git-scm.com/docs/git-merge-file
    kind: reference
    note: "The three-way merge of three files on their own, which is what the lab mergetool here is made of."
---

## A conflict is a state

Git merges by lines. When the two sides changed different lines it combines them without asking; when they changed the same line it has no rule for choosing, so it stops and hands you the problem. That stop is not a failure — it is a state the repository is in, with its own index, its own files and its own set of commands.

Build the smallest history that produces one: one rota, two branches, both of them writing a Wednesday.

```console runnable
$ mkdir -p ~/lab/branches-and-merging/conflicts

$ cd ~/lab/branches-and-merging/conflicts

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Post the rota'

$ git switch -c night-rota
Switched to a new branch 'night-rota'

$ printf 'Wednesday: Night Baker\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -a -m 'Put the night shift on Wednesday'

$ git switch main
Switched to branch 'main'

$ printf 'Wednesday: Day Baker\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Put the day shift on Wednesday'

$ git log --oneline --graph --all
* c7da777 Put the day shift on Wednesday
| * e262917 Put the night shift on Wednesday
|/  
* ab60521 Post the rota
```

Both branches changed the end of `rota.md`, differently, from the same starting point. Merge them.

```console runnable
$ git merge --no-edit night-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Automatic merge failed; fix conflicts and then commit the result.

$ git status
On branch main
You have unmerged paths.
  (fix conflicts and run "git commit")
  (use "git merge --abort" to abort the merge)

Unmerged paths:
  (use "git add <file>..." to mark resolution)
	both modified:   rota.md

no changes added to commit (use "git add" and/or "git commit -a")

$ git status --short
UU rota.md

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
<<<<<<< HEAD
Wednesday: Day Baker
=======
Wednesday: Night Baker
>>>>>>> night-rota
```

Three things happened and none of them was a commit.

`Auto-merging rota.md` says Git tried. `CONFLICT (content): Merge conflict in rota.md` names the file and the kind of conflict. `Automatic merge failed; fix conflicts and then commit the result.` is the instruction, and the command exits non-zero, which is how a script knows.

`git status` now has a section it does not normally have: **Unmerged paths**, with `both modified: rota.md` and two hints — fix and commit, or abort. `git status --short` writes the same thing as `UU`, two letters for *unmerged in the index and unmerged in the working tree*. And `rota.md` on disk holds both versions between markers: `<<<<<<< HEAD` opens the side you were on, `=======` divides, `>>>>>>> night-rota` closes the side you merged in and names where it came from.

## Three versions in the index

The markers in the file are a convenience. The real conflict is in the index, which during a merge can hold more than one version of a path.

```console runnable
$ git ls-files -u
100644 7b34ed3a40cf1f60259011e31e6cf7aabce4576c 1	rota.md
100644 61c06254517030f606cafdb5afac11e9dd2e91aa 2	rota.md
100644 6befbca9142d358e3fd7a2d3fdaaeff8259a7905 3	rota.md

$ git show :1:rota.md
Monday: Day Baker
Tuesday: Day Baker

$ git show :2:rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker

$ git show :3:rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Night Baker

$ git diff --name-only --diff-filter=U
rota.md

$ git diff
diff --cc rota.md
index 61c0625,6befbca..0000000
--- a/rota.md
+++ b/rota.md
@@@ -1,3 -1,3 +1,7 @@@
  Monday: Day Baker
  Tuesday: Day Baker
++<<<<<<< HEAD
 +Wednesday: Day Baker
++=======
+ Wednesday: Night Baker
++>>>>>>> night-rota

$ git diff --ours
* Unmerged path rota.md
diff --git a/rota.md b/rota.md
index 61c0625..b8503a3 100644
--- a/rota.md
+++ b/rota.md
@@ -1,3 +1,7 @@
 Monday: Day Baker
 Tuesday: Day Baker
+<<<<<<< HEAD
 Wednesday: Day Baker
+=======
+Wednesday: Night Baker
+>>>>>>> night-rota

$ git diff --theirs
* Unmerged path rota.md
diff --git a/rota.md b/rota.md
index 6befbca..b8503a3 100644
--- a/rota.md
+++ b/rota.md
@@ -1,3 +1,7 @@
 Monday: Day Baker
 Tuesday: Day Baker
+<<<<<<< HEAD
+Wednesday: Day Baker
+=======
 Wednesday: Night Baker
+>>>>>>> night-rota

$ git log --merge --oneline
c7da777 Put the day shift on Wednesday
e262917 Put the night shift on Wednesday
```

`git ls-files -u` lists the **unmerged** index entries, and there are three of them for one path. The number in the third column is the **stage**: stage 1 is the merge base, the version both sides started from; stage 2 is *ours*, the commit the current branch was on; stage 3 is *theirs*, the commit being merged in. Each has its own blob hash, so each can be read.

`git show :1:rota.md`, `:2:` and `:3:` print them. That syntax is worth remembering — a colon, a stage number, a colon, a path — because it is the only way to see the base, and the base is usually what tells you which side actually changed something.

`git diff --name-only --diff-filter=U` lists the unmerged paths and nothing else, which is the form a script wants.

Plain `git diff` during a conflict prints a **combined diff**, marked `diff --cc`, with two columns of `+` and `-` instead of one: the first column compares against ours, the second against theirs. It is dense, and it shows the markers themselves because they are in the file. `--ours` and `--theirs` are the readable alternative: each compares the working tree against that one stage, so `git diff --ours` shows what resolving to theirs would change, and the other way round.

`git log --merge` is the last of the set. It lists the commits on either side that touched a conflicted file — here, exactly the two commits that wrote a Wednesday. When a conflict is a surprise, that is the command that explains it.

## Throwing it away

```console runnable
$ git merge --abort

$ git status --short

$ git log --oneline -1
c7da777 Put the day shift on Wednesday

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker

$ git rev-parse HEAD ORIG_HEAD
c7da777d1b90f079bf3612c3263ea03fb68110a8
c7da777d1b90f079bf3612c3263ea03fb68110a8
```

`git merge --abort` undoes the whole attempt: the index goes back to one version per path, the working tree goes back to the commit you were on, and `rota.md` holds your own Wednesday again. Nothing is left behind.

`ORIG_HEAD` is set by the merge before it starts, so it still points at the commit you were on. That is the safety net for the case where an abort is not enough — a merge that *succeeded* and should not have. `git reset --hard ORIG_HEAD` puts the branch back.

## Taking one side

Sometimes the answer is simply *theirs* or *ours* — the other side rewrote the file properly, or your own change was a mistake.

```console runnable
$ git merge --no-edit night-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Automatic merge failed; fix conflicts and then commit the result.

$ git checkout --ours rota.md
Updated 1 path from the index

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker

$ git checkout --theirs rota.md
Updated 1 path from the index

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Night Baker

$ git ls-files -u | wc -l
3

$ git checkout --merge rota.md
Recreated 1 merge conflict

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
<<<<<<< ours
Wednesday: Day Baker
=======
Wednesday: Night Baker
>>>>>>> theirs
```

`git checkout --ours rota.md` writes stage 2 into the working tree, `--theirs` writes stage 3, and both print `Updated 1 path from the index`. Neither of them resolves anything: `git ls-files -u` still has three entries, because the path is still unmerged in the index until you `git add` it.

`git checkout --merge rota.md` is the undo for a wrong pick: it runs the three-way merge again from the three stages and puts the markers back. Note the labels in the recreated file — `ours` and `theirs` rather than `HEAD` and the branch name, because this time the markers were written by `checkout` and not by the merge.

Two warnings about `--ours` and `--theirs`. They operate on whole files, not on hunks, so a file where both sides made several unrelated changes loses all of one side's work. And the words mean the opposite of what they mean during a rebase, where the branch being replayed is *theirs*; that trap belongs to the rebasing lesson, but it starts here.

## Resolving and finishing

```console runnable
$ printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker and Night Baker\n' > rota.md

$ git add rota.md

$ git status --short
M  rota.md

$ git ls-files -u

$ cat .git/MERGE_MSG
Merge branch 'night-rota'

# Conflicts:
#	rota.md

$ GIT_AUTHOR_DATE='2026-09-22T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T08:00:00+00:00' GIT_EDITOR=true git merge --continue
[main a83e303] Merge branch 'night-rota'

$ git show -s --format='%h %p %s' HEAD
a83e303 c7da777 e262917 Merge branch 'night-rota'

$ git log --oneline --graph
*   a83e303 Merge branch 'night-rota'
|\  
| * e262917 Put the night shift on Wednesday
* | c7da777 Put the day shift on Wednesday
|/  
* ab60521 Post the rota

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker and Night Baker

$ git status --short
```

Editing is the usual resolution: delete the markers and write what the file should say. Here neither side was right — both bakers are on Wednesday — which is the case no automatic rule could have found.

`git add rota.md` is what resolves the path. The three unmerged entries collapse into one ordinary staged entry, `git status --short` changes from `UU` to `M`, and `git ls-files -u` prints nothing. That empty output is the test for whether the merge is ready to finish.

The message is already written. Git put it in `.git/MERGE_MSG` when the merge started: the generated subject, and a commented list of the files that conflicted, which is a useful record of where a reviewer should look.

`git merge --continue` concludes the merge with that message. It takes no other arguments — it is `git commit` with the merge's message prepared — and run in a terminal it opens your editor so you can edit the message first. The transcript passes `GIT_EDITOR=true` so that nothing opens and the message is accepted as written; `git commit --no-edit` does the same thing, and `git commit -m '…'` replaces the message entirely.

The commit it makes is an ordinary merge commit with two parents. A conflict changes how you get there, not what you end up with.

## --abort is not --quit

```console runnable
$ git switch -c late-rota
Switched to a new branch 'late-rota'

$ printf 'Friday: Night Baker\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -a -m 'Add the Friday night'

$ git switch main
Switched to branch 'main'

$ printf 'Thursday: Day Baker\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Add Thursday'

$ git merge --no-edit late-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Automatic merge failed; fix conflicts and then commit the result.

$ git merge --quit

$ git status --short
UU rota.md

$ git ls-files -u
100644 6baceec4cfe955788f70181703d9ec953e704b5e 1	rota.md
100644 0a3a2271b456a87037a625d511355c2352278b67 2	rota.md
100644 bd913ca21213265cdcef4f9603aa76e02b73cd12 3	rota.md

$ git merge --abort
fatal: There is no merge to abort (MERGE_HEAD missing).

$ git reset --hard HEAD
HEAD is now at e4dbe6b Add Thursday

$ git status --short

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker and Night Baker
Thursday: Day Baker
```

`git merge --quit` is the option that reads like an abort and is not one. It clears the merge — `MERGE_HEAD` is gone, so Git no longer thinks a merge is in progress — and it leaves **the index and the working tree exactly as they are**. `git status --short` still says `UU`, `git ls-files -u` still has three stages, and now nothing will finish them: `git merge --abort` fails with `fatal: There is no merge to abort (MERGE_HEAD missing).`

`git reset --hard HEAD` is the way out, and it throws away everything uncommitted in the repository, not only the half-merged file. Use `--quit` when you have a reason to keep the conflicted index — digging a resolution out of it by hand, for instance — and `--abort` every other time.

## Resolving with a tool

A merge tool is a program that takes four files — the base, your side, their side and the file to write — and produces the resolution. Git does not have one of its own; `git mergetool` runs the one you configure and then marks the path resolved if it worked.

```console runnable
$ git config set --local mergetool.labmerge.cmd 'git merge-file -p --union "$LOCAL" "$BASE" "$REMOTE" > "$MERGED"'

$ git config set --local mergetool.labmerge.trustExitCode true

$ git config set --local mergetool.prompt false

$ git merge --no-edit late-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Automatic merge failed; fix conflicts and then commit the result.

$ git mergetool --tool=labmerge
Merging:
rota.md

Normal merge conflict for 'rota.md':
  {local}: modified file
  {remote}: modified file

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker and Night Baker
Thursday: Day Baker
Friday: Night Baker

$ git status --short
M  rota.md
?? rota.md.orig

$ ls
rota.md
rota.md.orig

$ git ls-files -u

$ GIT_AUTHOR_DATE='2026-09-24T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T08:00:00+00:00' git commit -q --no-edit

$ git show -s --format='%h %p %s' HEAD
15daecb e4dbe6b ad80c65 Merge branch 'late-rota'

$ git config set --local mergetool.keepBackup false

$ rm rota.md.orig

$ git status --short
```

Three settings define a tool. `mergetool.labmerge.cmd` is the command, written in terms of the four variables Git sets: `$BASE`, `$LOCAL`, `$REMOTE` and `$MERGED`. `trustExitCode` tells Git to believe the program's exit status rather than ask whether the merge went well. `mergetool.prompt false` stops Git asking before each file.

The command here is `git merge-file -p --union`, which is Git's own three-way file merge with one rule added: where the two sides conflict, keep both sides' lines and no markers. For a rota, where the two sides each added a shift, that is exactly the right answer — and `rota.md` comes out with both the Thursday and the Friday in it.

`git mergetool` prints what it is doing — `Normal merge conflict for 'rota.md'` and the state of each side — then stages the result. `git ls-files -u` is empty, so the path is resolved, and `git commit --no-edit` finishes the merge with the prepared message.

The file it leaves behind is the part people miss: `rota.md.orig`, the conflicted version with the markers, kept as a backup. It is untracked, so `git status` shows it as `??` and it will follow you around until you remove it. `mergetool.keepBackup false` turns that off for good.

Real tools are editors in three or four panes — `git mergetool --tool-help` lists the ones your installation can find, and `vimdiff` is there in this sandbox. The mechanism is the one above whichever you choose.

```console runnable
$ git log --oneline --graph --all
*   15daecb Merge branch 'late-rota'
|\  
| * ad80c65 Add the Friday night
* | e4dbe6b Add Thursday
|/  
*   a83e303 Merge branch 'night-rota'
|\  
| * e262917 Put the night shift on Wednesday
* | c7da777 Put the day shift on Wednesday
|/  
* ab60521 Post the rota

$ git rev-list --count HEAD
7

$ git rev-list --count --merges HEAD
2

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker and Night Baker
Thursday: Day Baker
Friday: Night Baker

$ git branch -v
  late-rota  ad80c65 Add the Friday night
* main       15daecb Merge branch 'late-rota'
  night-rota e262917 Put the night shift on Wednesday
```

Two conflicts, two merge commits, one file that holds everybody's shifts.

```quiz
id: conflicts-what-state
question: git merge printed `CONFLICT (content)` and exited non-zero. What is in the repository now?
options:
  - text: "A merge in progress: three versions of the file in the index, markers in the working tree, and no new commit"
    correct: true
  - "Nothing: a conflicted merge is refused the way --ff-only refuses a diverged merge"
  - "A merge commit containing the markers, which you amend after fixing the file"
  - "The other branch's version of the file, which you edit back if it is wrong"
explain: "A conflict is a state. MERGE_HEAD records what is being merged, the index holds stages 1, 2 and 3 for each conflicted path, and the commit is made only when you finish the merge."
```

```quiz
id: conflicts-stage-numbers
question: During a conflict, what does git show :1:rota.md print?
options:
  - text: "The merge base: the version both sides started from"
    correct: true
  - "The version on the current branch, the one called ours"
  - "The version being merged in, the one called theirs"
  - "The working-tree file with its conflict markers"
explain: "Stage 1 is the base, stage 2 is ours and stage 3 is theirs. The base is what tells you which side changed what, and it is not in the markers unless you ask for a diff3-style conflict."
```

```quiz
id: conflicts-what-resolves
question: You run git checkout --theirs rota.md and the file looks right. Is the conflict resolved?
options:
  - text: "No: the index still has three unmerged entries until git add marks the path resolved"
    correct: true
  - "Yes: --theirs resolves the path and stages it in one step"
  - "Yes, but only if trustExitCode is set"
  - "No: --theirs has to be followed by git merge --continue, which stages it"
explain: "git ls-files -u is the test. Taking a side only writes the working-tree file; git add is what collapses the three stages into one staged entry."
```

```quiz
id: conflicts-abort-vs-quit
question: What does git merge --quit leave behind that git merge --abort does not?
options:
  - text: "The conflicted index and working tree: it clears MERGE_HEAD only, so nothing can finish or abort the merge afterwards"
    correct: true
  - "The merge commit, without its second parent"
  - "Nothing: --quit is a synonym for --abort"
  - "The backup files a mergetool wrote"
explain: "--abort restores the index and working tree to the commit you were on. --quit ends the merge and leaves them alone, so git merge --abort then fails with MERGE_HEAD missing and git reset --hard is the way out."
```

```quiz
id: conflicts-mergetool-backup
question: After git mergetool, git status shows `?? rota.md.orig`. What is it?
options:
  - text: "A backup of the conflicted file, with the markers, kept by mergetool; mergetool.keepBackup false stops it being written"
    correct: true
  - "The stage 1 version of the file, written so the base can be read"
  - "A file the tool failed to merge, which must be resolved separately"
  - "The resolution, which has to be moved over the original by hand"
explain: "mergetool keeps the pre-resolution file as <path>.orig. It is untracked, so it follows you around; remove it, or set mergetool.keepBackup to false."
```

```mistakes
- mistake: "Treating a conflict as a failed command to be retried."
  fix: "Nothing will change on a retry: the repository is in a merge, and the ways out are resolving, --abort or --quit."
- mistake: "Committing a file that still has conflict markers in it."
  fix: "Git will let you. Search the file for the marker lines before git add, and remember that git ls-files -u being empty only means the path is staged, not that it makes sense."
- mistake: "Looking for the merge base in the conflict markers."
  fix: "The default style shows only the two sides. git show :1:<path> prints the base, which is usually the version that settles the argument."
- mistake: "Expecting git checkout --ours to resolve the path."
  fix: "It writes a file; git add resolves the path. Check with git ls-files -u, which prints nothing when everything is resolved."
- mistake: "Using --ours or --theirs on a file where both sides made several changes."
  fix: "They take the whole file, so one side's unrelated work goes with it. Edit the file, or use a tool that works hunk by hunk."
- mistake: "Reaching for git merge --quit to cancel a merge."
  fix: "That leaves the conflicted index with no merge to finish. --abort is the cancel; --quit is for the rare case where you want to keep the mess."
- mistake: "Passing a message option to git merge --continue."
  fix: "It takes no arguments. Use git commit --no-edit to accept the prepared message, or git commit -m to replace it."
- mistake: "Leaving .orig files in the tree after using a mergetool."
  fix: "They are untracked, so they survive every commit and show up in every status. Remove them, or set mergetool.keepBackup false."
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own copy of a rota with two branches that both wrote a Wednesday, with the same fixed dates, so every hash below is the one you will see. No merge has been started: starting it is part of the work.

```task
id: conflicts-read-the-stages
title: Read the three stages, then throw the merge away
goal: |
  The button below creates `~/lab/branches-and-merging/stages/`: `main` and `night-rota` have both added a Wednesday line to `rota.md`.

  Start the merge of `night-rota`, which will conflict, and record what the index holds. Write four files in the repository:

  - `base.txt` — the version both sides started from
  - `ours.txt` — the version on `main`
  - `theirs.txt` — the version on `night-rota`
  - `unmerged.txt` — the paths that are unmerged, one per line, from the diff option that lists them

  Then abandon the merge, so the repository is back on `main` with a clean tree.
setup: |
  CONFLICT_DIR=/home/learner/lab/branches-and-merging/stages
  @include shared/conflict-start.sh
hints:
  - 'git show :1:<path>, :2: and :3: print the base, ours and theirs.'
  - 'git diff --name-only --diff-filter=U lists the unmerged paths.'
  - 'git merge --abort undoes the whole attempt.'
checks:
  - name: The three stages were read out of the index
    run: cd /home/learner/lab/branches-and-merging/stages && cat base.txt && echo ---- && cat ours.txt && echo ---- && cat theirs.txt
    expect: |
      Monday: Day Baker
      Tuesday: Day Baker
      ----
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker
      ----
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Night Baker
  - name: unmerged.txt names the conflicted path
    run: cd /home/learner/lab/branches-and-merging/stages && cat unmerged.txt
    expect: |
      rota.md
  - name: The merge was abandoned and main is where it was
    run: cd /home/learner/lab/branches-and-merging/stages && ls -1 base.txt ours.txt theirs.txt unmerged.txt && git rev-parse HEAD && git rev-list --count HEAD && git status --short --untracked-files=no
    expect: |
      base.txt
      ours.txt
      theirs.txt
      unmerged.txt
      c7da777d1b90f079bf3612c3263ea03fb68110a8
      2
solution: |
  cd /home/learner/lab/branches-and-merging/stages
  git merge --no-edit night-rota
  git ls-files -u
  git show :1:rota.md > base.txt
  git show :2:rota.md > ours.txt
  git show :3:rota.md > theirs.txt
  git diff --name-only --diff-filter=U > unmerged.txt
  git merge --abort
  git status --short
```

```task
id: conflicts-pick-a-side
title: Resolve by taking the other side
goal: |
  In `~/lab/branches-and-merging/side/`, merge `night-rota` into `main` and resolve the conflict by keeping **the version from the branch you are merging in**, with the checkout option that writes that side.

  Finish the merge, keeping the message Git generated.
setup: |
  CONFLICT_DIR=/home/learner/lab/branches-and-merging/side
  @include shared/conflict-start.sh
hints:
  - 'git checkout --theirs <path> writes stage 3 into the working tree.'
  - 'It does not resolve the path: git add does.'
  - 'git merge --continue finishes the merge and opens an editor on the prepared message; git commit --no-edit takes it as it is.'
checks:
  - name: The file holds the branch's version
    run: cd /home/learner/lab/branches-and-merging/side && cat rota.md
    expect: |
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Night Baker
  - name: The merge commit has the generated message and both parents
    run: cd /home/learner/lab/branches-and-merging/side && git show -s --format='%s' HEAD && git rev-parse HEAD^1 HEAD^2
    expect: |
      Merge branch 'night-rota'
      c7da777d1b90f079bf3612c3263ea03fb68110a8
      e262917df80ccbbf5462eff815118635c4c343ce
  - name: Nothing is left unmerged
    run: cd /home/learner/lab/branches-and-merging/side && git ls-files -u && git rev-list --count --merges HEAD && git status --short --untracked-files=no
    expect: |
      1
solution: |
  cd /home/learner/lab/branches-and-merging/side
  git merge --no-edit night-rota
  git checkout --theirs rota.md
  git add rota.md
  git ls-files -u
  git commit --no-edit
  git log --oneline --graph
```

```task
id: conflicts-resolve-by-hand
title: Resolve by writing the answer
goal: |
  In `~/lab/branches-and-merging/byhand/`, merge `night-rota` into `main`. Neither side is right: both shifts work on Wednesday.

  Resolve `rota.md` so that it reads exactly these three lines:

  - `Monday: Day Baker`
  - `Tuesday: Day Baker`
  - `Wednesday: Day Baker and Night Baker`

  Finish the merge with the message `Share Wednesday between the shifts`.
setup: |
  CONFLICT_DIR=/home/learner/lab/branches-and-merging/byhand
  @include shared/conflict-start.sh
hints:
  - 'Write the whole file with printf, or edit the markers out in the editor.'
  - 'git add is what marks the path resolved.'
  - 'git commit -m replaces the prepared message.'
checks:
  - name: The file holds the resolution and no markers
    run: cd /home/learner/lab/branches-and-merging/byhand && cat rota.md
    expect: |
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker and Night Baker
  - name: The merge commit carries the message and both parents
    run: cd /home/learner/lab/branches-and-merging/byhand && git show -s --format='%s' HEAD && git rev-parse HEAD^1 HEAD^2
    expect: |
      Share Wednesday between the shifts
      c7da777d1b90f079bf3612c3263ea03fb68110a8
      e262917df80ccbbf5462eff815118635c4c343ce
  - name: The committed file matches the working tree and nothing is unmerged
    run: cd /home/learner/lab/branches-and-merging/byhand && git show HEAD:rota.md && git ls-files -u && git status --short --untracked-files=no
    expect: |
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker and Night Baker
solution: |
  cd /home/learner/lab/branches-and-merging/byhand
  git merge --no-edit night-rota
  printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker and Night Baker\n' > rota.md
  git add rota.md
  git commit -q -m 'Share Wednesday between the shifts'
  git show -s --format='%h %p %s' HEAD
```

```task
id: conflicts-quit-then-tool
title: Quit a merge, then let a tool finish one
goal: |
  `~/lab/branches-and-merging/tooled/` has the same two branches, and a mergetool called `labmerge` already configured in it, which resolves a conflict by keeping the lines of both sides.

  Two halves:

  - start the merge, then end it with the option that leaves the index and working tree alone. Write `after-quit.txt` holding the number of unmerged index entries that are still there afterwards
  - get the repository back to a clean `main`, start the merge again, resolve it with `git mergetool --tool=labmerge`, and finish with the message Git generated. Remove the backup file the tool leaves behind

  When you are done, `rota.md` must hold both Wednesdays and the only files in the directory must be `after-quit.txt` and `rota.md`.
setup: |
  CONFLICT_DIR=/home/learner/lab/branches-and-merging/tooled
  CONFLICT_SHAPE=tooled
  @include shared/conflict-start.sh
hints:
  - 'git merge --quit ends the merge without touching the index; git ls-files -u | wc -l counts what is left.'
  - 'After a quit there is no merge to abort, so git reset --hard HEAD is the way back.'
  - 'The tool leaves <path>.orig next to the file.'
checks:
  - name: after-quit.txt records the stages the quit left behind
    run: cd /home/learner/lab/branches-and-merging/tooled && cat after-quit.txt
    expect: |
      3
  - name: The tool kept both sides' lines
    run: cd /home/learner/lab/branches-and-merging/tooled && git show HEAD:rota.md
    expect: |
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker
      Wednesday: Night Baker
  - name: The merge is finished and the backup is gone
    run: cd /home/learner/lab/branches-and-merging/tooled && git show -s --format='%s' HEAD && git rev-parse HEAD^2 && ls -1 && git status --short --untracked-files=no
    expect: |
      Merge branch 'night-rota'
      e262917df80ccbbf5462eff815118635c4c343ce
      after-quit.txt
      rota.md
solution: |
  cd /home/learner/lab/branches-and-merging/tooled
  git merge --no-edit night-rota
  git merge --quit
  git ls-files -u | wc -l > after-quit.txt
  git reset --hard HEAD
  git merge --no-edit night-rota
  git mergetool --tool=labmerge
  cat rota.md
  git commit --no-edit
  rm rota.md.orig
  git status --short
```
