---
id: listing-validating-and-naming-refs
title: "Listing, validating and naming refs"
summary: "Four commands answer every question a script asks about refs: `git for-each-ref` lists and formats them, `git show-ref` says whether one exists, `git check-ref-format` says whether a name would be legal, and `git name-rev` works backwards from an object name to something a person can read. This lesson builds a report with each of them and reads the exit statuses they answer with."
minutes: 90
objectives:
  - "Read the three columns `git for-each-ref` prints by default, and know which refs it covers"
  - "Build a report with `--format`, and shorten fields with `:short` and `:lstrip`"
  - "Peel an annotated tag from inside a format with the `*` prefix"
  - "Report what a branch tracks with `%(upstream)` and `%(upstream:track)`"
  - "Order and truncate a listing with `--sort` and `--count`"
  - "Select refs with `--points-at`, `--merged`, `--no-merged` and `--contains`"
  - "Pad a column with `%(align:)` and mark the current branch with `%(if)`"
  - "Distinguish the three exit statuses `git show-ref` answers with, and when `--exists` is the right question"
  - "Validate a proposed name with `git check-ref-format`, `--allow-onelevel`, `--branch` and `--normalize`"
  - "Name a commit after the fact with `git name-rev`, and turn a name back into a full ref with `git rev-parse --symbolic-full-name`"
sources:
  - title: "git-for-each-ref(1)"
    url: https://git-scm.com/docs/git-for-each-ref
  - title: "git-show-ref(1)"
    url: https://git-scm.com/docs/git-show-ref
  - title: "git-check-ref-format(1)"
    url: https://git-scm.com/docs/git-check-ref-format
  - title: "git-name-rev(1)"
    url: https://git-scm.com/docs/git-name-rev
resources:
  - title: "git-rev-parse(1)"
    url: https://git-scm.com/docs/git-rev-parse
    kind: reference
    note: "The other direction: a name in, a full ref or an object name out."
  - title: "Git Internals — Git References"
    url: https://git-scm.com/book/en/v2/Git-Internals-Git-References
    kind: article
    note: "What the files under `refs/` hold, before any of these commands read them."
---

## Everything that has a name

A ref is a name for an object. Almost always that object is a commit, the name lives in a file under `.git/refs`, and the file holds forty hex characters and a newline. The repository below has seven of them, spread across the three namespaces you meet every day.

```console runnable
$ git log --oneline --all
fc42cf8 bakery: cakes on friday
d382c36 book: the mill
29a9f8d book: an earlier opening
56494d8 book: the opening page

$ find .git/refs -type f | sort
.git/refs/heads/feature/bakery
.git/refs/heads/main
.git/refs/heads/release/1.0
.git/refs/remotes/origin/main
.git/refs/tags/v1
.git/refs/tags/v2
.git/refs/tags/v2.1

$ cat .git/HEAD
ref: refs/heads/main
```

Three branches under `refs/heads`, one remote-tracking ref under `refs/remotes`, three tags under `refs/tags`. `HEAD` is not in that list: it sits at the top of `.git`, and it holds a name rather than an object name — `ref: refs/heads/main`. That is a symbolic ref, and the next lesson is about those.

Reading the files is not how you list refs, though. A ref can also live in `packed-refs`, or in a reftable, and in both cases `find` would come back short. The command that always sees all of them is `git for-each-ref`.

```console runnable
$ git for-each-ref
fc42cf8e892751440226a0ed2a1a31d465135413 commit	refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 commit	refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 commit	refs/heads/release/1.0
29a9f8dab29878728dcc96dd9466e1a91d778f84 commit	refs/remotes/origin/main
56494d86e21d9cbc61c1971192bfd813d732ea61 commit	refs/tags/v1
dc67111c991eaaea3fa7e625ec508e54795eeb43 tag	refs/tags/v2
88728855a76e62849d106f88b5de087758e23f15 tag	refs/tags/v2.1
```

Three columns: the object name, the type of object, then a tab and the full ref name. The listing is sorted by ref name, and sorting by ref name is why `refs/heads` comes before `refs/remotes` comes before `refs/tags`. Everything under `refs/` is here, `HEAD` is not, and nothing has been abbreviated or interpreted.

Look at the second column. Five refs point at a `commit`; `refs/tags/v2` and `refs/tags/v2.1` point at a `tag`. Those two are annotated tags — objects in their own right, with a tagger, a date and a message, pointing in turn at a commit. `refs/tags/v1` is a lightweight tag, which is nothing but a file with a commit's object name in it, indistinguishable here from a branch.

## The format language

`--format` replaces those three columns with a template. Anything outside `%(...)` is printed literally; anything inside is a field.

```console runnable
$ git for-each-ref --format='%(refname:short) %(objecttype) %(objectname:short)'
feature/bakery commit fc42cf8
main commit d382c36
release/1.0 commit 29a9f8d
origin/main commit 29a9f8d
v1 commit 56494d8
v2 tag dc67111
v2.1 tag 8872885

$ git for-each-ref --format='%(refname) %(objecttype) %(*objecttype) %(*objectname)' refs/tags
refs/tags/v1 commit  
refs/tags/v2 tag commit 29a9f8dab29878728dcc96dd9466e1a91d778f84
refs/tags/v2.1 tag commit d382c36e2247d971aa504b7b5f0682a4f3c95608
```

`%(refname:short)` is the full ref name with the shortest unambiguous prefix removed: `refs/heads/main` becomes `main`, `refs/remotes/origin/main` becomes `origin/main`, `refs/tags/v2` becomes `v2`. `%(objectname:short)` is the abbreviated object name, the same seven characters `git log --oneline` would print.

The second command is the interesting one. A field name with a `*` in front of it means *peel the object first*: follow the tag object to whatever it finally points at, and report the field from there. For `refs/tags/v1`, which is not a tag object at all, there is nothing to peel, so `%(*objecttype)` and `%(*objectname)` come out empty and the line ends in two spaces. For `v2` and `v2.1`, `%(objecttype)` is `tag` and `%(*objecttype)` is `commit`, with the commit's full object name beside it. One format, both kinds of tag, no branching.

Some fields work on either kind without the star, because `for-each-ref` falls back to the pointed-at object when the ref is not a tag object.

```console runnable
$ git for-each-ref --format='%(refname:short)|%(creatordate:short)|%(contents:subject)' refs/tags
v1|2026-09-01|book: the opening page
v2|2026-09-05|the second season
v2.1|2026-09-06|the mill arrives

$ git for-each-ref --format='%(refname:short) %(taggername) %(taggerdate:short)' refs/tags
v1  
v2 Day Baker 2026-09-05
v2.1 Day Baker 2026-09-06
```

`%(creatordate)` is the tagger date for an annotated tag and the committer date for anything else, which is exactly what you want in a release listing: `v1` reports 2026-09-01, the date of the commit it names, while `v2` and `v2.1` report the dates their tag objects were written. `%(contents:subject)` is the first line of the message — the tag message for `v2` and `v2.1`, and the commit's subject for `v1`.

`%(taggername)` and `%(taggerdate)` have no such fallback, because a lightweight tag genuinely has no tagger. The `v1` line is the ref name followed by two empty fields. That difference is the cheapest test there is for "is this tag annotated": ask for a tagger field and see whether anything comes back.

The `:short` suffix is one of a family. `%(refname:lstrip=2)` drops the first two components of the ref name instead of guessing how many to drop, and `%(refname:rstrip=1)` drops the last one. For dates, `:short` gives `2026-09-05`, `:iso8601` gives a full timestamp, and `:relative` gives the "three weeks ago" form.

## What a branch is tracking

Three fields report the relationship between a local branch and the remote-tracking ref configured for it.

```console runnable
$ git for-each-ref --format='%(refname:short) -> %(upstream:short) [%(upstream:track)]' refs/heads
feature/bakery ->  []
main -> origin/main [[ahead 1]]
release/1.0 ->  []

$ git for-each-ref --format='%(refname:short) %(upstream) %(upstream:remotename) %(upstream:track,nobracket)' refs/heads/main
main refs/remotes/origin/main origin ahead 1

$ git branch -vv
  feature/bakery fc42cf8 bakery: cakes on friday
* main           d382c36 [origin/main: ahead 1] book: the mill
  release/1.0    29a9f8d book: an earlier opening
```

`%(upstream)` is the full name of the ref this branch tracks, `%(upstream:short)` is the readable form, and `%(upstream:remotename)` is just the remote. `%(upstream:track)` is the ahead/behind summary, and it arrives already wrapped in square brackets — which is why the first command, whose template adds brackets of its own, prints `[[ahead 1]]`. Adding `,nobracket` to the field strips them, as the second command shows: `ahead 1`.

Only `main` has an upstream here. `feature/bakery` and `release/1.0` were never configured with one, so all three fields come back empty and their lines are mostly arrows and brackets. A report that cares about this is usually built with `%(if)`, further down.

`git branch -vv` prints very nearly the same information, and it is worth lining the two up once: the marker for the current branch, the short object name, the bracketed tracking summary and the subject. `git branch` is `for-each-ref` with a fixed format and some colour; when the fixed format is not the one you want, you go back to the underlying command. The tracking information itself comes from configuration — `branch.main.remote`, `branch.main.merge`, and the remote's fetch refspec — not from the ref file, which is why a branch can track a ref that has not been fetched in months.

## Order and how many

The default order is by ref name. `--sort` takes any field, and a leading `-` reverses it.

```console runnable
$ git for-each-ref --sort=-committerdate --format='%(committerdate:short) %(refname:short)' refs/heads
2026-09-04 feature/bakery
2026-09-03 main
2026-09-02 release/1.0

$ git for-each-ref --sort=refname --format='%(refname)' refs/heads
refs/heads/feature/bakery
refs/heads/main
refs/heads/release/1.0

$ git for-each-ref --count=2 --sort=refname --format='%(refname)' refs/heads
refs/heads/feature/bakery
refs/heads/main

$ git for-each-ref --sort=-creatordate --format='%(creatordate:iso8601) %(refname:short)' refs/tags
2026-09-06 07:00:00 +0000 v2.1
2026-09-05 07:00:00 +0000 v2
2026-09-01 07:00:00 +0000 v1
```

`--sort=-committerdate` puts the most recently committed branch first, which is the listing most people actually want from `git branch`. `--sort=refname` restates the default. `--count=2` stops after the first two rows *after* sorting, so it is a top-N and not a head of the unsorted list. And `--sort=-creatordate` over the tags is a newest-release-first listing that works whether the tags are annotated or not, for the same reason `%(creatordate)` did above.

`--sort` can be given more than once; the last one named is the primary key, and earlier ones break ties. Sorting is done on the field's value, so `%(committerdate)` sorts chronologically rather than as text, while `refname` sorts as bytes — which is why `v2.1` would come before `v2` under a plain `refname` sort if both were present as `v2` and `v2.1`, and why version-aware sorting has its own key, `version:refname`.

## Which refs to list at all

A pattern limits the listing to a subtree, as `refs/heads` and `refs/tags` have been doing. Four other options filter by what the refs point at.

```console runnable
$ git for-each-ref --points-at HEAD --format='%(refname)'
refs/heads/main
refs/tags/v2.1

$ git for-each-ref --merged main --format='%(refname)' refs/heads
refs/heads/main
refs/heads/release/1.0

$ git for-each-ref --no-merged main --format='%(refname)' refs/heads
refs/heads/feature/bakery

$ git for-each-ref --contains HEAD~2 --format='%(refname)' refs/heads
refs/heads/feature/bakery
refs/heads/main
refs/heads/release/1.0
```

`--points-at HEAD` lists every ref whose object is exactly this commit: `main`, and `v2.1`, which was the annotated tag made on it. Note that the tag is included even though the ref points at a tag object rather than at the commit — `--points-at` peels before comparing.

`--merged main` lists the refs whose commit is an ancestor of `main`, or is `main` itself: `main` and `release/1.0`, which is two commits back on the same line. `--no-merged main` is its complement over the same pattern, and finds `feature/bakery`, which branched off and committed on its own. Together they are the question "what is left to merge", answered without a loop.

`--contains HEAD~2` is the other direction: which refs have that commit in their history. All three branches do, because `HEAD~2` is the very first commit in the repository. `--no-contains` exists as well, and both can be combined with `--merged`.

## Shaping the output

Two constructs make `for-each-ref` enough of a language that a shell loop is rarely needed.

```console runnable
$ git for-each-ref --format='%(if)%(HEAD)%(then)* %(else)  %(end)%(refname:short)' refs/heads
  feature/bakery
* main
  release/1.0

$ git for-each-ref --format='%(align:20,left)%(refname:short)%(end)%(objecttype)' refs/heads
feature/bakery      commit
main                commit
release/1.0         commit

$ git for-each-ref --format='%(refname:lstrip=2)' refs/tags
v1
v2
v2.1
```

`%(if)...%(then)...%(else)...%(end)` tests whether what comes between `%(if)` and `%(then)` is a non-empty string. `%(HEAD)` is a field that expands to `*` for the checked-out branch and to the empty string for every other ref, so the first command reproduces the marker column of `git branch` exactly. `%(if)%(upstream)%(then)` would do the same for the tracking question raised earlier.

`%(align:20,left)...%(end)` pads everything inside it to twenty columns, left-justified; `right` and `middle` are the other two positions, and the width may itself come from a field. Padding inside the format rather than piping through `column` matters because the padding is computed from the text, not from the bytes, and so stays correct when a ref name contains something wider than one column.

`%(refname:lstrip=2)` is the explicit alternative to `:short`. `:short` asks the ref store what the shortest unambiguous name would be, which is usually what a person wants; `lstrip=2` says "remove `refs/` and `tags/`", which is what a script wants when it must get the same answer every time regardless of what else exists.

## The narrow command

`git show-ref` predates `for-each-ref` and does much less. What it does is cheap and scriptable.

```console runnable
$ git show-ref
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/remotes/origin/main
56494d86e21d9cbc61c1971192bfd813d732ea61 refs/tags/v1
dc67111c991eaaea3fa7e625ec508e54795eeb43 refs/tags/v2
88728855a76e62849d106f88b5de087758e23f15 refs/tags/v2.1

$ git show-ref --heads
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0

$ git show-ref --tags
56494d86e21d9cbc61c1971192bfd813d732ea61 refs/tags/v1
dc67111c991eaaea3fa7e625ec508e54795eeb43 refs/tags/v2
88728855a76e62849d106f88b5de087758e23f15 refs/tags/v2.1

$ git show-ref --dereference
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/remotes/origin/main
56494d86e21d9cbc61c1971192bfd813d732ea61 refs/tags/v1
dc67111c991eaaea3fa7e625ec508e54795eeb43 refs/tags/v2
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/tags/v2^{}
88728855a76e62849d106f88b5de087758e23f15 refs/tags/v2.1
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/tags/v2.1^{}
```

Two columns, no tab, no type, no formatting: the object name and the full ref name, in ref-name order. `--heads` and `--tags` restrict it to those namespaces, and remote-tracking refs are reachable only by listing everything or by naming a pattern.

`--dereference` adds a second line for every annotated tag, with the suffix `^{}` on the ref name and the peeled commit as the object name. `refs/tags/v2` and `refs/tags/v2^{}` both appear, one with the tag object and one with the commit it points at. That is the same peeling `%(*objectname)` did, in the form a shell script can `grep` for.

## Does this ref exist?

The question has three different answers and `show-ref` can give all three.

```console runnable
$ git show-ref --verify refs/heads/main
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main

$ git show-ref --verify main; print "status $?"
fatal: 'main' - not a valid ref
status 128

$ git show-ref --verify refs/heads/nope; print "status $?"
fatal: 'refs/heads/nope' - not a valid ref
status 128

$ git show-ref --verify --quiet refs/heads/nope; print "status $?"
status 1

$ git show-ref --exists refs/heads/main; print "status $?"
status 0

$ git show-ref --exists refs/heads/nope; print "status $?"
error: reference does not exist
status 2
```

`--verify` takes a full ref name and nothing else. `refs/heads/main` exists, so the ref is printed and the command succeeds with status 0. `main` on its own is refused: `--verify` does no searching, so the message is `fatal:` followed by the name and `- not a valid ref`, with status 128. A ref name that is well formed but absent, `refs/heads/nope`, gets exactly the same message and the same status 128 — from the exit status alone you cannot tell a typo from a missing branch.

`--quiet` removes the message and changes the status: 1 instead of 128, with nothing printed. That is the usual form inside a script, `if git show-ref --verify --quiet refs/heads/x`, and the reason the status changes is that `--quiet` turns the fatal error into an ordinary negative answer.

`--exists` is the modern spelling of the same question and is more precise about it. For a ref that exists it prints nothing and exits 0. For one that does not, it prints `error: reference does not exist` and exits **2**, and it reserves 1 and the other statuses for genuine failures such as an unreadable ref store. A script that must distinguish "no such ref" from "the ref store is broken" wants `--exists` and its status 2; a script that only wants a yes or no is fine with `--verify --quiet`.

## Would this name be legal?

Ref names have rules, and `git check-ref-format` is the rules. It prints nothing on success and answers with its exit status.

```console runnable
$ git check-ref-format refs/heads/good-name; print "status $?"
status 0

$ git check-ref-format refs/heads/bad..name; print "status $?"
status 1

$ git check-ref-format "refs/heads/bad~name"; print "status $?"
status 1

$ git check-ref-format "refs/heads/bad name"; print "status $?"
status 1

$ git check-ref-format justone; print "status $?"
status 1

$ git check-ref-format --allow-onelevel justone; print "status $?"
status 0
```

`refs/heads/good-name` is accepted, status 0. The next four are all rejected with status 1: `bad..name` contains two consecutive dots, which the revision syntax uses for ranges; `bad~name` contains a tilde, which means "ancestor of"; `bad name` contains a space; and `justone` is a single-level name, which is only allowed for the handful of all-capitals refs like `HEAD` at the top of the repository.

That last rule is softened by `--allow-onelevel`, which accepts `justone` with status 0. Use it when you are validating something that will become a one-level name on purpose.

The full list of refusals is longer than any of these examples: no component may start with a dot or end in `.lock`, the name may not contain `^`, `:`, `?`, `[`, `\`, an ASCII control character, or the sequence `@{`, and it may not be exactly `@`. The command knows all of them, which is the point — a hand-written regular expression for ref names is always subtly wrong.

Two options change what the command does rather than what it accepts.

```console runnable
$ git check-ref-format --branch main
main

$ git check-ref-format --branch '@{-1}'
feature/bakery

$ git check-ref-format --normalize refs/heads//double//slash
refs/heads/double/slash

$ git check-ref-format --branch bad..name; print "status $?"
fatal: 'bad..name' is not a valid branch name
status 128
```

`--branch` validates a *branch* name — the part after `refs/heads/` — and prints it back. For a plain name like `main` that is simply an echo with a check attached. For something the shell cannot resolve but Git can, it is a resolver: `@{-1}` means "the branch I was on before this one", and the command prints `feature/bakery`, the branch that was checked out before the fixture switched back to `main`. A script that accepts a branch argument from a person can run it through `--branch` and get a real name out.

`--normalize` prints a cleaned-up version of a full ref name: `refs/heads//double//slash` comes back as `refs/heads/double/slash`, with the repeated slashes collapsed and any leading slash removed. It still refuses names that cannot be fixed by cleaning.

An invalid branch name is a different kind of failure from an invalid ref name: `--branch bad..name` prints `fatal: 'bad..name' is not a valid branch name` and exits 128, rather than failing quietly with status 1. The difference is that `--branch` was asked to produce a value, and it has none to give.

## A name for a commit you only have the hash of

`git name-rev` runs the lookup backwards. Given an object name, it walks the graph outwards from every ref until it finds one that reaches the commit, and describes the commit in terms of that ref.

```console runnable
$ git rev-parse HEAD
d382c36e2247d971aa504b7b5f0682a4f3c95608

$ git name-rev $(git rev-parse HEAD)
d382c36e2247d971aa504b7b5f0682a4f3c95608 tags/v2.1^0

$ git name-rev --name-only $(git rev-parse HEAD)
tags/v2.1^0

$ git name-rev $(git rev-parse HEAD~2)
56494d86e21d9cbc61c1971192bfd813d732ea61 tags/v1

$ git name-rev --refs='refs/heads/*' $(git rev-parse HEAD~1)
29a9f8dab29878728dcc96dd9466e1a91d778f84 release/1.0
```

`git name-rev <object>` echoes the object name and appends the name it found. `HEAD` here is `tags/v2.1^0` — the commit that `v2.1` points at, with `^0` meaning "the commit, not the tag object". `--name-only` drops the echoed object name and prints just the name, which is what a script wants.

Two commits back, the answer is `tags/v1`, with no `^0`: `v1` is a lightweight tag that names that commit directly, so no peeling is implied. One commit back has no tag of its own, and the untouched command would describe it through a tag as well; `--refs='refs/heads/*'` restricts the search to branches and the answer becomes `release/1.0`, the branch that happens to sit there.

That restriction is the option you reach for most. By default `name-rev` considers every ref, and tags usually win, which is right for release notes and wrong for "which branch is this commit on".

```console runnable
$ git name-rev --all
29a9f8dab29878728dcc96dd9466e1a91d778f84 tags/v2^0
d382c36e2247d971aa504b7b5f0682a4f3c95608 tags/v2.1^0
56494d86e21d9cbc61c1971192bfd813d732ea61 tags/v1
fc42cf8e892751440226a0ed2a1a31d465135413 feature/bakery

$ git rev-parse HEAD HEAD~1 | git name-rev --annotate-stdin
d382c36e2247d971aa504b7b5f0682a4f3c95608 (tags/v2.1^0)
29a9f8dab29878728dcc96dd9466e1a91d778f84 (tags/v2^0)

$ git name-rev --name-only $(git rev-parse feature/bakery)
feature/bakery
```

`--all` names every ref in the repository through the same machinery, which makes visible what it has to choose between: `v2` and `v2.1` describe themselves as `tags/v2^0` and `tags/v2.1^0`, `v1` as itself, and `feature/bakery` as itself. `main` and `release/1.0` are missing from the output because the tags on those commits were better answers.

`--annotate-stdin` reads text on standard input and rewrites any object name it recognises, appending the name in parentheses. Here the input is two object names from `git rev-parse` and each comes back annotated. The real use is piping output that is full of raw hashes through it — the output of `git log --format=%H`, a build log, a bisect transcript — and getting something readable without changing the tool that produced it.

Where a commit is far from any ref, the name grows a suffix: `main~4` or `tags/v2~3^2`, counting back from the ref it found. That is a genuine revision expression; you can feed it straight back to `git show`.

## And the other direction

```console runnable
$ git rev-parse --symbolic-full-name main
refs/heads/main

$ git rev-parse --symbolic-full-name v2
refs/tags/v2

$ git rev-parse --symbolic-full-name '@{-1}'
refs/heads/feature/bakery

$ git rev-parse --abbrev-ref HEAD
main
```

`git rev-parse --symbolic-full-name` takes anything that resolves to a ref and prints the full ref name: `main` becomes `refs/heads/main`, `v2` becomes `refs/tags/v2`, `@{-1}` becomes `refs/heads/feature/bakery`. It is the normalising step to run before storing a name, or before handing one to `git show-ref --verify`, which will not accept anything shorter.

`--abbrev-ref HEAD` is the inverse shorthand and prints `main`: the short name of whatever `HEAD` resolves to, and the standard way a prompt or a script asks "what branch am I on". On a detached `HEAD` it prints `HEAD`, which is the answer that means "no branch".

Between them these four commands cover the whole surface: `for-each-ref` to list and format, `show-ref` to test, `check-ref-format` to validate a name before it exists, and `name-rev` to go from an object back to a name. The transactional way to *change* refs is the next lesson, and the files these commands read are the subject of [[git-internals]].

## Practice

```task
id: refs-report-the-refs
title: Build a report of every ref
goal: |
  Work in `~/lab/refs-and-storage/report/book`.

  Write four reports beside the book, in the directory above it:

  - `../branches.txt`: one line per branch, `short name|short object name|subject`, most recently committed first;
  - `../tags.txt`: one line per tag, `short name|creator date in short form|subject of its contents`, newest first;
  - `../kinds.txt`: one line per tag, the short name, a space, and the type of object the ref points at;
  - `../current.txt`: the branches in ref-name order, each preceded by `* ` if it is the checked-out one and by two spaces if it is not.
hints:
  - '`--sort=-committerdate` for branches, `--sort=-creatordate` for tags.'
  - '`%(objecttype)` is the type of the object the ref names, before any peeling.'
  - '`%(if)%(HEAD)%(then)* %(else)  %(end)` is the marker column.'
checks:
  - name: The branches, newest first
    run: "cd /home/learner/lab/refs-and-storage/report && cat branches.txt"
    expect: |
      feature/bakery|fc42cf8|bakery: cakes on friday
      main|d382c36|book: the mill
      release/1.0|29a9f8d|book: an earlier opening
  - name: The tags, newest first
    run: "cd /home/learner/lab/refs-and-storage/report && cat tags.txt"
    expect: |
      v2.1|2026-09-06|the mill arrives
      v2|2026-09-05|the second season
      v1|2026-09-01|book: the opening page
  - name: Which tags are annotated
    run: "cd /home/learner/lab/refs-and-storage/report && cat kinds.txt"
    expect: |
      v1 commit
      v2 tag
      v2.1 tag
  - name: The marker column
    run: "cd /home/learner/lab/refs-and-storage/report && cat current.txt"
    expect: |2
        feature/bakery
      * main
        release/1.0
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/report
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/report/book
  git for-each-ref --sort=-committerdate --format='%(refname:short)|%(objectname:short)|%(subject)' refs/heads > ../branches.txt
  git for-each-ref --sort=-creatordate --format='%(refname:short)|%(creatordate:short)|%(contents:subject)' refs/tags > ../tags.txt
  git for-each-ref --format='%(refname:short) %(objecttype)' refs/tags > ../kinds.txt
  git for-each-ref --format='%(if)%(HEAD)%(then)* %(else)  %(end)%(refname:short)' refs/heads > ../current.txt
  cat ../branches.txt ../tags.txt ../kinds.txt ../current.txt
```

```task
id: refs-validate-names
title: Validate names before they exist
goal: |
  Work in `~/lab/refs-and-storage/validate/book`.

  Write four files in the directory above the book:

  - `../verdict.txt`: one line per candidate below, the name, a space, and either `ok` or `rejected` according to `git check-ref-format`, in this order — `refs/heads/winter`, `refs/heads/bad..name`, `refs/heads/bad~name`, `refs/tags/v3`, `refs/heads/feature/mill`;
  - `../status.txt`: four lines, the exit status of `git show-ref --verify --quiet refs/heads/main`, then of the same command on `refs/heads/nope`, then of `git show-ref --exists refs/heads/nope`, then of `git check-ref-format refs/heads/bad..name`;
  - `../normalized.txt`: what `--normalize` makes of `refs/heads//double//slash`;
  - `../previous.txt`: the branch name `--branch @{-1}` resolves to.
hints:
  - 'A one-line loop works: `for n in ...; do if git check-ref-format "$n"; then echo "$n ok"; else echo "$n rejected"; fi; done > ../verdict.txt`.'
  - 'Quote `refs/heads/bad~name` so the shell does not try to expand the tilde.'
  - '`echo $?` straight after a command records its status; redirect the four with `>` then `>>`.'
checks:
  - name: Which names Git would accept
    run: "cd /home/learner/lab/refs-and-storage/validate && cat verdict.txt"
    expect: |
      refs/heads/winter ok
      refs/heads/bad..name rejected
      refs/heads/bad~name rejected
      refs/tags/v3 ok
      refs/heads/feature/mill ok
  - name: The four statuses
    run: "cd /home/learner/lab/refs-and-storage/validate && cat status.txt"
    expect: |
      0
      1
      2
      1
  - name: The normalized name
    run: "cd /home/learner/lab/refs-and-storage/validate && cat normalized.txt"
    expect: "refs/heads/double/slash"
  - name: The branch before this one
    run: "cd /home/learner/lab/refs-and-storage/validate && cat previous.txt"
    expect: "feature/bakery"
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/validate
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/validate/book
  for n in refs/heads/winter refs/heads/bad..name 'refs/heads/bad~name' refs/tags/v3 refs/heads/feature/mill; do if git check-ref-format "$n"; then echo "$n ok"; else echo "$n rejected"; fi; done > ../verdict.txt
  git show-ref --verify --quiet refs/heads/main; echo $? > ../status.txt
  git show-ref --verify --quiet refs/heads/nope; echo $? >> ../status.txt
  git show-ref --exists refs/heads/nope; echo $? >> ../status.txt
  git check-ref-format refs/heads/bad..name; echo $? >> ../status.txt
  git check-ref-format --normalize refs/heads//double//slash > ../normalized.txt
  git check-ref-format --branch '@{-1}' > ../previous.txt
  cat ../verdict.txt ../status.txt ../normalized.txt ../previous.txt
```

```task
id: refs-sort-and-select
title: Answer questions with the selectors
goal: |
  Work in `~/lab/refs-and-storage/select/book`.

  Write four files in the directory above the book, each holding full ref names unless stated otherwise:

  - `../merged.txt`: the branches already merged into `main`;
  - `../unmerged.txt`: the branches not merged into `main`;
  - `../here.txt`: every ref, of any kind, pointing at the commit `HEAD` is on;
  - `../newest.txt`: the short name of the single most recently committed branch, and nothing else.
hints:
  - '`--merged main` and `--no-merged main`, both restricted to `refs/heads`.'
  - '`--points-at HEAD` with no pattern covers every namespace.'
  - '`--count=1` applies after `--sort`.'
checks:
  - name: Merged into main
    run: "cd /home/learner/lab/refs-and-storage/select && cat merged.txt"
    expect: |
      refs/heads/main
      refs/heads/release/1.0
  - name: Not merged into main
    run: "cd /home/learner/lab/refs-and-storage/select && cat unmerged.txt"
    expect: "refs/heads/feature/bakery"
  - name: Everything pointing here
    run: "cd /home/learner/lab/refs-and-storage/select && cat here.txt"
    expect: |
      refs/heads/main
      refs/tags/v2.1
  - name: The most recent branch
    run: "cd /home/learner/lab/refs-and-storage/select && cat newest.txt"
    expect: "feature/bakery"
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/select
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/select/book
  git for-each-ref --merged main --format='%(refname)' refs/heads > ../merged.txt
  git for-each-ref --no-merged main --format='%(refname)' refs/heads > ../unmerged.txt
  git for-each-ref --points-at HEAD --format='%(refname)' > ../here.txt
  git for-each-ref --count=1 --sort=-committerdate --format='%(refname:short)' refs/heads > ../newest.txt
  cat ../merged.txt ../unmerged.txt ../here.txt ../newest.txt
```

```task
id: refs-name-the-commits
title: Work backwards from object names
goal: |
  Work in `~/lab/refs-and-storage/name/book`.

  Write four files in the directory above the book:

  - `../head-name.txt`: the name `git name-rev` gives the commit `HEAD` is on, with no object name in front of it;
  - `../branch-name.txt`: the same for `HEAD~1`, but searching branches only, so a branch name comes back rather than a tag;
  - `../annotated.txt`: the object names of `HEAD`, `HEAD~1` and `HEAD~2`, in that order, each with its name appended in parentheses;
  - `../full.txt`: the full ref names of `v2` and `main`, in that order.
hints:
  - '`--name-only` drops the echoed object name.'
  - "`--refs='refs/heads/*'` restricts the search."
  - '`git rev-parse` can take several revisions at once, and `--annotate-stdin` reads a stream.'
checks:
  - name: What HEAD is called
    run: "cd /home/learner/lab/refs-and-storage/name && cat head-name.txt"
    expect: "tags/v2.1^0"
  - name: The branch answer for HEAD~1
    run: "cd /home/learner/lab/refs-and-storage/name && cat branch-name.txt"
    expect: "release/1.0"
  - name: Three annotated object names
    run: "cd /home/learner/lab/refs-and-storage/name && cat annotated.txt"
    expect: |
      d382c36e2247d971aa504b7b5f0682a4f3c95608 (tags/v2.1^0)
      29a9f8dab29878728dcc96dd9466e1a91d778f84 (tags/v2^0)
      56494d86e21d9cbc61c1971192bfd813d732ea61 (tags/v1)
  - name: Two full ref names
    run: "cd /home/learner/lab/refs-and-storage/name && cat full.txt"
    expect: |
      refs/tags/v2
      refs/heads/main
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/name
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/name/book
  git name-rev --name-only $(git rev-parse HEAD) > ../head-name.txt
  git name-rev --name-only --refs='refs/heads/*' $(git rev-parse HEAD~1) > ../branch-name.txt
  git rev-parse HEAD HEAD~1 HEAD~2 | git name-rev --annotate-stdin > ../annotated.txt
  git rev-parse --symbolic-full-name v2 main > ../full.txt
  cat ../head-name.txt ../branch-name.txt ../annotated.txt ../full.txt
```

## Check yourself

```quiz
id: refs-star-prefix
question: "In a `for-each-ref` format, what does the `*` in `%(*objectname)` do?"
options:
  - id: a
    text: "Peels the ref first, so the field describes the commit an annotated tag points at rather than the tag object"
    correct: true
  - id: b
    text: "Matches any field whose name ends in `objectname`"
  - id: c
    text: "Marks the field as required, so the ref is skipped when it is empty"
  - id: d
    text: "Prints the field for every ref rather than only the current one"
explanation: |
  The star is a peel instruction, and it is the reason one format can handle both kinds of tag. A lightweight tag has nothing to peel, so the starred fields come out empty, and an annotated tag reports its own type in `%(objecttype)` and `commit` in `%(*objecttype)`. `git show-ref --dereference` does the same peeling in its own output, as the extra `^{}` rows.
```

```quiz
id: refs-show-ref-statuses
question: "`git show-ref --exists refs/heads/nope` exits with 2 while `git show-ref --verify --quiet refs/heads/nope` exits with 1. Why would a script prefer the first?"
options:
  - id: a
    text: "Because 2 is reserved for \"no such ref\", leaving other statuses free to mean the ref store could not be read"
    correct: true
  - id: b
    text: "Because `--exists` is faster on repositories with many refs"
  - id: c
    text: "Because `--verify` cannot be used on branches, only on tags"
  - id: d
    text: "There is no difference; the two statuses are interchangeable"
explanation: |
  `--verify --quiet` collapses every negative answer into 1, so a broken ref store and a missing branch look identical. `--exists` splits them: 0 for present, 2 for absent, anything else for a real failure. In a script that creates a ref when one is missing, that difference is the gap between doing the right thing and doing the right thing on top of a damaged repository.
```

```quiz
id: refs-check-ref-format-branch
question: "Why does `git check-ref-format --branch bad..name` exit with 128 when `git check-ref-format refs/heads/bad..name` exits with 1?"
options:
  - id: a
    text: "`--branch` was asked to print a resolved name and has none to give, so the failure is fatal rather than a verdict"
    correct: true
  - id: b
    text: "Branch names are validated by stricter rules than ref names"
  - id: c
    text: "128 always means the repository could not be opened"
  - id: d
    text: "The first form ran outside a repository"
explanation: |
  Without `--branch` the command is a predicate: it answers yes with 0 and no with 1 and prints nothing. With `--branch` it is a resolver — it accepts things like `@{-1}` and prints the branch they mean — and a resolver that cannot produce a value fails the way any other Git command fails. Knowing which mode you are in tells you which status to test for.
```

```quiz
id: refs-name-rev-refs
question: "`git name-rev` calls the current commit `tags/v2.1^0`, but you want the branch it is on. What gets you that?"
options:
  - id: a
    text: "`--refs='refs/heads/*'`, which restricts the search to branches"
    correct: true
  - id: b
    text: "`--name-only`, which drops everything but the branch"
  - id: c
    text: "`--all`, which lists every possible name and lets you pick"
  - id: d
    text: "Nothing — `name-rev` always prefers tags and cannot be told otherwise"
explanation: |
  `name-rev` searches every ref by default and prefers whichever gives the shortest description, which on a tagged commit is nearly always the tag. `--refs` takes a pattern and narrows the search; restricting it to `refs/heads/*` turns the command into "which branch is this commit on". `--name-only` is an unrelated option that only removes the echoed object name from the output.
```
