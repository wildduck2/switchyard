---
id: bisect-terms-and-first-parent
title: "Bisect terms, paths and first-parent history"
summary: "The same binary search, asked three different ways. This lesson renames `good` and `bad` to words that fit the question, runs the search through a merged branch and gets the commit that wrote the change, runs it again with `--first-parent` and gets the merge that brought the change to the trunk, and narrows a third run to one directory. It ends with the blunt instrument people reach for instead, and why it answers with a list."
minutes: 110
objectives:
  - "Rename the two ends of a search with `git bisect start --term-old` and `--term-new`, and mark commits with those words"
  - "Read the current terms back with `git bisect terms`, including `--term-old` and `--term-new`"
  - "Explain why `good` and `bad` are refused once a session has custom terms"
  - "Write a run script whose exit codes mean old and new rather than pass and fail"
  - "Search a history with merges and explain why the plain search lands inside the merged branch"
  - "Use `git bisect start --first-parent` to get the merge commit that brought a change to the trunk"
  - "Cut a search down with a pathspec, and predict the candidate count with `git rev-list --count -- <path>`"
  - "Explain why `git bisect skip <range>` over a branch gives a list of candidates rather than the merge"
sources:
  - title: "git-bisect(1)"
    url: https://git-scm.com/docs/git-bisect
  - title: "git-rev-list(1), history simplification"
    url: https://git-scm.com/docs/git-rev-list
resources:
  - title: "git-log(1), History Simplification"
    url: https://git-scm.com/docs/git-log#_history_simplification
    kind: reference
    note: "What a pathspec does to a traversal, which is exactly what it does to a bisect's candidate set."
  - title: "git-bisect-lk2009(7)"
    url: https://git-scm.com/docs/git-bisect-lk2009
    kind: reference
    note: "The long tutorial, including how the midpoint is chosen when the graph is not a straight line."
---

## One question, several right answers

```console runnable
$ ls
look.sh
yard

$ cd yard; git log --oneline --graph | head -22
* 2e12fb6 an eighth note
* 1e85791 a seventh note
* 39d7783 a sixth note
*   b357118 merge the note tidying
|\
| * 56f412e finish sorting the notes
| * 9523598 sort the notes
|/
* dabe4d0 a fifth note
* 0d1acd6 a fourth note
*   e31d8cd merge the width option
|\
| * a2b00c8 document the width option
| * fe0ee71 add the width option
| * a850a1e make it parse again
| * 49fbc96 start the width option
|/
* ab6019f a third note
* b4f7b50 tidy the readme
* b23ca23 another note
* 9008f54 a note about the bar
* 599cc5e the render tool

$ git rev-list --count v1..main; git rev-list --count --first-parent v1..main; git rev-list --count v1..main -- src/
17
11
3

$ cat src/render.sh
w=4
if [ "$1" = "--width" ]; then
  w=$2
fi
i=0
while [ $i -lt $w ]; do
  printf "#"
  i=$((i + 1))
done
echo

$ sh src/render.sh --width 7
#######

$ git -c advice.detachedHead=false checkout -q v1; sh src/render.sh --width 7; git checkout -q main
####
```

The render tool draws a bar. At the tip, `src/render.sh --width 7` draws a seven-wide bar; at the `v1` tag it ignores the option and draws four. Somewhere in between, the `--width` option arrived.

Nothing here is broken. There is no bug, no regression, nothing that "fails". There is a property — the tool understands `--width` — that the old end does not have and the new end does, and a question about where it started. That is the general shape of a bisect, and the vocabulary of `good` and `bad` does not fit it at all.

The graph matters as much as the question. Seventeen commits sit between `v1` and the tip, but only eleven of them are on the trunk: the rest are inside two branches that were merged. Three commits touch `src/` at all. Those three numbers are three different searches, and this lesson runs all of them.

## Old and new, or whatever you call them

```console runnable
$ git bisect start --term-old absent --term-new present
status: waiting for both good and bad commits

$ git bisect terms
Your current terms are absent for the old state
and present for the new state.

$ git bisect present main
status: waiting for good commit(s), bad commit known

$ git bisect absent v1
Bisecting: 7 revisions left to test after this (roughly 3 steps)
[e31d8cdbdbaee9c68f2de842a4a2ff47cc7ad240] merge the width option

$ git bisect good
error: Invalid command: you're currently in a present/absent bisect
fatal: unknown command: 'good'

usage: git bisect start [--term-(bad|new)=<term-new> --term-(good|old)=<term-old>]
                        [--no-checkout] [--first-parent] [<bad> [<good>...]] [--] [<pathspec>...]
   or: git bisect (bad|new|<term-new>) [<rev>]
   or: git bisect (good|old|<term-old>) [<rev>...]
   or: git bisect terms [--term-(good|old) | --term-(bad|new)]
   or: git bisect skip [(<rev>|<range>)...]
   or: git bisect next
   or: git bisect reset [<commit>]
   or: git bisect (visualize|view)
   or: git bisect replay <logfile>
   or: git bisect log
   or: git bisect run <cmd> [<arg>...]
   or: git bisect help


$ git bisect terms --term-old; git bisect terms --term-new
absent
present

$ git bisect log | head -3
git bisect start '--term-old' 'absent' '--term-new' 'present'
# status: waiting for both good and bad commits
# present: [2e12fb67bd87a4504e5b022bc932a3dc4a15e542] an eighth note

$ git bisect reset
Previous HEAD position was e31d8cd merge the width option
Switched to branch 'main'
```

`git bisect start --term-old absent --term-new present` opens a session with its own vocabulary. `git bisect terms` reads it back — two lines, old state first — and `git bisect terms --term-old` prints just the one word, which is what a script would ask for.

The words then **become the subcommands**. `git bisect present main` marks the tip as having the property; `git bisect absent v1` marks the tag as not having it. There is no `good` and `bad` any more, and typing one gets a flat refusal: `error: Invalid command: you're currently in a present/absent bisect`, followed by the usage summary, which is a decent map of the whole command family. The manual is explicit that you cannot mix the two vocabularies in one session.

Two pairs come built in. `good`/`bad` is the default; `old`/`new` works without any `--term-*` flags at all, as long as you start with a bare `git bisect start` and then say `git bisect new` — the session picks up the pair from the first word you use. Custom terms are for when even `old` and `new` read badly: `--term-old fast --term-new slow` for a performance regression, `--term-old broken --term-new fixed` when you are hunting for the commit that fixed something.

The log records the session with the terms in it, so a replayed session keeps its vocabulary too.

## A script whose codes mean old and new

```console runnable
$ cat ../look.sh
# 0 absent (old), 1 present (new), 125 untestable
[ -f src/render.sh ] || exit 125
sh -n src/render.sh 2>/dev/null || exit 125
sh src/render.sh --width 7 | grep -qx '#######' && exit 1
exit 0

$ sh ../look.sh; print "at the tip: $?"
at the tip: 1

$ git -c advice.detachedHead=false checkout -q v1; sh ../look.sh; print "at v1: $?"
at v1: 0

$ git -c advice.detachedHead=false checkout -q 49fbc96; git log --oneline -1; sh ../look.sh; print "half written: $?"
49fbc96 start the width option
half written: 125

$ git checkout -q main
```

The script is the same shape as any run script — 0, 1, 125 — but read what each one now means. Exit 0 is **absent**, the old state, the one where the option is not there yet. Exit 1 is **present**, the new state. The protocol never changed: 0 is always term-old and 1 to 127 (except 125) is always term-new. What changed is which of those is the state you are hunting.

Get that backwards and the search runs perfectly to a confident wrong answer, somewhere near the far end of the range. This is the single most common mistake with custom terms, and it is worth saying out loud before you type `run`: zero means the old word.

So the test runs the tool with `--width 7` and exits **1** when the bar is seven marks wide, because a seven-wide bar is the new state. The `grep -qx` is doing two jobs: `-x` demands the whole line match, so a four-wide bar does not accidentally count, and `-q` keeps the output quiet.

The first two lines are the untestable guard, as before: no file, or a file that `sh -n` cannot parse, is 125. One commit on the branch — `49fbc96 start the width option` — is exactly that, a half-written option that does not parse. Checked at the three commits whose answers we know, the script says 1 at the tip, 0 at `v1`, and 125 at the half-written commit.

## The search that walks into the branch

```console runnable
$ git bisect start --term-old absent --term-new present main v1
Bisecting: 7 revisions left to test after this (roughly 3 steps)
[e31d8cdbdbaee9c68f2de842a4a2ff47cc7ad240] merge the width option

$ git bisect run sh ../look.sh
running 'sh' '../look.sh'
Bisecting: 4 revisions left to test after this (roughly 2 steps)
[ab6019f97ae8642cc1f1467724bcc1aa09e7e5e9] a third note
running 'sh' '../look.sh'
Bisecting: 2 revisions left to test after this (roughly 1 step)
[a850a1ee580b30eb02dc0795fb3b0db552f5361f] make it parse again
running 'sh' '../look.sh'
Bisecting: 0 revisions left to test after this (roughly 1 step)
[a2b00c800ea5431528dda1c20b0104f7d3f337b5] document the width option
running 'sh' '../look.sh'
Bisecting: 0 revisions left to test after this (roughly 0 steps)
[fe0ee7108c7384ccbfdecb3219591425e5521cf6] add the width option
running 'sh' '../look.sh'
fe0ee7108c7384ccbfdecb3219591425e5521cf6 is the first present commit
commit fe0ee7108c7384ccbfdecb3219591425e5521cf6
Author: J Lerner <jl@example.invalid>
Date:   Mon Mar 9 09:00:00 2026 +0000

    add the width option

 src/render.sh | 6 +++++-
 1 file changed, 5 insertions(+), 1 deletion(-)
bisect found first bad commit

$ git bisect log | tail -4
git bisect present a2b00c800ea5431528dda1c20b0104f7d3f337b5
# present: [fe0ee7108c7384ccbfdecb3219591425e5521cf6] add the width option
git bisect present fe0ee7108c7384ccbfdecb3219591425e5521cf6
# first present commit: [fe0ee7108c7384ccbfdecb3219591425e5521cf6] add the width option

$ git bisect reset
Previous HEAD position was fe0ee71 add the width option
Switched to branch 'main'
```

Five tests. The first lands on the merge commit, which is already `present`; then a trunk commit before the branch, which is `absent`; and from there the search has nowhere to go but **into the branch**, because that is where the commits between those two answers live. It walks `make it parse again` (absent), `document the width option` (present), and finally `add the width option`, and reports it: `fe0ee710... is the first present commit`.

That answer is correct and useful. `fe0ee71` is the commit that wrote the feature, the diff is five lines in one file, and the author is the person to ask.

Notice what the search did with the untestable commit this time: nothing. It never landed on `49fbc96`, so it never needed to skip it. A commit that cannot be tested only costs you a step if the search happens to choose it, and whether it does depends on the shape of the graph, not on anything you control.

The log tells the story in the session's own words — `git bisect present`, `git bisect absent` — and ends with `# first present commit`.

## The search that stays on the trunk

```console runnable
$ git bisect start --first-parent --term-old absent --term-new present main v1
Bisecting: 5 revisions left to test after this (roughly 3 steps)
[e31d8cdbdbaee9c68f2de842a4a2ff47cc7ad240] merge the width option

$ git bisect run sh ../look.sh
running 'sh' '../look.sh'
Bisecting: 2 revisions left to test after this (roughly 1 step)
[b23ca2304b0dd11a719e8dd56a7d35495002be37] another note
running 'sh' '../look.sh'
Bisecting: 0 revisions left to test after this (roughly 1 step)
[ab6019f97ae8642cc1f1467724bcc1aa09e7e5e9] a third note
running 'sh' '../look.sh'
e31d8cdbdbaee9c68f2de842a4a2ff47cc7ad240 is the first present commit
commit e31d8cdbdbaee9c68f2de842a4a2ff47cc7ad240
Merge: ab6019f a2b00c8
Author: J Lerner <jl@example.invalid>
Date:   Wed Mar 11 09:00:00 2026 +0000

    merge the width option

 docs/widen.md | 1 +
 src/render.sh | 6 +++++-
 2 files changed, 6 insertions(+), 1 deletion(-)
 create mode 100644 docs/widen.md
bisect found first bad commit

$ git bisect reset
Previous HEAD position was ab6019f a third note
Switched to branch 'main'

$ git log --oneline e31d8cd^1..e31d8cd^2
a2b00c8 document the width option
fe0ee71 add the width option
a850a1e make it parse again
49fbc96 start the width option
```

Same range, same script, one extra flag, different answer. `--first-parent` tells the search to follow only the first parent when it meets a merge, which means the commits inside a merged branch are not candidates at all. The range shrinks from seventeen commits to eleven, the search finishes in three tests instead of five, and the first `present` commit is `e31d8cd`, the merge.

The manual says what it is for in two sentences: in detecting regressions introduced through the merging of a branch, the merge commit will be identified as the introduction of the bug and its ancestors will be ignored. Both answers are true at once. `fe0ee71` is where the change was **written**; `e31d8cd` is where it **arrived** on `main`. If you are asking who wrote this, you want the first. If you are asking which release contains it, or which merge to revert, or what else came in at the same moment, you want the second — and the second is the only one that is meaningful if the branch was never tested in isolation, which is the usual case.

That last point is the practical argument for `--first-parent` on a trunk-based repository. Commits inside a feature branch are work in progress: they may not build, may not pass, may be mid-refactor. Testing them tells you about a state that never ran anywhere. The trunk's first-parent line is the set of states that actually existed, which is the same reasoning [[branches-and-merging]] gives for reading history along the first parent in the first place.

Listing the branch's own commits afterwards — the range between the merge's two parents — shows exactly what `--first-parent` declined to look at: the four commits of the `widen` branch, the real answer among them.

## Narrowing by path

```console runnable
$ git log --oneline v1..main -- src/
fe0ee71 add the width option
a850a1e make it parse again
49fbc96 start the width option

$ git bisect start --term-old absent --term-new present main v1 -- src/
Bisecting: 1 revision left to test after this (roughly 1 step)
[49fbc96bf90a55f4e277ebf56a5e6699332af940] start the width option

$ git bisect run sh ../look.sh
running 'sh' '../look.sh'
Bisecting: 1 revision left to test after this (roughly 1 step)
[a850a1ee580b30eb02dc0795fb3b0db552f5361f] make it parse again
running 'sh' '../look.sh'
Bisecting: -1 revisions left to test after this (roughly 0 steps)
[fe0ee7108c7384ccbfdecb3219591425e5521cf6] add the width option
running 'sh' '../look.sh'
fe0ee7108c7384ccbfdecb3219591425e5521cf6 is the first present commit
commit fe0ee7108c7384ccbfdecb3219591425e5521cf6
Author: J Lerner <jl@example.invalid>
Date:   Mon Mar 9 09:00:00 2026 +0000

    add the width option

 src/render.sh | 6 +++++-
 1 file changed, 5 insertions(+), 1 deletion(-)
bisect found first bad commit

$ git bisect reset
Previous HEAD position was fe0ee71 add the width option
Switched to branch 'main'
```

If you already know which part of the tree is involved, say so. `git bisect start ... main v1 -- src/` takes a pathspec after `--`, and the candidates become only the commits that touched `src/` — three of them, exactly what `git log --oneline v1..main -- src/` lists and `git rev-list --count` counts. Fourteen docs commits never get checked out at all.

The search finishes in three tests and lands on `fe0ee71` again. The pathspec does not change the answer here; it changes the work. In a repository where the range is two thousand commits and forty of them touch the directory you care about, that is the difference between eleven steps and six, and each of those steps may be a build.

The rule for trusting it is the same rule as for any history simplification, which [[inspecting-history]] covers in detail: the candidate set is the set of commits that changed those paths, so a change that reached your paths from somewhere else — a renamed directory, a build file outside the pathspec, a dependency bump — is invisible to the search and the answer will be the wrong commit, confidently. Narrow by path when you are sure the cause is in the path.

One cosmetic oddity worth recognising rather than worrying about: with a pathspec, the step counter can print `Bisecting: -1 revisions left to test after this`. The estimate is computed from the unsimplified graph; the search is fine.

## Why skipping the branch is not the same thing

```console runnable
$ git bisect start --term-old absent --term-new present main v1
Bisecting: 7 revisions left to test after this (roughly 3 steps)
[e31d8cdbdbaee9c68f2de842a4a2ff47cc7ad240] merge the width option

$ git bisect skip e31d8cd^1..e31d8cd^2
Bisecting: 6 revisions left to test after this (roughly 3 steps)
[0d1acd6e4798cbc1d41c1ad4f0addd9a08dbd12e] a fourth note

$ git bisect run sh ../look.sh 2>&1
running 'sh' '../look.sh'
Bisecting: 4 revisions left to test after this (roughly 2 steps)
[ab6019f97ae8642cc1f1467724bcc1aa09e7e5e9] a third note
running 'sh' '../look.sh'
Bisecting: 2 revisions left to test after this (roughly 2 steps)
[e31d8cdbdbaee9c68f2de842a4a2ff47cc7ad240] merge the width option
running 'sh' '../look.sh'
There are only 'skip'ped commits left to test.
The first present commit could be any of:
a850a1ee580b30eb02dc0795fb3b0db552f5361f
fe0ee7108c7384ccbfdecb3219591425e5521cf6
49fbc96bf90a55f4e277ebf56a5e6699332af940
a2b00c800ea5431528dda1c20b0104f7d3f337b5
e31d8cdbdbaee9c68f2de842a4a2ff47cc7ad240
We cannot bisect more!
error: bisect run cannot continue any more

$ git bisect reset
Previous HEAD position was e31d8cd merge the width option
Switched to branch 'main'
```

Here is the thing people reach for when they want the merge commit and do not know about `--first-parent`: skip the branch by hand. `git bisect skip` takes a range, so skipping from the merge's first parent to its second — `e31d8cd^1..e31d8cd^2`, the four commits the branch added — looks like it should leave the merge as the only possible answer.

It does not. Skipping says **untestable**, not **not a candidate**, and those are different claims. The search still has to decide whether the change arrived at the merge or somewhere inside the branch, and it has no testable commit that can tell those apart. So it gives up honestly: `There are only 'skip'ped commits left to test`, followed by five possible first-present commits — the four branch commits and the merge.

That is the whole distinction in one output. A skip withholds a judgement; `--first-parent` changes the question. If you want the merge to be the answer, you have to say that the branch's interior is not part of the search, and the flag is how you say it.

Skip ranges are still useful, just for a different job: a stretch of history that genuinely cannot be built — an old toolchain, a vanished dependency — is exactly what `git bisect skip v2.5..v2.6` is for. Use it to exclude the untestable, not to shape the answer.

## What the manual says

```console runnable
$ MANWIDTH=78 git help bisect 2>/dev/null | col -bx | sed -n "/^   Alternate terms/,+13p"
   Alternate terms
       Sometimes you are not looking for the commit that introduced a
       breakage, but rather for a commit that caused a change between some
       other "old" state and "new" state. For example, you might be looking
       for the commit that introduced a particular fix. Or you might be
       looking for the first commit in which the source-code filenames were
       finally all converted to your company's naming standard. Or whatever.

       In such cases it can be very confusing to use the terms "good" and
       "bad" to refer to "the state before the change" and "the state after
       the change". So instead, you can use the terms "old" and "new",
       respectively, in place of "good" and "bad". (But note that you cannot
       mix "good" and "bad" with "old" and "new" in a single session.)


$ MANWIDTH=78 git help bisect 2>/dev/null | col -bx | sed -n "/^       If you would like to use your own terms/,+16p"
       If you would like to use your own terms instead of "bad"/"good" or
       "new"/"old", you can choose any names you like (except existing bisect
       subcommands like reset, start, ...) by starting the bisection using

           git bisect start --term-old <term-old> --term-new <term-new>

       For example, if you are looking for a commit that introduced a
       performance regression, you might use

           git bisect start --term-old fast --term-new slow

       Or if you are looking for the commit that fixed a bug, you might use

           git bisect start --term-new fixed --term-old broken

       Then, use git bisect <term-old> and git bisect <term-new> instead of
       git bisect good and git bisect bad to mark commits.

$ MANWIDTH=78 git help bisect 2>/dev/null | col -bx | sed -n "/^       --first-parent/,+6p"
       --first-parent
           Follow only the first parent commit upon seeing a merge commit.

           In detecting regressions introduced through the merging of a
           branch, the merge commit will be identified as introduction of the
           bug and its ancestors will be ignored.


$ MANWIDTH=78 git help bisect 2>/dev/null | col -bx | sed -n "/^   Cutting down bisection by giving more parameters/,+12p"
   Cutting down bisection by giving more parameters to bisect start
       You can further cut down the number of trials, if you know what part
       of the tree is involved in the problem you are tracking down, by
       specifying pathspec parameters when issuing the bisect start command:

           $ git bisect start -- arch/i386 include/asm-i386

       If you know beforehand more than one good commit, you can narrow the
       bisect space down by specifying all of the good commits immediately
       after the bad commit when issuing the bisect start command:

           $ git bisect start v2.6.20-rc6 v2.6.20-rc4 v2.6.20-rc1 --
                              # v2.6.20-rc6 is bad

$ MANWIDTH=78 git help bisect 2>/dev/null | col -bx | sed -n "/^       You can also skip a range of commits/,+11p"
       You can also skip a range of commits, instead of just one commit,
       using range notation. For example:

           $ git bisect skip v2.5..v2.6

       This tells the bisect process that no commit after v2.5, up to and
       including v2.6, should be tested.

       Note that if you also want to skip the first commit of the range you
       would issue the command:

           $ git bisect skip v2.5 v2.5..v2.6
```

The "Alternate terms" section opens with the case this lesson is built on: sometimes you are not looking for the commit that introduced a breakage, but for a commit that caused a change between some other old state and new state. Its examples — the commit that introduced a particular fix, the first commit in which the filenames were finally all converted to the naming standard — are worth remembering, because they are the ones people never think to bisect for.

Then the rule, in parentheses: you cannot mix "good" and "bad" with "old" and "new" in a single session. And the recipe for your own words, with the two examples the manual chooses: `--term-old fast --term-new slow` for a performance regression, `--term-new fixed --term-old broken` for a search for a fix. Note that the second one reverses the usual direction of time in your head — "fixed" is the new state — and the words make that obvious in a way `good` and `bad` never would.

`--first-parent` gets six lines and they are enough: follow only the first parent upon seeing a merge commit, and the merge will be identified as the introduction of the bug, its ancestors ignored.

The pathspec is documented under "Cutting down bisection by giving more parameters to bisect start", alongside a second trick this lesson has not used: you can name several good commits at once, `git bisect start <bad> <good> <good> <good> --`, and the search starts from the youngest of them. If three releases are known good, say so and skip everything older.

And the skip range, with its own small warning in the following paragraph: `git bisect skip v2.5..v2.6` excludes everything after `v2.5` up to and including `v2.6`, and if you want `v2.5` itself excluded too you have to name it separately. Range notation here is the same exclusive-start rule as everywhere else in Git.

The next lesson takes the bisect machinery off the working tree entirely: `--no-checkout`, `BISECT_HEAD`, and searching a history whose commits you never check out.

```task
id: btf-name-the-two-ends
title: Give the search its own vocabulary
goal: |
  `~/lab/debugging-and-automation/terms` holds `yard`, the render project: a tag `v1` where `src/render.sh --width 7` draws a four-wide bar, and a tip where it draws a seven-wide one.

  Open a bisect session whose two ends are called `absent` and `present` — `absent` for the old state, `present` for the new one — and mark the tip and the tag with those words. Then try to mark something with the word `good` and keep what Git says about it.

  Write four files in the lab directory:

  - `terms.txt`: the two words Git reports for this session, old first, both on one line;
  - `head.txt`: the full object id of the commit the session checks out once both ends are marked;
  - `refused.txt`: the first line Git prints when you try `git bisect good`;
  - `branch.txt`: the branch you are on once the session is ended.
hints:
  - '`git bisect start --term-old <word> --term-new <word>` names the ends; after that the words themselves are the subcommands.'
  - '`git bisect terms --term-old` and `git bisect terms --term-new` each print one word, and `xargs` will put the two on one line.'
  - 'The refusal goes to standard error, so redirect it before taking the first line.'
  - 'Read the checked-out commit with `git rev-parse HEAD` while the session is still open.'
checks:
  - name: The session has its own words
    run: "cd /home/learner/lab/debugging-and-automation/terms && cat terms.txt"
    expect: "absent present"
  - name: And it starts in the middle, on the merge
    run: "cd /home/learner/lab/debugging-and-automation/terms && cat head.txt"
    expect: "e31d8cdbdbaee9c68f2de842a4a2ff47cc7ad240"
  - name: The old words are refused
    run: "cd /home/learner/lab/debugging-and-automation/terms && cat refused.txt"
    expect: "error: Invalid command: you're currently in a present/absent bisect"
  - name: And the session was ended
    run: "cd /home/learner/lab/debugging-and-automation/terms && { cat branch.txt; git -C yard rev-parse --abbrev-ref HEAD; } | xargs"
    expect: "main main"
setup: |
  MERGES_DIR=/home/learner/lab/debugging-and-automation/terms
  @include shared/merges-start.sh
solution: |
  cd ~/lab/debugging-and-automation/terms/yard
  git bisect start --term-old absent --term-new present
  git bisect present main
  git bisect absent v1
  { git bisect terms --term-old; git bisect terms --term-new; } | xargs > ../terms.txt
  git rev-parse HEAD > ../head.txt
  git bisect good 2>&1 | head -1 > ../refused.txt
  git bisect reset
  git rev-parse --abbrev-ref HEAD > ../branch.txt
```

```task
id: btf-two-answers
title: Ask the same question twice and get two commits
goal: |
  `~/lab/debugging-and-automation/trunk` holds the same project.

  Write a run script called `look.sh` in the lab directory — not inside the repository — that exits 0 when `src/render.sh --width 7` draws a four-wide bar, exits 1 when it draws a seven-wide one, and exits 125 when the script at that commit does not parse.

  Then search `v1..main` twice with it, keeping each run's output in a file: once plainly, and once with the search confined to the trunk. Use `absent` and `present` as the two words both times.

  Write four files in the lab directory:

  - `wrote.txt`: the full object id the plain search names;
  - `arrived.txt`: the full object id the trunk-only search names;
  - `tests.txt`: how many times the script ran in each search, plain first, both on one line;
  - `parents.txt`: how many parents the trunk-only answer has.
hints:
  - 'Exit 0 is the *old* term and 1 is the *new* one, so a seven-wide bar — the new state — must exit 1.'
  - '`sh -n <file>` reports a parse error without running the script, which is the untestable case.'
  - '`git bisect start --first-parent ...` keeps the search on the trunk and never enters a merged branch.'
  - 'Count the runs with a pipeline over each log ending in `wc -l`, and put the two numbers on one line with `xargs`.'
  - 'After a first-parent run HEAD is not left at the commit it found, so take both ids from the line of each log that names the first present commit.'
  - '`git cat-file -p <commit>` prints one `parent` line per parent.'
checks:
  - name: The plain search finds where it was written
    run: "cd /home/learner/lab/debugging-and-automation/trunk && cat wrote.txt"
    expect: "fe0ee7108c7384ccbfdecb3219591425e5521cf6"
  - name: The trunk-only search finds where it arrived
    run: "cd /home/learner/lab/debugging-and-automation/trunk && cat arrived.txt"
    expect: "e31d8cdbdbaee9c68f2de842a4a2ff47cc7ad240"
  - name: And it asked fewer questions to get there
    run: "cd /home/learner/lab/debugging-and-automation/trunk && cat tests.txt"
    expect: "5 3"
  - name: Its answer is a merge
    run: "cd /home/learner/lab/debugging-and-automation/trunk && cat parents.txt"
    expect: "2"
setup: |
  MERGES_DIR=/home/learner/lab/debugging-and-automation/trunk
  @include shared/merges-start.sh
solution: |
  cd ~/lab/debugging-and-automation/trunk
  printf '%s\n' "[ -f src/render.sh ] || exit 125" "sh -n src/render.sh 2>/dev/null || exit 125" "sh src/render.sh --width 7 | grep -qx '#######' && exit 1" "exit 0" > look.sh
  cd yard
  git bisect start --term-old absent --term-new present main v1
  git bisect run sh ../look.sh > ../plain.log 2>&1
  git bisect reset
  git bisect start --first-parent --term-old absent --term-new present main v1
  git bisect run sh ../look.sh > ../trunk.log 2>&1
  git bisect reset
  grep "is the first present commit" ../plain.log | awk '{print $1}' > ../wrote.txt
  grep "is the first present commit" ../trunk.log | awk '{print $1}' > ../arrived.txt
  { grep running ../plain.log | wc -l; grep running ../trunk.log | wc -l; } | xargs > ../tests.txt
  git cat-file -p $(cat ../arrived.txt) | grep "^parent" | wc -l > ../parents.txt
```

```task
id: btf-only-the-source
title: Search only the directory that matters
goal: |
  `~/lab/debugging-and-automation/narrow` holds the same project. Most of its commits only touch `docs/`.

  Write the same `look.sh` run script in the lab directory, then search `v1..main` with the search restricted to the `src/` directory, keeping the run's output in a file. Use `absent` and `present` as the two words again.

  Write four files in the lab directory:

  - `src.txt`: how many commits in the range touch `src/`;
  - `ignored.txt`: how many commits in the range the restricted search can never check — that is, the whole range minus the ones that touch `src/`;
  - `found.txt`: the full object id the restricted search names;
  - `tests.txt`: how many times the script ran.
hints:
  - 'A pathspec goes at the end of `git bisect start`, after a `--`.'
  - '`git rev-list --count <range> -- <path>` counts the commits that touch a path, and the same command without the path counts them all.'
  - 'Arithmetic in the shell is `$(( ... ))`, and a command substitution can go inside it.'
  - 'The restricted run does leave HEAD at the commit it found, but reading the id out of the log works either way.'
checks:
  - name: Three commits touch the source directory
    run: "cd /home/learner/lab/debugging-and-automation/narrow && cat src.txt"
    expect: "3"
  - name: And fourteen are out of the search entirely
    run: "cd /home/learner/lab/debugging-and-automation/narrow && cat ignored.txt"
    expect: "14"
  - name: The restricted search reaches the same commit
    run: "cd /home/learner/lab/debugging-and-automation/narrow && cat found.txt"
    expect: "fe0ee7108c7384ccbfdecb3219591425e5521cf6"
  - name: In three tests instead of five
    run: "cd /home/learner/lab/debugging-and-automation/narrow && cat tests.txt"
    expect: "3"
setup: |
  MERGES_DIR=/home/learner/lab/debugging-and-automation/narrow
  @include shared/merges-start.sh
solution: |
  cd ~/lab/debugging-and-automation/narrow
  printf '%s\n' "[ -f src/render.sh ] || exit 125" "sh -n src/render.sh 2>/dev/null || exit 125" "sh src/render.sh --width 7 | grep -qx '#######' && exit 1" "exit 0" > look.sh
  cd yard
  git rev-list --count v1..main -- src/ > ../src.txt
  printf '%s\n' "$(( $(git rev-list --count v1..main) - $(git rev-list --count v1..main -- src/) ))" > ../ignored.txt
  git bisect start --term-old absent --term-new present main v1 -- src/
  git bisect run sh ../look.sh > ../path.log 2>&1
  git bisect reset
  grep "is the first present commit" ../path.log | awk '{print $1}' > ../found.txt
  grep running ../path.log | wc -l > ../tests.txt
```

```task
id: btf-skip-is-not-scope
title: Skip the branch and watch the answer turn into a list
goal: |
  `~/lab/debugging-and-automation/blunt` holds the same project.

  Somebody suggests that instead of confining the search to the trunk, you simply skip every commit the `widen` branch added — the range between the two parents of the merge `e31d8cd` — and let the search name the merge. Try it: write the same `look.sh` run script in the lab directory, start a session over `v1..main` with the words `absent` and `present`, skip that range, and run the script, keeping everything the run prints in a file.

  Write four files in the lab directory, reading the session before you end it:

  - `status.txt`: the exit status of the run;
  - `listed.txt`: how many object ids the run offers as possible first present commits;
  - `skips.txt`: how many `git bisect skip` lines the session log records;
  - `branch.txt`: the branch you are on once the session is ended.
hints:
  - 'Record `$?` on the line straight after the run, before anything else runs.'
  - 'Redirect both streams into the log, or the error line will not be in it.'
  - 'The candidates run from the line that introduces them to the line that says bisecting cannot continue; `sed` can print that range for you to count, minus its first and last lines.'
  - 'A skipped range is recorded in the log one commit at a time, so count the lines that begin with the skip command.'
checks:
  - name: The run cannot finish
    run: "cd /home/learner/lab/debugging-and-automation/blunt && cat status.txt"
    expect: "2"
  - name: And offers five commits instead of one
    run: "cd /home/learner/lab/debugging-and-automation/blunt && cat listed.txt"
    expect: "5"
  - name: The range was recorded as four separate skips
    run: "cd /home/learner/lab/debugging-and-automation/blunt && cat skips.txt"
    expect: "4"
  - name: And the session was ended
    run: "cd /home/learner/lab/debugging-and-automation/blunt && { cat branch.txt; git -C yard rev-parse --abbrev-ref HEAD; } | xargs"
    expect: "main main"
setup: |
  MERGES_DIR=/home/learner/lab/debugging-and-automation/blunt
  @include shared/merges-start.sh
solution: |
  cd ~/lab/debugging-and-automation/blunt
  printf '%s\n' "[ -f src/render.sh ] || exit 125" "sh -n src/render.sh 2>/dev/null || exit 125" "sh src/render.sh --width 7 | grep -qx '#######' && exit 1" "exit 0" > look.sh
  cd yard
  git bisect start --term-old absent --term-new present main v1
  git bisect skip e31d8cd^1..e31d8cd^2
  git bisect run sh ../look.sh > ../blunt.log 2>&1
  printf '%s\n' "$?" > ../status.txt
  sed -n "/could be any of/,/We cannot/p" ../blunt.log | sed -e 1d -e '$d' | wc -l > ../listed.txt
  git bisect log | grep "^git bisect skip" | wc -l > ../skips.txt
  git bisect reset
  git rev-parse --abbrev-ref HEAD > ../branch.txt
```

```quiz
id: btf-zero-is-the-old-word
question: "You start a session with `git bisect start --term-old broken --term-new fixed` to find the commit that fixed a bug, and hand it a run script. What must the script's exit status be at a commit where the bug is still present?"
options:
  - id: a
    text: "0, because 0 always means the old term, which here is `broken`"
    correct: true
  - id: b
    text: "1, because the bug being present is a failure and failures exit non-zero"
  - id: c
    text: "125, because the commit does not demonstrate the property being searched for"
  - id: d
    text: "Either 0 or 1; with custom terms Git works out which end the script means from the first two answers"
explanation: |
  The protocol between a run script and Git never changes: exit 0 is the old term, 1 to 127 except 125 is the new term, 125 is untestable, 128 and above abort. Renaming the ends renames nothing in that contract. What changes is which state the old term describes — and when you are hunting for a fix, the old state is the broken one, so the script exits 0 where the bug is still there and non-zero where it is gone. That reads backwards to anyone used to test runners, which is why the manual's own example of custom terms is this exact case. Get it the wrong way round and the search still completes, still prints a commit, and is wrong by roughly the width of the range.
```

```quiz
id: btf-two-correct-answers
question: "A feature branch with four commits was merged into `main`. Bisecting the whole range names a commit inside the branch; bisecting with `--first-parent` names the merge. Which answer is correct?"
options:
  - id: a
    text: "Both: one is where the change was written, the other is where it reached the trunk, and which you want depends on the question"
    correct: true
  - id: b
    text: "The commit inside the branch; the merge only moved an existing change, so it cannot have introduced anything"
  - id: c
    text: "The merge; commits inside a branch are not part of the trunk's history and bisect should never have tested them"
  - id: d
    text: "Neither can be trusted, because a history with merges is not a sequence and bisect assumes one"
explanation: |
  The two searches answer two questions. Walking the whole graph asks "which commit first had this property", and the honest answer is the commit on the branch that wrote it. `--first-parent` asks "which state of the trunk first had this property", and the answer is the merge, because the trunk went from not having it to having it in one step. Pick by what you will do next: to find the author and read a five-line diff, you want the branch commit; to decide which release contains the change, what else arrived with it, or what to revert, you want the merge — reverting a merge is one commit, reverting four is four. There is also a practical reason to prefer `--first-parent` on a trunk-based repository: the commits inside a branch are work in progress and may describe states that never ran anywhere.
```

```quiz
id: btf-pathspec-blind-spot
question: "You restrict a bisect to `src/` with `git bisect start <bad> <good> -- src/` and it names a commit. When is that answer wrong?"
options:
  - id: a
    text: "When the change actually came from outside the pathspec — a build file, a dependency bump, a renamed directory — because those commits were never candidates"
    correct: true
  - id: b
    text: "When the range contains merge commits, which a pathspec makes bisect skip"
  - id: c
    text: "When the pathspec matches more than one directory, which makes the candidate set ambiguous"
  - id: d
    text: "Never: a pathspec only removes commits that cannot possibly have caused the change"
explanation: |
  A pathspec applies the same history simplification as `git log -- <path>`: the candidate set becomes the commits that changed those paths, and everything else is invisible. That is an assumption you are asserting, not something Git verifies. If the real cause was a version bump in a lockfile, a compiler flag in a Makefile, or a directory rename that moved the code into `src/` from somewhere else, the search never gets a chance to find it and instead converges on the nearest commit that did touch the path — a confident, specific, wrong answer. Narrowing by path is the cheapest speed-up a bisect has, and the price is that it is only as good as your guess about where the cause lives.
```

```quiz
id: btf-skip-versus-scope
question: "To make a bisect blame a merge rather than the commits inside the merged branch, you run `git bisect skip <merge>^1..<merge>^2` before the search. What happens?"
options:
  - id: a
    text: "The run ends with `There are only 'skip'ped commits left to test` and lists the branch commits and the merge as possible answers"
    correct: true
  - id: b
    text: "The search ignores the branch and reports the merge, which is what `--first-parent` does by another route"
  - id: c
    text: "Git refuses the range, because `skip` takes a single commit"
  - id: d
    text: "The branch commits are removed from the range, and the search reports whichever trunk commit comes after the merge"
explanation: |
  `skip` says a commit cannot be tested; it does not say a commit is not a candidate. After the trunk commit before the branch answers old and the merge answers new, the only commits that could separate them are the skipped ones, so the search has nothing left to try and says so, offering every commit it could not rule out — the four branch commits and the merge. `--first-parent` is a different claim: it removes the branch's interior from the graph the search walks, so the merge is the only commit where the trunk's state can have changed, and the search converges on it. Skip ranges earn their keep elsewhere, on a stretch of history that genuinely cannot be built, where you are excluding the untestable rather than trying to shape the answer.
```
