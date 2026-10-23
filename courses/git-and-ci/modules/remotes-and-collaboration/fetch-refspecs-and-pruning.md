---
id: fetch-refspecs-and-pruning
title: Fetch refspecs and pruning
summary: "A fetch copies exactly what its refspec selects, and the refspec a clone sets up covers only branches. This lesson fetches refs the default refspec ignores, makes that permanent, excludes a branch with a negative refspec, fetches into a local branch and into FETCH_HEAD, watches a non-fast-forward update be refused and then forced, and separates what --prune removes from what --prune-tags removes."
minutes: 55
objectives:
  - "Read a refspec as source, destination and an optional leading plus"
  - "Fetch refs outside refs/heads with a one-off refspec and check what arrived"
  - "Add a second fetch refspec to a remote so later fetches include it"
  - "Exclude refs from a fetch with a negative refspec, and say what it does not do"
  - "Fetch a single branch into FETCH_HEAD or into a local branch of your choosing"
  - "Explain the leading plus by watching a non-fast-forward fetch be refused"
  - "Separate the work of --prune from the work of --prune-tags, and configure both"
sources:
  - title: "git-fetch, the refspec format"
    url: https://git-scm.com/docs/git-fetch#_configured_remote_tracking_branches
  - title: "Pro Git, The Refspec"
    url: https://git-scm.com/book/en/v2/Git-Internals-The-Refspec
  - title: "git-fetch, the --prune and --prune-tags options"
    url: https://git-scm.com/docs/git-fetch#Documentation/git-fetch.txt---prune
resources:
  - title: "git-config, the fetch.prune and fetch.pruneTags settings"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-fetchprune
    kind: reference
    note: "Making pruning the default instead of a flag you have to remember."
  - title: "gitglossary, refspec"
    url: https://git-scm.com/docs/gitglossary#def_refspec
    kind: reference
    note: "The one-paragraph definition, with the pattern rules spelled out."
---

## What a fetch is told to copy

A fetch does not copy a repository. It copies the refs a **refspec** selects, and the objects those refs need. A refspec is three parts written as one word, `+<source>:<destination>`: the source is a ref or a pattern on the other end, the destination is where it is written locally, and the leading plus means update the destination even when the new value is not a descendant of the old one. Leave the plus off and a non-fast-forward update is refused.

`git clone` writes exactly one refspec into the new repository's config, and the lab's clone has it. The server, though, carries more than that refspec selects: three branches, two tags, and two proposed changes stored under `refs/review/`, which is a namespace of its own and not a branch at all.

```console runnable
$ git config get remote.origin.fetch
+refs/heads/*:refs/remotes/origin/*

$ git branch -r
  origin/HEAD -> origin/main
  origin/deliveries
  origin/main
  origin/specials

$ git tag
v1
v2

$ git ls-remote origin
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	HEAD
6a90869dac62552c94bd1709d7a3b9183ab8df79	refs/heads/deliveries
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/heads/main
72607aa4cbafc1382c0f2c2400e6b0c4d4a4359d	refs/heads/specials
9f927a116c848c894e3d1f082059709377a62a3f	refs/review/1
f126bd62ed278b29e47db4a571d2b0cd866dcb32	refs/review/2
aeb0449fb740e20ba15bd1254d4b85486a1bc5a5	refs/tags/v1
e709e20dbeb50d520057bed8fe01bc6bf329bdbd	refs/tags/v2
```

`git config get remote.origin.fetch` prints the refspec every clone starts with: `+refs/heads/*:refs/remotes/origin/*`. Read it as: take every branch on the server, write it under `refs/remotes/origin/` with the same last part, and allow non-fast-forward updates. That one line is why `git branch -r` lists three branches and why `origin/` is spelled the way it is.

`git tag` lists two tags, which arrived with the clone — tags are fetched by a rule of their own, not by that refspec, which is the reason they need a separate option at pruning time later in this lesson.

`git ls-remote origin` asks the server for its complete ref list without copying anything: a line per ref, the full object id then a tab then the full ref name. It shows what the refspec is leaving behind — `refs/review/1` and `refs/review/2`, two proposed changes that no `git branch -r` in this clone will ever mention, because nothing maps them anywhere.

Review refs like these are how hosted review systems store proposals: a Gerrit server keeps them under `refs/changes/`, GitHub publishes pull requests under `refs/pull/`, and neither is a branch. Reaching them is a refspec question, and [[hosted-project-workflows]] puts the same technique to work against a real forge.

## Fetching what the default leaves behind

```console runnable
$ git fetch --dry-run origin '+refs/review/*:refs/remotes/origin/review/*'
From file:///home/learner/lab/remotes-and-collaboration/refspecs/yard
 * [new ref]         refs/review/1 -> origin/review/1
 * [new ref]         refs/review/2 -> origin/review/2

$ git for-each-ref --format='%(refname)' refs/remotes/origin/review

$ git fetch origin '+refs/review/*:refs/remotes/origin/review/*'
From file:///home/learner/lab/remotes-and-collaboration/refspecs/yard
 * [new ref]         refs/review/1 -> origin/review/1
 * [new ref]         refs/review/2 -> origin/review/2

$ git for-each-ref --format='%(refname)' refs/remotes/origin/review
refs/remotes/origin/review/1
refs/remotes/origin/review/2

$ git log --oneline -1 origin/review/1
9f927a1 Note the compost day

$ git diff --stat main origin/review/2
 oven.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
```

A refspec given on the command line applies to that fetch alone. Starting with `--dry-run` shows the plan: two lines marked `* [new ref]`, each giving the source ref on the server, an arrow, and the local ref it would be written to. The `git for-each-ref` that follows proves the dry run did nothing — it prints nothing at all, because no such refs exist yet.

Dropping `--dry-run` runs the same fetch for real. The output is identical, and now `for-each-ref` lists `refs/remotes/origin/review/1` and `refs/remotes/origin/review/2`.

Note what the destination half of the refspec did. The source pattern was `refs/review/*`, the destination `refs/remotes/origin/review/*`, and the star stands for the same text on both sides, so `refs/review/1` landed at `refs/remotes/origin/review/1` — which Git abbreviates as `origin/review/1`. Nothing forced that choice; the proposals could have been filed under `refs/proposals/*` just as well. The convention of putting everything from a remote under `refs/remotes/<name>/` is what makes tools like `git branch -r` able to show them.

Once fetched, a review ref is an ordinary commit to inspect: `git log --oneline -1 origin/review/1` names it, and `git diff --stat main origin/review/2` shows that the second proposal changes one line of `oven.md`. Quoting the refspec matters as much as its contents — the star has to reach Git, not the shell.

## Making it permanent

```console runnable
$ git config set --append remote.origin.fetch '+refs/review/*:refs/remotes/origin/review/*'

$ git config get --all remote.origin.fetch
+refs/heads/*:refs/remotes/origin/*
+refs/review/*:refs/remotes/origin/review/*

$ git fetch
From file:///home/learner/lab/remotes-and-collaboration/refspecs/yard
 * [new ref]         refs/review/3 -> origin/review/3

$ git branch -r
  origin/HEAD -> origin/main
  origin/deliveries
  origin/main
  origin/review/1
  origin/review/2
  origin/review/3
  origin/specials
```

`git config set --append remote.origin.fetch '<refspec>'` adds a second value to a setting that is allowed to have several. `git config get --all remote.origin.fetch` prints both, in order: the branches line that the clone wrote, and the review line just added.

From now on every plain `git fetch` applies both. While the lesson was running, somebody pushed a third proposal to the server, and the bare `git fetch` picked it up without being told anything: `* [new ref] refs/review/3 -> origin/review/3`. `git branch -r` now lists the three review refs alongside the branches.

That is the difference between the two forms. A refspec on the command line answers a question once; a refspec in the config changes what this clone means by fetching.

## Leaving things out

A refspec that begins with a caret is a **negative refspec**: it names refs that must not be fetched, and it has no destination half.

```console runnable
$ git config set --append remote.origin.fetch '^refs/heads/deliveries'

$ git config get --all remote.origin.fetch
+refs/heads/*:refs/remotes/origin/*
+refs/review/*:refs/remotes/origin/review/*
^refs/heads/deliveries

$ git fetch --prune

$ git branch -r
  origin/HEAD -> origin/main
  origin/deliveries
  origin/main
  origin/review/1
  origin/review/2
  origin/review/3
  origin/specials
```

With `^refs/heads/deliveries` appended, the setting has three values, and `git fetch --prune` does nothing at all. `git branch -r` still lists `origin/deliveries`.

That is the part to get straight. A negative refspec removes a ref from what the fetch considers; it does not delete what the clone already has, and `--prune` will not delete it either, because pruning only removes destinations that its own positive refspecs cover. The excluded branch is simply outside the conversation now.

```console runnable
$ git update-ref -d refs/remotes/origin/deliveries

$ git fetch

$ git branch -r
  origin/HEAD -> origin/main
  origin/main
  origin/review/1
  origin/review/2
  origin/review/3
  origin/specials

$ git config unset --fixed-value --value='^refs/heads/deliveries' remote.origin.fetch

$ git fetch
From file:///home/learner/lab/remotes-and-collaboration/refspecs/yard
 * [new branch]      deliveries -> origin/deliveries

$ git branch -r
  origin/HEAD -> origin/main
  origin/deliveries
  origin/main
  origin/review/1
  origin/review/2
  origin/review/3
  origin/specials
```

Deleting the remote-tracking ref by hand with `git update-ref -d` is the one-time clean-up, and after it the exclusion is visible: `git fetch` brings nothing back, and `git branch -r` stays without `origin/deliveries` even though the branch is alive and well on the server.

Removing the exclusion shows the same machinery running the other way. `git config unset --fixed-value --value='^refs/heads/deliveries' remote.origin.fetch` deletes that one value out of the three — `--value` picks which of a multi-valued setting to remove, and `--fixed-value` says to compare it literally, which is required here because a caret means something else in a pattern. The next fetch reports `* [new branch] deliveries -> origin/deliveries` and the ref is back.

Negative refspecs earn their keep on servers with thousands of branches, where a clone wants the handful it cares about and none of the rest. They can also exclude a pattern, as in a refspec that excludes everything under a releases hierarchy.

## Fetching into somewhere else

A refspec's destination does not have to be a remote-tracking ref, and a fetch can be given no destination at all.

```console runnable
$ git fetch origin deliveries
From file:///home/learner/lab/remotes-and-collaboration/refspecs/yard
 * branch            deliveries -> FETCH_HEAD

$ cat .git/FETCH_HEAD
6a90869dac62552c94bd1709d7a3b9183ab8df79		branch 'deliveries' of file:///home/learner/lab/remotes-and-collaboration/refspecs/yard

$ git log --oneline -1 FETCH_HEAD
6a90869 Add the delivery window

$ git fetch origin refs/heads/main:refs/heads/scratch
From file:///home/learner/lab/remotes-and-collaboration/refspecs/yard
 * [new branch]      main       -> scratch

$ git branch -v
* main    e709e20 Note the gate hour
  scratch e709e20 Note the gate hour

$ git branch -D scratch
Deleted branch scratch (was e709e20).
```

`git fetch origin deliveries` names a branch with no colon and no destination. The output line says `* branch deliveries -> FETCH_HEAD`, which is where a destination-less fetch always lands: a plain file in the repository holding the object id, a tab-separated marker, and a description of where it came from. `cat .git/FETCH_HEAD` shows the single line, and `FETCH_HEAD` works as a revision anywhere, so `git log --oneline -1 FETCH_HEAD` reads the commit that was just fetched. It lasts until the next fetch overwrites it.

Giving a destination under `refs/heads/` writes a **local branch** directly. `git fetch origin refs/heads/main:refs/heads/scratch` reports `* [new branch] main -> scratch`, and `git branch -v` lists `scratch` beside `main` at the same commit. No checkout, no merge, no upstream — a branch created out of a fetch. It is deleted again here with `git branch -D scratch`, since it was only a demonstration.

Fetching into the branch you have checked out is refused, for the same reason pushing into a checked-out branch is: the index and working tree would no longer match the branch. Every other local branch is fair game.

## What the plus is for

The clone in `refspecs-rewritten` has a server that rewrote its `specials` branch: the commit there now is not a descendant of the commit this clone has.

```console runnable
$ git log --oneline -1 origin/specials
72607aa Start the specials board

$ git fetch origin refs/heads/specials:refs/remotes/origin/specials
From file:///home/learner/lab/remotes-and-collaboration/refspecs-rewritten/yard
 ! [rejected]        specials   -> origin/specials  (non-fast-forward)

$ git branch -r -v
  origin/HEAD       -> origin/main
  origin/deliveries 6a90869 Add the delivery window
  origin/main       e709e20 Note the gate hour
  origin/specials   72607aa Start the specials board

$ git fetch origin '+refs/heads/specials:refs/remotes/origin/specials'
From file:///home/learner/lab/remotes-and-collaboration/refspecs-rewritten/yard
 + 72607aa...6aad39b specials   -> origin/specials  (forced update)

$ git log --oneline -1 origin/specials
6aad39b Start the specials board
```

The first fetch spells the refspec out in full and leaves the plus off. Git refuses: `! [rejected] specials -> origin/specials (non-fast-forward)`, and the command exits 1. `git branch -r -v` confirms nothing moved — `origin/specials` still points at the old commit.

Adding the plus makes the same fetch succeed, and the line changes shape to `+ 72607aa...6aad39b specials -> origin/specials (forced update)`: a plus instead of a star, the old and new ids separated by three dots, and the reason in brackets.

This is why the refspec a clone writes begins with a plus. Remote-tracking refs are a record of what the server has, not a history you own, so when the server rewrites a branch the useful thing is for your record of it to follow. Your own branches are protected by a different mechanism — they are only moved by commands you run.

A forced update is also the moment to notice that nothing was lost locally. The old commit is still in the object store, and `git reflog` for the remote-tracking ref still holds the previous value, which is what makes the recoveries in [[undo-and-recovery]] possible after an unwanted force-push.

## Pruning: two separate jobs

In `refspecs-gone` the server has deleted the `deliveries` branch and the `v1` tag since this clone last fetched.

```console runnable
$ git branch -r
  origin/HEAD -> origin/main
  origin/deliveries
  origin/main
  origin/specials

$ git tag
v1
v2

$ git fetch

$ git fetch --prune
From file:///home/learner/lab/remotes-and-collaboration/refspecs-gone/yard
 - [deleted]         (none)     -> origin/deliveries

$ git branch -r
  origin/HEAD -> origin/main
  origin/main
  origin/specials

$ git tag
v1
v2

$ git fetch --prune-tags

$ git tag
v1
v2

$ git fetch --prune --prune-tags
From file:///home/learner/lab/remotes-and-collaboration/refspecs-gone/yard
 - [deleted]         (none)     -> v1

$ git tag
v2
```

A plain `git fetch` prints nothing: fetching adds and updates, it never deletes. `git fetch --prune` reports `- [deleted] (none) -> origin/deliveries`, where `(none)` is the source — there is no such ref on the server any more — and `git branch -r` is one shorter.

The tags are untouched, because tags were never covered by the branch refspec. `git fetch --prune-tags` on its own also does nothing, which surprises people: the option adds the tag refspec to the fetch, but something still has to be doing the pruning, and that something is `--prune`. The pair `git fetch --prune --prune-tags` is what removes the gone tag, reporting `- [deleted] (none) -> v1`, after which `git tag` lists `v2` alone.

Be deliberate with tag pruning. It deletes **local tags** that the server does not have, and a local tag you made yourself and never pushed looks exactly like a tag that has been deleted upstream.

```console runnable
$ git config set fetch.prune true

$ git config set fetch.pruneTags true

$ git config get --all --show-names --regexp 'fetch\.'
fetch.prune true
fetch.prunetags true

$ git fetch
```

`fetch.prune` and `fetch.pruneTags` make the two behaviours the default for every fetch in this repository, which is the usual way to run a clone that should mirror the server's ref list rather than accumulate its history. The config read prints the names in lower case because setting names are not case sensitive; `fetch.pruneTags` and `fetch.prunetags` are the same setting.

There are per-remote versions of both, `remote.<name>.prune` and `remote.<name>.pruneTags`, for the case where one remote should be mirrored and another left alone.

## Where this leaves the clone

```console runnable
$ git config get --all remote.origin.fetch
+refs/heads/*:refs/remotes/origin/*
+refs/review/*:refs/remotes/origin/review/*

$ git branch -r
  origin/HEAD -> origin/main
  origin/deliveries
  origin/main
  origin/review/1
  origin/review/2
  origin/review/3
  origin/specials

$ git tag
v1
v2
```

Two fetch refspecs, so branches and proposals both arrive; every branch back in place after the exclusion was removed; both tags still here, because this is the clone that never pruned. The commits are untouched — every command in this lesson moved refs around and not one of them changed history.

That is the whole idea behind refspecs. Fetching is a copy with a filter and a renaming rule, written in one line, and most of the confusion about what a fetch did comes from not having read that line. Where the refs themselves are kept, and what a namespace like `refs/review/` costs a repository, belongs to [[refs-and-storage]]. The same syntax drives pushing, where the source and destination swap ends, and that is the next lesson.

```quiz
id: refspecs-read-one
question: "What does the refspec +refs/heads/*:refs/remotes/origin/* say?"
options:
  - text: "Copy every branch on the server to refs/remotes/origin/ under the same name, allowing non-fast-forward updates"
    correct: true
  - "Copy every ref on the server, including tags and review refs"
  - "Copy every local branch to the server"
  - "Copy every branch on the server into refs/heads/, creating local branches"
explain: "The source half is a pattern on the server, the destination half is where it lands locally, and the leading plus allows an update that is not a fast-forward."
```

```quiz
id: refspecs-negative
question: "You append ^refs/heads/deliveries to remote.origin.fetch. What happens to the origin/deliveries ref you already have?"
options:
  - text: "It stays until you remove it yourself; the exclusion only stops future fetches from updating it"
    correct: true
  - "The next fetch deletes it"
  - "git fetch --prune deletes it"
  - "It becomes a stale ref that git remote show reports"
explain: "A negative refspec takes the ref out of scope. Pruning only removes destinations covered by the positive refspecs, so an excluded ref is not pruned either."
```

```quiz
id: refspecs-fetch-head
question: "git fetch origin deliveries, with no colon in the argument. Where does the fetched commit end up?"
options:
  - text: "In FETCH_HEAD, which holds it until the next fetch"
    correct: true
  - "In a new local branch called deliveries"
  - "Nowhere; a refspec without a destination is an error"
  - "In refs/remotes/origin/deliveries only, with no other record"
explain: "A refspec with no destination writes FETCH_HEAD, which can be used as a revision by any command until the next fetch overwrites it."
```

```quiz
id: refspecs-prune-tags
question: "The server has deleted a tag your clone has. Which command removes the local tag?"
options:
  - text: "git fetch --prune --prune-tags"
    correct: true
  - "git fetch --prune-tags"
  - "git fetch --prune"
  - "git remote prune origin"
explain: "--prune-tags only brings the tag refspec into the fetch; --prune is what does the deleting. Neither alone removes a gone tag."
```

```task
id: refspecs-fetch-the-proposals
title: Fetch the proposals the clone cannot see
goal: |
  In `~/lab/remotes-and-collaboration/proposals/day` the server holds two proposed changes under `refs/review/`, and the clone has no sign of them because its fetch refspec covers branches only.

  Fetch them so that they appear as `origin/review/1` and `origin/review/2`, and arrange matters so that a later plain `git fetch` would bring new ones too.
hints:
  - 'git ls-remote origin shows what is on the server, refs/review/ included.'
  - 'The refspec is +refs/review/*:refs/remotes/origin/review/*, and the star must reach Git rather than the shell.'
  - 'A setting that may hold several values is extended with git config set --append.'
setup: |
  REFSPEC_DIR=/home/learner/lab/remotes-and-collaboration/proposals
  REFSPEC_SHAPE=plain
  @include shared/refspec-start.sh
checks:
  - name: Both proposals are fetched
    run: cd /home/learner/lab/remotes-and-collaboration/proposals/day && git for-each-ref --format='%(refname)' refs/remotes/origin/review && git log --format=%s -1 origin/review/1
    expect: |
      refs/remotes/origin/review/1
      refs/remotes/origin/review/2
      Note the compost day
  - name: The refspec is part of the remote
    run: cd /home/learner/lab/remotes-and-collaboration/proposals/day && git config get --all remote.origin.fetch
    expect: |
      +refs/heads/*:refs/remotes/origin/*
      +refs/review/*:refs/remotes/origin/review/*
solution: |
  cd /home/learner/lab/remotes-and-collaboration/proposals/day
  git ls-remote origin
  git config set --append remote.origin.fetch '+refs/review/*:refs/remotes/origin/review/*'
  git fetch
  git branch -r
```

```task
id: refspecs-leave-one-branch-out
title: Stop fetching one branch
goal: |
  In `~/lab/remotes-and-collaboration/leave-out/day` the `deliveries` branch is of no interest to this clone, and it should stop arriving.

  Configure the remote so that `deliveries` is excluded from future fetches, and remove the remote-tracking ref the clone already has for it. Leave the other branches alone, and do not delete anything on the server.
hints:
  - 'A refspec that starts with a caret excludes, and has no destination half.'
  - 'Pruning will not remove the ref: it is out of scope, not stale.'
  - 'git update-ref -d removes one ref by its full name.'
setup: |
  REFSPEC_DIR=/home/learner/lab/remotes-and-collaboration/leave-out
  REFSPEC_SHAPE=plain
  @include shared/refspec-start.sh
checks:
  - name: The exclusion is configured
    run: cd /home/learner/lab/remotes-and-collaboration/leave-out/day && git config get --all remote.origin.fetch
    expect: |
      +refs/heads/*:refs/remotes/origin/*
      ^refs/heads/deliveries
  - name: The ref is gone and stays gone
    run: cd /home/learner/lab/remotes-and-collaboration/leave-out/day && git fetch && git for-each-ref --format='%(refname)' refs/remotes/origin && git ls-remote --heads origin deliveries | wc -l
    expect: |
      refs/remotes/origin/HEAD
      refs/remotes/origin/main
      refs/remotes/origin/specials
      1
solution: |
  cd /home/learner/lab/remotes-and-collaboration/leave-out/day
  git config set --append remote.origin.fetch '^refs/heads/deliveries'
  git update-ref -d refs/remotes/origin/deliveries
  git fetch
  git branch -r
```

```task
id: refspecs-take-the-rewrite
title: Take a rewritten branch, and a branch of your own
goal: |
  In `~/lab/remotes-and-collaboration/rewritten/day` the server has rewritten `specials`, so an explicit fetch of it without a leading plus is refused.

  In a single `git fetch`, update `origin/specials` to what the server now has, and also write the server's `main` into a local branch called `audit`. Stay on `main` and do not merge anything.
hints:
  - 'A fetch takes more than one refspec, separated by spaces.'
  - 'The leading plus is what allows an update that is not a fast-forward.'
  - 'A destination under refs/heads/ creates a local branch.'
setup: |
  REFSPEC_DIR=/home/learner/lab/remotes-and-collaboration/rewritten
  REFSPEC_SHAPE=rewritten
  @include shared/refspec-start.sh
checks:
  - name: The rewritten branch arrived
    run: cd /home/learner/lab/remotes-and-collaboration/rewritten/day && git rev-parse origin/specials && git cat-file -p origin/specials:specials.md
    expect: |
      6aad39bfa0854d1fe41a893f916bc1fc0be0ed39
      Monday: rye
      Tuesday: sourdough
  - name: The audit branch exists, and main is still checked out
    run: cd /home/learner/lab/remotes-and-collaboration/rewritten/day && git log --format=%s -1 audit && git rev-parse --abbrev-ref HEAD
    expect: |
      Note the gate hour
      main
solution: |
  cd /home/learner/lab/remotes-and-collaboration/rewritten/day
  git fetch origin '+refs/heads/specials:refs/remotes/origin/specials' refs/heads/main:refs/heads/audit
  git log --oneline -1 origin/specials
  git branch -v
```

```task
id: refspecs-prune-the-branch-and-the-tag
title: Prune a branch and a tag in one go
goal: |
  In `~/lab/remotes-and-collaboration/pruning/day` the server has deleted both the `deliveries` branch and the `v1` tag since the clone last fetched, and the clone still has both.

  Remove both in a single fetch, and set the repository up so that later fetches do the same without being asked.
hints:
  - 'One of the two options only adds the tag refspec; the other does the deleting.'
  - 'The settings are fetch.prune and fetch.pruneTags.'
  - 'Do not delete the tag by hand: let the fetch compare with the server.'
setup: |
  REFSPEC_DIR=/home/learner/lab/remotes-and-collaboration/pruning
  REFSPEC_SHAPE=gone
  @include shared/refspec-start.sh
checks:
  - name: Both the branch ref and the tag are gone
    run: cd /home/learner/lab/remotes-and-collaboration/pruning/day && git for-each-ref --format='%(refname)' refs/remotes/origin && git tag
    expect: |
      refs/remotes/origin/HEAD
      refs/remotes/origin/main
      refs/remotes/origin/specials
      v2
  - name: Pruning is the default here now
    run: cd /home/learner/lab/remotes-and-collaboration/pruning/day && git config get fetch.prune && git config get fetch.pruneTags
    expect: |
      true
      true
solution: |
  cd /home/learner/lab/remotes-and-collaboration/pruning/day
  git fetch --prune --prune-tags
  git config set fetch.prune true
  git config set fetch.pruneTags true
  git branch -r
  git tag
```
