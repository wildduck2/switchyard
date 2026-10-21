---
id: extracting-and-rewriting-history
title: "Extracting paths and rewriting history"
summary: "Five rewrites of the same repository, each in its own fresh clone: extract a directory, promote it to the root, keep everything except two directories, rename paths across the whole history, and correct an author address with a mailmap. Each run is read through its trees, its refs and its `commit-map`, and the lesson ends with a dry run that changes nothing."
minutes: 110
objectives:
  - "Extract one directory's history with `git filter-repo --path`, and read what was pruned"
  - "Explain what a line of zeros in `commit-map` means, and what `first-changed-commits` records"
  - "Predict where a branch and an annotated tag land when the commits they named are pruned"
  - "Promote a subdirectory to the root with `--subdirectory-filter`, and say why the object ids differ from a plain `--path` run"
  - "Invert a path selection with `--invert-paths` and several `--path` options"
  - "Rename paths across an entire history with `--path-rename`, and know that path filters do not follow renames"
  - "Correct identities permanently with `--mailmap`, and tell that apart from a `.mailmap` applied at display time"
  - "Preview a rewrite with `--dry-run` and compare the two exported streams"
sources:
  - title: "git-filter-repo(1)"
    url: https://htmlpreview.github.io/?https://github.com/newren/git-filter-repo/blob/docs/html/git-filter-repo.html
  - title: "gitmailmap(5)"
    url: https://git-scm.com/docs/gitmailmap
  - title: "git-log(1)"
    url: https://git-scm.com/docs/git-log
  - title: "git-for-each-ref(1)"
    url: https://git-scm.com/docs/git-for-each-ref
resources:
  - title: "filter-repo's cheat sheet for filter-branch users"
    url: https://github.com/newren/git-filter-repo/blob/main/Documentation/converting-from-filter-branch.md
    kind: reference
    note: "Every common filter-branch recipe with its filter-repo equivalent, including the ones that were silently wrong."
  - title: "git-shortlog(1)"
    url: https://git-scm.com/docs/git-shortlog
    kind: reference
    note: "Where the mailmap format is documented in full, and the command that makes an identity report worth reading."
  - title: "git-subtree(1)"
    url: https://git-scm.com/docs/git-subtree
    kind: reference
    note: "The other way to split a directory out of a project, which keeps a path back rather than making a clean break."
---

## The repository these five rewrites start from

```console runnable
$ git -C yard log --oneline --all
daa7a99 drop the capture
f10484e drop the logs
eb0a99c another run
32ac505 a rota
88c8137 guide, note 15
f5dba0a guide, note 14
1464a03 guide, note 13
a8b3509 guide, note 12
96972fe guide, note 11
e423d92 guide, note 10
dd51ec2 a log
97e6c1f a capture of the yard
e568b80 a guide
f68e93e a helper
2107fe6 the entry point
4ba6035 a readme

$ git -C yard for-each-ref --format="%(objectname:short) %(refname)"
daa7a99 refs/heads/main
32ac505 refs/heads/rota
42a4179 refs/tags/v1

$ git -C yard ls-tree -r --name-only main
README.md
app/main.py
app/util.py
docs/guide.md

$ git -C yard log --all --name-only --format= | sort -u | sed "/^$/d"
README.md
app/main.py
app/util.py
data/big.bin
docs/guide.md
docs/rota.md
logs/run.log

$ git -C yard log --all --format="%an <%ae>" | sort -u
J Lerner <jl@example.invalid>
P Mehra <pm@old.invalid>
```

Sixteen commits across `main` and `rota`, an annotated tag `v1`, four files at the tip, seven paths that have ever existed, and two authors — one of whom has an address, `pm@old.invalid`, that is wrong and has been wrong for a year.

Every rewrite below starts from a fresh clone of this repository, which is what filter-repo insists on and what makes the comparisons possible: the original is still here afterwards, so every claim can be checked against it.

## Extracting one directory

```console runnable
$ git clone -q yard appx; git -C appx filter-repo --path app/; print "status $?"
NOTICE: Removing 'origin' remote; see 'Why is my origin removed?'
        in the manual if you want to push back there.
        (was /home/learner/lab/migration-and-history-repair/extract/yard)
Parsed 16 commitsHEAD is now at 475d9d3 a helper

New history written in 0.01 seconds; now repacking/cleaning...
Repacking your repo and cleaning out old unneeded objects
Completely finished after 0.02 seconds.
status 0

$ git -C appx log --oneline --all
475d9d3 a helper
63246b9 the entry point

$ git -C appx ls-tree -r --name-only main
app/main.py
app/util.py

$ git -C appx for-each-ref --format="%(objectname:short) %(refname) %(objecttype)"
475d9d3 refs/heads/main commit
475d9d3 refs/heads/rota commit
875aa9f refs/tags/v1 tag

$ git -C appx cat-file -p v1 | head -4
object 475d9d3a7e90d91a2b5f567536fe6fc6b234c199
type commit
tag v1
tagger J Lerner <jl@example.invalid> 1778864400 +0000

$ cat appx/.git/filter-repo/commit-map
old                                      new
1464a03d757b8d6b2f5919158d1596e0d5bbf5b5 0000000000000000000000000000000000000000
2107fe6e939554cbc18b29cdc1415679833814de 63246b9f83d1afdbf5ddb98418d34cdb994d6000
32ac505b9eeec92c241ac1b84887f6f2d345fb57 0000000000000000000000000000000000000000
4ba603512dcb9f738a99c3fbd004bbcf55181d1f 0000000000000000000000000000000000000000
88c8137f411a0863ea0c402b6057191e90659c47 0000000000000000000000000000000000000000
96972fefdb0a22c8071cbfe0e288ba0c3bff2c2c 0000000000000000000000000000000000000000
97e6c1fa56895367e7d1d051868753e7e14636f8 0000000000000000000000000000000000000000
a8b3509bc14571a2892775fcba4c410fa0fc27fb 0000000000000000000000000000000000000000
daa7a998d0dc080e8cffae2e83a5207ce4c27540 0000000000000000000000000000000000000000
dd51ec2ad79cb7fda554d196b1ea7b14352792a5 0000000000000000000000000000000000000000
e423d92d47d44223850d20844323485d45cbaa4b 0000000000000000000000000000000000000000
e568b800504e03c9213dfb14e0ed84eae6658e3a 0000000000000000000000000000000000000000
eb0a99c1cd2631c3dfad475826cbac76a3f433c6 0000000000000000000000000000000000000000
f10484e19d9f3075230f681537161fb2c07fc31d 0000000000000000000000000000000000000000
f5dba0a00b0bc7b7e762190f1f5edeee918b5886 0000000000000000000000000000000000000000
f68e93ee4ef6c4c08bcdd016c532f2b442bf9ed2 475d9d3a7e90d91a2b5f567536fe6fc6b234c199

$ grep -c "0000000000000000000000000000000000000000" appx/.git/filter-repo/commit-map
14

$ cat appx/.git/filter-repo/ref-map
old                                      new                                      ref
daa7a998d0dc080e8cffae2e83a5207ce4c27540 475d9d3a7e90d91a2b5f567536fe6fc6b234c199 refs/heads/main
32ac505b9eeec92c241ac1b84887f6f2d345fb57 475d9d3a7e90d91a2b5f567536fe6fc6b234c199 refs/heads/rota
42a4179a255f45ff6969fb8c65e5a6f5454399ce 875aa9f8d4b1f4f5b310abe30aabae1b0e892326 refs/tags/v1

$ cat appx/.git/filter-repo/first-changed-commits
4ba603512dcb9f738a99c3fbd004bbcf55181d1f 0000000000000000000000000000000000000000
```

`--path app/` says: keep the paths under `app/` and nothing else. What comes out is a two-commit history — the two commits that touched `app/` — with a tree of exactly those two files.

Fourteen of the sixteen commits are gone, and this is where the `commit-map` earns its place. Every old commit id is in it, and fourteen of them map to forty zeros. A line of zeros means the commit is not in the new history at all: it had nothing to say about the paths that were kept, so after filtering it made no change to its parent's tree and `--prune-empty`'s default behaviour dropped it. The two that survived map to their new ids, and `first-changed-commits` records where the rewrite began to differ — the root commit, which was pruned.

Then look at the refs, because this is the part that surprises people. `rota` and `main` both point at `475d9d3`. The commit `rota` named added `docs/rota.md` and nothing else, so it was pruned, and a pruned commit's refs move to the first surviving ancestor — the manual's words, under `--prune-empty`. The branch still exists; it just no longer means anything, because the work that distinguished it is not in this history. After an extraction, read `git for-each-ref` and delete the branches that have collapsed into each other, or you ship a repository full of names that all point at the same commit.

The tag did the same thing. `v1` pointed at `guide, note 13`, which was pruned, so the rewritten tag points at `475d9d3` as well — and it is a new tag object, `875aa9f`, because the commit it names changed. An annotated tag that survives an extraction is not necessarily meaningful: this one now claims a release was cut at a commit that has nothing to do with the release. Check your tags after an extraction the same way you check your branches.

What this run is good for is splitting a component out of a larger repository with its history intact, which is one half of what [[monorepo-operations]] discusses; the other half is deciding whether a split is what you actually want.

## Promoting it to the root

```console runnable
$ git clone -q yard subx; git -C subx filter-repo --subdirectory-filter app; print "status $?"
NOTICE: Removing 'origin' remote; see 'Why is my origin removed?'
        in the manual if you want to push back there.
        (was /home/learner/lab/migration-and-history-repair/extract/yard)
Parsed 16 commitsHEAD is now at 8be9fb9 a helper

New history written in 0.01 seconds; now repacking/cleaning...
Repacking your repo and cleaning out old unneeded objects
Completely finished after 0.02 seconds.
status 0

$ git -C subx ls-tree -r --name-only main
main.py
util.py

$ git -C subx log --oneline --all
8be9fb9 a helper
3ac9ab6 the entry point

$ git -C subx rev-parse main; git -C appx rev-parse main
8be9fb934611de84313ca563bbe848074dbf3bd6
475d9d3a7e90d91a2b5f567536fe6fc6b234c199
```

`--subdirectory-filter app` does the same selection and then moves the surviving paths up: `main.py` and `util.py` sit at the root, there is no `app/` directory, and the two commits are still the two commits.

The object ids are different from the `--path` run — `8be9fb9` against `475d9d3` — and the reason is worth saying out loud, because it comes up every time two rewrites of the same history are compared. A commit names a tree, and these two histories have different trees: one has a directory called `app` containing two files, the other has two files at the root. Different tree, different commit, different id, all the way down. The commits agree about who wrote them and when and why, and they are still not the same objects. [[git-internals]] is where that identity comes from.

`--subdirectory-filter app` is shorthand for `--path app/` plus `--path-rename app/:`, and knowing that is useful when you want the promotion but with one extra path kept alongside it.

## Keeping everything except

```console runnable
$ git clone -q yard invx; git -C invx filter-repo --invert-paths --path docs/ --path logs/; print "status $?"
NOTICE: Removing 'origin' remote; see 'Why is my origin removed?'
        in the manual if you want to push back there.
        (was /home/learner/lab/migration-and-history-repair/extract/yard)
Parsed 16 commitsHEAD is now at c20a037 drop the capture

New history written in 0.01 seconds; now repacking/cleaning...
Repacking your repo and cleaning out old unneeded objects
Completely finished after 0.02 seconds.
status 0

$ git -C invx log --oneline --all
c20a037 drop the capture
3e447a1 a capture of the yard
f68e93e a helper
2107fe6 the entry point
4ba6035 a readme

$ git -C invx ls-tree -r --name-only main
README.md
app/main.py
app/util.py

$ git -C invx for-each-ref --format="%(objectname:short) %(refname)"
c20a037 refs/heads/main
3e447a1 refs/heads/rota
b670e3e refs/tags/v1

$ git -C invx log --all --name-only --format= | sort -u | sed "/^$/d"
README.md
app/main.py
app/util.py
data/big.bin

$ git -C invx rev-parse main rota
c20a037807fc2ff9cc418c5052f6e9f367b4fc0b
3e447a1005390cc75046b86429cdd567b68209fe
```

`--invert-paths` flips the selection: with two `--path` options naming `docs/` and `logs/`, the rewrite keeps every path that is in neither. Five commits survive, the tip has `README.md` and the two `app` files, and `data/big.bin` is still in the history — it was never selected for removal, and a rewrite only does what you asked.

`rota` has slid again, this time to `3e447a1`, because the commit that added `docs/rota.md` was pruned. `main` and `rota` are at least different commits this time, but `rota` now names a commit that has nothing to do with a rota. The tag has moved too.

The pattern across both runs: path selection prunes commits, pruning moves refs, and moved refs are the part nobody checks. Make the ref inventory before and after a rewrite part of the procedure, not an afterthought.

## Renaming across the whole history

```console runnable
$ git clone -q yard renx; git -C renx filter-repo --path-rename app/:src/ --path-rename docs/guide.md:docs/handbook.md; print "status $?"
NOTICE: Removing 'origin' remote; see 'Why is my origin removed?'
        in the manual if you want to push back there.
        (was /home/learner/lab/migration-and-history-repair/extract/yard)
Parsed 16 commitsHEAD is now at 023aa9a drop the capture

New history written in 0.01 seconds; now repacking/cleaning...
Repacking your repo and cleaning out old unneeded objects
Completely finished after 0.02 seconds.
status 0

$ git -C renx ls-tree -r --name-only main
README.md
docs/handbook.md
src/main.py
src/util.py

$ git -C renx log --all --name-only --format= | sort -u | sed "/^$/d"
README.md
data/big.bin
docs/handbook.md
docs/rota.md
logs/run.log
src/main.py
src/util.py

$ git -C renx log --oneline -- src/main.py
1bb5172 the entry point

$ git -C renx log --oneline -- app/main.py | wc -l
0

$ git -C renx log --oneline --all | wc -l
16
```

Two `--path-rename` options: a directory, with trailing slashes on both sides, and a single file. All sixteen commits survive — renaming a path removes nothing, so nothing becomes empty — and the tip has `src/main.py`, `src/util.py` and `docs/handbook.md`.

Look at what the rename means for history. `git log -- src/main.py` finds the commit that created the file, under its new name, because in this history the file was *always* called `src/main.py`. And `git log -- app/main.py` finds nothing at all: that path never existed here. A rewrite does not record a rename, it rewrites the past so that the old name was never used. That is the difference between this and `git mv`, which records a rename going forward and leaves the old name in the history where [[inspecting-history]] can still find it.

The trap in `--path-rename` is the one the manual states about path filters generally: they do not follow renames. If `app/util.py` had been called `app/helpers.py` for the first half of its life, then `--path-rename app/:src/` would still have renamed both, because the match is on the path as each commit spells it — but `--path app/util.py` would have kept only the half of the history that used that spelling, and silently dropped the rest. When filtering by an exact path, list every name the content has ever had; `renames.txt` from the previous lesson's analysis is where you find them.

## Correcting an identity

```console runnable
$ printf "P Mehra <pm@example.invalid> <pm@old.invalid>\n" > mailmap.txt; cat mailmap.txt
P Mehra <pm@example.invalid> <pm@old.invalid>

$ git clone -q yard mapx; git -C mapx filter-repo --mailmap ../mailmap.txt; print "status $?"
NOTICE: Removing 'origin' remote; see 'Why is my origin removed?'
        in the manual if you want to push back there.
        (was /home/learner/lab/migration-and-history-repair/extract/yard)
Parsed 16 commitsHEAD is now at 40b2891 drop the capture

New history written in 0.01 seconds; now repacking/cleaning...
Repacking your repo and cleaning out old unneeded objects
Completely finished after 0.02 seconds.
status 0

$ git -C mapx log --all --format="%an <%ae>" | sort -u
J Lerner <jl@example.invalid>
P Mehra <pm@example.invalid>

$ git -C mapx log --all --format="%cn <%ce>" | sort -u
J Lerner <jl@example.invalid>
P Mehra <pm@example.invalid>

$ git -C mapx rev-parse main; git -C yard rev-parse main
40b2891c47119af75e92c83dc262f0fc9a9b8375
daa7a998d0dc080e8cffae2e83a5207ce4c27540

$ head -5 mapx/.git/filter-repo/commit-map
old                                      new
1464a03d757b8d6b2f5919158d1596e0d5bbf5b5 f6416aad5eede115e50199c4ac001e2e8ef8513e
2107fe6e939554cbc18b29cdc1415679833814de 2107fe6e939554cbc18b29cdc1415679833814de
32ac505b9eeec92c241ac1b84887f6f2d345fb57 e5cbfa3a26115e9af2c14cd9d788791888870b64
4ba603512dcb9f738a99c3fbd004bbcf55181d1f 4ba603512dcb9f738a99c3fbd004bbcf55181d1f

$ awk "NR > 1 && \$1 == \$2" mapx/.git/filter-repo/commit-map | wc -l
2

$ git -C mapx log --oneline --all | wc -l
16
```

A mailmap is two addresses on a line: the one to write, and the one to match. This one says that commits recorded against `pm@old.invalid` should be attributed to `P Mehra <pm@example.invalid>`.

After the run, both the author list and the committer list are clean — the manual says the mailmap is applied to author, committer and tagger names and emails, and here it had to be, because the same person was both. Every one of the sixteen commits is still there; this rewrite changes fields, not shape.

The tip moved from `daa7a99` to `40b2891`, and the `commit-map` shows the useful detail: exactly two commits map to themselves. They are the first two, both written by the other author, before the first commit that needed correcting. Everything from the first changed commit onwards has a new id, because its own bytes changed or its parent's id did. That is the shape of every rewrite — a prefix of the history is untouched, and from the first change onwards nothing is the same object again.

This is also the lesson's one genuine fork in the road. A `.mailmap` file committed at the top of the repository does the same correction at **display** time: `git log`, `git shortlog` and `git blame` honour it, nothing is rewritten, no id changes, and nobody has to re-clone. `--mailmap` makes the correction permanent and costs a rewrite of the whole project. Prefer the file. Use the rewrite when the addresses must not exist in the objects at all — a personal address that should never have been published, or a conversion where the imported identities were synthetic to begin with, as in the migration lessons earlier in this module.

## Looking before you leap

```console runnable
$ git clone -q yard dryx; git -C dryx filter-repo --invert-paths --path data/ --dry-run; print "status $?"
Parsed 16 commits
New history written in 0.01 seconds; now repacking/cleaning...
NOTE: Not running fast-import or cleaning up; --dry-run passed.
      Requested filtering can be seen by comparing:
        .git/filter-repo/fast-export.original
        .git/filter-repo/fast-export.filtered
status 0

$ git -C dryx for-each-ref --format="%(objectname:short) %(refname)"
daa7a99 refs/heads/main
daa7a99 refs/remotes/origin/HEAD
daa7a99 refs/remotes/origin/main
32ac505 refs/remotes/origin/rota
42a4179 refs/tags/v1

$ ls dryx/.git/filter-repo
fast-export.filtered
fast-export.original

$ wc -l dryx/.git/filter-repo/fast-export.original dryx/.git/filter-repo/fast-export.filtered
 173 dryx/.git/filter-repo/fast-export.original
 144 dryx/.git/filter-repo/fast-export.filtered
 317 total

$ diff dryx/.git/filter-repo/fast-export.original dryx/.git/filter-repo/fast-export.filtered | head -14; print "status ${pipestatus[1]}"
5d4
< original-oid 4ba603512dcb9f738a99c3fbd004bbcf55181d1f
14d12
< original-oid 2107fe6e939554cbc18b29cdc1415679833814de
24d21
< original-oid f68e93ee4ef6c4c08bcdd016c532f2b442bf9ed2
34d30
< original-oid e568b800504e03c9213dfb14e0ed84eae6658e3a
42,48c38
< commit refs/remotes/origin/rota
< mark :5
< original-oid 97e6c1fa56895367e7d1d051868753e7e14636f8
< author J Lerner <jl@example.invalid> 1778230800 +0000
< committer J Lerner <jl@example.invalid> 1778230800 +0000
status 1
```

`--dry-run` does the whole computation and then stops before touching anything. The refs are exactly as the clone had them, `origin` is still there with its remote-tracking refs, and the tag is untouched. What it leaves behind is the two streams: `fast-export.original`, the history as it stands, and `fast-export.filtered`, the history it would have written — 173 lines against 144.

Diff them and you can read the rewrite as a change to a text file. The `original-oid` lines disappear because the filtered stream describes commits that do not exist yet; one commit disappears entirely, with its author, its committer and its message, which is the `data/` removal pruning a commit that did nothing else. For a rewrite you are unsure about — a complicated set of path filters, a mailmap with entries you are guessing at — this is the cheapest possible check, and it is the one habit that turns a destructive tool into a reviewable one.

One detail in the streams is worth noticing: they name `refs/remotes/origin/rota`, not `refs/heads/rota`. In a dry run nothing has been converted yet, so the export describes the clone exactly as it is, remote-tracking refs and all. The conversion of those into local branches is part of the write that `--dry-run` skipped.

## What the manual says

```console runnable
$ MANWIDTH=78 git help filter-repo 2>/dev/null | col -bx | sed -n "/^       --invert-paths/,+8p"
       --invert-paths
           Invert the selection of files from the specified
           --path-{match,glob,regex} options below, i.e. only select files
           matching none of those options.

       --path-match <dir_or_file>, --path <dir_or_file>
           Exact paths (files or directories) to include in filtered history.
           Multiple --path options can be specified to get a union of paths.


$ MANWIDTH=78 git help filter-repo 2>/dev/null | col -bx | sed -n "/^       --path-rename <old_name:new_name>/,+4p"
       --path-rename <old_name:new_name>, --path-rename-match
       <old_name:new_name>
           Path to rename; if filename or directory matches <old_name> rename
           to <new_name>. Multiple --path-rename options can be specified.


$ MANWIDTH=78 git help filter-repo 2>/dev/null | col -bx | sed -n "/^       --mailmap <filename>/,+10p"
       --mailmap <filename>
           Use specified mailmap file (see git-shortlog(1) for details on the
           format) when rewriting author, committer, and tagger names and
           emails. If the specified file is part of git history, historical
           versions of the file will be ignored; only the current contents
           are consulted.

       --use-mailmap
           Same as: --mailmap .mailmap

   Parent rewriting

$ MANWIDTH=78 git help filter-repo 2>/dev/null | col -bx | sed -n "/^       --prune-empty/,+12p"
       --prune-empty {always, auto, never}
           Whether to prune empty commits.  auto (the default) means only
           prune commits which become empty (not commits which were empty in
           the original repo, unless their parent was pruned). When the
           parent of a commit is pruned, the first non-pruned ancestor
           becomes the new parent.

       --prune-degenerate {always, auto, never}
           Since merge commits are needed for history topology, they are
           typically exempt from pruning. However, they can become degenerate
           with the pruning of other commits (having fewer than two parents,
           having one commit serve as both parents, or having one parent as
           the ancestor of the other.) If such merge commits have no file

$ MANWIDTH=78 git help mailmap 2>/dev/null | col -bx | sed -n "/^SYNTAX/,+22p"
SYNTAX
       The # character begins a comment to the end of line, blank lines are
       ignored.

       In the simple form, each line in the file consists of the canonical
       real name of an author, whitespace, and an email address used in the
       commit (enclosed by < and >) to map to the name. For example:

           Proper Name <commit@email.xx>

       The more complex forms are:

           <proper@email.xx> <commit@email.xx>

       which allows mailmap to replace only the email part of a commit, and:

           Proper Name <proper@email.xx> <commit@email.xx>

       which allows mailmap to replace both the name and the email of a
       commit matching the specified commit email address, and:

           Proper Name <proper@email.xx> Commit Name <commit@email.xx>
```

`--invert-paths` and `--path` are stated plainly: exact paths, a union when several are given, and the inversion applies to the whole set. `--path-rename` renames a file or a directory, and can be given more than once — and `--paths-from-file`, just below it, is how a real migration carries dozens of these: one directive per line, with `==>` for renames and the prefixes `literal:`, `glob:` and `regex:` for the matching style. A long command line is a command line you will mistype; a file is something you can review and commit.

`--mailmap` points at `git-shortlog(1)` for the format and adds the detail that matters for a rewrite: if the mailmap file is itself part of the history, its historical versions are ignored and only the current contents are used. `--use-mailmap` is the shorthand for the repository's own `.mailmap`.

`--prune-empty` is the setting behind every pruned commit in this lesson. The default, `auto`, prunes commits that *become* empty but keeps commits that were empty to begin with, unless their parent was pruned — and the sentence that explains the moving refs is the last one: when the parent of a commit is pruned, the first non-pruned ancestor becomes the new parent. `--prune-degenerate` is the same idea for merge commits, which are normally exempt because the topology needs them.

Finally the mailmap format itself, from `git help mailmap`: a proper name and the commit address in the simple form, and the longer forms that match on the commit's address or on both its name and address. Comments start with a hash. It is a small format, and it is the same file whether you apply it at display time or write it into the objects.

The next lesson takes the one rewrite nobody gets to choose: a secret committed by accident, which has to come out of every reachable commit, be verified gone, and be republished to everyone who has a clone — with the credential rotated first, because a rewrite does not un-leak anything.

```task
id: erh-extract-the-app
title: Extract one directory and read what went
goal: |
  `~/lab/migration-and-history-repair/carve` holds `yard`, the repository from this lesson: sixteen commits, two branches and an annotated tag.

  Clone it into `work` and rewrite that clone so only the history of the `app` directory survives. Then write three files in the lab directory:

  - `log.txt`: the subject of every commit in the rewritten history, newest first, one per line;
  - `pruned.txt`: the number of commits filter-repo's commit map says are not in the new history;
  - `tree.txt`: every path at `main`, one per line.

  Leave `work` in place for the last check.
hints:
  - 'The path filter is `--path app/`; the trailing slash is how you say you mean the directory.'
  - 'A pruned commit maps to forty zeros in `.git/filter-repo/commit-map`.'
  - 'Count the zero lines with `grep` and `wc -l` rather than asking `grep` for the count, so no match still prints a number.'
  - '`git ls-tree -r --name-only main` lists the paths at a branch without the modes and ids.'
checks:
  - name: Only the two commits that touched app survive
    run: "cd /home/learner/lab/migration-and-history-repair/carve && cat log.txt | xargs"
    expect: "a helper the entry point"
  - name: Fourteen commits were pruned
    run: "cd /home/learner/lab/migration-and-history-repair/carve && cat pruned.txt"
    expect: "14"
  - name: And the tree is the directory that was kept
    run: "cd /home/learner/lab/migration-and-history-repair/carve && cat tree.txt | xargs"
    expect: "app/main.py app/util.py"
  - name: Both branches collapsed onto the same commit
    run: "cd /home/learner/lab/migration-and-history-repair/carve && git -C work rev-parse main rota | sort -u | wc -l"
    expect: "1"
setup: |
  ANALYZE_DIR=/home/learner/lab/migration-and-history-repair/carve
  @include shared/analyze-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/carve
  git clone -q yard work
  git -C work filter-repo --path app/
  git -C work log --all --format='%s' > log.txt
  grep 0000000000000000000000000000000000000000 work/.git/filter-repo/commit-map | wc -l > pruned.txt
  git -C work ls-tree -r --name-only main > tree.txt
```

```task
id: erh-invert-the-selection
title: Keep everything except two directories
goal: |
  `~/lab/migration-and-history-repair/flip` holds the same repository. Clone it into `work` and rewrite that clone so that the `docs` and `logs` directories are gone from the whole history and everything else is kept.

  Write three files in the lab directory:

  - `count.txt`: the number of commits in the rewritten history;
  - `tree.txt`: every path at `main`, one per line;
  - `ever.txt`: every path that appears in any commit of the rewritten history, sorted, with no blank lines.

  Leave `work` in place for the last check.
hints:
  - 'Two `--path` options are a union; `--invert-paths` keeps what none of them matched.'
  - '`git rev-list --count --all` counts the commits reachable from every ref.'
  - '`git log --all --name-only --format=` prints just the paths, with a blank line between commits that `sed` or `grep` can drop.'
  - 'Nothing was asked for about the capture file in `data`, so expect it to still be there.'
checks:
  - name: Five commits survive
    run: "cd /home/learner/lab/migration-and-history-repair/flip && cat count.txt"
    expect: "5"
  - name: The tip keeps the readme and the app
    run: "cd /home/learner/lab/migration-and-history-repair/flip && cat tree.txt | xargs"
    expect: "README.md app/main.py app/util.py"
  - name: And the history still has what nobody asked to remove
    run: "cd /home/learner/lab/migration-and-history-repair/flip && cat ever.txt | xargs"
    expect: "README.md app/main.py app/util.py data/big.bin"
  - name: The tip is the rewritten commit
    run: "cd /home/learner/lab/migration-and-history-repair/flip && git -C work rev-parse main"
    expect: "c20a037807fc2ff9cc418c5052f6e9f367b4fc0b"
setup: |
  ANALYZE_DIR=/home/learner/lab/migration-and-history-repair/flip
  @include shared/analyze-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/flip
  git clone -q yard work
  git -C work filter-repo --invert-paths --path docs/ --path logs/
  git -C work rev-list --count --all > count.txt
  git -C work ls-tree -r --name-only main > tree.txt
  git -C work log --all --name-only --format= | sort -u | sed '/^$/d' > ever.txt
```

```task
id: erh-rename-the-paths
title: Rename a directory and a file through the whole history
goal: |
  `~/lab/migration-and-history-repair/move` holds the same repository. Clone it into `work` and rewrite that clone so that the `app` directory is called `src` and `docs/guide.md` is called `docs/handbook.md`, everywhere, in every commit.

  Write three files in the lab directory:

  - `tree.txt`: every path at `main`, one per line;
  - `old.txt`: the number of commits in the rewritten history that touch `app/main.py`;
  - `new.txt`: the number of commits that touch `src/main.py`.

  Leave `work` in place for the last check.
hints:
  - '`--path-rename old:new` takes one pair; give the option twice for two renames.'
  - 'For a directory, put a trailing slash on both sides of the colon.'
  - '`git log --oneline -- <path>` lists the commits that touched a path; count the lines.'
  - 'A rename rewrite removes nothing, so the number of commits should not change.'
checks:
  - name: The tip has the new names
    run: "cd /home/learner/lab/migration-and-history-repair/move && cat tree.txt | xargs"
    expect: "README.md docs/handbook.md src/main.py src/util.py"
  - name: The old path never existed
    run: "cd /home/learner/lab/migration-and-history-repair/move && cat old.txt"
    expect: "0"
  - name: And the new one goes back to the beginning
    run: "cd /home/learner/lab/migration-and-history-repair/move && cat new.txt"
    expect: "1"
  - name: Nothing was pruned
    run: "cd /home/learner/lab/migration-and-history-repair/move && git -C work rev-list --count --all"
    expect: "16"
setup: |
  ANALYZE_DIR=/home/learner/lab/migration-and-history-repair/move
  @include shared/analyze-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/move
  git clone -q yard work
  git -C work filter-repo --path-rename app/:src/ --path-rename docs/guide.md:docs/handbook.md
  git -C work ls-tree -r --name-only main > tree.txt
  git -C work log --oneline --all -- app/main.py | wc -l > old.txt
  git -C work log --oneline --all -- src/main.py | wc -l > new.txt
```

```task
id: erh-fix-the-addresses
title: Correct an address in every commit
goal: |
  `~/lab/migration-and-history-repair/names` holds the same repository, in which one author's commits are recorded against `pm@old.invalid`.

  Write a mailmap file called `mailmap.txt` in the lab directory that maps that address to `P Mehra <pm@example.invalid>`, clone `yard` into `work`, and rewrite the clone with it.

  Then write three files in the lab directory:

  - `authors.txt`: every distinct author of a commit, as name and address together, sorted, one per line;
  - `kept.txt`: the number of commits filter-repo's commit map says came through unchanged, with the same object id as before;
  - `tip.txt`: the full object id of `main` afterwards.

  Leave `work` in place for the last check.
hints:
  - 'The mailmap form that replaces both the name and the address is the proper name and address, then the address to match, each in angle brackets.'
  - 'The option is `--mailmap <file>`, and the path is read from the directory the command runs in, so a file outside the clone needs a path that climbs out of it.'
  - 'In the commit map, an unchanged commit is a line whose two ids are identical; the first line is a header, not a commit.'
  - 'Only the commits from the first corrected one onwards can change, which tells you roughly what to expect from the count.'
checks:
  - name: Both authors now have working addresses
    run: "cd /home/learner/lab/migration-and-history-repair/names && cat authors.txt | xargs"
    expect: "J Lerner <jl@example.invalid> P Mehra <pm@example.invalid>"
  - name: Only the two commits before the first correction kept their ids
    run: "cd /home/learner/lab/migration-and-history-repair/names && cat kept.txt"
    expect: "2"
  - name: And the tip is a new commit
    run: "cd /home/learner/lab/migration-and-history-repair/names && cat tip.txt"
    expect: "40b2891c47119af75e92c83dc262f0fc9a9b8375"
  - name: The old address is gone from the history
    run: "cd /home/learner/lab/migration-and-history-repair/names/work && git log --all --format=%ae | grep old.invalid | wc -l"
    expect: "0"
setup: |
  ANALYZE_DIR=/home/learner/lab/migration-and-history-repair/names
  @include shared/analyze-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/names
  printf 'P Mehra <pm@example.invalid> <pm@old.invalid>\n' > mailmap.txt
  git clone -q yard work
  git -C work filter-repo --mailmap ../mailmap.txt
  git -C work log --all --format='%an <%ae>' | sort -u > authors.txt
  awk 'NR > 1 && $1 == $2' work/.git/filter-repo/commit-map | wc -l > kept.txt
  git -C work rev-parse main > tip.txt
```

```quiz
id: erh-zeros-and-moved-refs
question: "After `--path app/`, fourteen lines of `commit-map` end in forty zeros, and `rota` points at the same commit as `main`. What happened to the branch?"
options:
  - id: a
    text: "The commit `rota` named touched nothing that was kept, so it was pruned, and a pruned commit's refs move to the first surviving ancestor — which for both branches is the same commit"
    correct: true
  - id: b
    text: "filter-repo deletes branches it cannot rewrite and recreates them at `HEAD`, which is why both names agree"
  - id: c
    text: "The zeros mean those commits failed to rewrite, and the refs were left at the last commit that succeeded"
  - id: d
    text: "`rota` was never rewritten; it still points at its original commit, which happens to have the same id in both histories"
explanation: |
  Forty zeros is filter-repo's way of saying a commit is not in the new history. With the default `--prune-empty auto`, a commit whose filtered version makes no change to its parent's tree is dropped, and the manual states the consequence: when the parent of a commit is pruned, the first non-pruned ancestor becomes the new parent. Refs follow the same rule, so a branch whose own commits were all pruned slides down to whatever survives. The branch is still there and still valid; it just no longer distinguishes anything. Reading `git for-each-ref` after an extraction, and deleting the names that have collapsed together, is part of the job.
```

```quiz
id: erh-same-work-different-ids
question: "`--path app/` and `--subdirectory-filter app` both produce a two-commit history with the same authors, dates and messages, but the tips are `475d9d3` and `8be9fb9`. Why are they not the same commits?"
options:
  - id: a
    text: "A commit's id is the hash of its content, which includes the tree it names — one history has the files inside an `app` directory and the other has them at the root, so the trees differ and everything above them differs"
    correct: true
  - id: b
    text: "filter-repo stamps each rewrite with a run identifier, so two runs never produce the same ids"
  - id: c
    text: "The subdirectory filter rewrites the committer dates to the time of the rewrite, while a path filter preserves them"
  - id: d
    text: "They are the same commits; the two repositories abbreviate object ids differently because their object counts differ"
explanation: |
  Content addressing has no notion of "the same work". A commit object names a tree, and a tree that contains a subdirectory called `app` is a different object from a tree that contains the two files directly. Change the tree and the commit that names it changes, and so does every descendant. This is why two people running what they believe is the same rewrite can produce two incompatible histories from one original, and why the rewrite that gets published is the one run, once, by one person, with its `commit-map` kept.
```

```quiz
id: erh-mailmap-two-ways
question: "An address in the history is wrong. A `.mailmap` file at the top of the repository and `git filter-repo --mailmap` both fix it. When is the rewrite the right choice?"
options:
  - id: a
    text: "When the old address must not remain in the objects at all; otherwise prefer the file, which fixes the display for everyone, changes no object id and needs nobody to re-clone"
    correct: true
  - id: b
    text: "Always: a `.mailmap` only affects `git shortlog`, so any other command still shows the wrong address"
  - id: c
    text: "When the repository has more than one branch, since a `.mailmap` applies only to the branch it is committed on"
  - id: d
    text: "Never: `--mailmap` is for conversions from other systems and has no effect on a history that was always in Git"
explanation: |
  `.mailmap` is honoured by `git log`, `git shortlog` and `git blame`, on every branch, for everyone who has the file — and it costs nothing, because the objects do not change. The rewrite writes the corrected identity into the commits themselves, which changes the id of every commit from the first correction onwards and obliges everybody to re-clone. That price is worth paying when the address itself is the problem: a personal address that should never have been published, or synthetic identities left by an import. For the ordinary case of someone having changed employer, add them to `.mailmap`.
```

```quiz
id: erh-renames-not-followed
question: "A file lived at `app/helpers.py` for a year and has been `app/util.py` ever since. You run `git filter-repo --path app/util.py` to extract its history. What do you get?"
options:
  - id: a
    text: "Only the commits that spell the path `app/util.py`; the earlier year is silently dropped, because path filters match the path as each commit spells it and do not follow renames"
    correct: true
  - id: b
    text: "The whole history of the file, because Git detects the rename when it walks the commits"
  - id: c
    text: "An error, because the path does not exist in the earliest commits"
  - id: d
    text: "The whole history, but with the early commits renamed to the current path automatically"
explanation: |
  The manual is explicit that renames are not followed, and the failure is quiet: you get a repository that looks complete and is missing a year. Name every path the content has ever had — `--path app/helpers.py --path app/util.py` — and add a `--path-rename app/helpers.py:app/util.py` if you want one name throughout. The previous lesson's `renames.txt` report exists precisely to tell you which old paths to list, and reading it before writing path filters is cheaper than discovering the gap after everyone has re-cloned.
```
