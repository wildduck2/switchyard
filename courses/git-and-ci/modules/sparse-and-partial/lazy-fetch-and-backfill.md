---
id: lazy-fetch-and-backfill
title: "Lazy fetch and bulk backfill"
summary: "A partial clone pays for what it skipped, one object at a time, at the moment you least want to wait. This lesson watches a single lazy fetch go over the wire, counts what an ordinary command costs in round trips, and then fills the whole clone in one request with `git backfill`."
minutes: 85
objectives:
  - "Trigger a lazy fetch and see the pack it arrives in"
  - "Read a lazy fetch in a packet trace with `GIT_TRACE_PACKET`"
  - "Name what is missing, with its path, using `--missing=print-info`"
  - "Count the round trips an ordinary command costs in a partial clone"
  - "Fill a clone in one request with `git backfill`"
  - "Divide the work with `--min-batch-size`, and bound it with `--sparse`"
  - "Tidy the result with `git repack -ad` and confirm the clone is still sound"
sources:
  - title: "git-backfill(1)"
    url: https://git-scm.com/docs/git-backfill
  - title: "partial-clone technical documentation, lazy fetch"
    url: https://git-scm.com/docs/partial-clone#_fetching_missing_objects
  - title: "git(1), GIT_TRACE_PACKET"
    url: https://git-scm.com/docs/git#Documentation/git.txt-codeGITTRACEPACKETcode
resources:
  - title: "git-rev-list(1), --missing=print-info"
    url: https://git-scm.com/docs/git-rev-list#Documentation/git-rev-list.txt---missingltmissing-actiongt
    kind: reference
    note: "The spelling that tells you the path and type of each object you do not have."
  - title: "git-repack(1)"
    url: https://git-scm.com/docs/git-repack
    kind: reference
    note: "What `-a` and `-d` do, and how repacking treats objects that came from a promisor remote."
---

## The bill arrives later

The previous lesson left a partial clone that was missing ten blobs and a warning that the missing objects are a cost rather than an error. This lesson is that cost: what triggers it, what it looks like on the wire, how many round trips an everyday command spends, and how to pay it all at once instead.

The lab has a larger repository — eight commits, twelve paths, twenty-one blobs, because several files were rewritten more than once — on a server that is willing to filter.

```console runnable
$ cd ~/lab/sparse-and-partial/backfill

$ ls
src
yard.git

$ git -C src log --oneline
45dcd5b book: the winter rota
c1ce6be book: the stock list and a second round
3768124 book: a round of corrections
dfe84f7 tools: sweeping and counting
d1069e1 docs: handbook, numbers and rota
03aa769 bakery: ovens, flour and buns
7be0fe8 yard: opening, locking and the hose
a0295f8 book: start the yard book

$ YARD=file://$HOME/lab/sparse-and-partial/backfill/yard.git

$ git clone --filter=blob:none "$YARD" work
Cloning into 'work'...

$ cd work

$ ls
README.md
bakery
docs
tools
yard

$ git count-objects -v | grep -E "^(in-pack|packs):"
in-pack: 42
packs: 2

$ git rev-list --objects --all --missing=print | grep -c "^?"
8
```

This clone was made without `--no-checkout`, so there is a working tree. Forty-two objects arrived in two packs: the first is what the filtered clone fetched, the second is the thirteen blobs the checkout needed, fetched before the files could be written. Eight blobs are still absent, and they are the eight that no longer appear in the current commit.

## What is missing, by name

`--missing=print` gives ids. `--missing=print-info` gives ids with the path the object was found under and its type, which is what you want when the question is what am I going to pay for.

```console runnable
$ git rev-list --objects --all --missing=print-info | grep "^?"
?e3245c6eb998e9f081d4334d089c729fc16db664 path=yard/gate.md type=blob
?a73183460a2c58182234890e77c181ef946c474f path=yard/open.md type=blob
?e1494a008936a3079655607a9f5e698337ce26f7 path=tools/sweep.sh type=blob
?038102ea819f18758a29be1d3d5146f4b1378d2d path=docs/handbook.md type=blob
?ed9546dd2ad1964ec426476336e91a2b0285d52a path=docs/numbers.md type=blob
?829d1eba08565a662fe835cca85e8337be0f9fbe path=docs/rota.md type=blob
?b8b87513c3f88bcf0b2b79b975e1b6014bfa5bd8 path=tools/count.sh type=blob
?e6d413f5a93b3a71176861971f4a1d558162057b path=bakery/ovens.md type=blob
```

Eight older versions of six files. `yard/gate.md` and `yard/open.md` have earlier versions because the sixth and seventh commits added lines to them; `docs/handbook.md` appears once for the same reason. The path is the one Git happened to reach the object by during the walk, not a claim that the object belongs only there — a blob shared by two files is listed under the first path that reaches it.

## One fetch

Reading an old version of a file is enough.

```console runnable
$ git log --oneline -- yard/open.md
3768124 book: a round of corrections
7be0fe8 yard: opening, locking and the hose

$ git show HEAD~6:yard/open.md
The yard opens at five.

$ git count-objects -v | grep -E "^(in-pack|packs):"
in-pack: 43
packs: 3

$ git rev-list --objects --all --missing=print | grep -c "^?"
7
```

The file is printed with no sign that anything unusual happened. Behind it: one object arrived, in a pack of its own, and the count of missing objects went from eight to seven. Three packs now for a repository with one real pack of history.

## On the wire

`GIT_TRACE_PACKET` prints every protocol packet in both directions, which is far too much to read; filtering it to the lines the client sends during the fetch leaves exactly the request.

```console runnable
$ GIT_TRACE_PACKET=1 git show HEAD~5:bakery/ovens.md 2>&1 | grep -E "fetch> (filter|want|done)"
14:43:27.435518 pkt-line.c:85           packet:        fetch> filter blob:none
14:43:27.435519 pkt-line.c:85           packet:        fetch> want e6d413f5a93b3a71176861971f4a1d558162057b
14:43:27.435519 pkt-line.c:85           packet:        fetch> done

$ git rev-list --objects --all --missing=print | grep -c "^?"
6
```

Three lines of substance. `filter blob:none` is the clone's recorded filter, sent again so the server does not helpfully include anything else. `want <id>` is the object, named by id — the client knows the id from the tree it already has, which is why a lazy fetch needs no search. `done` ends the negotiation immediately: there is nothing to negotiate, because this is not a history fetch and the client is not asking for anything reachable.

The timestamps at the start of each line are the trace's own, so yours will differ. Everything after `packet:` is the protocol.

## What an ordinary command costs

One fetch for one old file is a fair trade. The arithmetic changes when a command wants many.

```console runnable
$ git count-objects -v | grep -E "^(in-pack|packs):"
in-pack: 44
packs: 4

$ git log -p -- docs | wc -l
69

$ git count-objects -v | grep -E "^(in-pack|packs):"
in-pack: 47
packs: 7

$ git rev-list --objects --all --missing=print | grep -c "^?"
3
```

`git log -p -- docs` printed sixty-nine lines of patch, and to do it Git fetched three blobs in three separate round trips — four packs became seven. Each of those was a complete request and response: connect, advertise capabilities, want, done, receive a pack of one object, index it.

Three is nothing. The same command over a repository with ten years of history in a directory of five hundred files is five thousand round trips, each one a few hundred milliseconds away, and the command does not finish inside a working day. This is the failure mode of partial clones in practice, and it arrives without warning in the middle of something routine — a `git blame` over an old file, a rebase across a year of commits, a bisect.

## Filling it in one request

`git backfill` exists for exactly this. It walks what the repository is missing and asks for it in bulk.

```console runnable
$ cd ~/lab/sparse-and-partial/backfill

$ git clone -q --filter=blob:none "$YARD" bulk

$ git -C bulk rev-list --objects --all --missing=print | grep -c "^?"
8

$ git -C bulk backfill

$ git -C bulk rev-list --objects --all --missing=print | grep -c "^?"
0

$ git -C bulk count-objects -v | grep -E "^(in-pack|packs):"
in-pack: 50
packs: 3
```

Eight missing before, none after, and one new pack. The clone now holds all fifty objects and is, in content, a full clone — but it is still configured as a partial one, so anything fetched later follows the same filter.

Notice `git backfill` printed nothing. It is not a chatty command, and on a repository where it has real work to do it is the only thing running for a long time.

## Counting the round trips

The trace tells you how much it cost, and it is worth measuring rather than assuming.

```console runnable
$ git clone -q --filter=blob:none "$YARD" oneshot

$ GIT_TRACE_PACKET=1 git -C oneshot backfill 2> oneshot.log

$ grep -c "fetch> command=fetch" oneshot.log
1

$ grep -c "fetch> want" oneshot.log
8
```

One request, eight wants. The default batch size is large enough — fifty thousand objects — that a repository this size is a single conversation.

`--min-batch-size` lowers it, which splits the work.

```console runnable
$ git clone -q --filter=blob:none "$YARD" batched

$ GIT_TRACE_PACKET=1 git -C batched backfill --min-batch-size=3 2> batched.log

$ grep -c "fetch> command=fetch" batched.log
3

$ grep -c "fetch> want" batched.log
8

$ git -C batched count-objects -v | grep -E "^(in-pack|packs):"
in-pack: 50
packs: 5
```

Three requests for the same eight objects, and five packs instead of three. Smaller batches mean more round trips and more packs, which is worse in almost every way, with one exception: a batch that fails takes less with it, and on a link that drops, three small requests may finish where one large one never does. The flag is named for the minimum because Git may exceed it to keep a batch coherent.

## Only what the checkout needs

Backfilling everything is rarely what you want on a repository big enough to have been cloned partially. `--sparse` bounds the work to the paths the sparse checkout covers, which on a well-narrowed working copy is a small fraction of the whole.

```console runnable
$ git clone -q --filter=blob:none --sparse "$YARD" narrow

$ cd narrow

$ git sparse-checkout list

$ git sparse-checkout set yard

$ ls
README.md
yard

$ git rev-list --objects --all --missing=print | grep -c "^?"
17
```

A clone made with `--sparse` starts with no directories in the cone at all, which is why `git sparse-checkout list` prints nothing: only the files at the top level are in. Narrowing to `yard` fetched the blobs for the three files it contains, and left seventeen objects outstanding.

```console runnable
$ git backfill --sparse

$ git rev-list --objects --all --missing=print | grep -c "^?"
15

$ git rev-list --objects --all --missing=print-info | grep "^?" | sed "s/^.\{41\}//" | sort | uniq -c | sort -rn
      2  path=tools/sweep.sh type=blob
      2  path=tools/count.sh type=blob
      2  path=docs/rota.md type=blob
      2  path=docs/numbers.md type=blob
      2  path=docs/handbook.md type=blob
      2  path=bakery/ovens.md type=blob
      1  path=bakery/stock.csv type=blob
      1  path=bakery/flour.md type=blob
      1  path=bakery/buns.md type=blob
```

Two objects fetched, fifteen left. The two were the older versions of `yard/open.md` and `yard/gate.md` — the history of what is in the cone. Everything still missing is under `bakery`, `docs` or `tools`, which this working copy does not have on disk and this user has not asked for.

That is the combination worth remembering: a sparse checkout to bound the disk, a partial clone to bound the download, and `git backfill --sparse` to make the history of the part you work on local, so that `git log -p` and `git blame` inside your own directory never touch the network again.

```console runnable
$ git backfill --no-sparse

$ git rev-list --objects --all --missing=print | grep -c "^?"
0

$ git count-objects -v | grep -E "^(in-pack|packs):"
in-pack: 50
packs: 5
```

`--no-sparse` is the other half, and on this repository it finishes the job: fifty objects, nothing missing.

## Tidying up

Nineteen fetches leave nineteen packs. Packs are cheap to have and expensive to have many of — every object lookup consults every index — so a clone that has been backfilled piecemeal is worth repacking.

```console runnable
$ git repack -ad

$ git count-objects -v | grep -E "^(in-pack|packs):"
in-pack: 50
packs: 1

$ ls .git/objects/pack
pack-4eab10705f1efdad95caa6f1f41d7004cabfc9e0.idx
pack-4eab10705f1efdad95caa6f1f41d7004cabfc9e0.pack
pack-4eab10705f1efdad95caa6f1f41d7004cabfc9e0.promisor
pack-4eab10705f1efdad95caa6f1f41d7004cabfc9e0.rev

$ git fsck && echo "no complaints"
no complaints

$ git config --get remote.origin.promisor
true
```

One pack, fifty objects, and the `.promisor` marker is still there: `git repack` knows that objects which came from a promisor remote must stay in a promisor pack, because they are allowed to reference objects this repository does not have. Mixing them into an ordinary pack would make every one of those references a corruption as far as `git fsck` is concerned.

`git fsck` is silent, which is what a sound repository looks like. The remote is still marked as a promisor, so this clone will go on behaving like a partial clone — filtering future fetches, and lazily fetching anything a later `git fetch` leaves out.

## Where that leaves the lab

```console runnable
$ cd ~/lab/sparse-and-partial/backfill

$ ls
batched
batched.log
bulk
narrow
oneshot
oneshot.log
src
work
yard.git

$ git -C work rev-list --objects --all --missing=print | grep -c "^?"
3

$ git -C narrow count-objects -v | grep -E "^(in-pack|packs):"
in-pack: 50
packs: 1
```

Five clones of the same eight commits, filled in five different ways: one piecemeal and still missing three objects, one filled in a single request, one in three, one bounded by its cone and then finished, and all of them cheaper to have made than a full clone would have been.

For what a pack is and why a hundred of them hurts, see [[packs-and-performance]]; for the negotiation these fetches skip, see [[protocols-and-negotiation]]; for keeping a repository tidy on a schedule, see [[maintenance-and-integrity]].

## Practice

```task
id: backfill-fetch-exactly-one
title: Fetch one old blob and nothing else
goal: |
  Work in `~/lab/sparse-and-partial/onefetch`. It holds a `blob:none` clone in `mine`, with eight objects missing.

  Make the first version of `yard/open.md` — the one the second commit recorded, before the compost line was added — present in the clone, without fetching any of the other seven.
hints:
  - 'Reading the content is enough: `git show <commit>:<path>`.'
  - '`git log --oneline -- yard/open.md` finds the commits that touched it.'
  - '`git rev-list --objects --all --missing=print-info` names what is still outstanding.'
checks:
  - name: Seven objects are still missing
    run: "cd /home/learner/lab/sparse-and-partial/onefetch/mine && git rev-list --objects --all --missing=print | grep -c '^?'"
    expect: "7"
  - name: The old version is here now
    run: "cd /home/learner/lab/sparse-and-partial/onefetch/mine && git cat-file --batch-all-objects --batch-check='%(objectname)' 2>/dev/null | grep -c a73183460a2c58182234890e77c181ef946c474f"
    expect: "1"
  - name: It arrived in a pack of its own
    run: "cd /home/learner/lab/sparse-and-partial/onefetch/mine && git count-objects -v | grep '^packs:'"
    expect: "packs: 3"
  - name: And yard/open.md is no longer in the missing list
    run: "cd /home/learner/lab/sparse-and-partial/onefetch/mine && git rev-list --objects --all --missing=print-info | grep -c 'path=yard/open.md'"
    expect: "0"
setup: |
  BACK_DIR=/home/learner/lab/sparse-and-partial/onefetch
  @include shared/backfill-start.sh
  cd /home/learner/lab/sparse-and-partial/onefetch
  git clone -q --filter=blob:none \
    "file:///home/learner/lab/sparse-and-partial/onefetch/yard.git" mine
solution: |
  cd ~/lab/sparse-and-partial/onefetch/mine
  git log --oneline -- yard/open.md
  git show HEAD~6:yard/open.md
  git rev-list --objects --all --missing=print | grep -c '^?'
```

```task
id: backfill-in-three-requests
title: Backfill in batches, and prove how many
goal: |
  Work in `~/lab/sparse-and-partial/batches`, which holds a `blob:none` clone in `mine`.

  Fill in everything it is missing, in batches of no fewer than three objects, and keep the packet trace of the run in `trace.txt` in the lab folder so the number of requests can be counted afterwards.
hints:
  - '`git backfill --min-batch-size=<n>` sets the batch size.'
  - '`GIT_TRACE_PACKET=1` in front of a command prints every protocol packet to standard error.'
  - 'Each request the client opens begins with a line containing `command=fetch`.'
checks:
  - name: Nothing is missing any more
    run: "cd /home/learner/lab/sparse-and-partial/batches/mine && git rev-list --objects --all --missing=print | grep -c '^?'"
    expect: "0"
  - name: All fifty objects are here
    run: "cd /home/learner/lab/sparse-and-partial/batches/mine && git count-objects -v | grep '^in-pack:'"
    expect: "in-pack: 50"
  - name: The trace records three requests
    run: "grep -c 'fetch> command=fetch' /home/learner/lab/sparse-and-partial/batches/trace.txt"
    expect: "3"
  - name: Asking for eight objects between them
    run: "grep -c 'fetch> want' /home/learner/lab/sparse-and-partial/batches/trace.txt"
    expect: "8"
setup: |
  BACK_DIR=/home/learner/lab/sparse-and-partial/batches
  @include shared/backfill-start.sh
  cd /home/learner/lab/sparse-and-partial/batches
  git clone -q --filter=blob:none \
    "file:///home/learner/lab/sparse-and-partial/batches/yard.git" mine
solution: |
  cd ~/lab/sparse-and-partial/batches
  GIT_TRACE_PACKET=1 git -C mine backfill --min-batch-size=3 2> trace.txt
  grep -c 'fetch> command=fetch' trace.txt
  grep -c 'fetch> want' trace.txt
  git -C mine count-objects -v | grep '^in-pack:'
```

```task
id: backfill-the-cone-only
title: Fill in the history of one directory
goal: |
  Work in `~/lab/sparse-and-partial/cone`. It holds `mine`, a clone made with `--filter=blob:none --sparse`, so only the top-level files are checked out.

  Narrow the checkout to `bakery`, then fetch the history of what is in the cone and nothing else, so that reading old versions of the bakery files costs no round trips while the rest of the repository stays unfetched.
hints:
  - '`git sparse-checkout set bakery` both widens the cone and fetches what the working tree needs.'
  - '`git backfill --sparse` restricts the work to the paths the sparse checkout covers.'
  - '`--missing=print-info` will show you which paths are still outstanding.'
checks:
  - name: The working tree is the top level and bakery
    run: "ls /home/learner/lab/sparse-and-partial/cone/mine"
    expect: |
      README.md
      bakery
  - name: Nothing under bakery is still missing
    run: "cd /home/learner/lab/sparse-and-partial/cone/mine && git rev-list --objects --all --missing=print-info | grep -c 'path=bakery/'"
    expect: "0"
  - name: The other directories were left alone
    run: "cd /home/learner/lab/sparse-and-partial/cone/mine && git rev-list --objects --all --missing=print | grep -c '^?'"
    expect: "15"
  - name: Which is thirty-five objects here
    run: "cd /home/learner/lab/sparse-and-partial/cone/mine && git count-objects -v | grep '^in-pack:'"
    expect: "in-pack: 35"
setup: |
  BACK_DIR=/home/learner/lab/sparse-and-partial/cone
  @include shared/backfill-start.sh
  cd /home/learner/lab/sparse-and-partial/cone
  git clone -q --filter=blob:none --sparse \
    "file:///home/learner/lab/sparse-and-partial/cone/yard.git" mine
solution: |
  cd ~/lab/sparse-and-partial/cone/mine
  git sparse-checkout set bakery
  git backfill --sparse
  git rev-list --objects --all --missing=print-info | grep '^?'
```

```task
id: backfill-tidy-the-packs
title: Put it all back in one pack
goal: |
  Work in `~/lab/sparse-and-partial/tidy`, which holds `mine`: a `blob:none` clone that somebody has been reading old versions out of, one object per request, so it now carries a pack for each.

  Fill in whatever is still missing, then repack the whole thing into a single pack, and satisfy yourself that the result is sound and still a partial clone.
hints:
  - '`git backfill` takes what is left in one request.'
  - '`git repack -a -d` rewrites everything into one pack and deletes the ones it replaced.'
  - 'A pack holding objects from a promisor remote keeps a `.promisor` file beside it.'
  - '`git fsck` says nothing at all when it is happy.'
checks:
  - name: One pack for fifty objects
    run: "cd /home/learner/lab/sparse-and-partial/tidy/mine && git count-objects -v | grep -E '^(in-pack|packs):'"
    expect: |
      in-pack: 50
      packs: 1
  - name: It is still a promisor pack
    run: "ls /home/learner/lab/sparse-and-partial/tidy/mine/.git/objects/pack/*.promisor | wc -l"
    expect: "1"
  - name: Nothing is missing, and the repository is sound
    run: "cd /home/learner/lab/sparse-and-partial/tidy/mine && test \"$(git rev-list --objects --all --missing=print | grep -c '^?')\" = \"0\" && git fsck && echo 'no complaints'"
    expect: "no complaints"
  - name: And one pack later it is still a partial clone
    run: "cd /home/learner/lab/sparse-and-partial/tidy/mine && test \"$(git count-objects -v | sed -n 's/^packs: //p')\" = \"1\" && git config --get remote.origin.partialclonefilter"
    expect: "blob:none"
setup: |
  BACK_DIR=/home/learner/lab/sparse-and-partial/tidy
  @include shared/backfill-start.sh
  cd /home/learner/lab/sparse-and-partial/tidy
  git clone -q --filter=blob:none \
    "file:///home/learner/lab/sparse-and-partial/tidy/yard.git" mine
  git -C mine show HEAD~6:yard/open.md > /dev/null
  git -C mine show HEAD~5:bakery/ovens.md > /dev/null
  git -C mine log -p -- docs > /dev/null
solution: |
  cd ~/lab/sparse-and-partial/tidy/mine
  git count-objects -v
  git backfill
  git repack -a -d
  git count-objects -v
  git fsck
```

## Check yourself

```quiz
id: backfill-what-triggers
question: "In a `blob:none` clone with a full working tree, which of these needs no round trip at all?"
options:
  - id: a
    text: "`git log --oneline -- docs/handbook.md`"
    correct: true
  - id: b
    text: "`git log -p -- docs/handbook.md`"
  - id: c
    text: "`git show HEAD~6:yard/open.md`"
  - id: d
    text: "`git blame docs/handbook.md`"
explanation: |
  Which commits touched a path is a question about trees, and the trees all came with the clone. The other three need file contents: a patch needs both sides of every change, showing an old version needs that version, and blame needs every version of the file along the history it walks. The checked-out versions are already local — it is the older ones that cost.
```

```quiz
id: backfill-batch-size
question: "`git backfill --min-batch-size=3` finished eight objects in three requests where the default took one. What did the smaller batch buy?"
options:
  - id: a
    text: "Less memory on the server, because each pack is smaller"
  - id: b
    text: "Nothing on a reliable link; on an unreliable one, a failure costs less and may be the only way to finish"
    correct: true
  - id: c
    text: "Fewer objects downloaded in total"
  - id: d
    text: "A smaller repository, because small packs compress better"
explanation: |
  The same eight objects were asked for either way — the trace counts eight wants in both runs. More requests means more round trips and more packs, which is worse until a request fails: a dropped connection loses one small batch instead of the whole transfer. That is the trade, and it is the reason the flag exists rather than a tuning knob worth turning by default.
```

```quiz
id: backfill-sparse-bound
question: "A monorepo is cloned with `--filter=blob:none --sparse` and narrowed to one team's directory. What does `git backfill --sparse` fetch?"
options:
  - id: a
    text: "The current version of every file in the cone"
  - id: b
    text: "Every missing object in the repository, in batches"
  - id: c
    text: "The missing versions of the files the cone covers, so that history commands over that directory stop needing the network"
    correct: true
  - id: d
    text: "Nothing, because the checkout already fetched what it needed"
explanation: |
  The checkout already has the current versions — it needed them to write the files. What `--sparse` adds is the rest of the history of those same paths, which is what `git log -p`, `git blame` and `git bisect` reach for. Everything outside the cone stays on the server, which is the point: the download is bounded by the part of the tree this working copy actually uses.
```

```quiz
id: backfill-repack-promisor
question: "After `git repack -a -d` in a backfilled partial clone, the single pack still has a `.promisor` file beside it. Why does that matter?"
options:
  - id: a
    text: "It records which remote the objects came from, so later fetches know where to go"
  - id: b
    text: "It marks the objects as allowed to reference objects this repository does not have, which is what keeps `git fsck` quiet"
    correct: true
  - id: c
    text: "It prevents the pack from being repacked again"
  - id: d
    text: "It stores the filter, so `git backfill` knows what to ask for"
explanation: |
  An ordinary pack promises that everything its objects point at is reachable here. A promisor pack makes no such promise, and `git fsck` checks accordingly. The remote and the filter are recorded in the configuration, not in that file; it holds the refs the fetch was for, and its presence is the marker that matters.
```
