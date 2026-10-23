---
id: shallow-clone-boundaries
title: "Shallow history boundaries"
summary: "A shallow clone cuts the history instead of the file contents, and unlike a partial clone it does not go back for what it left. This lesson clones by depth and by date, reads the boundary Git records, deepens it, restores it completely, and shows the three things a shallow clone quietly gets wrong."
minutes: 85
objectives:
  - "Clone with `--depth` and read the boundary in `.git/shallow`"
  - "Recognise a grafted commit in `git log --decorate`"
  - "See what a shallow clone silently cannot answer"
  - "Clone by date with `--shallow-since` and by ref with `--shallow-exclude`"
  - "Extend the history with `git fetch --deepen` and `--depth`"
  - "Restore it completely with `git fetch --unshallow`"
  - "Know when a push from a shallow clone is refused"
sources:
  - title: "git-clone(1), --depth and --shallow-since"
    url: https://git-scm.com/docs/git-clone#Documentation/git-clone.txt---depthltdepthgt
  - title: "git-fetch(1), --deepen and --unshallow"
    url: https://git-scm.com/docs/git-fetch#Documentation/git-fetch.txt---unshallow
  - title: "gitrepository-layout(5), shallow"
    url: https://git-scm.com/docs/gitrepository-layout#Documentation/gitrepository-layout.txt-shallow
resources:
  - title: "git-rev-parse(1), --is-shallow-repository"
    url: https://git-scm.com/docs/git-rev-parse#Documentation/git-rev-parse.txt---is-shallow-repository
    kind: reference
    note: "The one-word answer a script should ask for before trusting anything about history."
  - title: "Get up to speed with partial clone and shallow clone"
    url: https://github.blog/open-source/git/get-up-to-speed-with-partial-clone-and-shallow-clone/
    kind: article
    note: "The two techniques side by side, and why shallow is the one to be careful with."
---

## A different cut

A partial clone leaves out objects and remembers where to get them. A shallow clone leaves out **commits**, and does not. Where a partial clone fetches what it needs the moment something asks, a shallow clone answers from what it has and gives you a wrong answer without saying so.

That makes it the sharper tool and the more dangerous one. It is also, for a build that will be thrown away in four minutes, exactly right.

The lab has fourteen commits made on twelve consecutive days, with two tags and a side branch that was merged back.

```console runnable
$ cd ~/lab/sparse-and-partial/shallow

$ ls
src
yard.git

$ git -C src log --graph --oneline --decorate --all
* ec8c9f3 (HEAD -> main) yard: the gate code
* 8ff0dcf docs: the rota
* 515f7f7 tools: sweeping
*   c23394e book: bring in the night work
|\  
| * b07c55a (nightwork) night: the second shift
| * 594b518 night: the bread timings
* | 92703c4 (tag: v2) docs: the numbers
* | 9f14bf9 yard: note the hose
|/  
* fd751a6 docs: start the handbook
* c0c5057 bakery: note the second oven
* 8489773 yard: note the compost day
* fb4e4ee (tag: v1) bakery: ovens and flour
* 41395da yard: opening and locking
* f928ce6 book: start the yard book

$ git -C src rev-list --count HEAD
14
```

The dates are a day apart, which matters later: `--shallow-since` cuts by date and needs somewhere unambiguous to cut. The merge matters too, because depth is counted along every parent.

## One commit and nothing else

```console runnable
$ YARD=file://$HOME/lab/sparse-and-partial/shallow/yard.git

$ git clone --depth=1 "$YARD" one
Cloning into 'one'...

$ cd one

$ git log --oneline --decorate
ec8c9f3 (grafted, HEAD -> main, origin/main, origin/HEAD) yard: the gate code

$ cat .git/shallow
ec8c9f36edbe62cf0a03e65f5b9e1e1df0efc0ea

$ git rev-parse --is-shallow-repository
true

$ git rev-list --count HEAD
1

$ git count-objects -v | grep "^in-pack:"
in-pack: 16
```

A single commit. Three things record what happened.

`git log --decorate` marks it **grafted**: a commit whose parents are not here and which Git is to treat as a root. The real commit has a parent — its object says so — and Git is deliberately ignoring that line.

`.git/shallow` is the file that says so. It holds one id per line: the commits at which the history has been cut. Everything in it is a graft point, and the file is the whole of the mechanism.

`git rev-parse --is-shallow-repository` answers in one word, which is what a script should ask before it trusts anything else.

Sixteen objects for a repository whose full clone is more than four times that: one commit, its trees and the blobs of the files in it.

## What it gets wrong

Some of this is honest failure. Some of it is not.

```console runnable
$ git log --oneline --since=2026-09-01
ec8c9f3 yard: the gate code

$ git show --oneline --no-patch HEAD~1
fatal: ambiguous argument 'HEAD~1': unknown revision or path not in the working tree.
Use '--' to separate paths from revisions, like this:
'git <command> [<revision>...] -- [<file>...]'

$ git log --oneline nightwork
fatal: ambiguous argument 'nightwork': unknown revision or path not in the working tree.
Use '--' to separate paths from revisions, like this:
'git <command> [<revision>...] -- [<file>...]'

$ git branch -r
  origin/HEAD -> origin/main
  origin/main

$ git tag

$ git describe --tags
fatal: No names found, cannot describe anything.

$ git blame README.md
^ec8c9f3 (Day Baker 2026-09-12 07:00:00 +0000 1) The yard book.
```

Start with the honest ones. `HEAD~1` does not exist, and Git says so rather than inventing a parent. The `nightwork` branch is not here at all — more on that in a moment. `git describe --tags` cannot work, because no tag is in this history and describe has nothing to count back to.

Now the dishonest one, which is the first command. `git log --since=2026-09-01` is a question about eleven days of history, and the answer is one commit with no warning, no exit code and nothing in the output to suggest the question was not fully answered. Any script that counts commits, lists authors, finds when something changed or checks whether a commit is an ancestor will get a confident wrong answer from a shallow clone.

`git blame` is the same failure in a nicer costume. Every line of `README.md` is attributed to `ec8c9f3`, a commit that did not write any of them, with a caret in front of the id. The caret means boundary — blame got to the edge of what it has and stopped — and it is the only indication you are given.

```console runnable
$ git config --get remote.origin.fetch
+refs/heads/main:refs/remotes/origin/main
```

The missing branch is a separate decision that rides along: `--depth` implies `--single-branch`, so the refspec only ever tracks the branch you cloned. The two defaults are independent, and both can be turned off.

## Depth across a merge

Depth is counted in commits from the tip, along every parent.

```console runnable
$ cd ~/lab/sparse-and-partial/shallow

$ git clone -q --depth=4 "$YARD" four

$ git -C four log --graph --oneline --decorate
* ec8c9f3 (HEAD -> main, origin/main, origin/HEAD) yard: the gate code
* 8ff0dcf docs: the rota
* 515f7f7 tools: sweeping
* c23394e (grafted) book: bring in the night work

$ cat four/.git/shallow
c23394e9e943838d1adfaa661d12c14bdaf70b8c
```

Four commits, and the fourth is the merge. Its two parents are both cut, so the merge itself becomes the graft point and `.git/shallow` holds one id. A depth that lands on a merge is cheaper than it looks: one line in the file stands for two lines of history.

## Deepening

`git fetch --deepen=<n>` extends the boundary by a further n commits along each cut line.

```console runnable
$ git -C four fetch --deepen=2
From file:///home/learner/lab/sparse-and-partial/shallow/yard
 * [new tag]         v2         -> v2

$ git -C four log --graph --oneline --decorate
* ec8c9f3 (HEAD -> main, origin/main, origin/HEAD) yard: the gate code
* 8ff0dcf docs: the rota
* 515f7f7 tools: sweeping
*   c23394e book: bring in the night work
|\  
| * b07c55a night: the second shift
| * 594b518 (grafted) night: the bread timings
* 92703c4 (tag: v2) docs: the numbers
* 9f14bf9 (grafted) yard: note the hose

$ cat four/.git/shallow
594b518e029bc5d496837237ab252a4c51f0075a
9f14bf9652da9be13070f971b9757073df1c7189

$ git -C four describe --tags
v2-6-gec8c9f3
```

Two more along each of the merge's parents: the main line gained `docs: the numbers` and `yard: note the hose`, the side branch gained both of its commits, and `.git/shallow` now holds the two new boundaries. The `v2` tag arrived with them — tags come when the commit they point at does, which is why a shallow clone's tag list grows as you deepen.

`git describe --tags` works now, and counts six commits from `v2` to the tip. It would have been wrong rather than absent a moment ago, had a nearer tag happened to be inside the boundary; describe reports distance from the nearest tag it can see, and a shallow clone sees fewer tags than exist.

`git fetch --depth=<n>` is the other spelling: it sets the depth from the tip rather than extending from the boundary, and it can make a repository **shallower** as well as deeper.

## Restoring it

```console runnable
$ git -C four fetch --unshallow
From file:///home/learner/lab/sparse-and-partial/shallow/yard
 * [new tag]         v1         -> v1

$ git -C four rev-list --count HEAD
14

$ git -C four rev-parse --is-shallow-repository
false

$ ls four/.git/shallow
ls: cannot access 'four/.git/shallow': No such file or directory

$ git -C four branch -r
  origin/HEAD -> origin/main
  origin/main

$ git -C four tag
v1
v2
```

Fourteen commits, the shallow file gone, the answer to `--is-shallow-repository` now false, and `v1` arriving with the last of the history. This is an ordinary repository again.

With one exception: the refspec. `--unshallow` restores history, not branches, so `origin/nightwork` is still not here and will not appear at any depth. Widening that is a separate step — `git remote set-branches origin '*'` and fetch again — and forgetting it is why people conclude the branch was deleted.

## Cutting by date and by ref

Depth is awkward to choose: you rarely know how many commits a week is. Two other spellings cut where you can actually describe.

```console runnable
$ git clone -q --shallow-since=2026-09-09 "$YARD" since

$ git -C since log --graph --oneline --decorate
* ec8c9f3 (HEAD -> main, origin/main, origin/HEAD) yard: the gate code
* 8ff0dcf docs: the rota
* 515f7f7 (grafted) tools: sweeping

$ cat since/.git/shallow
515f7f74b9ba2ae78c523d30e19821d2e610834f
```

`--shallow-since` keeps the commits newer than the date and grafts at the oldest one kept. Here that is the three commits from the tenth onwards; the merge on the ninth is below the line.

```console runnable
$ git clone -q --shallow-exclude=v2 "$YARD" excl

$ git -C excl log --graph --oneline --decorate
* ec8c9f3 (HEAD -> main, origin/main, origin/HEAD) yard: the gate code
* 8ff0dcf docs: the rota
* 515f7f7 tools: sweeping
* c23394e (grafted) book: bring in the night work

$ cat excl/.git/shallow
594b518e029bc5d496837237ab252a4c51f0075a
c23394e9e943838d1adfaa661d12c14bdaf70b8c
```

`--shallow-exclude=<ref>` keeps everything **not** reachable from that ref, which is the one to reach for when the question is since the last release. Cloning with `v2` excluded leaves the four commits made after it, with two graft points: the merge, and the side branch's first commit, which the merge brought in from before the tag.

## Every branch, one commit each

```console runnable
$ git clone -q --depth=1 --no-single-branch "$YARD" every

$ git -C every branch -r
  origin/HEAD -> origin/main
  origin/main
  origin/nightwork

$ git -C every log --oneline --all --decorate
ec8c9f3 (grafted, HEAD -> main, origin/main, origin/HEAD) yard: the gate code
b07c55a (grafted, origin/nightwork) night: the second shift
92703c4 (grafted, tag: v2) docs: the numbers
fb4e4ee (grafted, tag: v1) bakery: ovens and flour

$ cat every/.git/shallow
92703c43b8d9afa06a79c379256c91049e07f991
b07c55a0b573d43ae66e397415574b32c81a958d
ec8c9f36edbe62cf0a03e65f5b9e1e1df0efc0ea
fb4e4eebb1256d735fe89aa90dd8f8af3db41cac
```

`--no-single-branch` turns off the half of `--depth` that narrows the refspec. All the branches are here, each cut to one commit, each grafted, with four entries in the shallow file — one per tip, including the two tags, which are branch-like enough to be fetched and cut the same way.

This is the shape most build systems want: every ref available to check out, none of the history.

## Pushing from one

```console runnable
$ cd one

$ git config set user.name "Day Baker"

$ git config set user.email day@yard.example

$ echo "A line from the shallow clone." >> README.md

$ git commit -q -a -m "book: a line from the shallow clone"

$ git push origin main
To file:///home/learner/lab/sparse-and-partial/shallow/yard.git
   ec8c9f3..7b7d079  main -> main

$ cd ~/lab/sparse-and-partial/shallow

$ git init -q --bare mirror.git

$ git -C one remote add mirror "file://$HOME/lab/sparse-and-partial/shallow/mirror.git"

$ git -C one push mirror main
To file:///home/learner/lab/sparse-and-partial/shallow/mirror.git
 ! [remote rejected] main -> main (shallow update not allowed)
error: failed to push some refs to 'file:///home/learner/lab/sparse-and-partial/shallow/mirror.git'
```

The first push worked. The server already has every commit below the boundary, so the clone sent one commit and the server joined it to history it already had.

The second did not. A repository that has none of this history cannot be given a commit whose parents are missing, so the receiving end refuses: **shallow update not allowed**. There is no flag on your side that fixes this; the history has to exist somewhere on theirs, or you have to unshallow first and send all of it.

That is the rule to carry away. A shallow clone is for reading and for building. The moment the work has to go somewhere new — a mirror, a fork, a fresh server — the missing history is missing for real.

## Where that leaves the lab

```console runnable
$ ls
every
excl
four
mirror.git
one
since
src
yard.git

$ git -C one rev-list --count HEAD
2

$ git -C four rev-list --count HEAD
14

$ git -C every rev-list --count --all
4
```

Shallow and partial are not alternatives, and the next lesson puts them together: a clone that is narrow on disk, light on download and short on history, and the three ways that combination surprises you.

For the protocol that negotiates these boundaries, see [[protocols-and-negotiation]]; for the tags a shallow clone does and does not get, see [[refs-and-storage]].

## Practice

```task
id: shallow-clip-to-one
title: Clone one commit
goal: |
  Work in `~/lab/sparse-and-partial/clip`. Clone `yard.git` over a `file://` URL into `mine`, with one commit and no more of the history.

  Then satisfy yourself that Git has recorded where it stopped.
hints:
  - 'The flag is `--depth=1`, and a `file://` URL needs an absolute path.'
  - '`.git/shallow` holds one id per cut point.'
  - '`git log --oneline --decorate` marks a commit whose parents are absent.'
checks:
  - name: One commit is all there is
    run: "cd /home/learner/lab/sparse-and-partial/clip/mine && git rev-list --count HEAD"
    expect: "1"
  - name: Git knows it is shallow
    run: "cd /home/learner/lab/sparse-and-partial/clip/mine && git rev-parse --is-shallow-repository"
    expect: "true"
  - name: The boundary recorded is the tip itself
    run: "cd /home/learner/lab/sparse-and-partial/clip/mine && test \"$(cat .git/shallow)\" = \"$(git rev-parse HEAD)\" && echo 'the tip is the boundary'"
    expect: "the tip is the boundary"
  - name: And the log says grafted
    run: "cd /home/learner/lab/sparse-and-partial/clip/mine && git log --oneline --decorate | grep -c grafted"
    expect: "1"
setup: |
  SHAL_DIR=/home/learner/lab/sparse-and-partial/clip
  @include shared/shallow-start.sh
solution: |
  cd ~/lab/sparse-and-partial/clip
  git clone --depth=1 "file:///home/learner/lab/sparse-and-partial/clip/yard.git" mine
  cd mine
  git log --oneline --decorate
  cat .git/shallow
  git rev-parse --is-shallow-repository
```

```task
id: shallow-deepen-until-described
title: Deepen until a tag is in reach
goal: |
  Work in `~/lab/sparse-and-partial/deepen`, which holds `mine`: a clone two commits deep, with no tags in it.

  Extend the history until `git describe --tags` can name the tip, and write what it says into `described.txt` in the lab folder. Leave the clone shallow — do not restore the whole history to get there.
hints:
  - '`git fetch --deepen=<n>` extends the boundary by n commits along each cut line.'
  - 'A tag arrives when the commit it points at does.'
  - 'Five more is enough; the merge in the middle means each parent line is extended.'
checks:
  - name: Describe names the tag and the distance
    run: "cd /home/learner/lab/sparse-and-partial/deepen/mine && git describe --tags"
    expect: "v2-6-gec8c9f3"
  - name: It was written down
    run: "cat /home/learner/lab/sparse-and-partial/deepen/described.txt"
    expect: "v2-6-gec8c9f3"
  - name: The tag itself came with the commits
    run: "cd /home/learner/lab/sparse-and-partial/deepen/mine && git tag"
    expect: "v2"
  - name: And the clone is still shallow
    run: "cd /home/learner/lab/sparse-and-partial/deepen && test -s described.txt && git -C mine rev-parse --is-shallow-repository"
    expect: "true"
setup: |
  SHAL_DIR=/home/learner/lab/sparse-and-partial/deepen
  @include shared/shallow-start.sh
  cd /home/learner/lab/sparse-and-partial/deepen
  git clone -q --depth=2 \
    "file:///home/learner/lab/sparse-and-partial/deepen/yard.git" mine
solution: |
  cd ~/lab/sparse-and-partial/deepen
  git -C mine fetch --deepen=5
  git -C mine tag
  git -C mine describe --tags > described.txt
  cat described.txt
```

```task
id: shallow-cut-by-date
title: Clone the last few days
goal: |
  Work in `~/lab/sparse-and-partial/recent`. Clone `yard.git` into `mine`, keeping only the commits made on the ninth of September 2026 or later.

  The history runs from the first of September to the twelfth, a commit a day, so this should leave a handful.
hints:
  - 'The flag is `--shallow-since=<date>`, and an ISO date works.'
  - 'The cut keeps what is newer than the date and grafts at the oldest commit it kept.'
  - '`git log --format=%ad --date=short` prints the dates alone.'
checks:
  - name: Three commits were kept
    run: "cd /home/learner/lab/sparse-and-partial/recent/mine && git rev-list --count HEAD"
    expect: "3"
  - name: The oldest of them is the tenth
    run: "cd /home/learner/lab/sparse-and-partial/recent/mine && git log --format=%ad --date=short | tail -1"
    expect: "2026-09-10"
  - name: The boundary is that commit
    run: "cd /home/learner/lab/sparse-and-partial/recent/mine && test \"$(cat .git/shallow)\" = \"$(git rev-list --max-parents=0 HEAD)\" && echo 'cut at the oldest kept'"
    expect: "cut at the oldest kept"
  - name: Which the log marks as grafted
    run: "cd /home/learner/lab/sparse-and-partial/recent/mine && git log --oneline --decorate | grep -c grafted"
    expect: "1"
setup: |
  SHAL_DIR=/home/learner/lab/sparse-and-partial/recent
  @include shared/shallow-start.sh
solution: |
  cd ~/lab/sparse-and-partial/recent
  git clone --shallow-since=2026-09-09 \
    "file:///home/learner/lab/sparse-and-partial/recent/yard.git" mine
  cd mine
  git log --oneline --decorate
  cat .git/shallow
```

```task
id: shallow-restore-all-of-it
title: Put the whole repository back
goal: |
  Work in `~/lab/sparse-and-partial/restore`, which holds `mine`: a clone one commit deep, tracking one branch.

  Turn it into an ordinary full clone — all fourteen commits, both tags, and the `nightwork` branch as a remote-tracking branch. Restoring the history is one command; the branch is a second.
hints:
  - '`git fetch --unshallow` brings back everything below the boundary.'
  - '`--depth` implied `--single-branch`, so the refspec still names one branch.'
  - '`git remote set-branches origin "*"` widens it; then fetch again.'
checks:
  - name: All fourteen commits are here
    run: "cd /home/learner/lab/sparse-and-partial/restore/mine && git rev-list --count HEAD"
    expect: "14"
  - name: It is not shallow any more
    run: "cd /home/learner/lab/sparse-and-partial/restore/mine && git rev-parse --is-shallow-repository"
    expect: "false"
  - name: Both tags arrived
    run: "cd /home/learner/lab/sparse-and-partial/restore/mine && git tag"
    expect: |
      v1
      v2
  - name: And the other branch is tracked
    run: "cd /home/learner/lab/sparse-and-partial/restore/mine && git branch -r | grep -c nightwork"
    expect: "1"
setup: |
  SHAL_DIR=/home/learner/lab/sparse-and-partial/restore
  @include shared/shallow-start.sh
  cd /home/learner/lab/sparse-and-partial/restore
  git clone -q --depth=1 \
    "file:///home/learner/lab/sparse-and-partial/restore/yard.git" mine
solution: |
  cd ~/lab/sparse-and-partial/restore/mine
  git remote set-branches origin '*'
  git fetch --unshallow
  git rev-list --count HEAD
  git branch -r
  git tag
```

## Check yourself

```quiz
id: shallow-silent-answer
question: "In a clone made with `--depth=1`, which of these is the dangerous answer?"
options:
  - id: a
    text: "`git show HEAD~1` fails with an unknown revision"
  - id: b
    text: "`git describe --tags` fails because no tag is in the history"
  - id: c
    text: "`git log --since=2026-09-01` prints one commit and exits zero"
    correct: true
  - id: d
    text: "`git log --oneline --decorate` marks the tip as grafted"
explanation: |
  The first two fail loudly and the last one tells you the truth. The third answers a question about eleven days with one commit, says nothing about the boundary and exits successfully — which is exactly what a script checks. Counting commits, listing contributors, finding when a line changed: all of them come back confidently wrong from a shallow clone.
```

```quiz
id: shallow-depth-merge
question: "A repository's fourth commit back from the tip is a merge. What does `--depth=4` fetch?"
options:
  - id: a
    text: "Four commits, with the merge as a graft point and neither of its parents fetched"
    correct: true
  - id: b
    text: "Five commits, because a merge counts as two"
  - id: c
    text: "Four commits on the first-parent line, and the whole side branch"
  - id: d
    text: "It fails, because a merge cannot be a boundary"
explanation: |
  Depth counts commits from the tip along every parent, and when the count runs out at a merge both of its parents are cut. The merge becomes a root as far as this clone is concerned, and the shallow file holds one id rather than two. Deepening from there extends both lines at once.
```

```quiz
id: shallow-unshallow-branches
question: "After `git fetch --unshallow`, `origin/nightwork` still does not exist. Why?"
options:
  - id: a
    text: "The branch was deleted on the server"
  - id: b
    text: "`--depth` implied `--single-branch`, and unshallowing restores history, not the refspec"
    correct: true
  - id: c
    text: "Unshallowing only fetches the branch that HEAD is on"
  - id: d
    text: "The branch is below the old shallow boundary"
explanation: |
  Two defaults travelled together at clone time and only one of them was undone. `remote.origin.fetch` still names a single branch, so every fetch — unshallowing or not — asks for that branch alone. `git remote set-branches origin "*"` widens it, and the next fetch brings the rest.
```

```quiz
id: shallow-push-refused
question: "A push from a shallow clone to its own origin succeeds; the same push to a brand-new empty repository is rejected with `shallow update not allowed`. What is the difference?"
options:
  - id: a
    text: "The new repository has no branch to push onto yet"
  - id: b
    text: "The origin allows shallow pushes in its configuration and the new one does not"
  - id: c
    text: "The origin already holds every commit below the boundary; the new one would be left with a commit whose parents do not exist"
    correct: true
  - id: d
    text: "Pushing requires the full history, and the first push only worked because nothing had changed"
explanation: |
  A push sends what the receiving end does not have. Against the original server that is one commit joined to history it already holds. Against an empty repository it is a commit whose parents are nowhere, which is a broken repository, so the receiving end refuses. The fix is on the history's side, not on a flag: unshallow first, or push somewhere that already has the ancestry.
```
