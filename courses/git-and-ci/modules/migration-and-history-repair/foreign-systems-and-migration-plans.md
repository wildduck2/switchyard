---
id: foreign-systems-and-migration-plans
title: "Git as a client and migration planning"
summary: "A migration starts as a pile of paper: an inventory per old system, an author map, and somebody's first attempt at an import. This lesson reads what Git knows about for foreign systems and what this machine actually has installed, then checks five Git imports — from Subversion, CVS, Perforce, Mercurial and Bazaar — against the inventories they came from, and names the author, branch, tag, file-mode and empty-directory checks that decide whether an import can be trusted."
minutes: 95
objectives:
  - "Read the foreign-system section of `git help -a` and tell what Git knows about from what is installed here"
  - "Prove an importer is absent with the command's own refusal and with `man -w`, and prove another is present the same way"
  - "Read a handover inventory in each system's idiom: revisions, per-file revisions, changelists, changeset nodes and revnos"
  - "Check mapped authorship against the author map with `git log --format`, keeping author and committer apart"
  - "Verify branches and tags with `git for-each-ref`, including a tag that arrived as a tag object and one that arrived branch-shaped"
  - "Find the placeholder an importer left where the old system had an empty directory, with `git ls-tree`"
  - "Say what survived of a foreign file type in a Git mode, and what cannot survive at all"
  - "Specify the conversion checks for a migration plan, and say what a wrong answer to each one means"
sources:
  - title: "Pro Git, Git as a Client"
    url: https://git-scm.com/book/en/v2/Git-and-Other-Systems-Git-as-a-Client
  - title: "Pro Git, Migrating to Git"
    url: https://git-scm.com/book/en/v2/Git-and-Other-Systems-Migrating-to-Git
  - title: "git-svn(1)"
    url: https://git-scm.com/docs/git-svn
  - title: "git-p4(1)"
    url: https://git-scm.com/docs/git-p4
  - title: "git-ls-tree(1)"
    url: https://git-scm.com/docs/git-ls-tree
resources:
  - title: "git-cvsimport(1)"
    url: https://git-scm.com/docs/git-cvsimport
    kind: reference
    note: "The manual for the command whose one-line description in the help index is a joke about CVS."
  - title: "git-fast-import(1)"
    url: https://git-scm.com/docs/git-fast-import
    kind: reference
    note: "The stream format every importer eventually speaks, and the one the next two lessons write by hand."
  - title: "git-check-ref-format(1)"
    url: https://git-scm.com/docs/git-check-ref-format
    kind: reference
    note: "What a branch or tag name may contain, which decides whether a foreign name can keep its spelling."
  - title: "git-filter-repo"
    url: https://github.com/newren/git-filter-repo
    kind: reference
    note: "Installed here, and the tool the rest of this module uses to repair what an import got wrong."
---

## What Git knows about, and what is installed

A migration begins with an honest inventory of your own tools. Git's help index has a section for exactly this work, and the first command below prints it: the header line, then the ten commands Git groups under it.

```console runnable
$ git help -a | sed -n "/^Interacting with Others/,+10p"
Interacting with Others
   archimport              Import a GNU Arch repository into Git
   cvsexportcommit         Export a single commit to a CVS checkout
   cvsimport               Salvage your data out of another SCM people love to hate
   cvsserver               A CVS server emulator for Git
   imap-send               Send a collection of patches from stdin to an IMAP folder
   p4                      Import from and submit to Perforce repositories
   quiltimport             Applies a quilt patchset onto the current branch
   request-pull            Generates a summary of pending changes
   send-email              Send a collection of patches as emails
   svn                     Bidirectional operation between a Subversion repository and Git

$ git svn --version; print "status $?"
git: 'svn' is not a git command. See 'git --help'.

The most similar commands are
	fsck
	mv
	show
status 1

$ git cvsimport --version; print "status $?"
git: 'cvsimport' is not a git command. See 'git --help'.
status 1

$ man -w git-svn; print "status $?"
No manual entry for git-svn
status 16

$ git quiltimport --version; print "status $?"
error: unknown option `version'
usage: git quiltimport [options]

    -n, --[no-]dry-run    dry run
    --[no-]author ...     author name and email address for patches without any
    --[no-]patches ...    path to the quilt patches
    --[no-]series ...     path to the quilt series file
    --[no-]keep-non-patch Pass -b to git mailinfo

status 129

$ git fast-import -h; print "status $?"
usage: git fast-import [--date-format=<f>] [--max-pack-size=<n>] [--big-file-threshold=<n>] [--depth=<n>] [--active-branches=<n>] [--export-marks=<marks.file>]
status 129

$ man -w git-fast-import git-fast-export git-filter-branch
/usr/share/man/man1/git-fast-import.1.gz
/usr/share/man/man1/git-fast-export.1.gz
/usr/share/man/man1/git-filter-branch.1.gz

$ git filter-repo --version
5df1b13a5cfd
```

The section header is `Interacting with Others`, and every line under it is a command that talks to something that is not Git. Five of them matter to a migration: `archimport` for GNU Arch, `cvsimport` for CVS, `cvsexportcommit` for pushing one Git commit back into a CVS checkout, `p4` for Perforce and `svn` for Subversion. Read the one-line description of `svn` closely — bidirectional operation between a Subversion repository and Git. That is what the chapter of the book this lesson is named after means by using Git as a client: you keep committing in Git, and the tool replays your work into the old server and brings its revisions back, for as long as the old server is still the place of record.

The rest of the block is the part people skip, and it is the reason the inventory is the first step. `git help -a` lists the commands Git **knows about**. It does not list the commands this machine **has**. `git svn --version` does not print a version; it prints that `svn` is not a git command, offers three guesses from the commands that do exist — `fsck`, `mv`, `show`, which tells you how little it has to go on — and exits 1. `git cvsimport --version` says the same with no guesses at all. The manual pages are missing for the same reason: `man -w` prints the path of the page it would open, and here it prints a line saying there is no manual entry for `git-svn` and exits 16, which the manual for `man` defines as at least one of the pages or keywords not existing or not matching.

Nothing is broken. `git svn` is a Perl program, `git p4` a Python one, and both ship in packages separate from Git itself, as do their manual pages; this image does not install them. Two commands prove the difference is about packaging and not about Git. `git quiltimport --version` fails too, but it fails *differently*: it reports an unknown option and prints its own usage, which only an installed command can do, and exits 129 the way Git's option parser does for a usage error. `git fast-import -h` prints its usage line and exits 129 as well. Then `man -w` with three page names prints three paths, because `git-fast-import`, `git-fast-export` and `git-filter-branch` are all documented here.

So on this machine you can write and read import streams and rewrite history, and you cannot talk to a Subversion or Perforce server. `git filter-repo --version` closes the survey by printing `5df1b13a5cfd` — a commit id rather than a release number, because that is how this build identifies itself. Whatever your build prints, record it in the plan: an import is a one-off operation whose result you are going to live with for years, and the version of the tool that produced it belongs in the write-up next to the date.

That is also why the rest of this lesson has no foreign server in it. The five old systems are represented the way they usually arrive in real life: as a handover pack.

## The handover pack

```console runnable
$ ls
foreign
imports

$ find foreign -type f | sort
foreign/bzr/inventory.txt
foreign/cvs/inventory.txt
foreign/hg/inventory.txt
foreign/p4/inventory.txt
foreign/svn/authors.txt
foreign/svn/inventory.txt

$ cat foreign/svn/inventory.txt
# subversion repository: yard, layout trunk/ branches/ tags/
# rev  date        author  paths
r1     2026-08-03  jl      A /trunk  A /trunk/entry1.md  A /trunk/logs
r3     2026-08-05  jl      M /trunk/entry1.md  A /trunk/entry2.md
r5     2026-08-07  pm      A /trunk/entry3.md
r6     2026-08-08  pm      A /branches/rota (copy of /trunk@5)  A /branches/rota/rota.md
r7     2026-08-09  jl      A /tags/v1 (copy of /trunk@5)
# /trunk/logs has been an empty directory since r1

$ cat foreign/svn/authors.txt
jl = J Lerner <jl@example.invalid>
pm = P Mehra <pm@example.invalid>

$ ls imports
bzr.git
cvs.git
hg.git
p4.git
svn.git
```

Two directories. `foreign` holds what the departing teams sent: one inventory per system, written in that system's own idiom, plus Subversion's author map. These are text files produced elsewhere and handed over — no Subversion, CVS, Perforce, Mercurial or Bazaar server runs in this lab, and none of the output below comes from one. `imports` holds five bare Git repositories, one per system, which is somebody's first attempt at the conversion. Your job in this lesson is the job a migration actually consists of: checking the second directory against the first.

Read the Subversion inventory line by line, because every field in it turns into a check later.

- `r1`, `r3`, `r5`, `r6`, `r7` are revision numbers, and the gaps are not corruption. A Subversion revision number counts the whole repository, so revisions 2 and 4 happened in some other project in the same repository and never touched the yard.
- The date column is the revision's date, and the import is expected to keep it as the commit's author date.
- The author column holds a userid — `jl`, `pm` — because Subversion authenticates a user and stores that name. Git has no userids; it stores a display name and an address on every commit. Bridging the two is what `authors.txt` is for, in Subversion's own `userid = Name <address>` format.
- The path column is the one that catches people out. `r6` adds `/branches/rota` as a copy of `/trunk@5`, and `r7` adds `/tags/v1` as another copy of the same revision. Subversion has no branch or tag objects; a branch and a tag are both directory copies, and the only thing that makes one a tag is that nobody commits into it afterwards. An importer has to recognise the layout to turn those copies into a Git branch and a Git tag.
- The last line is a note about an empty directory, and it is there because it cannot be read off any other line. Hold on to it.

## Subversion: userids, copies and an empty directory

```console runnable
$ git -C imports/svn.git log --format="%h %ad %an <%ae> %s" --date=short
b7d6e88 2026-08-07 P Mehra <pm@example.invalid> trunk: a third entry
be1836d 2026-08-05 J Lerner <jl@example.invalid> trunk: revise the first entry and add a second
10e86cc 2026-08-03 J Lerner <jl@example.invalid> trunk: the first entry

$ git -C imports/svn.git log --format="%h author=%an committer=%cn"
b7d6e88 author=P Mehra committer=Import
be1836d author=J Lerner committer=Import
10e86cc author=J Lerner committer=Import

$ git -C imports/svn.git log --format="%h %(trailers:key=Svn-revision,valueonly=true,separator=%x20)"
b7d6e88 trunk@5
be1836d trunk@3
10e86cc trunk@1

$ git -C imports/svn.git for-each-ref --format="%(objectname:short) %(refname) %(objecttype)"
b7d6e88 refs/heads/main commit
288474d refs/heads/rota commit
15d16d8 refs/tags/v1 tag

$ git -C imports/svn.git cat-file -p v1
object b7d6e88f3f29e46aeacc3aa679a451c740cce2cb
type commit
tag v1
tagger J Lerner <jl@example.invalid> 1786266000 +0000

v1, copied from trunk@5 in r7

$ git -C imports/svn.git ls-tree main
100644 blob d3466ea45312c6d9179abadf065dd6a8a66d4411	entry1.md
100644 blob d7c1631d13a25481f0d60444095b53bb5fdd5b2f	entry2.md
100644 blob 8e3034a59498d869e380b88c0004c6118a200bb8	entry3.md
040000 tree d564d0bc3dd917926892c55e3706cc116d5b165e	logs

$ git -C imports/svn.git ls-tree main:logs
100644 blob e69de29bb2d1d6434b8b29ae775ad8c2e48c5391	.gitkeep

$ git -C imports/svn.git log --oneline rota
288474d rota: start the branch
b7d6e88 trunk: a third entry
be1836d trunk: revise the first entry and add a second
10e86cc trunk: the first entry
```

The first command prints, for every commit on the default branch, the abbreviated commit id, the author date in `--date=short` form, the author's name and address in angle brackets, and the subject. Three commits, dated 2026-08-03, 2026-08-05 and 2026-08-07, which are exactly the dates of `r1`, `r3` and `r5`. The names are the ones `authors.txt` maps the userids to. That is the first conversion check, and it is cheap: the dates and the identities in the import must match the paper the old team sent.

The second command splits the identity in two, and this is the field most first imports get wrong. A Git commit carries an author — who wrote the change — and a committer — who put it in this repository, right now. The import ran as `Import`, so every commit here reads `author=J Lerner committer=Import`. That is correct behaviour and worth stating in the plan so nobody raises it as a bug later: the authorship of the old work is preserved, the committer records who performed the conversion, and `git log` shows the author by default, which is why the first command looked clean. An import that puts the operator in **both** fields has thrown away the authorship and cannot be fixed by `git log` options afterwards; it needs the rewrite that [[rewriting-history]] describes and this module performs.

The third command reads a trailer. The commit messages here end with a blank line and then `Svn-revision: trunk@1`, and `%(trailers:key=Svn-revision,valueonly=true,separator=%x20)` asks `git log` for the value of that one key, with a space as the separator when a commit has several. The result is a table of commit id against Subversion revision: `trunk@5`, `trunk@3`, `trunk@1`. Importers all do some version of this — `git svn` writes a line of its own naming the repository URL and the revision — and the name of the trailer does not matter. What matters is that every commit says where it came from, so a reviewer can walk the inventory line by line against `git log` instead of trusting the conversion wholesale.

`git for-each-ref` then prints every ref in the repository with its object id, its full name and, in the last column, the **type of object the ref points at**. Three refs: `refs/heads/main` and `refs/heads/rota` point at commits, and `refs/tags/v1` points at an object of type `tag`. The directory copy in `r7` became an annotated tag, and `git cat-file -p v1` shows why that is the right choice: a tag object has room for the tagger and the moment of tagging, and an `svn` tag copy has both — a person made it, at a time. The tagger line here reads `J Lerner <jl@example.invalid>` with the timestamp of `r7`, so the tag carries the same provenance as the commits.

The last pair of commands is the empty directory. `git ls-tree main` prints the top-level tree of the branch tip: three blobs with mode `100644` and, on the last line, mode `040000` and type `tree` for `logs`. So the directory survived. `git ls-tree main:logs` says how: the tree contains one entry, a blob called `.gitkeep` whose object id is `e69de29bb2d1d6434b8b29ae775ad8c2e48c5391` — the empty blob, which has that same id in every Git repository on earth. Git stores trees of files; a tree with no entries has no path that can name it, so an empty directory simply cannot be represented. An importer has two options and must pick one for the whole conversion: drop empty directories silently, or keep them by adding a file. The `.gitkeep` name is a convention with no special meaning to Git — the same job is done by any file, and [[attributes-and-portability]] has more on conventions that only look like features. Either choice is defensible; an unrecorded choice is not, because the old team will ask what happened to `logs` on the day after the cut-over.

Finally `git log --oneline rota` shows the branch: its own commit on top of `trunk: a third entry`, which is the commit that came from `r5`. The inventory said `r6` was a copy of `/trunk@5`, and the branch's base in the import agrees. That is the branch-shape check, and it is the one that catches an importer that attached a branch to the wrong revision.

## CVS: five revisions, two commits

```console runnable
$ cat foreign/cvs/inventory.txt
# cvs module: yard, one file at a time, no changesets
# file          rev   date                 author  state
entry1.md       1.1   2026-08-04 10:00:02  jl      Exp
entry2.md       1.1   2026-08-04 10:00:05  jl      Exp
old.md          1.1   2026-08-04 10:00:07  jl      Exp
entry1.md       1.2   2026-08-06 11:30:00  pm      Exp
old.md          1.2   2026-08-06 11:30:04  pm      dead   (moved to Attic)
# symbolic name: REL_1_0 -> entry1.md:1.2, entry2.md:1.1

$ grep -c "^[a-z]" foreign/cvs/inventory.txt
5

$ git -C imports/cvs.git rev-list --count --all
2

$ git -C imports/cvs.git log --format="%h %ad %an %s" --date=short
5c04b0c 2026-08-06 P Mehra revise entry1 and retire old.md
b9d2e43 2026-08-04 J Lerner the first three files

$ git -C imports/cvs.git log --name-status --format="%h %s"
5c04b0c revise entry1 and retire old.md

M	entry1.md
D	old.md
b9d2e43 the first three files

A	entry1.md
A	entry2.md
A	old.md

$ git -C imports/cvs.git for-each-ref --format="%(objectname:short) %(refname) %(objecttype)" refs/tags
5c04b0c refs/tags/REL_1_0 commit
```

The CVS inventory has no revision numbers for the project, because CVS has none. It versions each file on its own: `entry1.md` went to `1.1` and later `1.2`, `entry2.md` has only `1.1`, and `old.md` went to `1.2` in a state the inventory calls `dead`, which is CVS's way of saying the file was deleted and its history moved to a directory called the Attic. The symbolic name at the bottom — `REL_1_0` — is CVS's tag: a label attached to one revision **of each file**, listed here as `entry1.md:1.2` and `entry2.md:1.1`.

So the two counts disagree, and the capture puts them side by side deliberately. `grep -c "^[a-z]"` counts the inventory's revision lines, ignoring the comment lines that start with a hash: five. `git rev-list --count --all` counts the commits in the import: two. Neither number is wrong. An importer has to invent changesets that CVS never recorded, by grouping file revisions that share an author and a message and happened close together in time; the first three revisions, 10:00:02 to 10:00:07 on 2026-08-04, became one commit, and the two revisions at 11:30 on 2026-08-06 became another. The grouping is a judgement, the importer's window is a setting, and the only way to know what it decided is to count. An import whose commit count equals the revision count grouped nothing and has turned a day's work into five commits; one with far fewer commits than expected has swallowed unrelated changes into one.

`git log --name-status` shows what each invented commit contains. The older commit adds three files, all `A`. The newer one shows `M entry1.md` and `D old.md`: the dead revision became an ordinary Git deletion, which is the right answer — Git records a deletion in the tree and keeps the file's history reachable through its earlier commits, so there is no Attic to carry over and nothing to look for after the conversion.

The last two commands compare the two tags this handover produced. In the CVS import, `for-each-ref` on `refs/tags` reports `REL_1_0` with object type `commit`: it is a lightweight tag, a ref that points straight at a commit, with no tagger and no date. In the Subversion import, the same query reported type `tag`. The difference is not sloppiness; it follows from the sources. A CVS symbolic name carries no author and no timestamp, so there is nothing to put in a tag object, and a lightweight tag is the honest representation. A Subversion tag copy carries both, so an annotated tag preserves them. When your plan says the tags must survive, say which **kind** you expect, per source system, because `git describe` and the release tooling in [[signing-and-releases]] treat the two differently.

## Perforce: changelists and file types

```console runnable
$ cat foreign/p4/inventory.txt
# perforce depot path //depot/yard/...
# change  date        user  description
41        2026-08-05  jl    first two entries
42        2026-08-06  pm    a script, +x filetype
43        2026-08-07  pm    third entry
# p4 user records carried no address; the import synthesised one per user

$ git -C imports/p4.git log --format="%h %an <%ae> %s"
f1fa37b pm <pm@depot.invalid> third entry
b9771c6 pm <pm@depot.invalid> a script, +x filetype
851d47c jl <jl@depot.invalid> first two entries

$ git -C imports/p4.git log --format="%h change=%(trailers:key=Change,valueonly=true,separator=%x20)"
f1fa37b change=43
b9771c6 change=42
851d47c change=41

$ git -C imports/p4.git ls-tree main
100644 blob 170f9ce535f16eb23f5c0dbd04bca6e8e35db3e2	entry1.md
100644 blob d7c1631d13a25481f0d60444095b53bb5fdd5b2f	entry2.md
100644 blob 8e3034a59498d869e380b88c0004c6118a200bb8	entry3.md
100755 blob 5f8d6c5086e7e1ba684710462e2587ad51cfdf38	run.sh
```

A Perforce changelist is already a changeset — numbered 41, 42, 43 here, and global to the depot — so the commit count matches the inventory line for line and the trailer check is exact: `%(trailers:key=Change,valueonly=true,separator=%x20)` prints 43, 42 and 41 against the three commits. Of the five systems in this handover, this is the one whose shape maps onto Git almost directly.

The authorship is the part to inspect. `git log --format="%h %an <%ae> %s"` shows `jl <jl@depot.invalid>` and `pm <pm@depot.invalid>`. Perforce stores a user name and this handover's user records carried no address, so the importer synthesised one per user from a domain that cannot resolve. That is better than inventing a real-looking address, and it leaves a greppable marker: the `.invalid` top-level domain is reserved for exactly this, so a single search tells you how many commits still need a real identity before the repository is published. The fix belongs to a later lesson in this module, which maps identities during the rewrite; the check belongs here, because an import nobody counted is an import that gets published with `jl` as somebody's name for the next decade.

`git ls-tree main` carries the other Perforce-specific check. `run.sh` has mode `100755` and the other three files have `100644`, so the `+x` filetype in changelist 42 arrived as a Git executable bit. That is the end of the good news about file metadata. Git has exactly five modes: `100644` for a file, `100755` for an executable file, `120000` for a symbolic link, `160000` for a submodule reference and `040000` for a tree. Everything else a foreign system might attach to a path — Perforce filetypes beyond the executable bit, Subversion properties, file locks, keyword expansion — has nowhere to go. Some of it can be rebuilt on the Git side as attributes, which is what [[attributes-and-portability]] is for; the rest has to be written down as lost in the migration plan, with the date it stopped mattering.

## Mercurial and Bazaar: names and renames

```console runnable
$ cat foreign/hg/inventory.txt
# mercurial repository: yard
# rev  node      branch    bookmark  author                      summary
0      4b1c9ad1  default             J Lerner <jl@example.invalid>  first entry
1      7f2d0c84  default             J Lerner <jl@example.invalid>  second entry
2      b3a71e55  release             P Mehra <pm@example.invalid>   the release line
3      c90de412  default   topic     P Mehra <pm@example.invalid>   a bookmarked head
# a named branch and a bookmark are different things in mercurial
# rev 2 sits on a branch started at rev 1; rev 3 carries default on from rev 1

$ git -C imports/hg.git log --oneline --all --graph
* 045f418 a bookmarked head
| * 130e84f the release line
|/
* 295bcce second entry
* b132ce3 first entry

$ git -C imports/hg.git for-each-ref --format="%(objectname:short) %(refname:short)" refs/heads
045f418 main
130e84f release
045f418 topic

$ test "$(git -C imports/hg.git rev-parse main)" = "$(git -C imports/hg.git rev-parse topic)" && print "one commit, two names"
one commit, two names

$ cat foreign/bzr/inventory.txt
# bazaar branch: yard
# revno  date        committer                      change
1        2026-08-02  J Lerner <jl@example.invalid>  add entry1.md, add logs/
2        2026-08-04  J Lerner <jl@example.invalid>  rename entry1.md => notes/entry1.md
3        2026-08-06  P Mehra <pm@example.invalid>   add notes/entry2.md
# bazaar versions directories and tracks file ids, so the rename is recorded, not guessed

$ git -C imports/bzr.git log --format="%h %s" --name-status -M
63baf93 add notes/entry2.md

A	notes/entry2.md
b9da065 rename entry1.md to notes/entry1.md

R100	entry1.md	notes/entry1.md
19801dd add entry1.md and logs/

A	entry1.md
A	logs/.gitkeep

$ git -C imports/bzr.git log --follow --format="%h %s" -- notes/entry1.md
b9da065 rename entry1.md to notes/entry1.md
19801dd add entry1.md and logs/

$ git -C imports/bzr.git ls-tree main
040000 tree d564d0bc3dd917926892c55e3706cc116d5b165e	logs
040000 tree 4654b31865d101f07cfe7c6e7cb94f4ac1628f06	notes
```

Mercurial's inventory is the richest of the five, and the import flattens part of it. The changeset table has a rev number, a node id, a branch, a bookmark, an author already in Git's own form, and a summary. Revisions 0, 1 and 3 are on the branch called `default`, revision 2 is on a named branch called `release`, and revision 3 additionally carries a bookmark called `topic`.

`git log --oneline --all --graph` shows the shape after conversion: `a bookmarked head` on one line of development and `the release line` on another, both descending from `second entry`. That matches the inventory's note. Then `git for-each-ref` on `refs/heads` prints the three branches with their object ids, and two of the ids are identical — `045f418` for both `main` and `topic`. The `test` command makes the point without eyeballing: `git rev-parse main` and `git rev-parse topic` resolve to the same full object id, so this is one commit with two names.

That is the loss. In Mercurial a named branch is a permanent property recorded **in** each changeset, while a bookmark is a movable label that travels with your work, much closer to a Git branch; the two are different kinds of thing. After the import both are `refs/heads/*`, and nothing in a Git ref says which it used to be. There is no Git feature to recover it, so the plan has to carry the decision: either the names are enough for everyone who will use the repository, or the importer encodes the distinction in the names — a prefix for the old named branches, say — and the mapping is published with the repository. Mercurial's closed branches raise the same question one step further: a closed branch is still in the history, and a Git branch is only a pointer, so a closed branch either arrives as an ordinary branch nobody will ever push to, or does not arrive at all.

Bazaar's inventory is the simplest and still has one trap each way. Its `revno` column is a per-branch sequence number: revision 2 is the second commit on this branch, and there is no equivalent in Git at all. A Git commit's identity is its object id, and while `git rev-list --count` will happily tell you how many commits are reachable, that is a count and not a name: it changes with the branch you count from and with any rewrite. Bazaar revnos in old bug reports and changelogs will not resolve against the import, which makes the commit map one of the migration's deliverables rather than a nice extra.

The rename goes the other way: Bazaar tracks a file id per path, so revision 2 **recorded** that `entry1.md` became `notes/entry1.md`. Git records no such thing. `git log --name-status -M` shows `R100 entry1.md notes/entry1.md`, and that line is computed, not read: `-M` asks Git to compare the trees either side of the commit and report pairs that look like renames, and `R100` means the similarity came out at 100 per cent because the content is byte-identical. `git log --follow -- notes/entry1.md` uses the same machinery to walk one path across the rename, and it finds both commits, including the one from before the file had that name. For this history the detection is perfect. For a commit that renames a file **and** edits it heavily, the score drops and the rename may not be reported at all, which is why an import from a system that records renames should be spot-checked with `-M` on the commits the old log says were renames, rather than assumed.

## The conversion checks

```console runnable
$ for n in svn cvs p4 hg bzr; do printf "%-4s %2d commits  %2d refs\n" "$n" "$(git -C imports/$n.git rev-list --count --all)" "$(git -C imports/$n.git for-each-ref | wc -l)"; done
svn   4 commits   3 refs
cvs   2 commits   2 refs
p4    3 commits   1 refs
hg    4 commits   3 refs
bzr   3 commits   1 refs

$ for n in svn cvs p4 hg bzr; do printf "%-4s %s\n" "$n" "$(git -C imports/$n.git log --all --format="%an <%ae>" | sort -u | paste -sd"; " -)"; done
svn  J Lerner <jl@example.invalid>;P Mehra <pm@example.invalid>
cvs  J Lerner <jl@example.invalid>;P Mehra <pm@example.invalid>
p4   jl <jl@depot.invalid>;pm <pm@depot.invalid>
hg   J Lerner <jl@example.invalid>;P Mehra <pm@example.invalid>
bzr  J Lerner <jl@example.invalid>;P Mehra <pm@example.invalid>

$ for n in svn cvs p4 hg bzr; do printf "%-4s %s\n" "$n" "$(git -C imports/$n.git for-each-ref --format="%(refname:short)" | paste -sd" " -)"; done
svn  main rota v1
cvs  main REL_1_0
p4   main
hg   main release topic
bzr  main

$ for n in svn cvs p4 hg bzr; do printf "%-4s %s\n" "$n" "$(git -C imports/$n.git ls-tree -r --name-only main | grep gitkeep | paste -sd" " -)"; done
svn  logs/.gitkeep
cvs
p4
hg
bzr  logs/.gitkeep

$ git -C imports/p4.git ls-tree -r main | grep 100755
100755 blob 5f8d6c5086e7e1ba684710462e2587ad51cfdf38	run.sh

$ git -C imports/bzr.git log --diff-filter=R -M --name-status --format="%h"
b9da065

R100	entry1.md	notes/entry1.md

$ for n in svn cvs p4 hg bzr; do git -C imports/$n.git fsck --full; printf "%-4s fsck %s\n" "$n" "$?"; done
svn  fsck 0
cvs  fsck 0
p4   fsck 0
hg   fsck 0
bzr  fsck 0

$ du -sk foreign imports
48	foreign
1064	imports
```

That is the whole verification pass, in seven commands over five repositories, and every one of them is a loop you can keep.

- The commit and ref counts. `git rev-list --count --all` counts commits reachable from every ref, and `git for-each-ref | wc -l` counts the refs. Four and three for Subversion, two and two for CVS, three and one for Perforce, four and three for Mercurial, three and one for Bazaar. These are the numbers to agree with the old team **before** the cut-over, because they are the only ones everybody can check.
- The identities. The second loop prints the distinct author identities per import, joined with a semicolon. Four of the five imports show mapped names and addresses; the Perforce one shows the synthesised `jl <jl@depot.invalid>` and `pm <pm@depot.invalid>`. A line with an identity you do not recognise is a line to fix now, while the rewrite is still cheap.
- The ref names. The third loop prints every ref name per import: `main rota v1` for Subversion, `main REL_1_0` for CVS, `main` for Perforce, `main release topic` for Mercurial, `main` for Bazaar. This is where a foreign name that Git will not accept shows up as a missing or mangled ref, and `git check-ref-format` is the command that says why — a name with a space, a colon, a trailing dot or two consecutive dots in it cannot be a Git ref and has to be renamed by the importer.
- The placeholders. The fourth loop looks for the empty-directory markers, and prints `logs/.gitkeep` for Subversion and Bazaar and an empty field for the other three. The blank lines are as informative as the hits: they say those three imports had no empty directories to keep, or dropped them.
- The modes. `git ls-tree -r main | grep 100755` finds every executable file. One line, `run.sh`, in the Perforce import.
- The renames. `git log --diff-filter=R -M --name-status` selects only commits with a detected rename. One commit, `b9da065`, with the `R100` line under it.
- The integrity check. `git fsck --full` over all five prints nothing and exits 0 each time, which says the object databases are internally consistent — that every tree and commit refers to objects that exist and hash to their ids. It is the last thing to run before you publish anything and the first thing to run when a conversion looks strange; [[maintenance-and-integrity]] goes through what it reports when the answer is not silence.

`du -sk` closes the lesson with the only number the old team never asks about and the new hosting always does: 48 kilobytes of handover paper and a megabyte of imported history.

## The plan

A migration plan is a document, and these checks are its acceptance criteria. The shape that survives contact with a real cut-over is this one.

1. **Freeze the question, not the server.** Write down what the old system records that Git does not, before touching a tool. The table below is that list for these five systems.
2. **Take the inventory.** One file per system, in the old system's own idiom, produced by the team that still runs it. It is the only evidence you will have about the source once the server is off.
3. **Agree the author map.** Userids to names and addresses, signed off by someone who knows the people. An import is the last cheap moment to fix an identity.
4. **Do a trial import and run every check in this lesson.** Counts, identities, ref names, tag kinds, placeholders, modes, renames, `fsck`.
5. **Decide and record what is lost.** Revision numbers, revnos, branch-versus-bookmark, filetypes, properties, locks. Each one gets a line saying what replaces it, or that nothing does.
6. **Rehearse the cut-over, then import again from scratch.** The trial import's object ids are not the final import's object ids unless the input is byte-identical, so nobody may build on the trial. Say so in the plan, loudly.
7. **Keep the old system readable.** Read-only, not deleted, for as long as anyone might cite a revision number at you. Publish the commit map beside it.

| The old system records | What Git can hold | The check |
| --- | --- | --- |
| Subversion userid | author name and address | `git log --format="%an <%ae>"` against the author map |
| Subversion revision number | nothing by itself | a trailer per commit, read with `%(trailers:key=…)` |
| Subversion tag copy | annotated tag object with tagger and date | `git for-each-ref --format="%(objecttype)"` reports `tag` |
| Subversion or Bazaar empty directory | nothing | a placeholder blob, found with `git ls-tree -r --name-only` |
| CVS per-file revisions | commits over whole trees | revision lines counted against `git rev-list --count --all` |
| CVS symbolic name | lightweight tag, no tagger | `git for-each-ref --format="%(objecttype)"` reports `commit` |
| CVS dead revision in the Attic | an ordinary deletion | `git log --name-status` shows `D` |
| Perforce changelist number | a trailer per commit | `%(trailers:key=Change,valueonly=true)` |
| Perforce executable filetype | mode `100755` | `git ls-tree -r` |
| Perforce filetypes, Subversion properties, locks | nothing | recorded as lost, with what replaces it |
| Mercurial named branch and bookmark | branch refs, indistinguishable | `git for-each-ref refs/heads`, plus the published mapping |
| Bazaar revno | nothing | commit count, plus the published commit map |
| Bazaar recorded rename | a rename detected by similarity | `git log -M --name-status` reports `R100` |

Nothing above writes an import. The next lesson in this module takes the stream format every one of these tools eventually speaks and builds a repository out of it by hand, which is also how you fix a conversion whose authors, branches or tags came out wrong — and [[git-internals]] is the lesson to re-read first if the trees and modes in the table still look like magic.

```task
id: fsm-count-the-conversions
title: Count what came across
goal: |
  `~/lab/migration-and-history-repair/counts` holds the handover pack: `foreign` with one inventory per old system, and `imports` with the five bare Git repositories somebody made from them.

  Produce the numbers the old team can check, in the order `svn cvs p4 hg bzr`, and write four files in the lab directory:

  - `counts.txt`: one line per import, the import's name and the number of commits reachable from all of its refs, separated by a space;
  - `refs.txt`: one line per import, the import's name and the number of refs it has;
  - `total.txt`: the total number of commits across all five imports, on one line;
  - `fsck.txt`: the single word `clean` if a full integrity check of all five imports passes, or `dirty` if any of them fails.
hints:
  - 'The import directories are named after the system: `imports/svn.git`, `imports/cvs.git` and so on, and `git -C <dir>` runs a command in one of them.'
  - '`git rev-list --count --all` counts commits reachable from every ref; `git for-each-ref | wc -l` counts the refs themselves.'
  - 'Add the counts up in the shell as you go, with an arithmetic expansion, rather than reading the file back.'
  - 'A full integrity check is `git fsck --full`; it prints nothing and exits 0 when it is happy, so test its status and not its output.'
checks:
  - name: The commit counts are the agreed ones
    run: "cd /home/learner/lab/migration-and-history-repair/counts && cat counts.txt | xargs"
    expect: "svn 4 cvs 2 p4 3 hg 4 bzr 3"
  - name: And so are the ref counts
    run: "cd /home/learner/lab/migration-and-history-repair/counts && cat refs.txt | xargs"
    expect: "svn 3 cvs 2 p4 1 hg 3 bzr 1"
  - name: The total is the sum of the five
    run: "cd /home/learner/lab/migration-and-history-repair/counts && cat total.txt"
    expect: "16"
  - name: Every object database is consistent
    run: "cd /home/learner/lab/migration-and-history-repair/counts && cat fsck.txt"
    expect: "clean"
setup: |
  PLAN_DIR=/home/learner/lab/migration-and-history-repair/counts
  @include shared/plan-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/counts
  : > counts.txt
  : > refs.txt
  total=0
  for n in svn cvs p4 hg bzr; do
    c=$(git -C imports/$n.git rev-list --count --all)
    printf '%s %s\n' "$n" "$c" >> counts.txt
    printf '%s %s\n' "$n" "$(git -C imports/$n.git for-each-ref | wc -l)" >> refs.txt
    total=$((total + c))
  done
  printf '%s\n' "$total" > total.txt
  state=clean
  for n in svn cvs p4 hg bzr; do
    git -C imports/$n.git fsck --full > /dev/null 2>&1 || state=dirty
  done
  printf '%s\n' "$state" > fsck.txt
```

```task
id: fsm-check-the-authors
title: Check the identities against the author map
goal: |
  `~/lab/migration-and-history-repair/names` holds the same handover pack. Two of the imports need their authorship checked: the Subversion one, which had an author map to work from, and the Perforce one, which did not.

  Write four files in the lab directory:

  - `svn.txt`: the distinct author identities in the Subversion import, one per line, sorted, each written as the name followed by the address in angle brackets;
  - `cmt.txt`: the distinct committer identity of the same import, in the same form;
  - `p4.txt`: the distinct author addresses in the Perforce import, one per line, sorted;
  - `mapped.txt`: the single word `yes` if every address in `svn.txt` appears in the handover's Subversion author map, or `no` if any of them does not.
hints:
  - '`git log --all --format=...` walks every ref; `%an` and `%ae` are the author name and address, `%cn` and `%ce` the committer ones.'
  - 'Pipe through `sort -u` to get distinct lines in a fixed order.'
  - 'The author map is `foreign/svn/authors.txt`, and `grep -q` is enough to test one address against it.'
  - 'Cut the address out of each identity line on the angle brackets, and remember the import ran under its own committer identity.'
checks:
  - name: The Subversion authors are the mapped people
    run: "cd /home/learner/lab/migration-and-history-repair/names && cat svn.txt | xargs"
    expect: "J Lerner <jl@example.invalid> P Mehra <pm@example.invalid>"
  - name: And the committer is whoever ran the import
    run: "cd /home/learner/lab/migration-and-history-repair/names && cat cmt.txt"
    expect: "Import <import@example.invalid>"
  - name: The Perforce addresses were synthesised
    run: "cd /home/learner/lab/migration-and-history-repair/names && cat p4.txt | xargs"
    expect: "jl@depot.invalid pm@depot.invalid"
  - name: Every Subversion address is in the map
    run: "cd /home/learner/lab/migration-and-history-repair/names && cat mapped.txt"
    expect: "yes"
setup: |
  PLAN_DIR=/home/learner/lab/migration-and-history-repair/names
  @include shared/plan-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/names
  git -C imports/svn.git log --all --format='%an <%ae>' | sort -u > svn.txt
  git -C imports/svn.git log --all --format='%cn <%ce>' | sort -u > cmt.txt
  git -C imports/p4.git log --all --format='%ae' | sort -u > p4.txt
  miss=0
  for a in $(cut -d'<' -f2 svn.txt | tr -d '>'); do
    grep -q "$a" foreign/svn/authors.txt || miss=1
  done
  if [ "$miss" -eq 0 ]; then
    printf 'yes\n' > mapped.txt
  else
    printf 'no\n' > mapped.txt
  fi
```

```task
id: fsm-tags-and-branches
title: Say what kind of ref each name arrived as
goal: |
  `~/lab/migration-and-history-repair/shapes` holds the same handover pack. The Subversion and CVS imports each produced one tag, and they are not the same kind of object; the Mercurial import produced three branches, and two of them are not what they look like.

  Write four files in the lab directory:

  - `tags.txt`: one line per tag in the Subversion and CVS imports, Subversion first, each line the import's name, the tag's short name and the type of object the ref points at, separated by spaces;
  - `heads.txt`: the short names of the Mercurial import's branches, in the order `git for-each-ref` reports them, on a single space-separated line;
  - `same.txt`: the single word `same` if that import's `main` and `topic` resolve to one commit, or `different` if they do not;
  - `tagger.txt`: the tagger of the Subversion import's tag, as the name followed by the address in angle brackets.
hints:
  - '`git for-each-ref --format="%(refname:short) %(objecttype)" refs/tags` answers the first and part of the fourth file.'
  - 'A lightweight tag points straight at a commit; an annotated tag points at an object of its own.'
  - '`%(taggername)` and `%(taggeremail)` are empty for a lightweight tag, and the second one already brings its angle brackets.'
  - '`git rev-parse <name>` prints the full object id a name resolves to, which makes the comparison a string test.'
checks:
  - name: The two tags are different kinds of object
    run: "cd /home/learner/lab/migration-and-history-repair/shapes && cat tags.txt | xargs"
    expect: "svn v1 tag cvs REL_1_0 commit"
  - name: Every Mercurial name arrived as a branch
    run: "cd /home/learner/lab/migration-and-history-repair/shapes && cat heads.txt"
    expect: "main release topic"
  - name: And two of them are one commit
    run: "cd /home/learner/lab/migration-and-history-repair/shapes && cat same.txt"
    expect: "same"
  - name: The annotated tag kept its tagger
    run: "cd /home/learner/lab/migration-and-history-repair/shapes && cat tagger.txt"
    expect: "J Lerner <jl@example.invalid>"
setup: |
  PLAN_DIR=/home/learner/lab/migration-and-history-repair/shapes
  @include shared/plan-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/shapes
  : > tags.txt
  for n in svn cvs; do
    git -C imports/$n.git for-each-ref --format="$n %(refname:short) %(objecttype)" refs/tags >> tags.txt
  done
  git -C imports/hg.git for-each-ref --format='%(refname:short)' refs/heads | paste -sd' ' - > heads.txt
  if [ "$(git -C imports/hg.git rev-parse main)" = "$(git -C imports/hg.git rev-parse topic)" ]; then
    printf 'same\n' > same.txt
  else
    printf 'different\n' > same.txt
  fi
  git -C imports/svn.git for-each-ref --format='%(taggername) %(taggeremail)' refs/tags/v1 > tagger.txt
```

```task
id: fsm-kept-and-modes
title: Find the placeholders, the mode and the rename
goal: |
  `~/lab/migration-and-history-repair/kept` holds the same handover pack. Two of the old systems versioned directories, one of them had an executable file, and one of them recorded a rename.

  Write four files in the lab directory:

  - `kept.txt`: one line for every placeholder file an import kept where the old system had an empty directory, Subversion first, each line the import's name and the path;
  - `mode.txt`: the mode of `run.sh` on the Perforce import's default branch;
  - `rename.txt`: the status word Git prints for the rename in the Bazaar import, similarity score included;
  - `empty.txt`: the object id of the Subversion import's placeholder blob.
hints:
  - '`git ls-tree -r --name-only main` lists every path in the branch tip, and the placeholder is a hidden file.'
  - '`git ls-tree <rev> <path>` prints the mode in its first field.'
  - '`git log --diff-filter=R -M --name-status` shows only commits with a detected rename, and the status word is on the name line.'
  - '`git rev-parse <rev>:<path>` prints the object id of a blob inside a commit.'
checks:
  - name: Both placeholders are there
    run: "cd /home/learner/lab/migration-and-history-repair/kept && cat kept.txt | xargs"
    expect: "svn logs/.gitkeep bzr logs/.gitkeep"
  - name: The executable filetype arrived as a mode
    run: "cd /home/learner/lab/migration-and-history-repair/kept && cat mode.txt"
    expect: "100755"
  - name: The rename came out identical
    run: "cd /home/learner/lab/migration-and-history-repair/kept && cat rename.txt"
    expect: "R100"
  - name: And the placeholder is the empty blob
    run: "cd /home/learner/lab/migration-and-history-repair/kept && cat empty.txt"
    expect: "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391"
setup: |
  PLAN_DIR=/home/learner/lab/migration-and-history-repair/kept
  @include shared/plan-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/kept
  : > kept.txt
  for n in svn bzr; do
    git -C imports/$n.git ls-tree -r --name-only main | grep gitkeep | sed "s|^|$n |" >> kept.txt
  done
  git -C imports/p4.git ls-tree main run.sh | cut -d' ' -f1 > mode.txt
  git -C imports/bzr.git log --diff-filter=R -M --name-status --format='' | grep -o 'R[0-9]*' > rename.txt
  git -C imports/svn.git rev-parse main:logs/.gitkeep > empty.txt
```

```quiz
id: fsm-listed-not-installed
question: "`git help -a` lists `svn` and `p4` under Interacting with Others, but `git svn --version` answers that `svn` is not a git command and `man -w git-svn` says there is no manual entry. What does that pair of results mean?"
options:
  - id: a
    text: "The help index lists the commands Git knows about, and these two ship in separate packages that are not installed here — which is why their manual pages are missing too"
    correct: true
  - id: b
    text: "The Subversion and Perforce bridges were removed from Git and the help index is out of date"
  - id: c
    text: "Both commands need a server to be configured before they will run at all"
  - id: d
    text: "The commands exist but refuse `--version`, which is why they report themselves as unknown"
explanation: |
  The index comes from Git's own list of commands and their one-line descriptions; it says nothing about what is on this machine. `git svn` is a Perl program and `git p4` a Python one, and both are packaged apart from Git along with their manual pages. Two commands show the contrast: `git quiltimport --version` also fails, but it fails with an unknown-option error and its own usage text, which only an installed command can print, and `man -w` prints real paths for `git-fast-import`, `git-fast-export` and `git-filter-branch`. On this machine you can write and read import streams and rewrite history; you cannot talk to a Subversion or Perforce server.
```

```quiz
id: fsm-five-revisions-two-commits
question: "The CVS inventory lists five file revisions and the import has two commits. Which number is wrong?"
options:
  - id: a
    text: "Neither — CVS versions each file separately, so the importer had to group revisions into changesets, and the grouping is a judgement the count is there to check"
    correct: true
  - id: b
    text: "The import's: a faithful conversion makes one commit per file revision, so five commits were expected"
  - id: c
    text: "The inventory's: it lists every revision twice, once for the file and once for the symbolic name"
  - id: d
    text: "The import's: three revisions went missing, which the deleted file explains"
explanation: |
  CVS has no changesets at all. An importer invents them by grouping file revisions that share an author and a message and happened close together, and its window is a setting. Here the three revisions between 10:00:02 and 10:00:07 became one commit and the two at 11:30 became another. Count both numbers and expect them to differ: a commit count equal to the revision count means nothing was grouped, and a count far below the expectation means unrelated changes were swallowed into one commit. The deleted file did not go missing — `git log --name-status` shows it as an ordinary `D`, with its history still reachable from the earlier commit.
```

```quiz
id: fsm-branch-or-bookmark
question: "The Mercurial import has `main`, `release` and `topic`, and `git rev-parse` shows `main` and `topic` resolving to the same object id. What was lost, and what can be done about it?"
options:
  - id: a
    text: "The difference between a named branch and a bookmark: both arrive as `refs/heads/*`, nothing in a Git ref records which it was, so the mapping has to be published with the repository or encoded in the names"
    correct: true
  - id: b
    text: "Nothing — a bookmark is a Git branch, so the two refs are a faithful conversion of one name"
  - id: c
    text: "A commit: `topic` should have had its own changeset, and the shared id shows the import collapsed two of them"
  - id: d
    text: "The branch ordering, which `git for-each-ref` can restore with `--sort=creatordate`"
explanation: |
  In Mercurial a named branch is recorded in each changeset and stays with it, while a bookmark is a movable label much closer to a Git branch. The inventory distinguishes them in separate columns; `refs/heads` cannot. No Git option recovers the distinction, so it belongs in the migration plan: either the names alone are enough for the people who will use the repository, or the importer gives the old named branches a prefix and the mapping is published. No commit was lost — rev 3 is one changeset that carried both the branch `default` and the bookmark `topic`, which is exactly why two refs point at one commit.
```

```quiz
id: fsm-empty-directory-placeholder
question: "The Subversion import's `logs` directory contains a single file called `.gitkeep` whose object id is the empty blob. Why did the importer add a file nobody asked for?"
options:
  - id: a
    text: "Because Git stores trees of files: a directory with no entries has no path that can name it, so keeping an empty directory means putting something in it"
    correct: true
  - id: b
    text: "Because `.gitkeep` is a Git feature that marks a directory as tracked while leaving it empty"
  - id: c
    text: "Because Subversion stores an empty file in every directory, and the import copied it faithfully"
  - id: d
    text: "Because Git creates the empty blob automatically the first time a tree is written with no entries in it"
explanation: |
  Git's trees record file entries; there is no object for a directory on its own, so an importer facing an empty directory has exactly two choices and must apply one of them to the whole conversion: drop it, or add a file. The name `.gitkeep` is a convention with no special meaning — any file would do the same job, and `ls-tree` shows this one is the empty blob, `e69de29bb2d1d6434b8b29ae775ad8c2e48c5391`, which has that id in every Git repository. Either choice is defensible; the one that causes trouble is the choice nobody wrote down, when the old team asks on the day after the cut-over what happened to the directory.
```
