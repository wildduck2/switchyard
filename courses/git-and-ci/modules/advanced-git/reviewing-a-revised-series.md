---
id: reviewing-a-revised-series
title: Reviewing a revised series
summary: "Someone sends a second round of the same patches. The commit hashes are all different, because rebasing a series rewrites every commit in it, so a plain log tells you nothing about what actually changed. git range-diff diffs the two rounds patch by patch and shows which ones are untouched, which were edited, which were dropped and which are new. Underneath it, git patch-id gives a patch its own identity, and git cherry uses that identity to tell you which of your commits are already upstream."
minutes: 50
objectives:
  - "Explain why a rewritten series shares no commit hashes with the round before it"
  - "Compare two rounds of a series with git range-diff and read the =, !, < and > markers"
  - "Read the two-column diff of diffs that range-diff prints for a changed patch"
  - "Choose the two ranges deliberately, and say why the rev1...rev2 shorthand can pull in commits that are not part of the series"
  - "Compute a patch identity with git patch-id --stable and say what it ignores"
  - "Find which commits of a branch are already applied upstream with git cherry -v"
  - "Mark equivalent commits in a log with --cherry-mark, --cherry-pick and --cherry"
sources:
  - title: "git-range-diff"
    url: https://git-scm.com/docs/git-range-diff
  - title: "git-cherry"
    url: https://git-scm.com/docs/git-cherry
  - title: "git-patch-id"
    url: https://git-scm.com/docs/git-patch-id
resources:
  - title: "git-log, history simplification and cherry marks"
    url: https://git-scm.com/docs/git-log#Documentation/git-log.txt---cherry-mark
    kind: reference
    note: "The log options that use patch identity rather than commit identity."
---

## The same work, twice

A series of commits gets reviewed, and the review asks for changes. You rebase, you edit a patch, you reword another, you drop one and add one, and you send the second round.

Every commit in the second round has a different hash from the first, including the ones you never touched — a commit's hash covers its parent, so changing anything anywhere in the series changes every commit after it, and rebasing onto a newer base changes all of them. The reviewer cannot just look at hashes. What they want is a diff of the two rounds, and that is exactly what `git range-diff` is.

Build two rounds of the same work to compare.

```console runnable
$ mkdir -p ~/lab/advanced-git/review

$ cd ~/lab/advanced-git/review

$ git init -q -b main

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the oven list'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Post the rota'
```

Three commits on `main`: the base the first round was written on.

## The first attempt

```console runnable
$ git switch -c rota-v1
Switched to a new branch 'rota-v1'

$ printf 'Front: Open at five\n' > signs.md

$ git add signs.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Add the signs'

$ printf 'Monday: Day Baker\nTuesday: Night Baker\n' > rota.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Fix the Tuesday line'

$ printf 'Timer: 90 seconds a side\n' >> oven.md

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q -a -m 'Note the deck oven timer'

$ printf 'Back: Deliveries only\n' >> signs.md

$ GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' git commit -q -a -m 'Add the back sign'

$ git log --oneline main..rota-v1
6e51bb4 Add the back sign
8bc406f Note the deck oven timer
f9ceb79 Fix the Tuesday line
2b2b6eb Add the signs
```

Four patches on `rota-v1`: a new signs file, a fix to the rota, a note about the oven timer, and a second line in the signs file.

## The base moves, the series is revised

```console runnable
$ git switch main
Switched to branch 'main'

$ printf 'Deliveries leave at six.\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' git commit -q -a -m 'Add the delivery note'

$ git switch -c rota-v2
Switched to a new branch 'rota-v2'

$ printf 'Front: Open at five\n' > signs.md

$ git add signs.md

$ GIT_AUTHOR_DATE='2026-09-28T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-28T07:00:00+00:00' git commit -q -m 'Add the signs'

$ printf 'Monday: Day Baker\nTuesday: Night Baker\nWednesday: Night Baker\n' > rota.md

$ GIT_AUTHOR_DATE='2026-09-29T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-29T07:00:00+00:00' git commit -q -a -m 'Fix the Tuesday line'

$ printf 'Timer: 90 seconds a side\n' >> oven.md

$ GIT_AUTHOR_DATE='2026-09-30T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-30T07:00:00+00:00' git commit -q -a -m 'Time the deck oven'

$ printf 'The yard closes at two.\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-10-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-10-01T07:00:00+00:00' git commit -q -a -m 'Add the closing time'

$ git switch main
Switched to branch 'main'

$ git log --oneline --graph --all
* 65b0060 Add the closing time
* 3b8bbbb Time the deck oven
* 63e8ce8 Fix the Tuesday line
* 603abbf Add the signs
* e208af8 Add the delivery note
| * 6e51bb4 Add the back sign
| * 8bc406f Note the deck oven timer
| * f9ceb79 Fix the Tuesday line
| * 2b2b6eb Add the signs
|/  
* 8d66755 Post the rota
* 9a50de4 Add the oven list
* f49d96f Start the yard book
```

`main` picked up a commit of its own, and `rota-v2` is the revised round written on top of it. In real work this second branch is what comes out of `git rebase` and an interactive rebase pass; it is built directly here so that both rounds survive side by side and can be compared.

The four patches of the second round, against the four of the first: the signs patch is unchanged, the rota fix now adds a Wednesday line as well, the oven commit kept its diff but was reworded, the back sign was dropped, and a closing time was added.

That is the answer. Now get it out of Git rather than out of the narrative.

## Why a plain diff will not tell you

```console runnable
$ git log --oneline main~1..rota-v1
6e51bb4 Add the back sign
8bc406f Note the deck oven timer
f9ceb79 Fix the Tuesday line
2b2b6eb Add the signs

$ git log --oneline main..rota-v2
65b0060 Add the closing time
3b8bbbb Time the deck oven
63e8ce8 Fix the Tuesday line
603abbf Add the signs

$ git diff --stat main~1..rota-v1
 oven.md  | 1 +
 rota.md  | 2 +-
 signs.md | 2 ++
 3 files changed, 4 insertions(+), 1 deletion(-)

$ git diff --stat main..rota-v2
 oven.md  | 1 +
 rota.md  | 3 ++-
 signs.md | 1 +
 yard.md  | 1 +
 4 files changed, 5 insertions(+), 1 deletion(-)
```

The two logs share not one hash, and the subjects almost line up but not quite. The two overall diffs are not comparable either: each is measured against a different base, so `yard.md` shows up in one and not the other for a reason that has nothing to do with the revision — `main` moved.

## git range-diff

```console runnable
$ git range-diff main~1..rota-v1 main..rota-v2
1:  2b2b6eb = 1:  603abbf Add the signs
2:  f9ceb79 ! 2:  63e8ce8 Fix the Tuesday line
    @@ rota.md
      Monday: Day Baker
     -Tuesday: Day Baker
     +Tuesday: Night Baker
    ++Wednesday: Night Baker
3:  8bc406f ! 3:  3b8bbbb Note the deck oven timer
    @@ Metadata
     Author: Hillside Bakery <bakery@example.com>
     
      ## Commit message ##
    -    Note the deck oven timer
    +    Time the deck oven
     
      ## oven.md ##
     @@
4:  6e51bb4 < -:  ------- Add the back sign
-:  ------- > 4:  65b0060 Add the closing time
```

Each line pairs a commit from the first range with a commit from the second, and the character between them is the verdict:

- `=` — same patch, same message. Nothing to review.
- `!` — the pair match up, but something differs. The diff of the two patches follows.
- `<` — in the first round only. Dropped.
- `>` — in the second round only. New.

Pair 2 is the interesting one, and its body takes a moment to read because it is a diff of diffs. There are two columns of markers. The **outer** one, furthest left, is range-diff's own: a space where the two patches agree, `+` where the new patch has a line the old one did not, `-` the other way round. The **inner** one is the patch's own `+`, `-` or space.

So `     -Tuesday: Day Baker` has an outer space and an inner `-`: both rounds remove that line. And `    ++Wednesday: Night Baker` has an outer `+` and an inner `+`: the new round adds a line that the old round did not add at all. One glance, and you know the second round changed the rota fix rather than merely moving it.

Pair 3 shows the other kind of change. Under `## Commit message ##` the old subject is removed and the new one added, and the file section below it is unchanged — reworded, not rewritten.

## Just the markers

```console runnable
$ git range-diff --no-patch main~1..rota-v1 main..rota-v2
1:  2b2b6eb = 1:  603abbf Add the signs
2:  f9ceb79 ! 2:  63e8ce8 Fix the Tuesday line
3:  8bc406f ! 3:  3b8bbbb Note the deck oven timer
4:  6e51bb4 < -:  ------- Add the back sign
-:  ------- > 4:  65b0060 Add the closing time
```

`--no-patch` prints the pairing and nothing else, which is the right first look at a long series: five lines say that one patch was edited, one reworded, one dropped and one added, and the rest are untouched.

## Choosing the two ranges

`git range-diff` takes two ranges, and choosing them is the whole skill. Above, they were `main~1..rota-v1` — the first round, measured from the base it was written on — and `main..rota-v2` — the second round, measured from the base it was written on.

There is a shorthand, and it is worth seeing what it does.

```console runnable
$ git range-diff rota-v1...rota-v2
-:  ------- > 1:  e208af8 Add the delivery note
1:  2b2b6eb = 2:  603abbf Add the signs
2:  f9ceb79 ! 3:  63e8ce8 Fix the Tuesday line
    @@ rota.md
      Monday: Day Baker
     -Tuesday: Day Baker
     +Tuesday: Night Baker
    ++Wednesday: Night Baker
3:  8bc406f ! 4:  3b8bbbb Note the deck oven timer
    @@ Metadata
     Author: Hillside Bakery <bakery@example.com>
     
      ## Commit message ##
    -    Note the deck oven timer
    +    Time the deck oven
     
      ## oven.md ##
     @@
4:  6e51bb4 < -:  ------- Add the back sign
-:  ------- > 5:  65b0060 Add the closing time

$ git merge-base rota-v1 rota-v2
8d66755104b18d0f61e082c4d046dd7c7dbc0356

$ git log --oneline -1 main~1
8d66755 Post the rota
```

`git range-diff rota-v1...rota-v2` uses the merge base of the two branches for both sides. That base is `8d66755`, the commit both rounds started from — but `rota-v2` was written on top of `main`'s newer commit, so measuring it from the merge base drags `Add the delivery note` into the second range, and it shows up as a new patch that nobody wrote.

The shorthand is fine when both rounds sit on the same base. When the base moved — which is most of the time, because moving to a new base is usually why the series was rewritten — name the two ranges yourself. The third form, `git range-diff <base> <rev1> <rev2>`, has the same problem, since it uses one base for both.

## Patch identity

Underneath `range-diff` sits a smaller idea: a patch can have an identity of its own, independent of the commit that carries it.

```console runnable
$ git show rota-v1~1 | git patch-id --stable
e1dd35890b98cdbce0e36e9f8f456a79c5f25652 8bc406f93acbbf73588c359a0e837596da1e007d

$ git show rota-v2~1 | git patch-id --stable
e1dd35890b98cdbce0e36e9f8f456a79c5f25652 3b8bbbb4ba811f0496fe3b5b5985970adf370792

$ git show rota-v1~2 | git patch-id --stable
0189e12f676c93e6bb0b59e8e17d8c9adcc50e70 f9ceb7985e2f06d2a2eff39452986d1496a4989a

$ git show rota-v2~2 | git patch-id --stable
c613c29e1d19dd4dba0a5c5303320947a938c068 63e8ce865e23dbe0c893194a101c03ebd683acbf

$ git log -p main..rota-v2 | git patch-id --stable
5d5bd7975e401e834a358d59eeb99a9a73dc4305 65b00608f09abd1763c3cdfe435a0dae339f9db4
e1dd35890b98cdbce0e36e9f8f456a79c5f25652 3b8bbbb4ba811f0496fe3b5b5985970adf370792
c613c29e1d19dd4dba0a5c5303320947a938c068 63e8ce865e23dbe0c893194a101c03ebd683acbf
4804ac2f491c49061d75b4346968a3a396cb7770 603abbfc08027ed7b965666dd01215305475f200

$ git show rota-v2~1 | git patch-id --unstable
e1dd35890b98cdbce0e36e9f8f456a79c5f25652 3b8bbbb4ba811f0496fe3b5b5985970adf370792
```

`git patch-id` reads a patch on standard input and prints two hashes: the identity of the patch, and the commit it came from. It ignores line numbers and the whitespace of the context, so the same change applied at a different place in a different file version comes out with the same identity.

That is the pair of oven commits — `8bc406f` and `3b8bbbb`, different parents, different messages, different hashes, and the same patch identity `e1dd3589`. The pair of rota commits, where the second round really did add a line, have different identities, which is the machine-checkable version of what `range-diff` drew.

Fed a whole series with `git log -p`, it prints one line per commit. `--stable` makes the identity independent of the order the file sections appear in the patch, which is what you want when comparing patches that different tools produced; `--unstable` reproduces the behaviour Git had before that option existed. For a one-file patch like this one they agree.

## Which patches are already upstream

```console runnable
$ git cherry -v main rota-v2
+ 603abbfc08027ed7b965666dd01215305475f200 Add the signs
+ 63e8ce865e23dbe0c893194a101c03ebd683acbf Fix the Tuesday line
+ 3b8bbbb4ba811f0496fe3b5b5985970adf370792 Time the deck oven
+ 65b00608f09abd1763c3cdfe435a0dae339f9db4 Add the closing time

$ GIT_AUTHOR_DATE='2026-10-02T07:00:00+00:00' GIT_COMMITTER_DATE='2026-10-02T07:00:00+00:00' git cherry-pick rota-v2~3
[main fe2bcbf] Add the signs
 Date: Mon Sep 28 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)
 create mode 100644 signs.md

$ git log --oneline -2
fe2bcbf Add the signs
e208af8 Add the delivery note

$ git cherry -v main rota-v2
- 603abbfc08027ed7b965666dd01215305475f200 Add the signs
+ 63e8ce865e23dbe0c893194a101c03ebd683acbf Fix the Tuesday line
+ 3b8bbbb4ba811f0496fe3b5b5985970adf370792 Time the deck oven
+ 65b00608f09abd1763c3cdfe435a0dae339f9db4 Add the closing time

$ git cherry main rota-v2
- 603abbfc08027ed7b965666dd01215305475f200
+ 63e8ce865e23dbe0c893194a101c03ebd683acbf
+ 3b8bbbb4ba811f0496fe3b5b5985970adf370792
+ 65b00608f09abd1763c3cdfe435a0dae339f9db4
```

`git cherry -v <upstream> <head>` lists the commits in `<head>` that are not in `<upstream>`, and marks each one by patch identity: `+` means upstream has nothing with that patch identity, `-` means it already does.

Before the cherry-pick, all four patches of the second round are `+`. After `Add the signs` is picked onto `main` — as a new commit, `fe2bcbf`, with its own hash — the same command marks the original `-`. Git is not comparing commits here. It is comparing patches, which is the only way to notice that work has already landed in a different shape.

That is the question to ask before resending a series: which of these does the other side already have?

## Marking equivalence in the log

```console runnable
$ git log --oneline --left-right main...rota-v2
< fe2bcbf Add the signs
> 65b0060 Add the closing time
> 3b8bbbb Time the deck oven
> 63e8ce8 Fix the Tuesday line
> 603abbf Add the signs

$ git log --oneline --left-right --cherry-mark main...rota-v2
= fe2bcbf Add the signs
> 65b0060 Add the closing time
> 3b8bbbb Time the deck oven
> 63e8ce8 Fix the Tuesday line
= 603abbf Add the signs

$ git log --oneline --left-right --cherry-pick main...rota-v2
> 65b0060 Add the closing time
> 3b8bbbb Time the deck oven
> 63e8ce8 Fix the Tuesday line

$ git log --oneline --cherry main...rota-v2
+ 65b0060 Add the closing time
+ 3b8bbbb Time the deck oven
+ 63e8ce8 Fix the Tuesday line
= 603abbf Add the signs
```

`git log --left-right main...rota-v2` walks the symmetric difference — commits on one side or the other but not both — and marks which side each is on. Plain, it lists the cherry-picked commit on the left and all four of the series on the right, as though nothing were shared.

`--cherry-mark` replaces the mark with `=` for a commit that has an equivalent on the other side, so the duplicated pair is immediately visible. `--cherry-pick` goes further and leaves those out altogether, which is the honest answer to "what is genuinely only on this branch". `--cherry` is the shorthand for the common case: right side only, equivalents marked, merges skipped.

## Where that leaves the repository

```console runnable
$ git range-diff --no-patch main~1..rota-v1 main..rota-v2
1:  2b2b6eb = 1:  603abbf Add the signs
2:  f9ceb79 ! 2:  63e8ce8 Fix the Tuesday line
3:  8bc406f ! 3:  3b8bbbb Note the deck oven timer
4:  6e51bb4 < -:  ------- Add the back sign
-:  ------- > 4:  65b0060 Add the closing time

$ git log --oneline --graph --all
* fe2bcbf Add the signs
| * 65b0060 Add the closing time
| * 3b8bbbb Time the deck oven
| * 63e8ce8 Fix the Tuesday line
| * 603abbf Add the signs
|/  
* e208af8 Add the delivery note
| * 6e51bb4 Add the back sign
| * 8bc406f Note the deck oven timer
| * f9ceb79 Fix the Tuesday line
| * 2b2b6eb Add the signs
|/  
* 8d66755 Post the rota
* 9a50de4 Add the oven list
* f49d96f Start the yard book

$ git branch -v
* main    fe2bcbf Add the signs
  rota-v1 6e51bb4 Add the back sign
  rota-v2 65b0060 Add the closing time

$ git status --short
```

Two rounds of the same series, one of their patches now also on `main`, and no commit touched by the comparison itself — every tool in this lesson reads.

## What to remember

A rewritten series shares no hashes with the round before it, so compare patches, not commits.

`git range-diff <range1> <range2>` pairs them up and prints `=` for untouched, `!` with a diff of diffs for changed, `<` for dropped and `>` for added; `--no-patch` gives the pairing alone. In the diff of diffs the outer column is range-diff's own and the inner column belongs to the patch. Name both ranges from the base each round was written on; the `<rev1>...<rev2>` shorthand uses one merge base for both and will show the base's own commits as new patches.

`git patch-id --stable` turns a patch into an identity that survives rebasing, and `git cherry -v <upstream> <head>` uses that identity to mark what is already applied upstream with `-`. The same idea reaches `git log` through `--cherry-mark`, `--cherry-pick` and `--cherry`.

How the second round gets made in the first place — rebasing, amending, reordering, splitting — is [[rewriting-history]]. Sending rounds of a series by mail, where `git format-patch --range-diff` attaches exactly this comparison to the cover letter, is [[email-and-patches]], and doing the same thing through a forge's review interface is [[hosted-project-workflows]].

```quiz
id: review-equals-marker
question: "In git range-diff output, a pair is marked =. What does that mean?"
options:
  - text: "Both commits carry the same patch and the same message, so there is nothing to review in that pair"
    correct: true
  - "Both commits have the same hash"
  - "The patches differ but the messages match"
  - "range-diff could not pair that commit with anything"
explain: "Pairing is by similarity, and = is the verdict that the pair is identical in content and message. The hashes are different — that is the normal state of a rewritten series."
```

```quiz
id: review-three-dot
question: "git range-diff rota-v1...rota-v2 lists a commit nobody in the series wrote. Why?"
options:
  - text: "The shorthand measures both sides from the merge base, so a commit the second round's base gained falls inside the second range"
    correct: true
  - "range-diff always includes the merge base itself"
  - "The second branch is corrupt"
  - "The commit has the same patch identity as one in the series"
explain: "One base for both sides only works when both rounds sit on the same base. Once the second round has been rebased onto something newer, name the two ranges explicitly."
```

```quiz
id: review-cherry-minus
question: "git cherry -v main topic prints a line starting with -. What has Git found?"
options:
  - text: "A commit on topic whose patch identity already exists somewhere in main, even though the commit itself does not"
    correct: true
  - "A commit that was deleted from topic"
  - "A commit that conflicts with main"
  - "A commit that is older than main's tip"
explain: "git cherry compares patch identities, not commits. A - is work that has already landed upstream in some other commit, typically through a cherry-pick or an applied patch."
```

```quiz
id: review-patch-id-equal
question: "Two commits with different hashes print the same patch id. What follows?"
options:
  - text: "Their diffs are the same once line numbers and context position are ignored; the messages, parents and dates may all differ"
    correct: true
  - "They are the same commit"
  - "One is an ancestor of the other"
  - "Their trees are identical"
explain: "A patch identity covers the change, not the commit that carries it or the state it lands in. That is what makes it survive a rebase, and what git cherry and --cherry-mark are built on."
```

```task
id: review-compare-the-rounds
title: Compare the two rounds
goal: |
  `~/lab/advanced-git/rounds/` holds a repository with two rounds of the same patch series: `rota-v1`, written on the commit before `main`'s tip, and `rota-v2`, written on `main`'s tip.

  Produce the one-line-per-pair comparison of the two rounds — no patches, just the pairing and the markers — and save it in `rounds.txt` at the top of the repository.

  Measure each round from the base it was written on, so that `main`'s own commit stays out of the comparison.
hints:
  - 'git range-diff takes two ranges: the first round is main~1..rota-v1.'
  - 'The second round was written on main itself, so its range is main..rota-v2.'
  - '--no-patch drops the diffs of diffs and leaves the pairing.'
setup: |
  REV_DIR=/home/learner/lab/advanced-git/rounds
  @include shared/rev-start.sh
checks:
  - name: The pairing is right
    run: cat /home/learner/lab/advanced-git/rounds/rounds.txt
    expect: |
      1:  2b2b6eb = 1:  603abbf Add the signs
      2:  f9ceb79 ! 2:  63e8ce8 Fix the Tuesday line
      3:  8bc406f ! 3:  3b8bbbb Note the deck oven timer
      4:  6e51bb4 < -:  ------- Add the back sign
      -:  ------- > 4:  65b0060 Add the closing time
  - name: Nothing in the repository was changed to get it
    run: cd /home/learner/lab/advanced-git/rounds && git status --short && git log --format=%s -1 main
    expect: |
      ?? rounds.txt
      Add the delivery note
solution: |
  cd /home/learner/lab/advanced-git/rounds
  git range-diff --no-patch main~1..rota-v1 main..rota-v2
  git range-diff --no-patch main~1..rota-v1 main..rota-v2 > rounds.txt
  cat rounds.txt
```

```task
id: review-find-the-edited-patch
title: Find the patch that really changed
goal: |
  `~/lab/advanced-git/edited/` holds the same two rounds. Two of the pairs are marked `!`, but only one of them had its diff changed — the other was merely reworded.

  Save the full comparison, with the diffs of diffs, in `full.txt` at the top of the repository, and write the full forty-character hash of the second round's version of the patch whose diff changed into `edited.txt`.
hints:
  - 'git range-diff without --no-patch prints the diff of diffs under each changed pair.'
  - 'A pair whose body only shows a change under ## Commit message ## was reworded, not edited.'
  - 'git rev-parse turns the short hash range-diff printed into the full one.'
setup: |
  REV_DIR=/home/learner/lab/advanced-git/edited
  @include shared/rev-start.sh
checks:
  - name: The comparison shows the added line
    run: cd /home/learner/lab/advanced-git/edited && grep -c '^    ++Wednesday' full.txt && grep -c 'Commit message' full.txt
    expect: |
      1
      1
  - name: The edited patch is the Tuesday fix of the second round
    run: cd /home/learner/lab/advanced-git/edited && cat edited.txt && git log --format=%s -1 "$(cat edited.txt)"
    expect: |
      63e8ce865e23dbe0c893194a101c03ebd683acbf
      Fix the Tuesday line
solution: |
  cd /home/learner/lab/advanced-git/edited
  git range-diff main~1..rota-v1 main..rota-v2 > full.txt
  cat full.txt
  git rev-parse rota-v2~2 > edited.txt
  cat edited.txt
```

```task
id: review-what-landed-already
title: Spot the patch that already landed
goal: |
  `~/lab/advanced-git/landed/` holds the same two rounds, with `main` checked out.

  Apply the second round's first patch — `Add the signs` — to `main` as a commit of its own, leaving the branches alone. Then save the marked list of the second round's patches, with their subjects, in `cherry.txt` at the top of the repository.

  The list must show that the signs patch is already upstream while the other three are not.
hints:
  - 'git cherry-pick rota-v2~3 applies that one commit to the branch you are on.'
  - 'git cherry -v <upstream> <head> marks each commit of <head> that is missing from <upstream> with a plus.'
  - 'A minus is a commit whose patch is already upstream under another hash.'
setup: |
  REV_DIR=/home/learner/lab/advanced-git/landed
  @include shared/rev-start.sh
checks:
  - name: The patch landed on main as a new commit
    run: cd /home/learner/lab/advanced-git/landed && git log --format=%s -2 main && git rev-list --count main && cat signs.md
    expect: |
      Add the signs
      Add the delivery note
      5
      Front: Open at five
  - name: The list marks the one that already landed, and the branches were left alone
    run: cd /home/learner/lab/advanced-git/landed && cat cherry.txt && git log --format=%h -1 rota-v1 && git log --format=%h -1 rota-v2
    expect: |
      - 603abbfc08027ed7b965666dd01215305475f200 Add the signs
      + 63e8ce865e23dbe0c893194a101c03ebd683acbf Fix the Tuesday line
      + 3b8bbbb4ba811f0496fe3b5b5985970adf370792 Time the deck oven
      + 65b00608f09abd1763c3cdfe435a0dae339f9db4 Add the closing time
      6e51bb4
      65b0060
solution: |
  cd /home/learner/lab/advanced-git/landed
  git cherry-pick rota-v2~3
  git log --oneline -2
  git cherry -v main rota-v2
  git cherry -v main rota-v2 > cherry.txt
  cat cherry.txt
```

```task
id: review-prove-it-with-patch-ids
title: Prove it with patch identities
goal: |
  `~/lab/advanced-git/ids/` holds the same two rounds, and the signs patch has already been applied to `main` as a separate commit.

  Prove that `main`'s tip and `rota-v2~3` carry the same patch although they are different commits. Write the two patch identity lines into `ids.txt` at the top of the repository — `main`'s first, `rota-v2~3`'s second — using the form that does not depend on the order of the file sections in a patch.
hints:
  - 'git patch-id reads a patch on standard input, so pipe git show into it.'
  - 'The form that does not depend on section order is --stable.'
  - 'Append the second line rather than overwriting the first.'
setup: |
  REV_DIR=/home/learner/lab/advanced-git/ids
  REV_SHAPE=picked
  @include shared/rev-start.sh
checks:
  - name: Both lines are there, in order
    run: cat /home/learner/lab/advanced-git/ids/ids.txt
    expect: |
      4804ac2f491c49061d75b4346968a3a396cb7770 fe2bcbf04a34a3250c7f47e8c7c19422975b462e
      4804ac2f491c49061d75b4346968a3a396cb7770 603abbfc08027ed7b965666dd01215305475f200
  - name: One patch, two commits
    run: cd /home/learner/lab/advanced-git/ids && cut -d' ' -f1 ids.txt | sort -u | wc -l && cut -d' ' -f2 ids.txt | sort -u | wc -l
    expect: |
      1
      2
solution: |
  cd /home/learner/lab/advanced-git/ids
  git show main | git patch-id --stable > ids.txt
  git show rota-v2~3 | git patch-id --stable >> ids.txt
  cat ids.txt
```
