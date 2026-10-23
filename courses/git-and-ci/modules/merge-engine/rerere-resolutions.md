---
id: rerere-resolutions
title: Reusing conflict resolutions
summary: "rerere is a tape recorder for conflict resolutions. With rerere.enabled on, every conflict Git hands you is saved as a preimage, and the way you resolved it is saved as a postimage. The next time the same conflict appears — the same text, in any branch, in a merge or a rebase — Git replays your resolution instead of asking again. git rerere status, remaining and diff show what it is holding, and git rerere forget throws away a resolution you got wrong."
minutes: 45
objectives:
  - "Turn on rerere.enabled and recognise the lines it adds to a merge"
  - "Read what rerere is holding with git rerere status, git rerere remaining and git rerere diff"
  - "Find the preimage and postimage in .git/rr-cache and explain what each one is"
  - "Watch a recorded resolution be replayed on a different branch that produces the same conflict"
  - "Throw away a wrong resolution with git rerere forget and record a better one"
  - "Let rerere.autoUpdate stage the replayed resolution, and know what that costs"
sources:
  - title: "git-rerere"
    url: https://git-scm.com/docs/git-rerere
  - title: "Pro Git, 7.9 Rerere"
    url: https://git-scm.com/book/en/v2/Git-Tools-Rerere
resources:
  - title: "git-config, rerere.autoUpdate and rerere.enabled"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-rerereautoUpdate
    kind: reference
    note: "The two settings, and the gc.rerereResolved and gc.rerereUnresolved expiry times that go with them."
---

## The same conflict, over and over

Some conflicts you resolve once. Others you resolve every week: a long-lived branch that keeps being rebased onto a moving trunk, a release branch that keeps taking the same cherry-picks from [[branches-and-merging]], a pair of teams who keep editing the same table. Each time, the conflict is the same text and the resolution is the same edit, and you do it again by hand.

`rerere` — **re**use **re**corded **re**solution — is Git's answer. It is off by default, it is per-repository or global, and it records nothing about your history: it is a side cache keyed by the conflict's own text.

```console runnable
$ mkdir -p ~/lab/merge-engine/rerere

$ cd ~/lab/merge-engine/rerere

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Post the rota'

$ git switch -q -c night-rota

$ printf 'Wednesday: Night Baker\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -a -m 'Put the night shift on Wednesday'

$ git switch main
Switched to branch 'main'

$ printf 'Wednesday: Day Baker\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Put the day shift on Wednesday'

$ git config get rerere.enabled; echo "exit $?"
exit 1

$ git config set --local rerere.enabled true

$ git merge --no-edit night-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Recorded preimage for 'rota.md'
Automatic merge failed; fix conflicts and then commit the result.

$ ls .git/rr-cache
edaea79b141b007c593ab7e2db92b9a2ef03b8d2

$ ls .git/rr-cache/*/
preimage

$ git rerere status
rota.md

$ git rerere remaining
rota.md

$ git rerere diff
--- a/rota.md
+++ b/rota.md
@@ -1,7 +1,7 @@
 Monday: Day Baker
 Tuesday: Day Baker
-<<<<<<<
+<<<<<<< HEAD
 Wednesday: Day Baker
 =======
 Wednesday: Night Baker
->>>>>>>
+>>>>>>> night-rota
```

`git config get rerere.enabled` prints nothing and exits 1, so it is off; `git config set --local rerere.enabled true` turns it on for this repository. The very next merge says something new: **`Recorded preimage for 'rota.md'`**. A directory has appeared under `.git/rr-cache`, named with a hash of the conflict, holding one file called `preimage` — the conflicted file as Git produced it, with the markers but without the branch names in them, because the names are not part of what makes the conflict the same conflict.

`git rerere status` lists the paths whose conflict has been recorded and is still waiting for you. `git rerere remaining` lists the paths you still have to deal with. Right now both say `rota.md`; they come apart later.

`git rerere diff` is the useful one: it shows the difference between the preimage and the file as it stands — what you have done to the conflict so far. Before you touch anything, that is just the markers getting their labels back.

## Recording a resolution

```console runnable
$ printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker and Night Baker\n' > rota.md

$ git rerere diff
--- a/rota.md
+++ b/rota.md
@@ -1,7 +1,3 @@
 Monday: Day Baker
 Tuesday: Day Baker
-<<<<<<<
-Wednesday: Day Baker
-=======
-Wednesday: Night Baker
->>>>>>>
+Wednesday: Day Baker and Night Baker

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' GIT_EDITOR=true git merge --continue
Recorded resolution for 'rota.md'.
[main 54fa268] Merge branch 'night-rota'

$ find .git/rr-cache -type f | sort
.git/rr-cache/edaea79b141b007c593ab7e2db92b9a2ef03b8d2/postimage
.git/rr-cache/edaea79b141b007c593ab7e2db92b9a2ef03b8d2/preimage

$ cat .git/rr-cache/*/preimage
Monday: Day Baker
Tuesday: Day Baker
<<<<<<<
Wednesday: Day Baker
=======
Wednesday: Night Baker
>>>>>>>

$ cat .git/rr-cache/*/postimage
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker and Night Baker

$ git log --oneline --graph -3
*   54fa268 Merge branch 'night-rota'
|\  
| * e262917 Put the night shift on Wednesday
* | c7da777 Put the day shift on Wednesday
|/  
```

Resolving the file by hand changes what `git rerere diff` says: now it is the markers coming out and one line going in, which is a readable statement of the resolution.

The resolution is recorded when the merge is **committed**, not when the file is staged: `git merge --continue` prints `Recorded resolution for 'rota.md'.` and a `postimage` file appears beside the preimage. The two files are the whole memory — this conflict, that answer — and `cat` on them shows exactly that.

Nothing about this is in the commit. `.git/rr-cache` sits beside the objects and refs that [[git-internals]] takes apart, local to the clone; it is not pushed, not fetched, and not in any tree.

## Replaying it

To show the replay, undo the merge and do it again.

```console runnable
$ git reset --hard HEAD~1
HEAD is now at c7da777 Put the day shift on Wednesday

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker

$ git merge --no-edit night-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Resolved 'rota.md' using previous resolution.
Automatic merge failed; fix conflicts and then commit the result.

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker and Night Baker

$ git status --short
UU rota.md

$ git ls-files -u
100644 7b34ed3a40cf1f60259011e31e6cf7aabce4576c 1	rota.md
100644 61c06254517030f606cafdb5afac11e9dd2e91aa 2	rota.md
100644 6befbca9142d358e3fd7a2d3fdaaeff8259a7905 3	rota.md

$ git rerere status

$ git rerere remaining

$ git diff
diff --cc rota.md
index 61c0625,6befbca..0000000
--- a/rota.md
+++ b/rota.md
@@@ -1,3 -1,3 +1,3 @@@
  Monday: Day Baker
  Tuesday: Day Baker
- Wednesday: Day Baker
 -Wednesday: Night Baker
++Wednesday: Day Baker and Night Baker

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-23T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T08:00:00+00:00' GIT_EDITOR=true git merge --continue
[main 6b32c46] Merge branch 'night-rota'
```

The second merge still conflicts — the branches have not changed — but the line is different: **`Resolved 'rota.md' using previous resolution.`** The working tree file already holds the answer from last time.

Now the two commands come apart. `git status --short` still says `UU` and `git ls-files -u` still lists three stages, because rerere wrote the file but did not stage it. `git rerere status` is empty, because there is no recorded conflict waiting for an answer. `git rerere remaining` is also empty, which is the one to use in a script: it means "nothing here needs a human". `git diff` shows the combined diff of the replayed resolution, which is your chance to check it before `git add`.

The merge is finished the ordinary way. This time no resolution is recorded, because it was not you who resolved it.

## The key is the conflict, not the branch

```console runnable
$ git reset --hard HEAD~1
HEAD is now at c7da777 Put the day shift on Wednesday

$ git switch -c late-rota $(git rev-list --max-parents=0 HEAD)
Switched to a new branch 'late-rota'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Night Baker\n' > rota.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Ask for the night shift again'

$ git switch main
Switched to branch 'main'

$ git log --oneline --graph --all
* 5df702e Ask for the night shift again
| * c7da777 Put the day shift on Wednesday
|/  
| * e262917 Put the night shift on Wednesday
|/  
* ab60521 Post the rota

$ git merge --no-edit late-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Resolved 'rota.md' using previous resolution.
Automatic merge failed; fix conflicts and then commit the result.

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker and Night Baker

$ git status --short
UU rota.md

$ find .git/rr-cache -type d | sort
.git/rr-cache
.git/rr-cache/edaea79b141b007c593ab7e2db92b9a2ef03b8d2

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-24T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T08:00:00+00:00' GIT_EDITOR=true git merge --continue
[main 26ebfef] Merge branch 'late-rota'
```

`late-rota` is a different branch, made from the root with its own commit, and it has never been merged before. The conflict it raises against `main` is the same text as the one before, so `find .git/rr-cache -type d` still shows **one** entry and the merge says `Resolved 'rota.md' using previous resolution.`

That is the whole design. rerere does not remember which branches conflicted, or when. It hashes the conflicted file — markers, context and all — and looks that up. The same disagreement in a different branch, a rebase, a cherry-pick or a revert all hit the same entry, which is exactly why it pays off on a branch that is rebased every day.

## Forgetting a resolution you regret

A recorded resolution is applied silently and for ever, which makes a wrong one worse than no recording at all.

```console runnable
$ git reset --hard HEAD~1
HEAD is now at c7da777 Put the day shift on Wednesday

$ git merge --no-edit late-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Resolved 'rota.md' using previous resolution.
Automatic merge failed; fix conflicts and then commit the result.

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker and Night Baker

$ git rerere forget rota.md
Updated preimage for 'rota.md'
Forgot resolution for 'rota.md'

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker and Night Baker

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

$ git rerere status
rota.md

$ printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker, Night Baker from nine\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-24T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T09:00:00+00:00' GIT_EDITOR=true git merge --continue
Recorded resolution for 'rota.md'.
[main 01020f9] Merge branch 'late-rota'

$ cat .git/rr-cache/*/postimage
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker, Night Baker from nine
```

`git rerere forget rota.md` drops the recorded resolution for the conflict at that path: `Forgot resolution for 'rota.md'`, and `Updated preimage` because it re-records the conflict as unresolved. Note what it does **not** do: the working tree still holds the resolution it just forgot. `git checkout --merge rota.md` is the other half — it recreates the conflict from the index stages, markers and all, so you can answer again from a blank page.

`git rerere status` lists the path once more, the new answer is written and staged, and committing records it. The postimage now holds the new text, and every later merge with this conflict gets the new answer.

`git rerere forget` needs the merge to be in progress, because it reads the conflict from the index. After the merge is committed it is too late to forget that way; you would have to reproduce the conflict first, which is what the reset and re-merge above are doing.

## Letting it stage the answer

```console runnable
$ git config set --local rerere.autoUpdate true

$ git reset --hard HEAD~1
HEAD is now at c7da777 Put the day shift on Wednesday

$ git merge --no-edit late-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Staged 'rota.md' using previous resolution.
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
M  rota.md

$ git ls-files -u

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Day Baker, Night Baker from nine

$ GIT_AUTHOR_DATE='2026-09-24T10:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T10:00:00+00:00' GIT_EDITOR=true git merge --continue
[main 6c826f3] Merge branch 'late-rota'

$ git log --oneline -1
6c826f3 Merge branch 'late-rota'
```

With `rerere.autoUpdate` on, a replayed resolution is staged for you: the line becomes `Staged 'rota.md' using previous resolution.`, `git status --short` says `M` rather than `UU`, and `git ls-files -u` is empty. The merge still stops — it still says `Automatic merge failed` and still waits for you to commit — but there is nothing left to do except look and commit.

It is a real convenience and a real risk. The resolution you are about to commit was decided by a past version of you, against code that has since changed, and with autoUpdate on there is no `UU` line to make you look at it. The middle road many people take is to leave `autoUpdate` off and run `git rerere remaining` to see whether anything is actually left.

## What is in the cache

```console runnable
$ find .git/rr-cache | sort
.git/rr-cache
.git/rr-cache/edaea79b141b007c593ab7e2db92b9a2ef03b8d2
.git/rr-cache/edaea79b141b007c593ab7e2db92b9a2ef03b8d2/postimage
.git/rr-cache/edaea79b141b007c593ab7e2db92b9a2ef03b8d2/preimage
.git/rr-cache/edaea79b141b007c593ab7e2db92b9a2ef03b8d2/thisimage

$ git rerere gc

$ find .git/rr-cache -type f | sort
.git/rr-cache/edaea79b141b007c593ab7e2db92b9a2ef03b8d2/postimage
.git/rr-cache/edaea79b141b007c593ab7e2db92b9a2ef03b8d2/preimage
.git/rr-cache/edaea79b141b007c593ab7e2db92b9a2ef03b8d2/thisimage

$ git config list --local | grep rerere
rerere.enabled=true
rerere.autoupdate=true

$ git status --short
```

Three files per conflict, once one has been replayed: `preimage` is the conflict, `postimage` is your answer, and `thisimage` is the working copy of the current attempt. `git rerere gc` prunes the cache — resolutions that have been used expire after 60 days and unresolved preimages after 15, which `gc.rerereResolved` and `gc.rerereUnresolved` change. Nothing is pruned here, because nothing is old.

`git config list --local` shows both settings in the repository's config, lowercased, as Git stores them. Turning rerere on globally is the usual choice once you trust it:

```sh
git config set --global rerere.enabled true
```

## What to remember

`rerere.enabled true` makes Git record every conflict it hands you as a preimage under `.git/rr-cache`, and the resolution you commit as a postimage. The key is the text of the conflict, so the same disagreement is recognised in any branch and in any operation — merge, rebase, cherry-pick, revert. A replay says `Resolved … using previous resolution` and leaves the path unmerged unless `rerere.autoUpdate` is on, in which case it says `Staged …`. `git rerere status` shows conflicts waiting for an answer, `git rerere remaining` shows paths that still need a human, and `git rerere diff` shows what you have done to the conflict so far. A wrong resolution is dropped with `git rerere forget <path>` while the merge is still in progress, followed by `git checkout --merge <path>` to get the markers back. None of it is pushed: the cache is yours alone.

```quiz
id: rerere-when-recorded
question: "With rerere.enabled on, when is a resolution recorded?"
options:
  - text: "When the merge is committed"
    correct: true
  - "As soon as you save the file without markers"
  - "When you run git add on the resolved path"
  - "When the next merge raises the same conflict"
explain: "Staging is not enough — the commit is what prints `Recorded resolution` and writes the postimage. Abandon the merge after staging and nothing is remembered."
```

```quiz
id: rerere-what-is-the-key
question: "You resolved a conflict on branch A. A completely different branch B now raises a conflict with exactly the same text. What happens?"
options:
  - text: "The resolution is replayed, because rerere is keyed on the conflict's text"
    correct: true
  - "Nothing: resolutions are recorded per branch pair"
  - "Nothing: resolutions only apply to rebases of the branch they were recorded on"
  - "Git asks whether to apply the resolution from branch A"
explain: "The cache directory is named after a hash of the conflicted file, with the branch names stripped out of the markers. Where the conflict came from is not part of the key."
```

```quiz
id: rerere-after-replay
question: "A merge printed `Resolved 'rota.md' using previous resolution.` What does git status show for that path?"
options:
  - text: "UU — the file holds the resolution but is still unmerged"
    correct: true
  - "Nothing: the path is resolved and staged"
  - "M — staged, as if you had run git add"
  - "AA — both sides added it"
explain: "rerere writes the working tree file and stops. Staging it is your job, unless rerere.autoUpdate is on, in which case the line says `Staged` and the status is `M`."
```

```quiz
id: rerere-forget-leftover
question: "You run git rerere forget rota.md in the middle of a merge. What is in the working tree afterwards?"
options:
  - text: "The resolution that was just forgotten — use git checkout --merge to get the conflict back"
    correct: true
  - "The conflict, with markers, recreated automatically"
  - "The merge base's version of the file"
  - "Nothing: the file is deleted along with the resolution"
explain: "Forgetting touches the cache and the index's record of the preimage, not your file. Recreating the conflicted file from the stages is a separate step."
```

```task
id: rerere-turn-it-on
title: Record a resolution and watch it replay
goal: |
  The button below creates `~/lab/merge-engine/record/`, where `main` and `night-rota` disagree about Wednesday. rerere is off.

  Turn rerere on **for this repository only**, merge `night-rota`, resolve `rota.md` so that Wednesday reads `Wednesday: Day Baker and Night Baker`, and commit the merge.

  Then undo the merge with `git reset --hard HEAD~1` and run exactly the same merge again, saving everything it prints — both streams — into `reused.txt`. Finish that merge too.

  You should end on one merge commit, with the rota resolved and `reused.txt` showing that Git did the work the second time.
setup: |
  RERERE_DIR=/home/learner/lab/merge-engine/record
  @include shared/rerere-start.sh
hints:
  - 'git config set --local rerere.enabled true turns it on for one repository.'
  - 'The resolution is recorded by the commit, so the first merge has to be committed before the second one can reuse it.'
  - 'Save both streams with: git merge --no-edit night-rota > reused.txt 2>&1'
checks:
  - name: rerere is on for this repository
    run: cd /home/learner/lab/merge-engine/record && git config get rerere.enabled
    expect: |
      true
  - name: The second merge reused the resolution
    run: cd /home/learner/lab/merge-engine/record && ls -1 reused.txt && grep -c 'using previous resolution' reused.txt
    expect: |
      reused.txt
      1
  - name: One merge commit, with the rota resolved
    run: cd /home/learner/lab/merge-engine/record && git rev-list --count --merges HEAD && cat rota.md && git status --short --untracked-files=no
    expect: |
      1
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker and Night Baker
solution: |
  cd /home/learner/lab/merge-engine/record
  git config set --local rerere.enabled true
  git merge --no-edit night-rota
  printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker and Night Baker\n' > rota.md
  git add rota.md
  git commit --no-edit
  git reset --hard HEAD~1
  git merge --no-edit night-rota > reused.txt 2>&1
  cat reused.txt
  git add rota.md
  git commit --no-edit
```

```task
id: rerere-reuse-elsewhere
title: Reuse a resolution on another branch
goal: |
  `~/lab/merge-engine/elsewhere/` already has rerere on and a resolution recorded from an earlier merge of `night-rota`. That merge has been undone; nothing is in progress.

  A second branch, `late-rota`, asks for the same change from the same starting point. Merge it into `main`, saving everything the merge prints into `merged.txt`, and finish the merge **without editing `rota.md` yourself**.

  The rota must end up reading `Wednesday: Day Baker and Night Baker`, and the cache must still hold exactly one conflict.
setup: |
  RERERE_DIR=/home/learner/lab/merge-engine/elsewhere
  RERERE_SHAPE=recorded
  @include shared/rerere-start.sh
hints:
  - 'Run the merge with its output redirected: git merge --no-edit late-rota > merged.txt 2>&1'
  - 'The file will already hold the answer; all that is left is to stage it and commit.'
  - 'find .git/rr-cache -mindepth 1 -maxdepth 1 -type d lists one directory per remembered conflict.'
checks:
  - name: The merge replayed the recorded resolution
    run: cd /home/learner/lab/merge-engine/elsewhere && ls -1 merged.txt && grep -c 'using previous resolution' merged.txt
    expect: |
      merged.txt
      1
  - name: The merge is committed with the remembered answer
    run: cd /home/learner/lab/merge-engine/elsewhere && git rev-list --count --merges HEAD && cat rota.md && git status --short --untracked-files=no
    expect: |
      1
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker and Night Baker
  - name: Still one conflict in the cache
    run: cd /home/learner/lab/merge-engine/elsewhere && git rev-list --count --merges HEAD && find .git/rr-cache -mindepth 1 -maxdepth 1 -type d | wc -l
    expect: |
      1
      1
solution: |
  cd /home/learner/lab/merge-engine/elsewhere
  git merge --no-edit late-rota > merged.txt 2>&1
  cat merged.txt
  cat rota.md
  git add rota.md
  git commit --no-edit
```

```task
id: rerere-forget-a-wrong-one
title: Throw away a bad resolution
goal: |
  `~/lab/merge-engine/regret/` has a resolution recorded from an earlier merge, and it is wrong: it resolves Wednesday to `Wednesday: nobody on duty`.

  Merge `night-rota` and watch that answer come back. Throw the recorded resolution away, get the conflict markers back, and resolve it properly as `Wednesday: Day Baker and Night Baker`. Commit the merge.

  When you are done the recorded resolution must be the new one, so that the next merge with this conflict gets the right answer.
setup: |
  RERERE_DIR=/home/learner/lab/merge-engine/regret
  RERERE_SHAPE=wrong
  @include shared/rerere-start.sh
hints:
  - 'git rerere forget <path> drops the resolution, but leaves your working tree as it is.'
  - 'git checkout --merge <path> rebuilds the conflicted file from the index stages.'
  - 'The new resolution is recorded when you commit the merge, not when you stage it.'
checks:
  - name: The merge holds the right answer
    run: cd /home/learner/lab/merge-engine/regret && git rev-list --count --merges HEAD && cat rota.md
    expect: |
      1
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker and Night Baker
  - name: The cache now remembers the right answer
    run: cd /home/learner/lab/merge-engine/regret && git rev-list --count --merges HEAD && cat .git/rr-cache/*/postimage
    expect: |
      1
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker and Night Baker
  - name: Nothing is left unmerged
    run: cd /home/learner/lab/merge-engine/regret && git rev-list --count --merges HEAD && git ls-files -u | wc -l && git status --short --untracked-files=no
    expect: |
      1
      0
solution: |
  cd /home/learner/lab/merge-engine/regret
  git merge --no-edit night-rota
  cat rota.md
  git rerere forget rota.md
  git checkout --merge rota.md
  printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker and Night Baker\n' > rota.md
  git add rota.md
  git commit --no-edit
  cat .git/rr-cache/*/postimage
```

```task
id: rerere-stage-it-for-me
title: Let rerere stage the answer
goal: |
  `~/lab/merge-engine/automatic/` has a resolution recorded, like the second task.

  Set this repository so that a replayed resolution is **staged** as well as written, then merge `night-rota` and commit it without ever running `git add`.

  Check as you go: after the merge, `git ls-files -u` should be empty and `git status --short` should show a staged modification rather than an unmerged path.
setup: |
  RERERE_DIR=/home/learner/lab/merge-engine/automatic
  RERERE_SHAPE=recorded
  @include shared/rerere-start.sh
hints:
  - 'The setting is rerere.autoUpdate, and --local keeps it to this repository.'
  - 'The merge still stops and still has to be committed; only the staging is done for you.'
  - 'git commit --no-edit finishes a merge with the message Git prepared.'
checks:
  - name: autoUpdate is set for this repository
    run: cd /home/learner/lab/merge-engine/automatic && git config get rerere.autoUpdate
    expect: |
      true
  - name: The merge is committed with the remembered answer
    run: cd /home/learner/lab/merge-engine/automatic && git rev-list --count --merges HEAD && cat rota.md
    expect: |
      1
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker and Night Baker
  - name: Nothing is left unmerged or unstaged
    run: cd /home/learner/lab/merge-engine/automatic && git rev-list --count --merges HEAD && git ls-files -u | wc -l && git status --short --untracked-files=no
    expect: |
      1
      0
solution: |
  cd /home/learner/lab/merge-engine/automatic
  git config set --local rerere.autoUpdate true
  git merge --no-edit night-rota
  git status --short
  git ls-files -u
  git commit --no-edit
```
