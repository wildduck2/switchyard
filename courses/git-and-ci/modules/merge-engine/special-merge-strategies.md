---
id: special-merge-strategies
title: Special merge strategies
summary: "Four strategies that are not ort, each for a job ort cannot do. ours records a branch as merged and throws its tree away, which is how you supersede a dead line of work. octopus merges three or more branches into one commit and refuses anything that needs a hand. resolve is the pre-2021 three-way merge, kept for the rare case and useful for seeing what rename detection buys you. subtree shifts one tree to sit under a directory of the other, which is how a vendored project is kept up to date."
minutes: 50
objectives:
  - "Record a branch as merged without taking any of its work, using git merge -s ours"
  - "Tell -s ours apart from -X ours, and explain what each leaves in the tree"
  - "Merge three branches into a single commit with more than two parents, and read the parents back"
  - "Explain when the octopus strategy refuses, and what it leaves behind when it fails"
  - "Run a merge with -s resolve and recognise its output and its limits, including renames"
  - "Import an unrelated branch under a prefix with an ours merge and git read-tree"
  - "Keep that imported tree up to date with git merge -s subtree and -X subtree=<path>"
sources:
  - title: "git-merge, Merge strategies"
    url: https://git-scm.com/docs/git-merge#_merge_strategies
  - title: "Pro Git, 7.11 Subtree Merging"
    url: https://git-scm.com/book/en/v2/Git-Tools-Advanced-Merging#_subtree_merge
  - title: "git-read-tree, Merging"
    url: https://git-scm.com/docs/git-read-tree#_merging
resources:
  - title: "git-merge, How to resolve conflicts"
    url: https://git-scm.com/docs/git-merge#_how_to_resolve_conflicts
    kind: reference
    note: "What each failed merge leaves in the index, which differs between the strategies here."
  - title: "git-subtree"
    url: https://git-scm.com/docs/git-subtree
    kind: reference
    note: "The contributed command built on the subtree strategy, with split and push as well as pull."
---

## Four strategies that are not ort

The last lesson was about tuning the strategy every ordinary merge uses. This one is about the four that are chosen by name, because each does something `ort` will not.

They are not interchangeable with it. `ours` throws a whole tree away. `octopus` makes a commit with more than two parents. `resolve` is the three-way merge Git used before `recursive`, which was itself replaced by `ort`. `subtree` shifts one side's tree so it lines up with a directory of the other. You will not reach for any of them in a week of ordinary work, and when you do need one, nothing else will do.

## Recording a branch as merged, and keeping none of it

Start with the one whose name causes the most trouble. A branch has been going its own way for a while, the work on it has been abandoned, and `main` has a different answer to the same problem. You want the branch to stop showing up as unmerged and you want none of its content.

```console runnable
$ mkdir -p ~/lab/merge-engine/supersede

$ cd ~/lab/merge-engine/supersede

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ git switch -c old-plan
Switched to a new branch 'old-plan'

$ printf 'Plan A: two ovens\nPlan A: one baker\n' > plan.md

$ git add plan.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Write plan A'

$ printf 'Plan A: three ovens\n' >> plan.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Add a third oven to plan A'

$ git switch main
Switched to branch 'main'

$ printf 'Plan B: one oven, two bakers\n' > plan.md

$ git add plan.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Write plan B'

$ git log --oneline --graph --all
* 7a5fd81 Write plan B
| * cdaccfa Add a third oven to plan A
| * da2fbe7 Write plan A
|/  
* f49d96f Start the yard book

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git merge -s ours --no-edit old-plan
Merge made by the 'ours' strategy.

$ cat plan.md
Plan B: one oven, two bakers

$ git diff HEAD^ HEAD --stat

$ git show -s --format='%h %p %s' HEAD
75206da 7a5fd81 cdaccfa Merge branch 'old-plan'

$ git log --oneline --graph
*   75206da Merge branch 'old-plan'
|\  
| * cdaccfa Add a third oven to plan A
| * da2fbe7 Write plan A
* | 7a5fd81 Write plan B
|/  
* f49d96f Start the yard book

$ git branch --merged main --format='%(refname:short)'
main
old-plan

$ git merge --no-edit old-plan
Already up to date.

$ git diff old-plan main -- plan.md
diff --git a/plan.md b/plan.md
index 29e57bb..09e9d88 100644
--- a/plan.md
+++ b/plan.md
@@ -1,3 +1 @@
-Plan A: two ovens
-Plan A: one baker
-Plan A: three ovens
+Plan B: one oven, two bakers
```

`git merge -s ours old-plan` printed one line — `Merge made by the 'ours' strategy.` — and no diffstat, because there is nothing to list. `plan.md` is still **Plan B**, and `git diff HEAD^ HEAD --stat` prints nothing at all: the merge commit's tree is byte for byte the tree of its first parent.

What did change is the graph. `%p` shows two parents, and the branch is now an ancestor of `main`, so `git branch --merged main` lists `old-plan` and a second `git merge old-plan` says `Already up to date.` The branch can be deleted with `git branch -d` and the history still records that it was considered and dropped.

The last command is the one to keep in mind. `git diff old-plan main` still shows the whole of plan A being removed — the work is not in `main`, and nothing about the merge pretends otherwise. The merge is a statement about the *history*, not about the content.

This is where the names collide. `-s ours` is the strategy and ignores the other tree completely. `-X ours`, from the previous lesson, is an option to `ort` and keeps everything from the other side that did not conflict. One line of difference in a command, and the opposite outcome. There is no `-s theirs`; if you want the other side's tree wholesale, you merge with `--no-commit` and then replace the tree yourself, or you merge the other way round.

## resolve: the old three-way merge

```console runnable
$ mkdir -p ~/lab/merge-engine/resolve

$ cd ~/lab/merge-engine/resolve

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'Rack oven\nPreheat to 230\n' > rack.md

$ printf 'The yard opens at five.\n' > yard.md

$ git add rack.md yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ git switch -c night-rota
Switched to a new branch 'night-rota'

$ printf 'Night crew: half load\n' >> rack.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -a -m 'Add the night crew note'

$ git switch main
Switched to branch 'main'

$ printf 'Deliveries leave at six.\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Note the delivery window'

$ git switch -c sweep
Switched to a new branch 'sweep'

$ printf 'Sweep at nine.\n' > sweep.md

$ git add sweep.md

$ GIT_AUTHOR_DATE='2026-09-22T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T08:00:00+00:00' git commit -q -m 'Add the sweep note'

$ git switch -c renamed main
Switched to a new branch 'renamed'

$ git mv rack.md rack-oven.md

$ GIT_AUTHOR_DATE='2026-09-22T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T09:00:00+00:00' git commit -q -m 'Rename the rack oven sheet'

$ git switch main
Switched to branch 'main'

$ git log --oneline --graph --all
* a8c8bd9 Rename the rack oven sheet
| * e6c1c5b Add the sweep note
|/  
* d56f16e Note the delivery window
| * ed9f3e3 Add the night crew note
|/  
* 682e098 Start the yard book

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git merge -s resolve --no-edit night-rota
Trying really trivial in-index merge...
Wonderful.
In-index merge
 rack.md | 1 +
 1 file changed, 1 insertion(+)

$ cat rack.md
Rack oven
Preheat to 230
Night crew: half load

$ git show -s --format='%h %p %s' HEAD
e1680ff d56f16e ed9f3e3 Merge branch 'night-rota'

$ git reset --hard HEAD~1
HEAD is now at d56f16e Note the delivery window

$ git merge -s resolve --no-edit night-rota sweep
Merge with strategy resolve failed.

$ git status --short

$ git switch renamed
Switched to branch 'renamed'

$ git merge --no-edit night-rota
Merge made by the 'ort' strategy.
 rack-oven.md | 1 +
 1 file changed, 1 insertion(+)

$ git reset --hard HEAD~1
HEAD is now at a8c8bd9 Rename the rack oven sheet

$ git merge -s resolve --no-edit night-rota
error: Merge requires file-level merging
Trying really trivial in-index merge...
Nope.
Trying simple merge.
Simple merge failed, trying Automatic merge.
ERROR: rack.md: Not handling case c8ee282997d1f6258e9aee3f10308874854c126e ->  -> 0b51a842a8bd848a96446394c5b08d2f1e61b40c
fatal: merge program failed
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
DU rack.md

$ git merge --abort

$ git switch main
Switched to branch 'main'
```

`-s resolve` on an ordinary pair of branches works, and its output is a running commentary: `Trying really trivial in-index merge...`, then `Wonderful.`, then `In-index merge`. That phrasing is twenty years old and is worth recognising, because when you see it you know a non-default strategy is in play — in a script, in a tool, or in somebody's alias.

The result is an ordinary merge commit with two parents, indistinguishable from an `ort` merge of the same pair.

Its limits are the point. Given three heads it does not try: `Merge with strategy resolve failed.`, exit status 2, and nothing left behind — `git status --short` is clean. And it does not detect renames. The last pair of merges makes that concrete: `main` renamed a file that the branch edited, `ort` merges the edit into the new name without comment, and `resolve` fails with `Not handling case` and leaves `DU rack.md` in the index, meaning deleted by us and modified by them.

That contrast is the best reason to run `resolve` at all. Rename detection is invisible when it works; running the strategy that does not have it shows you what it was doing.

## octopus: more than two parents

A merge commit may have any number of parents. The strategy that makes one is `octopus`, and it is the **default** when you name more than one branch.

```console runnable
$ mkdir -p ~/lab/merge-engine/topics

$ cd ~/lab/merge-engine/topics

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ git switch -c oven
Switched to a new branch 'oven'

$ printf 'Oven notes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the oven notes'

$ git switch -c rota main
Switched to a new branch 'rota'

$ printf 'Rota notes\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-21T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T08:00:00+00:00' git commit -q -m 'Add the rota notes'

$ git switch -c sweep main
Switched to a new branch 'sweep'

$ printf 'Sweep notes\n' > sweep.md

$ git add sweep.md

$ GIT_AUTHOR_DATE='2026-09-21T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T09:00:00+00:00' git commit -q -m 'Add the sweep notes'

$ git switch main
Switched to branch 'main'

$ git log --oneline --graph --all
* da90fd2 Add the sweep notes
| * 4ef184f Add the rota notes
|/  
| * 20775cf Add the oven notes
|/  
* f49d96f Start the yard book

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git merge --no-edit oven rota sweep
Fast-forwarding to: oven
Trying simple merge with rota
Trying simple merge with sweep
Merge made by the 'octopus' strategy.
 oven.md  | 1 +
 rota.md  | 1 +
 sweep.md | 1 +
 3 files changed, 3 insertions(+)
 create mode 100644 oven.md
 create mode 100644 rota.md
 create mode 100644 sweep.md

$ git show -s --format='%h %p %s' HEAD
796304d 20775cf 4ef184f da90fd2 Merge branches 'oven', 'rota' and 'sweep'

$ git log --oneline --graph
*-.   796304d Merge branches 'oven', 'rota' and 'sweep'
|\ \  
| | * da90fd2 Add the sweep notes
| * | 4ef184f Add the rota notes
| |/  
* / 20775cf Add the oven notes
|/  
* f49d96f Start the yard book

$ ls
oven.md
rota.md
sweep.md
yard.md

$ git reset --hard HEAD~1
HEAD is now at 20775cf Add the oven notes

$ git switch -c clash
Switched to a new branch 'clash'

$ printf 'Oven notes, rewritten\n' > oven.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -a -m 'Rewrite the oven notes'

$ git switch main
Switched to branch 'main'

$ printf 'Oven notes from main\n' > oven.md

$ GIT_AUTHOR_DATE='2026-09-23T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T08:00:00+00:00' git commit -q -a -m 'Change the oven notes on main'

$ git merge -s octopus --no-edit rota clash
Trying simple merge with rota
Trying simple merge with clash
Simple merge did not work, trying automatic merge.
Auto-merging oven.md
ERROR: content conflict in oven.md
fatal: merge program failed
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
UU oven.md
A  rota.md

$ git merge --abort

$ git status --short
```

`git merge oven rota sweep` printed the strategy's own commentary — `Fast-forwarding to: oven`, then `Trying simple merge with rota`, `Trying simple merge with sweep` — and made a single commit with three parents and the message `Merge branches 'oven', 'rota' and 'sweep'`. `git log --graph` draws it as one node with three lines coming into it. All three files arrive together.

The fast-forward on the first line explains the parent count. `main` had nothing of its own, so the octopus moved to `oven` first and merged the other two on top of it — three branches, three parents, not four. That is also why `git reset --hard HEAD~1` lands on `oven`'s commit rather than on the root. Had `main` carried a commit of its own, the merge would have had four parents instead.

Then the refusal. With a real conflict in the set — `main` and `clash` both rewrote `oven.md` — the octopus tries, fails, and says so: `Simple merge did not work, trying automatic merge.`, `ERROR: content conflict in oven.md`, `fatal: merge program failed`. Unlike `resolve`, it does leave the half-done merge in the index: `UU oven.md` alongside `A rota.md`, the same conflicted state [[branches-and-merging]] resolves by hand, so `git merge --abort` is needed to get back.

That is the strategy's whole design. An octopus merge is for bundling topic branches that do not interfere with each other — an integration branch built from five ready features, say. The moment one of them needs a decision, the right answer is to merge them one at a time, and the strategy tells you so instead of guessing.

## subtree: one project inside another

The last strategy is for a shape Git has no native support for: another project living in a subdirectory of yours, which you want to update from time to time. Submodules are the other answer to the same problem, and [[submodules-and-vendoring]] compares them properly; what follows is the merge side of it.

```console runnable
$ mkdir -p ~/lab/merge-engine/vendor

$ cd ~/lab/merge-engine/vendor

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ git switch --orphan recipes
Switched to a new branch 'recipes'

$ printf 'Sourdough: 20 hours\n' > sourdough.md

$ printf 'Rye: 14 hours\n' > rye.md

$ git add sourdough.md rye.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Write the first two recipes'

$ git switch main
Switched to branch 'main'

$ git log --oneline --all
40bda91 Write the first two recipes
f49d96f Start the yard book

$ git merge -s ours --no-commit --allow-unrelated-histories recipes
Automatic merge went well; stopped before committing as requested

$ git read-tree --prefix=recipes/ -u recipes

$ git status --short
A  recipes/rye.md
A  recipes/sourdough.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Bring the recipes in under recipes/'

$ git show -s --format='%h %p %s' HEAD
f35830e f49d96f 40bda91 Bring the recipes in under recipes/

$ ls recipes
rye.md
sourdough.md

$ git log --oneline --graph
*   f35830e Bring the recipes in under recipes/
|\  
| * 40bda91 Write the first two recipes
* f49d96f Start the yard book
```

The import is two commands and deserves reading twice.

`git merge -s ours --no-commit --allow-unrelated-histories recipes` records the branch as a parent and takes nothing from it — exactly the strategy from the start of this lesson, used for its graph effect. `--allow-unrelated-histories` is needed because the two sides share no commit; `--no-commit` leaves the merge staged so the next command can add to it.

`git read-tree --prefix=recipes/ -u recipes` then reads the branch's tree into the index under a prefix, and `-u` updates the working tree to match. `git status --short` shows the two recipes staged as additions under `recipes/`.

Committing the two together gives a merge commit whose tree has the recipes under a directory and whose second parent is the branch's tip. That second parent is the whole point: from now on there **is** a merge base, so updates can be merged normally.

## Keeping the subtree up to date

```console runnable
$ git switch recipes
Switched to branch 'recipes'

$ printf 'Baguette: 6 hours\n' > baguette.md

$ git add baguette.md

$ printf 'Rye: 16 hours\n' > rye.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -a -m 'Add the baguette and lengthen the rye'

$ git switch main
Switched to branch 'main'

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git merge -s subtree --no-edit recipes
Merge made by the 'subtree' strategy.
 recipes/baguette.md | 1 +
 recipes/rye.md      | 2 +-
 2 files changed, 2 insertions(+), 1 deletion(-)
 create mode 100644 recipes/baguette.md

$ ls recipes
baguette.md
rye.md
sourdough.md

$ cat recipes/rye.md
Rye: 16 hours

$ git log --oneline --graph
*   3322de3 Merge branch 'recipes'
|\  
| * ae350d7 Add the baguette and lengthen the rye
* | f35830e Bring the recipes in under recipes/
|\| 
| * 40bda91 Write the first two recipes
* f49d96f Start the yard book

$ git reset --hard HEAD~1
HEAD is now at f35830e Bring the recipes in under recipes/

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git merge -X subtree=recipes --no-edit recipes
Merge made by the 'ort' strategy.
 recipes/baguette.md | 1 +
 recipes/rye.md      | 2 +-
 2 files changed, 2 insertions(+), 1 deletion(-)
 create mode 100644 recipes/baguette.md

$ ls recipes
baguette.md
rye.md
sourdough.md

$ git reset --hard HEAD~1
HEAD is now at f35830e Bring the recipes in under recipes/

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git merge --no-edit recipes
Merge made by the 'ort' strategy.
 baguette.md    | 1 +
 recipes/rye.md | 2 +-
 2 files changed, 2 insertions(+), 1 deletion(-)
 create mode 100644 baguette.md

$ ls
baguette.md
recipes
yard.md

$ git reset --hard HEAD~1
HEAD is now at f35830e Bring the recipes in under recipes/

$ git status --short
```

The branch gained a file and changed one, both at its own root. `git merge -s subtree recipes` works out that the branch's tree matches the `recipes/` directory of ours, shifts it, and merges: `recipes/baguette.md` created, `recipes/rye.md` updated, nothing at the top level touched.

`-X subtree=recipes` does the same thing and is the better habit. It is an option to `ort`, so you keep rename detection and everything else `ort` does, and it states the path instead of letting Git guess it. The summary line says `Merge made by the 'ort' strategy.` where the first one said `subtree`.

The third merge shows what happens without either. Plain `git merge recipes` puts `baguette.md` at the **top level** of the repository — the branch's root is merged against our root, which is not where the project lives. It does update `recipes/rye.md`, because `ort`'s rename detection matched the two paths by content, which makes the result worse rather than better: half right, and wrong in a way that looks deliberate.

The contributed `git subtree` command wraps all of this, including splitting a directory back out into its own history. It is built on the strategy shown here.

## What to remember

`-s ours` makes a merge commit whose tree is ours and whose parents include theirs: the branch becomes merged, none of its work arrives, and that is a statement about history, not content — do not confuse it with `-X ours`. `octopus` is the default for more than one branch, makes one commit with many parents, and refuses anything needing a decision, leaving the index conflicted when it does. `resolve` is the old three-way merge, recognisable by its commentary, limited to two heads, and blind to renames, which makes it a good way to see what rename detection is worth. And `subtree` lines one tree up with a directory of the other — imported with an `ours` merge plus `git read-tree --prefix`, updated with `-X subtree=<path>`.

```quiz
id: special-ours-tree
question: "You run git merge -s ours old-branch on main. What does the resulting commit's tree contain?"
options:
  - text: "Exactly what main's tree contained before the merge"
    correct: true
  - "Main's tree plus any file old-branch added that main does not have"
  - "Old-branch's tree, since ours names the branch being merged"
  - "A tree with conflict markers in every file both sides changed"
explain: "The strategy does not look at the other tree at all. The only thing it takes from the other branch is the parent pointer, which is what makes the branch count as merged."
```

```quiz
id: special-octopus-default
question: "git merge oven rota sweep names three branches and no strategy. Which strategy runs?"
options:
  - text: "octopus, which is the default whenever more than one branch is named"
    correct: true
  - "ort, which merges them one after another"
  - "resolve, because ort only handles two heads"
  - "None — git merge refuses more than one branch without -s"
explain: "ort can only resolve two heads. Naming more than one branch selects octopus automatically, and it makes a single commit with one parent per head it merged."
```

```quiz
id: special-resolve-rename
question: "main renamed a file and a branch edited it under the old name. git merge -s resolve fails where the default merge succeeds. Why?"
options:
  - text: "resolve does not detect renames, so it sees a deleted path and a modified one"
    correct: true
  - "resolve refuses any merge where the two sides touched the same file"
  - "resolve cannot merge when the merge base has more than one commit"
  - "resolve requires the rename to be staged with git mv on both sides"
explain: "Nothing in a commit records a rename. ort searches for one by comparing contents; resolve has no such search, so the two paths are unrelated to it."
```

```quiz
id: special-subtree-import
question: "Why is the first step of a subtree import a merge with -s ours rather than git read-tree alone?"
options:
  - text: "It records the imported branch as a parent, so later merges have a merge base"
    correct: true
  - "It is the only way to get --allow-unrelated-histories accepted"
  - "read-tree cannot write to the working tree without a merge in progress"
  - "It makes the imported files appear under the prefix"
explain: "read-tree --prefix puts the files in the right place but records nothing about where they came from. The ours merge supplies the second parent, which is what makes the next update a three-way merge instead of an unrelated one."
```

```task
id: special-supersede-a-branch
title: Supersede an abandoned branch
goal: |
  The button below creates `~/lab/merge-engine/plans/`, where `main` wrote plan B and `old-plan` carried on with plan A.

  Plan A is not going to happen. Record `old-plan` as merged into `main` so that it stops counting as unmerged work — without a single line of plan A arriving in `plan.md`.

  Leave the merge committed, with the message Git writes by default.
setup: |
  SPECIAL_DIR=/home/learner/lab/merge-engine/plans
  @include shared/special-start.sh
hints:
  - 'One of the named strategies takes the other branch as a parent and ignores its tree.'
  - 'It is a strategy, chosen with -s, not a strategy option chosen with -X.'
  - 'Add --no-edit so the merge does not open an editor for the message.'
checks:
  - name: The file still holds plan B alone
    run: cd /home/learner/lab/merge-engine/plans && git rev-list --count --merges HEAD && cat plan.md
    expect: |
      1
      Plan B: one oven, two bakers
  - name: The merge commit changed nothing at all
    run: cd /home/learner/lab/merge-engine/plans && git log --format='%s' -1 && git diff HEAD^ HEAD --stat && git status --short --untracked-files=no
    expect: |
      Merge branch 'old-plan'
  - name: The branch now counts as merged
    run: cd /home/learner/lab/merge-engine/plans && git branch --merged main --format='%(refname:short)'
    expect: |
      main
      old-plan
solution: |
  cd /home/learner/lab/merge-engine/plans
  git merge -s ours --no-edit old-plan
  cat plan.md
  git branch --merged main --format='%(refname:short)'
```

```task
id: special-octopus-in-one-commit
title: Bundle three topics into one commit
goal: |
  In `~/lab/merge-engine/bundle/` there are three branches off the same commit — `oven`, `rota` and `sweep` — each adding one file, none of them conflicting.

  Bring all three into `main` with a **single** merge commit, so that one commit carries all three branches and all three files are in the tree. Do not merge them one at a time.
setup: |
  SPECIAL_DIR=/home/learner/lab/merge-engine/bundle
  SPECIAL_SHAPE=topics
  @include shared/special-start.sh
hints:
  - 'git merge takes more than one branch name, and picks the right strategy itself when you give it several.'
  - 'The commit message Git writes names all three branches.'
  - "git show -s --format='%p' HEAD prints a commit's parents, so you can count them."
checks:
  - name: One merge commit with three parents
    run: cd /home/learner/lab/merge-engine/bundle && git rev-list --count --merges HEAD && git show -s --format='%p' HEAD | wc -w
    expect: |
      1
      3
  - name: The message names all three branches
    run: cd /home/learner/lab/merge-engine/bundle && git log --format='%s' -1
    expect: |
      Merge branches 'oven', 'rota' and 'sweep'
  - name: All three files arrived and the tree is clean
    run: cd /home/learner/lab/merge-engine/bundle && git rev-list --count --merges HEAD && git ls-files && git status --short --untracked-files=no
    expect: |
      1
      oven.md
      rota.md
      sweep.md
      yard.md
solution: |
  cd /home/learner/lab/merge-engine/bundle
  git merge --no-edit oven rota sweep
  git show -s --format='%p' HEAD
  ls
```

```task
id: special-resolve-cannot-see-a-rename
title: Show what rename detection is worth
goal: |
  In `~/lab/merge-engine/limits/`, `main` renamed `rack.md` to `rack-oven.md` and `night-rota` added a line to it under the old name.

  First try the merge with the `resolve` strategy. It will fail. Record its exit status, and nothing else, in `resolve.txt`, then clean up so that no merge is in progress.

  Then merge `night-rota` with the default strategy and leave that merge committed. The night crew line must end up in `rack-oven.md`.
setup: |
  SPECIAL_DIR=/home/learner/lab/merge-engine/limits
  SPECIAL_SHAPE=renamed
  @include shared/special-start.sh
hints:
  - 'Send the failing merge to /dev/null and write $? on the next command, before anything else resets it.'
  - 'git merge --abort is what clears a merge that stopped half way.'
  - 'The default strategy needs no -s at all.'
checks:
  - name: resolve.txt holds the failing exit status
    run: cd /home/learner/lab/merge-engine/limits && cat resolve.txt
    expect: |
      1
  - name: The default merge put the night crew line in the renamed file
    run: cd /home/learner/lab/merge-engine/limits && git rev-list --count --merges HEAD && cat rack-oven.md
    expect: |
      1
      Rack oven
      Preheat to 230
      Night crew: half load
  - name: Nothing is left half merged and the old name is gone
    run: cd /home/learner/lab/merge-engine/limits && ls -1 resolve.txt && git ls-files && git status --short --untracked-files=no
    expect: |
      resolve.txt
      rack-oven.md
      yard.md
solution: |
  cd /home/learner/lab/merge-engine/limits
  git merge -s resolve --no-edit night-rota > /dev/null 2>&1
  echo $? > resolve.txt
  git merge --abort
  git merge --no-edit night-rota
  cat rack-oven.md
```

```task
id: special-subtree-update
title: Update a vendored project in place
goal: |
  In `~/lab/merge-engine/vendored/`, an unrelated `recipes` branch has already been imported under `recipes/`, and it has since gained a commit: a new baguette sheet and a longer rye time.

  Merge that commit into `main` so the new file lands at `recipes/baguette.md` and `recipes/rye.md` is updated. Nothing new may appear at the top level of the repository.
setup: |
  SPECIAL_DIR=/home/learner/lab/merge-engine/vendored
  SPECIAL_SHAPE=vendored
  @include shared/special-start.sh
hints:
  - 'A plain merge would put the branch root against your root, which is the wrong place.'
  - '-X subtree=<path> tells ort which directory of ours the branch tree lines up with.'
  - 'git merge -s subtree guesses the same path; naming it is the safer habit.'
checks:
  - name: The recipes directory has all three sheets
    run: cd /home/learner/lab/merge-engine/vendored && git rev-list --count --merges HEAD && ls recipes
    expect: |
      2
      baguette.md
      rye.md
      sourdough.md
  - name: The rye time came across
    run: cd /home/learner/lab/merge-engine/vendored && git rev-list --count --merges HEAD && cat recipes/rye.md
    expect: |
      2
      Rye: 16 hours
  - name: Nothing landed at the top level
    run: cd /home/learner/lab/merge-engine/vendored && git ls-files && git status --short --untracked-files=no
    expect: |
      recipes/baguette.md
      recipes/rye.md
      recipes/sourdough.md
      yard.md
solution: |
  cd /home/learner/lab/merge-engine/vendored
  git merge -X subtree=recipes --no-edit recipes
  ls recipes
  cat recipes/rye.md
```
