---
id: replace-objects-and-grafts
title: "Replace objects and grafted ancestry"
summary: "A repository with two unconnected histories and one commit whose message is `wip`. This lesson fixes both without rewriting anything: a replacement commit built by hand with `git hash-object`, a `git replace --graft` that joins the old history to the new one, `git --no-replace-objects` to see the truth underneath, the deprecated grafts file converted away, the refspec that shares replace refs, and the two endings — bake them in with filter-repo, or take them off with `git replace -d`."
minutes: 115
objectives:
  - "Build a replacement commit object with `git cat-file` and `git hash-object`, and install it with `git replace`"
  - "Read the `refs/replace/<replaced-oid>` ref, and say what its name and its value mean"
  - "Explain why the object `git cat-file` hands back no longer hashes to the name you asked for"
  - "See the real objects with `git --no-replace-objects` and `GIT_NO_REPLACE_OBJECTS`"
  - "Join two unconnected histories with `git replace --graft`, and show that ancestry queries follow the join"
  - "Convert a deprecated `.git/info/grafts` file with `git replace --convert-graft-file`"
  - "Share replace refs deliberately with an explicit refspec, and know they are not fetched by default"
  - "Make an overlay permanent with `git filter-repo --replace-refs`, or remove it with `git replace -d`"
sources:
  - title: "git-replace(1)"
    url: https://git-scm.com/docs/git-replace
  - title: "git-filter-repo(1)"
    url: https://htmlpreview.github.io/?https://github.com/newren/git-filter-repo/blob/docs/html/git-filter-repo.html
  - title: "git-hash-object(1)"
    url: https://git-scm.com/docs/git-hash-object
  - title: "git-merge-base(1)"
    url: https://git-scm.com/docs/git-merge-base
resources:
  - title: "git-cat-file(1)"
    url: https://git-scm.com/docs/git-cat-file
    kind: reference
    note: "The reader that honours replacements, and the `--no-replace-objects` form that does not."
  - title: "git-fsck(1)"
    url: https://git-scm.com/docs/git-fsck
    kind: reference
    note: "Why a replacement object is not dangling, and what fsck would say if the overlay were broken."
  - title: "gitrevisions(7)"
    url: https://git-scm.com/docs/gitrevisions
    kind: reference
    note: "The notation that makes `main~3` and `v1^{commit}` mean what they mean, which a graft quietly changes."
---

## Two histories that do not meet

```console runnable
$ ls
srv.git
yard

$ cd yard; git log --oneline --all
25a3bb2 document the tools
31046e8 round to the nearest metre
2947a5c wip
45f48c3 a fresh start
954111c a report tool
cf99a64 measure in metres
5bb3d92 the first yardstick

$ git rev-list --max-parents=0 --all
45f48c36c5c8eafe77b2c7a13a06b1c256e35f69
5bb3d928e6855d5024d0c598312f4aabed9011de

$ git log --oneline main
25a3bb2 document the tools
31046e8 round to the nearest metre
2947a5c wip
45f48c3 a fresh start

$ git log --oneline legacy
954111c a report tool
cf99a64 measure in metres
5bb3d92 the first yardstick

$ git merge-base main legacy; print "status $?"
status 1

$ git show --stat --oneline main~3 | head -5
45f48c3 a fresh start
 README.md        | 3 +++
 tools/measure.sh | 1 +
 2 files changed, 4 insertions(+)
```

Seven commits in one repository and no path between them. `legacy` holds the three commits of the original yardstick project, `main` holds the four of the rewrite, and `git rev-list --max-parents=0 --all` finds two root commits — one per history. `git merge-base main legacy` says nothing and exits 1: there is no common ancestor to name.

This is what a repository looks like after somebody imported an old project beside a new one, or after an import tool stopped halfway, or after a `--orphan` branch was started and never joined up. The work is all here. The ancestry that would let `git log main` show it is not.

One commit also went in with the message `wip`. It is the commit that added the report tool, and no amount of good intentions will make `git log` say so.

Both of those can be fixed in the history, at the price of new object ids for everything downstream and a re-clone for everybody, which is what the rest of this module has been about. This lesson fixes them without rewriting a single commit.

## Changing a message without changing a commit

```console runnable
$ O=$(git rev-parse main~2); print $O
2947a5c65f85e4c62b7827995a916753d34a25e0

$ git cat-file -p $O
tree 982a2034e739fc471a97fb67043fdb1ba470f734
parent 45f48c36c5c8eafe77b2c7a13a06b1c256e35f69
author P Mehra <pm@example.invalid> 1767690000 +0000
committer P Mehra <pm@example.invalid> 1767690000 +0000

wip

$ N=$(git cat-file -p $O | sed "s/^wip$/parse the manifest/" | git hash-object -t commit -w --stdin); print $N
48a65679078d9ea70f3cd13fc2fe2ac431f1716a

$ git replace $O $N; print "status $?"
status 0

$ git log --oneline main
25a3bb2 document the tools
31046e8 round to the nearest metre
2947a5c parse the manifest
45f48c3 a fresh start

$ git --no-replace-objects log --oneline main
25a3bb2 document the tools
31046e8 round to the nearest metre
2947a5c wip
45f48c3 a fresh start
```

A commit object is a short piece of text: a tree, its parents, the author and committer lines, a blank line, and the message. `git cat-file -p` prints exactly that, and nothing stops you from printing it, changing one line, and writing the result back into the object store with `git hash-object -t commit -w --stdin`. What comes back is a new commit — `48a6567` — with the same tree, the same parent and the same timestamps as `2947a5c`, differing only in its message. Nothing references it yet.

`git replace <object> <replacement>` is what wires it in. After that, `git log --oneline main` reads `2947a5c parse the manifest`: the abbreviated id of the commit that is *in* the history, next to the message of the commit that replaced it. Git walked the history, found the child's parent pointer naming `2947a5c`, asked the object store for that id, and the object store handed back `48a6567`'s content instead.

`git --no-replace-objects log` shows what is really stored — `2947a5c wip` — and the option goes immediately after `git`, before the subcommand, because it changes how the object layer behaves rather than what the subcommand does.

Nothing was rewritten. The commit that named `2947a5c` as its parent still names it. Every id in the history is the id it always was, so nobody has to re-clone and no branch moved. What changed is what this repository shows when it reads that one object.

## The ref, and what it does to the object store

```console runnable
$ git replace -l
2947a5c65f85e4c62b7827995a916753d34a25e0

$ git replace -l --format=long
2947a5c65f85e4c62b7827995a916753d34a25e0 (commit) -> 48a65679078d9ea70f3cd13fc2fe2ac431f1716a (commit)

$ git for-each-ref refs/replace
48a65679078d9ea70f3cd13fc2fe2ac431f1716a commit	refs/replace/2947a5c65f85e4c62b7827995a916753d34a25e0

$ git cat-file -p $O | tail -2

parse the manifest

$ git --no-replace-objects cat-file -p $O | tail -2

wip

$ git cat-file -p $O | git hash-object -t commit --stdin
48a65679078d9ea70f3cd13fc2fe2ac431f1716a

$ git log --format="%h %s" -1 $O; GIT_NO_REPLACE_OBJECTS=1 git log --format="%h %s" -1 $O
2947a5c parse the manifest
2947a5c wip

$ git fsck | wc -l
0
```

The overlay is a ref, which is why it survives a restart, shows up in `git for-each-ref` and can be pushed. Its **name** is the full object id of the thing being replaced, under `refs/replace/`, and its **value** is the object id of the replacement. That is the entire mechanism, and [[refs-and-storage]] is where that namespace sits among the others.

`git replace -l` lists the replaced ids; `--format=long` prints the pair with both types, which is the form worth remembering when you have more than one.

Then the line that explains why people are nervous about this feature: ask `git cat-file -p` for `2947a5c`, pipe what it hands you into `git hash-object`, and the answer is `48a6567`. The object you got back does not hash to the name you asked for. Everything in [[git-internals]] rests on content addressing, and inside a repository with a replace ref that correspondence is deliberately broken — for every command, by default, until you pass `--no-replace-objects` or set `GIT_NO_REPLACE_OBJECTS`. The same two commands with and without the variable print the same abbreviated id and two different subjects.

So `git fsck` has nothing to say — zero lines. The repository is not corrupt and nothing is dangling: the replacement commit is reachable from a real ref, the original object is still there and still intact, and both hash correctly to their own names. The dishonesty is only in the lookup.

## Joining the two histories with a graft

```console runnable
$ R=$(git rev-parse main~3); print $R
45f48c36c5c8eafe77b2c7a13a06b1c256e35f69

$ git replace --graft $R legacy; print "status $?"
status 0

$ git log --oneline main
25a3bb2 document the tools
31046e8 round to the nearest metre
2947a5c parse the manifest
45f48c3 a fresh start
954111c a report tool
cf99a64 measure in metres
5bb3d92 the first yardstick

$ git log --oneline main | wc -l; git --no-replace-objects log --oneline main | wc -l
7
4

$ git cat-file -p refs/replace/$R | head -3
tree 25a204918b272d683db0e86af757ae1f77caa8ae
parent 954111c505e45aaa2368b6c35eca3579b43d39c1
author J Lerner <jl@example.invalid> 1767603600 +0000

$ git --no-replace-objects cat-file -p $R | head -3
tree 25a204918b272d683db0e86af757ae1f77caa8ae
author J Lerner <jl@example.invalid> 1767603600 +0000
committer J Lerner <jl@example.invalid> 1767603600 +0000

$ git replace $R main; print "status $?"
error: replace ref 'refs/replace/45f48c36c5c8eafe77b2c7a13a06b1c256e35f69' already exists
status 255

$ git merge-base main legacy
954111c505e45aaa2368b6c35eca3579b43d39c1
```

`git replace --graft <commit> <parent>...` builds the replacement for you: a new commit with the same content as `main`'s root but with the parents you named instead of its own. The root had no parents at all; the replacement has one, `954111c`, the tip of `legacy`.

Now `git log --oneline main` walks all seven commits, oldest first the original yardstick, and `git --no-replace-objects log` still walks four. Compare the two objects and the whole trick is visible: the replacement has a `parent` line, the real root does not.

The second `git replace` on the same object is refused — `replace ref ... already exists` — because the manual says that unless `-f` is given the replace reference must not yet exist. One replaced object has at most one replacement, and changing your mind means `-f` or a `-d` first.

The last command is the one that shows this is more than a display trick. `git merge-base main legacy` failed at the start of this lesson; now it answers `954111c`. Every ancestry computation goes through the same object reader: `log`, `merge-base`, `blame`, `bisect`, `describe`, `rev-list --count`. A graft is a real answer to "what is this commit's parent", which is exactly what makes it useful for an import join and exactly what makes it dangerous to forget about. Note too that `rev-list --all` counts the replacement objects themselves, because `refs/replace/*` are refs: a repository with two of them answers nine for a seven-commit history.

## The file this replaced

```console runnable
$ cd ..; git clone -q yard g2; cd g2; git log --oneline | wc -l
4

$ printf "%s %s\n" $(git rev-parse main~3) $(git rev-parse origin/legacy) > .git/info/grafts; cat .git/info/grafts
45f48c36c5c8eafe77b2c7a13a06b1c256e35f69 954111c505e45aaa2368b6c35eca3579b43d39c1

$ git log --oneline | wc -l
hint: Support for <GIT_DIR>/info/grafts is deprecated
hint: and will be removed in a future Git version.
hint:
hint: Please use "git replace --convert-graft-file"
hint: to convert the grafts into replace refs.
hint:
hint: Turn this message off by running
hint: "git config set advice.graftFileDeprecated false"
7

$ git replace --convert-graft-file; print "status $?"
status 0

$ ls .git/info
exclude

$ git replace -l
45f48c36c5c8eafe77b2c7a13a06b1c256e35f69

$ git log --oneline | wc -l
7
```

Before `git replace` existed there was `$GIT_DIR/info/grafts`: one line per commit, the child first and then its invented parents, and Git believed it. The clone here starts at four commits, gets one line in that file, and reports seven — with eight lines of advice about the file being deprecated, printed on every command that reads it.

`git replace --convert-graft-file` does the conversion in one step: a graft commit per entry, a replace ref per graft commit, and the file deleted on success, leaving only `exclude` in `.git/info`. The view is the same seven commits, and the advice is gone.

The grafts file deserved its deprecation. It was invisible to `git ls-remote`, impossible to share except by copying a file into somebody's `.git`, unversioned, and silently ignored if you mistyped an id. Replace refs are ordinary refs: they can be listed, fetched, pushed and deleted with the commands you already use. If you meet a repository with an `info/grafts` file, convert it and do not write a new one.

## Nobody else can see any of it

```console runnable
$ cd ..; git clone -q yard fresh; git -C fresh log --oneline | wc -l; git -C fresh replace -l | wc -l
4
0

$ git ls-remote yard | grep replace
48a65679078d9ea70f3cd13fc2fe2ac431f1716a	refs/replace/2947a5c65f85e4c62b7827995a916753d34a25e0
b80dde176eaa58a9be9a1dc81687d6b12ca621f0	refs/replace/45f48c36c5c8eafe77b2c7a13a06b1c256e35f69

$ cd yard; git push origin "refs/replace/*"; print "status $?"
To /home/learner/lab/migration-and-history-repair/graft/srv.git
 * [new reference]   refs/replace/2947a5c65f85e4c62b7827995a916753d34a25e0 -> refs/replace/2947a5c65f85e4c62b7827995a916753d34a25e0
 * [new reference]   refs/replace/45f48c36c5c8eafe77b2c7a13a06b1c256e35f69 -> refs/replace/45f48c36c5c8eafe77b2c7a13a06b1c256e35f69
status 0

$ git ls-remote origin | grep replace
48a65679078d9ea70f3cd13fc2fe2ac431f1716a	refs/replace/2947a5c65f85e4c62b7827995a916753d34a25e0
b80dde176eaa58a9be9a1dc81687d6b12ca621f0	refs/replace/45f48c36c5c8eafe77b2c7a13a06b1c256e35f69

$ git -C ../fresh fetch -q origin "refs/replace/*:refs/replace/*"; git -C ../fresh log --oneline | wc -l
7

$ git -C ../fresh config set --append remote.origin.fetch "+refs/replace/*:refs/replace/*"; git -C ../fresh config get --all remote.origin.fetch
+refs/heads/*:refs/remotes/origin/*
+refs/replace/*:refs/replace/*
```

A fresh clone of the same repository sees four commits and no replace refs. This is the single most important fact about the feature: the default fetch refspec is `+refs/heads/*:refs/remotes/origin/*`, and `refs/replace/*` is not in it. Your colleague's history is unjoined and their `wip` commit still says `wip`.

They are not hidden, though — `git ls-remote` lists them, because they are real refs in a real refs namespace. What is missing is only the default that would bring them along.

Pushing them is one explicit refspec: `git push origin "refs/replace/*"`, and the server reports two new references. Fetching them is the mirror image, `refs/replace/*:refs/replace/*`, after which that clone also walks seven commits. Appending `+refs/replace/*:refs/replace/*` to `remote.origin.fetch` makes it automatic for that clone from then on — `config set --append` adds a second value rather than overwriting the first, and `config get --all` shows both. [[remotes-and-collaboration]] is where refspecs are taken apart in detail.

Decide deliberately which of those you want. A join everyone should see — the imported history of a project, as here — belongs on the server with a note in the readme saying how to fetch it. A private overlay for one afternoon's archaeology belongs nowhere but your own clone, and pushing it would change what every colleague's `git log` says without changing a single commit, which is a confusing thing to do to somebody.

## Making it permanent, or taking it off

```console runnable
$ cd ..; git clone -q yard bake; git -C bake fetch -q origin "refs/replace/*:refs/replace/*"; git -C bake replace -l
2947a5c65f85e4c62b7827995a916753d34a25e0
45f48c36c5c8eafe77b2c7a13a06b1c256e35f69

$ git -C bake log --oneline | wc -l; git -C bake rev-list --max-parents=0 --all | wc -l
7
1

$ git -C bake filter-repo --replace-refs delete-no-add; print "status $?"
NOTICE: Removing 'origin' remote; see 'Why is my origin removed?'
        in the manual if you want to push back there.
        (was /home/learner/lab/migration-and-history-repair/graft/yard)
Parsed 9 commitsHEAD is now at 7c75cbd document the tools

New history written in 0.05 seconds; now repacking/cleaning...
Repacking your repo and cleaning out old unneeded objects
Completely finished after 0.08 seconds.
status 0

$ git -C bake log --oneline
7c75cbd document the tools
cc369bd round to the nearest metre
ba6a80e parse the manifest
b80dde1 a fresh start
954111c a report tool
cf99a64 measure in metres
5bb3d92 the first yardstick

$ git -C bake replace -l | wc -l; git -C bake rev-list --max-parents=0 --all
0
5bb3d928e6855d5024d0c598312f4aabed9011de

$ cd yard; git replace -l
2947a5c65f85e4c62b7827995a916753d34a25e0
45f48c36c5c8eafe77b2c7a13a06b1c256e35f69

$ git replace -d $O $R; print "status $?"
Deleted replace ref '2947a5c65f85e4c62b7827995a916753d34a25e0'
Deleted replace ref '45f48c36c5c8eafe77b2c7a13a06b1c256e35f69'
status 0

$ git log --oneline main
25a3bb2 document the tools
31046e8 round to the nearest metre
2947a5c wip
45f48c3 a fresh start
```

A clone with both replace refs fetched walks seven commits and finds one root. That is the view you wanted. Making it the history is one filter-repo run: it parses nine commit objects — the seven in the view plus the two replacements, which are reachable through `refs/replace/*` — and writes the joined, re-worded history out for real.

Afterwards there are no replace refs left, which is what `--replace-refs delete-no-add` asked for, and the single root is `5bb3d92`, the original yardstick's first commit. The subject that was `wip` is now `parse the manifest` in the stored object. And every commit from the join onwards has a new id: `b80dde1`, the replacement object the graft created, is now an actual commit in the history, with its own descendants recomputed above it. This is a rewrite like every other rewrite in this module, with the same price — a force-push, and everybody re-clones. The difference is that you got to look at the result first, in a repository you could throw away.

The other ending is `git replace -d`, which takes one or more replaced object ids and deletes their refs. Two deletions, and `git log --oneline main` is back to four commits with `wip` on one of them. Nothing has to be undone because nothing was ever written: the overlay was two refs and two unreferenced commit objects, and the next garbage collection will take the objects away.

That is the whole distinction the objective asks for. A replace ref is a lens: local by default, reversible in one command, free. A rewrite in [[rewriting-history]] is a new history: everybody's problem, permanent, and the only one of the two that a hosting service, a CI job or a colleague's clone will agree with.

## What the manual says

```console runnable
$ MANWIDTH=78 git help replace 2>/dev/null | col -bx | sed -n "/^       Adds a replace reference/,+12p"
       Adds a replace reference in refs/replace/ namespace.

       The name of the replace reference is the SHA-1 of the object that is
       replaced. The content of the replace reference is the SHA-1 of the
       replacement object.

       The replaced object and the replacement object must be of the same
       type. This restriction can be bypassed using -f.

       Unless -f is given, the replace reference must not yet exist.

       There is no other restriction on the replaced and replacement objects.
       Merge commits can be replaced by non-merge commits and vice versa.

$ MANWIDTH=78 git help replace 2>/dev/null | col -bx | sed -n "/^       It is possible to disable the use of replacement references/,+15p"
       It is possible to disable the use of replacement references for any
       command using the --no-replace-objects option just after git.

       For example if commit foo has been replaced by commit bar:

           $ git --no-replace-objects cat-file commit foo

       shows information about commit foo, while:

           $ git cat-file commit foo

       shows information about commit bar.

       The GIT_NO_REPLACE_OBJECTS environment variable can be set to achieve
       the same effect as the --no-replace-objects option.


$ MANWIDTH=78 git help replace 2>/dev/null | col -bx | sed -n "/^       --graft <commit> \[<parent>/,+7p"
       --graft <commit> [<parent>...]
           Create a graft commit. A new commit is created with the same
           content as <commit> except that its parents will be [<parent>...]
           instead of <commit>'s parents. A replacement ref is then created
           to replace <commit> with the newly created commit. Use
           --convert-graft-file to convert a $GIT_DIR/info/grafts file and
           use replace refs instead.


$ MANWIDTH=78 git help replace 2>/dev/null | col -bx | sed -n "/^       --convert-graft-file/,+4p"
       --convert-graft-file
           Creates graft commits for all entries in $GIT_DIR/info/grafts and
           deletes that file upon success. The purpose is to help users with
           transitioning off of the now-deprecated graft file.


$ MANWIDTH=78 git help replace 2>/dev/null | col -bx | sed -n "/^BUGS/,+6p"
BUGS
       Comparing blobs or trees that have been replaced with those that
       replace them will not work properly. And using git reset --hard to go
       back to a replaced commit will move the branch to the replacement
       commit instead of the replaced commit.

       There may be other problems when using git rev-list related to pending

$ MANWIDTH=78 git help filter-repo 2>/dev/null | col -bx | sed -n "/^       --replace-refs {/,+12p"
       --replace-refs {delete-no-add, delete-and-add, update-no-add,
       update-or-add, update-and-add, old-default}
           How to handle replace refs (see git-replace(1)). Replace refs can
           be added during the history rewrite as a way to allow users to
           pass old commit IDs (from before git-filter-repo was run) to git
           commands and have git know how to translate those old commit IDs
           to the new (post-rewrite) commit IDs. Also, replace refs that
           existed before the rewrite can either be deleted or updated. The
           choices to pass to --replace-refs thus need to specify both what
           to do with existing refs and what to do with commit rewrites. Thus
           update-and-add means to update existing replace refs, and for any
           commit rewrite (even if already pointed at by a replace ref) add a
           new refs/replace/ reference to map from the old commit ID to the
```

The description of `git replace` is four short paragraphs and they are the whole model. A replace reference lives in `refs/replace/`. Its name is the object id of what is replaced and its content is the object id of the replacement. The two objects must be the same type unless you force it. Unless `-f` is given the ref must not already exist. And then the sentence that tells you how few rules there are: there is no other restriction on the replaced and replacement objects — merge commits can be replaced by non-merge commits and vice versa.

The `--no-replace-objects` paragraph is worth reading twice, because the manual's own example is the thing people trip over: with a replacement in place, `git cat-file commit foo` shows information about `bar`. The environment variable `GIT_NO_REPLACE_OBJECTS` does the same job, which is what you want in a script that must see the stored history whatever overlays the repository has.

`--graft` is documented exactly as it behaves — same content, different parents, replacement ref created — and points at `--convert-graft-file` for the old file, which creates the graft commits and deletes the file upon success.

Then BUGS, which is short and worth taking seriously: comparing blobs or trees that have been replaced with those that replace them does not work properly, and `git reset --hard` back to a replaced commit moves the branch to the **replacement** instead. An overlay is for reading. Do not build a release, a bisect that writes, or a reset-based workflow on top of one without checking what the command sees.

Finally filter-repo's `--replace-refs`, whose six choices answer two questions at once: what to do with the replace refs that already exist, and whether to add new ones mapping old commit ids to new ones. That second half is a different use of the same mechanism — after a rewrite, replace refs let people paste a pre-rewrite id into a `git` command and still get an answer. It is the kindest thing you can do for colleagues after the kind of rewrite the last three lessons performed, and it is one flag.

That closes this module: analysis and reports, planning, fast-import and fast-export, author and ref maps, filter-repo against filter-branch, path extraction and rewriting, a secret removed and republished, and now the overlay that changes a view without changing a history. The next module goes looking for the commit that broke something, with `git bisect` and scripts that answer with their exit status.

```task
id: rog-replace-one-message
title: Correct a message without rewriting the commit
goal: |
  `~/lab/migration-and-history-repair/lens` holds `yard`, a repository whose current history has four commits, one of which went in with the message `wip`.

  Working in `yard` itself, build a replacement for that commit whose message is exactly `parse the manifest` and nothing else, with the same tree, the same parent and the same author and committer lines, and install it as a replacement. Do not rewrite the history.

  Then write four files in the lab directory:

  - `shown.txt`: the subject of that commit as Git shows it afterwards;
  - `real.txt`: the subject of the same commit with replacement refs switched off;
  - `ref.txt`: the replace listing in its long format;
  - `all.txt`: the number of commits `git rev-list --count --all` reports afterwards.
hints:
  - '`git cat-file -p <commit>` prints the raw commit object; change the message line and write the result back with `git hash-object -t commit -w --stdin`.'
  - 'Install it with `git replace <object> <replacement>`, which takes the id being replaced first.'
  - 'The switch that ignores replacements goes immediately after `git`, before the subcommand.'
  - '`refs/replace/*` are refs like any other, so a count over every ref sees the replacement object too.'
checks:
  - name: The log shows the new message
    run: "cd /home/learner/lab/migration-and-history-repair/lens && cat shown.txt"
    expect: "parse the manifest"
  - name: The stored commit still says what it always said
    run: "cd /home/learner/lab/migration-and-history-repair/lens && cat real.txt"
    expect: "wip"
  - name: And the ref maps one commit to the other
    run: "cd /home/learner/lab/migration-and-history-repair/lens && cat ref.txt"
    expect: "2947a5c65f85e4c62b7827995a916753d34a25e0 (commit) -> 48a65679078d9ea70f3cd13fc2fe2ac431f1716a (commit)"
  - name: The replacement object is reachable from a ref
    run: "cd /home/learner/lab/migration-and-history-repair/lens && cat all.txt"
    expect: "8"
setup: |
  GRAFT_DIR=/home/learner/lab/migration-and-history-repair/lens
  @include shared/graft-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/lens/yard
  O=$(git rev-parse main~2)
  N=$(git cat-file -p $O | sed "s/^wip$/parse the manifest/" | git hash-object -t commit -w --stdin)
  git replace $O $N
  git log --format='%s' -1 $O > ../shown.txt
  git --no-replace-objects log --format='%s' -1 $O > ../real.txt
  git replace -l --format=long > ../ref.txt
  git rev-list --count --all > ../all.txt
```

```task
id: rog-graft-the-histories
title: Join the imported history to the current one
goal: |
  `~/lab/migration-and-history-repair/join` holds the same repository: `legacy` is the imported history and `main` was started fresh, so the two have no commit in common.

  Working in `yard`, graft `main`'s root commit onto the tip of `legacy` so that `git log main` walks both histories. Rewrite nothing.

  Then write four files in the lab directory:

  - `view.txt`: the number of commits `git log main` walks afterwards;
  - `real.txt`: the number it walks with replacement refs switched off;
  - `base.txt`: what `git merge-base main legacy` answers afterwards;
  - `ref.txt`: the full name of the ref the graft created.
hints:
  - '`git replace --graft <commit> <parent>` builds the replacement commit for you and installs it in one step.'
  - 'A branch name is a perfectly good way to name the parent you want.'
  - 'Count commits with a pipeline ending in `wc -l`, and remember the same count with `--no-replace-objects` is the question the second file asks.'
  - '`git for-each-ref refs/replace` prints the full ref name; the `%(refname)` format gives you it on its own.'
checks:
  - name: The joined history is seven commits
    run: "cd /home/learner/lab/migration-and-history-repair/join && cat view.txt"
    expect: "7"
  - name: The stored history is still four
    run: "cd /home/learner/lab/migration-and-history-repair/join && cat real.txt"
    expect: "4"
  - name: And the two branches now have a common ancestor
    run: "cd /home/learner/lab/migration-and-history-repair/join && cat base.txt"
    expect: "954111c505e45aaa2368b6c35eca3579b43d39c1"
  - name: The ref is named after the commit it replaces
    run: "cd /home/learner/lab/migration-and-history-repair/join && cat ref.txt"
    expect: "refs/replace/45f48c36c5c8eafe77b2c7a13a06b1c256e35f69"
setup: |
  GRAFT_DIR=/home/learner/lab/migration-and-history-repair/join
  @include shared/graft-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/join/yard
  git replace --graft $(git rev-parse main~3) legacy
  git log --oneline main | wc -l > ../view.txt
  git --no-replace-objects log --oneline main | wc -l > ../real.txt
  git merge-base main legacy > ../base.txt
  git for-each-ref --format='%(refname)' refs/replace > ../ref.txt
```

```task
id: rog-convert-the-graft-file
title: Convert a deprecated grafts file
goal: |
  `~/lab/migration-and-history-repair/hide` holds the same repository. Clone `yard` into `two`, and in that clone set up the old way of joining histories: a `.git/info/grafts` file with one line naming `main`'s root commit and then the commit it should be given as a parent, which is the tip of `origin/legacy`.

  Record what the clone reports with that file in place, then convert it to a replace ref and record what is left.

  Write four files in the lab directory:

  - `withfile.txt`: the number of commits `git log` walks while the grafts file is in place;
  - `info.txt`: everything still in `.git/info` after the conversion, one name per line;
  - `ref.txt`: the full name of the ref the conversion created;
  - `after.txt`: the number of commits `git log` walks after the conversion.

  Leave `two` in place for the last check.
hints:
  - 'A grafts line is the child commit id, a space, then the parent id you are inventing for it.'
  - 'The clone has no local `legacy` branch, so name the remote-tracking one.'
  - 'The conversion is `git replace --convert-graft-file`, and it deletes the file itself when it succeeds.'
  - 'Expect a deprecation notice on every command that reads the file; it goes to the error stream and does not affect the counts.'
checks:
  - name: The counts match before and after the conversion
    run: "cd /home/learner/lab/migration-and-history-repair/hide && cat withfile.txt after.txt | xargs"
    expect: "7 7"
  - name: The conversion removed the file
    run: "cd /home/learner/lab/migration-and-history-repair/hide && cat info.txt"
    expect: "exclude"
  - name: And left a replace ref in its place
    run: "cd /home/learner/lab/migration-and-history-repair/hide && cat ref.txt"
    expect: "refs/replace/45f48c36c5c8eafe77b2c7a13a06b1c256e35f69"
  - name: And exactly one replacement is in force
    run: "cd /home/learner/lab/migration-and-history-repair/hide/two && git replace -l | wc -l"
    expect: "1"
setup: |
  GRAFT_DIR=/home/learner/lab/migration-and-history-repair/hide
  @include shared/graft-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/hide
  git clone -q yard two
  cd two
  printf '%s %s\n' "$(git rev-parse main~3)" "$(git rev-parse origin/legacy)" > .git/info/grafts
  git log --oneline 2>/dev/null | wc -l > ../withfile.txt
  git replace --convert-graft-file
  ls .git/info > ../info.txt
  git for-each-ref --format='%(refname)' refs/replace > ../ref.txt
  git log --oneline | wc -l > ../after.txt
```

```task
id: rog-share-then-bake
title: Share the overlay, then make it the history
goal: |
  `~/lab/migration-and-history-repair/bake` holds the same repository and the server it was published to.

  In `yard`, graft `main`'s root onto the tip of `legacy` as before, and push the replace ref to the server.

  Then clone the server into `copy` and show what arrives: record the commits that clone walks before you ask for the replace refs, fetch them explicitly, and record the count again. Finally make the join permanent in `copy` with filter-repo, deleting the replace refs as part of the run.

  Write four files in the lab directory:

  - `plain.txt`: the commits `copy` walks on a plain clone;
  - `withrefs.txt`: the commits it walks once the replace refs are fetched;
  - `baked.txt`: the commits it walks after the rewrite;
  - `refs.txt`: the number of replace refs left in `copy` afterwards.

  Leave `copy` in place for the last check.
hints:
  - 'A push of a whole namespace is one refspec: the pattern on its own pushes each ref to the same name.'
  - 'The default fetch refspec covers `refs/heads/*` only, so the clone needs `refs/replace/*:refs/replace/*` spelled out.'
  - 'The filter-repo option that says what to do with replace refs takes `delete-no-add` to remove them and add none.'
  - 'After the rewrite the two histories are one, so the repository has a single root commit.'
checks:
  - name: A plain clone sees only the current history
    run: "cd /home/learner/lab/migration-and-history-repair/bake && cat plain.txt"
    expect: "4"
  - name: Fetching the replace refs joins it up
    run: "cd /home/learner/lab/migration-and-history-repair/bake && cat withrefs.txt"
    expect: "7"
  - name: The rewrite keeps the view and drops the overlay
    run: "cd /home/learner/lab/migration-and-history-repair/bake && cat baked.txt refs.txt | xargs"
    expect: "7 0"
  - name: And the rewritten repository has one root
    run: "cd /home/learner/lab/migration-and-history-repair/bake/copy && git rev-list --max-parents=0 --all"
    expect: "5bb3d928e6855d5024d0c598312f4aabed9011de"
setup: |
  GRAFT_DIR=/home/learner/lab/migration-and-history-repair/bake
  @include shared/graft-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/bake
  git -C yard replace --graft $(git -C yard rev-parse main~3) legacy
  git -C yard push -q origin "refs/replace/*"
  git clone -q srv.git copy
  git -C copy log --oneline | wc -l > plain.txt
  git -C copy fetch -q origin "refs/replace/*:refs/replace/*"
  git -C copy log --oneline | wc -l > withrefs.txt
  git -C copy filter-repo --replace-refs delete-no-add
  git -C copy log --oneline | wc -l > baked.txt
  git -C copy replace -l | wc -l > refs.txt
```

```quiz
id: rog-what-the-ref-holds
question: "`git replace -l --format=long` prints `2947a5c… (commit) -> 48a6567… (commit)`. What exactly is stored on disk, and what is the id that `git log --oneline` prints for that commit?"
options:
  - id: a
    text: "A ref named `refs/replace/2947a5c…` whose value is `48a6567…`; the log prints `2947a5c`, the id of the commit that is in the history, with the replacement's message beside it"
    correct: true
  - id: b
    text: "A rewritten commit object stored under `2947a5c…`; the log prints `2947a5c` because the object was edited in place"
  - id: c
    text: "An entry in `.git/info/grafts`; the log prints `48a6567`, the id of the object it actually read"
  - id: d
    text: "A note attached to `2947a5c…`; the log prints both ids, the original and the replacement"
explanation: |
  The manual states it in two sentences: the name of the replace reference is the object id of the object that is replaced, and its content is the object id of the replacement. Nothing is edited in place — Git objects are immutable, and `2947a5c` is still there with `wip` in it. The log prints `2947a5c` because that is the id the child commit's parent pointer names and the id the walk reached; what the object layer hands back for that id is the replacement's content, which is where the new message comes from. `git --no-replace-objects log` reads the same history without the substitution.
```

```quiz
id: rog-graft-is-not-cosmetic
question: "After `git replace --graft` joins two unconnected histories, which of these changes?"
options:
  - id: a
    text: "Every ancestry question in that repository, including `git merge-base`, `git blame`, `git bisect` and `rev-list` counts, because they all read commits through the same object layer"
    correct: true
  - id: b
    text: "Only `git log`'s output; the graft is a display option and other commands read the stored parents"
  - id: c
    text: "Only commands given `--replace-objects`, which is off by default"
  - id: d
    text: "Nothing until the repository is repacked, when the graft is written into the commit objects"
explanation: |
  Replacement references are used by default by every Git command, so a graft is a real answer to "who is this commit's parent" for everything that walks history. `git merge-base main legacy` fails before the graft and names the legacy tip after it; a bisect will descend into the imported history; `git rev-list --count` goes up. That is what makes a graft useful for joining an import, and what makes it dangerous to leave in place and forget: a script that reports history from this clone reports a history no other clone has. Turn it off for one command with `git --no-replace-objects`, or for a whole script with `GIT_NO_REPLACE_OBJECTS=1`.
```

```quiz
id: rog-nobody-else-sees-it
question: "You graft two histories and your colleague re-clones the same server. What do they see, and why?"
options:
  - id: a
    text: "The unjoined history, because the default fetch refspec covers `refs/heads/*` only; the replace refs exist and are visible to `git ls-remote`, but nothing fetches them unless you ask"
    correct: true
  - id: b
    text: "The joined history, because replace refs are part of the repository and are cloned with it"
  - id: c
    text: "The unjoined history, because replace refs cannot be pushed to a server at all"
  - id: d
    text: "An error, because their clone has commits whose parents it cannot resolve"
explanation: |
  `refs/replace/*` is an ordinary refs namespace: real refs, listed by `git ls-remote`, pushable with `git push origin "refs/replace/*"` and fetchable with `refs/replace/*:refs/replace/*`. What it is not is part of any default refspec, so an overlay stays local until somebody makes a deliberate decision. That is usually what you want — but it also means an import join that everybody should see has to be pushed and documented, or every colleague will keep seeing two unconnected histories while your clone shows one.
```

```quiz
id: rog-overlay-or-rewrite
question: "The joined, re-worded history is the one you want to keep. What is the difference between leaving the replace refs in place and running filter-repo to bake them in?"
options:
  - id: a
    text: "The overlay keeps every existing object id and is undone by `git replace -d`; baking writes new commits, so every id from the join onwards changes and everyone has to re-clone"
    correct: true
  - id: b
    text: "There is no difference in the result; filter-repo only writes the replace refs into a file so they survive a repack"
  - id: c
    text: "Baking is reversible with `git replace -d` as well, because filter-repo keeps the old objects in `refs/original`"
  - id: d
    text: "The overlay changes commit ids as soon as it is pushed; baking leaves them alone"
explanation: |
  An overlay is two refs and some unreferenced objects. No commit id changes, no branch moves, nothing has to be published, and `git replace -d` takes it off in one command — which is why it is the right tool for archaeology, for a view you need this afternoon, and for trying out a join before committing to it. Baking the same view in with `git filter-repo --replace-refs delete-no-add` makes it the stored history: the graft commit becomes a real commit, every descendant is recomputed with a new id, and you are back in force-push-and-re-clone territory. Decide which one you need before you run the rewrite, not after.
```
