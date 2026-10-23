---
id: revision-selection
title: Revisions, ranges and pathspecs
summary: "Name commits without pasting hashes. Resolve one name with git rev-parse --verify, walk the first-parent line with ~n, pick a merge parent with ^n, peel a commit to its tree or to a file inside it, read the reflog selectors HEAD@{1} and @{-1}, then select sets of commits with A..B, A...B and ^A B, and limit any command to paths with a pathspec after --."
minutes: 40
objectives:
  - Resolve a name to exactly one object with git rev-parse, making failure loud with --verify and silent with --verify --quiet
  - Count back along the first-parent line with ~n, and choose between a merge commit's parents with ^n
  - Peel a revision to its tree, to a file inside it, or to the commit whose message matches a pattern
  - Read the reflog selectors HEAD@{n}, main@{n} and @{-1}, and say how they differ from ancestry
  - List what one ref has and another does not with A..B, and what the two disagree on with A...B --left-right
  - Separate revisions from paths with --, and narrow history to paths with pathspec patterns and :(exclude)
sources:
  - title: "Pro Git, 7.1 Revision Selection"
    url: https://git-scm.com/book/en/v2/Git-Tools-Revision-Selection
  - title: "gitrevisions"
    url: https://git-scm.com/docs/gitrevisions
  - title: "git-rev-parse"
    url: https://git-scm.com/docs/git-rev-parse
  - title: "git-rev-list"
    url: https://git-scm.com/docs/git-rev-list
  - title: "git-log"
    url: https://git-scm.com/docs/git-log
resources:
  - title: "gitrevisions: specifying ranges"
    url: https://git-scm.com/docs/gitrevisions#_specifying_ranges
    kind: reference
    note: "The two-dot and three-dot forms, written out as set operations; the section to re-read when a range surprises you."
  - title: "gitglossary: pathspec"
    url: https://git-scm.com/docs/gitglossary#def_pathspec
    kind: reference
    note: "Every pathspec form, including the :(magic) prefixes this lesson uses twice."
  - title: "git-reflog"
    url: https://git-scm.com/docs/git-reflog
    kind: reference
    note: "The log behind the @{n} selectors, including how long its entries survive."
---

## One repository, three lines of work

Every Git command that reads history takes a revision: a string that names a commit. A full hash is one, and it is the worst one to type. The rest of this lesson is the alternatives, which you can read off the shape of the history instead of copying from a previous command's output.

Pro Git collects them in [Revision Selection](https://git-scm.com/book/en/v2/Git-Tools-Revision-Selection), and the complete grammar is [gitrevisions](https://git-scm.com/docs/gitrevisions). To have something to resolve them against, build a history with a merge in it and a branch that was never merged.

The commands below are the ones from [[everyday-git]], plus three that belong to [[branches-and-merging]]: `git switch -c` starts a parallel line of work, `git switch` moves between lines, and `git merge --no-ff` joins one back while keeping a merge commit. They are here for the shape; the branching module explains them properly.

```console runnable
$ mkdir -p ~/lab/inspecting-history/revisions

$ cd ~/lab/inspecting-history/revisions

$ git config set --global user.name "John Doe"

$ git config set --global user.email john@example.com

$ mkdir orders

$ cd orders

$ git init -b main -q

$ printf 'sourdough 12\nrye 8\n' > recipes.txt

$ git add recipes.txt

$ git commit -q -m "Record the first order sheet"

$ printf 'olive 3\n' >> recipes.txt

$ git commit -q -a -m "Add the olive loaf"

$ git switch -q -c weekend

$ printf 'cinnamon 6\n' > specials.txt

$ git add specials.txt

$ git commit -q -m "Add the weekend specials"

$ printf 'cinnamon,2.10\n' > specials-prices.csv

$ git add specials-prices.csv

$ git commit -q -m "Price the weekend specials"

$ git switch -q main

$ printf 'sourdough,3.20\nrye,2.80\n' > prices.csv

$ git add prices.csv

$ git commit -q -m "Publish the first price list"

$ git switch -q -c evening

$ printf 'focaccia 4\n' > evening.txt

$ git add evening.txt

$ git commit -q -m "Draft the evening menu"

$ printf 'canele 6\n' >> evening.txt

$ git commit -q -a -m "Add the late pastries"

$ git switch -q main

$ printf 'Deliveries start at six\n' > delivery.txt

$ git add delivery.txt

$ git commit -q -m "Note the delivery time"

$ git merge -q --no-ff -m "Merge the weekend specials" weekend

$ sed -i 's/^sourdough 12$/sourdough 14/' recipes.txt

$ git commit -q -a -m "Raise the sourdough order"

$ git log --graph --oneline --all
* a286c0f Add the late pastries
* 0dceb38 Draft the evening menu
| * 20ed8d0 Raise the sourdough order
| *   e9573d0 Merge the weekend specials
| |\  
| | * 23dcfa6 Price the weekend specials
| | * b2f57b0 Add the weekend specials
| * | ce66982 Note the delivery time
|/ /  
* / 95ae4ad Publish the first price list
|/  
* 05bfd1c Add the olive loaf
* 67326c8 Record the first order sheet
```

Read the graph from the bottom. Two commits are shared by everything. Then `evening` leaves at `95ae4ad` and gains two commits of its own, which no other branch has. `weekend` leaves at `05bfd1c`, gains two, and comes back at `e9573d0`, the merge. `main` ends at `20ed8d0`.

Your hashes will differ from the ones printed here — they are computed from the commit's content, which includes the time it was made. Every selector below is written so that you never need to type one.

## Resolving one name

`git rev-parse` is the resolver the other commands use internally. Give it a revision and it prints the object name it resolves to.

```console runnable
$ git rev-parse HEAD
20ed8d09168c11656e4a53269c7db8c39d8bf847

$ git rev-parse --short HEAD
20ed8d0

$ git rev-parse --short main
20ed8d0

$ git rev-parse --verify --short main
20ed8d0

$ git rev-parse --verify nope
fatal: Needed a single revision

$ git rev-parse --verify --quiet nope || echo no such revision
no such revision

$ git rev-parse --symbolic-full-name HEAD
refs/heads/main

$ git rev-parse --abbrev-ref HEAD
main
```

Six things in that output are worth naming.

`HEAD` and `main` resolve to the same commit because `HEAD` currently names the branch `main`, and `main` points at `20ed8d0`. A revision is not a hash; it is anything Git can turn into one.

`--short` prints the shortest unambiguous prefix, which is seven characters in a repository this small and grows as the object count grows. It is the form the `--oneline` listings use.

`--verify` promises that the argument resolves to exactly one object, and fails loudly when it does not: `fatal: Needed a single revision`. Without `--verify`, `git rev-parse` falls back to treating an unresolvable word as a literal string and prints it back, which is how a typo becomes a silent wrong answer in a script. Note that `--short` already implies `--verify` — a point the next section demonstrates by accident.

`--verify --quiet` suppresses the message and reports the failure only through the exit status, which is what a script wants: the `|| echo` above runs because `git rev-parse` exited non-zero. This is the standard way to ask does this ref exist.

`--symbolic-full-name` goes the other way: instead of resolving to an object, it prints the full ref name, `refs/heads/main`. `--abbrev-ref` prints the short form, `main`. These two are how a prompt or a script learns which branch you are on.

## Counting back along the first parent

A tilde counts back along the first parent. `HEAD~1` is the commit before `HEAD`, `HEAD~2` is two before, and so on. The *first* parent matters once a merge is in the way, because a merge commit has more than one parent and the tilde always takes the first.

```console runnable
$ git log --oneline --first-parent
20ed8d0 Raise the sourdough order
e9573d0 Merge the weekend specials
ce66982 Note the delivery time
95ae4ad Publish the first price list
05bfd1c Add the olive loaf
67326c8 Record the first order sheet

$ git rev-parse HEAD~1 HEAD~2
e9573d037d10da00f8f43cbfafafe0d846a0dfa9
ce66982d88854ecfd88646701b8540a724088a84

$ git rev-parse --short HEAD~1 HEAD~2
fatal: Needed a single revision

$ git rev-parse --short HEAD~2
ce66982

$ git rev-parse --short 'HEAD^^'
ce66982

$ git log --oneline -1 'HEAD~2'
ce66982 Note the delivery time

$ git rev-parse --short 'HEAD^0'
20ed8d0

$ git rev-list --count HEAD
8
```

`git log --first-parent` lists exactly the line the tilde walks: six commits, with the two from `weekend` left out because they are reached through the merge's *second* parent. Counting down that listing, `HEAD~1` is the merge and `HEAD~2` is `Note the delivery time`, which is what `git rev-parse` prints.

`git rev-parse` happily takes several revisions at once and prints one full hash per line — but not with `--short`, which implies `--verify`, and `--verify` means exactly one. That is the `fatal: Needed a single revision` above: not a bad selector, a second one. Ask for them one at a time, or drop `--short` and accept full hashes.

A caret with nothing after it is the same walk by a different spelling: `HEAD^` is the first parent, `HEAD^^` is the first parent of the first parent, and so `HEAD^^` and `HEAD~2` resolve to the same commit. Use whichever reads better; `~5` beats five carets.

`HEAD^0` looks like it should mean nothing and in fact means *this commit* — it is the peel-to-commit form, covered two sections down. `HEAD~0` resolves the same way.

`git rev-list --count HEAD` counts every commit reachable from `HEAD`, which is eight: the six on the first-parent line plus the two from `weekend` that the merge brought in. `git rev-list` is `git log` with the prose stripped out — same traversal, same arguments, bare hashes on standard output — and `--count` prints how many instead of listing them.

## Choosing which parent

`^n` picks the nth parent of a merge commit. For an ordinary commit `^1` is its only parent and `^2` does not exist. For a merge, `^1` is the branch you were on when you merged and `^2` is the branch you merged in.

```console runnable
$ git log --oneline -1 'HEAD~1'
e9573d0 Merge the weekend specials

$ git show --no-patch --format='%h %p %s' 'HEAD~1'
e9573d0 ce66982 23dcfa6 Merge the weekend specials

$ git rev-parse --short 'HEAD~1^1'
ce66982

$ git rev-parse --short 'HEAD~1^2'
23dcfa6

$ git log --oneline -1 'HEAD~1^1'
ce66982 Note the delivery time

$ git log --oneline -1 'HEAD~1^2'
23dcfa6 Price the weekend specials

$ git log --oneline -1 'HEAD~1^2~1'
b2f57b0 Add the weekend specials
```

`git show --no-patch --format='%h %p %s'` prints the merge's own short hash, then `%p`, its parents, then its subject. Two parents, in order: `ce66982` first, `23dcfa6` second. `HEAD~1^1` and `HEAD~1^2` resolve to exactly those, which is all `^n` does — index into that list.

Order is not arbitrary. The first parent is where `HEAD` was when you ran `git merge`, here the tip of `main`; the second is what you named on the command line, here the tip of `weekend`. That is why `--first-parent` means along the branch you were on and why `^2` means the work that came in.

Selectors compose left to right. `HEAD~1^2~1` is three steps: one back along the first parent to the merge, across to its second parent, then one more back along *that* commit's first parent — landing on `Add the weekend specials`. Read it as a path, not as an expression to evaluate inside out.

## Peeling to trees, blobs and messages

A revision does not have to end at a commit. The `^{...}` suffix peels an object to a given type, and a colon reaches inside a commit's tree for a path.

```console runnable
$ git rev-parse --short 'HEAD^{tree}'
13115ff

$ git cat-file -t 'HEAD^{tree}'
tree

$ git rev-parse --short 'HEAD:recipes.txt'
b66b958

$ git cat-file -t 'HEAD:recipes.txt'
blob

$ git cat-file -p 'HEAD:recipes.txt'
sourdough 14
rye 8
olive 3

$ git rev-parse --short 'main^{commit}'
20ed8d0

$ git rev-parse --short ':/olive'
05bfd1c

$ git log --oneline -1 ':/olive'
05bfd1c Add the olive loaf

$ git rev-parse --short 'main^{/sourdough}'
20ed8d0
```

`HEAD^{tree}` is the tree object the commit points at — the directory listing for that snapshot. `git cat-file -t` confirms the type, and in [[git-internals]] these object names are the subject rather than a detail.

`HEAD:recipes.txt` is the file's content *as of that commit*, a blob. `git cat-file -p` prints it: `sourdough 14`, because the last commit raised it from 12. The same form works with any revision, so `HEAD~2:recipes.txt` reads the file two commits ago without touching the working tree. The path is relative to the repository root, not to where you are standing, unless you write it with a leading `./`.

`main^{commit}` asks for the commit a name resolves to, peeling through annotated tags if there are any. For a branch it changes nothing, which is why it looks pointless here; against a tag it is the difference between the tag object and the commit it points at, and [[signing-and-releases]] relies on it.

The last two forms search commit messages instead of counting. `:/olive` means the most recent commit reachable from any ref whose message matches `olive` — a regular expression, not a literal. `main^{/sourdough}` means the same search but starting from `main` and walking back, which is the form to prefer: `:/` searches everything and can land in a branch you did not have in mind. Both are conveniences for finding a commit you remember by what it said.

## Where a ref used to point

`@{n}` is not ancestry. It reads the reflog — the local record of what a ref pointed at over time — so `HEAD@{1}` means *where HEAD pointed one move ago*, including moves that were not commits at all.

```console runnable
$ git reflog -6
20ed8d0 HEAD@{0}: commit: Raise the sourdough order
e9573d0 HEAD@{1}: merge weekend: Merge made by the 'ort' strategy.
ce66982 HEAD@{2}: commit: Note the delivery time
95ae4ad HEAD@{3}: checkout: moving from evening to main
a286c0f HEAD@{4}: commit: Add the late pastries
0dceb38 HEAD@{5}: commit: Draft the evening menu

$ git rev-parse --short 'HEAD@{1}'
e9573d0

$ git log --oneline -1 'HEAD@{3}'
95ae4ad Publish the first price list

$ git rev-parse --symbolic-full-name '@{-1}'
refs/heads/evening

$ git rev-parse --short '@{-1}'
a286c0f

$ git reflog main -3
20ed8d0 main@{0}: commit: Raise the sourdough order
e9573d0 main@{1}: merge weekend: Merge made by the 'ort' strategy.
ce66982 main@{2}: commit: Note the delivery time

$ git rev-parse --short 'main@{2}'
ce66982
```

Each reflog line is one move: the commit the ref held *after* the move, the selector that names it, the kind of move, and a description. `HEAD@{0}` is now. `HEAD@{1}` is one move back, the merge. `HEAD@{3}` is a `checkout` entry — moving from evening to main — which is the point: the reflog counts *moves*, and three moves ago HEAD was somewhere because of a branch switch, not because of a commit. `HEAD@{4}` is on the `evening` branch entirely, a commit that is not an ancestor of today's `HEAD` at all. Ancestry selectors can never reach it; a reflog selector can.

`@{-1}` is the branch you were on before the current one, written without naming it. `--symbolic-full-name` shows it is `refs/heads/evening`, and resolving it gives `a286c0f` — the same commit the `HEAD@{4}` line above holds, because that is where `evening` was left. `git switch -` uses this selector, which is how that shortcut works.

Branch reflogs are separate from HEAD's. `git reflog main` lists what `main` itself held, so `main@{2}` is two *updates of main* ago, skipping every checkout and every commit made on another branch. That is usually the one you want when asking where this branch pointed before you rewrote it.

Two warnings that matter later. These selectors are local: the reflog lives in `.git/logs` and is never cloned or pushed, so `HEAD@{1}` on your machine and on a colleague's mean different commits. And entries expire — ninety days by default for reachable commits, thirty for unreachable ones — so a reflog selector is a recovery tool for recent mistakes, which is how [[undo-and-recovery]] uses it, not a permanent name.

## Two dots and three dots

Everything so far names one commit. A range names a set, and `git log`, `git rev-list` and `git diff` all accept one.

```console runnable
$ git log --oneline main
20ed8d0 Raise the sourdough order
e9573d0 Merge the weekend specials
ce66982 Note the delivery time
23dcfa6 Price the weekend specials
95ae4ad Publish the first price list
b2f57b0 Add the weekend specials
05bfd1c Add the olive loaf
67326c8 Record the first order sheet

$ git log --oneline evening
a286c0f Add the late pastries
0dceb38 Draft the evening menu
95ae4ad Publish the first price list
05bfd1c Add the olive loaf
67326c8 Record the first order sheet

$ git log --oneline main..evening
a286c0f Add the late pastries
0dceb38 Draft the evening menu

$ git log --oneline evening..main
20ed8d0 Raise the sourdough order
e9573d0 Merge the weekend specials
ce66982 Note the delivery time
23dcfa6 Price the weekend specials
b2f57b0 Add the weekend specials

$ git rev-list --count main..evening
2

$ git rev-list --count evening..main
5

$ git rev-list --count ^main evening
2

$ git log --oneline main...evening
20ed8d0 Raise the sourdough order
a286c0f Add the late pastries
e9573d0 Merge the weekend specials
0dceb38 Draft the evening menu
ce66982 Note the delivery time
23dcfa6 Price the weekend specials
b2f57b0 Add the weekend specials

$ git log --oneline --left-right main...evening
< 20ed8d0 Raise the sourdough order
> a286c0f Add the late pastries
< e9573d0 Merge the weekend specials
> 0dceb38 Draft the evening menu
< ce66982 Note the delivery time
< 23dcfa6 Price the weekend specials
< b2f57b0 Add the weekend specials

$ git rev-list --count main...evening
7

$ git log --oneline HEAD~3..HEAD
20ed8d0 Raise the sourdough order
e9573d0 Merge the weekend specials
ce66982 Note the delivery time
23dcfa6 Price the weekend specials
b2f57b0 Add the weekend specials

$ git log --oneline --no-merges evening..main
20ed8d0 Raise the sourdough order
ce66982 Note the delivery time
23dcfa6 Price the weekend specials
b2f57b0 Add the weekend specials
```

The first two listings are the baseline: a single revision means everything reachable from it, so `main` lists eight commits and `evening` lists five, and three of those five are shared.

`main..evening` means reachable from `evening`, not reachable from `main`. Two commits: the ones `evening` has and `main` does not. Reverse the ends and you get the opposite question — `evening..main` is five commits, the ones `main` has that `evening` lacks, merge commit included. The two-dot form is subtraction, and subtraction is not symmetric. If you ever write a range and get nothing back, try it the other way round before concluding the history is wrong.

`^main evening` is the same request spelled out: include `evening`, exclude everything reachable from `main`. The count is the same 2, because `A..B` is defined as `^A B`. Knowing the long form matters because it generalizes — you can exclude two refs, or three, which the two-dot shorthand cannot express.

`main...evening` with three dots is the symmetric difference: everything reachable from one end or the other but not from both. Seven commits — the five only on `main` plus the two only on `evening` — and the three shared ones are gone. On its own that listing is hard to use, because nothing says which side a commit came from. `--left-right` fixes it: `<` marks commits reachable from the left revision, `>` from the right. That is the reviewer's view of a divergence, and it is exactly what a forge shows as *this branch is 5 ahead, 2 behind*.

Ranges take any revision on either end, which is where the earlier selectors pay off: `HEAD~3..HEAD` is the last three steps of the first-parent line, and it lists five commits, because the merge at `HEAD~1` drags in the two `weekend` commits that are reachable from it. A range is a set defined by reachability, not a slice of a list — `~3` bounds where the traversal *starts*, not how many commits come back.

Finally, traversal options compose with ranges. `--no-merges` drops the merge commit from `evening..main`, leaving the four commits that each contain a change of their own. The listing options in the next lesson all combine with ranges the same way.

## Pathspecs, and the double dash that protects them

A pathspec limits a command to paths. For `git log` it means show only commits that touched these paths, and it goes after the revisions.

```console runnable
$ git log --oneline -- recipes.txt
20ed8d0 Raise the sourdough order
05bfd1c Add the olive loaf
67326c8 Record the first order sheet

$ git log --oneline -- '*.csv'
e9573d0 Merge the weekend specials
23dcfa6 Price the weekend specials
95ae4ad Publish the first price list

$ git log --oneline -- ':(exclude)recipes.txt'
e9573d0 Merge the weekend specials
ce66982 Note the delivery time
23dcfa6 Price the weekend specials
95ae4ad Publish the first price list
b2f57b0 Add the weekend specials

$ git log --oneline weekend
23dcfa6 Price the weekend specials
b2f57b0 Add the weekend specials
05bfd1c Add the olive loaf
67326c8 Record the first order sheet

$ printf 'the weekend plan\n' > weekend

$ git add weekend

$ git commit -q -m "Add the weekend plan file"

$ git log --oneline -1 weekend
fatal: ambiguous argument 'weekend': both revision and filename
Use '--' to separate paths from revisions, like this:
'git <command> [<revision>...] -- [<file>...]'

$ git log --oneline -1 -- weekend
195b2ac Add the weekend plan file

$ git log --oneline -1 weekend --
23dcfa6 Price the weekend specials
```

Three commits touched `recipes.txt`, out of the nine in the repository. That is the everyday use: a file's history rather than the project's.

Quote the pattern. `'*.csv'` is matched by Git against full paths, not by the shell against the current directory — leave it unquoted and zsh expands it to whatever `.csv` files happen to be beside you, which is a different question and usually a failure. The match is on the whole path, so `*.csv` also covers `reports/old.csv`.

`:(exclude)recipes.txt` is the first of the magic pathspecs: everything *but* that path. It is how you ask what else changed, and it has a short spelling, `:!recipes.txt`, which is awkward in an interactive shell because `!` is history expansion — single quotes protect it, but `:(exclude)` is safer to type.

Then the ambiguity. `weekend` was a branch; now it is also a tracked file, and `git log weekend` cannot be answered: `fatal: ambiguous argument 'weekend': both revision and filename`. Git refuses rather than guessing, and the message tells you the fix. A `--` with the name after it means *path* — the one commit that touched the file. A `--` with the name before it means *revision* — the branch's four commits, newest first, here cut to one by `-1`. The separator is not decoration; it is how you say which kind of thing you meant, and it is worth writing even when nothing is ambiguous today, because a file added next year can make it ambiguous without warning.

Pathspecs are also relative to where you stand, with one exception.

```console runnable
$ mkdir -p docs

$ printf 'notes\n' > docs/notes.md

$ git add docs/notes.md

$ git commit -q -m "Add the notes"

$ cd docs

$ git log --oneline -- .
4031361 Add the notes

$ git log --oneline -- ':/recipes.txt'
20ed8d0 Raise the sourdough order
05bfd1c Add the olive loaf
67326c8 Record the first order sheet

$ git log --oneline -2 --name-only
4031361 Add the notes
docs/notes.md
195b2ac Add the weekend plan file
weekend
```

From inside `docs`, the pathspec `.` means this directory, so the log shows the one commit that touched it. A bare `recipes.txt` from here would match nothing, because the file is a directory up. The `:/` prefix anchors a pathspec to the repository root regardless of where you are, which is why `':/recipes.txt'` works from the subdirectory — the same three commits as before.

The last command shows the opposite default: `git log` itself is *not* limited to the current directory. Without a pathspec it traverses the whole repository, and `--name-only` lists each commit's changed paths — `docs/notes.md` and `weekend`, written from the root, not from `docs`. Paths in Git's output are always root-relative; only the pathspecs you type are read relative to you.

```quiz
id: revs-empty-range
question: After the merge, why does git log --oneline main..weekend print nothing?
options:
  - weekend was deleted by the merge, so the name no longer resolves
  - text: every commit on weekend is reachable from main, so subtracting main leaves the empty set
    correct: true
  - a two-dot range cannot be used with a branch that has already been merged
  - weekend is both a branch and a file, so the range is ambiguous
explain: "A..B means ^A B, so take everything reachable from B and then remove everything reachable from A. The git log --oneline main listing above contains both weekend commits, so nothing is left over. Reversed, weekend..main still lists the commits main has gained since."
```

```quiz
id: revs-short-implies-verify
question: git rev-parse --short HEAD~1 HEAD~2 fails with "Needed a single revision". What is wrong?
options:
  - HEAD~2 does not exist in a history that contains a merge
  - text: --short implies --verify, and --verify accepts exactly one revision
    correct: true
  - tilde selectors have to be quoted or the shell eats them
  - git rev-parse resolves only one revision per run
explain: "git rev-parse resolves as many revisions as you give it, which the full-hash run above shows. --short is documented as the same as --verify but shortened, and --verify refuses a second argument. Ask once per revision, or drop --short and accept full hashes."
```

```quiz
id: revs-reflog-reaches-further
question: Which selector can name a commit that is not an ancestor of the current HEAD?
options:
  - HEAD~4
  - HEAD^^^^
  - text: HEAD@{4}
    correct: true
  - HEAD^{commit}
explain: "The first two walk ancestry and the third peels HEAD to itself, so all three stay on the current line. HEAD@{4} reads the reflog, which records where HEAD pointed four moves ago. In this repository that is a commit on evening, reachable from no ancestor of main."
```

```mistakes
- mistake: "Pasting a hash copied from an earlier command into every subsequent command."
  fix: "Name it: `HEAD~2`, `main@{1}`, `HEAD~1^2`, `main^{/sourdough}`. Selectors survive a rebuilt history and a different machine; a hash copied by hand does not, and a mistyped one resolves to nothing or, worse, to something else."
- mistake: "Reading `A..B` as everything between A and B, then being surprised that `HEAD~3..HEAD` returned five commits."
  fix: "Read it as `^A B`: the commits reachable from B minus those reachable from A. A merge inside the range brings in its whole side branch, because those commits are reachable from B and not from A."
- mistake: "Writing a range the wrong way round, getting an empty listing, and concluding the branch has no commits."
  fix: "Try the other order before anything else. `main..evening` and `evening..main` answer different questions, and an empty result usually means the side you asked about is fully contained in the side you excluded."
- mistake: "Leaving a pathspec pattern unquoted, so the shell expands it first."
  fix: "Quote it: `git log -- '*.csv'`. Git matches the pattern against full repository paths; the shell matches it against the current directory, and when nothing matches, zsh aborts the command before Git ever runs."
- mistake: "Using `git rev-parse` in a script without `--verify`, so a typo is echoed back as if it were an answer."
  fix: "Use `git rev-parse --verify --quiet <rev>` and check the exit status. Without `--verify` an unresolvable argument is printed back verbatim, and the script then passes a nonsense string to the next command."
- mistake: "Treating `HEAD@{1}` as a shareable name for a commit, in a commit message or a message to a colleague."
  fix: "Resolve it first: `git rev-parse HEAD@{1}`. The reflog is per-clone and expires, so the same selector means a different commit on another machine, or nothing at all a few months later."
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own copy of a branched history with one merge in it.

```task
id: revs-name-the-parents
title: Name two commits without typing a hash
goal: |
  The button below creates `~/lab/inspecting-history/naming`, a repository with the same shape as the lesson's: `main` ends with a merge of `weekend` and one commit after it, and `evening` has two commits of its own that were never merged.

  Create two branches, both from selectors — no hashes anywhere in the commands you type:

  - `mainline-two-back`, at the second commit back along the first-parent line from `main`
  - `specials-tip`, at the merge commit's **second** parent

  Leave `main` checked out and leave the history alone.
setup: |
  REVS_DIR=/home/learner/lab/inspecting-history/naming
  REVS_SHAPE=merged
  @include shared/revs-start.sh
hints:
  - 'A tilde counts back along the first parent; a caret with a number picks a parent of a merge.'
  - 'The merge commit itself is one step back from the tip, so its second parent is two selectors away.'
  - '`git branch <name> <revision>` creates a branch without switching to it.'
checks:
  - name: mainline-two-back sits on the right commit
    run: cd /home/learner/lab/inspecting-history/naming && git show --no-patch --format=%s mainline-two-back
    expect: |
      Note the delivery time
  - name: specials-tip sits on the merge's second parent
    run: cd /home/learner/lab/inspecting-history/naming && git show --no-patch --format=%s specials-tip
    expect: |
      Price the weekend specials
  - name: Both branches exist and the history is untouched
    run: cd /home/learner/lab/inspecting-history/naming && git branch --list mainline-two-back specials-tip --format='%(refname:short)' && git rev-parse --abbrev-ref HEAD && git rev-list --count HEAD
    expect: |
      mainline-two-back
      specials-tip
      main
      8
solution: |
  cd /home/learner/lab/inspecting-history/naming
  git log --oneline --first-parent
  git show --no-patch --format='%h %p %s' main~1
  git branch mainline-two-back main~2
  git branch specials-tip 'main~1^2'
  git show --no-patch --format=%s mainline-two-back
  git show --no-patch --format=%s specials-tip
```

```task
id: revs-two-sides
title: Report what each side has that the other does not
goal: |
  The repository at `~/lab/inspecting-history/sides` has a diverged pair: `main` with a merge in it, and `evening` two commits ahead of where it left.

  Write two files in the repository's working tree, using ranges rather than reading the graph by eye:

  - `only-evening.txt` — the subjects of the commits `evening` has and `main` does not, **oldest first**, one per line and nothing else
  - `only-main.txt` — a single line holding the **number** of commits `main` has and `evening` does not

  Do not commit the files.
setup: |
  REVS_DIR=/home/learner/lab/inspecting-history/sides
  REVS_SHAPE=merged
  @include shared/revs-start.sh
hints:
  - '`--format=%s` prints a commit subject and nothing else; `--reverse` turns the listing round.'
  - 'One range answers both questions, with the ends swapped.'
  - '`git rev-list --count` prints the size of a set instead of listing it.'
checks:
  - name: only-evening.txt holds the two unmerged subjects, oldest first
    run: cd /home/learner/lab/inspecting-history/sides && cat only-evening.txt
    expect: |
      Draft the evening menu
      Add the late pastries
  - name: only-main.txt holds the count the other way round
    run: cd /home/learner/lab/inspecting-history/sides && cat only-main.txt
    expect: |
      5
  - name: Both files are untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/sides && git status --short && git rev-list --count HEAD
    expect: |
      ?? only-evening.txt
      ?? only-main.txt
      8
solution: |
  cd /home/learner/lab/inspecting-history/sides
  git log --oneline --left-right main...evening
  git log --reverse --format=%s main..evening > only-evening.txt
  git rev-list --count evening..main > only-main.txt
  cat only-evening.txt
  cat only-main.txt
```

```task
id: revs-pathspec-and-separator
title: Separate a branch from a file of the same name
goal: |
  The repository at `~/lab/inspecting-history/paths` has a trap in it: `weekend` is both a branch and a tracked file. Running `git log weekend` there fails, and the fix is the separator.

  Write three files in the working tree:

  - `file-history.txt` — the subjects of the commits that touched the **file** `weekend`
  - `branch-history.txt` — the subjects of the commits reachable from the **branch** `weekend`, newest first
  - `no-recipes.txt` — the subjects of the commits that touched anything **except** `recipes.txt`, newest first

  Do not commit the files.
setup: |
  REVS_DIR=/home/learner/lab/inspecting-history/paths
  REVS_SHAPE=ambiguous
  @include shared/revs-start.sh
hints:
  - 'A name after `--` is a path; a name before `--` is a revision.'
  - 'The magic pathspec that drops a path is `:(exclude)<path>`, and it needs quoting in zsh.'
  - 'Every file here is one `git log --format=%s` away; the only question is what goes on each side of the separator.'
checks:
  - name: file-history.txt is the file's history
    run: cd /home/learner/lab/inspecting-history/paths && cat file-history.txt
    expect: |
      Add the weekend plan file
  - name: branch-history.txt is the branch's history
    run: cd /home/learner/lab/inspecting-history/paths && cat branch-history.txt
    expect: |
      Price the weekend specials
      Add the weekend specials
      Add the olive loaf
      Record the first order sheet
  - name: no-recipes.txt excludes the one path
    run: cd /home/learner/lab/inspecting-history/paths && cat no-recipes.txt
    expect: |
      Add the weekend plan file
      Merge the weekend specials
      Note the delivery time
      Price the weekend specials
      Publish the first price list
      Add the weekend specials
  - name: The three files are untracked and the history is untouched
    run: cd /home/learner/lab/inspecting-history/paths && git status --short && git rev-list --count HEAD
    expect: |
      ?? branch-history.txt
      ?? file-history.txt
      ?? no-recipes.txt
      9
solution: |
  cd /home/learner/lab/inspecting-history/paths
  git log --format=%s -- weekend > file-history.txt
  git log --format=%s weekend -- > branch-history.txt
  git log --format=%s -- ':(exclude)recipes.txt' > no-recipes.txt
  cat file-history.txt
  cat branch-history.txt
  cat no-recipes.txt
```

```task
id: revs-reflog-selectors
title: Name a commit by where a ref used to point
goal: |
  The repository at `~/lab/inspecting-history/reflog` was built by the same sequence of commits, switches and one merge, so its reflogs carry that history.

  Using reflog selectors only — no branch names on the right-hand side, no hashes — produce:

  - a branch `back-to-evening` at the tip of the branch that was checked out before `main`
  - a file `main-two-updates-ago.txt` holding the subject of the commit `main` pointed at two updates of `main` ago

  Stay on `main` and do not switch branches while you work: every `git switch` writes a reflog entry and moves the selectors.
setup: |
  REVS_DIR=/home/learner/lab/inspecting-history/reflog
  REVS_SHAPE=merged
  @include shared/revs-start.sh
hints:
  - 'The previously checked-out branch has a selector of its own, written with a negative number.'
  - '`git reflog main` lists what main itself held; the selector for its entries is `main@{n}`.'
  - '`git show --no-patch --format=%s <rev>` prints one subject and nothing else.'
checks:
  - name: back-to-evening sits on the evening tip
    run: cd /home/learner/lab/inspecting-history/reflog && git show --no-patch --format=%s back-to-evening
    expect: |
      Add the late pastries
  - name: The branch really is the evening tip, not a copy of main
    run: cd /home/learner/lab/inspecting-history/reflog && git rev-list --count back-to-evening && git merge-base --is-ancestor back-to-evening main || echo not-an-ancestor-of-main
    expect: |
      5
      not-an-ancestor-of-main
  - name: main-two-updates-ago.txt holds the right subject
    run: cd /home/learner/lab/inspecting-history/reflog && cat main-two-updates-ago.txt
    expect: |
      Note the delivery time
  - name: The branch exists, you are still on main, and the history is untouched
    run: cd /home/learner/lab/inspecting-history/reflog && git branch --list back-to-evening --format='%(refname:short)' && git rev-parse --abbrev-ref HEAD && git rev-list --count HEAD
    expect: |
      back-to-evening
      main
      8
solution: |
  cd /home/learner/lab/inspecting-history/reflog
  git reflog -6
  git rev-parse --symbolic-full-name '@{-1}'
  git branch back-to-evening '@{-1}'
  git reflog main -3
  git show --no-patch --format=%s 'main@{2}' > main-two-updates-ago.txt
  cat main-two-updates-ago.txt
```
