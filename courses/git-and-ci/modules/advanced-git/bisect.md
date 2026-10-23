---
id: bisect
title: Finding bugs with bisect
summary: "Something worked a month ago and does not work now, and there are sixteen commits in between. git bisect turns that into a binary search: mark one commit good and one bad, and Git checks out the middle one and asks. Four questions instead of sixteen. Then git bisect run hands the questions to a script, git bisect skip deals with commits that cannot be tested, and git bisect log and replay make a hunt repeatable."
minutes: 50
objectives:
  - "Mark the ends of a search with git bisect start, git bisect bad and git bisect good"
  - "Answer each step by hand and read what Git reports when it narrows to one commit"
  - "Skip a commit that cannot be tested, and explain what git bisect skip does to the search"
  - "Automate the whole hunt with git bisect run and a test script that exits 0, 1 or 125"
  - "Save a hunt with git bisect log and repeat it with git bisect replay"
  - "Rename the two states with --term-old and --term-new, and end a hunt with git bisect reset"
sources:
  - title: "git-bisect"
    url: https://git-scm.com/docs/git-bisect
  - title: "Pro Git, Debugging with Git"
    url: https://git-scm.com/book/en/v2/Git-Tools-Debugging-with-Git
resources:
  - title: "Fighting regressions with git bisect"
    url: https://git-scm.com/docs/git-bisect-lk2009
    kind: reference
    note: "The long version, including how to bisect when the test itself is the thing that changed."
---

## A total that is wrong

The yard keeps a price list and a one-line script that adds it up. It used to print the total to two decimal places. Today it does not, and nobody remembers touching it.

Here is the repository, built from scratch so that every commit in it is known. It is sixteen commits of ordinary work: a diary that gets a line most days, and a couple of changes to the script itself.

```console runnable
$ mkdir -p ~/lab/advanced-git/regression

$ cd ~/lab/advanced-git/regression

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf "sourdough:4.20\nrye:3.80\nseeded:4.50\ncheese pasty:3.60\ncarrot slice:4.40\n" > prices.txt

$ cat > total.sh <<'SH'
#!/bin/sh
# Add up the counter price list.
awk -F: '{ total += $2 } END { printf "%.2f\n", total }' prices.txt
SH

$ sh total.sh
20.50

$ git add -A

$ GIT_AUTHOR_DATE="2026-09-01T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-01T07:00:00+00:00" git commit -q -m "Start the price total"

$ printf "Monday: ovens on at five.\n" > diary.md

$ git add -A

$ GIT_AUTHOR_DATE="2026-09-02T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-02T07:00:00+00:00" git commit -q -m "Open the yard diary"

$ i=3

$ for day in Tuesday Wednesday Thursday Friday Saturday Sunday; do
  printf "%s: nothing out of the ordinary.\n" "$day" >> diary.md
  git add -A
  GIT_AUTHOR_DATE="2026-09-0${i}T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-0${i}T07:00:00+00:00" git commit -q -m "Note $day in the diary"
  i=$((i + 1))
done

$ cat > total.sh <<'SH'
#!/bin/sh
# Add up the counter price list.
awk -F: '{ total += $2 } END { print total }' prices.txt
SH

$ git add -A

$ GIT_AUTHOR_DATE="2026-09-09T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-09T07:00:00+00:00" git commit -q -m "Tidy the total script"

$ mkdir bin

$ git mv total.sh bin/total.sh

$ git add -A

$ GIT_AUTHOR_DATE="2026-09-10T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-10T07:00:00+00:00" git commit -q -m "Move the total script into bin"

$ cat > total.sh <<'SH'
#!/bin/sh
# Add up the counter price list, wherever it now lives.
exec sh bin/total.sh
SH

$ git add -A

$ GIT_AUTHOR_DATE="2026-09-11T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-11T07:00:00+00:00" git commit -q -m "Call the moved script from the top level"

$ i=12

$ for day in Wednesday Thursday Friday Saturday Sunday; do
  printf "Second %s: nothing out of the ordinary.\n" "$day" >> diary.md
  git add -A
  GIT_AUTHOR_DATE="2026-09-${i}T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-${i}T07:00:00+00:00" git commit -q -m "Note the second $day in the diary"
  i=$((i + 1))
done

$ git log --oneline
9726767 Note the second Sunday in the diary
62bba67 Note the second Saturday in the diary
d7a2a57 Note the second Friday in the diary
59c6cba Note the second Thursday in the diary
ab11d94 Note the second Wednesday in the diary
e3ae60d Call the moved script from the top level
7ace116 Move the total script into bin
ee84143 Tidy the total script
0078e96 Note Sunday in the diary
c86e6dd Note Saturday in the diary
09742af Note Friday in the diary
93c67b2 Note Thursday in the diary
0335447 Note Wednesday in the diary
dde8696 Note Tuesday in the diary
7ae2fb9 Open the yard diary
b7084b2 Start the price total
```

The loop is the quick way to make a series of commits that differ only in a diary line; sixteen of them typed out one at a time would say nothing extra. `GIT_AUTHOR_DATE` and `GIT_COMMITTER_DATE` fix the dates so that the hashes in this lesson are the hashes you get.

## When did it break?

```console runnable
$ sh total.sh
20.5

$ git show b7084b2:total.sh
#!/bin/sh
# Add up the counter price list.
awk -F: '{ total += $2 } END { printf "%.2f\n", total }' prices.txt

$ git show b7084b2:total.sh | sh
20.50

$ git log --oneline | wc -l
16
```

`20.5` is the symptom. `git show b7084b2:total.sh` prints the version of the file that the first commit holds — `git show <commit>:<path>` reads a file out of history without checking anything out — and piping it into `sh` runs that old version against today's `prices.txt`. It prints `20.50`. So the data is fine and the script changed.

Sixteen commits. Checking them one at a time, oldest first, is sixteen checkouts and sixteen runs in the worst case. Halving the range instead takes four, because four doublings get you past sixteen. That is what `git bisect` does, and the saving grows the way a logarithm does: a thousand commits is ten questions.

## Marking the two ends

A bisect needs two commits to start from: one where the thing works, and one where it does not. Everything in between is the search space.

```console runnable
$ git bisect start
status: waiting for both good and bad commits

$ git bisect bad
status: waiting for good commit(s), bad commit known

$ git bisect good b7084b2
Bisecting: 7 revisions left to test after this (roughly 3 steps)
[0078e961cc697230f3f3bcecf7c715bfba663300] Note Sunday in the diary

$ git status
HEAD detached at 0078e96
You are currently bisecting, started from branch 'main'.
  (use "git bisect reset" to get back to the original branch)

nothing to commit, working tree clean

$ git bisect view --oneline
9726767 Note the second Sunday in the diary
62bba67 Note the second Saturday in the diary
d7a2a57 Note the second Friday in the diary
59c6cba Note the second Thursday in the diary
ab11d94 Note the second Wednesday in the diary
e3ae60d Call the moved script from the top level
7ace116 Move the total script into bin
ee84143 Tidy the total script
0078e96 Note Sunday in the diary
c86e6dd Note Saturday in the diary
09742af Note Friday in the diary
93c67b2 Note Thursday in the diary
0335447 Note Wednesday in the diary
dde8696 Note Tuesday in the diary
7ae2fb9 Open the yard diary
```

`git bisect start` begins a session. `git bisect bad` with no argument means "the commit I am on is bad", which is `main` at the tip. `git bisect good b7084b2` names the other end.

As soon as Git has both ends it works out the midpoint, checks it out, and tells you how much is left: `Bisecting: 7 revisions left to test after this (roughly 3 steps)`. That is the whole user interface. You are now on a detached HEAD at the commit Git wants an answer about, and `git status` says so, along with the reminder that `git bisect reset` is how you leave.

`git bisect view --oneline` lists the commits still under suspicion — everything reachable from the bad end that is not reachable from the good one. Fifteen commits, one of which is the first bad one.

## Walking the halves

The answer at each step is whatever your test says. Here the test is running the script and looking at the output: `20.50` is good, anything else is bad.

```console runnable
$ sh total.sh
20.50

$ git bisect good
Bisecting: 3 revisions left to test after this (roughly 2 steps)
[ab11d94ca40287b37eea99649b29f02c092fb6bb] Note the second Wednesday in the diary

$ sh total.sh
20.5

$ git bisect bad
Bisecting: 1 revision left to test after this (roughly 1 step)
[7ace1165e9861def75a26f44dd33eb15a7d4f355] Move the total script into bin

$ sh total.sh; echo "exit $?"
sh: 0: cannot open total.sh: No such file
exit 2

$ ls
bin
diary.md
prices.txt

$ git bisect skip
Bisecting: 1 revision left to test after this (roughly 1 step)
[e3ae60d7fbf1178ad2ed39fd73e9856115a2ba69] Call the moved script from the top level

$ sh total.sh
20.5

$ git bisect bad
Bisecting: 0 revisions left to test after this (roughly 1 step)
[ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd] Tidy the total script

$ sh total.sh
20.5

$ git bisect bad
ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd is the first bad commit
commit ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd
Author: Hillside Bakery <bakery@example.com>
Date:   Wed Sep 9 07:00:00 2026 +0000

    Tidy the total script

 total.sh | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
```

Four answers and it is over. Read what happened at each step:

- `0078e96 Note Sunday in the diary` prints `20.50`, so it is good, and everything older than it is out of the search. `7 revisions left` becomes `3`.
- `ab11d94 Note the second Wednesday in the diary` prints `20.5`, so it is bad, and everything newer than it is out. `3` becomes `1`.
- `7ace116 Move the total script into bin` cannot be tested at all: at that commit there is no `total.sh` at the top level, so the shell cannot open it and the command fails with status 2. This is what `git bisect skip` is for — it tells Git "I cannot answer about this one, give me a different one". Git picks the neighbouring commit instead.
- `e3ae60d Call the moved script from the top level` prints `20.5`: bad.
- `ee84143 Tidy the total script` prints `20.5`: bad, and there is nothing left between it and the last good commit.

So Git names it. `ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd is the first bad commit`, with the commit shown in full underneath — and the diffstat says `total.sh | 2 +-`, one line changed. That is the commit that replaced `printf "%.2f\n", total` with `print total`.

A skipped commit does not vanish from the search; it stays in the range as an unknown. If the first bad commit turns out to be one Git could not rule out, it says so, listing every candidate rather than naming one.

## The log, and getting out

```console runnable
$ git bisect log
git bisect start
# status: waiting for both good and bad commits
# bad: [9726767feaea665580883bc4298173c77a94c686] Note the second Sunday in the diary
git bisect bad 9726767feaea665580883bc4298173c77a94c686
# status: waiting for good commit(s), bad commit known
# good: [b7084b22400abd4223c02b5c5d153af0557aec5e] Start the price total
git bisect good b7084b22400abd4223c02b5c5d153af0557aec5e
# good: [0078e961cc697230f3f3bcecf7c715bfba663300] Note Sunday in the diary
git bisect good 0078e961cc697230f3f3bcecf7c715bfba663300
# bad: [ab11d94ca40287b37eea99649b29f02c092fb6bb] Note the second Wednesday in the diary
git bisect bad ab11d94ca40287b37eea99649b29f02c092fb6bb
# skip: [7ace1165e9861def75a26f44dd33eb15a7d4f355] Move the total script into bin
git bisect skip 7ace1165e9861def75a26f44dd33eb15a7d4f355
# bad: [e3ae60d7fbf1178ad2ed39fd73e9856115a2ba69] Call the moved script from the top level
git bisect bad e3ae60d7fbf1178ad2ed39fd73e9856115a2ba69
# bad: [ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd] Tidy the total script
git bisect bad ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd
# first bad commit: [ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd] Tidy the total script

$ git bisect log > hunt.txt

$ git bisect reset
Previous HEAD position was ee84143 Tidy the total script
Switched to branch 'main'

$ git log --oneline -1
9726767 Note the second Sunday in the diary

$ git status --short
?? hunt.txt
```

`git bisect log` prints the session as a list of commands that would reproduce it, with a comment line before each one saying what was decided. It is worth saving before you finish, both as a record of what you tested and as the input to `git bisect replay`.

`git bisect reset` ends the session: it puts HEAD back on the branch you started from and removes the bisect state. Until you run it you are on a detached HEAD, and the repository will keep reminding you.

## Letting a script answer

Answering by hand is fine for four questions about a one-line script. It is not fine for thirty questions about something that takes a minute to build. `git bisect run <command>` runs the command at each step and reads its exit status instead of asking you.

The status is the whole interface, and it has three parts:

- `0` means good.
- `1` to `127`, apart from `125`, means bad.
- `125` means this commit cannot be tested — the same as `git bisect skip`.
- `128` and above aborts the bisect, which is how a test says "something is badly wrong, stop".

```console runnable
$ cat > test.sh <<'SH'
#!/bin/sh
# 0 means good, 1 means bad, 125 means this commit cannot be tested.
[ -f total.sh ] || exit 125
test "$(sh total.sh)" = "20.50"
SH

$ sh test.sh; echo "exit $?"
exit 1

$ git bisect start HEAD b7084b2
Bisecting: 7 revisions left to test after this (roughly 3 steps)
[0078e961cc697230f3f3bcecf7c715bfba663300] Note Sunday in the diary

$ git bisect run sh test.sh
running 'sh' 'test.sh'
Bisecting: 3 revisions left to test after this (roughly 2 steps)
[ab11d94ca40287b37eea99649b29f02c092fb6bb] Note the second Wednesday in the diary
running 'sh' 'test.sh'
Bisecting: 1 revision left to test after this (roughly 1 step)
[7ace1165e9861def75a26f44dd33eb15a7d4f355] Move the total script into bin
running 'sh' 'test.sh'
Bisecting: 1 revision left to test after this (roughly 1 step)
[e3ae60d7fbf1178ad2ed39fd73e9856115a2ba69] Call the moved script from the top level
running 'sh' 'test.sh'
Bisecting: 0 revisions left to test after this (roughly 1 step)
[ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd] Tidy the total script
running 'sh' 'test.sh'
ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd is the first bad commit
commit ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd
Author: Hillside Bakery <bakery@example.com>
Date:   Wed Sep 9 07:00:00 2026 +0000

    Tidy the total script

 total.sh | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
bisect found first bad commit

$ git bisect reset
Previous HEAD position was ee84143 Tidy the total script
Switched to branch 'main'
```

The script is three lines: refuse to answer if `total.sh` is not there, otherwise compare the output with `20.50`. `test` exits `0` when the comparison holds and `1` when it does not, which is exactly what `git bisect run` wants, so there is nothing else to write.

`test.sh` is not committed. That matters: `git bisect` checks out a different commit at every step, and an untracked file is left alone by a checkout while a tracked one would be replaced by whatever that commit holds — or would stop the checkout. Keep the test outside the commits being tested, either untracked like this or somewhere else on disk entirely.

The run took the same five steps the hand walk took, skipped the same commit for the same reason, and named the same commit. `running 'sh' 'test.sh'` is Git echoing the command before each step, and `bisect found first bad commit` is the line that says the run ended properly rather than by running out of commits.

## Replaying a hunt

```console runnable
$ cat hunt.txt
git bisect start
# status: waiting for both good and bad commits
# bad: [9726767feaea665580883bc4298173c77a94c686] Note the second Sunday in the diary
git bisect bad 9726767feaea665580883bc4298173c77a94c686
# status: waiting for good commit(s), bad commit known
# good: [b7084b22400abd4223c02b5c5d153af0557aec5e] Start the price total
git bisect good b7084b22400abd4223c02b5c5d153af0557aec5e
# good: [0078e961cc697230f3f3bcecf7c715bfba663300] Note Sunday in the diary
git bisect good 0078e961cc697230f3f3bcecf7c715bfba663300
# bad: [ab11d94ca40287b37eea99649b29f02c092fb6bb] Note the second Wednesday in the diary
git bisect bad ab11d94ca40287b37eea99649b29f02c092fb6bb
# skip: [7ace1165e9861def75a26f44dd33eb15a7d4f355] Move the total script into bin
git bisect skip 7ace1165e9861def75a26f44dd33eb15a7d4f355
# bad: [e3ae60d7fbf1178ad2ed39fd73e9856115a2ba69] Call the moved script from the top level
git bisect bad e3ae60d7fbf1178ad2ed39fd73e9856115a2ba69
# bad: [ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd] Tidy the total script
git bisect bad ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd
# first bad commit: [ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd] Tidy the total script

$ git bisect replay hunt.txt
status: waiting for both good and bad commits
ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd is the first bad commit
commit ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd
Author: Hillside Bakery <bakery@example.com>
Date:   Wed Sep 9 07:00:00 2026 +0000

    Tidy the total script

 total.sh | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git bisect reset
Already on 'main'
```

`git bisect replay <file>` reads a log back and re-runs the decisions in it. Nothing is re-tested — the file already holds the answers — so it finishes immediately at the same verdict.

It is most useful when a hunt went wrong. If you answered one step incorrectly, you can edit that line out of the log file and replay the rest, instead of starting from nothing.

## Your own words for good and bad

`good` and `bad` are awkward when the thing you are looking for is not a bug. If you are hunting for the commit where a file first appeared, or where an output format changed, neither end is bad.

```console runnable
$ git bisect start --term-old=works --term-new=broken
status: waiting for both good and bad commits

$ git bisect terms
Your current terms are works for the old state
and broken for the new state.

$ git bisect broken
status: waiting for good commit(s), bad commit known

$ git bisect works b7084b2
Bisecting: 7 revisions left to test after this (roughly 3 steps)
[0078e961cc697230f3f3bcecf7c715bfba663300] Note Sunday in the diary

$ git bisect run sh test.sh
running 'sh' 'test.sh'
Bisecting: 3 revisions left to test after this (roughly 2 steps)
[ab11d94ca40287b37eea99649b29f02c092fb6bb] Note the second Wednesday in the diary
running 'sh' 'test.sh'
Bisecting: 1 revision left to test after this (roughly 1 step)
[7ace1165e9861def75a26f44dd33eb15a7d4f355] Move the total script into bin
running 'sh' 'test.sh'
Bisecting: 1 revision left to test after this (roughly 1 step)
[e3ae60d7fbf1178ad2ed39fd73e9856115a2ba69] Call the moved script from the top level
running 'sh' 'test.sh'
Bisecting: 0 revisions left to test after this (roughly 1 step)
[ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd] Tidy the total script
running 'sh' 'test.sh'
ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd is the first broken commit
commit ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd
Author: Hillside Bakery <bakery@example.com>
Date:   Wed Sep 9 07:00:00 2026 +0000

    Tidy the total script

 total.sh | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
bisect found first bad commit

$ git bisect reset
Previous HEAD position was ee84143 Tidy the total script
Switched to branch 'main'
```

`--term-old` and `--term-new` rename the two states for the session, and from then on `git bisect works` and `git bisect broken` are the commands. `git bisect terms` prints which is which, for when you come back to a half-finished hunt. The verdict uses your words too: `is the first broken commit`.

Git also accepts `old` and `new` as built-in synonyms without any setup, which is enough most of the time.

## Fixing it

```console runnable
$ cat > bin/total.sh <<'SH'
#!/bin/sh
# Add up the counter price list.
awk -F: '{ total += $2 } END { printf "%.2f\n", total }' prices.txt
SH

$ sh total.sh
20.50

$ sh test.sh; echo "exit $?"
exit 0

$ git add bin/total.sh

$ GIT_AUTHOR_DATE="2026-09-17T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-17T07:00:00+00:00" git commit -q -m "Put the two decimal places back in the total"

$ git log --oneline -2
5033e5d Put the two decimal places back in the total
9726767 Note the second Sunday in the diary

$ git status --short
?? hunt.txt
?? test.sh
```

Two decimal places back, the test passes, and the fix is one commit on top. Finding the commit was the work; the change itself was obvious once the diffstat said `total.sh | 2 +-`.

`git status --short` still lists `hunt.txt` and `test.sh` as untracked, which is right — they are the hunt, not the project. The repository has one more commit and nothing else has moved.

## What to remember

`git bisect start`, then one `bad` and one `good`, and Git checks out the middle commit and waits. Answer with `git bisect good` or `git bisect bad` until it names the first bad commit, then `git bisect reset` to put yourself back.

`git bisect skip` is the answer for a commit you cannot test; `125` is the same answer from a script. `git bisect run <command>` is how you stop answering by hand, and the command's exit status is the entire protocol.

`git bisect log` records the hunt and `git bisect replay` repeats it. `--term-old` and `--term-new` let you hunt for something other than a bug.

The whole thing rests on having a test you can run at an old commit — which is a reason to keep tests cheap to run and independent of the rest of the project, and a thread picked up again in [[testing-in-pipelines]]. For hunting through history by hand, without a test to run, [[inspecting-history]] has the searching commands, and [[debugging-and-automation]] goes further into scripting Git itself.

```quiz
id: bisect-how-many
question: "A branch has about a thousand commits between a known good one and a known bad one. Roughly how many commits will git bisect ask you to test?"
options:
  - text: "About ten, because each answer halves the range"
    correct: true
  - "About a thousand, one for each commit"
  - "About five hundred, half of them"
  - "It depends on where the bad commit is in the range"
explain: "Each answer throws away half of what is left, so the number of questions is the number of times you can halve a thousand: about ten. Where the bad commit sits changes which commits get tested, not how many."
```

```quiz
id: bisect-exit-codes
question: "In git bisect run, what does a test script exiting with status 125 mean?"
options:
  - text: "This commit cannot be tested, so skip it"
    correct: true
  - "The test passed, so the commit is good"
  - "The test failed, so the commit is bad"
  - "Stop the bisect immediately"
explain: "0 is good and 1 to 127 is bad, except 125, which is reserved for 'cannot tell' and does the same thing as git bisect skip. 128 and above aborts the session."
```

```quiz
id: bisect-untracked-test
question: "Why should the test script used by git bisect run not be committed to the repository being bisected?"
options:
  - text: "Each step checks out a different commit, which would replace or remove a tracked test script; an untracked one is left alone"
    correct: true
  - "Git refuses to run a script that is tracked in the repository"
  - "A committed script would change the hashes Git is searching through"
  - "git bisect run always looks for the script outside the working tree"
explain: "A checkout replaces tracked files with whatever the commit holds, so a tracked test would turn into the old version of itself, or disappear. Untracked files survive the checkouts, which is why the test lives beside the repository rather than in it."
```

```quiz
id: bisect-reset
question: "What does git bisect reset do?"
options:
  - text: "Ends the session, removes the bisect state and puts HEAD back on the branch the hunt started from"
    correct: true
  - "Discards the answers so far and starts the same hunt again from the beginning"
  - "Marks the current commit as neither good nor bad"
  - "Undoes the commit that the bisect identified"
explain: "It is how you leave. Until it runs you are on a detached HEAD in the middle of a search, and git status keeps saying so. To start the same hunt again, reset first and then start again — or replay a saved log."
```

```task
id: bisect-by-hand
title: Find the first bad commit by hand
goal: |
  `~/lab/advanced-git/hunt/` holds sixteen commits of yard work. `sh total.sh` should print `20.50`, and at the tip it prints something else. The first commit, `b7084b2`, is known to be good.

  Find the first commit where the output stopped being `20.50`, answering each step yourself.

  Write the short hash of that commit — seven characters, as `git rev-parse --short` prints it — into `culprit.txt`, and leave the repository back on `main` with the bisect session finished.
setup: |
  BISECT_DIR=/home/learner/lab/advanced-git/hunt
  @include shared/bisect-start.sh
hints:
  - 'git bisect start, then git bisect bad for the tip and git bisect good b7084b2 for the other end.'
  - 'At each step run sh total.sh and answer git bisect good or git bisect bad.'
  - 'When Git names the commit you are standing on it, so git rev-parse --short HEAD is the hash to save; then git bisect reset.'
checks:
  - name: culprit.txt names the first bad commit
    run: cd /home/learner/lab/advanced-git/hunt && cat culprit.txt
    expect: |
      ee84143
  - name: That commit is the one that changed the script
    run: cd /home/learner/lab/advanced-git/hunt && cat culprit.txt && git log --format=%s -1 "$(cat culprit.txt)" && git show --format= --stat "$(cat culprit.txt)"
    expect: |
      ee84143
      Tidy the total script
       total.sh | 2 +-
       1 file changed, 1 insertion(+), 1 deletion(-)
  - name: The session is over and the branch is back
    run: cd /home/learner/lab/advanced-git/hunt && cat culprit.txt && git rev-parse --abbrev-ref HEAD && ls .git | grep -c BISECT
    expect: |
      ee84143
      main
      0
solution: |
  cd /home/learner/lab/advanced-git/hunt
  git bisect start
  git bisect bad
  git bisect good b7084b2
  sh total.sh
  git bisect good
  sh total.sh
  git bisect bad
  sh total.sh
  git bisect bad
  sh total.sh
  git bisect bad
  git rev-parse --short HEAD > culprit.txt
  git bisect reset
  cat culprit.txt
```

```task
id: bisect-run-a-script
title: Let a script answer every step
goal: |
  `~/lab/advanced-git/hunt-auto/` is the same sixteen commits. This time do not answer anything yourself.

  Write a test script called `test.sh` that exits `0` when `sh total.sh` prints `20.50` and non-zero when it does not, and let `git bisect run` use it to find the first bad commit. Do not commit the script.

  When the hunt is done, record the result in two files before ending the session: `found.txt` must hold the short hash and subject of the commit Git named, as `git log --format='%h %s' -1` prints them, and `run-log.txt` must hold the session's `git bisect log` output. Then leave the repository back on `main`.
setup: |
  BISECT_DIR=/home/learner/lab/advanced-git/hunt-auto
  @include shared/bisect-start.sh
hints:
  - 'git bisect start HEAD b7084b2 marks both ends in one command.'
  - 'The script can be a single test line; test exits 0 when the comparison holds and 1 when it does not.'
  - 'When the run ends you are standing on the commit it found, so write found.txt and run-log.txt before git bisect reset.'
checks:
  - name: found.txt names the commit the run identified
    run: cd /home/learner/lab/advanced-git/hunt-auto && cat found.txt
    expect: |
      ee84143 Tidy the total script
  - name: The saved log ends in the same verdict
    run: cd /home/learner/lab/advanced-git/hunt-auto && grep '^# first bad commit' run-log.txt
    expect: |
      # first bad commit: [ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd] Tidy the total script
  - name: The test script is untracked and the session is over
    run: cd /home/learner/lab/advanced-git/hunt-auto && ls -1 found.txt run-log.txt test.sh && git rev-parse --abbrev-ref HEAD && git status --short --untracked-files=no
    expect: |
      found.txt
      run-log.txt
      test.sh
      main
solution: |
  cd /home/learner/lab/advanced-git/hunt-auto
  printf '#!/bin/sh\ntest "$(sh total.sh)" = "20.50"\n' > test.sh
  cat test.sh
  git bisect start HEAD b7084b2
  git bisect run sh test.sh
  git log --format='%h %s' -1 > found.txt
  git bisect log > run-log.txt
  git bisect reset
  cat found.txt
```

```task
id: bisect-skip-the-untestable
title: Skip a commit you cannot test
goal: |
  `~/lab/advanced-git/hunt-gap/` has the same regression, but one of the commits in the middle moved `total.sh` into `bin/` without leaving anything at the top level. At that commit `sh total.sh` cannot run at all, so it is neither good nor bad.

  Find the first bad commit by hand, telling Git that the commit you cannot run is one you cannot answer for rather than guessing at it.

  Before ending the session, save the session's `git bisect log` output into `hunt-log.txt`, and write the short hash and subject of the commit Git named into `found.txt`, as `git log --format='%h %s' -1` prints them. Then leave the repository back on `main`.
setup: |
  BISECT_DIR=/home/learner/lab/advanced-git/hunt-gap
  BISECT_SHAPE=gap
  @include shared/bisect-start.sh
hints:
  - 'git bisect start HEAD b7084b2 marks both ends in one command.'
  - 'git bisect skip is the answer for a commit that cannot be tested; Git picks a different one.'
  - 'The saved log records a skip line for it, which is what proves you did not guess.'
checks:
  - name: found.txt names the first bad commit
    run: cd /home/learner/lab/advanced-git/hunt-gap && cat found.txt
    expect: |
      ee84143 Tidy the total script
  - name: The log records the commit that was skipped
    run: cd /home/learner/lab/advanced-git/hunt-gap && grep '^# skip' hunt-log.txt
    expect: |
      # skip: [7ace1165e9861def75a26f44dd33eb15a7d4f355] Move the total script into bin
  - name: The log ends in the verdict and the session is over
    run: cd /home/learner/lab/advanced-git/hunt-gap && ls -1 found.txt hunt-log.txt && grep '^# first bad commit' hunt-log.txt && git rev-parse --abbrev-ref HEAD
    expect: |
      found.txt
      hunt-log.txt
      # first bad commit: [ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd] Tidy the total script
      main
solution: |
  cd /home/learner/lab/advanced-git/hunt-gap
  git bisect start HEAD b7084b2
  sh total.sh
  git bisect good
  sh total.sh
  git bisect bad
  sh total.sh
  git bisect skip
  sh total.sh
  git bisect bad
  sh total.sh
  git bisect bad
  git log --format='%h %s' -1 > found.txt
  git bisect log > hunt-log.txt
  git bisect reset
  cat found.txt
```

```task
id: bisect-your-own-words
title: Hunt with your own two words
goal: |
  `~/lab/advanced-git/hunt-terms/` is the sixteen commits again. Nothing here is a bug exactly — the script's output format changed — so run the hunt with your own names for the two states instead of `good` and `bad`.

  Start a session whose old state is called `works` and whose new state is called `broken`, in a `git bisect start` of its own with no commits named on it. Then mark the tip `broken` and `b7084b2` `works`, and let `git bisect run` finish the hunt with a `test.sh` of the same kind as before.

  Save the session's `git bisect log` output into `terms-log.txt` and the short hash and subject of the commit Git named into `found.txt`, as `git log --format='%h %s' -1` prints them, before leaving the repository back on `main`.
setup: |
  BISECT_DIR=/home/learner/lab/advanced-git/hunt-terms
  @include shared/bisect-start.sh
hints:
  - 'git bisect start --term-old=works --term-new=broken sets the words for the session.'
  - 'From then on the commands are git bisect works and git bisect broken; git bisect terms prints which is which.'
  - 'git bisect run works unchanged — the exit statuses mean the same thing whatever the states are called.'
checks:
  - name: found.txt names the commit the run identified
    run: cd /home/learner/lab/advanced-git/hunt-terms && cat found.txt
    expect: |
      ee84143 Tidy the total script
  - name: The verdict is phrased in your own words
    run: cd /home/learner/lab/advanced-git/hunt-terms && grep '^# first broken commit' terms-log.txt
    expect: |
      # first broken commit: [ee84143f45ed4c1e1f315e9b4b7505e48cda6cfd] Tidy the total script
  - name: The session was started with those terms and both states were used
    run: cd /home/learner/lab/advanced-git/hunt-terms && grep "^git bisect start '--term-old=works' '--term-new=broken'" terms-log.txt && git rev-parse --abbrev-ref HEAD && grep -c '^git bisect works ' terms-log.txt
    expect: |
      git bisect start '--term-old=works' '--term-new=broken'
      main
      2
solution: |
  cd /home/learner/lab/advanced-git/hunt-terms
  printf '#!/bin/sh\ntest "$(sh total.sh)" = "20.50"\n' > test.sh
  git bisect start --term-old=works --term-new=broken
  git bisect terms
  git bisect broken
  git bisect works b7084b2
  git bisect run sh test.sh
  git log --format='%h %s' -1 > found.txt
  git bisect log > terms-log.txt
  git bisect reset
  cat found.txt
```
