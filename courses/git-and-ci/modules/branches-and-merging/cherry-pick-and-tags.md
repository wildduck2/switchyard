---
id: cherry-pick-and-tags
title: Cherry-picking and tags
summary: "Two ways of pointing at one commit. git cherry-pick copies the change a commit carries onto the branch you are on, as a new commit with a new hash, with -x to record where it came from and --abort, --skip or --continue when it stops. A tag gives a commit a permanent name: a lightweight tag is a ref pointing straight at it, an annotated tag is an object of its own with a tagger, a date and a message."
minutes: 50
objectives:
  - "Copy one commit onto the current branch with git cherry-pick, and say why the copy is a new commit"
  - "Apply a commit without committing it with git cherry-pick -n, and clear the state with --quit"
  - "Record the source of a backport with git cherry-pick -x"
  - "Copy a run of commits with a range, and read the order they are applied in"
  - "Read a cherry-pick conflict, including CHERRY_PICK_HEAD and which stage is which"
  - "Abandon a stopped pick with --abort, or finish it with git add and --continue"
  - "Tell a lightweight tag from an annotated tag with git cat-file -t and git show"
  - "List, match, sort, delete and move tags, and say why moving a published tag is a problem"
sources:
  - title: "Pro Git, 5.3 Rebasing and Cherry-Picking Workflows"
    url: https://git-scm.com/book/en/v2/Distributed-Git-Maintaining-a-Project
  - title: "git-cherry-pick"
    url: https://git-scm.com/docs/git-cherry-pick
  - title: "Pro Git, 2.6 Tagging"
    url: https://git-scm.com/book/en/v2/Git-Basics-Tagging
  - title: "git-tag"
    url: https://git-scm.com/docs/git-tag
resources:
  - title: "git-cat-file"
    url: https://git-scm.com/docs/git-cat-file
    kind: reference
    note: "The -t and -p forms used here to tell a tag object from a commit and to print either."
  - title: "git-for-each-ref"
    url: https://git-scm.com/docs/git-for-each-ref
    kind: reference
    note: "Listing refs with chosen fields, which is how the two kinds of tag are told apart in bulk."
---

## Copying one commit

A branch is a line of work and a merge joins two of them. Sometimes neither is what is wanted: one commit on a branch is needed somewhere else, on its own, now — a fix made on a release branch that the main line also needs, or a change made on the wrong branch to begin with.

`git cherry-pick` is that operation. It takes the change a commit carries — the difference between that commit and its parent — and applies it to the branch currently checked out, then commits the result. What comes out is a new commit: same change, same message, same author, new parent, new hash. The original is untouched and stays where it is.

Build a repository with a branch worth copying from.

```console runnable
$ mkdir -p ~/lab/branches-and-merging/pick

$ cd ~/lab/branches-and-merging/pick

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Post the rota'

$ git switch -c hotfix
Switched to a new branch 'hotfix'

$ printf 'Deck oven: 40 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -m 'Add the oven list'

$ printf 'Deliveries leave at six.\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -a -m 'Note the delivery window'

$ printf 'Monday: Night Baker\nTuesday: Day Baker\n' > rota.md

$ GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' git commit -q -a -m 'Give Monday to the night shift'

$ git switch main
Switched to branch 'main'

$ git switch -c sweep
Switched to a new branch 'sweep'

$ printf 'Sweep at four.\n' > sweep.md

$ git add sweep.md

$ GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' git commit -q -m 'Add the sweep note'

$ printf 'Sweep the oven too.\n' >> sweep.md

$ GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' git commit -q -a -m 'Sweep the oven as well'

$ git switch main
Switched to branch 'main'

$ printf 'Monday: Day Baker and trainee\nTuesday: Day Baker\n' > rota.md

$ GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' git commit -q -a -m 'Put a trainee on Monday'

$ git log --oneline --graph --all
* 0a5906c Put a trainee on Monday
| * e368de9 Sweep the oven as well
| * d2e7cad Add the sweep note
|/  
| * a9a219c Give Monday to the night shift
| * d64fda5 Note the delivery window
| * 8c2ed63 Add the oven list
|/  
* 6e1449d Post the rota
* f49d96f Start the yard book
```

`hotfix` has three commits: two that touch files main has not touched, and one that rewrites the Monday line of the rota, which main has also rewritten. `sweep` has two commits that belong together. Everything below works on these.

## The change, without the commit

The clearest way to see what a pick is made of is to stop it half way. `-n`, the long form `--no-commit`, applies the change and stages it, and does not commit.

```console runnable
$ git switch -c trial
Switched to a new branch 'trial'

$ git cherry-pick -n hotfix~2

$ git status --short
A  oven.md

$ git diff --cached --stat
 oven.md | 1 +
 1 file changed, 1 insertion(+)

$ git log --oneline -1
0a5906c Put a trainee on Monday

$ git cherry-pick --quit

$ git status --short
A  oven.md

$ git reset --hard
HEAD is now at 0a5906c Put a trainee on Monday

$ git status --short

$ ls
rota.md
yard.md

$ git switch main
Switched to branch 'main'

$ git branch -D trial
Deleted branch trial (was 0a5906c).
```

The staged result is the whole of the picked change: `oven.md` added, `A` in the staged column of `git status --short`, and `git log` unmoved. What a cherry-pick does is this plus a commit.

`git cherry-pick --quit` forgets that a pick was in progress without touching the index or the working tree, which is why `oven.md` is still staged afterwards. `git reset --hard` is what throws the change away. The scratch branch has served its purpose, and `git branch -D` deletes it — `-d` would refuse, because the branch is not merged anywhere.

## Picking a commit

Now the real thing, on main. `hotfix~2` names the first commit on the branch, counting back two from its tip.

```console runnable
$ git log --oneline hotfix
a9a219c Give Monday to the night shift
d64fda5 Note the delivery window
8c2ed63 Add the oven list
6e1449d Post the rota
f49d96f Start the yard book

$ git cherry-pick hotfix~2
[main 07fe450] Add the oven list
 Date: Tue Sep 22 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)
 create mode 100644 oven.md

$ git show -s --format='%h %an %ad %cn %cd' --date=short HEAD
07fe450 Hillside Bakery 2026-09-22 Hillside Bakery 2026-10-19

$ git show -s --format='%h %an %ad %cn %cd' --date=short hotfix~2
8c2ed63 Hillside Bakery 2026-09-22 Hillside Bakery 2026-09-22

$ git show --stat HEAD
commit 07fe450b008c283c07917bde9cbd7ac770e4f107
Author: Hillside Bakery <bakery@example.com>
Date:   Tue Sep 22 07:00:00 2026 +0000

    Add the oven list

 oven.md | 1 +
 1 file changed, 1 insertion(+)

$ git log --oneline -3
07fe450 Add the oven list
0a5906c Put a trainee on Monday
6e1449d Post the rota
```

The output is the ordinary commit line — branch, new short hash, subject — plus a `Date:` line Git prints whenever the author date of the commit it just made is not now. That line is the whole story of what a pick preserves: the author name and the author date come from the original commit, and the committer is whoever ran the pick, now. Comparing the two commits side by side shows it: same author, same author date, different hash, different committer date.

The new commit is a commit like any other. Nothing in it says it is a copy — `git show` prints the same subject and the same diff as the original. Two commits in the repository now add `oven.md`, with no recorded relationship between them.

## Recording where it came from

`-x` is the option that records the relationship. It appends a line to the message naming the commit the change was taken from.

```console runnable
$ git cherry-pick -x hotfix~1
[main 8043d52] Note the delivery window
 Date: Wed Sep 23 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)

$ git show -s --format='%B' HEAD
Note the delivery window

(cherry picked from commit d64fda58ea18758e3f902a8c28494a2093f34057)


$ cat yard.md
The yard opens at five.
Deliveries leave at six.

$ git log --oneline -3
8043d52 Note the delivery window
07fe450 Add the oven list
0a5906c Put a trainee on Monday
```

The trailer is plain text in the commit message, added once, at the bottom, with a blank line before it. It is written with the full forty-character hash, because a short hash is only unique until the repository grows.

The convention is to use `-x` when copying between branches that other people can see, and to leave it off when copying inside a branch nobody has, where the original is about to disappear anyway. The one thing `-x` is not is a link Git follows: nothing resolves it, nothing checks it, and if the source commit is later rewritten the trailer names a hash that no longer exists.

## A run of commits

A range picks several commits in one command, oldest first. The range is exclusive at the left end, the same as everywhere else in Git: `sweep~2..sweep` means the commits reachable from `sweep` but not from `sweep~2`, which is the two on top of it.

```console runnable
$ git log --oneline main..sweep
e368de9 Sweep the oven as well
d2e7cad Add the sweep note

$ git cherry-pick sweep~2..sweep
[main 88f4089] Add the sweep note
 Date: Fri Sep 25 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)
 create mode 100644 sweep.md
[main 77f7c2f] Sweep the oven as well
 Date: Sat Sep 26 07:00:00 2026 +0000
 1 file changed, 1 insertion(+)

$ git log --oneline -4
77f7c2f Sweep the oven as well
88f4089 Add the sweep note
8043d52 Note the delivery window
07fe450 Add the oven list

$ cat sweep.md
Sweep at four.
Sweep the oven too.
```

Each commit is applied and committed in turn, oldest first, and each gets its own output line. A conflict stops the sequence part way, with the commits before it already made.

`git cherry-pick A..B` leaves out `A` itself. To include it, name its parent — `A^..B` — or pass the commits individually, which is often clearer: `git cherry-pick <a> <b> <c>`.

## When a pick conflicts

The third commit on `hotfix` rewrites the Monday line. Main has rewritten it too, differently.

```console runnable
$ git cherry-pick hotfix
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
error: could not apply a9a219c... Give Monday to the night shift
hint: After resolving the conflicts, mark them with
hint: "git add/rm <pathspec>", then run
hint: "git cherry-pick --continue".
hint: You can instead skip this commit with "git cherry-pick --skip".
hint: To abort and get back to the state before "git cherry-pick",
hint: run "git cherry-pick --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ git status
On branch main
You are currently cherry-picking commit a9a219c.
  (fix conflicts and run "git cherry-pick --continue")
  (use "git cherry-pick --skip" to skip this patch)
  (use "git cherry-pick --abort" to cancel the cherry-pick operation)

Unmerged paths:
  (use "git add <file>..." to mark resolution)
	both modified:   rota.md

no changes added to commit (use "git add" and/or "git commit -a")

$ cat .git/CHERRY_PICK_HEAD
a9a219c67fb8f508fa160d036d2420d3b3594ec6

$ git ls-files -u
100644 7b34ed3a40cf1f60259011e31e6cf7aabce4576c 1	rota.md
100644 2f76f4c2eba75189b39b55e7e7e150a7b7a01b9d 2	rota.md
100644 733dcf34728358a0a919ebddac7c0f77d0625223 3	rota.md

$ git show :2:rota.md
Monday: Day Baker and trainee
Tuesday: Day Baker

$ git show :3:rota.md
Monday: Night Baker
Tuesday: Day Baker

$ cat rota.md
<<<<<<< HEAD
Monday: Day Baker and trainee
=======
Monday: Night Baker
>>>>>>> a9a219c (Give Monday to the night shift)
Tuesday: Day Baker
```

The shape is a conflicted merge, because that is what a pick is: a three-way merge of the picked commit against the current branch, with the picked commit's parent as the base. `git status` names the state in one line, `You are currently cherry-picking commit a9a219c`, and lists the three ways out.

`.git/CHERRY_PICK_HEAD` is the ref that makes the state real: it holds the hash of the commit being picked, and it is what `--continue` reads when it comes to make the commit.

The stages are the usual three, and the sides are the ones a merge trains you to expect — unlike a rebase, where the labels are inverted:

- stage 1 is the parent of the picked commit, the base of the three-way merge
- stage 2, `ours`, is the branch you are standing on
- stage 3, `theirs`, is the commit being picked

## Abandon it, or finish it

`git cherry-pick --abort` undoes the whole operation, including any commits an earlier part of a range already made, and returns to the commit the branch was on.

```console runnable
$ git cherry-pick --abort

$ git status --short

$ git log --oneline -1
77f7c2f Sweep the oven as well

$ cat rota.md
Monday: Day Baker and trainee
Tuesday: Day Baker

$ git cherry-pick -x hotfix
Auto-merging rota.md
CONFLICT (content): Merge conflict in rota.md
error: could not apply a9a219c... Give Monday to the night shift
hint: After resolving the conflicts, mark them with
hint: "git add/rm <pathspec>", then run
hint: "git cherry-pick --continue".
hint: You can instead skip this commit with "git cherry-pick --skip".
hint: To abort and get back to the state before "git cherry-pick",
hint: run "git cherry-pick --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ printf 'Monday: Night Baker and trainee\nTuesday: Day Baker\n' > rota.md

$ git add rota.md

$ GIT_EDITOR=true git cherry-pick --continue
[main 480e4ac] Give Monday to the night shift
 Date: Thu Sep 24 07:00:00 2026 +0000
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git show -s --format='%B' HEAD
Give Monday to the night shift

(cherry picked from commit a9a219c67fb8f508fa160d036d2420d3b3594ec6)


$ git log --oneline --graph --all
* 480e4ac Give Monday to the night shift
* 77f7c2f Sweep the oven as well
* 88f4089 Add the sweep note
* 8043d52 Note the delivery window
* 07fe450 Add the oven list
* 0a5906c Put a trainee on Monday
| * e368de9 Sweep the oven as well
| * d2e7cad Add the sweep note
|/  
| * a9a219c Give Monday to the night shift
| * d64fda5 Note the delivery window
| * 8c2ed63 Add the oven list
|/  
* 6e1449d Post the rota
* f49d96f Start the yard book
```

Picking it again with `-x`, resolving `rota.md` by hand to the line both sides can live with, and `git add` to mark it resolved gets as far as `--continue`, which makes the commit. It opens an editor on the message first, because the message of a copied commit is often worth adjusting; `GIT_EDITOR=true` accepts it unchanged, and in a terminal saving and quitting does the same.

The `-x` trailer survives the conflict: it is added when the commit is made, not when the pick starts.

The third way out is `git cherry-pick --skip`, which drops the commit that stopped and carries on with the rest of the range. On a single pick it is the same as `--abort`, and in a range it is the difference between abandoning everything and abandoning one commit. There is also `--quit`, seen above: it forgets the operation and leaves the index exactly as the conflict left it, which is a way to turn a stopped pick into an ordinary set of uncommitted changes.

## A name for a commit

A tag is a ref under `refs/tags/` that points at a commit and does not move. Branch refs move every time a commit is made on them; tag refs are made once and left alone. That is the whole difference, and it is why a tag is what a release is named with.

The plain form makes a **lightweight** tag: a ref, pointing straight at the commit, with nothing else to it.

```console runnable
$ git tag v1.0

$ git tag
v1.0

$ cat .git/refs/tags/v1.0
480e4aced6cc47e063b3b620a4492c018847cc91

$ git rev-parse HEAD
480e4aced6cc47e063b3b620a4492c018847cc91

$ git cat-file -t v1.0
commit

$ git show --stat v1.0
commit 480e4aced6cc47e063b3b620a4492c018847cc91
Author: Hillside Bakery <bakery@example.com>
Date:   Thu Sep 24 07:00:00 2026 +0000

    Give Monday to the night shift
    
    (cherry picked from commit a9a219c67fb8f508fa160d036d2420d3b3594ec6)

 rota.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
```

`.git/refs/tags/v1.0` is a file holding the commit hash — the same hash `git rev-parse HEAD` prints. `git cat-file -t v1.0` says `commit`, because there is no tag object: the name resolves straight to the commit it points at, and `git show v1.0` is `git show` of that commit.

## A tag with something to say

`-a` makes an **annotated** tag, which is an object of its own, stored in the object database like a commit or a blob, with the message as its body.

```console runnable
$ git tag -a v1.1 -m 'Release 1.1: the night rota'

$ git cat-file -t v1.1
tag

$ git cat-file -p v1.1
object 480e4aced6cc47e063b3b620a4492c018847cc91
type commit
tag v1.1
tagger Hillside Bakery <bakery@example.com> 1792448950 +0000

Release 1.1: the night rota

$ git rev-parse v1.1
e561fd2c4faed46579e39c38ad837e71a86b7f63

$ git rev-parse 'v1.1^{}'
480e4aced6cc47e063b3b620a4492c018847cc91

$ git show --stat v1.1
tag v1.1
Tagger: Hillside Bakery <bakery@example.com>
Date:   Mon Oct 19 22:29:10 2026 +0000

Release 1.1: the night rota

commit 480e4aced6cc47e063b3b620a4492c018847cc91
Author: Hillside Bakery <bakery@example.com>
Date:   Thu Sep 24 07:00:00 2026 +0000

    Give Monday to the night shift
    
    (cherry picked from commit a9a219c67fb8f508fa160d036d2420d3b3594ec6)

 rota.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git tag -a v0.9 6e1449d -m 'Release 0.9: the first rota'

$ git log --oneline --decorate -1 v0.9
6e1449d (tag: v0.9) Post the rota
```

`git cat-file -t` now says `tag`, and `git cat-file -p` prints the object: the commit it points at, the type of that object, the tag name, who made it and when, and the message. The tagger date is the moment the tag was made, so a repository tagged today prints today.

`git rev-parse v1.1` resolves to the tag object's own hash, not the commit's. `v1.1^{}` is the syntax that peels a tag down to the thing it eventually points at — that prints the commit, and it is what a script comparing a tag to a commit needs.

`git show` on an annotated tag prints the tag's own header and message first, then the commit. And a tag does not have to be made on the commit that is checked out: naming a commit tags that one, which is how a release is tagged after the fact.

The rule of thumb: **annotated for anything anyone else will see**. A release has an author, a date and a sentence about what it is, and only an annotated tag has somewhere to put them. Lightweight tags are a local bookmark — a name for the commit a bisect run started from, or the state before a risky rewrite.

## Listing, matching and sorting

```console runnable
$ git tag
v0.9
v1.0
v1.1

$ git tag -n
v0.9            Release 0.9: the first rota
v1.0            Give Monday to the night shift
v1.1            Release 1.1: the night rota

$ git tag -l 'v1.*'
v1.0
v1.1

$ git tag --sort=-v:refname
v1.1
v1.0
v0.9

$ git show-ref --tags
06711e18521e6ecdc958a12f01811bec90774579 refs/tags/v0.9
480e4aced6cc47e063b3b620a4492c018847cc91 refs/tags/v1.0
e561fd2c4faed46579e39c38ad837e71a86b7f63 refs/tags/v1.1

$ git for-each-ref --format='%(refname:short) %(objecttype) %(objectname:short)' refs/tags
v0.9 tag 06711e1
v1.0 commit 480e4ac
v1.1 tag e561fd2

$ git log --oneline --decorate -3
480e4ac (HEAD -> main, tag: v1.1, tag: v1.0) Give Monday to the night shift
77f7c2f Sweep the oven as well
88f4089 Add the sweep note
```

`git tag` on its own lists tag names, sorted as text. `git tag -n` adds a line of message for each: for an annotated tag the first line of the tag message, and for a lightweight tag the subject of the commit it points at, since it has no message of its own. `-l` takes a glob and lists the ones that match.

`--sort=v:refname` is version sort, which orders `v0.9` before `v1.0` and `v1.10` after `v1.9`, where a text sort puts `v1.10` first. The leading minus reverses it.

`git show-ref --tags` prints the hash each tag ref holds, which is the tag object's hash for an annotated tag and the commit's for a lightweight one. `git for-each-ref` with `%(objecttype)` is the way to tell the two kinds apart at a glance. And `git log --decorate` shows tags beside the commits they name, the same way it shows branches.

## Deleting and moving

```console runnable
$ git tag -d v1.0
Deleted tag 'v1.0' (was 480e4ac)

$ git tag
v0.9
v1.1

$ git tag v1.0 HEAD~1

$ git log --oneline --decorate -2
480e4ac (HEAD -> main, tag: v1.1) Give Monday to the night shift
77f7c2f (tag: v1.0) Sweep the oven as well

$ git tag -f v1.0
Updated tag 'v1.0' (was 77f7c2f)

$ git log --oneline --decorate -2
480e4ac (HEAD -> main, tag: v1.1, tag: v1.0) Give Monday to the night shift
77f7c2f Sweep the oven as well

$ git tag
v0.9
v1.0
v1.1
```

`git tag -d` deletes the ref and prints the hash it held. For an annotated tag the tag object stays in the object database until it is garbage collected, unreachable from anything.

A tag can be made to point somewhere else, but only by force: plain `git tag v1.0 <commit>` on a name that exists is refused, and `-f` replaces the ref and prints what it was. Moving a tag locally is harmless. Moving one that other people have already fetched is not: their `v1.0` keeps pointing at the old commit, because a fetch does not overwrite a tag it already has, and the same name now means two different commits in two repositories. A tag is a promise that a name means one commit, and the only safe way to correct a published tag is a new name.

Two things tags do not do, which belong elsewhere:

- `git push` does not push tags by default; sharing them is its own set of options, in [[remotes-and-collaboration]]
- `git tag -s` signs a tag, and `git describe` builds a name for a commit out of the nearest tag — both in [[signing-and-releases]]

```quiz
id: pick-what-it-makes
question: "A commit is cherry-picked from hotfix onto main and the pick succeeds. What is in the repository now?"
options:
  - text: "Two commits carrying the same change: the original on hotfix, and a new one on main with a new hash"
    correct: true
  - "One commit, now reachable from both branches"
  - "A merge commit on main with hotfix's commit as its second parent"
  - "One commit on main, removed from hotfix"
explain: "A pick applies the change and makes a commit. The new commit has a different parent, so it is a different object, and the branch it came from is not touched at all."
```

```quiz
id: pick-x-trailer
question: "What does git cherry-pick -x add?"
options:
  - text: "A line of text in the commit message naming the commit the change was taken from"
    correct: true
  - "A second parent pointing at the original commit"
  - "A note in refs/notes that Git keeps in step with both commits"
  - "A tag on the original commit recording where it was copied to"
explain: "The trailer is plain text, written with the full hash, and nothing resolves or verifies it. It is for a person reading the log later, not for Git."
```

```quiz
id: pick-stage-three
question: "A cherry-pick stops with a conflict. What does git show :3:rota.md print?"
options:
  - text: "The version in the commit being picked"
    correct: true
  - "The version on the branch you are standing on"
  - "The parent of the commit being picked"
  - "The working-tree file with its conflict markers"
explain: "A pick is a three-way merge with the picked commit's parent as the base, the current branch as ours and the picked commit as theirs. Unlike a rebase, the labels mean what a merge has trained you to expect."
```

```quiz
id: tags-which-kind
question: "git cat-file -t v1.0 prints commit. What kind of tag is v1.0?"
options:
  - text: "Lightweight: the ref points straight at the commit and there is no tag object"
    correct: true
  - "Annotated, with an empty message"
  - "Annotated: cat-file always reports the type of the commit a tag points at"
  - "A branch, since only branches point straight at commits"
explain: "An annotated tag is an object of its own, so cat-file -t reports tag and cat-file -p prints the tagger and the message. A lightweight tag is a file under refs/tags holding a commit hash, and nothing more."
```

```task
id: pick-backport-with-x
title: Backport one commit, recording where it came from
goal: |
  The button below creates `~/lab/branches-and-merging/backport/`: `main` has three commits, and `hotfix` has three more of its own.

  The oldest commit on `hotfix`, the one that adds `oven.md`, is needed on `main` as well. Copy that one commit onto `main`, and record in the new commit's message which commit it was taken from.

  Leave `hotfix` exactly as it is.
setup: |
  PICK_DIR=/home/learner/lab/branches-and-merging/backport
  @include shared/pick-start.sh
hints:
  - 'git log --oneline hotfix shows which commit is which; hotfix~2 is the oldest of the three.'
  - 'git cherry-pick -x <commit> copies it and records the source in the message.'
checks:
  - name: The copied commit has the subject and the recorded source
    run: cd /home/learner/lab/branches-and-merging/backport && git log -1 --format='%s' && git log -1 --format='%b'
    expect: |
      Add the oven list
      (cherry picked from commit 8c2ed63aca09b568544b69d37a2d5e742a97239a)
  - name: It was added to main and nothing else moved
    run: cd /home/learner/lab/branches-and-merging/backport && ls -1 oven.md && git rev-list --count HEAD && git rev-parse --short HEAD~1 && git status --short --untracked-files=no
    expect: |
      oven.md
      4
      0a5906c
  - name: hotfix still has its three commits
    run: cd /home/learner/lab/branches-and-merging/backport && ls -1 oven.md && git rev-parse hotfix && git rev-list --count main..hotfix
    expect: |
      oven.md
      a9a219c67fb8f508fa160d036d2420d3b3594ec6
      3
solution: |
  cd /home/learner/lab/branches-and-merging/backport
  git log --oneline hotfix
  git cherry-pick -x hotfix~2
  git show -s --format='%B' HEAD
  git log --oneline -3
```

```task
id: pick-a-range
title: Copy a pair of commits in one command
goal: |
  In `~/lab/branches-and-merging/range/`, the branch `sweep` has two commits that belong together. Copy **both** onto `main` with a single `git cherry-pick`, oldest first, without recording the source.
setup: |
  PICK_DIR=/home/learner/lab/branches-and-merging/range
  @include shared/pick-start.sh
hints:
  - 'A range is exclusive at the left end: sweep~2..sweep is the two commits on top of the branch point.'
  - 'git log --oneline main..sweep lists exactly the commits to copy.'
checks:
  - name: Both changes arrived, in order
    run: cd /home/learner/lab/branches-and-merging/range && cat sweep.md
    expect: |
      Sweep at four.
      Sweep the oven too.
  - name: Two commits were added to main, oldest first
    run: cd /home/learner/lab/branches-and-merging/range && ls -1 sweep.md && git log --format='%s' -3 && git rev-list --count HEAD
    expect: |
      sweep.md
      Sweep the oven as well
      Add the sweep note
      Put a trainee on Monday
      5
  - name: The sweep branch was not touched
    run: cd /home/learner/lab/branches-and-merging/range && ls -1 sweep.md && git rev-parse --short sweep && git status --short --untracked-files=no
    expect: |
      sweep.md
      e368de9
solution: |
  cd /home/learner/lab/branches-and-merging/range
  git log --oneline main..sweep
  git cherry-pick sweep~2..sweep
  git log --oneline -3
  cat sweep.md
```

```task
id: pick-conflict-and-resolve
title: Record a stopped pick, abandon it, then do it properly
goal: |
  In `~/lab/branches-and-merging/fix/`, the tip of `hotfix` rewrites the Monday line of `rota.md`, and `main` has rewritten it too.

  Start the pick of that commit onto `main` and let it stop. Write the hash the pick recorded for the commit it is applying — the one Git keeps in a ref while a pick is in progress — into `picking.txt`, then abandon the attempt.

  Then pick the same commit again, this time recording the source in the message, and resolve `rota.md` so that it reads exactly these two lines:

  - `Monday: Night Baker and trainee`
  - `Tuesday: Day Baker`

  Finish the pick and leave nothing in progress.
setup: |
  PICK_DIR=/home/learner/lab/branches-and-merging/fix
  @include shared/pick-start.sh
hints:
  - '.git/CHERRY_PICK_HEAD holds the hash of the commit being picked.'
  - 'git cherry-pick --abort undoes the attempt; git cherry-pick -x starts it again with the trailer.'
  - 'git add marks the path resolved, and git cherry-pick --continue makes the commit.'
checks:
  - name: picking.txt holds the hash of the commit being picked
    run: cd /home/learner/lab/branches-and-merging/fix && cat picking.txt
    expect: |
      a9a219c67fb8f508fa160d036d2420d3b3594ec6
  - name: The resolved file keeps both changes
    run: cd /home/learner/lab/branches-and-merging/fix && ls -1 picking.txt && cat rota.md
    expect: |
      picking.txt
      Monday: Night Baker and trainee
      Tuesday: Day Baker
  - name: The pick was finished, with the source recorded and nothing in progress
    run: cd /home/learner/lab/branches-and-merging/fix && ls -1 picking.txt && (test -f .git/CHERRY_PICK_HEAD && echo in-progress || echo none) && git rev-list --count HEAD && git status --short --untracked-files=no && git log -1 --format='%b'
    expect: |
      picking.txt
      none
      4
      (cherry picked from commit a9a219c67fb8f508fa160d036d2420d3b3594ec6)
solution: |
  cd /home/learner/lab/branches-and-merging/fix
  git cherry-pick hotfix
  git status
  cat .git/CHERRY_PICK_HEAD > picking.txt
  git cherry-pick --abort
  git cherry-pick -x hotfix
  printf 'Monday: Night Baker and trainee\nTuesday: Day Baker\n' > rota.md
  git add rota.md
  GIT_EDITOR=true git cherry-pick --continue
  git log --oneline -2
```

```task
id: tags-both-kinds
title: Tag a release two ways
goal: |
  In `~/lab/branches-and-merging/tags/`, make two tags:

  - `v1.0`, a lightweight tag on the tip of `main`
  - `v0.9`, an annotated tag on the `Post the rota` commit, with the message `Release 0.9: the first rota`

  Then write `kinds.txt` with the object type Git reports for each tag, `v1.0` on the first line and `v0.9` on the second.
setup: |
  PICK_DIR=/home/learner/lab/branches-and-merging/tags
  @include shared/pick-start.sh
hints:
  - 'git tag <name> makes a lightweight tag; git tag -a <name> <commit> -m <message> makes an annotated one.'
  - 'main~1 is the Post the rota commit.'
  - 'git cat-file -t <tag> prints the object type.'
checks:
  - name: kinds.txt names the two object types
    run: cd /home/learner/lab/branches-and-merging/tags && cat kinds.txt
    expect: |
      commit
      tag
  - name: Both tags exist and point at the right commits
    run: cd /home/learner/lab/branches-and-merging/tags && ls -1 kinds.txt && git tag && git rev-parse v1.0 && git rev-parse 'v0.9^{}'
    expect: |
      kinds.txt
      v0.9
      v1.0
      0a5906cc2ac9ac9a01bba35b518d77dfece72b1f
      6e1449db7696e023f5d1afb11fa18bf0c719881e
  - name: The annotated tag carries the message and the lightweight one does not
    run: cd /home/learner/lab/branches-and-merging/tags && ls -1 kinds.txt && git tag -n
    expect: |
      kinds.txt
      v0.9            Release 0.9: the first rota
      v1.0            Put a trainee on Monday
solution: |
  cd /home/learner/lab/branches-and-merging/tags
  git tag v1.0
  git tag -a v0.9 main~1 -m 'Release 0.9: the first rota'
  git tag -n
  git cat-file -t v1.0 > kinds.txt
  git cat-file -t v0.9 >> kinds.txt
  cat kinds.txt
```
