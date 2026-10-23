---
id: rebase-merges-and-refs
title: Rebasing branches with structure
summary: "A rebase replays commits one at a time, and two things get lost on the way: merge commits, which are not replayed at all, and the branch names that pointed into the middle of what you replayed. --rebase-merges writes a todo list with label, reset and merge commands so the shape comes back, and --update-refs writes update-ref lines so the branch names come with it. Both are worth understanding as todo lists, because that is all they are."
minutes: 50
objectives:
  - "Show that a plain rebase drops merge commits and replays their side commits in a line"
  - "Read the label, reset and merge commands that git rebase --rebase-merges writes into the todo list"
  - "Rebuild a merge with git rebase -r and confirm the result still has two parents"
  - "Explain why branch names inside the replayed range are left behind, and what that costs"
  - "Move a stack of branches with git rebase --update-refs and read the update-ref lines"
  - "Combine both options, and set rebase.updateRefs so it does not have to be asked for"
sources:
  - title: "git-rebase, --rebase-merges"
    url: https://git-scm.com/docs/git-rebase#Documentation/git-rebase.txt---rebase-mergesltmodegt
  - title: "git-rebase, --update-refs"
    url: https://git-scm.com/docs/git-rebase#Documentation/git-rebase.txt---update-refs
resources:
  - title: "git-rebase, the todo list commands"
    url: https://git-scm.com/docs/git-rebase#_interactive_mode
    kind: reference
    note: "What label, reset, merge and update-ref mean when the sequencer runs them."
---

## Two things a rebase forgets

A rebase takes a range of commits and replays them, one at a time, onto a new base. That sentence has two silent consequences.

A merge commit is not a change; it is a junction of two lines of development. There is nothing to replay, so a plain rebase does not replay it: the commits that arrived through the merge are replayed in a line with the rest, and the junction is gone.

And a branch is only a name pointing at a commit. If a name points at a commit inside the range being replayed, the replay builds a new commit and the old name keeps pointing at the old one — so the branch is left behind on history nobody wants any more.

Both are fixable, and both fixes work by writing extra commands into the todo list. Build a history that has both problems.

```console runnable
$ mkdir -p ~/lab/rewriting-history/topo

$ cd ~/lab/rewriting-history/topo

$ git init -q -b main

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the oven list'

$ git switch -c topic
Switched to a new branch 'topic'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Add the rota'

$ git switch -c signs
Switched to a new branch 'signs'

$ printf 'Front: Open at five\n' > signs.md

$ git add signs.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Add the front sign'

$ printf 'Back: Deliveries only\n' >> signs.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Add the back sign'

$ git switch topic
Switched to branch 'topic'

$ printf 'Deliveries leave at six.\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q -a -m 'Note the delivery window'

$ GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' git merge -q --no-ff -m 'Merge the signs into the topic' signs

$ git switch main
Switched to branch 'main'

$ printf 'The counter opens at seven.\n' > hours.md

$ git add hours.md

$ GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' git commit -q -m 'Post the opening hours'

$ git log --oneline --graph --all
* f7867e9 Post the opening hours
| *   1842959 Merge the signs into the topic
| |\  
| | * 0d30fe9 Add the back sign
| | * 7633777 Add the front sign
| * | ffb410c Note the delivery window
| |/  
| * f85dd5e Add the rota
|/  
* 9a50de4 Add the oven list
* f49d96f Start the yard book
```

`topic` has a merge in it: it branched to `signs`, carried on with a delivery note, and merged the signs back. `main` has moved on since. The `signs` branch still points into the middle of `topic`.

## Flattening the merge

The examples below run `git rebase -i` with `GIT_SEQUENCE_EDITOR` set to `grep -v '^#'`, which prints the todo list without its comment block and leaves the file untouched, so the rebase then runs exactly the list you can see. Everything here works the same without `-i`; the list is shown because the list is the lesson.

```console runnable
$ git switch topic
Switched to branch 'topic'

$ GIT_SEQUENCE_EDITOR="grep -v '^#'" git rebase -i main topic
pick f85dd5e # Add the rota
pick ffb410c # Note the delivery window
pick 7633777 # Add the front sign
pick 0d30fe9 # Add the back sign

Successfully rebased and updated refs/heads/topic.

$ git log --oneline --graph --all
* 353d913 Add the back sign
* 4c96e74 Add the front sign
* 90ac117 Note the delivery window
* 0cceeac Add the rota
* f7867e9 Post the opening hours
| * 0d30fe9 Add the back sign
| * 7633777 Add the front sign
| * f85dd5e Add the rota
|/  
* 9a50de4 Add the oven list
* f49d96f Start the yard book

$ git log --oneline --merges topic

$ git branch -v
  main  f7867e9 Post the opening hours
  signs 0d30fe9 Add the back sign
* topic 353d913 Add the back sign
```

Four `pick` lines for four commits, and no mention of the merge. Afterwards `topic` is a straight line of four commits on `main`, `git log --merges` finds nothing, and the old commits are still on disk because `signs` still points at them — which is why the graph shows the whole original chain sitting beside the new one.

For a lot of work that is the right answer. A tidy linear topic is easier to review, and a merge that only existed because you pulled twice is worth losing.

## Putting it back

```console runnable
$ git reset --hard ORIG_HEAD
HEAD is now at 1842959 Merge the signs into the topic

$ git log --oneline --graph topic
*   1842959 Merge the signs into the topic
|\  
| * 0d30fe9 Add the back sign
| * 7633777 Add the front sign
* | ffb410c Note the delivery window
|/  
* f85dd5e Add the rota
* 9a50de4 Add the oven list
* f49d96f Start the yard book
```

## Replaying the shape

```console runnable
$ GIT_SEQUENCE_EDITOR="grep -v '^#'" git rebase -i -r main topic
label onto

reset onto
pick f85dd5e # Add the rota
label branch-point
pick 7633777 # Add the front sign
pick 0d30fe9 # Add the back sign
label signs

reset branch-point # Add the rota
pick ffb410c # Note the delivery window
merge -C 1842959 signs # Merge the signs into the topic

Successfully rebased and updated refs/heads/topic.

$ git log --oneline --graph --all
*   b049c96 Merge the signs into the topic
|\  
| * 257a6c6 Add the back sign
| * 7901b4f Add the front sign
* | 90ac117 Note the delivery window
|/  
* 0cceeac Add the rota
* f7867e9 Post the opening hours
| * 0d30fe9 Add the back sign
| * 7633777 Add the front sign
| * f85dd5e Add the rota
|/  
* 9a50de4 Add the oven list
* f49d96f Start the yard book

$ git show -s --format='%h %p %s' topic
b049c96 90ac117 257a6c6 Merge the signs into the topic

$ git branch -v
  main  f7867e9 Post the opening hours
  signs 0d30fe9 Add the back sign
* topic b049c96 Merge the signs into the topic
```

`-r` is `--rebase-merges`, and the todo list it writes uses four commands the flat one never needs:

- `label <name>` — remember the commit the sequencer is sitting on under that name. `label onto` at the top marks the new base.
- `reset <name>` — go back to a labelled point and carry on from there. This is how the todo list describes a branch.
- `merge -C <old-commit> <label>` — make a merge commit joining the current position to `<label>`, reusing the message and author of `<old-commit>`. A lowercase `-c` would open the message in your editor instead.
- `update-ref <ref>` — the one in the next section.

Read it top to bottom and it is the original shape in words: start at the new base, replay the rota, remember that point, replay the two signs commits, call that `signs`, go back to the remembered point, replay the delivery note, then merge `signs` into it.

`git show -s --format='%h %p %s'` prints the hash, the parents and the subject: two parents, so the junction really is a merge commit and not a flattening that happens to look right.

One caution. `-r` replays the *shape*, not the *resolution*. The merge is performed again, by the merge machinery, with whatever the two sides now say — so a merge whose conflicts you resolved by hand can conflict again, and you may have to resolve it again. Recording resolutions so they can be reused is what `rerere` is for, in [[merge-engine]].

## The branch that stayed behind

Look at `git branch -v` above: `signs` is still on `0d30fe9`, the old commit. The rebase built new signs commits inside the new topic, but nothing told it that a branch name was pointing into the range it was replaying.

```console runnable
$ git reset --hard ORIG_HEAD
HEAD is now at 1842959 Merge the signs into the topic

$ GIT_SEQUENCE_EDITOR="grep -v '^#'" git rebase -i -r --update-refs main topic
label onto

reset onto
pick f85dd5e # Add the rota
label branch-point
pick 7633777 # Add the front sign
pick 0d30fe9 # Add the back sign
update-ref refs/heads/signs

label signs

reset branch-point # Add the rota
pick ffb410c # Note the delivery window
merge -C 1842959 signs # Merge the signs into the topic

Successfully rebased and updated refs/heads/topic.
Updated the following refs with --update-refs:
	refs/heads/signs

$ git branch -v
  main  f7867e9 Post the opening hours
  signs 257a6c6 Add the back sign
* topic b049c96 Merge the signs into the topic

$ git log --oneline --graph --all
*   b049c96 Merge the signs into the topic
|\  
| * 257a6c6 Add the back sign
| * 7901b4f Add the front sign
* | 90ac117 Note the delivery window
|/  
* 0cceeac Add the rota
* f7867e9 Post the opening hours
* 9a50de4 Add the oven list
* f49d96f Start the yard book
```

`--update-refs` finds the branches that point inside the range and writes an `update-ref` line at each of those points. When the rebase finishes it moves them and says which ones it moved. `signs` now points at the rebuilt commit, the duplicate chain is unreachable, and the graph has one copy of everything.

## A stack of branches

The same problem shows up without any merges at all, and in a much more common shape: a stack of branches, each one a review-sized piece built on the one below.

```console runnable
$ cd ~/lab/rewriting-history

$ git init -q -b main stack

$ cd stack

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ git switch -c step-one
Switched to a new branch 'step-one'

$ printf 'Monday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the rota'

$ git switch -c step-two
Switched to a new branch 'step-two'

$ printf 'Front: Open at five\n' > signs.md

$ git add signs.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Add the front sign'

$ git switch -c step-three
Switched to a new branch 'step-three'

$ printf 'Sourdough: 1000g flour, 700g water, 20g salt.\n' > recipes.md

$ git add recipes.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Draft the sourdough recipe'

$ git switch main
Switched to branch 'main'

$ printf 'The counter opens at seven.\n' > hours.md

$ git add hours.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -m 'Post the opening hours'

$ git log --oneline --graph --all
* 309eee8 Post the opening hours
| * aa8b5d0 Draft the sourdough recipe
| * 3f6f867 Add the front sign
| * 566f40d Add the rota
|/  
* f49d96f Start the yard book

$ git branch -v
* main       309eee8 Post the opening hours
  step-one   566f40d Add the rota
  step-three aa8b5d0 Draft the sourdough recipe
  step-two   3f6f867 Add the front sign
```

Three branches, one commit each, stacked in order, and `main` has moved on underneath them.

## What a plain rebase does to a stack

```console runnable
$ git switch step-three
Switched to branch 'step-three'

$ GIT_SEQUENCE_EDITOR="grep -v '^#'" git rebase -i main step-three
pick 566f40d # Add the rota
pick 3f6f867 # Add the front sign
pick aa8b5d0 # Draft the sourdough recipe

Successfully rebased and updated refs/heads/step-three.

$ git branch -v
  main       309eee8 Post the opening hours
  step-one   566f40d Add the rota
* step-three 3505905 Draft the sourdough recipe
  step-two   3f6f867 Add the front sign

$ git log --oneline --graph --all
* 3505905 Draft the sourdough recipe
* b0ae00e Add the front sign
* 4889a18 Add the rota
* 309eee8 Post the opening hours
| * 3f6f867 Add the front sign
| * 566f40d Add the rota
|/  
* f49d96f Start the yard book
```

The rebase did exactly what it was asked: `main..step-three` is three commits, and all three were replayed onto `main`. But `step-one` and `step-two` still point at the originals. There are now two copies of every commit in the stack, the branch names are on the wrong copy, and the next rebase of `step-two` will try to replay work that is already on `step-three`.

## Moving the whole stack

```console runnable
$ git reset --hard ORIG_HEAD
HEAD is now at aa8b5d0 Draft the sourdough recipe

$ GIT_SEQUENCE_EDITOR="grep -v '^#'" git rebase -i --update-refs main step-three
pick 566f40d # Add the rota
update-ref refs/heads/step-one

pick 3f6f867 # Add the front sign
update-ref refs/heads/step-two

pick aa8b5d0 # Draft the sourdough recipe

Successfully rebased and updated refs/heads/step-three.
Updated the following refs with --update-refs:
	refs/heads/step-one
	refs/heads/step-two

$ git branch -v
  main       309eee8 Post the opening hours
  step-one   4889a18 Add the rota
* step-three 3505905 Draft the sourdough recipe
  step-two   b0ae00e Add the front sign

$ git log --oneline --graph --all
* 3505905 Draft the sourdough recipe
* b0ae00e Add the front sign
* 4889a18 Add the rota
* 309eee8 Post the opening hours
* f49d96f Start the yard book
```

Three commits, two `update-ref` lines, each one written at the point where that branch was pointing. The sequencer replays a commit, reaches the `update-ref` line, remembers the new position, and at the end moves all of them at once — then tells you which ones it moved.

The graph afterwards has one copy of each commit, and all three branches are on it. That is a stack rebased, rather than a stack duplicated.

## Making it the default

```console runnable
$ git config set --local rebase.updateRefs true

$ git config get rebase.updateRefs
true

$ git status --short --branch
## step-three
```

`rebase.updateRefs = true` turns it on for every rebase in this repository, and `--no-update-refs` turns it off for one command when you want the old behaviour. If you work in stacks at all, setting it is the kinder default.

There is no equivalent default worth recommending for `--rebase-merges`: whether a merge should survive a rebase is a judgement about that particular branch, not a setting.

## Where that leaves things

```console runnable
$ cd ../topo

$ git log --oneline --graph --all
*   b049c96 Merge the signs into the topic
|\  
| * 257a6c6 Add the back sign
| * 7901b4f Add the front sign
* | 90ac117 Note the delivery window
|/  
* 0cceeac Add the rota
* f7867e9 Post the opening hours
* 9a50de4 Add the oven list
* f49d96f Start the yard book

$ git branch -v
  main  f7867e9 Post the opening hours
  signs 257a6c6 Add the back sign
* topic b049c96 Merge the signs into the topic

$ git status --short
```

A merge rebuilt onto a new base, and every branch name on the new copy.

Both options rewrite history, including the history the extra branch names point at. If any of those branches have been pushed, moving them is a force-push each, and a force-push that moves three branches at once is three chances to clobber somebody's work.

## What to remember

A plain rebase replays commits, so it drops merge commits and leaves behind any branch name pointing inside the range.

`git rebase --rebase-merges` — `-r` — writes `label`, `reset` and `merge -C` commands into the todo list so the topology is rebuilt. The merge is performed again, so a hand-made resolution can come back as a conflict.

`git rebase --update-refs` writes `update-ref refs/heads/<name>` lines where each branch points, moves them when the rebase finishes, and reports them. `rebase.updateRefs = true` makes that the default and `--no-update-refs` opts out.

They compose: `git rebase -r --update-refs <base> <branch>` keeps the shape and brings the names. Both work without `-i`; `-i` only lets you see and edit the list first.

Getting out of a rebase that goes wrong halfway through, and finding the commits it replaced, is [[undo-and-recovery]]. Pushing the result of one of these to a branch other people have is [[remotes-and-collaboration]].

```quiz
id: topo-merge-dropped
question: "You rebase a topic branch that contains a merge, without any extra options. What happens to the merge commit?"
options:
  - text: "It is not replayed at all; the commits that came in through it are replayed in a line and the junction is gone"
    correct: true
  - "It is replayed as a merge with the same two parents"
  - "The rebase stops and asks what to do with it"
  - "The commits behind the merge are dropped along with it"
explain: "A merge commit carries no change of its own, so there is nothing for a replay to apply. git log --merges on the result finds nothing."
```

```quiz
id: topo-todo-commands
question: "In a --rebase-merges todo list, what does reset do?"
options:
  - text: "Moves the sequencer back to a point marked earlier with label, so the next picks build a second line"
    correct: true
  - "Throws away the commits replayed so far"
  - "Resets the working tree to the new base and starts again"
  - "Undoes the previous pick if it conflicted"
explain: "label and reset are how the todo list writes down a branch: mark a point, carry on, come back to it. merge -C then joins the two lines."
```

```quiz
id: topo-stale-branch
question: "You rebase step-three, a branch with step-one and step-two pointing at commits inside the range. What is true afterwards?"
options:
  - text: "There are two copies of those commits, and step-one and step-two still point at the originals"
    correct: true
  - "step-one and step-two move with the rebase automatically"
  - "The rebase refuses to run while other branches point into the range"
  - "step-one and step-two are deleted"
explain: "A branch is just a name on a commit. The rebase built new commits and nothing moved the old names, so the stack is duplicated rather than moved. --update-refs is what moves them."
```

```quiz
id: topo-update-refs-mechanism
question: "How does --update-refs do its work?"
options:
  - text: "It writes update-ref lines into the todo list at the points those branches pointed at, and moves them when the rebase finishes"
    correct: true
  - "It rewrites the branches before the rebase starts"
  - "It moves each branch as soon as its commit is replayed, one at a time"
  - "It creates new branches with the same names and deletes the old ones"
explain: "Everything the sequencer does is in the todo list, which is why you can see the update-ref lines and even add or remove them by hand in an interactive rebase."
```

```task
id: topo-keep-the-merge
title: Rebase the topic and keep its merge
goal: |
  `~/lab/rewriting-history/keep/` holds the yard repository. `topic` has a merge of its `signs` branch in it, and `main` has moved on since `topic` started.

  Move `topic` onto `main` so that it still contains its merge commit rather than a flattened line of commits.
hints:
  - 'The option is --rebase-merges, which is also spelled -r.'
  - 'It works without -i; the todo list is generated and run for you.'
  - 'git log --oneline --graph topic shows whether the junction survived.'
setup: |
  TOPO_DIR=/home/learner/lab/rewriting-history/keep
  @include shared/topo-start.sh
checks:
  - name: The topic sits on main and still has its merge
    run: cd /home/learner/lab/rewriting-history/keep && git merge-base --is-ancestor main topic && echo on-main && git rev-list --count --merges topic && git log --format=%s --merges topic
    expect: |
      on-main
      1
      Merge the signs into the topic
  - name: The merge still joins two lines
    run: cd /home/learner/lab/rewriting-history/keep && git show -s --format=%p topic | wc -w && git rev-list --count topic
    expect: |
      2
      8
  - name: Everything is in the tree and the branch is clean
    run: cd /home/learner/lab/rewriting-history/keep && git ls-tree --name-only topic && git status --short
    expect: |
      hours.md
      oven.md
      rota.md
      signs.md
      yard.md
solution: |
  cd /home/learner/lab/rewriting-history/keep
  git log --oneline --graph topic
  git rebase -r main topic
  git log --oneline --graph topic
```

```task
id: topo-bring-the-side-branch
title: Bring the side branch along
goal: |
  `~/lab/rewriting-history/along/` holds the same repository.

  Move `topic` onto `main` keeping its merge, and this time make sure the `signs` branch ends up on the rebuilt commits too, so that no copy of the old commits is left reachable from any branch.
hints:
  - 'Two options are needed, and they can be given in the same command.'
  - '--update-refs moves branches that point inside the range being replayed.'
  - 'git log --all --oneline counts every commit any branch can reach; there should be eight.'
setup: |
  TOPO_DIR=/home/learner/lab/rewriting-history/along
  @include shared/topo-start.sh
checks:
  - name: The topic kept its merge and sits on main
    run: cd /home/learner/lab/rewriting-history/along && git merge-base --is-ancestor main topic && echo on-main && git rev-list --count --merges topic && git rev-list --count topic
    expect: |
      on-main
      1
      8
  - name: The signs branch moved with it, leaving no stale copy
    run: cd /home/learner/lab/rewriting-history/along && git merge-base --is-ancestor main signs && echo on-main && git rev-list --count signs && git log --format=%s -1 signs && git log --all --oneline | wc -l
    expect: |
      on-main
      6
      Add the back sign
      8
solution: |
  cd /home/learner/lab/rewriting-history/along
  git rebase -r --update-refs main topic
  git branch -v
  git log --oneline --graph --all
```

```task
id: topo-move-the-stack
title: Move the whole stack
goal: |
  `~/lab/rewriting-history/whole-stack/` holds a different repository: `step-one`, `step-two` and `step-three` are stacked on one another, two commits each, and `main` has moved on underneath them.

  Rebase the stack onto `main` in one command, so that all three branch names end up on the new commits and nothing is left pointing at the old ones.
hints:
  - 'Rebasing step-three replays every commit in the stack.'
  - '--update-refs moves the branch names that point inside that range.'
  - 'git branch -v afterwards should show all three on top of main.'
setup: |
  TOPO_DIR=/home/learner/lab/rewriting-history/whole-stack
  TOPO_SHAPE=stacked
  @include shared/topo-start.sh
checks:
  - name: The stack sits on main, in one copy
    run: cd /home/learner/lab/rewriting-history/whole-stack && git merge-base --is-ancestor main step-one && git merge-base --is-ancestor main step-two && echo all-on-main && git rev-list --count step-three && git log --all --oneline | wc -l
    expect: |
      all-on-main
      9
      9
  - name: Each branch is still on its own commit
    run: cd /home/learner/lab/rewriting-history/whole-stack && git merge-base --is-ancestor main step-three && echo on-main && git log --format=%s -1 step-one && git log --format=%s -1 step-two && git log --format=%s -1 step-three
    expect: |
      on-main
      Add Wednesday to the rota
      Add the back sign
      Draft the rye recipe
solution: |
  cd /home/learner/lab/rewriting-history/whole-stack
  git branch -v
  git rebase --update-refs main step-three
  git branch -v
  git log --oneline --graph --all
```

```task
id: topo-make-it-the-default
title: Make it the default
goal: |
  `~/lab/rewriting-history/always/` holds the same stacked repository.

  Configure this repository — and only this repository — so that every rebase moves the branch names inside the range it replays, without being asked each time. Then rebase the stack onto `main` with a plain `git rebase` and no extra options.
hints:
  - 'The setting is rebase.updateRefs, and git config set --local keeps it to this repository.'
  - 'A boolean setting is true or false.'
  - 'The rebase itself is then just git rebase main step-three.'
checks:
  - name: The setting is on, in this repository only
    run: cd /home/learner/lab/rewriting-history/always && git config get --local rebase.updateRefs && git config get --global rebase.updateRefs; echo end
    expect: |
      true
      end
  - name: The stack moved as a whole, in one copy, with nothing uncommitted
    run: cd /home/learner/lab/rewriting-history/always && git merge-base --is-ancestor main step-one && git merge-base --is-ancestor main step-two && echo all-on-main && git log --format=%s -1 step-two && git log --all --oneline | wc -l && git status --short
    expect: |
      all-on-main
      Add the back sign
      9
setup: |
  TOPO_DIR=/home/learner/lab/rewriting-history/always
  TOPO_SHAPE=stacked
  @include shared/topo-start.sh
solution: |
  cd /home/learner/lab/rewriting-history/always
  git config set --local rebase.updateRefs true
  git config get rebase.updateRefs
  git rebase main step-three
  git branch -v
```
