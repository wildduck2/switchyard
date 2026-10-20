---
id: commits-and-tag-objects
title: "Commit and tag objects"
summary: "A commit is a short text file: a tree line, some parent lines, two identity lines with epoch timestamps, and a message. `git commit-tree` writes one and prints its name, moving no ref and touching no file — which is how you make a merge, a root commit or a whole history out of nothing but object names. Tag objects have the same shape, and `git mktag` writes them only if they pass a strict check, so this lesson also collects three of its refusals."
minutes: 90
objectives:
  - "Read a commit object's headers with `git cat-file -p` and account for its size"
  - "Write a commit with `git commit-tree` and a parent with `-p`"
  - "Show that `commit-tree` moves no ref, and make the commit history with `git update-ref`"
  - "Build a nested tree from the leaves up and commit it"
  - "Write a merge commit by passing `-p` twice, and a root commit by passing none"
  - "Write an annotated tag object with `git mktag`"
  - "Read three of `git mktag`'s refusals and what each one checks"
  - "Tell an annotated tag from a lightweight one with `git cat-file -t` and `git for-each-ref`"
sources:
  - title: "git-commit-tree(1)"
    url: https://git-scm.com/docs/git-commit-tree
  - title: "git-mktag(1)"
    url: https://git-scm.com/docs/git-mktag
  - title: "Git Internals — Git Objects"
    url: https://git-scm.com/book/en/v2/Git-Internals-Git-Objects
resources:
  - title: "gitformat-commit-graph"
    url: https://git-scm.com/docs/gitformat-commit-graph
    kind: spec
    note: "What Git caches so it does not have to re-read every commit object."
  - title: "git-update-ref(1)"
    url: https://git-scm.com/docs/git-update-ref
    kind: reference
    note: "The command that turns a loose commit into history."
---

## A commit is a text file

```console runnable
$ git log --oneline
63c5913 book: the opening page

$ git cat-file -s HEAD
179

$ git cat-file -p HEAD
tree fb7fa85c1eb4d3f3237e74dc3cf2cc7589affd83
author Day Baker <day@yard.example> 1788246000 +0000
committer Day Baker <day@yard.example> 1788246000 +0000

book: the opening page
```

One hundred and seventy-nine bytes, and every one of them is on screen. A commit object holds:

- `tree` — the snapshot, exactly one;
- `parent` — zero, one or many, in order;
- `author` — who wrote the change, with a timestamp in seconds since the epoch and a UTC offset;
- `committer` — who put it in the repository, in the same format;
- a blank line, then the message.

There is no diff in a commit. The change you see in `git show` is computed, on demand, by comparing this commit's tree with its parent's. There is no branch name in a commit either, no author of record beyond those two lines, and nothing that says where the commit lives.

## Writing one by hand

A commit needs a tree, so we need a tree first. The last lesson gives two ways to get one; here is the stream one.

```console runnable
$ printf "The yard opens at four.\n" | git hash-object -w --stdin
301c323d49bd2c4d8ed85e81beb543f5702e20ce

$ git ls-tree HEAD
100644 blob a73183460a2c58182234890e77c181ef946c474f	hours.md
040000 tree 9b2e183de046a8ec8d998221933a30b6aee7baf9	yard

$ git ls-tree HEAD | sed "s/a73183460a2c58182234890e77c181ef946c474f/301c323d49bd2c4d8ed85e81beb543f5702e20ce/" | git mktree
be2105b62b3606eb3bfdb421cee8f79164e6c74a
```

A new blob for a changed `hours.md`, and a new top-level tree that is the old one with that entry swapped. `sed` is doing the editing because `git ls-tree` output is exactly what `git mktree` eats.

```console runnable
$ GIT_AUTHOR_DATE="2026-09-02T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-02T07:00:00+00:00" git commit-tree be2105b62b3606eb3bfdb421cee8f79164e6c74a -p HEAD -m "book: an earlier start"
80e8d6746afcd4daa0668e08c13df0cf89a7b4d7

$ git cat-file -p 80e8d6746afcd4daa0668e08c13df0cf89a7b4d7
tree be2105b62b3606eb3bfdb421cee8f79164e6c74a
parent 63c591391379d7ce3e1d8beba42df4301e4f9497
author Day Baker <day@yard.example> 1788332400 +0000
committer Day Baker <day@yard.example> 1788332400 +0000

book: an earlier start
```

`git commit-tree` takes the tree, as many `-p` parents as you give it, and a message, and prints the name of the commit object it wrote. The two dates were supplied through the environment so the result is reproducible; without them, the current time goes in and you get a different name every second.

That is the whole command. Nothing else happened.

```console runnable
$ git log --oneline
63c5913 book: the opening page

$ git branch --list
* main

$ git update-ref refs/heads/early 80e8d6746afcd4daa0668e08c13df0cf89a7b4d7

$ git log --oneline early
80e8d67 book: an earlier start
63c5913 book: the opening page
```

`git log` shows the same single commit it showed before, and the only branch is still `main`. The commit exists in the object store and nothing points at it — the state [[git-internals]] calls unreachable. `git update-ref refs/heads/early <commit>` is what turns an object into history, and now `git log early` walks it. Making the object and naming it are two separate acts, which is exactly why plumbing can build a commit and then decide what to do with it. [[refs-and-storage]] is where naming gets its own treatment.

## Building a layout from the leaves up

```console runnable
$ printf "Cakes on Friday and Saturday.\n" | git hash-object -w --stdin
ff81ac53ba746ab77ad7931633aa57a0cb65cbc6

$ git ls-tree HEAD:yard/bakery | sed "s/5b1b07f13e2bb7415e817f71692cb426264fee55/ff81ac53ba746ab77ad7931633aa57a0cb65cbc6/" | git mktree
33325ca6b614c8aab6467e05daf5270dfb31ea78

$ git ls-tree HEAD:yard | sed "s/bf49cba658144f2a2985e3faad2df2fec877c555/33325ca6b614c8aab6467e05daf5270dfb31ea78/" | git mktree
68a9b7a5ea1853e2cd740fdb6982d0fa259e54dd

$ git ls-tree HEAD | sed "s/9b2e183de046a8ec8d998221933a30b6aee7baf9/68a9b7a5ea1853e2cd740fdb6982d0fa259e54dd/" | git mktree
cfdedd85d329fb94244cabecba3056508b1305d1
```

Three `mktree` calls, because a changed file changes every tree above it: the bakery tree, then the yard tree that names it, then the top tree. Everything else — `hours.md`, the whole `yard/mill` tree — is named by exactly the same object as before. That is structural sharing, and it is the reason a commit in a repository of a million files costs a handful of objects.

```console runnable
$ GIT_AUTHOR_DATE="2026-09-03T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-03T07:00:00+00:00" git commit-tree cfdedd85d329fb94244cabecba3056508b1305d1 -p HEAD -m "bakery: saturday cakes"
a1f8c05c13d99e2263b082a75ca3086d448bd121

$ git update-ref refs/heads/cakes a1f8c05c13d99e2263b082a75ca3086d448bd121
```

A second child of the same parent, pointing at the new layout, and a branch pointing at it.

## Merges and roots

```console runnable
$ GIT_AUTHOR_DATE="2026-09-04T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-04T07:00:00+00:00" git commit-tree cfdedd85d329fb94244cabecba3056508b1305d1 -p 80e8d6746afcd4daa0668e08c13df0cf89a7b4d7 -p a1f8c05c13d99e2263b082a75ca3086d448bd121 -m "book: the two together"
3a806db8fb7f560bb67279dded1e49783b8153dc

$ git cat-file -p 3a806db8fb7f560bb67279dded1e49783b8153dc
tree cfdedd85d329fb94244cabecba3056508b1305d1
parent 80e8d6746afcd4daa0668e08c13df0cf89a7b4d7
parent a1f8c05c13d99e2263b082a75ca3086d448bd121
author Day Baker <day@yard.example> 1788505200 +0000
committer Day Baker <day@yard.example> 1788505200 +0000

book: the two together

$ git log --oneline 3a806db8fb7f560bb67279dded1e49783b8153dc
3a806db book: the two together
a1f8c05 bakery: saturday cakes
80e8d67 book: an earlier start
63c5913 book: the opening page
```

Two `-p` options, two `parent` lines, in the order given. That order is not decoration: the first parent is the branch you were on, which is what `git log --first-parent`, `HEAD^1` and every "mainline" calculation in [[merge-engine]] depends on. A commit with two parents is a merge commit, and `commit-tree` will happily give you one without any merging having taken place — the tree we handed it is just one of the two sides.

```console runnable
$ GIT_AUTHOR_DATE="2026-09-05T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-05T07:00:00+00:00" git commit-tree be2105b62b3606eb3bfdb421cee8f79164e6c74a -m "book: a fresh start"
717336464337557220c47ce7f155157e8a4f4275

$ git cat-file -p 717336464337557220c47ce7f155157e8a4f4275
tree be2105b62b3606eb3bfdb421cee8f79164e6c74a
author Day Baker <day@yard.example> 1788591600 +0000
committer Day Baker <day@yard.example> 1788591600 +0000

book: a fresh start

$ git log --oneline 717336464337557220c47ce7f155157e8a4f4275
7173364 book: a fresh start
```

No `-p` at all, and the object has no `parent` line. That is a root commit: `git log` stops there, because there is nowhere else to go. Repositories usually have one, created by the first `git commit`, and nothing stops them having several — an imported history grafted in beside the original is exactly that.

Notice also that the same tree is now reachable from two different commits. Trees do not belong to commits.

## Reproducibility

Everything that goes into a commit object is on that screen: tree, parents, two identities, two timestamps, message. Hash those bytes and you have the name. Change any one of them — a second in the committer date, a space in the message — and the name changes completely.

That is why a rebase cannot preserve commit names, why an amended commit is a new object, and why two machines building the same release from the same inputs with the same fixed dates get byte-identical commits. It is also why `GIT_COMMITTER_DATE` exists: without pinning it, a script that rebuilds a commit gets a new name every time it runs.

## Tag objects

A tag object has the same shape as a commit — headers, blank line, message — with different headers.

```console runnable
$ printf "object 80e8d6746afcd4daa0668e08c13df0cf89a7b4d7\ntype commit\ntag v1\ntagger Day Baker <day@yard.example> 1788332400 +0000\n\nthe first season\n" | git mktag
c3af95b27d9703cab4033be93a45a2f19a67bad6

$ git cat-file -t c3af95b27d9703cab4033be93a45a2f19a67bad6
tag

$ git cat-file -s c3af95b27d9703cab4033be93a45a2f19a67bad6
138

$ git cat-file -p c3af95b27d9703cab4033be93a45a2f19a67bad6
object 80e8d6746afcd4daa0668e08c13df0cf89a7b4d7
type commit
tag v1
tagger Day Baker <day@yard.example> 1788332400 +0000

the first season
```

`object`, `type`, `tag` and `tagger`, then the message. One hundred and thirty-eight bytes, and `git cat-file -t` calls it a tag. Nothing points at it yet; like `commit-tree`, `mktag` writes an object and stops.

```console runnable
$ printf "object 80e8d6746afcd4daa0668e08c13df0cf89a7b4d7\ntype commit\ntag v2\n\nno tagger here\n" | git mktag
error: tag input does not pass fsck: missingTaggerEntry: invalid format - expected 'tagger' line
fatal: tag on stdin did not pass our strict fsck check

$ printf "object 80e8d6746afcd4daa0668e08c13df0cf89a7b4d7\ntype blob\ntag v2\ntagger Day Baker <day@yard.example> 1788332400 +0000\n\nwrong type\n" | git mktag
fatal: object '80e8d6746afcd4daa0668e08c13df0cf89a7b4d7' tagged as 'blob', but is a 'commit' type

$ printf "object 1111111111111111111111111111111111111111\ntype commit\ntag v2\ntagger Day Baker <day@yard.example> 1788332400 +0000\n\nmissing object\n" | git mktag
fatal: could not read tagged object '1111111111111111111111111111111111111111'
```

`git mktag` is the strict one of the plumbing commands, because a malformed tag is a thing you can publish and other people have to cope with. All three attempts exited 128 and wrote nothing:

- no `tagger` line: `error: tag input does not pass fsck: missingTaggerEntry`, then `fatal: tag on stdin did not pass our strict fsck check`. The check is `git fsck`'s tag check, run before writing.
- a `type` that does not match the object: `fatal: object '80e8d674…' tagged as 'blob', but is a 'commit' type`. It looks the object up to find out.
- an object that does not exist: `fatal: could not read tagged object '1111…'`. Unlike `git mktree --missing` or `git write-tree --missing-ok`, there is no option here to proceed anyway.

```console runnable
$ git update-ref refs/tags/v1 c3af95b27d9703cab4033be93a45a2f19a67bad6

$ git tag --list
v1

$ git rev-parse v1
c3af95b27d9703cab4033be93a45a2f19a67bad6

$ git rev-parse v1^{commit}
80e8d6746afcd4daa0668e08c13df0cf89a7b4d7

$ git cat-file -t v1
tag
```

`git update-ref refs/tags/v1 <tag object>` publishes it. `git rev-parse v1` gives the tag object's name; `v1^{commit}` peels through the tag to the commit it points at, which is what every command that wants a commit does automatically. `git cat-file -t v1` says `tag`, not `commit` — a distinction that matters the moment a script compares `git rev-parse v1` with a commit name and finds they differ.

```console runnable
$ GIT_COMMITTER_DATE="2026-09-06T07:00:00+00:00" git tag -a v2 -m "the second season" 80e8d6746afcd4daa0668e08c13df0cf89a7b4d7

$ git cat-file -p v2
object 80e8d6746afcd4daa0668e08c13df0cf89a7b4d7
type commit
tag v2
tagger Day Baker <day@yard.example> 1788678000 +0000

the second season

$ git update-ref refs/tags/v3 80e8d6746afcd4daa0668e08c13df0cf89a7b4d7

$ git for-each-ref refs/tags
c3af95b27d9703cab4033be93a45a2f19a67bad6 tag	refs/tags/v1
33da45ec97357465d5927ad5d143aeace6848c89 tag	refs/tags/v2
80e8d6746afcd4daa0668e08c13df0cf89a7b4d7 commit	refs/tags/v3
```

`git tag -a` is the porcelain for the whole sequence: it builds the same four headers, writes the object, and creates the ref. The object it produced is the same shape as the hand-made one.

And `refs/tags/v3` is a lightweight tag: a ref pointing straight at the commit, with no tag object at all. `git for-each-ref` shows the difference in its type column — two `tag` objects and one `commit` — which is the reliable way for a script to tell them apart. A signature, when there is one, is one more header on the tag object, and that is [[signing-and-releases]].

```console runnable
$ git log --oneline --all
a1f8c05 bakery: saturday cakes
80e8d67 book: an earlier start
63c5913 book: the opening page

$ git fsck --no-dangling
```

Three commits, and `git fsck --no-dangling` says nothing at all. We built five commit objects in this lesson and only three of them are reachable: the merge and the root commit were never named by a ref, so `--all` does not walk them and `git log` cannot see them. They are still in the object store, and the next `git gc` will decide their fate — which is [[maintenance-and-integrity]]'s subject, and the reason `commit-tree` without an `update-ref` is a thing you can quietly leave lying around.

## Practice

```task
id: commit-build-one-by-hand
title: Build a commit by hand
goal: |
  Work in `~/lab/index-and-tree-plumbing/commitone/book`.

  Make a commit whose only change is that `hours.md` holds the single line `The yard closes at nine.`, whose parent is the current commit, and whose message is `book: a closing time`. Use `2026-09-10T07:00:00+00:00` for both the author and the committer date. Point a branch called `closing` at it.

  Do not use `git commit`, and leave `main` where it is.
hints:
  - 'Write the blob first, then a tree, then the commit.'
  - '`git ls-tree HEAD | sed ... | git mktree` edits one entry of a tree.'
  - 'The dates go in `GIT_AUTHOR_DATE` and `GIT_COMMITTER_DATE` in front of `git commit-tree`.'
checks:
  - name: The branch points at the commit
    run: "cd /home/learner/lab/index-and-tree-plumbing/commitone/book && git rev-parse closing"
    expect: "06e29db330469c888ca5ea5c06d51eaa79b02976"
  - name: It has one parent, the old tip
    run: "cd /home/learner/lab/index-and-tree-plumbing/commitone/book && git rev-parse closing^"
    expect: "63c591391379d7ce3e1d8beba42df4301e4f9497"
  - name: And the new text is in it
    run: "cd /home/learner/lab/index-and-tree-plumbing/commitone/book && git cat-file -p closing:hours.md"
    expect: "The yard closes at nine."
  - name: While main has not moved
    run: "cd /home/learner/lab/index-and-tree-plumbing/commitone/book && git rev-parse --verify --quiet closing >/dev/null && git rev-parse main && git log --oneline main | wc -l"
    expect: |
      63c591391379d7ce3e1d8beba42df4301e4f9497
      1
setup: |
  TREE_DIR=/home/learner/lab/index-and-tree-plumbing/commitone
  @include shared/tree-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/commitone/book
  printf "The yard closes at nine.\n" | git hash-object -w --stdin
  git ls-tree HEAD | sed "s/a73183460a2c58182234890e77c181ef946c474f/9235460e17e6507ca06f22503070faa60e658d7d/" | git mktree
  GIT_AUTHOR_DATE="2026-09-10T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-10T07:00:00+00:00" git commit-tree 085e768d17e5397f567cfe541d806138d120bf3e -p HEAD -m "book: a closing time"
  git update-ref refs/heads/closing 06e29db330469c888ca5ea5c06d51eaa79b02976
  git log --oneline closing
```

```task
id: commit-a-root-commit
title: Build a commit with no parent
goal: |
  Work in `~/lab/index-and-tree-plumbing/commitroot/book`.

  Make a second root commit — no parent at all — holding the current commit's tree unchanged, with the message `book: a fresh start` and `2026-09-11T07:00:00+00:00` as both dates. Point a branch called `fresh` at it.
hints:
  - '`HEAD^{tree}` names the tree you want.'
  - 'A root commit is `git commit-tree` with no `-p`.'
  - '`git update-ref refs/heads/fresh <commit>` creates the branch.'
checks:
  - name: The branch points at the commit
    run: "cd /home/learner/lab/index-and-tree-plumbing/commitroot/book && git rev-parse fresh"
    expect: "58bd4c01d7a05c4fb7ec50f7d120322aec9f8b02"
  - name: It has no parent line
    run: "cd /home/learner/lab/index-and-tree-plumbing/commitroot/book && git rev-parse --verify --quiet fresh >/dev/null && git cat-file -p fresh | grep -c '^parent'"
    expect: "0"
  - name: Its history is one commit long
    run: "cd /home/learner/lab/index-and-tree-plumbing/commitroot/book && git log --oneline fresh | wc -l"
    expect: "1"
  - name: And it shares the tree with main
    run: "cd /home/learner/lab/index-and-tree-plumbing/commitroot/book && git rev-parse fresh^{tree} main^{tree}"
    expect: |
      fb7fa85c1eb4d3f3237e74dc3cf2cc7589affd83
      fb7fa85c1eb4d3f3237e74dc3cf2cc7589affd83
setup: |
  TREE_DIR=/home/learner/lab/index-and-tree-plumbing/commitroot
  @include shared/tree-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/commitroot/book
  GIT_AUTHOR_DATE="2026-09-11T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-11T07:00:00+00:00" git commit-tree HEAD^{tree} -m "book: a fresh start"
  git update-ref refs/heads/fresh 58bd4c01d7a05c4fb7ec50f7d120322aec9f8b02
  git cat-file -p fresh
```

```task
id: tag-write-one-by-hand
title: Write an annotated tag object
goal: |
  Work in `~/lab/index-and-tree-plumbing/tagmake/book`.

  Write a tag object for the current commit with `git mktag`: the tag's name is `season-one`, the tagger line is `Day Baker <day@yard.example> 1788764400 +0000`, and the message is `the first season`. Then publish it as `refs/tags/season-one`.
hints:
  - 'The input is four header lines, a blank line, then the message.'
  - 'The headers are `object`, `type`, `tag` and `tagger`, in that order.'
  - '`git update-ref refs/tags/season-one <tag object>` publishes it.'
checks:
  - name: The tag ref names the tag object
    run: "cd /home/learner/lab/index-and-tree-plumbing/tagmake/book && git rev-parse season-one"
    expect: "2cfb104c0c908e3207585b7ee3ea644281533e6a"
  - name: Which is a tag, not a commit
    run: "cd /home/learner/lab/index-and-tree-plumbing/tagmake/book && git cat-file -t season-one"
    expect: "tag"
  - name: It peels to the commit
    run: "cd /home/learner/lab/index-and-tree-plumbing/tagmake/book && git rev-parse season-one^{commit}"
    expect: "63c591391379d7ce3e1d8beba42df4301e4f9497"
  - name: And carries the message
    run: "cd /home/learner/lab/index-and-tree-plumbing/tagmake/book && git cat-file -p season-one | sed -n 6p"
    expect: "the first season"
setup: |
  TREE_DIR=/home/learner/lab/index-and-tree-plumbing/tagmake
  @include shared/tree-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/tagmake/book
  printf "object 63c591391379d7ce3e1d8beba42df4301e4f9497\ntype commit\ntag season-one\ntagger Day Baker <day@yard.example> 1788764400 +0000\n\nthe first season\n" | git mktag
  git update-ref refs/tags/season-one 2cfb104c0c908e3207585b7ee3ea644281533e6a
  git cat-file -p season-one
```

```task
id: tag-what-mktag-refuses
title: Collect three refusals, then get it right
goal: |
  Work in `~/lab/index-and-tree-plumbing/tagrefuse/book`.

  Try to write a tag object called `release-1` with the message `the first release` three times, each time wrong in one way, and append the **last line** of each failure to `~/lab/index-and-tree-plumbing/tagrefuse/errors.txt`, in this order:

  1. tagging the current commit with no `tagger` line at all;
  2. tagging the current commit with `type blob`;
  3. tagging the object `1111111111111111111111111111111111111111` with `type commit`.

  Attempts 2 and 3 use the tagger line `Day Baker <day@yard.example> 1788764400 +0000`. Then write the correct tag — current commit, `type commit`, that same tagger line — and publish it as `refs/tags/release-1`.
hints:
  - 'The messages are on standard error: `2>&1 | tail -1 >> errors.txt`.'
  - 'Nothing is written when `mktag` refuses, so the first three attempts leave no objects behind.'
  - 'The fourth attempt is the one from the previous task, with a different name and message.'
checks:
  - name: The three refusals
    run: "cd /home/learner/lab/index-and-tree-plumbing/tagrefuse && cat errors.txt"
    expect: |
      fatal: tag on stdin did not pass our strict fsck check
      fatal: object '63c591391379d7ce3e1d8beba42df4301e4f9497' tagged as 'blob', but is a 'commit' type
      fatal: could not read tagged object '1111111111111111111111111111111111111111'
  - name: The tag that worked
    run: "cd /home/learner/lab/index-and-tree-plumbing/tagrefuse/book && git rev-parse release-1"
    expect: "e5973f9bf7329d905ddea3ff84a7041d3342bd0b"
  - name: It is a tag object on the commit
    run: "cd /home/learner/lab/index-and-tree-plumbing/tagrefuse/book && git cat-file -t release-1 && git rev-parse release-1^{commit}"
    expect: |
      tag
      63c591391379d7ce3e1d8beba42df4301e4f9497
  - name: And it is the only tag
    run: "cd /home/learner/lab/index-and-tree-plumbing/tagrefuse/book && test -s ../errors.txt && git tag --list"
    expect: "release-1"
setup: |
  TREE_DIR=/home/learner/lab/index-and-tree-plumbing/tagrefuse
  @include shared/tree-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/tagrefuse/book
  printf "object 63c591391379d7ce3e1d8beba42df4301e4f9497\ntype commit\ntag release-1\n\nthe first release\n" | git mktag 2>&1 | tail -1 > ../errors.txt
  printf "object 63c591391379d7ce3e1d8beba42df4301e4f9497\ntype blob\ntag release-1\ntagger Day Baker <day@yard.example> 1788764400 +0000\n\nthe first release\n" | git mktag 2>&1 | tail -1 >> ../errors.txt
  printf "object 1111111111111111111111111111111111111111\ntype commit\ntag release-1\ntagger Day Baker <day@yard.example> 1788764400 +0000\n\nthe first release\n" | git mktag 2>&1 | tail -1 >> ../errors.txt
  cat ../errors.txt
  printf "object 63c591391379d7ce3e1d8beba42df4301e4f9497\ntype commit\ntag release-1\ntagger Day Baker <day@yard.example> 1788764400 +0000\n\nthe first release\n" | git mktag
  git update-ref refs/tags/release-1 e5973f9bf7329d905ddea3ff84a7041d3342bd0b
  git tag --list
```

## Check yourself

```quiz
id: commit-what-is-in-it
question: "Where is the diff stored in a commit object?"
options:
  - id: a
    text: "Nowhere — a commit stores one tree, its parents, two identities and a message; the diff is computed against the parent when you ask for it"
    correct: true
  - id: b
    text: "After the message, in unified diff format"
  - id: c
    text: "In a separate object the commit points at"
  - id: d
    text: "In the packfile, as a delta against the parent commit"
explanation: |
  Commits are snapshots, not changes. `git show` computes the diff on the spot by walking this commit's tree against its parent's, which is why a merge commit can show nothing at all and why the same commit can be displayed against a different parent with `-m`. Packfile deltas are a storage trick underneath, unrelated to what the commit object contains.
```

```quiz
id: commit-tree-moves-nothing
question: "`git commit-tree` printed a commit name. What changed in the repository?"
options:
  - id: a
    text: "One new object exists; no ref, no HEAD, no index and no file in the working tree moved"
    correct: true
  - id: b
    text: "The current branch advanced to the new commit"
  - id: c
    text: "HEAD was detached onto the new commit"
  - id: d
    text: "Nothing at all until you run `git commit`"
explanation: |
  Writing the object and naming it are separate acts, and `commit-tree` only does the first — the commit is unreachable until `git update-ref` or a branch update points something at it. That separation is what lets a script build several candidate commits and decide afterwards which one to keep.
```

```quiz
id: commit-parents-order
question: "You pass `-p A -p B` to `git commit-tree`. Does the order matter?"
options:
  - id: a
    text: "Yes: the first parent is the mainline, which is what `HEAD^1`, `git log --first-parent` and merge-base calculations follow"
    correct: true
  - id: b
    text: "No: parents are stored as an unordered set"
  - id: c
    text: "Yes, but only for display in `git log --graph`"
  - id: d
    text: "No: Git reorders them by commit date when it writes the object"
explanation: |
  Parent lines are stored in the order given, and that order is load-bearing. Swapping them produces a different object with a different name, and it changes what `--first-parent` reports — which for a repository that merges feature branches into a trunk is the difference between a readable mainline and nonsense.
```

```quiz
id: tag-annotated-vs-lightweight
question: "`git cat-file -t v1` says `tag` and `git cat-file -t v3` says `commit`. What is the difference between the two tags?"
options:
  - id: a
    text: "`v1` is annotated — the ref points at a tag object that points at the commit; `v3` is lightweight — the ref points straight at the commit"
    correct: true
  - id: b
    text: "`v3` is broken: a tag ref must always point at a tag object"
  - id: c
    text: "`v1` is signed and `v3` is not"
  - id: d
    text: "`v3` is a branch that happens to live under `refs/tags/`"
explanation: |
  A lightweight tag is nothing but a ref, so it carries no tagger, no date, no message and no signature. An annotated tag is a real object with all of those, and the ref points at it — which is why `git rev-parse v1` and `git rev-parse v1^{commit}` give different answers, and why release tooling insists on annotated tags.
```
