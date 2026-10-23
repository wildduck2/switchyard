---
id: partial-clone-promisors
title: "Partial clones and promisor remotes"
summary: "A sparse checkout leaves files off the disk; a partial clone never downloads them in the first place. This lesson turns filtering on for a server, clones with three different filters, finds out exactly which objects were left behind, and shows which everyday commands quietly go back for them."
minutes: 85
objectives:
  - "Turn filtering on for a server with `uploadpack.allowFilter`"
  - "Clone with `git clone --filter=blob:none --no-checkout` over a `file://` URL"
  - "Read the two settings a partial clone records about its remote"
  - "List what is missing with `git rev-list --objects --all --missing=print`"
  - "Tell the objects you hold from the ones you have only been promised"
  - "Filter by size with `blob:limit`, and leave the trees behind with `tree:0`"
  - "Recognise what happens when the server has not turned filtering on"
sources:
  - title: "git-rev-list(1), --missing and --filter"
    url: https://git-scm.com/docs/git-rev-list#Documentation/git-rev-list.txt---missingltmissing-actiongt
  - title: "git-clone(1), --filter"
    url: https://git-scm.com/docs/git-clone#Documentation/git-clone.txt---filterltfilter-specgt
  - title: "partial-clone technical documentation"
    url: https://git-scm.com/docs/partial-clone
resources:
  - title: "rev-list-options(7), object filtering"
    url: https://git-scm.com/docs/git-rev-list#_object_traversal
    kind: reference
    note: "Every filter spec in one place: blob:none, blob:limit, tree, sparse and object:type."
  - title: "Get up to speed with partial clone and shallow clone"
    url: https://github.blog/open-source/git/get-up-to-speed-with-partial-clone-and-shallow-clone/
    kind: article
    note: "Which of the two to reach for, written by people who had to run both at scale."
---

## A clone that leaves the files behind

The last three lessons narrowed what is on the disk. Every one of them still downloaded the whole repository first: every blob of every file at every commit, and only then wrote a handful of them into the working tree.

A partial clone attacks the download instead. You ask the server for the history and tell it to hold back some class of objects, and the clone records where the rest can be found later. Git calls that remote a **promisor remote**: a remote that has promised to supply the objects you did not take. Anything that needs one of them goes and gets it, one at a time, while you wait.

The lab has three repositories. `src` is an ordinary one with seven commits. `yard.git` and `plain.git` are bare copies of it standing in for servers, and the difference between them is a single setting.

```console runnable
$ cd ~/lab/sparse-and-partial/promisors

$ ls
plain.git
src
yard.git

$ git -C src log --oneline
2b5f8c6 yard: note the hose
a3ec99d bakery: the second oven and this week of stock
81db937 yard: note the compost day
4626140 bakery: the stock list
9cc9f56 bakery: ovens and flour
c1e8179 yard: opening and locking
ece72ea book: start the yard book

$ git -C yard.git config --get uploadpack.allowFilter
true

$ git -C plain.git config --get uploadpack.allowFilter || echo "not set"
not set
```

`uploadpack.allowFilter` is the switch on the server side. Without it a server answers every fetch with everything reachable, however politely you ask otherwise. `yard.git` has it on, `plain.git` has not, and the last block of this lesson is about what that costs.

Six files, seven commits. Five of the files are a line or two long. The sixth, `bakery/stock.csv`, is about a kilobyte and a half, and it was rewritten once, so the repository holds two large blobs among eight small ones. That is there so a filter that goes by size has something to decide.

## The whole thing, for comparison

Filtering only works over a real transport. A clone from a plain path — `git clone ../yard.git` — uses the local transport, which hardlinks the object store and never negotiates anything, so there is nothing to filter. A `file://` URL takes the same two processes a network clone would, talking the same protocol over a pipe, so everything in this lesson behaves exactly as it does against a server a thousand miles away, minus the waiting.

The URL is long, so put it in a shell variable and let the rest of the lesson stay readable.

```console runnable
$ YARD=file://$HOME/lab/sparse-and-partial/promisors/yard.git

$ echo "$YARD"
file:///home/learner/lab/sparse-and-partial/promisors/yard.git
```

Now clone it the ordinary way, to have something to measure against.

```console runnable
$ git clone "$YARD" full
Cloning into 'full'...

$ git -C full count-objects -v
count: 0
size: 0
in-pack: 30
packs: 1
size-pack: 4
prune-packable: 0
garbage: 0
size-garbage: 0
```

Thirty objects, four kilobytes. Seven commits, thirteen trees and ten blobs: everything that has ever been in this repository. Remember thirty.

## Cloning with a filter

```console runnable
$ git clone --filter=blob:none --no-checkout "$YARD" partial
Cloning into 'partial'...
```

`--filter=blob:none` is the request: send me the commits and the trees, send me no file contents at all. `--no-checkout` says not to write a working tree, which for the moment keeps the clone to exactly what the filter sent — the alternative is to check out, and a checkout needs file contents, so Git would immediately go back for the six blobs of the current commit.

The clone looks like any other. The difference is in the configuration it wrote.

```console runnable
$ git -C partial config --list --local
core.repositoryformatversion=1
core.filemode=true
core.bare=false
core.logallrefupdates=true
remote.origin.url=file:///home/learner/lab/sparse-and-partial/promisors/yard.git
remote.origin.fetch=+refs/heads/*:refs/remotes/origin/*
remote.origin.promisor=true
remote.origin.partialclonefilter=blob:none
branch.main.remote=origin
branch.main.merge=refs/heads/main
```

Two settings carry the whole arrangement.

`remote.origin.promisor=true` marks this remote as the one that promised the missing objects. When Git finds it needs an object it does not have, that flag is what tells it there is somewhere to ask rather than a repository to declare broken.

`remote.origin.partialclonefilter=blob:none` records the filter, so later fetches from the same remote ask for the same thing without you repeating it.

`core.repositoryformatversion=1` is the third half of it: a repository that works this way is not readable by versions of Git that predate the feature, and the bumped format version is how an old Git knows to refuse rather than to guess.

## The promisor pack

```console runnable
$ ls partial/.git/objects/pack
pack-6505d2f8c95cd9b7ba9ecb89e7fe24b0551290a2.idx
pack-6505d2f8c95cd9b7ba9ecb89e7fe24b0551290a2.pack
pack-6505d2f8c95cd9b7ba9ecb89e7fe24b0551290a2.promisor
pack-6505d2f8c95cd9b7ba9ecb89e7fe24b0551290a2.rev

$ cat partial/.git/objects/pack/*.promisor
2b5f8c63c445ec9b7789993168723c22b6d3ab86 HEAD
2b5f8c63c445ec9b7789993168723c22b6d3ab86 refs/heads/main

$ git -C partial count-objects -v
count: 0
size: 0
in-pack: 20
packs: 1
size-pack: 3
prune-packable: 0
garbage: 0
size-garbage: 0
```

Next to the usual `.idx`, `.pack` and `.rev` files there is a fourth, ending in `.promisor`. Its presence is what marks the objects in that pack as having come from a promisor remote, and its contents are the refs the fetch was for. Objects in a promisor pack are allowed to refer to objects that are not here; objects in an ordinary pack are not, and `git fsck` would complain about every one of them.

Twenty objects instead of thirty, in three kilobytes instead of four. The ten that did not come are the ten blobs, and on a repository this size the saving is a rounding error. On a repository where the history is small and the files are enormous — design assets, test fixtures, anything binary — it is most of the download.

## What is not here

`git rev-list --objects --all` walks every object reachable from every ref. In a partial clone that walk runs into objects that are not there, and `--missing` says what to do about it. With `print`, each missing object is listed on its own line, prefixed with a question mark.

```console runnable
$ cd partial

$ git rev-list --objects --all --missing=print | grep -c "^?"
10

$ git rev-list --objects --all --missing=print | grep "^?" | head -3
?e3245c6eb998e9f081d4334d089c729fc16db664
?a73183460a2c58182234890e77c181ef946c474f
?4b6ff65a05231971b65ebf95231db1dc5863d949
```

Ten, which is every blob in the repository. The question mark is not part of the object id; strip it with `cut -c2-` if you want to feed the ids to something else.

Two more spellings of the same walk are worth having.

```console runnable
$ git rev-list --objects --all --missing=print | wc -l
30

$ git rev-list --objects --all --missing=allow-promisor | wc -l
20
```

Thirty lines with `--missing=print`: twenty objects that are here, each printed as an id and a path, plus ten that are not. Twenty lines with `--missing=allow-promisor`, which says that an object missing because a promisor remote holds it is not an error and not worth mentioning — so what you get is a list of what you actually hold. The difference between the two numbers is the size of the promise.

A third value, `--missing=error`, is the default everywhere outside a partial clone, and it is what makes a corrupt ordinary repository report itself instead of limping on.

## What still works

Everything that needs only commits and trees runs normally, at full speed, with nothing fetched.

```console runnable
$ git log --oneline
2b5f8c6 yard: note the hose
a3ec99d bakery: the second oven and this week of stock
81db937 yard: note the compost day
4626140 bakery: the stock list
9cc9f56 bakery: ovens and flour
c1e8179 yard: opening and locking
ece72ea book: start the yard book

$ git ls-tree -r HEAD --name-only
README.md
bakery/flour.md
bakery/ovens.md
bakery/stock.csv
yard/gate.md
yard/open.md

$ git rev-list --objects --all --missing=print | grep -c "^?"
10
```

The log is complete, with every commit message and every date. `git ls-tree -r HEAD --name-only` lists the six paths of the current commit, because the names live in the trees and the trees are all here. The count at the end is unchanged: ten still missing. Nothing in that block went anywhere near the server.

That is the shape of a useful partial clone. History, authorship, file names, what changed in which commit at the level of which paths — all of it is in the twenty objects you took.

## No checkout means no index

```console runnable
$ git status --short
D  README.md
D  bakery/flour.md
D  bakery/ovens.md
D  bakery/stock.csv
D  yard/gate.md
D  yard/open.md

$ git ls-files | wc -l
0
```

`--no-checkout` left HEAD pointing at the last commit and the index empty, so `git status` compares a commit with nothing and reports six deletions staged. The working tree is a bare directory with a `.git` in it.

This is a halfway state, not a resting place. Running `git checkout main` here would fill the index and the working tree — and fetch the six blobs of the current commit while it did. For the rest of this lesson the clone stays as it is, so the arithmetic stays easy to read.

## Anything that needs the content fetches it

A diff is not a tree operation. To say that one line was added to `yard/gate.md`, Git has to read both versions of the file, and here it has neither.

```console runnable
$ git rev-list --objects --all --missing=print | grep -c "^?"
10

$ git log --stat -1
commit 2b5f8c63c445ec9b7789993168723c22b6d3ab86
Author: Day Baker <day@yard.example>
Date:   Wed Sep 16 07:00:00 2026 +0000

    yard: note the hose

 yard/gate.md | 1 +
 1 file changed, 1 insertion(+)

$ git rev-list --objects --all --missing=print | grep -c "^?"
8
```

Ten before, eight after. `git log --stat -1` went to the server for two blobs — the file as the commit left it and the file as its parent had it — and said nothing about it. The statistics printed are correct and the command was slower than it looked, by one round trip.

This is the thing to hold on to about partial clones: the missing objects are not an error you will see, they are a cost you will pay at an unpredictable moment. `git blame`, `git log -p`, `git grep` over history, a rebase that touches old commits — each of them turns into a conversation with the server. Over a fast link it is invisible; over a bad one it is the reason a command that should take a second takes four minutes. The next lesson is about doing those fetches deliberately and in bulk instead.

## The walk that empties the server

There is one command in this lesson that deserves a warning label, and it is the one you would reach for first.

```console runnable
$ git rev-list --objects --all | wc -l
30

$ git rev-list --objects --all --missing=print | grep -c "^?"
0

$ git count-objects -v | grep -E "^(in-pack|packs):"
in-pack: 30
packs: 10
```

`git rev-list --objects --all` without `--missing` is the full walk, and a full walk needs the objects. Git fetched every blob it was missing, one request at a time, and each arrived in a pack of its own — ten packs now where there was one. Nothing printed, nothing warned. The partial clone is a full clone again, assembled the slowest way available.

On ten blobs over a pipe it took no time at all. On a repository with four hundred thousand missing blobs and a server across an ocean it is an outage. If you want to know what a partial clone is holding, the `--missing` flag is not an optional extra on that command; it is the whole point.

## Filtering by size

`blob:none` is the blunt instrument. `blob:limit=<n>` takes everything under a size and leaves the rest, where the number may be written plainly or with `k`, `m` or `g`.

```console runnable
$ cd ~/lab/sparse-and-partial/promisors

$ git clone --filter=blob:limit=1k --no-checkout "$YARD" limited
Cloning into 'limited'...

$ git -C limited rev-list --objects --all --missing=print | grep "^?"
?4b6ff65a05231971b65ebf95231db1dc5863d949
?12eb8385b2699331183f0e982ce16b1f672d1ccf

$ git -C limited ls-tree -r HEAD | grep stock
100644 blob 4b6ff65a05231971b65ebf95231db1dc5863d949	bakery/stock.csv

$ git -C limited count-objects -v | grep "^in-pack:"
in-pack: 28

$ git -C limited config --get remote.origin.partialclonefilter
blob:limit=1024
```

Two objects left behind out of thirty, and the first of them is the `bakery/stock.csv` that the current commit points at — `git ls-tree` names it, which costs nothing, because the name is in the tree and only the content is away. The other is the earlier version of the same file. Twenty-eight objects here: the eight small blobs came with the clone and only the two large ones were held back.

Git recorded the filter as `blob:limit=1024`, not as the `1k` that was typed: the suffix is a convenience of the command line and the number stored is always in bytes. A later `git fetch` from this remote asks for the same limit without being told.

The size the filter compares against is the object's real size, not its compressed size in the pack, and it is applied per blob and never to a commit or a tree. For a repository whose pain is a handful of big files among thousands of small ones, this is usually the filter you want: everyday work touches nothing large, so almost nothing is ever fetched.

## Leaving the trees behind too

`tree:0` holds back every tree as well as every blob, which leaves the commits and nothing else.

```console runnable
$ git clone --filter=tree:0 --no-checkout "$YARD" treeless
Cloning into 'treeless'...

$ git -C treeless count-objects -v | grep "^in-pack:"
in-pack: 7

$ git -C treeless log --oneline | head -3
2b5f8c6 yard: note the hose
a3ec99d bakery: the second oven and this week of stock
81db937 yard: note the compost day

$ git -C treeless rev-list --objects --all --missing=print | grep -c "^?"
7
```

Seven objects — the seven commits — and a perfectly good log. What is missing is seven root trees, and under each of them everything Git cannot even enumerate yet, because you need a tree to know what is inside it. That is why the count says seven and not twenty-three.

A treeless clone is for reading history as history: `git log`, `git log --graph`, finding when a commit landed, working out what to cherry-pick. The moment you ask what a commit contains, the trees come down one level at a time, and a `git log -p` across a treeless clone is the worst-behaved command in Git. Use it for automation that only reads commit metadata, and for the first clone of something enormous that you are about to narrow anyway.

## A server that will not filter

All of this needs the server's agreement. `plain.git` never got the setting.

```console runnable
$ git clone --filter=blob:none --no-checkout "file://$HOME/lab/sparse-and-partial/promisors/plain.git" unfiltered
Cloning into 'unfiltered'...
warning: filtering not recognized by server, ignoring

$ git -C unfiltered count-objects -v | grep "^in-pack:"
in-pack: 30

$ git -C unfiltered rev-list --objects --all --missing=print | grep -c "^?"
0

$ git -C unfiltered config --get remote.origin.promisor
true
```

The warning says what happened: the filter was not recognised, so it was ignored and the server sent everything. Thirty objects, nothing missing — an ordinary full clone that took the time a full clone takes.

The sting is in the last line. The clone still recorded `remote.origin.promisor=true`, because the client asked for a partial clone and set itself up for one regardless of what came back. The repository is now a partial clone that happens to have every object, which is harmless but misleading: `git fsck` will treat its packs as promisor packs, and the configuration will tell you a story about this clone that is not true. If you cloned expecting a filter and the transfer took longer than it should have, that warning scrolling past is the whole explanation, and it is one line among the progress output on a real clone.

Turning the setting on is one command on the server — `git config set uploadpack.allowFilter true` in the bare repository — and hosting providers have it on already. The reason it is a setting at all is that filtering moves work from the network to the server's CPU, and a server that is willing to send you a pack it built once is not always willing to compute a custom one for every client.

## Where that leaves the lab

```console runnable
$ ls
full
limited
partial
plain.git
src
treeless
unfiltered
yard.git

$ git -C partial rev-list --objects --all --missing=print | grep -c "^?"
0

$ git -C limited rev-list --objects --all --missing=print | grep -c "^?"
2
```

Four clones of the same seven commits: one full, one filtered and then accidentally filled in, one filtered by size and still missing its two large blobs, one treeless, and one that asked for a filter and did not get it. The next lesson takes the filtered clone and fetches what it is missing on purpose, in one request instead of ten.

For how these filters travel over the wire and what the server does with them, see [[protocols-and-negotiation]]; for what a pack is and why ten of them is worse than one, see [[packs-and-performance]].

## Practice

```task
id: promisor-clone-filtered
title: Clone without the file contents
goal: |
  Work in `~/lab/sparse-and-partial/filtered`. It holds `yard.git`, a bare repository with filtering turned on.

  Clone it over a `file://` URL into `mine`, asking for no blobs at all and no checkout, so the clone holds the commits and the trees and nothing else.
hints:
  - 'The filter is `--filter=blob:none`, and `--no-checkout` keeps the clone to what the filter sent.'
  - 'A `file://` URL needs an absolute path: `file:///home/learner/lab/sparse-and-partial/filtered/yard.git`.'
  - '`git rev-list --objects --all --missing=print` prints a question mark in front of each object that is not here.'
checks:
  - name: The filter was recorded
    run: "git -C /home/learner/lab/sparse-and-partial/filtered/mine config --get remote.origin.partialclonefilter"
    expect: "blob:none"
  - name: And the remote is marked as a promisor
    run: "git -C /home/learner/lab/sparse-and-partial/filtered/mine config --get remote.origin.promisor"
    expect: "true"
  - name: Ten blobs were left behind
    run: "git -C /home/learner/lab/sparse-and-partial/filtered/mine rev-list --objects --all --missing=print | grep -c '^?'"
    expect: "10"
  - name: Twenty objects came
    run: "git -C /home/learner/lab/sparse-and-partial/filtered/mine count-objects -v | grep '^in-pack:'"
    expect: "in-pack: 20"
setup: |
  PART_DIR=/home/learner/lab/sparse-and-partial/filtered
  @include shared/partial-start.sh
solution: |
  cd ~/lab/sparse-and-partial/filtered
  git clone --filter=blob:none --no-checkout \
    "file:///home/learner/lab/sparse-and-partial/filtered/yard.git" mine
  git -C mine config --list --local
  git -C mine rev-list --objects --all --missing=print | grep -c '^?'
```

```task
id: promisor-count-without-fetching
title: Count what you hold and what you are owed
goal: |
  Work in `~/lab/sparse-and-partial/counting`, which already has a `blob:none` clone in `mine`.

  Write `report.txt` in the lab folder, with exactly two lines:

  ```
  objects here: 20
  blobs promised: 10
  ```

  Both numbers must come from the clone rather than from this page, and the clone must still be missing its ten blobs when you are done — so the walk that counts them must not be the walk that fetches them.
hints:
  - '`--missing=allow-promisor` walks past a missing object without complaining, so what it prints is what you hold.'
  - '`--missing=print` prints both, with a question mark in front of the ones that are absent.'
  - 'Leaving `--missing` off entirely is the mistake this task is about.'
checks:
  - name: The report says how many objects are here
    run: "sed -n 1p /home/learner/lab/sparse-and-partial/counting/report.txt"
    expect: "objects here: 20"
  - name: And how many blobs are promised
    run: "sed -n 2p /home/learner/lab/sparse-and-partial/counting/report.txt"
    expect: "blobs promised: 10"
  - name: Two lines and no more
    run: "wc -l < /home/learner/lab/sparse-and-partial/counting/report.txt"
    expect: "2"
  - name: The blobs are still promised, not fetched
    run: "cd /home/learner/lab/sparse-and-partial/counting && test -s report.txt && git -C mine count-objects -v | grep '^in-pack:'"
    expect: "in-pack: 20"
setup: |
  PART_DIR=/home/learner/lab/sparse-and-partial/counting
  @include shared/partial-start.sh
  cd /home/learner/lab/sparse-and-partial/counting
  git clone -q --filter=blob:none --no-checkout \
    "file:///home/learner/lab/sparse-and-partial/counting/yard.git" mine
solution: |
  cd ~/lab/sparse-and-partial/counting
  here=$(git -C mine rev-list --objects --all --missing=allow-promisor | wc -l)
  gone=$(git -C mine rev-list --objects --all --missing=print | grep -c '^?')
  printf 'objects here: %s\n' "$here" > report.txt
  printf 'blobs promised: %s\n' "$gone" >> report.txt
  cat report.txt
```

```task
id: promisor-filter-by-size
title: Leave only the big files behind
goal: |
  Work in `~/lab/sparse-and-partial/sized`. Clone `yard.git` over a `file://` URL into `small`, with no checkout, asking the server to hold back only the blobs of a kilobyte or more.

  The repository has two such blobs — the two versions of the stock list — and eight that are smaller.
hints:
  - 'The filter is `--filter=blob:limit=<n>`, and the number may be written as `1k`.'
  - 'The limit is the size of the object, not its compressed size in the pack.'
  - 'Git stores the limit in bytes, whatever suffix you typed.'
  - '`git cat-file --batch-all-objects --batch-check` lists what the repository actually holds.'
checks:
  - name: The size filter was recorded
    run: "git -C /home/learner/lab/sparse-and-partial/sized/small config --get remote.origin.partialclonefilter"
    expect: "blob:limit=1024"
  - name: Exactly two objects were held back
    run: "git -C /home/learner/lab/sparse-and-partial/sized/small rev-list --objects --all --missing=print | grep -c '^?'"
    expect: "2"
  - name: The eight small blobs came
    run: "git -C /home/learner/lab/sparse-and-partial/sized/small cat-file --batch-all-objects --batch-check='%(objecttype)' 2>/dev/null | grep -c blob"
    expect: "8"
  - name: Twenty-eight objects in all
    run: "git -C /home/learner/lab/sparse-and-partial/sized/small count-objects -v | grep '^in-pack:'"
    expect: "in-pack: 28"
setup: |
  PART_DIR=/home/learner/lab/sparse-and-partial/sized
  @include shared/partial-start.sh
solution: |
  cd ~/lab/sparse-and-partial/sized
  git clone --filter=blob:limit=1k --no-checkout \
    "file:///home/learner/lab/sparse-and-partial/sized/yard.git" small
  git -C small rev-list --objects --all --missing=print | grep '^?'
  git -C small ls-tree -r HEAD | grep stock
```

```task
id: promisor-server-ignores-the-filter
title: Clone from a server that will not filter
goal: |
  Work in `~/lab/sparse-and-partial/refused`. `plain.git` is a server that has never had `uploadpack.allowFilter` turned on.

  Clone it over a `file://` URL into `anyway`, with no checkout, asking for `blob:none` — and keep what the clone says about it in `warning.txt` in the lab folder, so you have the evidence afterwards.

  Then look at what you ended up with. It is not what you asked for, and the configuration will not tell you so.
hints:
  - 'The clone writes its progress and its warnings to standard error, so redirect that: `2> warning.txt`.'
  - 'The warning is one line and it contains the word `ignoring`.'
  - 'Count the objects with `git count-objects -v` and compare with the thirty a full clone brings.'
checks:
  - name: The warning was kept
    run: "grep -c 'filtering not recognized by server, ignoring' /home/learner/lab/sparse-and-partial/refused/warning.txt"
    expect: "1"
  - name: Everything arrived anyway
    run: "git -C /home/learner/lab/sparse-and-partial/refused/anyway count-objects -v | grep '^in-pack:'"
    expect: "in-pack: 30"
  - name: Nothing is missing
    run: "cd /home/learner/lab/sparse-and-partial/refused/anyway && git rev-list --objects --all --missing=print | grep -c '^?'"
    expect: "0"
  - name: But the clone still calls it a promisor remote
    run: "git -C /home/learner/lab/sparse-and-partial/refused/anyway config --get remote.origin.promisor"
    expect: "true"
setup: |
  PART_DIR=/home/learner/lab/sparse-and-partial/refused
  @include shared/partial-start.sh
solution: |
  cd ~/lab/sparse-and-partial/refused
  git clone --filter=blob:none --no-checkout \
    "file:///home/learner/lab/sparse-and-partial/refused/plain.git" anyway 2> warning.txt
  cat warning.txt
  git -C anyway count-objects -v | grep '^in-pack:'
  git -C anyway config --get remote.origin.promisor
```

## Check yourself

```quiz
id: promisor-what-the-flag-means
question: "A clone's configuration has `remote.origin.promisor=true`. What does that tell you?"
options:
  - id: a
    text: "That some objects are certainly missing from this repository"
  - id: b
    text: "That Git will ask this remote for any object it finds it does not have, instead of reporting the repository as broken"
    correct: true
  - id: c
    text: "That the remote is a bare repository"
  - id: d
    text: "That the next fetch will be filtered"
explanation: |
  The flag is about where to go when something is absent, and nothing more. It is set because the clone asked for a filter, whether or not the server honoured it — the clone from `plain.git` has every object and the flag as well. `remote.origin.partialclonefilter` is the separate setting that governs what later fetches ask for.
```

```quiz
id: promisor-the-dangerous-walk
question: "In a `blob:none` clone of a large repository, which of these quietly downloads every missing blob?"
options:
  - id: a
    text: "`git rev-list --objects --all --missing=print`"
  - id: b
    text: "`git rev-list --objects --all --missing=allow-promisor`"
  - id: c
    text: "`git rev-list --objects --all`"
    correct: true
  - id: d
    text: "`git ls-tree -r HEAD --name-only`"
explanation: |
  A full object walk needs the objects, and in a partial clone the ones it does not have are fetched one at a time without a word. The two `--missing` spellings tell the walk what to do when it meets an absent object — print it, or accept it — and neither fetches anything. Listing a tree costs nothing either: the names are in the trees, and only the contents are away.
```

```quiz
id: promisor-which-filter
question: "A repository's history is modest but it carries a few hundred large binary fixtures. Everyday work never touches them. Which filter fits best?"
options:
  - id: a
    text: "`--filter=tree:0`, so nothing but the commits is downloaded"
  - id: b
    text: "`--filter=blob:limit=1m`, so the small files come and the fixtures stay on the server"
    correct: true
  - id: c
    text: "`--filter=blob:none`, so no file content is downloaded at all"
  - id: d
    text: "`--depth=1`, so only the newest commit is downloaded"
explanation: |
  A size limit sends everything the day-to-day work needs and holds back exactly the objects that are the problem, so almost nothing is ever fetched afterwards. `blob:none` would work but makes the first checkout fetch every file. `tree:0` is for reading history, not for working in. A shallow clone is a different trade entirely — it cuts the history, not the file contents — and it is the next lesson but one.
```

```quiz
id: promisor-missing-count
question: "A `tree:0` clone of a repository with seven commits reports seven missing objects, not twenty-three. Why?"
options:
  - id: a
    text: "Because only the root trees are filtered; the trees inside them still come"
  - id: b
    text: "Because the seven commits share their subtrees, so there are only seven distinct ones"
  - id: c
    text: "Because Git cannot name an object it has never seen, and the contents of a missing tree are unknown"
    correct: true
  - id: d
    text: "Because `--missing=print` reports only the first missing object on each path"
explanation: |
  The walk reaches each commit, finds that the root tree it points at is absent, prints it and stops: what that tree contained — subtrees, blobs, all of it — is written inside the object that is not here. The seven are the seven root trees. Fetch one and the walk gets one level deeper, and finds the next layer missing.
```
