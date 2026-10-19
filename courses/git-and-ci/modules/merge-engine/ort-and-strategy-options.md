---
id: ort-and-strategy-options
title: ort and strategy options
summary: "ort is the strategy every ordinary merge uses, and -X is how you tune it without touching the result by hand. -Xours and -Xtheirs decide conflicting hunks automatically and are not the same thing as the ours strategy. -Xfind-renames moves the threshold Git uses to recognise a renamed file, -Xno-renames turns the search off, and -Xrenormalize makes a merge survive a line-ending change. recursive is now only another name for ort."
minutes: 50
objectives:
  - "Explain what the ort strategy does and why it is the default for merging one branch"
  - "Resolve conflicting hunks automatically with git merge -X ours and -X theirs"
  - "Distinguish -X ours from the ours merge strategy, which ignores the other tree entirely"
  - "Name a strategy with -s, and explain that recursive is now a synonym for ort"
  - "Move the rename similarity threshold with -X find-renames and turn detection off with -X no-renames"
  - "Merge across a line-ending normalisation with -X renormalize and the merge.renormalize setting"
  - "Read the strategy line git merge prints and the conflicts it reports for each case"
sources:
  - title: "git-merge, Merge strategies"
    url: https://git-scm.com/docs/git-merge#_merge_strategies
  - title: "Pro Git, 7.8 Advanced Merging"
    url: https://git-scm.com/book/en/v2/Git-Tools-Advanced-Merging
  - title: "gitattributes, Merging branches with differing checkin/checkout attributes"
    url: https://git-scm.com/docs/gitattributes#_merging_branches_with_differing_checkin_checkout_attributes
resources:
  - title: "git-diff, --find-renames"
    url: https://git-scm.com/docs/git-diff#Documentation/git-diff.txt---find-renamesltngt
    kind: reference
    note: "The similarity index the merge's rename detection uses, and how the percentage is counted."
  - title: "git-config, merge.*"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-mergerenormalize
    kind: reference
    note: "merge.renormalize, merge.renames and the other settings that change a merge's defaults."
---

## The engine behind every merge

When you type `git merge night-rota`, Git does not merge anything itself. It hands the two commits and their merge base to a **strategy**, a self-contained piece of code whose job is to produce a tree. Since Git 2.34 the strategy for merging one branch into another has been **ort** — the name is an acronym for *Ostensibly Recursive's Twin*, because it was written to replace the strategy called `recursive`.

You have been using it all along: the line `Merge made by the 'ort' strategy.` in every successful merge says so. What this lesson is about is the second half of the mechanism — the `-X` options, which change how `ort` decides things it would otherwise have to ask you about.

Build a repository where one file conflicts and another does not. That combination is what makes the options worth telling apart.

```console runnable
$ mkdir -p ~/lab/merge-engine/favour

$ cd ~/lab/merge-engine/favour

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker\n' > rota.md

$ printf 'Deck oven: 40 minutes\n' > oven.md

$ git add rota.md oven.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Post the rota'

$ git switch -c night-rota
Switched to a new branch 'night-rota'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Night Baker\n' > rota.md

$ printf 'Rack oven: 25 minutes\n' >> oven.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -a -m 'Night shift on Wednesday'

$ git switch main
Switched to branch 'main'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Two Day Bakers\n' > rota.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Two day bakers on Wednesday'

$ git log --oneline --graph --all
* 6f81e86 Two day bakers on Wednesday
| * 090cfc1 Night shift on Wednesday
|/  
* 1787c55 Post the rota

$ git merge --no-edit night-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Automatic merge failed; fix conflicts and then commit the result.

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
<<<<<<< HEAD
Wednesday: Two Day Bakers
=======
Wednesday: Night Baker
>>>>>>> night-rota

$ git merge --abort
```

Both sides rewrote the Wednesday line, so `rota.md` conflicts. Only `night-rota` touched `oven.md`, so that file merges without a murmur. The plain merge stops on the first problem and leaves the conflict markers in place, which is where the last module left it.

## Letting one side win the conflicting hunks

`-X ours` tells `ort` that when a hunk conflicts, our version wins and the merge carries on.

```console runnable
$ git merge --no-edit -X ours night-rota
Auto-merging rota.md
Merge made by the 'ort' strategy.
 oven.md | 1 +
 1 file changed, 1 insertion(+)

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Two Day Bakers

$ cat oven.md
Deck oven: 40 minutes
Rack oven: 25 minutes

$ git show -s --format='%s' HEAD
Merge branch 'night-rota'

$ git reset --hard HEAD~1
HEAD is now at 6f81e86 Two day bakers on Wednesday

$ git merge --no-edit -X theirs night-rota
Auto-merging rota.md
Merge made by the 'ort' strategy.
 oven.md | 1 +
 rota.md | 2 +-
 2 files changed, 2 insertions(+), 1 deletion(-)

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Night Baker

$ cat oven.md
Deck oven: 40 minutes
Rack oven: 25 minutes

$ git reset --hard HEAD~1
HEAD is now at 6f81e86 Two day bakers on Wednesday

$ git merge --no-edit --strategy-option=ours night-rota
Auto-merging rota.md
Merge made by the 'ort' strategy.
 oven.md | 1 +
 1 file changed, 1 insertion(+)

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Two Day Bakers

$ git reset --hard HEAD~1
HEAD is now at 6f81e86 Two day bakers on Wednesday

$ git merge --no-edit -X ours -X theirs night-rota
Auto-merging rota.md
Merge made by the 'ort' strategy.
 oven.md | 1 +
 rota.md | 2 +-
 2 files changed, 2 insertions(+), 1 deletion(-)

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Night Baker

$ git reset --hard HEAD~1
HEAD is now at 6f81e86 Two day bakers on Wednesday
```

Look at what each merge produced, because this is the point of the whole section.

With `-X ours` the Wednesday line is ours, **Two Day Bakers** — and `oven.md` still has the `Rack oven` line the other branch added. The summary line says `1 file changed`, and the file that changed is `oven.md`. Our side won *the conflict*; it did not win the merge. Every change from the other branch that did not conflict is still there.

With `-X theirs` the Wednesday line is theirs, **Night Baker**, and `oven.md` is unchanged from the first merge because the other side's work was already in it. The summary now lists both files.

`--strategy-option=ours` is the long spelling of `-X ours`; the two are the same option. And if you pass both `-X ours` and `-X theirs`, the last one wins — there is no error, so a stray option in a script is silent.

The merge still produces an ordinary merge commit with the usual message, `Merge branch 'night-rota'`. Nothing in the commit records which option you used, so if the choice mattered, the place to say so is the message.

The name to be careful with is `ours`. There is a **merge strategy** called `ours` as well as a **strategy option** called `ours`, and they do completely different things. `-X ours` resolves conflicting hunks in our favour and keeps everything else from the other side. `-s ours` does not look at the other tree at all: the merge result is our tree, exactly as it was, and the other branch's work is recorded as merged without a single line of it arriving. That strategy is the subject of this module's next lesson. There is no `-s theirs` at all, which is why `-X theirs` cannot be confused with one.

## Naming the strategy

`-s` picks the strategy by name.

```console runnable
$ git merge -s ort --no-edit night-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Automatic merge failed; fix conflicts and then commit the result.

$ git merge --abort

$ git merge -s recursive -X theirs --no-edit night-rota
Auto-merging rota.md
Merge made by the 'recursive' strategy.
 oven.md | 1 +
 rota.md | 2 +-
 2 files changed, 2 insertions(+), 1 deletion(-)

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
Wednesday: Night Baker

$ git reset --hard HEAD~1
HEAD is now at 6f81e86 Two day bakers on Wednesday

$ git merge -s resolve --no-edit night-rota
error: Merge requires file-level merging
Trying really trivial in-index merge...
Nope.
Trying simple merge.
Simple merge failed, trying Automatic merge.
Auto-merging rota.md
ERROR: content conflict in rota.md
fatal: merge program failed
Automatic merge failed; fix conflicts and then commit the result.

$ git merge --abort

$ git merge -s nosuch --no-edit night-rota
Could not find merge strategy 'nosuch'.
Available strategies are: octopus ours recursive resolve subtree.

$ git merge -X diff-algorithm=patience --no-edit night-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Automatic merge failed; fix conflicts and then commit the result.

$ git merge --abort

$ git status --short
```

`-s ort` is what you get anyway, so it conflicts exactly as the plain merge did.

`-s recursive` is accepted, and the summary line says `Merge made by the 'recursive' strategy.` — but that name is now only a label. The old `recursive` implementation was an alternative until Git 2.49 and was redirected to mean `ort` in 2.50, so on any current Git the two names run the same code. A script that still says `-s recursive` is not doing anything different; it is just printing a different word.

`-s resolve` is a genuinely different strategy, and its output shows it: a different algorithm, a different set of messages, and `ERROR: content conflict in rota.md` where `ort` says `CONFLICT (content)`. It handles only two heads and does not detect renames at all. It is worth knowing that it exists, mostly so that its unfamiliar output does not surprise you.

The error for an unknown strategy lists the names Git recognises — `octopus ours recursive resolve subtree`. Note what is missing: `ort` is not in that list, although it is the default and `-s ort` works. The list is of the strategies implemented as separate programs, and the default is built in.

The last command shows that an option can be accepted without changing the outcome. `-X diff-algorithm=patience` chooses a different diff algorithm for the three-way merge; here both sides rewrote the same line, so no algorithm can avoid the conflict. `ort` already defaults to `diff-algorithm=histogram`, and `-X patience` and `-X histogram` are deprecated spellings of the same thing.

## Renames

Rename detection is the part of `ort` that catches people out. Git does not record a rename in a commit — it records that one path is gone and another has arrived — so every tool that wants to see a rename has to **guess** it by comparing contents. A merge has to guess too, and it guesses with a similarity threshold of **50%** by default.

Build a repository where one file was renamed untouched and another was renamed and rewritten at the same time.

```console runnable
$ mkdir -p ~/lab/merge-engine/renamed

$ cd ~/lab/merge-engine/renamed

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'Rack oven\nPreheat to 230\nLoad from the left\nSteam for 10 seconds\n' > rack.md

$ printf 'Deck oven\nPreheat to 250\nStone shelf\nLoad with the peel\nSteam for 15 seconds\nBake 40 minutes\nVent at 30 minutes\nCool on the rack\nWipe the glass\nLog the batch\n' > oven.md

$ git add rack.md oven.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Write up the ovens'

$ git switch -c night-rota
Switched to a new branch 'night-rota'

$ printf 'Night crew: half load\n' >> rack.md

$ sed -i 's/^Preheat to 250$/Preheat to 240 for the night bake/' oven.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -a -m 'Add the night crew notes'

$ git switch main
Switched to branch 'main'

$ git mv rack.md rack-oven.md

$ git mv oven.md deck-oven.md

$ printf 'Deck oven\nPreheat to 250\nStone shelf\nSlide the loaves in from the right\nSteam twice, 8 seconds each\nBake for 38 minutes\nTurn the trays at 20\nRest on the wire rack\nWipe the glass\nSign the batch sheet\n' > deck-oven.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Rename and rewrite the oven sheets'

$ git log --oneline --graph --all
* a0a0bbf Rename and rewrite the oven sheets
| * bca33c1 Add the night crew notes
|/  
* 3c5cc4f Write up the ovens

$ git diff --summary -M main~1 main
 create mode 100644 deck-oven.md
 delete mode 100644 oven.md
 rename rack.md => rack-oven.md (100%)

$ git diff --summary -M20% main~1 main
 rename oven.md => deck-oven.md (26%)
 rename rack.md => rack-oven.md (100%)
```

`git diff --summary` shows what the guess depends on. With the default threshold, `rack.md => rack-oven.md (100%)` is found — the content did not change at all — and the deck oven sheet is reported as a delete and a create, because `deck-oven.md` keeps only a quarter of the old file. Drop the threshold to 20% and the same pair is reported as `rename oven.md => deck-oven.md (26%)`. The rename did not change; only the question did.

## Finding renames, and not finding them

Now merge the branch, which edited both files under their old names.

```console runnable
$ git merge --no-edit night-rota
CONFLICT (modify/delete): oven.md deleted in HEAD and modified in night-rota.  Version night-rota of oven.md left in tree.
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
DU oven.md
M  rack-oven.md

$ git merge --abort

$ git merge --no-edit -X find-renames=20% night-rota
Auto-merging deck-oven.md
Merge made by the 'ort' strategy.
 deck-oven.md | 2 +-
 rack-oven.md | 1 +
 2 files changed, 2 insertions(+), 1 deletion(-)

$ cat deck-oven.md
Deck oven
Preheat to 240 for the night bake
Stone shelf
Slide the loaves in from the right
Steam twice, 8 seconds each
Bake for 38 minutes
Turn the trays at 20
Rest on the wire rack
Wipe the glass
Sign the batch sheet

$ cat rack-oven.md
Rack oven
Preheat to 230
Load from the left
Steam for 10 seconds
Night crew: half load

$ git reset --hard HEAD~1
HEAD is now at a0a0bbf Rename and rewrite the oven sheets

$ git merge --no-edit -X no-renames night-rota
CONFLICT (modify/delete): oven.md deleted in HEAD and modified in night-rota.  Version night-rota of oven.md left in tree.
CONFLICT (modify/delete): rack.md deleted in HEAD and modified in night-rota.  Version night-rota of rack.md left in tree.
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
DU oven.md
DU rack.md

$ git merge --abort
```

The plain merge finds the rack oven rename, so the night crew line lands in `rack-oven.md` without a word. It does not find the deck oven rename, so it reports `CONFLICT (modify/delete): oven.md deleted in HEAD and modified in night-rota` and leaves the branch's version of `oven.md` in the tree beside the renamed file. `git status --short` spells out the two different outcomes: `DU oven.md` — deleted by us, modified by them — and `M rack-oven.md`.

`-X find-renames=20%` lowers the threshold for this one merge. Now both renames are found, the branch's change to the second line is applied to `deck-oven.md`, and the merge completes. The file afterwards has main's rewritten middle and the branch's **Preheat to 240 for the night bake**, which is exactly what a human doing it by hand would have produced.

`-X no-renames` turns the search off entirely, and then even the 100% rename is missed: both files come back as modify/delete conflicts. The matching configuration variable is `merge.renames`, and `-X find-renames` and `-X no-renames` each override it for one command. `-X rename-threshold=<n>` is a deprecated synonym for `-X find-renames=<n>`.

Lowering the threshold is not free: the lower it goes, the more pairs of unrelated files Git will decide are the same file. 20% is a deliberate choice for a merge you are watching, not a setting to put in your configuration.

## Line endings that changed under you

The other option worth knowing is for a mess that happens once in a project's life and is miserable every time. Somebody adds a `.gitattributes` with `text=auto` and normalises the line endings of every file; everyone's branch is now a conflict in every line of every file they touched.

```console runnable
$ mkdir -p ~/lab/merge-engine/endings

$ cd ~/lab/merge-engine/endings

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'Open at five\r\nFirst bake at six\r\nShop opens at seven\r\n' > hours.txt

$ git add hours.txt

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Write down the hours'

$ git switch -c night-rota
Switched to a new branch 'night-rota'

$ printf 'Open at five\r\nFirst bake at six\r\nShop opens at seven\r\nLast bake at eight\r\n' > hours.txt

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -a -m 'Add the last bake'

$ git switch main
Switched to branch 'main'

$ printf '* text=auto\n' > .gitattributes

$ git add .gitattributes

$ git add --renormalize .

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Normalise the line endings'

$ git show --stat --oneline HEAD
658d27d Normalise the line endings
 .gitattributes | 1 +
 hours.txt      | 6 +++---
 2 files changed, 4 insertions(+), 3 deletions(-)

$ git cat-file -p main:hours.txt | sed -n l
Open at five$
First bake at six$
Shop opens at seven$

$ git cat-file -p night-rota:hours.txt | sed -n l
Open at five\r$
First bake at six\r$
Shop opens at seven\r$
Last bake at eight\r$
```

The repository starts with CRLF line endings committed as they stand — no `.gitattributes`, so Git stored the carriage returns. `night-rota` adds a line, still CRLF. Then `main` adds `* text=auto` and runs `git add --renormalize .`, which re-stages every file through the new attribute, converting the stored content to LF.

`sed -n l` is the quickest way to see the difference without trusting a terminal: it prints each line with a `$` at the end, and any control character as an escape. `main`'s version of the file ends each line at `$`; `night-rota`'s has a `\r` before it.

## Renormalising during the merge

```console runnable
$ git merge --no-edit night-rota
Auto-merging hours.txt
CONFLICT (content): Merge conflict in hours.txt
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
UU hours.txt

$ sed -n l hours.txt
<<<<<<< HEAD$
Open at five$
First bake at six$
Shop opens at seven$
=======$
Open at five\r$
First bake at six\r$
Shop opens at seven\r$
Last bake at eight\r$
>>>>>>> night-rota$

$ git merge --abort

$ git merge --no-edit -X renormalize night-rota
Auto-merging hours.txt
Merge made by the 'ort' strategy.
 hours.txt | 1 +
 1 file changed, 1 insertion(+)

$ sed -n l hours.txt
Open at five$
First bake at six$
Shop opens at seven$
Last bake at eight$

$ git cat-file -p HEAD:hours.txt | sed -n l
Open at five$
First bake at six$
Shop opens at seven$
Last bake at eight$

$ git reset --hard HEAD~1
HEAD is now at 658d27d Normalise the line endings

$ git -c merge.renormalize=true merge --no-edit night-rota
Auto-merging hours.txt
Merge made by the 'ort' strategy.
 hours.txt | 1 +
 1 file changed, 1 insertion(+)

$ git reset --hard HEAD~1
HEAD is now at 658d27d Normalise the line endings

$ git status --short
```

The plain merge is the disaster you would expect. Every line differs, because every line differs by one byte, so Git cannot merge a single one and the conflict covers the whole file — our three LF lines against their four CRLF lines, with no common ground in between.

`-X renormalize` fixes it in one word. It runs each of the three stages — base, ours, theirs — through a virtual check-out and check-in before comparing them, so all three arrive at the merge normalised, and the only real difference left is the line the branch added. The merge succeeds, the committed blob is LF throughout, and the working tree matches.

`merge.renormalize=true` is the same thing as a setting, which is what you turn on for the duration of such a migration; the demonstration above passes it with `git -c` for a single command. `-X no-renormalize` overrides the setting the other way.

## What to remember

`ort` is the strategy for merging one branch, and `-X` is how you tune it. `-X ours` and `-X theirs` decide conflicting hunks for you and leave every non-conflicting change from the other side in place, which is what separates `-X ours` from the `ours` strategy that ignores the other tree completely. `-s recursive` now runs `ort` and only prints a different name. `-X find-renames=<n>` moves the 50% threshold the rename guess uses, `-X no-renames` turns the guess off, and the difference shows up as a modify/delete conflict rather than a clean merge. `-X renormalize` runs all three stages through the attributes before comparing them, which is the difference between a one-line merge and a conflict in every line of the file.

```quiz
id: ort-x-ours
question: "You merge with git merge -X ours other-branch. What happens to a change on other-branch that does not conflict with anything?"
options:
  - text: "It is applied — only the conflicting hunks are decided in our favour"
    correct: true
  - "It is discarded, because ours means our tree wins"
  - "It is left in the working tree as an unstaged change"
  - "It causes the merge to stop so you can decide"
explain: "-X ours is a conflict resolution policy, not a tree replacement. The strategy that ignores the other tree entirely is -s ours, which is a different thing with a confusingly similar name."
```

```quiz
id: ort-recursive
question: "A script runs git merge -s recursive. On a current Git, what does that do?"
options:
  - text: "It runs ort — recursive has been a synonym for it since Git 2.50"
    correct: true
  - "It fails, because the recursive strategy was removed"
  - "It runs the old recursive implementation, which is still shipped"
  - "It falls back to resolve, which is the nearest remaining strategy"
explain: "The name still works and the summary line still says recursive, but the code behind it is ort. The old implementation was an alternative until 2.49."
```

```quiz
id: ort-no-renames
question: "A file was renamed on main and edited on the branch. You merge with -X no-renames. What do you get?"
options:
  - text: "A modify/delete conflict, because Git sees a deleted path and a modified one"
    correct: true
  - "A clean merge, because the rename is recorded in the commit"
  - "A content conflict inside the renamed file"
  - "An error, because no-renames cannot be used with a rename in the history"
explain: "Nothing in a commit says a file was renamed. Without the similarity search, the two paths are unrelated, and one side deleted a file the other side changed."
```

```quiz
id: ort-renormalize
question: "What does -X renormalize do before the three-way merge?"
options:
  - text: "It runs all three stages through a check-out and check-in, so the attributes apply to each equally"
    correct: true
  - "It converts the working tree to LF and leaves the index alone"
  - "It ignores whitespace differences while comparing the three stages"
  - "It re-reads .gitattributes from the merge base instead of from HEAD"
explain: "The point is that base, ours and theirs all arrive normalised, so a line-ending change stops looking like a change to every line."
```

```task
id: ort-keep-our-line
title: Keep our line, and the other side's file
goal: |
  The button below creates `~/lab/merge-engine/keep/`, where `main` and `night-rota` both rewrote the Wednesday line of `rota.md`, and only `night-rota` touched `oven.md`.

  Merge `night-rota` into `main` in a single command, with no conflict to resolve, so that:

  - the Wednesday line is the one `main` has, and
  - the line `night-rota` added to `oven.md` is in the result.

  Leave the merge committed, with the message Git writes by default.
setup: |
  STRATEGY_DIR=/home/learner/lab/merge-engine/keep
  @include shared/strategy-start.sh
hints:
  - 'A strategy option decides conflicting hunks without stopping; -X is how you pass one.'
  - 'The option named after our side keeps our version of a conflicting hunk and nothing else.'
  - 'Add --no-edit so the merge does not open an editor for the message.'
checks:
  - name: The merge was made with the default message
    run: cd /home/learner/lab/merge-engine/keep && git log --format='%s' -1
    expect: |
      Merge branch 'night-rota'
  - name: The Wednesday line is ours
    run: cd /home/learner/lab/merge-engine/keep && git rev-list --count --merges HEAD && cat rota.md
    expect: |
      1
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Two Day Bakers
  - name: The other side's oven line came across anyway
    run: cd /home/learner/lab/merge-engine/keep && git rev-list --count --merges HEAD && git status --short --untracked-files=no && cat oven.md
    expect: |
      1
      Deck oven: 40 minutes
      Rack oven: 25 minutes
solution: |
  cd /home/learner/lab/merge-engine/keep
  git merge --no-edit -X ours night-rota
  cat rota.md
  cat oven.md
```

```task
id: ort-compare-both-options
title: Compare the two options without keeping either merge
goal: |
  In `~/lab/merge-engine/compare/`, find out what each of the two conflict options would produce, and record both answers without leaving either merge behind.

  Write `ours.txt` with the contents `rota.md` has after a merge that favours our side, and `theirs.txt` with the contents it has after a merge that favours theirs.

  When you are finished the repository must be back where it started: `main` checked out, two commits, a clean tree and no merge commit.
setup: |
  STRATEGY_DIR=/home/learner/lab/merge-engine/compare
  @include shared/strategy-start.sh
hints:
  - 'Merge, copy the file, then undo the merge commit with git reset --hard HEAD~1, and do it again for the other option.'
  - 'A file you create yourself is untracked, so git reset --hard does not remove it.'
  - 'git log --format=%s afterwards should show the two original commits and nothing else.'
checks:
  - name: ours.txt holds the result of favouring our side
    run: cd /home/learner/lab/merge-engine/compare && cat ours.txt
    expect: |
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Two Day Bakers
  - name: theirs.txt holds the result of favouring theirs
    run: cd /home/learner/lab/merge-engine/compare && cat theirs.txt
    expect: |
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Night Baker
  - name: No merge was left behind and the tree is clean
    run: cd /home/learner/lab/merge-engine/compare && ls -1 ours.txt theirs.txt && git branch --show-current && git status --short --untracked-files=no && git log --format='%s'
    expect: |
      ours.txt
      theirs.txt
      main
      Two day bakers on Wednesday
      Post the rota
solution: |
  cd /home/learner/lab/merge-engine/compare
  git merge --no-edit -X ours night-rota
  cp rota.md ours.txt
  git reset --hard HEAD~1
  git merge --no-edit -X theirs night-rota
  cp rota.md theirs.txt
  git reset --hard HEAD~1
  git log --format='%s'
```

```task
id: ort-find-the-rename
title: Make the merge see the rename
goal: |
  The button below creates `~/lab/merge-engine/renames/`. On `main` both oven sheets were renamed, and one of them was rewritten at the same time; on `night-rota` both were edited under their old names.

  A plain merge loses the deck oven edit to a modify/delete conflict. Merge `night-rota` into `main` in a single command, with nothing to resolve, so that both branches' work ends up in the files under their new names. Leave the merge committed.

  Afterwards the repository must contain only the two new names.
setup: |
  STRATEGY_DIR=/home/learner/lab/merge-engine/renames
  STRATEGY_SHAPE=renamed
  @include shared/strategy-start.sh
hints:
  - 'git diff --summary -M20% main~1 main says how similar the rewritten file still is to the old one.'
  - 'The default similarity threshold for a merge is 50 per cent, and -X find-renames=<n>% moves it.'
  - 'Pick a threshold below the percentage the diff reported.'
checks:
  - name: The deck oven sheet has main's rewrite and the branch's second line
    run: cd /home/learner/lab/merge-engine/renames && git rev-list --count --merges HEAD && cat deck-oven.md
    expect: |
      1
      Deck oven
      Preheat to 240 for the night bake
      Stone shelf
      Slide the loaves in from the right
      Steam twice, 8 seconds each
      Bake for 38 minutes
      Turn the trays at 20
      Rest on the wire rack
      Wipe the glass
      Sign the batch sheet
  - name: The rack oven sheet kept the night crew note under its new name
    run: cd /home/learner/lab/merge-engine/renames && git rev-list --count --merges HEAD && cat rack-oven.md
    expect: |
      1
      Rack oven
      Preheat to 230
      Load from the left
      Steam for 10 seconds
      Night crew: half load
  - name: Nothing was left behind under the old names
    run: cd /home/learner/lab/merge-engine/renames && git rev-list --count --merges HEAD && git ls-files && git status --short --untracked-files=no
    expect: |
      1
      deck-oven.md
      rack-oven.md
solution: |
  cd /home/learner/lab/merge-engine/renames
  git diff --summary -M20% main~1 main
  git merge --no-edit -X find-renames=20% night-rota
  cat deck-oven.md
  cat rack-oven.md
```

```task
id: ort-merge-across-a-renormalisation
title: Merge across a line-ending change
goal: |
  In `~/lab/merge-engine/normalise/`, `main` has normalised `hours.txt` to LF under a `text=auto` attribute, while `night-rota` added a line to the file as it was, with CRLF endings.

  Merge `night-rota` into `main` in a single command, with no conflict to resolve and without editing the file yourself, so that the committed file has all four lines and LF endings throughout. Leave the merge committed.
setup: |
  STRATEGY_DIR=/home/learner/lab/merge-engine/normalise
  STRATEGY_SHAPE=endings
  @include shared/strategy-start.sh
hints:
  - 'sed -n l hours.txt prints each line with a $ at the end, and a \r before it when there is one.'
  - 'One strategy option re-runs the attributes over all three stages before they are compared.'
  - 'The same thing can be set as merge.renormalize, but one command only needs -X.'
checks:
  - name: The committed file has four lines and no carriage returns
    run: cd /home/learner/lab/merge-engine/normalise && git rev-list --count --merges HEAD && git cat-file -p HEAD:hours.txt | sed -n l
    expect: |
      1
      Open at five$
      First bake at six$
      Shop opens at seven$
      Last bake at eight$
  - name: The merge was made with the default message and a clean tree
    run: cd /home/learner/lab/merge-engine/normalise && git log --format='%s' -1 && git status --short --untracked-files=no && git ls-files
    expect: |
      Merge branch 'night-rota'
      .gitattributes
      hours.txt
  - name: The working tree matches what was committed
    run: cd /home/learner/lab/merge-engine/normalise && git rev-list --count --merges HEAD && sed -n l hours.txt
    expect: |
      1
      Open at five$
      First bake at six$
      Shop opens at seven$
      Last bake at eight$
solution: |
  cd /home/learner/lab/merge-engine/normalise
  sed -n l hours.txt
  git merge --no-edit -X renormalize night-rota
  sed -n l hours.txt
```
