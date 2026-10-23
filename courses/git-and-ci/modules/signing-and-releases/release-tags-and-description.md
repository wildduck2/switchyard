---
id: release-tags-and-description
title: "Release tags and descriptions"
summary: "A branch name points at whatever was committed last. A release has to mean one thing forever, which is what a tag is for. This lesson separates the two kinds of tag, asks the history which tags contain a commit and which commit a tag points at, and then uses `git describe` to turn any commit into a name built out of the nearest release."
minutes: 75
objectives:
  - "Tell an annotated tag from a lightweight one by its object type"
  - "Read a tag object with `git cat-file -p` and `git show -s`"
  - "List and filter tags with `git tag -l`, `--format` and `--sort=v:refname`"
  - "Ask which tags point at or contain a commit with `--points-at` and `--contains`"
  - "Name any commit with `git describe`, and say what each part of the name means"
  - "Use `--tags`, `--long`, `--abbrev=0`, `--match`, `--dirty` and `--always` to change what it answers"
sources:
  - title: "git-tag(1)"
    url: https://git-scm.com/docs/git-tag
  - title: "git-describe(1)"
    url: https://git-scm.com/docs/git-describe
  - title: "git-for-each-ref(1)"
    url: https://git-scm.com/docs/git-for-each-ref
resources:
  - title: "gitglossary(7), tag object"
    url: https://git-scm.com/docs/gitglossary#def_tag_object
    kind: reference
    note: "What a tag object holds, and why only one of the two kinds has one."
  - title: "Semantic Versioning"
    url: https://semver.org/
    kind: reference
    note: "The numbering scheme `--sort=v:refname` is built to understand."
---

## A branch moves, a release does not

`main` means whatever was committed last. That is the whole point of a branch, and it is exactly what a release must not do. Something that shipped has to keep meaning the same commit a year later, and a tag is the reference that does not move.

Two kinds of tag can be made, and the difference is not cosmetic. A lightweight tag is a file under `refs/tags/` holding a commit's name, and nothing else: no author, no date, no message. An annotated tag is a reference pointing at a real object of its own — a tag object — which records who made it, when, and why, and which in turn points at the commit.

The lab has a history with both in it.

```console runnable
$ cd ~/lab/signing-and-releases/tags/book

$ ls
oven.md
yard.md

$ git log --oneline --decorate --all
760ecd5 (side) stall: note the pie stall
797cbda stall: note the bread stall
7fa3458 (HEAD -> main) yard: note the flour delivery
c8b3f3a yard: note the compost day
f64f8e4 (tag: nightly) yard: note the bin day
c273b10 (tag: v1.1.0) oven: note the rack oven
2c5ec8e oven: note the deck oven
b9b248c (tag: v1.0.0) yard: note the cheese stall
20dc757 yard: note the jam stall
7648559 (tag: v0.9.0-rc1) yard: note the gate
ecbfeb0 yard: start the book

$ git tag
nightly
v0.9.0-rc1
v1.0.0
v1.1.0
```

Nine commits on `main`, two more on `side`, and four tags. `git log --decorate` shows all four the same way, which is the first thing to stop believing.

## Which kind is which

`git for-each-ref` reports the type of the object each reference points at, and that is the whole difference.

```console runnable
$ git for-each-ref --format="%(refname:short) %(objecttype) %(objectname:short)" refs/tags
nightly commit f64f8e4
v0.9.0-rc1 tag f227f18
v1.0.0 tag 4ee476e
v1.1.0 tag cf1b84d

$ git cat-file -p v1.0.0
object b9b248c0ef6a2555f6ac3b6d95eea8ae98faaee7
type commit
tag v1.0.0
tagger Day Baker <day@yard.example> 1789286400 +0000

The first opening.
```

Three of them point at an object of type `tag`. `nightly` points straight at a commit. The names in the second column are the tag objects' own names, not the commits' — `v1.0.0` is `4ee476e`, and what it points at is something else again.

A tag object is as plain as a commit object.

```console runnable
$ git show -s v1.0.0
tag v1.0.0
Tagger: Day Baker <day@yard.example>
Date:   Sun Sep 13 08:00:00 2026 +0000

The first opening.

commit b9b248c0ef6a2555f6ac3b6d95eea8ae98faaee7
Author: Day Baker <day@yard.example>
Date:   Sun Sep 13 07:00:00 2026 +0000

    yard: note the cheese stall
```

`git show -s` prints the tag object's header and message, then the commit it points at. Two objects, one command.

Which to use is not really a question for releases: annotated, always. A release wants a date, a name and a sentence, and `git describe` ignores lightweight tags unless told not to. Lightweight tags are for markers you make in passing and delete later.

## Listing and formatting

```console runnable
$ git tag -l "v1.*"
v1.0.0
v1.1.0

$ git tag -n
nightly         yard: note the bin day
v0.9.0-rc1      A first look, before the opening.
v1.0.0          The first opening.
v1.1.0          The second opening, with the ovens.

$ git tag --format="%(refname:short) %(contents:subject)" -l "v1.*"
v1.0.0 The first opening.
v1.1.0 The second opening, with the ovens.
```

`git tag -n` prints the first line of each tag's message. For `nightly`, which has no message, it prints the commit's subject instead — a lightweight tag has nothing of its own to say.

`--format` takes the same placeholders `git for-each-ref` does, which is the way to get exactly one line per tag in a shape a script can read.

## Which tag points at this commit

Two different questions get confused constantly, and Git has a separate option for each.

`--points-at` asks which tags are exactly here.

```console runnable
$ git tag --points-at v1.1.0^{}
v1.1.0

$ git tag --points-at HEAD | wc -l
0
```

`v1.1.0^{}` means the commit that `v1.1.0` eventually points at, peeled through the tag object. Without the `^{}` the question would be about the tag object itself, which no tag points at. `HEAD` has no tags on it at all, which is why the count is zero.

## Which tags contain this commit

`--contains` asks the other question: from which tags can this commit be reached?

```console runnable
$ git tag --contains v1.0.0^{}
nightly
v1.0.0
v1.1.0

$ git tag --no-contains v1.0.0^{}
v0.9.0-rc1
```

The commit `v1.0.0` points at is in the history of `v1.0.0` itself, of `v1.1.0` and of `nightly`, and not of `v0.9.0-rc1`, which came before it. That is the question worth asking when somebody reports a bug and the fix has to be traced to the first release carrying it.

`--merged` and `--no-merged` ask the same shape of question about a branch rather than a commit.

```console runnable
$ git tag --merged main
nightly
v0.9.0-rc1
v1.0.0
v1.1.0

$ git tag --no-merged side
nightly
```

`v0.9.0-rc1`, `v1.0.0` and `v1.1.0` are all in `side`'s history, because `side` grew out of `v1.1.0`. `nightly` is not, because it was made on `main` after the branch split.

## Naming a commit after the nearest release

`git describe` answers the question a build number is really asking: where is this, relative to the last release?

```console runnable
$ git describe
v1.1.0-3-g7fa3458

$ git describe --tags
nightly-2-g7fa3458

$ git describe --abbrev=0
v1.1.0

$ git describe --long v1.0.0
v1.0.0-0-gb9b248c

$ git describe --tags --match "v1.0*"
v1.0.0-5-g7fa3458
```

`v1.1.0-3-g7fa3458` has three parts. `v1.1.0` is the nearest tag reachable from here. `3` is how many commits have been made since it. `g7fa3458` is the commit itself, with a `g` in front to say it is a Git name — a convention inherited from the days when the same string had to work for other systems too.

Plain `git describe` only looks at annotated tags. `--tags` tells it to consider lightweight ones too, which is why the answer changes to `nightly-2-g7fa3458`: `nightly` is closer.

`--abbrev=0` throws away everything after the tag, giving just the nearest release name. `--long` does the opposite and always prints all three parts, even when the commit is exactly on a tag, so that a build script gets a name of a predictable shape.

`--match` restricts which tags count, by the same pattern `git tag -l` takes.

## Dirty, and nothing to describe

Two more flags matter to anyone stamping a version into a build.

```console runnable
$ echo "A line nobody committed." >> yard.md

$ git describe --tags --dirty
nightly-2-g7fa3458-dirty

$ git checkout -- yard.md

$ git describe --tags main~8
fatal: No tags can describe 'ecbfeb096bb73fd9e7e7c2b6b2dec3ebc465c5d8'.
Try --always, or create some tags.

$ git describe --tags --always main~8
ecbfeb0
```

`--dirty` appends a marker when the working tree does not match the commit, which is the difference between a build of something that is in the history and a build of something that only exists on one machine.

The first commit in the repository has no tag anywhere behind it, so there is nothing to describe and `git describe` says so and exits with a failure. `--always` makes it fall back to the abbreviated commit name instead of failing, which is what a build script wants: a name, always, even from a repository with no releases in it yet.

## Making the two kinds

`git tag -a` makes an annotated tag and wants a message. `git tag` with nothing but a name makes a lightweight one.

```console runnable
$ git tag -a v1.2.0 main~1 -m "The third opening, with the bins."

$ git tag quick

$ git cat-file -t v1.2.0
tag

$ git cat-file -t quick
commit

$ git cat-file -p v1.2.0
object c8b3f3a6af789ce8f3e6ea769abf1c52e6570af3
type commit
tag v1.2.0
tagger Day Baker <day@yard.example> 1792499291 +0000

The third opening, with the bins.
```

`git cat-file -t` is the proof. One is a `tag`, the other is a `commit`, because the lightweight tag is nothing more than a second name for the commit.

The tag object holds the commit it points at, its own name, who made it and when, and the message. Nothing else, and nothing about the content: a tag is a label, not a snapshot. The snapshot is the commit's.

## Version order is not alphabetical order

```console runnable
$ git tag -a v1.10.0 -m "The tenth opening, eight releases later."

$ git tag -l "v1.*"
v1.0.0
v1.1.0
v1.10.0
v1.2.0

$ git tag -l "v1.*" --sort=v:refname
v1.0.0
v1.1.0
v1.2.0
v1.10.0

$ git tag --points-at HEAD
quick
v1.10.0

$ git describe
v1.10.0
```

Plain listing is alphabetical, which puts `v1.10.0` before `v1.2.0` because `1` sorts before `2`. `--sort=v:refname` knows the pieces between the dots are numbers. Any list of releases shown to a person should use it.

`git describe` now answers with just `v1.10.0`, with no commit count and no commit name, because `HEAD` is exactly on a tag. That is how a release build is told apart from everything else: the describe string has no dashes in it.

## Moving and deleting

A tag is a reference, so it can be moved and deleted like any other. Both print what the old value was.

```console runnable
$ git tag -f quick main~2
Updated tag 'quick' (was 7fa3458)

$ git tag -d quick
Deleted tag 'quick' (was f64f8e4)

$ git tag
nightly
v0.9.0-rc1
v1.0.0
v1.1.0
v1.10.0
v1.2.0
```

Moving a tag is a bad idea for a release and a perfectly ordinary one for a marker. The reason is that `git fetch` will not update an existing tag by default: anyone who already has `v1.0.0` keeps the old one, and the two repositories quietly disagree about what shipped. A marker nobody fetches can move freely.

Deleting a tag locally does not delete it anywhere else. Removing a published release means pushing a deletion, which is a conversation covered in [[hosting-and-transports]].

## Where everything ended up

```console runnable
$ git describe --tags
v1.10.0

$ git describe --long
v1.10.0-0-g7fa3458

$ git log --oneline -3
7fa3458 yard: note the flour delivery
c8b3f3a yard: note the compost day
f64f8e4 yard: note the bin day
```

A name with no dashes in it means this is a release. A name with three parts means it is some number of commits past one. A name with `-dirty` on the end means it is not in the history at all. Those three shapes are the whole of what a version string from `git describe` can tell you, and they are enough to build from.

## Practice

```task
id: tag-make-an-annotated-release
title: Make a release that keeps its reasons
goal: |
  In the lab's `book`, make an annotated tag called `v1.2.0` on the tip of `main`, with the message `The third opening, with the bins.`

  Then write the type of object the tag points at into `../type.txt`, and the whole tag object into `../object.txt`.
hints:
  - '`git tag -a v1.2.0 -m "The third opening, with the bins."` makes it on the current commit.'
  - '`git cat-file -t v1.2.0 > ../type.txt` says what kind of object the name leads to.'
  - '`git cat-file -p v1.2.0 > ../object.txt` prints the object itself.'
setup: |
  RTAG_DIR=/home/learner/lab/signing-and-releases/naming
  @include shared/release-tags-start.sh
checks:
  - name: It is a tag object, not a commit
    run: "cat /home/learner/lab/signing-and-releases/naming/type.txt"
    expect: "tag"
  - name: It points at the tip of main
    run: "grep -o 'object 7fa3458' /home/learner/lab/signing-and-releases/naming/object.txt"
    expect: "object 7fa3458"
  - name: It carries its own name and message
    run: "grep -o 'tag v1.2.0\\|The third opening, with the bins.' /home/learner/lab/signing-and-releases/naming/object.txt"
    expect: |
      tag v1.2.0
      The third opening, with the bins.
  - name: The tag is in the repository
    run: "cd /home/learner/lab/signing-and-releases/naming/book && git tag -l v1.2.0"
    expect: "v1.2.0"
solution: |
  cd ~/lab/signing-and-releases/naming/book
  git tag -a v1.2.0 -m 'The third opening, with the bins.'
  git cat-file -t v1.2.0 > ../type.txt
  git cat-file -p v1.2.0 > ../object.txt
  cat ../type.txt ../object.txt
```

```task
id: tag-find-what-contains-it
title: Ask the two different questions
goal: |
  In the lab's `book`, write the tags that point exactly at the commit `v1.0.0` leads to into `../at.txt`, and the tags from which that commit can be reached into `../containing.txt`.

  Then write the tags that are not in `side`'s history into `../missing.txt`.
hints:
  - 'Peel the tag to its commit with `^{}`: `git tag --points-at v1.0.0^{} > ../at.txt`.'
  - '`git tag --contains v1.0.0^{} > ../containing.txt` asks the reachability question.'
  - '`git tag --no-merged side > ../missing.txt` asks it about a branch.'
setup: |
  RTAG_DIR=/home/learner/lab/signing-and-releases/locating
  @include shared/release-tags-start.sh
checks:
  - name: One tag is exactly there
    run: "cat /home/learner/lab/signing-and-releases/locating/at.txt"
    expect: "v1.0.0"
  - name: Three tags can reach it
    run: "cat /home/learner/lab/signing-and-releases/locating/containing.txt"
    expect: |
      nightly
      v1.0.0
      v1.1.0
  - name: And one tag is not in side's history
    run: "cat /home/learner/lab/signing-and-releases/locating/missing.txt"
    expect: "nightly"
solution: |
  cd ~/lab/signing-and-releases/locating/book
  git tag --points-at v1.0.0^{} > ../at.txt
  git tag --contains v1.0.0^{} > ../containing.txt
  git tag --no-merged side > ../missing.txt
  cat ../at.txt ../containing.txt ../missing.txt
```

```task
id: tag-describe-a-build
title: Stamp four builds
goal: |
  In the lab's `book`, write four version strings, each on its own line, into `../versions.txt`, in this order:

  the name of the current commit counting annotated tags only; the same counting every tag; the same again after adding the line `A line nobody committed.` to `yard.md`; and the name of the commit `main~8` with the fallback that never fails.

  Leave the working tree dirty afterwards.
hints:
  - 'Append each one: `git describe >> ../versions.txt`.'
  - '`--tags` is what makes the lightweight tag count.'
  - '`--dirty` marks a working tree that does not match the commit, and `--always` falls back to the commit name.'
  - 'The third and fourth both need `--tags` as well.'
setup: |
  RTAG_DIR=/home/learner/lab/signing-and-releases/describing
  @include shared/release-tags-start.sh
checks:
  - name: The four names, in order
    run: "cat /home/learner/lab/signing-and-releases/describing/versions.txt"
    expect: |
      v1.1.0-3-g7fa3458
      nightly-2-g7fa3458
      nightly-2-g7fa3458-dirty
      ecbfeb0
  - name: The working tree really is dirty
    run: "cd /home/learner/lab/signing-and-releases/describing/book && git status --short"
    expect: " M yard.md"
solution: |
  cd ~/lab/signing-and-releases/describing/book
  git describe > ../versions.txt
  git describe --tags >> ../versions.txt
  printf '%s\n' 'A line nobody committed.' >> yard.md
  git describe --tags --dirty >> ../versions.txt
  git describe --tags --always main~8 >> ../versions.txt
  cat ../versions.txt
```

```task
id: tag-list-in-version-order
title: Put ten after two
goal: |
  In the lab's `book`, make two more annotated tags: `v1.2.0` on `main~1` with the message `The third opening.`, and `v1.10.0` on the tip of `main` with the message `The tenth opening.`

  Then write every tag whose name starts with `v1.` into `../plain.txt` in the order `git tag` gives by default, and into `../versions.txt` in version order.
hints:
  - '`git tag -a v1.2.0 main~1 -m "The third opening."` names the commit to tag.'
  - '`git tag -l "v1.*" > ../plain.txt` is the default order.'
  - '`--sort=v:refname` is the version-aware one.'
setup: |
  RTAG_DIR=/home/learner/lab/signing-and-releases/releasing
  @include shared/release-tags-start.sh
checks:
  - name: Alphabetical order puts ten before two
    run: "cat /home/learner/lab/signing-and-releases/releasing/plain.txt"
    expect: |
      v1.0.0
      v1.1.0
      v1.10.0
      v1.2.0
  - name: Version order puts it last
    run: "cat /home/learner/lab/signing-and-releases/releasing/versions.txt"
    expect: |
      v1.0.0
      v1.1.0
      v1.2.0
      v1.10.0
  - name: Both new tags are annotated
    run: "cd /home/learner/lab/signing-and-releases/releasing/book && git cat-file -t v1.2.0 && git cat-file -t v1.10.0"
    expect: |
      tag
      tag
  - name: And the newest one is exactly on HEAD
    run: "cd /home/learner/lab/signing-and-releases/releasing/book && git describe"
    expect: "v1.10.0"
solution: |
  cd ~/lab/signing-and-releases/releasing/book
  git tag -a v1.2.0 main~1 -m 'The third opening.'
  git tag -a v1.10.0 -m 'The tenth opening.'
  git tag -l "v1.*" > ../plain.txt
  git tag -l "v1.*" --sort=v:refname > ../versions.txt
  cat ../plain.txt ../versions.txt
```

```quiz
id: tag-two-kinds
question: "`git cat-file -t release-1` prints `commit`. What kind of tag is `release-1`?"
options:
  - id: a
    text: "Annotated, and the commit is its message"
  - id: b
    text: "Lightweight: the reference points straight at the commit"
    correct: true
  - id: c
    text: "Annotated, but the tag object has been pruned"
  - id: d
    text: "Neither: it is a branch"
explanation: "An annotated tag points at a tag object, so `git cat-file -t` would print `tag`. A lightweight tag is just a reference under `refs/tags/` holding a commit's name, with no object of its own and therefore no tagger, date or message."
```

```quiz
id: tag-points-vs-contains
question: "Which option answers 'which releases include this fix?'"
options:
  - id: a
    text: "`git tag --points-at <commit>`"
  - id: b
    text: "`git tag --contains <commit>`"
    correct: true
  - id: c
    text: "`git tag -l <commit>`"
  - id: d
    text: "`git describe --abbrev=0 <commit>`"
explanation: "`--contains` lists the tags from which the commit can be reached, which is exactly the set of releases carrying it. `--points-at` only finds tags sitting on that one commit, and `git describe --abbrev=0` names the nearest tag behind it, not the releases ahead."
```

```quiz
id: tag-describe-parts
question: "A build stamps itself `v2.3.0-7-gab12cd3`. What does the `7` mean?"
options:
  - id: a
    text: "The seventh release after `v2.3.0`"
  - id: b
    text: "Seven commits have been made since `v2.3.0`"
    correct: true
  - id: c
    text: "Seven files changed since `v2.3.0`"
  - id: d
    text: "The build ran seven times"
explanation: "`git describe` names a commit as the nearest reachable tag, the number of commits between that tag and here, and the commit's own abbreviated name with a `g` in front. A string with no dashes means the commit is exactly on a tag."
```

```quiz
id: tag-always
question: "A build script runs `git describe --tags` in a fresh repository with no tags in it. What happens?"
options:
  - id: a
    text: "It prints the abbreviated commit name"
  - id: b
    text: "It prints nothing and succeeds"
  - id: c
    text: "It fails, saying no tags can describe the commit"
    correct: true
  - id: d
    text: "It prints `v0.0.0`"
explanation: "With nothing to describe from, `git describe` reports a failure rather than inventing a name. `--always` is the flag that makes it fall back to the abbreviated commit name, which is what a build script wants so that it never has no version at all."
```

```quiz
id: tag-version-sort
question: "`git tag -l` lists `v1.10.0` before `v1.2.0`. Why?"
options:
  - id: a
    text: "The tags were made in that order"
  - id: b
    text: "The default order compares the names as text, where `1` comes before `2`"
    correct: true
  - id: c
    text: "`v1.10.0` points at an older commit"
  - id: d
    text: "Annotated tags are listed before lightweight ones"
explanation: "The default is alphabetical by reference name, and alphabetically `v1.1` is a prefix of `v1.10`, which sorts before `v1.2`. `--sort=v:refname` compares the dotted pieces as numbers instead."
```
