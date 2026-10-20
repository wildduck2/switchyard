---
id: reachability-and-object-walks
title: "Reachability and object walks"
summary: "Git keeps an object because something can be reached from a ref — and deletes it when nothing can. This lesson walks the object graph with `git rev-list --objects`, counts the gap between what exists and what is reachable, asks the question a push asks with `<candidate> --not --all`, and then reads the four words `git fsck` uses for an object's standing: reachable, unreachable, dangling, missing. It ends by breaking a repository on purpose and putting it back."
minutes: 95
objectives:
  - "Walk every reachable object with `git rev-list --objects --all` and read its name column"
  - "Measure the gap between objects that exist and objects that are reachable"
  - "Count commits and objects for one branch with `git rev-list --count` and `--objects <ref>`"
  - "Compute what one ref adds over another with `--not`"
  - "Ask what a push would send with `git rev-list --objects <candidate> --not --all`"
  - "Walk commits and trees without blobs using `--filter=blob:none`"
  - "Tell unreachable from dangling with `git fsck --unreachable` and `git fsck --no-reflogs`"
  - "Recognise a missing object and restore it with `git hash-object -w`"
sources:
  - title: "git-rev-list(1)"
    url: https://git-scm.com/docs/git-rev-list
  - title: "git-fsck(1)"
    url: https://git-scm.com/docs/git-fsck
  - title: "Git Internals — Maintenance and Data Recovery"
    url: https://git-scm.com/book/en/v2/Git-Internals-Maintenance-and-Data-Recovery
resources:
  - title: "gitrevisions(7)"
    url: https://git-scm.com/docs/gitrevisions
    kind: reference
    note: "What `--all`, `--not` and `<a>..<b>` mean as sets of commits."
  - title: "Partial clone"
    url: https://git-scm.com/docs/partial-clone
    kind: spec
    note: "Where the `--filter` options in this lesson come from."
---

## Reachable means kept

Git has no reference counts and no delete command for objects. An object survives because a walk can arrive at it, starting from the refs and following the only links objects have: a commit to its parents, a commit to its tree, a tree to its subtrees and blobs, a tag to the thing it tags. Reachable means kept. Everything else is waiting to be collected.

The lab is a small repository with two branches, a tag, and — deliberately — some rubbish in it.

```console runnable
$ ls
bakery.md
hours.md
mill.md

$ git log --oneline --all --decorate
9897aa5 (season-one) season: winter
d463f9e season: autumn
b82cbb5 (HEAD -> main, tag: v1) book: the mill
2bebb1e book: the bakery
56494d8 book: the opening page

$ git tag --list
v1
```

Five commits across `main` and `season-one`, with `v1` tagging the tip of `main`.

## Walking the objects

`git rev-list` is the commit walk that nearly every Git command is built on. Add `--objects` and it walks the trees and blobs those commits point at as well.

```console runnable
$ git rev-list --objects --all
9897aa5a44d01de8ce06757c962d2f91a7fa6a1b
d463f9eeef699718e4d10af32f69fd27b1c1f0b2
b82cbb52197d76fdc2402e70505eaeed90af4d45
2bebb1e5615e1a6838c9f434070acdaf75d6b949
56494d86e21d9cbc61c1971192bfd813d732ea61
c708a6759cfe1daf721065c22d44e232eea387f1 v1
e4cb8286703ef6090643f3bf8848f96bc50190e7 
6fcb3fa9811daf40a18595ff4b46c871736abc7f bakery.md
a73183460a2c58182234890e77c181ef946c474f hours.md
2561a0045b0e6ed8e800fe56f0cedcaa08f9625c mill.md
2dfd21978d32d570326de071bc5bdc66eeffa8e3 season.md
81b63aab81e1c0e21b160703cb64aa556af95acf 
63f9dff7f43374a6fed7581b85f3b9b6ffab74c4 season.md
0a671ec4e305f0ce5527a0acc1a8034965cf066d 
59012685bdc60fd809a538600f98b4425da22c7f 
8ea40d1b26b0c62d3afef688bfaa100858768212 
```

Sixteen lines. The commits come first, as bare names. Everything after that has a second column — the path the object was first seen under during the walk — except the root trees, which have nothing to be called and print a trailing space and no name. The tag object `c708a675…` prints with the tag's own name, `v1`.

Two blobs are called `season.md`, because they are two versions of that file and each version is its own object. The name column is a hint for humans and for packing heuristics, not part of the object: the same blob under two paths prints whichever path the walk found first.

## What exists, and what is reachable

```console runnable
$ git rev-list --objects --all | wc -l
16

$ git cat-file --batch-all-objects --batch-check | wc -l
20
```

Sixteen objects are reachable. Twenty exist. The four-object difference is the part of the repository that nothing points at — and `git gc` would delete it, which is the subject [[packs-and-performance]] and [[maintenance-and-integrity]] both circle around. Finding out what those four are is the second half of this lesson.

## Counting one branch

```console runnable
$ git rev-list --count --all
5

$ git rev-list --count main
3

$ git rev-list --objects main | wc -l
9
```

`--count` replaces the output with a number. Five commits across all refs, three on `main`, and nine objects reachable from `main` — three commits, three trees and three blobs, since each commit here added one file to the root.

## What one ref adds over another

```console runnable
$ git rev-list --objects season-one --not main
9897aa5a44d01de8ce06757c962d2f91a7fa6a1b
d463f9eeef699718e4d10af32f69fd27b1c1f0b2
e4cb8286703ef6090643f3bf8848f96bc50190e7 
2dfd21978d32d570326de071bc5bdc66eeffa8e3 season.md
81b63aab81e1c0e21b160703cb64aa556af95acf 
63f9dff7f43374a6fed7581b85f3b9b6ffab74c4 season.md

$ git rev-list --objects season-one --not main | wc -l
6
```

`--not main` removes everything reachable from `main` from the walk. What is left is exactly what `season-one` contributes: two commits, their two root trees, and two blobs. This is the set-arithmetic underneath `main..season-one`, and the reason a fetch of a branch you already mostly have is small.

## The question a push asks

A push has to work out which objects the other side is missing. Written as a walk, that is: everything reachable from the thing I want to send, minus everything reachable from anything either of us already has.

```console runnable
$ git switch --detach main
HEAD is now at b82cbb5 book: the mill

$ printf "Hay delivery at four.\n" > hay.md

$ git add hay.md

$ GIT_AUTHOR_DATE="2026-09-08T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-08T07:00:00+00:00" git commit -q -m "book: the hay"

$ git rev-parse HEAD
a3d518810e1e755b3960ef9fd092cc6cbd616c6b

$ git switch main
Warning: you are leaving 1 commit behind, not connected to
any of your branches:

  a3d5188 book: the hay

If you want to keep it by creating a new branch, this may be a good time
to do so with:

 git branch <new-branch-name> a3d5188

Switched to branch 'main'

$ git rev-list --objects a3d518810e1e755b3960ef9fd092cc6cbd616c6b --not --all
a3d518810e1e755b3960ef9fd092cc6cbd616c6b
c492f8507c64e4255af80c543679b31126fa787b 
cdeb7dd04c5a212dcb6537cade8ddf29e9a6987e hay.md
```

Three things happened there worth separating.

The commit was made on a detached HEAD, so no branch points at it. `git switch main` noticed and warned — `you are leaving 1 commit behind, not connected to any of your branches` — and told you the one command that would keep it.

Then the walk: `git rev-list --objects a3d5188… --not --all` printed the commit, its root tree, and the `hay.md` blob. Three objects, which is precisely what would travel if this commit were pushed to a server that already had the rest.

And the subtlety worth remembering: **`--all` means every ref plus HEAD**. Asking this question while still on the detached commit prints nothing at all, because HEAD was one of the roots being subtracted and the candidate excluded itself. That is the shape of the negotiation in [[protocols-and-negotiation]] — the answer depends entirely on which roots you call "already have".

## Walking without the contents

```console runnable
$ git rev-list --objects --filter=blob:none --all
9897aa5a44d01de8ce06757c962d2f91a7fa6a1b
d463f9eeef699718e4d10af32f69fd27b1c1f0b2
b82cbb52197d76fdc2402e70505eaeed90af4d45
2bebb1e5615e1a6838c9f434070acdaf75d6b949
56494d86e21d9cbc61c1971192bfd813d732ea61
c708a6759cfe1daf721065c22d44e232eea387f1 v1
e4cb8286703ef6090643f3bf8848f96bc50190e7 
81b63aab81e1c0e21b160703cb64aa556af95acf 
0a671ec4e305f0ce5527a0acc1a8034965cf066d 
59012685bdc60fd809a538600f98b4425da22c7f 
8ea40d1b26b0c62d3afef688bfaa100858768212 

$ git rev-list --objects --filter=blob:none --all | wc -l
11
```

Same walk, blobs omitted: eleven objects instead of sixteen. `--filter=blob:none` is the option behind a blobless partial clone — the history, the directory structure and the names arrive, and file contents are fetched only when something actually reads them.

## Four words for an object's standing

`git fsck` checks every object it can find and reports the ones whose standing is unusual. Its vocabulary is worth learning exactly, because the four words are not synonyms:

- **reachable** — a walk from the roots arrives at it.
- **unreachable** — no walk from the roots arrives at it.
- **dangling** — unreachable, *and* no other unreachable object points at it. The top of a piece of abandoned history.
- **missing** — something points at it and it is not there. This is damage.

```console runnable
$ git fsck
dangling blob 6bc01eb4c01094a39d1a258a917549229a090b7e
```

One line, from a repository we just measured as holding four unreachable objects. The reason is the default: **`git fsck` treats reflog entries as roots.** The abandoned commits in this lab are all still named in a reflog, so as far as the default run is concerned they are reachable, and the only thing left over is a blob that was written with `git hash-object -w` and never committed — no reflog mentions a blob.

```console runnable
$ git fsck --no-reflogs
dangling commit 22d6ceebc17bea18e2ae7c56fe850ea7dcb52586
dangling commit a3d518810e1e755b3960ef9fd092cc6cbd616c6b
dangling blob 6bc01eb4c01094a39d1a258a917549229a090b7e

$ git fsck --no-reflogs --unreachable
unreachable blob 43a91622ddbc449ea1820cfd66df720072b1f77d
unreachable tree c492f8507c64e4255af80c543679b31126fa787b
unreachable blob cdeb7dd04c5a212dcb6537cade8ddf29e9a6987e
unreachable commit 22d6ceebc17bea18e2ae7c56fe850ea7dcb52586
unreachable commit a3d518810e1e755b3960ef9fd092cc6cbd616c6b
unreachable blob 6bc01eb4c01094a39d1a258a917549229a090b7e
unreachable tree f0fd1cf5b322c5a77d1a8d5edf3ba612a90a9087
```

With `--no-reflogs`, the real picture. Three dangling objects: two commits that nothing points at — one abandoned by a `git reset`, one left behind by that detached HEAD — and the loose blob. Seven unreachable objects: those three plus the trees and blobs hanging below the two commits.

That is the dangling-versus-unreachable distinction made concrete. The tree under an abandoned commit is unreachable, but it is not dangling, because the commit above it points at it. Listing dangling objects gives you the handful of starting points worth looking at; listing unreachable objects gives you everything that would be deleted.

```console runnable
$ git rev-list --objects --all | wc -l
16

$ git cat-file --batch-all-objects --batch-check | wc -l
23
```

Twenty-three objects exist now, sixteen are reachable, and `git fsck --no-reflogs --unreachable` printed exactly seven lines. The arithmetic closes, which is the point of this lesson: there is no bookkeeping anywhere in Git that these numbers come from. They are the result of a walk.

## Missing is different

Unreachable objects are normal. A missing object is damage, and it behaves differently from anything above: nothing warns you until some command needs those exact bytes.

```console runnable
$ cd .. && cp -r book damaged && cd damaged && git rev-parse HEAD:mill.md
2561a0045b0e6ed8e800fe56f0cedcaa08f9625c

$ rm -f .git/objects/25/61a0045b0e6ed8e800fe56f0cedcaa08f9625c

$ git log --oneline -1
b82cbb5 book: the mill

$ git status --short

$ git cat-file -p HEAD:mill.md
fatal: Not a valid object name HEAD:mill.md

$ git fsck
missing blob 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c
dangling blob 6bc01eb4c01094a39d1a258a917549229a090b7e
```

A copy of the repository with one loose object file deleted. `git log` still works, because a log of subjects never opens a blob. `git status` printed nothing and succeeded, because the file on disk matches the index and the index records the object name without reading it.

`git cat-file -p HEAD:mill.md` fails with `fatal: Not a valid object name HEAD:mill.md` and exit status 128 — a slightly misleading message, since the name is perfectly valid and resolved to an object name; what failed was reading it.

`git fsck` is the command whose job this is: `missing blob 2561a004…`, and exit status 2 rather than 0. [[maintenance-and-integrity]] is where that exit status earns its keep, as the thing a scheduled check tests.

## Putting it back

Nothing in a Git object depends on where it came from, so a missing object can be restored from any copy of the same bytes.

```console runnable
$ git -C ../book cat-file -p 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c | git hash-object -w --stdin
2561a0045b0e6ed8e800fe56f0cedcaa08f9625c

$ git fsck
dangling blob 6bc01eb4c01094a39d1a258a917549229a090b7e

$ git show --stat HEAD
commit b82cbb52197d76fdc2402e70505eaeed90af4d45
Author: Day Baker <day@yard.example>
Date:   Thu Sep 3 07:00:00 2026 +0000

    book: the mill

 mill.md | 1 +
 1 file changed, 1 insertion(+)
```

`git cat-file -p` in the healthy clone printed the contents, `git hash-object -w --stdin` in the damaged one wrote them back — and the name it printed is the name that was missing, because the name is the hash of the bytes. `git fsck` is down to its one dangling blob again, and `git show --stat HEAD` can read the commit it could not read a moment ago.

That is the recovery story at its smallest. At a useful size it is a clone, a bundle or a backup, which is what [[bundles-and-backups]] is for — but the mechanism is this one, and it works because object names are computed rather than assigned.

```console runnable
$ cd ../book && git rev-list --objects --all | wc -l
16

$ git fsck --no-reflogs --unreachable | wc -l
7
```

## Practice

```task
id: reach-count-the-walk
title: Measure the gap between reachable and existing
goal: |
  Work in `~/lab/git-internals/reach-count/book`.

  Write three numbers, one per line, into `~/lab/git-internals/reach-count/counts.txt`: how many objects are reachable from all refs, how many objects exist in the repository, and the number of unreachable ones — counting reflog entries as roots for none of it.
hints:
  - '`git rev-list --objects --all` walks what is reachable; `wc -l` counts it.'
  - '`git cat-file --batch-all-objects --batch-check` lists what exists.'
  - 'The third number is a subtraction, and `git fsck --no-reflogs --unreachable` should agree with it.'
checks:
  - name: The three numbers
    run: "cd /home/learner/lab/git-internals/reach-count && cat counts.txt"
    expect: |
      16
      20
      4
  - name: Three lines, no more
    run: "cd /home/learner/lab/git-internals/reach-count && wc -l < counts.txt"
    expect: "3"
  - name: The walk really finds sixteen
    run: "cd /home/learner/lab/git-internals/reach-count/book && test -s ../counts.txt && git rev-list --objects --all | wc -l"
    expect: "16"
  - name: And fsck agrees about the four
    run: "cd /home/learner/lab/git-internals/reach-count/book && test -s ../counts.txt && git fsck --no-reflogs --unreachable | wc -l"
    expect: "4"
setup: |
  REACH_DIR=/home/learner/lab/git-internals/reach-count
  @include shared/reach-start.sh
solution: |
  cd ~/lab/git-internals/reach-count/book
  git rev-list --objects --all | wc -l > ../counts.txt
  git cat-file --batch-all-objects --batch-check | wc -l >> ../counts.txt
  git fsck --no-reflogs --unreachable | wc -l >> ../counts.txt
  cat ../counts.txt
```

```task
id: reach-what-the-branch-adds
title: List what one branch adds over another
goal: |
  Work in `~/lab/git-internals/reach-adds/book`.

  Write the object names that `season-one` adds over `main` — the names alone, no path column — sorted, one per line, into `~/lab/git-internals/reach-adds/added.txt`.
hints:
  - '`--not main` subtracts everything reachable from `main`.'
  - '`--objects` adds trees and blobs to the walk.'
  - 'The first column is the object name: `awk "{print \$1}"`, then `sort`.'
checks:
  - name: The six object names, sorted
    run: "cd /home/learner/lab/git-internals/reach-adds && cat added.txt"
    expect: |
      2dfd21978d32d570326de071bc5bdc66eeffa8e3
      63f9dff7f43374a6fed7581b85f3b9b6ffab74c4
      81b63aab81e1c0e21b160703cb64aa556af95acf
      9897aa5a44d01de8ce06757c962d2f91a7fa6a1b
      d463f9eeef699718e4d10af32f69fd27b1c1f0b2
      e4cb8286703ef6090643f3bf8848f96bc50190e7
  - name: No path column survived
    run: "cd /home/learner/lab/git-internals/reach-adds && grep -c ' ' added.txt || true"
    expect: "0"
  - name: Two of the six are commits
    run: "cd /home/learner/lab/git-internals/reach-adds/book && test -s ../added.txt && git rev-list --count season-one --not main"
    expect: "2"
  - name: And every name in the file is an object Git has
    run: "cd /home/learner/lab/git-internals/reach-adds/book && test -s ../added.txt && git cat-file --batch-check < ../added.txt | grep -c -v missing"
    expect: "6"
setup: |
  REACH_DIR=/home/learner/lab/git-internals/reach-adds
  @include shared/reach-start.sh
solution: |
  cd ~/lab/git-internals/reach-adds/book
  git rev-list --objects season-one --not main
  git rev-list --objects season-one --not main | awk '{print $1}' | sort > ../added.txt
  cat ../added.txt
```

```task
id: reach-find-the-lost-commit
title: Find the commit nothing points at
goal: |
  Work in `~/lab/git-internals/reach-lost/book`.

  One commit in this repository is reachable from no branch and no tag — only a reflog entry remembers it. Find it without reading the reflog, and write two lines into `~/lab/git-internals/reach-lost/lost.txt`: its full object name, then its subject line.
hints:
  - '`git fsck` counts reflog entries as roots unless you tell it not to.'
  - '`--no-reflogs` with `--unreachable`, or `--no-reflogs` alone for the dangling ones.'
  - '`git log -1 --format=%s <name>` prints a subject.'
checks:
  - name: The name and the subject
    run: "cd /home/learner/lab/git-internals/reach-lost && cat lost.txt"
    expect: |
      22d6ceebc17bea18e2ae7c56fe850ea7dcb52586
      book: closed on Sunday
  - name: The first line names a commit
    run: "cd /home/learner/lab/git-internals/reach-lost/book && git cat-file -t $(sed -n 1p ../lost.txt)"
    expect: "commit"
  - name: Whose subject is the second line
    run: "cd /home/learner/lab/git-internals/reach-lost/book && git log -1 --format=%s $(sed -n 1p ../lost.txt)"
    expect: "book: closed on Sunday"
  - name: And it is still unreachable
    run: "cd /home/learner/lab/git-internals/reach-lost/book && test -s ../lost.txt && git fsck --no-reflogs --unreachable | grep -c '22d6ceebc17bea18e2ae7c56fe850ea7dcb52586'"
    expect: "1"
setup: |
  REACH_DIR=/home/learner/lab/git-internals/reach-lost
  @include shared/reach-start.sh
solution: |
  cd ~/lab/git-internals/reach-lost/book
  git fsck --no-reflogs
  git fsck --no-reflogs --unreachable
  git rev-parse 22d6ceebc17bea18e2ae7c56fe850ea7dcb52586 > ../lost.txt
  git log -1 --format=%s 22d6ceebc17bea18e2ae7c56fe850ea7dcb52586 >> ../lost.txt
  cat ../lost.txt
```

```task
id: reach-the-dangling-blob
title: Read the dangling blob
goal: |
  Work in `~/lab/git-internals/reach-dangling/book`.

  A plain `git fsck` reports exactly one object in this repository. Write its object name into `~/lab/git-internals/reach-dangling/oid.txt` and its contents into `~/lab/git-internals/reach-dangling/contents.txt`.
hints:
  - 'Run `git fsck` with no options at all.'
  - 'The third field of its output is the object name.'
  - '`git cat-file -p` prints an object by name.'
checks:
  - name: The object name
    run: "cd /home/learner/lab/git-internals/reach-dangling && cat oid.txt"
    expect: "6bc01eb4c01094a39d1a258a917549229a090b7e"
  - name: The contents
    run: "cd /home/learner/lab/git-internals/reach-dangling && cat contents.txt"
    expect: "Delivery at four."
  - name: It is a blob
    run: "cd /home/learner/lab/git-internals/reach-dangling/book && git cat-file -t $(cat ../oid.txt)"
    expect: "blob"
  - name: And a plain fsck still reports exactly one line
    run: "cd /home/learner/lab/git-internals/reach-dangling/book && test -s ../contents.txt && git fsck | wc -l"
    expect: "1"
setup: |
  REACH_DIR=/home/learner/lab/git-internals/reach-dangling
  @include shared/reach-start.sh
solution: |
  cd ~/lab/git-internals/reach-dangling/book
  git fsck
  git fsck | awk '{print $3}' > ../oid.txt
  git cat-file -p $(cat ../oid.txt) > ../contents.txt
  cat ../oid.txt ../contents.txt
```

## Check yourself

```quiz
id: reach-why-kept
question: "Why does a blob stay in a repository?"
options:
  - id: a
    text: "Because a walk from some root — a ref, HEAD, or a reflog entry — arrives at it through commits and trees"
    correct: true
  - id: b
    text: "Because its reference count is above zero"
  - id: c
    text: "Because it is listed in `.git/index`"
  - id: d
    text: "Because no one has run `git rm` on the file"
explanation: |
  There is no reference count and no deletion bookkeeping in Git. Objects are kept because a walk can reach them and deleted when a walk cannot, which is why every question in this lesson is answered by running a walk rather than by reading a table. The index does keep an object alive for `gc` purposes, but it is one more root, not a count.
```

```quiz
id: reach-not-all
question: "`git rev-list --objects <candidate> --not --all` printed nothing, but the candidate commit certainly has objects. What is the most likely reason?"
options:
  - id: a
    text: "HEAD is one of the roots `--all` subtracts, and HEAD is at the candidate — so it excluded itself"
    correct: true
  - id: b
    text: "`--objects` and `--not` cannot be used together"
  - id: c
    text: "The candidate is unreachable, and `rev-list` skips unreachable commits"
  - id: d
    text: "The objects are packed, and `--objects` only walks loose ones"
explanation: |
  `--all` means every ref under `refs/` plus HEAD. On a detached HEAD sitting on the candidate, the candidate is among the roots being subtracted and the answer is empty — which is exactly right, since a server that already had HEAD would need nothing. Name a narrower set of roots, such as `--branches --tags`, when that is the question you meant to ask.
```

```quiz
id: reach-dangling-vs-unreachable
question: "`git fsck --no-reflogs` reported 3 dangling objects; `git fsck --no-reflogs --unreachable` reported 7. Why the difference?"
options:
  - id: a
    text: "Dangling means unreachable and not pointed at by any other unreachable object — the other four hang below the dangling commits"
    correct: true
  - id: b
    text: "The unreachable list includes reachable objects as well"
  - id: c
    text: "`--unreachable` also counts objects inside packfiles, `--dangling` only loose ones"
  - id: d
    text: "The four extra objects are corrupt, not merely unreachable"
explanation: |
  Every dangling object is unreachable, but not every unreachable object is dangling: a tree below an abandoned commit has something pointing at it. The dangling list is therefore the short list of entry points to look at when recovering work, and the unreachable list is the full set that `gc` would remove.
```

```quiz
id: reach-missing
question: "A loose object file was deleted from `.git/objects`. Which command notices first?"
options:
  - id: a
    text: "`git fsck`, which reports `missing blob` and exits non-zero; `git log` and `git status` can both succeed without ever reading those bytes"
    correct: true
  - id: b
    text: "`git status`, because it verifies every object against the index"
  - id: c
    text: "The next `git commit`, which re-verifies the whole history"
  - id: d
    text: "Nothing notices until `git gc` rebuilds the pack"
explanation: |
  Commands read the objects they need and no others, so damage stays quiet until something asks for those exact bytes — a log of subjects never opens a blob, and a status compares the working tree against index entries that record object names without reading them. `git fsck` is the command whose job is to walk everything, which is why a scheduled integrity check is worth having rather than relying on a command tripping over it.
```
