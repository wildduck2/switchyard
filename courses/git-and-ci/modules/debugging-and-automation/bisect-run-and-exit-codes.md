---
id: bisect-run-and-exit-codes
title: "Bisect scripts and exit codes"
summary: "Twenty-four commits, a tool that used to print the right total and now does not, and a tag on the last release that worked. This lesson bisects it by hand first, then writes a five-line script whose exit status answers good, bad or untestable, hands it to `git bisect run`, and reads the session back out of `git bisect log` and into `git bisect replay`. It ends with the three ways a run script lies to you."
minutes: 110
objectives:
  - "Drive a bisect by hand with `git bisect start`, `bad`, `good` and `skip`, and read each step's output"
  - "Write a test script whose exit status means good, bad or untestable, and check it at three commits before trusting it"
  - "Run the whole search with `git bisect run` and read the first-bad-commit report"
  - "Explain what exit codes 0, 1 to 127, 125 and 128 or above do to a run"
  - "Save a session with `git bisect log`, reset, and re-run it with `git bisect replay`"
  - "Recognise a run that aborted, a script that can never fail, and a search with nothing testable left"
  - "Return the repository to its branch with `git bisect reset`"
sources:
  - title: "git-bisect(1)"
    url: https://git-scm.com/docs/git-bisect
  - title: "git-bisect-lk2009(7), the long tutorial"
    url: https://git-scm.com/docs/git-bisect-lk2009
  - title: "git-log(1)"
    url: https://git-scm.com/docs/git-log
resources:
  - title: "git-rev-list(1)"
    url: https://git-scm.com/docs/git-rev-list
    kind: reference
    note: "`--bisect`, `--bisect-vars` and `--bisect-all`: the plumbing that picks the midpoint, if you ever want to script around it."
  - title: "sh(1posix), exit status"
    url: https://pubs.opengroup.org/onlinepubs/9699919799/utilities/V3_chap02.html#tag_18_08_02
    kind: reference
    note: "Why 126 and 127 are taken, which is why 125 is the code that means untestable."
---

## A tool that stopped adding up

```console runnable
$ ls
yard

$ cd yard; git log --oneline | head -4
d2eab7f a note about step 24
61637c4 a note about step 23
4c993c7 a note about step 22
2f173b0 a note about step 21

$ git rev-list --count main; git tag -l
24
v1

$ cat src/tally.sh
n=$1
s=0
i=1
while [ $i -lt $n ]; do
  s=$((s + i))
  i=$((i + 1))
done
echo $s

$ sh src/tally.sh 10
45

$ git -c advice.detachedHead=false checkout -q v1; sh src/tally.sh 10; git checkout -q main; git log --oneline -1
55
d2eab7f a note about step 24
```

Twenty-four commits, one tag, and a complaint: `tally.sh 10` should print 55 and prints 45. The tag `v1` is on the second commit, which is the last release anybody is sure about, and checking it out confirms the shape of the problem — it printed 55 then and prints 45 now.

Reading the current `src/tally.sh` tells you what is wrong — the loop condition says `-lt` where it should say `-le`, so the last number never gets added — but not **when** it went wrong, and the when is what you need to know. Which commit changed it, what else that commit touched, who to ask, and whether the same mistake was made anywhere else.

Twenty-two commits sit between the good tag and the bad tip. Reading all of them takes an afternoon. Checking out each in turn and running the tool takes twenty-two runs. Bisecting takes five, because every answer halves the range.

## Doing it by hand first

```console runnable
$ git bisect start
status: waiting for both good and bad commits

$ git bisect bad main
status: waiting for good commit(s), bad commit known

$ git bisect good v1
Bisecting: 10 revisions left to test after this (roughly 4 steps)
[e4dbc864388e93ccd6f980e9c13c01fd886da5f1] note the rewrite

$ git log --oneline -1; sh src/tally.sh 10; print "status $?"
e4dbc86 note the rewrite
src/tally.sh: 7: Syntax error: "done" unexpected (expecting "do")
status 2

$ git bisect skip
Bisecting: 10 revisions left to test after this (roughly 4 steps)
[2f173b0c8b580f6a8e9d15b1035080a62da0d463] a note about step 21

$ sh src/tally.sh 10; print "status $?"
45
status 0

$ git bisect bad
Bisecting: 9 revisions left to test after this (roughly 3 steps)
[68d134634a0ccb1d4e1d211a8c133fa59008d472] a note about step 11

$ sh src/tally.sh 10; print "status $?"
55
status 0

$ git bisect good
Bisecting: 4 revisions left to test after this (roughly 2 steps)
[69b55efbbf832aa5ae665458fc8bdd71536290b6] a note about step 16

$ git bisect log
git bisect start
# status: waiting for both good and bad commits
# bad: [d2eab7fb2f190d6a68044de0c78dcd9c00780ac1] a note about step 24
git bisect bad d2eab7fb2f190d6a68044de0c78dcd9c00780ac1
# status: waiting for good commit(s), bad commit known
# good: [ba1c961e30e2290c9e01b304af598a24c31351f9] the tally tool
git bisect good ba1c961e30e2290c9e01b304af598a24c31351f9
# skip: [e4dbc864388e93ccd6f980e9c13c01fd886da5f1] note the rewrite
git bisect skip e4dbc864388e93ccd6f980e9c13c01fd886da5f1
# bad: [2f173b0c8b580f6a8e9d15b1035080a62da0d463] a note about step 21
git bisect bad 2f173b0c8b580f6a8e9d15b1035080a62da0d463
# good: [68d134634a0ccb1d4e1d211a8c133fa59008d472] a note about step 11
git bisect good 68d134634a0ccb1d4e1d211a8c133fa59008d472

$ git bisect reset
Previous HEAD position was 69b55ef a note about step 16
Switched to branch 'main'
```

`git bisect start` opens a session and says what it is waiting for: both a good and a bad commit. `git bisect bad main` gives it one and the message narrows to waiting for a good commit. `git bisect good v1` completes the pair, and Git immediately checks out a commit in the middle and tells you how much is left — ten revisions after this one, roughly four steps.

The working tree is now at that commit, with a detached HEAD, which is the same state [[undo-and-recovery]] describes for any checkout of a commit that is not a branch. Everything you do to test it happens there.

The first commit it picks is the one in the middle of a rewrite: `src/tally.sh` does not even parse, and the shell says so with a syntax error and exit status 2. This is neither good nor bad — the bug might be present and you cannot tell. `git bisect skip` says exactly that, and Git picks a different commit nearby.

From there it is a loop with three keys. Run the tool, look at the number, type `good` or `bad`. Each answer cuts the range: ten revisions, then nine, then four.

`git bisect log` prints the session so far as a list of the commands that produced it, with a comment line above each one recording what was marked and which commit it was. That listing is the whole state, and the next block but one makes use of that.

`git bisect reset` ends the session: HEAD goes back to the branch you started on, and the repository forgets it was ever bisecting. Always finish a bisect — a forgotten session leaves you on a detached HEAD, and the next person to run `git status` in that clone will not thank you.

## A script that answers in exit codes

```console runnable
$ printf "%s\n" "# 0 good, 1 bad, 125 untestable" "[ -f src/tally.sh ] || exit 125" "sh -n src/tally.sh 2>/dev/null || exit 125" "sh src/tally.sh 10 | grep -qx 55 || exit 1" "exit 0" > ../run.sh; cat ../run.sh
# 0 good, 1 bad, 125 untestable
[ -f src/tally.sh ] || exit 125
sh -n src/tally.sh 2>/dev/null || exit 125
sh src/tally.sh 10 | grep -qx 55 || exit 1
exit 0

$ sh ../run.sh; print "at the tip: $?"
at the tip: 1

$ git -c advice.detachedHead=false checkout -q v1; sh ../run.sh; print "at v1: $?"
at v1: 0

$ git -c advice.detachedHead=false checkout -q main~12; git log --oneline -1; sh ../run.sh; print "mid rewrite: $?"
a2b8cb6 start rewriting the loop
mid rewrite: 125

$ git checkout -q main
```

Five lines, and every one of them is a decision about what counts as an answer.

If `src/tally.sh` is missing, the commit is **untestable** — exit 125. If it is present but does not parse, the commit is untestable too: `sh -n` reads a script and checks its syntax without running it, which is exactly the question "could this commit even be tested". Only when there is a program that runs do we compare its output to 55, exit 1 for a wrong answer, and exit 0 for the right one.

The reasoning behind that split is the whole craft of a bisect script. A commit where the build is broken is not a commit where the bug is present. If you let a build failure count as bad, the bisect converges on the commit that broke the build, you spend an hour reading it, and the bug you were chasing is still out there.

Then check the script before trusting it, at three commits whose answers you already know: the tip, where it says 1; `v1`, where it says 0; and `main~12`, in the middle of the rewrite, where it says 125. A run script that is wrong at the ends is wrong in the middle, and a bisect will take it seriously for five steps and hand you a confident wrong answer.

The script lives outside the repository, in the directory above. That matters: every step of a bisect checks out a different commit, and a script inside the worktree would change under the bisect's feet or vanish entirely at a commit that predates it.

## Letting it run

```console runnable
$ git bisect start main v1
Bisecting: 10 revisions left to test after this (roughly 4 steps)
[e4dbc864388e93ccd6f980e9c13c01fd886da5f1] note the rewrite

$ git bisect run sh ../run.sh
running 'sh' '../run.sh'
Bisecting: 10 revisions left to test after this (roughly 4 steps)
[2f173b0c8b580f6a8e9d15b1035080a62da0d463] a note about step 21
running 'sh' '../run.sh'
Bisecting: 9 revisions left to test after this (roughly 3 steps)
[68d134634a0ccb1d4e1d211a8c133fa59008d472] a note about step 11
running 'sh' '../run.sh'
Bisecting: 4 revisions left to test after this (roughly 2 steps)
[69b55efbbf832aa5ae665458fc8bdd71536290b6] a note about step 16
running 'sh' '../run.sh'
Bisecting: 1 revision left to test after this (roughly 1 step)
[2ed8449d66645e05437ee5b6154e12adcb9480f5] finish rewriting the loop
running 'sh' '../run.sh'
Bisecting: 0 revisions left to test after this (roughly 0 steps)
[9c22647c18051136725cb19743ac4c90b7057fb1] tighten the loop
running 'sh' '../run.sh'
9c22647c18051136725cb19743ac4c90b7057fb1 is the first bad commit
commit 9c22647c18051136725cb19743ac4c90b7057fb1
Author: J Lerner <jl@example.invalid>
Date:   Sun Feb 15 09:00:00 2026 +0000

    tighten the loop

 src/tally.sh | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
bisect found first bad commit

$ git log --oneline -1; git show --stat --oneline HEAD | tail -2
9c22647 tighten the loop
 src/tally.sh | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git bisect log
# bad: [d2eab7fb2f190d6a68044de0c78dcd9c00780ac1] a note about step 24
# good: [ba1c961e30e2290c9e01b304af598a24c31351f9] the tally tool
git bisect start 'main' 'v1'
# skip: [e4dbc864388e93ccd6f980e9c13c01fd886da5f1] note the rewrite
git bisect skip e4dbc864388e93ccd6f980e9c13c01fd886da5f1
# bad: [2f173b0c8b580f6a8e9d15b1035080a62da0d463] a note about step 21
git bisect bad 2f173b0c8b580f6a8e9d15b1035080a62da0d463
# good: [68d134634a0ccb1d4e1d211a8c133fa59008d472] a note about step 11
git bisect good 68d134634a0ccb1d4e1d211a8c133fa59008d472
# bad: [69b55efbbf832aa5ae665458fc8bdd71536290b6] a note about step 16
git bisect bad 69b55efbbf832aa5ae665458fc8bdd71536290b6
# good: [2ed8449d66645e05437ee5b6154e12adcb9480f5] finish rewriting the loop
git bisect good 2ed8449d66645e05437ee5b6154e12adcb9480f5
# bad: [9c22647c18051136725cb19743ac4c90b7057fb1] tighten the loop
git bisect bad 9c22647c18051136725cb19743ac4c90b7057fb1
# first bad commit: [9c22647c18051136725cb19743ac4c90b7057fb1] tighten the loop

$ git bisect reset; git log --oneline -1
Previous HEAD position was 9c22647 tighten the loop
Switched to branch 'main'
d2eab7f a note about step 24
```

`git bisect start main v1` gives both ends in one command — bad first, then good, the same order as the two separate commands — and `git bisect run sh ../run.sh` takes it from there.

Six iterations, each one printing the command it is about to run and then the next checkout. The first commit it lands on is the unparseable one, the script answers 125, and the output shows the search re-picking from the same ten revisions rather than narrowing — a skip costs a step. After that it narrows normally: nine, four, one, zero.

The last report is the answer: `9c22647 ... is the first bad commit`, with the full commit — author, date, message — and its diffstat. One file, one line changed, which is the commit that turned `-le` into `-lt`.

HEAD is left detached at that commit so you can look at it immediately, and `git show` is right there. The log records the whole session, including the skip, and ends with a `# first bad commit` line.

Then `git bisect reset`, and you are back on `main`. The session is over; the knowledge is in the log you are about to save.

## The log is the session

```console runnable
$ git bisect start main v1 > /dev/null; git bisect run sh ../run.sh > ../run.log 2>&1; print "status $?"
status 0

$ git bisect log > ../session.txt; git bisect reset
Previous HEAD position was 9c22647 tighten the loop
Switched to branch 'main'

$ cat ../session.txt
# bad: [d2eab7fb2f190d6a68044de0c78dcd9c00780ac1] a note about step 24
# good: [ba1c961e30e2290c9e01b304af598a24c31351f9] the tally tool
git bisect start 'main' 'v1'
# skip: [e4dbc864388e93ccd6f980e9c13c01fd886da5f1] note the rewrite
git bisect skip e4dbc864388e93ccd6f980e9c13c01fd886da5f1
# bad: [2f173b0c8b580f6a8e9d15b1035080a62da0d463] a note about step 21
git bisect bad 2f173b0c8b580f6a8e9d15b1035080a62da0d463
# good: [68d134634a0ccb1d4e1d211a8c133fa59008d472] a note about step 11
git bisect good 68d134634a0ccb1d4e1d211a8c133fa59008d472
# bad: [69b55efbbf832aa5ae665458fc8bdd71536290b6] a note about step 16
git bisect bad 69b55efbbf832aa5ae665458fc8bdd71536290b6
# good: [2ed8449d66645e05437ee5b6154e12adcb9480f5] finish rewriting the loop
git bisect good 2ed8449d66645e05437ee5b6154e12adcb9480f5
# bad: [9c22647c18051136725cb19743ac4c90b7057fb1] tighten the loop
git bisect bad 9c22647c18051136725cb19743ac4c90b7057fb1
# first bad commit: [9c22647c18051136725cb19743ac4c90b7057fb1] tighten the loop

$ git bisect replay ../session.txt | tail -9
9c22647c18051136725cb19743ac4c90b7057fb1 is the first bad commit
commit 9c22647c18051136725cb19743ac4c90b7057fb1
Author: J Lerner <jl@example.invalid>
Date:   Sun Feb 15 09:00:00 2026 +0000

    tighten the loop

 src/tally.sh | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git bisect log | tail -2
git bisect bad 9c22647c18051136725cb19743ac4c90b7057fb1
# first bad commit: [9c22647c18051136725cb19743ac4c90b7057fb1] tighten the loop

$ git bisect reset
Previous HEAD position was e4dbc86 note the rewrite
Switched to branch 'main'
```

Run the same search again, save `git bisect log` to a file, and reset. What is in that file is not a transcript — it is a **program**: a `git bisect start` line with both ends quoted, and one `git bisect good`, `bad` or `skip` line per answer, each with the full object id of the commit it applies to.

`git bisect replay` executes it. The whole search runs again without a single test, because every answer is already recorded, and it lands on the same commit.

That is worth three things. First, you can hand the file to a colleague and they get your session exactly, on their clone, without rerunning anything. Second, you can edit it: if you marked a commit `good` when it was actually `bad` — the classic mistake, made when the test environment was dirty — delete that line, reset, and replay the corrected file, which is what the manual recommends and is far better than starting over. Third, it is the record of what you did, which belongs in the bug report next to the first-bad-commit id.

Keep the file. A bisect's output is one commit id; its log is how you prove you found it honestly.

## The two codes that are not good or bad

```console runnable
$ printf "exit 255\n" > ../abort.sh; git bisect start main v1 > /dev/null; git bisect run sh ../abort.sh; print "status $?"
running 'sh' '../abort.sh'
error: bisect run failed: exit code 255 from 'sh' '../abort.sh' is < 0 or >= 128
status 1

$ git bisect log | tail -2; git bisect reset
# good: [ba1c961e30e2290c9e01b304af598a24c31351f9] the tally tool
git bisect start 'main' 'v1'
Previous HEAD position was e4dbc86 note the rewrite
Switched to branch 'main'

$ printf "exit 0\n" > ../always.sh; git bisect start main v1 > /dev/null; git bisect run sh ../always.sh | grep "first bad commit"
d2eab7fb2f190d6a68044de0c78dcd9c00780ac1 is the first bad commit
bisect found first bad commit

$ git bisect reset
Previous HEAD position was 61637c4 a note about step 23
Switched to branch 'main'
```

A script that exits 255 does not mark anything. `git bisect run` stops with `exit code 255 ... is < 0 or >= 128` and returns 1 — and crucially the session is still open, with everything you had marked so far intact. Fix the script and run it again; nothing is lost. Any status of 128 or above means "this script is broken, stop", and the manual explains the most common way to produce one: a program that calls `exit(-1)` leaves 255 behind, because the value is chopped to its low eight bits.

The second trap is quieter and worse. A script that always exits 0 marks every commit good, the search runs to the end, and Git announces that the **tip** is the first bad commit, because that is the only commit it never got to call good. The output looks exactly like a successful bisect. There is no way for Git to know your test did not test anything — a missing binary, a typo in the path, a test suite that reports success when it finds no tests — and this is why the three sanity checks in the script block are not optional. Run your script at a commit you know is bad and watch it fail before you ever type `bisect run`. The same discipline that [[testing-in-pipelines]] applies to CI jobs applies here: a test that cannot fail is not a test.

## When there is nothing left to test

```console runnable
$ printf "exit 125\n" > ../never.sh; git bisect start main v1 > /dev/null; git bisect run sh ../never.sh > ../skipped.txt 2>&1; print "status $?"
status 2

$ wc -l < ../skipped.txt
87

$ head -4 ../skipped.txt
running 'sh' '../never.sh'
Bisecting: 10 revisions left to test after this (roughly 4 steps)
[2f173b0c8b580f6a8e9d15b1035080a62da0d463] a note about step 21
running 'sh' '../never.sh'

$ sed -n "/There are only/,+3p" ../skipped.txt
There are only 'skip'ped commits left to test.
The first bad commit could be any of:
e4dbc864388e93ccd6f980e9c13c01fd886da5f1
2ed8449d66645e05437ee5b6154e12adcb9480f5

$ tail -4 ../skipped.txt
aa33795a85fc175fbe0d9bf203814c4d6b45eba7
d2eab7fb2f190d6a68044de0c78dcd9c00780ac1
We cannot bisect more!
error: bisect run cannot continue any more

$ git bisect reset
Previous HEAD position was aa33795 a note about step 3
Switched to branch 'main'
```

A script that always exits 125 skips everything, and this is what that looks like: step after step, nothing marked, and finally the honest answer — `There are only 'skip'ped commits left to test.` followed by `The first bad commit could be any of:` and the list of candidates, then `We cannot bisect more!` and an error. The run exits 2.

You get a smaller version of the same message whenever the skipped commits happen to surround the real culprit, which the manual warns about: skip a commit adjacent to the one you are looking for and Git cannot tell which of them is the first bad one. The answer is a list rather than a commit, and you read those few by hand.

This is also the shape of a genuine problem in a real repository — a stretch of history that nobody can build any more, because a dependency disappeared or the toolchain moved on. The fix is not a cleverer bisect. It is either a narrower range that avoids the dead stretch, or a run script that can repair the commit it lands on: the manual's suggestion is to apply a patch, run the real test, rewind the tree, and exit with the real test's status.

## What the manual says

```console runnable
$ MANWIDTH=78 git help bisect 2>/dev/null | col -bx | sed -n "/^   Bisect run/,+10p"
   Bisect run
       If you have a script that can tell if the current source code is good
       or bad, you can bisect by issuing the command:

           $ git bisect run my_script arguments

       Note that the script (my_script in the above example) should exit with
       code 0 if the current source code is good/old, and exit with a code
       between 1 and 127 (inclusive), except 125, if the current source code
       is bad/new.


$ MANWIDTH=78 git help bisect 2>/dev/null | col -bx | sed -n "/^       Any other exit code will abort/,+12p"
       Any other exit code will abort the bisect process. It should be noted
       that a program that terminates via exit(-1) leaves $? = 255, (see the
       exit(3) manual page), as the value is chopped with & 0377.

       The special exit code 125 should be used when the current source code
       cannot be tested. If the script exits with this code, the current
       revision will be skipped (see git bisect skip above). 125 was chosen
       as the highest sensible value to use for this purpose, because 126 and
       127 are used by POSIX shells to signal specific error status (127 is
       for command not found, 126 is for command found but not executable--
       these details do not matter, as they are normal errors in the script,
       as far as bisect run is concerned).


$ MANWIDTH=78 git help bisect 2>/dev/null | col -bx | sed -n "/^   Bisect log and bisect replay/,+13p"
   Bisect log and bisect replay
       After having marked revisions as good or bad, issue the following
       command to show what has been done so far:

           $ git bisect log

       If you discover that you made a mistake in specifying the status of a
       revision, you can save the output of this command to a file, edit it
       to remove the incorrect entries, and then issue the following commands
       to return to a corrected state:

           $ git bisect reset
           $ git bisect replay that-file


$ MANWIDTH=78 git help bisect 2>/dev/null | col -bx | sed -n "/^       However, if you skip a commit adjacent/,+3p"
       However, if you skip a commit adjacent to the one you are looking for,
       Git will be unable to tell exactly which of those commits was the
       first bad one.
```

The contract is one paragraph, and it is worth memorising: exit 0 if the current source code is good or old, and a code between 1 and 127 inclusive, **except 125**, if it is bad or new. That is the whole protocol between your script and Git.

Anything else aborts the run. 125 is the exception, reserved for untestable, and the manual explains why that number: 126 and 127 are what POSIX shells return for "found but not executable" and "command not found", so 125 is the highest value that could not be an accident. If your script fails to find the compiler, the shell's 127 reaches Git as a plain "bad" — another reason to test the script before you trust it.

The log and replay section is four lines of instructions and one genuinely useful habit: save the log, edit out the entry you got wrong, reset, replay. Nothing else in Git gives you an undo for a mistake made ten steps ago in a search.

And the warning about skipping: if you skip a commit adjacent to the one you are looking for, Git cannot say which of them is the first bad one. A skip is not free; it is a deferred question, and sometimes the deferral is the answer you have to live with.

The next lesson takes the same search and changes the vocabulary: custom terms for problems that are not bugs, `--first-parent` for a history full of merges, and a path restriction to keep the search inside the part of the tree that matters.

```task
id: bre-find-the-commit
title: Write the script and let it find the commit
goal: |
  `~/lab/debugging-and-automation/find` holds `yard`, the tally project: twenty-four commits, a tag `v1` on the last version that printed the right total, and a tip that prints the wrong one.

  Write a test script called `run.sh` in the lab directory — not inside the repository — that exits 0 when `sh src/tally.sh 10` prints `55`, exits 1 when it prints anything else, and exits 125 when the script at that commit cannot be run at all. Then bisect the whole range with it automatically.

  While the search is still finished and before you end the session, write three files in the lab directory:

  - `first.txt`: the full object id of the first bad commit;
  - `file.txt`: the path that commit changed, one per line;
  - `skips.txt`: the number of commits the session skipped.

  Then end the session and write `branch.txt`: the branch you are back on.
hints:
  - 'A commit whose shell script does not parse is untestable, and `sh -n <file>` checks that without running it.'
  - '`git bisect start <bad> <good>` takes both ends at once, bad first.'
  - 'When the run finishes, HEAD is left at the commit it found, so `git rev-parse HEAD` and `git show --name-only --format=` both answer about it.'
  - 'Count the skips from `git bisect log` with a pipeline ending in `wc -l`, and read the branch with `git rev-parse --abbrev-ref HEAD` after the reset.'
checks:
  - name: It found the commit that tightened the loop
    run: "cd /home/learner/lab/debugging-and-automation/find && cat first.txt"
    expect: "9c22647c18051136725cb19743ac4c90b7057fb1"
  - name: And that commit touched one file
    run: "cd /home/learner/lab/debugging-and-automation/find && cat file.txt"
    expect: "src/tally.sh"
  - name: The unparseable commit was skipped, not judged
    run: "cd /home/learner/lab/debugging-and-automation/find && cat skips.txt"
    expect: "1"
  - name: And the session was ended properly
    run: "cd /home/learner/lab/debugging-and-automation/find && { cat branch.txt; git -C yard rev-parse --abbrev-ref HEAD; } | xargs"
    expect: "main main"
setup: |
  BISECT_DIR=/home/learner/lab/debugging-and-automation/find
  @include shared/bisect-start.sh
solution: |
  cd ~/lab/debugging-and-automation/find
  printf '%s\n' "[ -f src/tally.sh ] || exit 125" "sh -n src/tally.sh 2>/dev/null || exit 125" "sh src/tally.sh 10 | grep -qx 55 || exit 1" "exit 0" > run.sh
  cd yard
  git bisect start main v1
  git bisect run sh ../run.sh
  git rev-parse HEAD > ../first.txt
  git show --name-only --format= HEAD > ../file.txt
  git bisect log | grep "^git bisect skip" | wc -l > ../skips.txt
  git bisect reset
  git rev-parse --abbrev-ref HEAD > ../branch.txt
```

```task
id: bre-what-the-codes-do
title: Make the run abort, and make it lie
goal: |
  `~/lab/debugging-and-automation/codes` holds the same project. This task is about what `git bisect run` does with exit statuses that are not a plain good or bad, so the scripts here are one line each and test nothing.

  First, bisect the range with a script that always exits 0, and record the commit the run announces as the first bad one.

  Then start a fresh session over the same range with a script that always exits 255, and record what the run returns and what is left of the session afterwards.

  Write four files in the lab directory:

  - `always.txt`: the full object id the always-good run reports as the first bad commit;
  - `status.txt`: the exit status of the run that used the 255 script;
  - `kept.txt`: the number of lines `git bisect log` prints after that failed run;
  - `after.txt`: the branch you are on once both sessions are ended.
hints:
  - 'Record `$?` on the line straight after the run, before anything else runs.'
  - 'The always-good run ends normally; the commit it names is in its final report, which is not where HEAD is left, so read it out of the output.'
  - 'A status of 128 or above is not a verdict; it stops the run and leaves the session open, which is what the log count is asking about.'
  - 'Remember to reset between the two sessions, or the second start will complain.'
checks:
  - name: A test that cannot fail accuses the tip
    run: "cd /home/learner/lab/debugging-and-automation/codes && cat always.txt"
    expect: "d2eab7fb2f190d6a68044de0c78dcd9c00780ac1"
  - name: The aborting script makes the run fail
    run: "cd /home/learner/lab/debugging-and-automation/codes && cat status.txt"
    expect: "1"
  - name: But the session survives, with both ends still marked
    run: "cd /home/learner/lab/debugging-and-automation/codes && cat kept.txt"
    expect: "3"
  - name: And both sessions were ended
    run: "cd /home/learner/lab/debugging-and-automation/codes && cat after.txt"
    expect: "main"
setup: |
  BISECT_DIR=/home/learner/lab/debugging-and-automation/codes
  @include shared/bisect-start.sh
solution: |
  cd ~/lab/debugging-and-automation/codes
  printf 'exit 0\n' > always.sh
  printf 'exit 255\n' > abort.sh
  cd yard
  git bisect start main v1
  git bisect run sh ../always.sh > ../always.log 2>&1
  grep "is the first bad commit" ../always.log | awk '{print $1}' > ../always.txt
  git bisect reset
  git bisect start main v1
  git bisect run sh ../abort.sh
  printf '%s\n' "$?" > ../status.txt
  git bisect log | wc -l > ../kept.txt
  git bisect reset
  git rev-parse --abbrev-ref HEAD > ../after.txt
```

```task
id: bre-save-and-replay
title: Save a session and run it again without testing
goal: |
  `~/lab/debugging-and-automation/session` holds the same project.

  Write the same test script as before as `run.sh` in the lab directory, bisect the range with it, save the session to `session.txt` in the lab directory, and end the session. Then replay the saved file so that the same search happens again without a single test being run, and record what it concludes.

  Write four files in the lab directory:

  - `cmds.txt`: the number of lines in `session.txt` that are commands rather than comments;
  - `start.txt`: the `git bisect start` line from the saved session, exactly as it appears;
  - `again.txt`: the full object id the replay names as the first bad commit;
  - `branch.txt`: the branch you are on once that session is ended too.
hints:
  - 'The saved session is `git bisect log` redirected to a file; comment lines begin with a hash.'
  - 'Save it while the session is still open — after a reset there is nothing to print.'
  - '`git bisect replay <file>` runs the recorded answers; nothing needs testing because every answer is in the file.'
  - 'A replay does not leave HEAD at its conclusion, so take the id from the line of its output that names the first bad commit.'
checks:
  - name: The session is seven commands
    run: "cd /home/learner/lab/debugging-and-automation/session && cat cmds.txt"
    expect: "7"
  - name: With both ends recorded in the first one
    run: "cd /home/learner/lab/debugging-and-automation/session && cat start.txt"
    expect: "git bisect start 'main' 'v1'"
  - name: And the replay reaches the same commit
    run: "cd /home/learner/lab/debugging-and-automation/session && cat again.txt"
    expect: "9c22647c18051136725cb19743ac4c90b7057fb1"
  - name: The repository is back on its branch
    run: "cd /home/learner/lab/debugging-and-automation/session && cat branch.txt"
    expect: "main"
setup: |
  BISECT_DIR=/home/learner/lab/debugging-and-automation/session
  @include shared/bisect-start.sh
solution: |
  cd ~/lab/debugging-and-automation/session
  printf '%s\n' "[ -f src/tally.sh ] || exit 125" "sh -n src/tally.sh 2>/dev/null || exit 125" "sh src/tally.sh 10 | grep -qx 55 || exit 1" "exit 0" > run.sh
  cd yard
  git bisect start main v1
  git bisect run sh ../run.sh
  git bisect log > ../session.txt
  git bisect reset
  grep -v "^#" ../session.txt | wc -l > ../cmds.txt
  grep "^git bisect start" ../session.txt > ../start.txt
  git bisect replay ../session.txt | grep "is the first bad commit" | awk '{print $1}' > ../again.txt
  git bisect reset
  git rev-parse --abbrev-ref HEAD > ../branch.txt
```

```task
id: bre-nothing-left-to-test
title: Watch a search run out of testable commits
goal: |
  `~/lab/debugging-and-automation/limits` holds the same project.

  Bisect the range with a script that reports every commit as untestable, catching everything the run prints into `out.txt` in the lab directory, and then read that output rather than guessing at it.

  Write four files in the lab directory:

  - `status.txt`: the exit status of the run;
  - `line.txt`: the line of the output that says what is left, with no leading or trailing spaces;
  - `candidates.txt`: how many commit ids the output lists as possible first bad commits;
  - `branch.txt`: the branch you are on once the session is ended.
hints:
  - 'The exit status that means untestable is the one reserved for it, and a script can do nothing else but return it.'
  - 'Redirect both streams into the file, and record `$?` on the next line.'
  - 'The list of candidates runs from the line that introduces it to the line that says bisecting cannot continue; `sed` can print that range for you to count.'
  - 'Do not pass that message through `xargs`: it contains quotes, and `xargs` would eat them.'
  - 'Count the ids only, so drop the first and last lines of that range before counting.'
checks:
  - name: The run ends in an error
    run: "cd /home/learner/lab/debugging-and-automation/limits && cat status.txt"
    expect: "2"
  - name: And says why
    run: "cd /home/learner/lab/debugging-and-automation/limits && cat line.txt"
    expect: "There are only 'skip'ped commits left to test."
  - name: Every commit in the range is still a candidate
    run: "cd /home/learner/lab/debugging-and-automation/limits && cat candidates.txt"
    expect: "22"
  - name: And the session was ended
    run: "cd /home/learner/lab/debugging-and-automation/limits && cat branch.txt"
    expect: "main"
setup: |
  BISECT_DIR=/home/learner/lab/debugging-and-automation/limits
  @include shared/bisect-start.sh
solution: |
  cd ~/lab/debugging-and-automation/limits
  printf 'exit 125\n' > never.sh
  cd yard
  git bisect start main v1
  git bisect run sh ../never.sh > ../out.txt 2>&1
  printf '%s\n' "$?" > ../status.txt
  grep "only" ../out.txt > ../line.txt
  sed -n "/could be any of/,/We cannot/p" ../out.txt | sed -e 1d -e '$d' | wc -l > ../candidates.txt
  git bisect reset
  git rev-parse --abbrev-ref HEAD > ../branch.txt
```

```quiz
id: bre-reading-the-exit-codes
question: "A `git bisect run` script exits 2 at one commit, 125 at another and 255 at a third. What does the run do with each?"
options:
  - id: a
    text: "2 marks the commit bad, 125 skips it as untestable, and 255 aborts the run with an error"
    correct: true
  - id: b
    text: "2 marks it bad, 125 marks it good, and 255 marks it bad with a warning"
  - id: c
    text: "All three mark the commit bad; only 0 is treated specially"
  - id: d
    text: "2 aborts the run, 125 skips the commit, and 255 marks it bad"
explanation: |
  The manual states the contract exactly: exit 0 if the source is good, and a code between 1 and 127 inclusive, except 125, if it is bad. Any other code aborts the bisect process — so 128 and above, including the 255 that a program calling `exit(-1)` leaves behind, stop the run and report an error. 125 is reserved for "cannot be tested", and the manual explains the choice: 126 and 127 are what a POSIX shell returns for "found but not executable" and "command not found", so 125 is the highest value that cannot be one of those accidents. Note the consequence: if your script cannot find the compiler, the shell's 127 reaches Git as a plain "bad".
```

```quiz
id: bre-broken-is-not-bad
question: "Partway through a bisect, the commit you land on does not build at all. Why is marking it `bad` the wrong answer?"
options:
  - id: a
    text: "Because `bad` means the bug you are chasing is present, which you have not established; marking it bad steers the search towards whatever broke the build instead"
    correct: true
  - id: b
    text: "Because Git refuses to accept a mark for a commit whose build fails"
  - id: c
    text: "Because a build failure always means the commit is good, having come before the change"
  - id: d
    text: "Because marking it bad would delete the commit from the bisect range"
explanation: |
  A bisect is a search for the first commit where one specific property changed. "Does not compile" is a different property, and feeding it in as `bad` converges on the first commit that broke the build — a real answer to a question you were not asking, arrived at after four more steps of testing. `git bisect skip`, or exit code 125 from a run script, says the honest thing: this commit cannot answer. The price is that skips cost steps, and the manual warns that skipping a commit adjacent to the culprit leaves Git unable to say which of them was the first bad one.
```

```quiz
id: bre-the-test-that-cannot-fail
question: "A `git bisect run` finishes cleanly and names the branch tip as the first bad commit. What should you suspect first?"
options:
  - id: a
    text: "That the script never returned a bad status — a wrong path, a missing binary or a suite that reports success when it finds no tests — so every commit was marked good and only the tip was left"
    correct: true
  - id: b
    text: "That the bug really was introduced by the most recent commit, since bisect only reports what it measured"
  - id: c
    text: "That the good end of the range was marked on a commit that is actually bad"
  - id: d
    text: "That the repository has merge commits, which bisect cannot handle"
explanation: |
  Git cannot tell a passing test from a test that did not run; both are exit 0. When everything comes back good, the only commit left unaccounted for is the tip, and the run reports it with the same confidence it would report a real answer. The defence costs thirty seconds: run the script at the bad end and watch it exit non-zero, and run it at the good end and watch it exit zero, before you type `bisect run`. If it cannot fail where you know the bug is, it will not find the bug anywhere.
```

```quiz
id: bre-what-the-log-is-for
question: "Ten steps into a long bisect you realise you marked a commit `good` when the test environment was dirty and it was actually bad. What is the cheapest correct recovery?"
options:
  - id: a
    text: "Save `git bisect log` to a file, delete or correct the wrong line, `git bisect reset`, then `git bisect replay` the edited file"
    correct: true
  - id: b
    text: "Run `git bisect good` again on the same commit to overwrite the previous mark"
  - id: c
    text: "Start over: a bisect session cannot be corrected once a mark has been recorded"
  - id: d
    text: "Run `git bisect reset` and then `git bisect start` from the last correct step, which Git restores automatically"
explanation: |
  `git bisect log` is not a transcript, it is the session as a list of commands: a `start` line with both ends and one `good`, `bad` or `skip` line per answer, each naming a full object id. The manual's own advice is to save that output, edit out the incorrect entries, reset and replay the file — all the correct answers are re-applied without retesting anything, and only the steps that actually depended on the mistake need doing again. The same file is how you hand a half-finished search to a colleague, and how you show in a bug report how the commit was found.
```
