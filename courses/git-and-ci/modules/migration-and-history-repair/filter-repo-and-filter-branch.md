---
id: filter-repo-and-filter-branch
title: "Filter-repo and the filter-branch warning"
summary: "A repository whose history still carries a 200 KB file nobody uses any more. This lesson measures the problem with `git filter-repo --analyze` on a disposable clone, reads the warning Git prints when you reach for `git filter-branch`, then removes the file both ways and compares what each tool leaves behind — the tag, the backup refs, the remote-tracking refs and the pack size."
minutes: 105
objectives:
  - "Find what is actually taking up space in a history with `git filter-repo --analyze`"
  - "Read the analysis reports: paths, deleted paths, directories, extensions and blob shas"
  - "Explain why filter-repo refuses to rewrite anything but a fresh clone, and what `--force` would override"
  - "Rewrite a history with `git filter-repo --invert-paths --path`, and read its `commit-map` and `ref-map`"
  - "Run the equivalent `git filter-branch --index-filter` and inventory what it leaves: `refs/original`, rewritten remote-tracking refs, an unrewritten tag"
  - "Perform the manual cleanup filter-branch requires and show why it still does not reclaim the space"
  - "Quote the installed manual's WARNING, SAFETY and PERFORMANCE sections on filter-branch"
sources:
  - title: "git-filter-branch(1)"
    url: https://git-scm.com/docs/git-filter-branch
  - title: "git-filter-repo(1)"
    url: https://htmlpreview.github.io/?https://github.com/newren/git-filter-repo/blob/docs/html/git-filter-repo.html
  - title: "git-rev-list(1)"
    url: https://git-scm.com/docs/git-rev-list
  - title: "git-count-objects(1)"
    url: https://git-scm.com/docs/git-count-objects
resources:
  - title: "git filter-repo, the user manual"
    url: https://github.com/newren/git-filter-repo/blob/main/Documentation/git-filter-repo.txt
    kind: reference
    note: "The full option list, the DISCUSSION section on why origin is removed, and the internals of the report files."
  - title: "git-gc(1)"
    url: https://git-scm.com/docs/git-gc
    kind: reference
    note: "What a repack actually drops, and why unreachable objects can survive a rewrite."
  - title: "git-reflog(1)"
    url: https://git-scm.com/docs/git-reflog
    kind: reference
    note: "The other thing that keeps rewritten commits alive on the machine that rewrote them."
---

## A repository with a problem

```console runnable
$ git -C yard log --oneline --all | head -6
daa7a99 drop the capture
f10484e drop the logs
eb0a99c another run
32ac505 a rota
88c8137 guide, note 15
f5dba0a guide, note 14

$ git -C yard rev-list --count --all
16

$ git -C yard for-each-ref --format="%(objectname:short) %(refname) %(objecttype)"
daa7a99 refs/heads/main commit
32ac505 refs/heads/rota commit
42a4179 refs/tags/v1 tag

$ git -C yard log --all --format="%an <%ae>" | sort -u
J Lerner <jl@example.invalid>
P Mehra <pm@old.invalid>

$ ls yard/data yard/logs 2>&1; print "status $?"
ls: cannot access 'yard/data': No such file or directory
ls: cannot access 'yard/logs': No such file or directory
status 2

$ git -C yard log --oneline -- data/big.bin
daa7a99 drop the capture
97e6c1f a capture of the yard

$ git -C yard count-objects -vH | grep -E "^(count|in-pack|size-pack)"
count: 0
in-pack: 60
size-pack: 202.41 KiB

$ dpkg -s git-filter-repo | grep "^Version"
Version: 2.47.0-3
```

Sixteen commits, two branches and an annotated tag, written by two people — and one of those addresses, `pm@old.invalid`, is a hint for a later lesson. The working tree has no `data` or `logs` directory at all: `ls` fails for both, because Git does not track empty directories and the files that were in them are gone. The `data/big.bin` capture was added in `97e6c1f` and deleted in `daa7a99`.

Deleted, and still here. `git count-objects -vH` says the pack is 202.41 KiB for a project whose entire current content is a few kilobytes of text. Every clone of this repository downloads that capture file, every time, because it is part of the history: a commit records the tree it had, and the tree names the blob.

The tool for this is `git filter-repo`, packaged here as version 2.47.0-3. It is not part of Git — it is a separate program that Git's own documentation points you at, and it is the tool the rest of this module uses.

## The analysis

```console runnable
$ git clone -q yard work; print "status $?"
status 0

$ git -C work filter-repo --analyze; print "status $?"
Processed 14 blob sizes
Processed 16 commits
Writing reports to .git/filter-repo/analysis...done.
status 0

$ ls work/.git/filter-repo/analysis
README
blob-shas-and-paths.txt
directories-all-sizes.txt
directories-deleted-sizes.txt
extensions-all-sizes.txt
extensions-deleted-sizes.txt
path-all-sizes.txt
path-deleted-sizes.txt
renames.txt

$ head -8 work/.git/filter-repo/analysis/README
== Overall Statistics ==
  Number of commits: 16
  Number of filenames: 7
  Number of directories: 5
  Number of file extensions: 4

  Total unpacked size (bytes): 200474
  Total packed size (bytes): 200463

$ cat work/.git/filter-repo/analysis/path-all-sizes.txt
=== All paths by reverse accumulated size ===
Format: unpacked size, packed size, date deleted, path name
      200000     200074 2026-05-19 data/big.bin
         371        237 <present>  docs/guide.md
          27         42 2026-05-18 logs/run.log
          30         38 <present>  app/main.py
          27         35 <present>  app/util.py
          10         19 <present>  docs/rota.md
           9         18 <present>  README.md

$ cat work/.git/filter-repo/analysis/path-deleted-sizes.txt
=== Deleted paths by reverse accumulated size ===
Format: unpacked size, packed size, date deleted, path name(s)
      200000     200074 2026-05-19 data/big.bin
          27         42 2026-05-18 logs/run.log

$ cat work/.git/filter-repo/analysis/directories-all-sizes.txt
=== All directories by reverse size ===
Format: unpacked size, packed size, date deleted, directory name
      200474     200463 <present>  <toplevel>
      200000     200074 2026-05-19 data
         381        256 <present>  docs
          57         73 <present>  app
          27         42 2026-05-18 logs

$ cat work/.git/filter-repo/analysis/extensions-all-sizes.txt
=== All extensions by reverse size ===
Format: unpacked size, packed size, date deleted, extension name
      200000     200074 2026-05-19 .bin
         390        274 <present>  .md
          57         73 <present>  .py
          27         42 2026-05-18 .log

$ head -4 work/.git/filter-repo/analysis/blob-shas-and-paths.txt
=== Files by sha and associated pathnames in reverse size ===
Format: sha, unpacked size, packed size, filename(s) object stored as
  fb07da371aad4914fa4c1ba3dc49be46e6bc2498     200000     200074 data/big.bin
  d3ee9ef03b3c7b05b2a12c39665443cf76e8bcf0         77         60 docs/guide.md

$ cat work/.git/filter-repo/analysis/renames.txt
```

Before rewriting anything, measure. `--analyze` is the one filter-repo mode that changes nothing: it reads the history, writes a set of reports under `.git/filter-repo/analysis`, and exits. Running it in a clone rather than in the repository itself is a habit worth keeping even for the read-only mode, because the next command you type will not be read-only.

The report directory holds nine files. The `README` is the summary and the explanation: sixteen commits, seven filenames ever, five directories, four extensions, and a total packed size of 200463 bytes. Its own caveats section is worth reading in full — packed sizes are what the current packing happens to produce, deleting one blob can make another's delta bigger, and the numbers can both over- and under-state what a rewrite would save.

`path-all-sizes.txt` is the report you look at first. Each line is unpacked size, packed size, the date the path was deleted or `<present>`, and the path, sorted by accumulated size. The first line is the whole problem: `data/big.bin`, 200000 bytes unpacked, deleted on 2026-05-19, and everything else in the repository together is under 500 bytes. `path-deleted-sizes.txt` is the same thing filtered to paths that no longer exist at any branch tip, which is the set worth removing first — nobody is using them and they cost every clone.

`directories-all-sizes.txt` and `extensions-all-sizes.txt` aggregate the same data two other ways. The directory report is what tells you a whole `data` tree can go; the extension report is what tells you the problem is every `.bin` file rather than one unlucky one. `blob-shas-and-paths.txt` goes the other way, from object id to the paths that object was ever stored at, which is how you find a blob that was committed under three different names.

`renames.txt` is empty. Nothing in this history was renamed, and an empty report is the answer rather than a missing one — in a repository with renames, this is the file that tells you which old path a current path used to have, because filter-repo's path filters do not follow renames and you have to name both.

## Why it insists on a fresh clone

```console runnable
$ git -C yard filter-repo --invert-paths --path data/big.bin; print "status $?"
Aborting: Refusing to destructively overwrite repo history since
this does not look like a fresh clone.
  (expected one remote, origin)
Please operate on a fresh clone instead.  If you want to proceed
anyway, use --force.
status 1

$ git -C yard for-each-ref --format="%(refname)" | head -4
refs/heads/main
refs/heads/rota
refs/tags/v1

$ git filter-repo -h | sed -n "1,12p"
Rewrite (or analyze) repository history

    git-filter-repo destructively rewrites history (unless --analyze or
    --dry-run are given) according to specified rules.  It refuses to do any
    rewriting unless either run from a clean fresh clone, or --force was
    given.

    Basic Usage:
      git-filter-repo --analyze
      git-filter-repo [FILTER/RENAME/CONTROL OPTIONS]

    See EXAMPLES section for details.
```

Ask filter-repo to rewrite the repository itself and it refuses: it does not look like a fresh clone, it expected one remote called `origin`, and it suggests operating on a fresh clone instead. Status 1, and the refs are untouched.

That check is the tool's central safety decision, and `-h` states it in the second sentence: it refuses to do any rewriting unless run from a clean fresh clone, or `--force` was given. The reason is that a rewrite is not undoable in any ordinary sense. It writes a new history and deletes the old one, and the things that would normally let you recover — the reflog, the stash, other worktrees, a second remote you forgot about — are the very things a fresh clone does not have. By insisting on a clone, filter-repo guarantees that the original repository still exists somewhere, untouched, for as long as you need to compare against it.

`--force` exists and is sometimes right, in a repository you created five minutes ago for this purpose. It is never right as a reflex, and it is never right on a repository someone else can push to.

## The removal, with filter-repo

```console runnable
$ git clone -q yard one; print "status $?"
status 0

$ git -C one filter-repo --invert-paths --path data/big.bin; print "status $?"
NOTICE: Removing 'origin' remote; see 'Why is my origin removed?'
        in the manual if you want to push back there.
        (was /home/learner/lab/migration-and-history-repair/audit/yard)
Parsed 16 commitsHEAD is now at dd2a1c6 drop the logs

New history written in 0.01 seconds; now repacking/cleaning...
Repacking your repo and cleaning out old unneeded objects
Completely finished after 0.02 seconds.
status 0

$ git -C one for-each-ref --format="%(objectname:short) %(refname) %(objecttype)"
dd2a1c6 refs/heads/main commit
05813a6 refs/heads/rota commit
ddec98d refs/tags/v1 tag

$ git -C one remote -v; print "remotes: $(git -C one remote | wc -l)"
remotes: 0

$ git -C one rev-list --objects --all | grep "data/big.bin" | wc -l
0

$ git -C one count-objects -vH | grep -E "^(in-pack|size-pack)"
in-pack: 54
size-pack: 6.95 KiB

$ ls one/.git/filter-repo
already_ran
changed-refs
commit-map
first-changed-commits
ref-map
suboptimal-issues

$ cat one/.git/filter-repo/ref-map
old                                      new                                      ref
daa7a998d0dc080e8cffae2e83a5207ce4c27540 dd2a1c6f4c12558bc000fe6ce3325f0c2dcd49e0 refs/heads/main
32ac505b9eeec92c241ac1b84887f6f2d345fb57 05813a63b33f7c7b715ec4bb800fc58630083aec refs/heads/rota
42a4179a255f45ff6969fb8c65e5a6f5454399ce ddec98de085e39669b1f945a532e3ba0f00d8c29 refs/tags/v1

$ git -C one log --oneline -3 main
dd2a1c6 drop the logs
87af1d7 another run
3456ae8 guide, note 15
```

A fresh clone, one command, two hundredths of a second. Read what it did.

It removed the `origin` remote and said so, with the URL it used to have, and a pointer to the manual's explanation. That is deliberate: the clone you just rewrote has a history that no longer matches the place it came from, and leaving `origin` in place invites a push that nobody is ready for. Republishing is a decision with a procedure behind it, which is the subject of a later lesson in this module.

The progress counter and the checkout message share a line — `Parsed 16 commits` is written without a trailing newline, so `HEAD is now at dd2a1c6` lands straight after it. Output written for a terminal rather than for a file does that; it is not a defect in the run.

Then the refs. Three of them: `main`, `rota` and the tag. Two things to notice. The first is that `rota`, which existed in the clone only as a remote-tracking ref, is now a local branch — filter-repo converts the remote-tracking refs into local branches so the rewritten clone is a complete repository rather than a half-empty one. The second is that `refs/tags/v1` is still an **annotated tag object**, and it has a new object id, because the commit it points at was rewritten and so the tag that names it had to be rewritten too.

`data/big.bin` appears zero times in `git rev-list --objects --all`, the pack is down from 202.41 KiB to 6.95 KiB, and the whole repository is 54 objects.

The bookkeeping is in `.git/filter-repo`: `already_ran` is the marker that makes a second run refuse, `commit-map` maps every old commit id to its new one (a commit that did not change maps to itself), `ref-map` does the same for the refs, and `suboptimal-issues` is where filter-repo records anything it had to approximate. `ref-map` is the file to hand to anybody who has to find their old commit in the new history: three refs, old id, new id. [[rewriting-history]] uses that map for exactly that purpose.

## The same removal, with filter-branch

```console runnable
$ git clone -q yard two; print "status $?"
status 0

$ git -C two filter-branch --index-filter "git rm -q --cached --ignore-unmatch data/big.bin" --prune-empty -- --all; print "status $?"
WARNING: git-filter-branch has a glut of gotchas generating mangled history
	 rewrites.  Hit Ctrl-C before proceeding to abort, then use an
	 alternative filtering tool such as 'git filter-repo'
	 (https://github.com/newren/git-filter-repo/) instead.  See the
	 filter-branch manual page for more details; to squelch this warning,
	 set FILTER_BRANCH_SQUELCH_WARNING=1.
Proceeding with filter-branch...

Rewrite daa7a998d0dc080e8cffae2e83a5207ce4c27540 (16/16) (0 seconds passed, remaining 0 predicted)
Ref 'refs/heads/main' was rewritten
Ref 'refs/remotes/origin/main' was rewritten
WARNING: Ref 'refs/remotes/origin/main' is unchanged
Ref 'refs/remotes/origin/rota' was rewritten
Ref 'refs/tags/v1' was rewritten
WARNING: You said to rewrite tagged commits, but not the corresponding tag.
WARNING: Perhaps use '--tag-name-filter cat' to rewrite the tag.
status 0

$ git -C two for-each-ref --format="%(objectname:short) %(refname)"
dd2a1c6 refs/heads/main
daa7a99 refs/original/refs/heads/main
daa7a99 refs/original/refs/remotes/origin/main
32ac505 refs/original/refs/remotes/origin/rota
1464a03 refs/original/refs/tags/v1
dd2a1c6 refs/remotes/origin/HEAD
dd2a1c6 refs/remotes/origin/main
05813a6 refs/remotes/origin/rota
42a4179 refs/tags/v1

$ git -C two rev-parse main
dd2a1c6f4c12558bc000fe6ce3325f0c2dcd49e0

$ git -C two rev-parse "v1^{commit}"; git -C yard rev-parse "v1^{commit}"
1464a03d757b8d6b2f5919158d1596e0d5bbf5b5
1464a03d757b8d6b2f5919158d1596e0d5bbf5b5

$ git -C two rev-list --objects --all | grep "data/big.bin" | wc -l
1

$ git -C two count-objects -vH | grep -E "^(in-pack|size-pack)"
in-pack: 60
size-pack: 202.41 KiB
```

Now the same job with the tool Git ships. The first thing it does is warn you off itself: a glut of gotchas generating mangled history rewrites, hit Ctrl-C to abort, use filter-repo instead, read the manual page, and here is the variable that silences this message. Then it waits, and proceeds.

The rewrite itself works — `main` ends up at `dd2a1c6f4c12558bc000fe6ce3325f0c2dcd49e0`, which is bit for bit the commit filter-repo produced. The two tools agree about the answer. They disagree about everything around it.

Count the refs afterwards: nine, where the clone started with four. `refs/original/` holds four backup refs pointing at the pre-rewrite history, which is filter-branch's undo mechanism and also the reason nothing is reclaimed. The remote-tracking refs under `refs/remotes/origin/` were rewritten in place, which means this clone now disagrees with the repository it was cloned from while still claiming to track it — a remote-tracking ref is supposed to be a record of what the remote said, as [[refs-and-storage]] sets out, and this one is now a record of what filter-branch said. And `refs/tags/v1` is unchanged: filter-branch rewrote the commit the tag points at but not the tag, and said so twice — you said to rewrite tagged commits, but not the corresponding tag; perhaps use `--tag-name-filter cat`.

So `v1` still resolves to `1464a03d757b8d6b2f5919158d1596e0d5bbf5b5`, the same commit it resolves to in the original repository. `data/big.bin` is still reachable, and the pack is still 202.41 KiB. The rewrite happened; nothing was removed.

## The cleanup that does not finish the job

```console runnable
$ git -C two for-each-ref --format="%(refname)" refs/original | xargs -n1 git -C two update-ref -d; print "status $?"
status 0

$ git -C two reflog expire --expire=now --all; git -C two gc -q --prune=now; print "status $?"
status 0

$ git -C two for-each-ref --format="%(objectname:short) %(refname)"
dd2a1c6 refs/heads/main
dd2a1c6 refs/remotes/origin/HEAD
dd2a1c6 refs/remotes/origin/main
05813a6 refs/remotes/origin/rota
42a4179 refs/tags/v1

$ git -C two rev-list --objects --all | grep "data/big.bin" | wc -l
1

$ git -C two count-objects -vH | grep -E "^(in-pack|size-pack)"
in-pack: 68
size-pack: 203.72 KiB

$ git -C two rev-list --objects --branches --remotes | grep "data/big.bin" | wc -l
0

$ git -C two rev-list --objects v1 | grep "data/big.bin" | wc -l
1

$ FILTER_BRANCH_SQUELCH_WARNING=1 git -C two filter-branch -f --msg-filter cat -- main 2>&1 | head -3
Rewrite dd2a1c6f4c12558bc000fe6ce3325f0c2dcd49e0 (13/13) (0 seconds passed, remaining 0 predicted)
WARNING: Ref 'refs/heads/main' is unchanged
```

This is the dance the filter-branch manual sends you on after a rewrite: delete the backup refs, expire every reflog, and garbage-collect with `--prune=now`. Three commands, each of which throws away a safety net — the reflog expiry in particular is the one [[maintenance-and-integrity]] treats as a last resort — and if you have mistyped the filter you find out now.

Afterwards the backup refs are gone — and the capture file is still reachable, and the pack has grown to 203.72 KiB. Growing is not a mistake in the counting: repacking an object graph with different reachability can produce different deltas, as [[packs-and-performance]] explains, and the old objects are still in it.

The last two commands say who is holding on. Walk the branches and the remote-tracking refs and `data/big.bin` appears zero times; walk `v1` and it appears once. One unrewritten tag, pointing at one pre-rewrite commit, keeps the entire old history — and the 200 KB blob inside it — alive. The cleanup was not wrong, it was incomplete, and nothing in the output of the rewrite told you which piece you were missing except two warning lines you had to notice among sixteen progress lines.

The final command shows the squelch variable working: `FILTER_BRANCH_SQUELCH_WARNING=1` removes the banner and the pause. Use it in a script, if you have decided to use filter-branch in a script, so the thing that stops you reading the output is not a wall of text you have already read. It silences the warning, not the hazards.

## What the manual says

```console runnable
$ MANWIDTH=78 git help filter-branch 2>/dev/null | col -bx | sed -n "/^WARNING/,+12p"
WARNING
       git filter-branch has a plethora of pitfalls that can produce
       non-obvious manglings of the intended history rewrite (and can leave
       you with little time to investigate such problems since it has such
       abysmal performance). These safety and performance issues cannot be
       backward compatibly fixed and as such, its use is not recommended.
       Please use an alternative history filtering tool such as git
       filter-repo[1]. If you still need to use git filter-branch, please
       carefully read the section called "SAFETY" (and the section called
       "PERFORMANCE") to learn about the land mines of filter-branch, and
       then vigilantly avoid as many of the hazards listed there as
       reasonably possible.


$ MANWIDTH=78 git help filter-branch 2>/dev/null | col -bx | sed -n "/^       The git filter-repo\[1\] tool is an alternative/,+12p"
       The git filter-repo[1] tool is an alternative to git-filter-branch
       which does not suffer from these performance problems or the safety
       problems (mentioned below). For those with existing tooling which
       relies upon git-filter-branch, git filter-repo also provides
       filter-lamely[2], a drop-in git-filter-branch replacement (with a few
       caveats). While filter-lamely suffers from all the same safety issues
       as git-filter-branch, it at least ameliorates the performance issues a
       little.

SAFETY
       git-filter-branch is riddled with gotchas resulting in various ways to
       easily corrupt repos or end up with a mess worse than what you started
       with:

$ MANWIDTH=78 git help filter-branch 2>/dev/null | col -bx | sed -n "/^       o   Someone can have a set of/,+13p"
       o   Someone can have a set of "working and tested filters" which they
           document or provide to a coworker, who then runs them on a
           different OS where the same commands are not working/tested (some
           examples in the git-filter-branch manpage are also affected by
           this). BSD vs. GNU userland differences can really bite. If lucky,
           error messages are spewed. But just as likely, the commands either
           don't do the filtering requested, or silently corrupt by making
           some unwanted change. The unwanted change may only affect a few
           commits, so it's not necessarily obvious either. (The fact that
           problems won't necessarily be obvious means they are likely to go
           unnoticed until the rewritten history is in use for quite a while,
           at which point it's really hard to justify another flag-day for
           another rewrite.)


$ MANWIDTH=78 git help filter-branch 2>/dev/null | col -bx | sed -n "/^       o   Filenames with spaces/,+9p"
       o   Filenames with spaces are often mishandled by shell snippets since
           they cause problems for shell pipelines. Not everyone is familiar
           with find -print0, xargs -0, git-ls-files -z, etc. Even people who
           are familiar with these may assume such flags are not relevant
           because someone else renamed any such files in their repo back
           before the person doing the filtering joined the project. And
           often, even those familiar with handling arguments with spaces may
           not do so just because they aren't in the mindset of thinking
           about everything that could possibly go wrong.


$ MANWIDTH=78 git help filter-branch 2>/dev/null | col -bx | sed -n "/^PERFORMANCE/,+14p"
PERFORMANCE
       The performance of git-filter-branch is glacially slow; its design
       makes it impossible for a backward-compatible implementation to ever
       be fast:

       o   In editing files, git-filter-branch by design checks out each and
           every commit as it existed in the original repo. If your repo has
           10^5 files and 10^5 commits, but each commit only modifies five
           files, then git-filter-branch will make you do 10^10
           modifications, despite only having (at most) 5*10^5 unique blobs.

       o   If you try and cheat and try to make git-filter-branch only work
           on files modified in a commit, then two things happen

           o   you run into problems with deletions whenever the user is

$ MANWIDTH=78 git help filter-repo 2>/dev/null | col -bx | sed -n "/^DESCRIPTION/,+12p"
DESCRIPTION
       Rapidly rewrite entire repository history using user-specified
       filters. This is a destructive operation which should not be used
       lightly; it writes new commits, trees, tags, and blobs corresponding
       to (but filtered from) the original objects in the repository, then
       deletes the original history and leaves only the new. See the section
       called "DISCUSSION" for more details on the ramifications of using
       this tool. Several different types of history rewrites are possible;
       examples include (but are not limited to):

       o   stripping large files (or large directories or large extensions)

       o   stripping unwanted files by path
```

Four passages from the pages installed on this machine.

The `WARNING` section at the top of `git help filter-branch` is unusually blunt for Git documentation: a plethora of pitfalls, non-obvious manglings, abysmal performance, safety and performance issues that cannot be backward compatibly fixed, use is not recommended. It then names filter-repo and tells you to read SAFETY and PERFORMANCE before going ahead anyway.

The paragraph in SAFETY repeats the recommendation and mentions `filter-lamely`, a drop-in replacement built on filter-repo for people with existing filter-branch tooling — faster, and with the same safety problems, because the safety problems are in the shape of the interface rather than in the implementation.

The two bullets that follow are the reason. A filter is a shell snippet, so it inherits every way a shell snippet can be wrong: filters tested on one operating system silently doing something different on another where the userland commands differ, and filenames with spaces breaking pipelines written by people who did not think about `find -print0` or `git ls-files -z`. Both failures are quiet. You get a rewritten history that is subtly wrong, and you usually find out long after everyone has re-cloned.

`PERFORMANCE` explains the slowness structurally rather than as an implementation detail: filter-branch checks out every commit as it existed, so a repository with 10^5 files and 10^5 commits costs 10^10 modifications even if each commit touched five files. That is why the warning calls the performance abysmal rather than merely poor, and why the two problems are related — a rewrite that takes a weekend is a rewrite you cannot afford to check carefully and run again.

The filter-repo manual's own `DESCRIPTION` is equally plain about what it is: a destructive operation that should not be used lightly, which writes new objects corresponding to the old ones and then deletes the original history. The difference is not that one tool is safe and the other is dangerous. Both rewrite history. One of them makes the dangerous parts explicit, refuses to run where recovery would be impossible, and leaves a map.

The next lesson uses filter-repo properly: extracting a subdirectory into its own project, inverting a path selection, renaming paths across the whole history, and correcting `pm@old.invalid` with a mailmap.

```task
id: frb-analyze-the-clone
title: Measure the problem before touching it
goal: |
  `~/lab/migration-and-history-repair/report` holds `yard`, a repository whose pack is far larger than its content.

  Clone it into `work` in the lab directory and run filter-repo's read-only analysis there. Then write three files in the lab directory:

  - `top.txt`: the path on the first data line of the all-paths report, the path and nothing else;
  - `deleted.txt`: the path from every data line of the deleted-paths report, in the order the report lists them, one per line;
  - `reports.txt`: the number of files the analysis wrote.

  Leave `work` in place for the last check.
hints:
  - 'The analysis mode is `git filter-repo --analyze`, and it writes under `.git/filter-repo/analysis` in the repository it is run in.'
  - 'Each report starts with a title line and a format line; the data begins on the third line.'
  - 'The path is the last field on a data line, which `awk` can print without you counting the columns.'
  - 'Count the files with `ls` and `wc -l`, not by reading the directory listing yourself.'
checks:
  - name: The capture file is the biggest thing in the history
    run: "cd /home/learner/lab/migration-and-history-repair/report && cat top.txt"
    expect: "data/big.bin"
  - name: Both deleted paths are reported, biggest first
    run: "cd /home/learner/lab/migration-and-history-repair/report && cat deleted.txt | xargs"
    expect: "data/big.bin logs/run.log"
  - name: The analysis wrote its nine reports
    run: "cd /home/learner/lab/migration-and-history-repair/report && cat reports.txt"
    expect: "9"
  - name: And counted the whole history
    run: "cd /home/learner/lab/migration-and-history-repair/report && grep \"Number of commits\" work/.git/filter-repo/analysis/README | xargs"
    expect: "Number of commits: 16"
setup: |
  ANALYZE_DIR=/home/learner/lab/migration-and-history-repair/report
  @include shared/analyze-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/report
  git clone -q yard work
  git -C work filter-repo --analyze
  sed -n '3p' work/.git/filter-repo/analysis/path-all-sizes.txt | awk '{print $NF}' > top.txt
  sed -n '3,$p' work/.git/filter-repo/analysis/path-deleted-sizes.txt | awk '{print $NF}' > deleted.txt
  ls work/.git/filter-repo/analysis | wc -l > reports.txt
```

```task
id: frb-refuse-outside-a-clone
title: Watch it refuse, then give it what it wants
goal: |
  `~/lab/migration-and-history-repair/guard` holds the same repository.

  First ask filter-repo to remove `data/big.bin` from `yard` itself, catching its complaint in `err.txt`, and write two files in the lab directory:

  - `status.txt`: the exit status of that attempt;
  - `why.txt`: the line of the complaint that says what filter-repo expected to find, with no leading spaces.

  Then do the job properly: clone `yard` into `work` and remove the same path there. Write one more file:

  - `refs.txt`: the full name of every ref the rewritten clone has, one per line.

  Leave `work` in place for the last check.
hints:
  - 'The path filters are `--path` to select a path and `--invert-paths` to keep everything except what was selected.'
  - 'Record `$?` on the line straight after the failing command, before anything else runs.'
  - 'The complaint goes to the error stream; `grep` the word `expected` out of the file you caught it in, and `xargs` will strip the indentation for you.'
  - 'A rewritten clone keeps no remote, which is worth checking once you have the refs.'
checks:
  - name: It refused to rewrite a repository that is not a clone
    run: "cd /home/learner/lab/migration-and-history-repair/guard && cat status.txt"
    expect: "1"
  - name: And said what it was looking for
    run: "cd /home/learner/lab/migration-and-history-repair/guard && cat why.txt"
    expect: "(expected one remote, origin)"
  - name: In the clone it rewrote both branches and the tag
    run: "cd /home/learner/lab/migration-and-history-repair/guard && cat refs.txt | xargs"
    expect: "refs/heads/main refs/heads/rota refs/tags/v1"
  - name: And removed the remote it came from
    run: "cd /home/learner/lab/migration-and-history-repair/guard/work && git remote | wc -l"
    expect: "0"
setup: |
  ANALYZE_DIR=/home/learner/lab/migration-and-history-repair/guard
  @include shared/analyze-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/guard
  git -C yard filter-repo --invert-paths --path data/big.bin 2> err.txt
  printf '%s\n' "$?" > status.txt
  grep expected err.txt | xargs > why.txt
  git clone -q yard work
  git -C work filter-repo --invert-paths --path data/big.bin
  git -C work for-each-ref --format='%(refname)' > refs.txt
```

```task
id: frb-what-filter-branch-leaves
title: Inventory what filter-branch leaves behind
goal: |
  `~/lab/migration-and-history-repair/swap` holds the same repository. Clone it into `two` and remove `data/big.bin` from every ref with `git filter-branch`, using an index filter rather than a tree filter, pruning commits the filter makes empty, and setting the variable that silences the warning banner so the run does not pause.

  Then write three files in the lab directory, describing what the rewrite left:

  - `original.txt`: the number of refs under `refs/original`;
  - `pinned.txt`: the full object id of the commit `v1` points at afterwards;
  - `blob.txt`: how many entries for `data/big.bin` the whole object walk still finds.

  Leave `two` in place for the last check.
hints:
  - 'The index filter is `git rm --cached --ignore-unmatch <path>`, and `--ignore-unmatch` is what stops it failing on the commits where the path does not exist yet.'
  - 'Put `-- --all` at the end so every ref is rewritten, and set `FILTER_BRANCH_SQUELCH_WARNING=1` for the command.'
  - '`git for-each-ref refs/original` lists only the backup refs; count the lines.'
  - '`git rev-list --objects --all` prints an object id and a path for every object; pipe it through `grep` and count the lines rather than asking `grep` for a count, so that no match still prints a zero.'
checks:
  - name: Four backup refs were left behind
    run: "cd /home/learner/lab/migration-and-history-repair/swap && cat original.txt"
    expect: "4"
  - name: The tag still points at a pre-rewrite commit
    run: "cd /home/learner/lab/migration-and-history-repair/swap && cat pinned.txt"
    expect: "1464a03d757b8d6b2f5919158d1596e0d5bbf5b5"
  - name: So the capture file is still reachable
    run: "cd /home/learner/lab/migration-and-history-repair/swap && cat blob.txt"
    expect: "1"
  - name: Even though the branch itself was rewritten
    run: "cd /home/learner/lab/migration-and-history-repair/swap && git -C two rev-parse main"
    expect: "dd2a1c6f4c12558bc000fe6ce3325f0c2dcd49e0"
setup: |
  ANALYZE_DIR=/home/learner/lab/migration-and-history-repair/swap
  @include shared/analyze-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/swap
  git clone -q yard two
  FILTER_BRANCH_SQUELCH_WARNING=1 git -C two filter-branch --index-filter 'git rm -q --cached --ignore-unmatch data/big.bin' --prune-empty -- --all
  git -C two for-each-ref refs/original | wc -l > original.txt
  git -C two rev-parse "v1^{commit}" > pinned.txt
  git -C two rev-list --objects --all | grep data/big.bin | wc -l > blob.txt
```

```task
id: frb-finish-the-job
title: Finish the job with filter-repo
goal: |
  `~/lab/migration-and-history-repair/stale` holds the same repository. Clone it into `work` and remove `data/big.bin` with filter-repo, then show that this time nothing was left pinning the old history.

  Write three files in the lab directory:

  - `gone.txt`: how many entries for `data/big.bin` the whole object walk finds in the rewritten clone;
  - `moved.txt`: the single word `moved` if `v1` points at a different commit than it does in `yard`, or `same` if it points at the same one;
  - `maps.txt`: the ref named on each line of filter-repo's ref map, one per line, in the order the map lists them.

  Leave `work` in place for the last check.
hints:
  - 'The ref map is `.git/filter-repo/ref-map`; its first line is a header and the ref is the third field on the lines after it.'
  - 'Resolve a tag to the commit it names with `git rev-parse "v1^{commit}"` in each repository, and compare the two strings with an `if`.'
  - 'Count with a pipeline that ends in `wc -l`, so that finding nothing prints a zero rather than failing.'
  - 'An annotated tag whose commit was rewritten has to become a new tag object, which is why its own object id changes too.'
checks:
  - name: The capture file is gone from the history
    run: "cd /home/learner/lab/migration-and-history-repair/stale && cat gone.txt"
    expect: "0"
  - name: The tag was rewritten with the commit it names
    run: "cd /home/learner/lab/migration-and-history-repair/stale && cat moved.txt"
    expect: "moved"
  - name: And the map records all three refs
    run: "cd /home/learner/lab/migration-and-history-repair/stale && cat maps.txt | xargs"
    expect: "refs/heads/main refs/heads/rota refs/tags/v1"
  - name: The tag is still an annotated tag
    run: "cd /home/learner/lab/migration-and-history-repair/stale && git -C work cat-file -t v1"
    expect: "tag"
setup: |
  ANALYZE_DIR=/home/learner/lab/migration-and-history-repair/stale
  @include shared/analyze-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/stale
  git clone -q yard work
  git -C work filter-repo --invert-paths --path data/big.bin
  git -C work rev-list --objects --all | grep data/big.bin | wc -l > gone.txt
  if [ "$(git -C work rev-parse "v1^{commit}")" = "$(git -C yard rev-parse "v1^{commit}")" ]; then
    printf 'same\n' > moved.txt
  else
    printf 'moved\n' > moved.txt
  fi
  sed -n '2,$p' work/.git/filter-repo/ref-map | awk '{print $3}' > maps.txt
```

```quiz
id: frb-why-a-fresh-clone
question: "`git filter-repo` refuses to rewrite the repository it is run in unless that repository is a fresh clone. What is the refusal actually protecting?"
options:
  - id: a
    text: "The old history: a rewrite writes new objects and deletes the originals, so the only reliable undo is the repository the clone came from, which still exists untouched"
    correct: true
  - id: b
    text: "The remote: without the check a rewrite would push its new history to `origin` automatically"
  - id: c
    text: "Performance: filter-repo needs a freshly packed repository to run at the speed it advertises, and refuses rather than run slowly"
  - id: d
    text: "The index: a rewrite cannot run while a working tree has uncommitted changes, and a fresh clone is the simplest way to guarantee there are none"
explanation: |
  The check is about recovery. A rewrite in place destroys the original objects, and the usual safety nets — the reflog, the stash, other worktrees, a second remote — are either destroyed with them or are exactly what makes a repository not a fresh clone. By insisting on a clone, filter-repo guarantees there is an untouched copy to compare against and to start over from. It also removes the `origin` remote afterwards, which is the opposite of pushing automatically: republication is a separate, deliberate step. `--force` overrides the check and is reasonable only in a repository you made minutes ago for this purpose.
```

```quiz
id: frb-the-tag-that-pins
question: "After `git filter-branch`, deleting every ref under `refs/original`, expiring all reflogs and running `git gc --prune=now`, `data/big.bin` is still reachable and the pack has not shrunk. Why?"
options:
  - id: a
    text: "The annotated tag was not rewritten, so it still points at a pre-rewrite commit, and that commit's ancestry keeps every old object reachable"
    correct: true
  - id: b
    text: "`git gc` never removes blobs that were ever part of a pack, only loose objects"
  - id: c
    text: "The index filter removed the path from the trees but left the blob attached to the commits themselves, where no cleanup can reach it"
  - id: d
    text: "Reflog expiry does not apply to remote-tracking refs, and the clone's `origin/main` still holds the old history"
explanation: |
  Garbage collection removes what nothing points at, and something still points at the old history: `refs/tags/v1`. filter-branch rewrote the commit the tag names but not the tag object, which it warns about in two lines buried among the progress output and which `--tag-name-filter cat` would have fixed. One unrewritten ref is enough to keep an entire ancestry — and every blob in it — alive. Walking `--branches --remotes` finds the capture file zero times while walking `v1` finds it once, which is how you locate the ref that is holding on.
```

```quiz
id: frb-reading-the-analysis
question: "`path-all-sizes.txt` reports `data/big.bin` at 200000 unpacked and 200074 packed, deleted 2026-05-19. What do those numbers promise about a rewrite that removes the path?"
options:
  - id: a
    text: "Nothing exact: they describe the accumulated size of every version of that path under the current packing, and the report's own caveats explain that removing one blob can change how others are stored"
    correct: true
  - id: b
    text: "That the repository will shrink by exactly 200074 bytes, which is why the packed figure is given separately"
  - id: c
    text: "That the path is currently in the working tree at 200000 bytes and would be deleted from it"
  - id: d
    text: "That the blob is stored uncompressed, since the packed figure is larger than the unpacked one"
explanation: |
  The report ranks candidates; it does not forecast. Packed size is what the current packing happens to produce, and this blob is a chain of digests that does not compress, which is why its packed figure is slightly larger than its contents. Deleting a blob can make another blob that was stored as a delta against it bigger, and de-duplication means the sum of the packed sizes can exceed the repository. The date column is the useful part for choosing: `<present>` means the path is still at some tip, and a date means nothing refers to it any more, which makes it the cheapest kind of thing to remove.
```

```quiz
id: frb-why-filter-branch-is-slow
question: "The manual calls filter-branch's performance glacially slow and says a backward-compatible implementation can never be fast. What is the structural reason, and why does the manual treat it as a safety problem too?"
options:
  - id: a
    text: "It checks out every commit as it existed, so the cost scales with commits times files rather than with the blobs that actually differ — and a rewrite that takes days is one nobody can afford to verify carefully and run again"
    correct: true
  - id: b
    text: "It is written in shell, and rewriting it in C would make it as fast as filter-repo without changing its interface"
  - id: c
    text: "It recompresses the pack after every commit, which is unavoidable because the commits must be written in order"
  - id: d
    text: "It is slow only with tree filters; an index filter is as fast as filter-repo and carries none of the hazards"
explanation: |
  The manual's own example is 10^5 files and 10^5 commits producing 10^10 modifications even when each commit touched five files. The interface is the cause — a filter is a shell snippet applied to a checked-out tree — so no reimplementation that keeps the interface can avoid the cost. An index filter avoids the checkout and is much faster, which is why this lesson used one, but it is still a shell snippet with all the quoting and portability hazards the SAFETY section lists. The two problems compound: when a rewrite takes a weekend, a mistake discovered afterwards is one almost nobody repeats the work to fix.
```
