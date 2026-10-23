---
id: merge-bases-and-ancestry
title: Merge bases and ancestry
summary: "Every merge, rebase and three-dot range starts by answering one question: where did these two branches last agree? That commit is the merge base, and git merge-base prints it. Usually there is exactly one. When two branches have merged each other there are two, and --all is the only way to see them. --is-ancestor answers the yes-or-no form in a script, --octopus and --independent handle more than two refs, and --fork-point goes to the reflog when the upstream has been rewritten under a branch."
minutes: 50
objectives:
  - "Explain what a merge base is and why every three-way merge needs one"
  - "Find the merge base of two branches with git merge-base, and read the full hash it prints"
  - "Build a criss-cross history and list both of its merge bases with git merge-base --all"
  - "Answer reachability questions in a script with git merge-base --is-ancestor and its exit status"
  - "Distinguish git merge-base --octopus, plain multi-argument merge-base and --independent"
  - "Read the commits between two branches with a three-dot range, --left-right, --boundary and --ancestry-path"
  - "Recover the commit a branch really started from with git merge-base --fork-point after the upstream was rewritten"
sources:
  - title: "git-merge-base"
    url: https://git-scm.com/docs/git-merge-base
  - title: "Pro Git, 7.8 Advanced Merging"
    url: https://git-scm.com/book/en/v2/Git-Tools-Advanced-Merging
  - title: "git-rebase, Configuring rebase"
    url: https://git-scm.com/docs/git-rebase#_configuring_rebase
resources:
  - title: "gitrevisions"
    url: https://git-scm.com/docs/gitrevisions
    kind: reference
    note: "The two-dot and three-dot ranges, the caret and tilde suffixes, and what main^2 means."
  - title: "git-rev-list"
    url: https://git-scm.com/docs/git-rev-list
    kind: reference
    note: "The traversal behind every range, including --boundary, --ancestry-path and --left-right."
---

## Where two branches last agreed

A merge has to answer a question before it can do anything: of the two files in front of it, which lines did somebody change? It cannot know that from the two files alone. It needs a third — the file as it was before either side touched it. The commit that version comes from is the **merge base**: the commit both branches have, that is closest to both of them.

Everything that compares two branches uses it. `git merge` feeds it to the three-way merge as the common ancestor. `git rebase` uses it to decide which commits are yours to replay. A three-dot range such as `main...night-rota` is defined in terms of it. When a merge produces a conflict you did not expect, or a rebase replays a commit you thought was already upstream, the merge base is almost always where the surprise came from.

`git merge-base` prints it, and this lesson is about the cases where the answer is not the one commit you assumed.

Build a repository with the two interesting shapes in it. Start with an ordinary fork: `oven-timer` leaves `main` at one commit and never comes back, and `night-rota` leaves the same commit while `main` carries on.

```console runnable
$ mkdir -p ~/lab/merge-engine/ancestry

$ cd ~/lab/merge-engine/ancestry

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Post the rota'

$ git switch -c oven-timer
Switched to a new branch 'oven-timer'

$ printf 'Deck oven: 40 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Add the oven list'

$ git switch main
Switched to branch 'main'

$ printf 'Deliveries leave at six.\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -a -m 'Note the delivery window'

$ git switch -c night-rota main~1
Switched to a new branch 'night-rota'

$ printf 'Wednesday: Night Baker\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Add a night Wednesday'

$ git log --oneline --graph --all
* ea1e51e Add a night Wednesday
| * ba65a9c Note the delivery window
|/  
| * 8c2ed63 Add the oven list
|/  
* 6e1449d Post the rota
* f49d96f Start the yard book
```

Nothing in that graph is unusual yet. `oven-timer` and `night-rota` both left `main` at **6e1449d**, and `main` has moved on to **ba65a9c**.

## Making the two sides cross

Now do what two people working at once do without thinking about it. The person on `night-rota` merges `main` into their branch to pick up the delivery note. At the same time, the person on `main` merges what `night-rota` had when they looked at it — the commit **ea1e51e**, not the merge that has just appeared on the other machine.

```console runnable
$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git merge --no-edit main
Merge made by the 'ort' strategy.
 yard.md | 1 +
 1 file changed, 1 insertion(+)

$ git rev-parse --short night-rota^1
ea1e51e

$ git switch main
Switched to branch 'main'

$ GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' git merge --no-edit ea1e51e
Merge made by the 'ort' strategy.
 rota.md | 1 +
 1 file changed, 1 insertion(+)

$ git log --oneline --graph --all
*   1258942 Merge commit 'ea1e51e'
|\  
| | * 8133cf7 Merge branch 'main' into night-rota
| |/| 
| |/  
|/|   
* | ba65a9c Note the delivery window
| * ea1e51e Add a night Wednesday
|/  
| * 8c2ed63 Add the oven list
|/  
* 6e1449d Post the rota
* f49d96f Start the yard book

$ git log --format='%h %p %s' --all
1258942 ba65a9c ea1e51e Merge commit 'ea1e51e'
8133cf7 ea1e51e ba65a9c Merge branch 'main' into night-rota
ea1e51e 6e1449d Add a night Wednesday
ba65a9c 6e1449d Note the delivery window
8c2ed63 6e1449d Add the oven list
6e1449d f49d96f Post the rota
f49d96f  Start the yard book
```

Read the second merge command again: it names a commit, not a branch. That is what the other person would have had checked out. Because it is a raw commit and not a branch name, Git writes the message `Merge commit 'ea1e51e'` instead of `Merge branch '…'`; naming a branch is only ever a convenience for the message.

The graph is now the shape with a name: a **criss-cross**. Each tip has both of the earlier commits behind it. `git log --format='%h %p %s'` makes it plain, because `%p` prints a commit's parents: **1258942** has `ba65a9c ea1e51e` and **8133cf7** has `ea1e51e ba65a9c` — the same two commits, in the opposite order.

## The merge base

Ask for the merge base of `main` and `oven-timer`, the ordinary fork.

```console runnable
$ git merge-base main oven-timer
6e1449db7696e023f5d1afb11fa18bf0c719881e

$ git show -s --format='%h %s' $(git merge-base main oven-timer)
6e1449d Post the rota

$ git merge-base --all main oven-timer
6e1449db7696e023f5d1afb11fa18bf0c719881e

$ git merge-base main night-rota
ea1e51eae5ed000a6c520c33392a063d36cad2bb

$ git show -s --format='%h %s' $(git merge-base main night-rota)
ea1e51e Add a night Wednesday
```

Three things to notice.

`git merge-base` prints a **full forty-character hash**, not the short form `git log --oneline` uses. It is built for scripts, so the output is one hash per line and nothing else. To see what the commit is, pass it to something that formats: `git show -s --format='%h %s'` takes a commit and prints only its short hash and subject, with `-s` suppressing the diff.

For `main` and `oven-timer` the answer is **6e1449d**, the commit both branches have, and `--all` prints exactly the same single line. That is the normal case.

For `main` and `night-rota` it prints **ea1e51e** — a single commit, confidently, as though the question had one answer. It does not. `git merge-base` with no options prints *one* best common ancestor, and when there are several it picks one and says nothing about the others.

## When there is more than one

`--all` is the option that tells the truth.

```console runnable
$ git merge-base --all main night-rota
ea1e51eae5ed000a6c520c33392a063d36cad2bb
ba65a9cdbd4f29c6dcffd2011435a5564614227f

$ for c in $(git merge-base --all main night-rota); do git show -s --format='%h %s' $c; done
ea1e51e Add a night Wednesday
ba65a9c Note the delivery window

$ git show-branch --merge-base main night-rota
ea1e51eae5ed000a6c520c33392a063d36cad2bb
ba65a9cdbd4f29c6dcffd2011435a5564614227f

$ git merge-base --all main oven-timer night-rota
ea1e51eae5ed000a6c520c33392a063d36cad2bb
ba65a9cdbd4f29c6dcffd2011435a5564614227f
```

Two merge bases: **ea1e51e** and **ba65a9c**. Both are ancestors of both tips, and neither is an ancestor of the other, so neither one is a better answer than the other. That is exactly what the criss-cross did: `main` reached `ea1e51e` through its merge, and `night-rota` reached `ba65a9c` through its own.

`git show-branch --merge-base` prints the same list — it is the older spelling of the same question, and it takes the same refs.

The last command is the one to be careful with. `git merge-base --all` with three refs does not give the common ancestor of all three; it still answers in terms of pairs, and here it returns the same two commits as before. The command for "the ancestor all of these share" is a different one, two sections down.

What a real merge does with two bases is the subject of the next lesson: the `ort` strategy merges the bases together into a throwaway commit and uses that as the base instead. The reason it has to is in the output above.

## Is this commit in that branch?

Often the question is not which commit is the base but a plain yes or no: is this commit already in that branch? `--is-ancestor` answers it, and it answers in the exit status rather than on standard output, which is what makes it usable in a script.

```console runnable
$ git merge-base --is-ancestor main~2 main; echo $?
0

$ git merge-base --is-ancestor oven-timer main; echo $?
1

$ git merge-base --is-ancestor main main; echo $?
0

$ git merge-base --is-ancestor night-rota main; echo $?
1

$ git merge-base --is-ancestor main night-rota; echo $?
1

$ git branch --merged main --format='%(refname:short)'
main
```

`git merge-base --is-ancestor A B` exits **0** when `A` is an ancestor of `B` and **1** when it is not, and prints nothing either way. `echo $?` after it is the only reason anything appears above.

The cases are worth going through one at a time. `main~2` is **6e1449d**, two first-parent steps back, and it is behind `main`, so 0. `oven-timer` was never merged, so 1. A commit **is** its own ancestor, so `main` against `main` is 0 — the test is "reachable from", not "strictly before". And in the criss-cross, neither tip is an ancestor of the other, so both directions are 1. The last line is the same answer from the branch side: `git branch --merged main` from [[branches-and-merging]] lists only `main` itself.

In a script the whole thing is an `if`:

```sh
if git merge-base --is-ancestor "$commit" main; then
  echo "already in main"
fi
```

No output to parse, no hash to compare, and it is correct for merges, which a `git log | grep` is not.

## Three refs at once

```console runnable
$ git merge-base --octopus main night-rota oven-timer
6e1449db7696e023f5d1afb11fa18bf0c719881e

$ git merge-base main night-rota oven-timer
ea1e51eae5ed000a6c520c33392a063d36cad2bb

$ git merge-base --independent main night-rota oven-timer
125894234cb3c2b66be04f90b6fee9e4fc2146e2
8133cf7f791b6a5b96483ab8fb3678a0bd7eb02f
8c2ed63aca09b568544b69d37a2d5e742a97239a

$ git merge-base --independent main main~1 oven-timer
125894234cb3c2b66be04f90b6fee9e4fc2146e2
8c2ed63aca09b568544b69d37a2d5e742a97239a

$ git show-branch --merge-base main night-rota oven-timer
6e1449db7696e023f5d1afb11fa18bf0c719881e
```

`--octopus` is the answer to "what do all of these share?". It computes the common ancestor of every ref given, the way an octopus merge of them would need, and here that is **6e1449d**, the commit all three branches left from.

Plain `git merge-base` with three refs is a different calculation: it reduces the list pairwise and can return a commit that is not an ancestor of all of them. Above it returns **ea1e51e**, which `oven-timer` does not have. If you want the common ancestor of several refs, say `--octopus`; if you type three refs without it, read the manual page before trusting the answer.

`--independent` throws the question away and asks another one: of the refs given, which are not reachable from any of the others? For the three branch tips the answer is all three, because none of them contains another. Add `main~1` to the list and it disappears, because `main` already has it. It is the command for "reduce this list of refs to the ones that still matter".

`git show-branch --merge-base` with three refs gives the octopus answer, not the pairwise one — the two spellings disagree, and that is one more reason to be explicit.

## What lies between

The merge base is also what a three-dot range means. `main...night-rota` is "commits on either side, but not on both", and the commits on both are exactly the ones behind the merge base.

```console runnable
$ git log --oneline --left-right main...night-rota
< 1258942 Merge commit 'ea1e51e'
> 8133cf7 Merge branch 'main' into night-rota

$ git rev-list --count --left-right main...night-rota
1	1

$ git log --oneline --boundary main...night-rota
1258942 Merge commit 'ea1e51e'
8133cf7 Merge branch 'main' into night-rota
- ea1e51e Add a night Wednesday
- ba65a9c Note the delivery window

$ git log --oneline --ancestry-path main~2..main
1258942 Merge commit 'ea1e51e'
ea1e51e Add a night Wednesday
ba65a9c Note the delivery window

$ git log --oneline --ancestry-path oven-timer..main

$ git rev-list --count oven-timer..main
3
```

`--left-right` marks which side each commit came from: `<` for the left ref, `>` for the right. Here each side has one commit of its own, its own merge. `git rev-list --count --left-right` prints the same thing as two numbers separated by a tab, which is where the ahead and behind counts in `git branch -vv` come from.

`--boundary` adds the commits the range stopped at, marked with `-`. For a three-dot range those are the merge bases, so the output above is the symmetric difference and both bases, in one listing.

`--ancestry-path` narrows a two-dot range to the commits that are actually on a path from the start to the end. `main~2..main` keeps the two parents and the merge. `oven-timer..main` is more interesting: `git rev-list --count` says there are three commits in `main` that `oven-timer` has not got, but `--ancestry-path` prints nothing at all, because none of them is a descendant of `oven-timer`. The range is "in main and not in oven-timer"; the ancestry path is "leads from oven-timer to main", and there is no such path. When you are tracking down which merge brought a commit in, that is the option you want.

## When the upstream is rewritten

The second shape is the one that makes `git merge-base` lie about where a branch started. Build it in a new repository: a branch leaves `main`, and then the commit it left from is amended away.

```console runnable
$ mkdir -p ~/lab/merge-engine/rewritten

$ cd ~/lab/merge-engine/rewritten

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Monday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Post the rota'

$ git switch -c night-rota
Switched to a new branch 'night-rota'

$ printf 'Wednesday: Night Baker\n' > night.md

$ git add night.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Add the night list'

$ git switch main
Switched to branch 'main'

$ printf 'Tuesday: Day Baker\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-21T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T08:00:00+00:00' git commit -q -a --amend -m 'Post the rota for the week'

$ git log --oneline --graph --all
* 9333733 Add the night list
* 9f6e8ac Post the rota
| * 913c665 Post the rota for the week
|/  
* f49d96f Start the yard book

$ git log --format='%h %p %s' --all
9333733 9f6e8ac Add the night list
913c665 f49d96f Post the rota for the week
9f6e8ac f49d96f Post the rota
f49d96f  Start the yard book
```

`night-rota` sits on **9f6e8ac**, "Post the rota". `main` sits on **913c665**, "Post the rota for the week" — the same work, amended, so it is a different commit with the same parent. Nothing points at **9f6e8ac** any more except the branch's own history.

The graph is now a fork that never happened. As far as the commit graph is concerned, `night-rota` and `main` parted company at the root commit.

## The fork point

```console runnable
$ git merge-base main night-rota
f49d96fb56139e30464c25d76d9ecec73d4176f6

$ git show -s --format='%h %s' $(git merge-base main night-rota)
f49d96f Start the yard book

$ git reflog show main
913c665 main@{0}: commit (amend): Post the rota for the week
9f6e8ac main@{1}: commit: Post the rota
f49d96f main@{2}: commit (initial): Start the yard book

$ git merge-base --fork-point main night-rota
9f6e8acbe67eb0987a69617d5c7dcd213b5403ca

$ git show -s --format='%h %s' $(git merge-base --fork-point main night-rota)
9f6e8ac Post the rota

$ git switch night-rota
Switched to branch 'night-rota'

$ git merge-base --fork-point main
9f6e8acbe67eb0987a69617d5c7dcd213b5403ca

$ git merge-base --fork-point night-rota main; echo $?
1

$ git switch main
Switched to branch 'main'
```

`git merge-base main night-rota` says **f49d96f**, the root. It is not wrong: given only the graph, that is the newest commit both branches have. But it is not where the branch started, and a rebase that believes it will try to replay "Post the rota" on top of `main`, which already has an amended version of it.

`--fork-point` goes somewhere else for the answer: `main`'s **reflog**. `git reflog show main` lists every value the branch has had, newest first, and `main@{1}` is **9f6e8ac** — the commit `main` pointed at when `night-rota` branched off it. `--fork-point` walks that list and takes the newest entry that is an ancestor of the branch, which is exactly the commit the branch started from.

Two details. With one ref, `git merge-base --fork-point main` uses `HEAD` as the other side, which is why it works after switching to `night-rota`. And the two arguments are not interchangeable: the first is the upstream whose reflog is read. Asked the other way round there is no answer, so it prints nothing and exits **1**.

Because it reads a reflog, `--fork-point` only works where that reflog exists. In a fresh clone, or after `git gc` has expired old entries, the information is gone and you are back to the graph.

## What the fork point is worth

The difference is not academic. Rebase the branch both ways.

```console runnable
$ git switch -c try-plain night-rota
Switched to a new branch 'try-plain'

$ git rebase main
Auto-merging rota.md
CONFLICT (add/add): Merge conflict in rota.md
error: could not apply 9f6e8ac... Post the rota
hint: Resolve all conflicts manually, mark them as resolved with
hint: "git add/rm <conflicted_files>", then run "git rebase --continue".
hint: You can instead skip this commit: run "git rebase --skip".
hint: To abort and get back to the state before "git rebase", run "git rebase --abort".
hint: Disable this message with "git config set advice.mergeConflict false"
Could not apply 9f6e8ac... # Post the rota

$ git status --short
AA rota.md

$ git rebase --abort

$ git switch main
Switched to branch 'main'

$ git branch -D try-plain
Deleted branch try-plain (was 9333733).

$ git switch -c try-fork night-rota
Switched to a new branch 'try-fork'

$ git rebase --fork-point main
Successfully rebased and updated refs/heads/try-fork.

$ git log --oneline
c62a1e9 Add the night list
913c665 Post the rota for the week
f49d96f Start the yard book

$ ls
night.md
rota.md
yard.md

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker

$ git switch main
Switched to branch 'main'

$ git branch -D try-fork
Deleted branch try-fork (was c62a1e9).
```

`git rebase main` computes the commits to replay from the merge base, **f49d96f**, so it replays "Post the rota" as well — and that commit creates `rota.md`, which `main` already has with a different content. The result is an add/add conflict in a rebase that should have had nothing to resolve. `git status --short` shows `AA rota.md`: added on both sides.

`git rebase --fork-point main` starts from **9f6e8ac** instead, replays only "Add the night list", and finishes without a word beyond the success line. The tree afterwards has all three files and the rota with both days, which is what was wanted.

One thing to know about the default: when you name the upstream on the command line, as `git rebase main` does, the default is `--no-fork-point`. The fork-point search is only the default when you leave the upstream out and let Git take it from the branch's configuration. So the plain command in a repository with a rewritten upstream is the one that conflicts, and the flag is yours to add.

The replayed commit gets a new committer date, so the hash above will not be the one you see — only the subjects and the shape are fixed.

## What to remember

The merge base is the commit two branches last agreed on, and it is the input to every comparison between them. `git merge-base` prints one; `--all` prints every one, and there is more than one whenever the two branches have merged each other. `--is-ancestor` turns the question into an exit status for scripts, `--octopus` answers it for more than two refs and plain multi-argument `merge-base` does not, and `--independent` reduces a list of refs to the ones none of the others contains. Three-dot ranges, `--boundary` and `--ancestry-path` are the same question asked about the commits in between. And when the upstream has been rewritten under a branch, the graph no longer knows where the branch started — `--fork-point` asks the reflog instead, and a rebase without it will try to replay work that is already there.

```quiz
id: mb-what-it-is
question: "What is the merge base of two branches used for during a merge?"
options:
  - text: "It is the common version the three-way merge compares both sides against"
    correct: true
  - "It is the commit the merge result is attached to as its only parent"
  - "It is the branch tip that wins when both sides changed the same line"
  - "It is the commit the merge message is copied from"
explain: "Without a base, Git sees two files and cannot tell which side changed what. The base is the third version that makes the comparison possible."
```

```quiz
id: mb-all
question: "git merge-base main topic prints one hash. What does that tell you about how many merge bases there are?"
options:
  - text: "Nothing — it prints one of the best candidates, and --all is what lists them all"
    correct: true
  - "There is exactly one, because a pair of branches can only have one"
  - "There is exactly one, because it would exit non-zero otherwise"
  - "There may be several, and it prints the oldest of them"
explain: "Two branches that have merged each other have two merge bases, neither better than the other. The plain command still prints a single line."
```

```quiz
id: mb-is-ancestor
question: "git merge-base --is-ancestor main main exits 0. Why?"
options:
  - text: "The test is reachability, and a commit is reachable from itself"
    correct: true
  - "Because both arguments name a branch rather than a commit"
  - "Because exit 0 means the question could not be answered"
  - "Because main always has a merge base with itself"
explain: "Ancestor here means reachable from, not strictly earlier. The same rule is why git branch --merged main lists main itself."
```

```quiz
id: mb-fork-point
question: "Why can git merge-base --fork-point find a commit that git merge-base cannot?"
options:
  - text: "It reads the upstream's reflog, so it can see commits the upstream no longer points at"
    correct: true
  - "It searches all branches instead of only the two named"
  - "It looks at commit dates rather than at the graph"
  - "It rebuilds the commit from the index"
explain: "Once the upstream has been amended or rebased, the old commit is not reachable from it any more, but the reflog still records that the branch was there."
```

```task
id: ancestry-count-the-bases
title: Count the merge bases
goal: |
  The button below creates `~/lab/merge-engine/bases/`: `main` and `night-rota` have merged each other, and `oven-timer` left the same commit earlier and was never merged.

  Write two files in the repository, each holding full hashes, one per line:

  - `one.txt` — the merge base of `main` and `oven-timer`
  - `two.txt` — every merge base of `main` and `night-rota`, sorted

  Do not shorten the hashes and do not add anything else to either file.
setup: |
  ANCESTRY_DIR=/home/learner/lab/merge-engine/bases
  @include shared/ancestry-start.sh
hints:
  - 'git merge-base prints the full hash already, so the output needs no formatting.'
  - 'A pair of branches that merged each other has more than one base, and --all is what lists them.'
  - 'Pipe the list through sort so the order does not depend on how Git walked the graph.'
checks:
  - name: one.txt holds the single base of main and oven-timer
    run: cd /home/learner/lab/merge-engine/bases && cat one.txt
    expect: |
      6e1449db7696e023f5d1afb11fa18bf0c719881e
  - name: two.txt holds both bases of main and night-rota
    run: cd /home/learner/lab/merge-engine/bases && cat two.txt
    expect: |
      ba65a9cdbd4f29c6dcffd2011435a5564614227f
      ea1e51eae5ed000a6c520c33392a063d36cad2bb
  - name: The repository itself was not touched
    run: cd /home/learner/lab/merge-engine/bases && ls -1 one.txt two.txt && git branch --format='%(refname:short) %(objectname:short)' && git status --short --untracked-files=no
    expect: |
      one.txt
      two.txt
      main 1258942
      night-rota 8133cf7
      oven-timer 8c2ed63
solution: |
  cd /home/learner/lab/merge-engine/bases
  git merge-base main oven-timer > one.txt
  git merge-base --all main night-rota | sort > two.txt
  cat one.txt
  cat two.txt
```

```task
id: ancestry-ask-in-a-script
title: Ask the reachability question in a script
goal: |
  In `~/lab/merge-engine/script/`, write two reports using the test that answers in its exit status rather than on standard output. Each file has one line per branch, in the order `main`, `night-rota`, `oven-timer`, giving the branch name then `yes` or `no`, separated by a single space.

  - `inmain.txt` — is the branch's tip already reachable from `main`?
  - `hasnight.txt` — does the branch contain `main^2`, the commit that added the Wednesday night shift?

  Do not read the answers off a graph and type them in; the command has to decide.
setup: |
  ANCESTRY_DIR=/home/learner/lab/merge-engine/script
  @include shared/ancestry-start.sh
hints:
  - 'git merge-base --is-ancestor A B exits 0 when A is an ancestor of B, and prints nothing.'
  - 'An exit status is what an if statement reads, so a for loop over the three names writes both files.'
  - 'A commit is its own ancestor, so one of the three lines in inmain.txt says yes.'
checks:
  - name: inmain.txt says which tips main already has
    run: cd /home/learner/lab/merge-engine/script && cat inmain.txt
    expect: |
      main yes
      night-rota no
      oven-timer no
  - name: hasnight.txt says which branches carry the night commit
    run: cd /home/learner/lab/merge-engine/script && cat hasnight.txt
    expect: |
      main yes
      night-rota yes
      oven-timer no
  - name: Both reports exist and nothing in the repository changed
    run: cd /home/learner/lab/merge-engine/script && ls -1 hasnight.txt inmain.txt && git branch --show-current && git status --short --untracked-files=no
    expect: |
      hasnight.txt
      inmain.txt
      main
solution: |
  cd /home/learner/lab/merge-engine/script
  for b in main night-rota oven-timer; do if git merge-base --is-ancestor "$b" main; then echo "$b yes"; else echo "$b no"; fi; done > inmain.txt
  for b in main night-rota oven-timer; do if git merge-base --is-ancestor main^2 "$b"; then echo "$b yes"; else echo "$b no"; fi; done > hasnight.txt
  cat inmain.txt
  cat hasnight.txt
```

```task
id: ancestry-three-refs
title: Ask about three refs at once
goal: |
  In `~/lab/merge-engine/three/`, the three branches are `main`, `night-rota` and `oven-timer`. Write three files of full hashes:

  - `octopus.txt` — the one commit all three branches share
  - `pairwise.txt` — what plain `git merge-base` answers when it is handed the same three names
  - `tips.txt` — the three names reduced to those not reachable from any of the others, sorted

  The first two are different commits, which is the point of the exercise.
setup: |
  ANCESTRY_DIR=/home/learner/lab/merge-engine/three
  @include shared/ancestry-start.sh
hints:
  - '--octopus is the option for the common ancestor of every ref given.'
  - 'Plain git merge-base takes more than two refs and reduces them pairwise, which is a different question.'
  - '--independent filters the refs themselves, so sort its output before writing it out.'
checks:
  - name: octopus.txt holds the commit all three branches share
    run: cd /home/learner/lab/merge-engine/three && cat octopus.txt
    expect: |
      6e1449db7696e023f5d1afb11fa18bf0c719881e
  - name: pairwise.txt shows that the plain form answers something else
    run: cd /home/learner/lab/merge-engine/three && cat pairwise.txt
    expect: |
      ea1e51eae5ed000a6c520c33392a063d36cad2bb
  - name: tips.txt holds the three independent tips
    run: cd /home/learner/lab/merge-engine/three && ls -1 octopus.txt pairwise.txt tips.txt && cat tips.txt
    expect: |
      octopus.txt
      pairwise.txt
      tips.txt
      125894234cb3c2b66be04f90b6fee9e4fc2146e2
      8133cf7f791b6a5b96483ab8fb3678a0bd7eb02f
      8c2ed63aca09b568544b69d37a2d5e742a97239a
solution: |
  cd /home/learner/lab/merge-engine/three
  git merge-base --octopus main night-rota oven-timer > octopus.txt
  git merge-base main night-rota oven-timer > pairwise.txt
  git merge-base --independent main night-rota oven-timer | sort > tips.txt
  cat octopus.txt
  cat pairwise.txt
  cat tips.txt
```

```task
id: ancestry-rebase-after-a-rewrite
title: Rebase a branch whose upstream was rewritten
goal: |
  The button below creates `~/lab/merge-engine/rewrite/`, where `main`'s second commit was amended after `night-rota` branched off it.

  First write `fork.txt` with one line: the short hash of the commit `night-rota` really started from, a space, then that commit's subject.

  Then move `night-rota` on top of `main` so that only its own commit is replayed. You must not resolve a conflict, skip a commit or edit a file to get there — the right command has nothing to resolve.
setup: |
  ANCESTRY_DIR=/home/learner/lab/merge-engine/rewrite
  ANCESTRY_SHAPE=rewritten
  @include shared/ancestry-start.sh
hints:
  - "git merge-base --fork-point main night-rota reads main's reflog and finds the commit the graph has lost."
  - "git show -s --format='%h %s' <commit> prints the short hash and the subject on one line."
  - 'git rebase takes the same flag, and naming the upstream on the command line turns it off by default.'
checks:
  - name: fork.txt names the commit the branch started from
    run: cd /home/learner/lab/merge-engine/rewrite && cat fork.txt
    expect: |
      9f6e8ac Post the rota
  - name: night-rota now sits on main with only its own commit replayed
    run: cd /home/learner/lab/merge-engine/rewrite && ls -1 fork.txt && git log --format='%s' night-rota
    expect: |
      fork.txt
      Add the night list
      Post the rota for the week
      Start the yard book
  - name: The tree is clean and holds the amended rota
    run: cd /home/learner/lab/merge-engine/rewrite && ls -1 fork.txt && git status --short --untracked-files=no && git rev-list --count night-rota && cat rota.md
    expect: |
      fork.txt
      3
      Monday: Day Baker
      Tuesday: Day Baker
solution: |
  cd /home/learner/lab/merge-engine/rewrite
  git merge-base --fork-point main night-rota
  git show -s --format='%h %s' $(git merge-base --fork-point main night-rota) > fork.txt
  cat fork.txt
  git switch night-rota
  git rebase --fork-point main
  git log --oneline
```
