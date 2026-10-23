---
id: conflict-styles-and-renames
title: Conflict styles and rename conflicts
summary: "The default conflict markers show you two answers and hide the question. zdiff3 adds the merge base between them, so you can see what each side changed rather than guessing, and it keeps the lines both sides agree on out of the conflict. Then the conflicts that have no markers at all: a file one side renamed and the other deleted, a file one side changed and the other deleted, two sides that added the same path, a binary file, and a path that is a file on one side and a directory on the other."
minutes: 60
objectives:
  - "Read the default conflict markers and name what they leave out"
  - "Set merge.conflictStyle to zdiff3 and recreate a conflict in another style with git checkout --conflict"
  - "Read a conflicted file and a merge commit as a combined diff"
  - "Resolve a rename/delete conflict, keeping or dropping the renamed file deliberately"
  - "Resolve modify/delete, add/add and binary conflicts, and know which stages exist in each"
  - "Resolve a file/directory conflict and explain the path Git invented for it"
sources:
  - title: "git-merge, How conflicts are presented"
    url: https://git-scm.com/docs/git-merge#_how_conflicts_are_presented
  - title: "git-config, merge.conflictStyle"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-mergeconflictStyle
  - title: "git-diff, Combined diff format"
    url: https://git-scm.com/docs/diff-format#_combined_diff_format
resources:
  - title: "git-checkout, --conflict"
    url: https://git-scm.com/docs/git-checkout#Documentation/git-checkout.txt---conflictltstylegt
    kind: reference
    note: "Recreates a conflicted file from the index stages, in whichever style you ask for."
  - title: "Git 2.35 release notes, zdiff3"
    url: https://github.blog/open-source/git/highlights-from-git-2-35/
    kind: article
    note: "The release that added zdiff3, with the worked example that explains why the common lines move out."
---

## What the default markers leave out

A conflict is three files: the merge base, our version and theirs. [[branches-and-merging]] resolved them by editing what Git left in the working tree; this lesson is about reading that file properly, and about the conflicts that leave nothing to edit. The markers Git writes show you two of the three.

```console runnable
$ mkdir -p ~/lab/merge-engine/styles

$ cd ~/lab/merge-engine/styles

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Post the rota'

$ git switch -q -c night-rota

$ printf 'Wednesday: Night Baker\nSaturday: closed\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -a -m 'Put the night shift on Wednesday'

$ git switch main
Switched to branch 'main'

$ printf 'Wednesday: Day Baker\nSaturday: closed\n' >> rota.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Put the day shift on Wednesday'

$ git merge --no-edit night-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Automatic merge failed; fix conflicts and then commit the result.

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
<<<<<<< HEAD
Wednesday: Day Baker
=======
Wednesday: Night Baker
>>>>>>> night-rota
Saturday: closed

$ git ls-files -u
100644 7b34ed3a40cf1f60259011e31e6cf7aabce4576c 1	rota.md
100644 aa411ce1f715191a591b7183ab0a0f57f5c6deb1 2	rota.md
100644 f7f3a3d5fdf0225425593f8fb21f5f78902abc59 3	rota.md
```

`rota.md` has `main`'s Wednesday line between `<<<<<<< HEAD` and `=======`, `night-rota`'s between `=======` and `>>>>>>> night-rota`, and nothing about where either came from. `git ls-files -u` shows the index has all three versions — stage 1 the base, 2 ours, 3 theirs — but the file you are editing only quotes two of them.

For a line both sides *added*, as here, that is enough. For a line both sides *edited* it is not: "they changed the timeout to 30" and "we changed it to 60" look the same whether the base was 10, 30 or 60, and the one you need to know is whether your side changed it at all.

## Showing the base: diff3 and zdiff3

```console runnable
$ git checkout --conflict=diff3 rota.md
Recreated 1 merge conflict

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
<<<<<<< ours
Wednesday: Day Baker
Saturday: closed
||||||| base
=======
Wednesday: Night Baker
Saturday: closed
>>>>>>> theirs

$ git checkout --conflict=zdiff3 rota.md
Recreated 1 merge conflict

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
<<<<<<< ours
Wednesday: Day Baker
||||||| base
=======
Wednesday: Night Baker
>>>>>>> theirs
Saturday: closed

$ git config get merge.conflictStyle; echo "exit $?"
exit 1

$ git config set --local merge.conflictStyle zdiff3

$ git config get merge.conflictStyle
zdiff3

$ git merge --abort

$ git merge --no-edit night-rota
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
Automatic merge failed; fix conflicts and then commit the result.

$ cat rota.md
Monday: Day Baker
Tuesday: Day Baker
<<<<<<< HEAD
Wednesday: Day Baker
||||||| ab60521
=======
Wednesday: Night Baker
>>>>>>> night-rota
Saturday: closed

$ git merge-base main night-rota
ab60521eb326739a6e085c29059078263a3440c4
```

`git checkout --conflict=diff3 rota.md` rewrites the file from the index stages in the **diff3** style, which adds a third section: `||||||| base` and, under it, the base's version of the conflicted region. Here the base had nothing there, so the section is empty — which is itself the answer: both sides added, neither changed.

Look at what else moved. In diff3 each side's section is `Wednesday: …` **and** `Saturday: closed`, a line both sides added identically. The conflict grew to swallow a line nobody disagrees about.

`--conflict=zdiff3` is diff3 with that fixed. The **z** is for zealous: common lines at the start and end of the two sides are hoisted out of the conflicted region, so `Saturday: closed` sits below the markers as ordinary text and the conflict is the one line that is actually in dispute. You still get the `|||||||` section. On a real conflict in a real file this routinely turns forty marked-up lines into four.

Note that recreating the file changes the labels: `HEAD` and `night-rota` become `ours`, `base` and `theirs`, because `git checkout` is no longer quoting the merge's own idea of the two sides.

`merge.conflictStyle` makes the choice permanent. `git config get` prints nothing and exits 1 when it is unset — the default is the plain `merge` style — and `git config set --local merge.conflictStyle zdiff3` turns it on for this repository. Aborting and re-running the merge now writes zdiff3 markers from the start, this time labelled `HEAD`, the abbreviated merge base commit `ab60521`, and `night-rota`.

Most people set this once, globally, and never go back:

```sh
git config set --global merge.conflictStyle zdiff3
```

## A conflicted file is a combined diff

```console runnable
$ git diff
diff --cc rota.md
index aa411ce,f7f3a3d..0000000
--- a/rota.md
+++ b/rota.md
@@@ -1,4 -1,4 +1,9 @@@
  Monday: Day Baker
  Tuesday: Day Baker
++<<<<<<< HEAD
 +Wednesday: Day Baker
++||||||| ab60521
++=======
+ Wednesday: Night Baker
++>>>>>>> night-rota
  Saturday: closed

$ git diff --name-only --diff-filter=U
rota.md

$ printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker and Night Baker\nSaturday: closed\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' GIT_EDITOR=true git merge --continue
[main 5b6b939] Merge branch 'night-rota'

$ git show
commit 5b6b93916f2b2c6066e2974e595dc259393ccc43
Merge: 287403e 700df0a
Author: Hillside Bakery <bakery@example.com>
Date:   Wed Sep 23 07:00:00 2026 +0000

    Merge branch 'night-rota'

diff --cc rota.md
index aa411ce,f7f3a3d..9c6e540
--- a/rota.md
+++ b/rota.md
@@@ -1,4 -1,4 +1,4 @@@
  Monday: Day Baker
  Tuesday: Day Baker
- Wednesday: Day Baker
 -Wednesday: Night Baker
++Wednesday: Day Baker and Night Baker
  Saturday: closed

$ git show --stat
commit 5b6b93916f2b2c6066e2974e595dc259393ccc43
Merge: 287403e 700df0a
Author: Hillside Bakery <bakery@example.com>
Date:   Wed Sep 23 07:00:00 2026 +0000

    Merge branch 'night-rota'

 rota.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git log --oneline -1 -p --first-parent
5b6b939 Merge branch 'night-rota'
diff --git a/rota.md b/rota.md
index aa411ce..9c6e540 100644
--- a/rota.md
+++ b/rota.md
@@ -1,4 +1,4 @@
 Monday: Day Baker
 Tuesday: Day Baker
-Wednesday: Day Baker
+Wednesday: Day Baker and Night Baker
 Saturday: closed

$ git status --short
```

`git diff` with a conflict in progress does not print an ordinary diff. It prints a **combined diff** — `diff --cc`, two columns of markers instead of one — comparing the working tree against *both* parents at once. The first column is what changed relative to stage 2, the second relative to stage 3. A line marked `++` is in neither parent, which is why every conflict marker line is `++`: Git wrote them, so they come from nowhere.

`git diff --name-only --diff-filter=U` is the version to use in a script: just the unmerged paths.

After the conflict is resolved and committed, the same format explains the merge commit. `git show` on a merge prints a combined diff, and it shows **only** the paths that differ from every parent — that is, the paths where a human intervened. `rota.md` is there, with `-` against our side, ` -` against theirs and `++` for the line that exists in neither. Everything the merge took unchanged from one side is left out, which is what makes `git show` on a merge readable at all.

`git show --stat` gives the one-line summary. And `git log -p --first-parent` is the escape hatch when you want an ordinary diff: it treats the merge as a single change against the branch you were on.

## Conflicts with no markers in them

Content conflicts are the ones everyone meets. The rest of this lesson is the ones that have no markers to edit, because the disagreement is about whether the file should exist at all, or where, or what kind of thing it is.

```console runnable
$ mkdir -p ~/lab/merge-engine/kinds

$ cd ~/lab/merge-engine/kinds

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'Rack oven\nPreheat to 230\n' > rack.md

$ printf 'Keep the yard gate shut.\n' > notes.md

$ printf 'HBAK\0\1\2\3logo\0\0\n' > logo.bin

$ git add rack.md notes.md logo.bin

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ git switch -q -c drop-rack main; git rm -q rack.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Scrap the rack sheet'

$ git switch -q -c move-rack main; git mv rack.md rack-oven.md

$ printf 'Night crew: half load\n' >> rack-oven.md

$ GIT_AUTHOR_DATE='2026-09-21T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T08:00:00+00:00' git commit -q -a -m 'Rename and extend the rack sheet'

$ git switch -q -c drop-notes main; git rm -q notes.md

$ GIT_AUTHOR_DATE='2026-09-21T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T09:00:00+00:00' git commit -q -m 'Drop the notes'

$ git switch -q -c edit-notes main

$ printf 'Lock it at nine.\n' >> notes.md

$ GIT_AUTHOR_DATE='2026-09-21T10:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T10:00:00+00:00' git commit -q -a -m 'Add the locking time'

$ git switch -q -c sign-a main

$ printf 'Closed on Mondays.\n' > sign.md

$ git add sign.md

$ GIT_AUTHOR_DATE='2026-09-21T11:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T11:00:00+00:00' git commit -q -m 'Put up the Monday sign'

$ git switch -q -c sign-b main

$ printf 'Open every day.\n' > sign.md

$ git add sign.md

$ GIT_AUTHOR_DATE='2026-09-21T12:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T12:00:00+00:00' git commit -q -m 'Put up the open sign'

$ git switch -q -c logo-a main

$ printf 'HBAK\0\1\2\3LOGO-A\0\0\n' > logo.bin

$ GIT_AUTHOR_DATE='2026-09-21T13:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T13:00:00+00:00' git commit -q -a -m 'Redraw the logo'

$ git switch -q -c logo-b main

$ printf 'HBAK\0\1\2\3LOGO-B\0\0\0\n' > logo.bin

$ GIT_AUTHOR_DATE='2026-09-21T14:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T14:00:00+00:00' git commit -q -a -m 'Redraw the logo differently'

$ git switch -q -c file-stock main

$ printf 'Stock is counted on Fridays.\n' > stock

$ git add stock

$ GIT_AUTHOR_DATE='2026-09-21T15:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T15:00:00+00:00' git commit -q -m 'Note when stock is counted'

$ git switch -q -c dir-stock main; mkdir stock

$ printf 'Flour: 20 sacks\n' > stock/flour.md

$ printf 'Yeast: 4 tins\n' > stock/yeast.md

$ git add stock

$ GIT_AUTHOR_DATE='2026-09-21T16:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T16:00:00+00:00' git commit -q -m 'Count the stock in a directory'

$ git branch
* dir-stock
  drop-notes
  drop-rack
  edit-notes
  file-stock
  logo-a
  logo-b
  main
  move-rack
  sign-a
  sign-b
```

Five pairs of branches off one root, each pair arranged to disagree in a different way.

## A file one side renamed and the other deleted

```console runnable
$ git switch drop-rack
Switched to branch 'drop-rack'

$ git merge --no-edit move-rack
CONFLICT (rename/delete): rack.md renamed to rack-oven.md in move-rack, but deleted in HEAD.
CONFLICT (modify/delete): rack-oven.md deleted in HEAD and modified in move-rack.  Version move-rack of rack-oven.md left in tree.
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
DU rack-oven.md

$ git ls-files -u
100644 c8ee282997d1f6258e9aee3f10308874854c126e 1	rack-oven.md
100644 0b51a842a8bd848a96446394c5b08d2f1e61b40c 3	rack-oven.md

$ git status
On branch drop-rack
You have unmerged paths.
  (fix conflicts and run "git commit")
  (use "git merge --abort" to abort the merge)

Unmerged paths:
  (use "git add/rm <file>..." as appropriate to mark resolution)
	deleted by us:   rack-oven.md

no changes added to commit (use "git add" and/or "git commit -a")

$ ls
logo.bin
notes.md
rack-oven.md

$ cat rack-oven.md
Rack oven
Preheat to 230
Night crew: half load

$ git add rack-oven.md

$ git status --short
A  rack-oven.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' GIT_EDITOR=true git merge --continue
[drop-rack ed5b03a] Merge branch 'move-rack' into drop-rack

$ git show --stat
commit ed5b03ac5ba96725db1e8d8a9264c4f1f396fa11
Merge: 08b4419 deb94ac
Author: Hillside Bakery <bakery@example.com>
Date:   Tue Sep 22 07:00:00 2026 +0000

    Merge branch 'move-rack' into drop-rack

 rack-oven.md | 3 +++
 1 file changed, 3 insertions(+)
```

Two `CONFLICT` lines for one file. The first states the situation — `rack.md renamed to rack-oven.md in move-rack, but deleted in HEAD` — and the second is the shape it was reduced to: a modify/delete on the new name, with the branch's version left in the working tree.

`git status --short` says `DU`: **d**eleted by us, **u**nmerged by them. The long `git status` spells it out as `deleted by us: rack-oven.md`. The index has two stages, 1 and 3 — base and theirs — and no stage 2, because our side has no such file.

There is nothing to edit here. The question is only whether the file lives, and you answer it with the command that matches: `git add rack-oven.md` to keep it, `git rm rack-oven.md` to confirm the deletion. We keep it, the status turns to `A` for added, and the merge commits. `git show --stat` then shows the file arriving — three lines added, relative to the branch that had deleted it.

The rename detection is what makes this a decision rather than an accident. Without it the merge would have quietly deleted `rack.md` and quietly added `rack-oven.md`, and the fact that one *was* the other would never have been raised.

## A file one side changed and the other deleted

```console runnable
$ git switch drop-notes
Switched to branch 'drop-notes'

$ git merge --no-edit edit-notes
CONFLICT (modify/delete): notes.md deleted in HEAD and modified in edit-notes.  Version edit-notes of notes.md left in tree.
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
DU notes.md

$ git ls-files -u
100644 e91b1aee16c9f34a7626e977fd696cf5d8e3127a 1	notes.md
100644 36260d54fe52491e9e7a124a229e2a03488901d0 3	notes.md

$ cat notes.md
Keep the yard gate shut.
Lock it at nine.

$ git rm -q notes.md

$ git status --short

$ GIT_AUTHOR_DATE='2026-09-22T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T08:00:00+00:00' GIT_EDITOR=true git merge --continue
[drop-notes 421f162] Merge branch 'edit-notes' into drop-notes

$ git show --stat
commit 421f1624989363ae1b83689249c45f007a17748b
Merge: e40a3ba 9a4a916
Author: Hillside Bakery <bakery@example.com>
Date:   Tue Sep 22 08:00:00 2026 +0000

    Merge branch 'edit-notes' into drop-notes


$ ls
logo.bin
rack.md
```

The same conflict without the rename. `notes.md` was deleted on our branch and edited on theirs, Git refuses to guess, and the working tree holds their version so you can read what you would be throwing away.

Stages 1 and 3 again, no stage 2. This time the answer is the other one: `git rm notes.md` confirms the deletion, the status goes empty — nothing is left unmerged, and nothing is staged relative to our branch — and the merge commits with an **empty** diffstat. The merge took nothing from the other side. It is a real merge commit with two parents and no change of its own, and that is exactly what "we decided not to keep it" looks like in history.

## Both sides added the same path

```console runnable
$ git switch sign-a
Switched to branch 'sign-a'

$ git merge --no-edit sign-b
Auto-merging sign.md
CONFLICT (add/add): Merge conflict in sign.md
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
AA sign.md

$ git ls-files -u
100644 2c985d1e36e9883a6a1e69726ae8a03e8ea1e482 2	sign.md
100644 3bfc2fadb942e5aa0d651f97275ee06140dfa603 3	sign.md

$ cat sign.md
<<<<<<< HEAD
Closed on Mondays.
=======
Open every day.
>>>>>>> sign-b

$ git show :2:sign.md
Closed on Mondays.

$ git show :3:sign.md
Open every day.

$ printf 'Closed on Mondays.\nOpen every other day.\n' > sign.md

$ git add sign.md

$ GIT_AUTHOR_DATE='2026-09-22T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T09:00:00+00:00' GIT_EDITOR=true git merge --continue
[sign-a 78020bc] Merge branch 'sign-b' into sign-a

$ cat sign.md
Closed on Mondays.
Open every other day.
```

Neither branch had `sign.md`; both created one. There is no base to compare against, so the index has stages 2 and 3 and no stage 1, and `git status --short` says `AA` — added by both.

Git still tries to merge the two files as text and still writes markers, which is why `cat sign.md` looks like an ordinary content conflict. The thing that makes it different is the missing stage: `git show :1:sign.md` would fail, and a tool that reads the base to decide what changed has nothing to read.

`git show :2:sign.md` and `:3:sign.md` print the two sides cleanly, which is the easiest way to see what you are choosing between when the markers get dense. Here the resolution is a sentence of our own, and the merge commits with it.

## A binary file

```console runnable
$ git switch logo-a
Switched to branch 'logo-a'

$ git merge --no-edit logo-b
warning: Cannot merge binary files: logo.bin (HEAD vs. logo-b)
Auto-merging logo.bin
CONFLICT (content): Merge conflict in logo.bin
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
UU logo.bin

$ git ls-files -u
100644 7e42cd823a1a00c55187a7258a3647dc7b82ee07 1	logo.bin
100644 371d51625d4adddd12e4f5f80f19428b6ec2a146 2	logo.bin
100644 20d65b8c3c342bbaf8a498fa64f15cdd7d91518b 3	logo.bin

$ git diff --stat
 logo.bin | Unmerged
 0 files changed

$ git checkout --theirs logo.bin
Updated 1 path from the index

$ git add logo.bin

$ git status --short
M  logo.bin

$ GIT_AUTHOR_DATE='2026-09-22T10:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T10:00:00+00:00' GIT_EDITOR=true git merge --continue
[logo-a 3ca7287] Merge branch 'logo-b' into logo-a

$ git show --stat
commit 3ca72875487a985a711253d96e7e67cb56d332d4
Merge: 258d1ed deae7ae
Author: Hillside Bakery <bakery@example.com>
Date:   Tue Sep 22 10:00:00 2026 +0000

    Merge branch 'logo-b' into logo-a

 logo.bin | Bin 17 -> 18 bytes
 1 file changed, 0 insertions(+), 0 deletions(-)

$ git diff --stat logo-b HEAD
```

`warning: Cannot merge binary files: logo.bin (HEAD vs. logo-b)` is the whole story. Git has no way to combine two pictures, so it reports the conflict and leaves our version in the working tree. All three stages exist, `git status --short` says `UU`, and `git diff --stat` says `logo.bin | Unmerged` with nothing to summarise.

The resolution is a choice of side, and `git checkout --theirs logo.bin` makes it: it copies stage 3 over the working tree file. `--ours` would take stage 2. After `git add`, the status is `M` — modified relative to our branch — and the merge commits. `git show --stat` reports `Bin 17 -> 18 bytes` instead of a line count, and `git diff --stat logo-b HEAD` prints nothing at all, which proves the result is byte for byte the other side's file.

For a binary format your team actually edits, this choice is what `.gitattributes` and a merge driver are for — [[attributes-and-portability]] sets one up; until then, picking a side and saying so in the merge message is the honest answer.

## A file on one side, a directory on the other

```console runnable
$ git switch file-stock
Switched to branch 'file-stock'

$ git merge --no-edit dir-stock
CONFLICT (file/directory): directory in the way of stock from HEAD; moving it to stock~HEAD instead.
Automatic merge failed; fix conflicts and then commit the result.

$ git status --short
D  stock
A  stock/flour.md
A  stock/yeast.md
AU stock~HEAD

$ git ls-files -u
100644 d4c979df82f29198a31271860308dc654c4c7dd7 2	stock~HEAD

$ git status
On branch file-stock
You have unmerged paths.
  (fix conflicts and run "git commit")
  (use "git merge --abort" to abort the merge)

Changes to be committed:
	deleted:    stock
	new file:   stock/flour.md
	new file:   stock/yeast.md

Unmerged paths:
  (use "git add <file>..." to mark resolution)
	added by us:     stock~HEAD


$ ls -F
logo.bin
notes.md
rack.md
stock/
stock~HEAD

$ cat stock~HEAD
Stock is counted on Fridays.

$ git rm -q --cached stock~HEAD

$ mv stock~HEAD stock-notes.md

$ git add stock-notes.md

$ git status --short
R  stock -> stock-notes.md
A  stock/flour.md
A  stock/yeast.md

$ GIT_AUTHOR_DATE='2026-09-22T11:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T11:00:00+00:00' GIT_EDITOR=true git merge --continue
[file-stock 17124a5] Merge branch 'dir-stock' into file-stock

$ git status --short

$ ls -F
logo.bin
notes.md
rack.md
stock/
stock-notes.md

$ git ls-files
logo.bin
notes.md
rack.md
stock-notes.md
stock/flour.md
stock/yeast.md
```

`main` added a file called `stock`. The branch added a directory called `stock`, with two files in it. A filesystem cannot have both.

Git keeps the directory, because the branch's tree needs the path, and moves our file out of the way to a name it invents: `CONFLICT (file/directory): directory in the way of stock from HEAD; moving it to stock~HEAD instead.` The suffix is the branch the file came from.

The index is in an unusual state. `git status --short` shows three lines already staged — `stock` deleted, `stock/flour.md` and `stock/yeast.md` added — and one unmerged entry, `AU stock~HEAD`, added by us. Only one stage exists for it. `ls -F` shows both the directory and the invented file side by side in the working tree.

Resolving means deciding where our file's content belongs. Keeping the directory and giving the file a proper name is the usual answer: unstage the invented path with `git rm --cached`, `mv` it to a name of your choosing, `git add` that. Git notices the content and records it as a rename — `R stock -> stock-notes.md` — and the merge commits with the directory and the renamed file both present.

The other answers are just as available: delete `stock~HEAD` to drop our file, or remove the directory and keep the file under its old name. What you must not do is commit with `stock~HEAD` still there, because that invented name will outlive the merge and nobody will know what it was.

## What to remember

The default markers show ours and theirs; `zdiff3` adds the base between them and lifts the lines both sides agree on out of the conflict, which is why it is worth setting globally. `git checkout --conflict=<style> <path>` recreates a conflicted file in another style from the index stages, relabelling the sides as `ours`, `base` and `theirs`. A conflicted `git diff` and a merge commit's `git show` are both combined diffs: two marker columns, and only the paths a human touched. And when the conflict is not about content, read the stages — base, ours, theirs — to see what is missing: no stage 2 means our side deleted it, no stage 1 means both sides added it, three stages on a binary means pick a side with `git checkout --ours` or `--theirs`, and a `~HEAD` suffix means a file and a directory wanted the same path.

```quiz
id: kinds-zdiff3-shows
question: "What does the zdiff3 style add to a conflict that the default style does not show?"
options:
  - text: "The merge base's version of the conflicted region, and common lines moved out of the conflict"
    correct: true
  - "The commit that last changed each side of the conflict"
  - "A list of every other file that conflicted in the same merge"
  - "The result ort would have produced with -X ours"
explain: "It is diff3 — which adds the base between the ||||||| and ======= markers — plus the zealous trimming of lines that are identical at the start or end of both sides."
```

```quiz
id: kinds-missing-stage
question: "git ls-files -u lists stages 1 and 3 for a path, and no stage 2. What happened?"
options:
  - text: "Our side deleted the file and the other side changed it"
    correct: true
  - "Both sides added the file with different content"
  - "The file is binary, so Git skipped our version"
  - "The merge base could not be determined"
explain: "Stage 2 is our version. Its absence means our side has no such path, and the presence of stage 1 means it existed in the base — a modify/delete, with the deletion on our side."
```

```quiz
id: kinds-combined-diff
question: "git show on a merge commit prints a combined diff. Which paths does it include?"
options:
  - text: "Only paths whose result differs from every parent"
    correct: true
  - "Every path that either parent changed"
  - "Every path in the merge commit's tree"
  - "Only paths that conflicted during the merge"
explain: "A path taken unchanged from one parent is left out, which is why the combined diff of a clean merge is usually empty and the combined diff of a resolved one shows exactly what the human decided."
```

```quiz
id: kinds-tilde-head
question: "A merge leaves a file called stock~HEAD in the working tree. What is it?"
options:
  - text: "Our side's file, moved aside because the other side needs that path for a directory"
    correct: true
  - "A backup Git keeps of every conflicted file"
  - "The merge base's version of stock, saved for comparison"
  - "An editor leftover that can safely be deleted without thought"
explain: "It is a file/directory conflict. The content is real and still unmerged in the index; resolving means choosing a name for it, or deciding to drop it."
```

```task
id: kinds-show-the-base
title: Merge with the base in view
goal: |
  The button below creates `~/lab/merge-engine/base-style/`, where `main` and `night-rota` both added a Wednesday line and the same Saturday line.

  Set this repository — and only this repository — to write conflicts in the `zdiff3` style, then start the merge.

  Before resolving anything, save the conflicted `rota.md` exactly as Git wrote it to `conflicted.txt`. Then resolve the conflict so that Wednesday reads `Wednesday: Day Baker and Night Baker`, keeping the other three lines, and commit the merge with the message Git offers.
setup: |
  KINDS_DIR=/home/learner/lab/merge-engine/base-style
  @include shared/kinds-start.sh
hints:
  - 'git config set --local merge.conflictStyle zdiff3 sets it for one repository.'
  - 'Copy the file before you edit it — cp rota.md conflicted.txt.'
  - 'The saved file should contain a ||||||| line; if it does not, the style was set after the merge started.'
checks:
  - name: The repository is set to zdiff3
    run: cd /home/learner/lab/merge-engine/base-style && git config get merge.conflictStyle
    expect: |
      zdiff3
  - name: The saved conflict shows the base section
    run: cd /home/learner/lab/merge-engine/base-style && ls -1 conflicted.txt && grep -c '^|||||||' conflicted.txt
    expect: |
      conflicted.txt
      1
  - name: The merge is committed and the rota reads correctly
    run: cd /home/learner/lab/merge-engine/base-style && git rev-list --count --merges HEAD && cat rota.md && git status --short --untracked-files=no
    expect: |
      1
      Monday: Day Baker
      Tuesday: Day Baker
      Wednesday: Day Baker and Night Baker
      Saturday: closed
solution: |
  cd /home/learner/lab/merge-engine/base-style
  git config set --local merge.conflictStyle zdiff3
  git merge --no-edit night-rota
  cp rota.md conflicted.txt
  printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker and Night Baker\nSaturday: closed\n' > rota.md
  git add rota.md
  git commit --no-edit
  cat rota.md
```

```task
id: kinds-keep-a-renamed-file
title: Keep a file your branch had deleted
goal: |
  In `~/lab/merge-engine/renamed/`, `main` scrapped `rack.md` while `move-rack` renamed it to `rack-oven.md` and added a line to it. Merging gives a rename/delete conflict.

  The rename was the right call: the sheet is still needed. Resolve the merge by keeping `rack-oven.md`, with all three of its lines, and commit.

  When you are done the old name must be gone, the new one must be tracked, and nothing may be left unmerged.
setup: |
  KINDS_DIR=/home/learner/lab/merge-engine/renamed
  KINDS_SHAPE=renamed
  @include shared/kinds-start.sh
hints:
  - 'The file is already in the working tree — the merge left the branch version there.'
  - 'There is nothing to edit. Marking the path resolved is the whole resolution.'
  - 'git add keeps it; git rm would confirm the deletion instead.'
checks:
  - name: The renamed sheet survived with all three lines
    run: cd /home/learner/lab/merge-engine/renamed && git rev-list --count --merges HEAD && cat rack-oven.md
    expect: |
      1
      Rack oven
      Preheat to 230
      Night crew: half load
  - name: Only the new name is tracked
    run: cd /home/learner/lab/merge-engine/renamed && git rev-list --count --merges HEAD && git ls-files
    expect: |
      1
      rack-oven.md
      yard.md
  - name: Nothing is left unmerged
    run: cd /home/learner/lab/merge-engine/renamed && git rev-list --count --merges HEAD && git ls-files -u | wc -l && git status --short --untracked-files=no
    expect: |
      1
      0
solution: |
  cd /home/learner/lab/merge-engine/renamed
  git merge --no-edit move-rack
  git status --short
  git add rack-oven.md
  git commit --no-edit
  git ls-files
```

```task
id: kinds-both-put-up-a-sign
title: Resolve an add/add conflict
goal: |
  In `~/lab/merge-engine/signs/`, `main` and `open-sign` each created a `sign.md` of their own, so merging is an add/add conflict.

  Resolve it so that `sign.md` holds both notices, `main`'s first:

  ```
  Closed on Mondays.
  Open every day.
  ```

  Commit the merge. No conflict markers may survive into the commit.
setup: |
  KINDS_DIR=/home/learner/lab/merge-engine/signs
  KINDS_SHAPE=added
  @include shared/kinds-start.sh
hints:
  - 'git show :2:sign.md and :3:sign.md print the two sides without markers.'
  - 'There is no stage 1 here: neither branch started from a common version of this file.'
  - 'Write the file you want, git add it, then git commit --no-edit.'
checks:
  - name: The sign holds both notices in order
    run: cd /home/learner/lab/merge-engine/signs && git rev-list --count --merges HEAD && cat sign.md
    expect: |
      1
      Closed on Mondays.
      Open every day.
  - name: The tree is clean and both files are tracked
    run: cd /home/learner/lab/merge-engine/signs && git rev-list --count --merges HEAD && git ls-files && git status --short --untracked-files=no
    expect: |
      1
      sign.md
      yard.md
  - name: No marker survived
    run: cd /home/learner/lab/merge-engine/signs && git rev-list --count --merges HEAD && git show HEAD:sign.md | grep -c '<<<<<<<'
    expect: |
      1
      0
solution: |
  cd /home/learner/lab/merge-engine/signs
  git merge --no-edit open-sign
  git show :2:sign.md
  git show :3:sign.md
  printf 'Closed on Mondays.\nOpen every day.\n' > sign.md
  git add sign.md
  git commit --no-edit
  cat sign.md
```

```task
id: kinds-file-against-directory
title: Give the moved-aside file a name
goal: |
  In `~/lab/merge-engine/stock/`, `main` added a file called `stock` and `dir-stock` added a directory of the same name. The merge keeps the directory and moves our file aside under an invented name.

  Resolve it by keeping the directory **and** our file's content, with the file renamed to `stock-notes.md`. Nothing called `stock~HEAD` may remain, in the working tree or in the commit.
setup: |
  KINDS_DIR=/home/learner/lab/merge-engine/stock
  KINDS_SHAPE=filedir
  @include shared/kinds-start.sh
hints:
  - 'The invented path is staged as unmerged; git rm --cached takes it out of the index without deleting the file.'
  - 'Then mv it to the name you want and git add that.'
  - 'git status --short should show a rename once both halves are staged.'
checks:
  - name: The directory and the renamed file are both tracked
    run: cd /home/learner/lab/merge-engine/stock && git rev-list --count --merges HEAD && git ls-files
    expect: |
      1
      stock-notes.md
      stock/flour.md
      stock/yeast.md
      yard.md
  - name: The content came across
    run: cd /home/learner/lab/merge-engine/stock && git rev-list --count --merges HEAD && cat stock-notes.md && cat stock/flour.md
    expect: |
      1
      Stock is counted on Fridays.
      Flour: 20 sacks
  - name: The invented name is gone and the tree is clean
    run: cd /home/learner/lab/merge-engine/stock && git rev-list --count --merges HEAD && ls -1 && git status --short --untracked-files=no
    expect: |
      1
      stock
      stock-notes.md
      yard.md
solution: |
  cd /home/learner/lab/merge-engine/stock
  git merge --no-edit dir-stock
  git status --short
  git rm --cached stock~HEAD
  mv stock~HEAD stock-notes.md
  git add stock-notes.md
  git commit --no-edit
  git ls-files
```
