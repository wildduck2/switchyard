---
id: fetch-negotiation
title: "Fetch negotiation"
summary: "Before a server can build a pack it has to find out what the client already has, and the client decides how much to tell it. This lesson watches the `have` lines go past under `fetch.negotiationAlgorithm=consecutive`, `skipping` and `noop`, measures what each one costs in objects, then narrows the conversation with `--negotiation-tip` and runs it on its own with `--negotiate-only`."
minutes: 95
objectives:
  - "Read the `want`, `have` and `ACK` lines of a fetch and find where the negotiation ends"
  - "Compare the `consecutive` and `skipping` negotiation algorithms by the commits each offers"
  - "Show what `noop` costs by measuring the objects that arrive"
  - "Restrict the offered history with `git fetch --negotiation-tip`"
  - "Run a negotiation with no transfer using `git fetch --negotiate-only`"
  - "Recognise the three ways this configuration refuses: no tip, protocol v0 and an unknown algorithm"
sources:
  - title: "git-fetch(1)"
    url: https://git-scm.com/docs/git-fetch
  - title: "git-config(1), fetch.negotiationAlgorithm"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-fetchnegotiationAlgorithm
  - title: "gitprotocol-v2(5)"
    url: https://git-scm.com/docs/gitprotocol-v2
resources:
  - title: "git-upload-pack(1)"
    url: https://git-scm.com/docs/git-upload-pack
    kind: reference
    note: "The other half of the conversation, and the process that decides when it has heard enough."
  - title: "git-count-objects(1)"
    url: https://git-scm.com/docs/git-count-objects
    kind: reference
    note: "How the cost of a fetch is measured in this lesson."
---

## A clone that has fallen behind

```console runnable
$ ls
base
srv

$ git -C base log --oneline -1
f9d15ca yard: entry 40

$ git -C base count-objects -v | sed -n "3p"
in-pack: 138

$ git -C base for-each-ref --format="%(refname)" | head -5
refs/heads/main
refs/remotes/origin/HEAD
refs/remotes/origin/east
refs/remotes/origin/main
refs/remotes/origin/west

$ git -C srv/yard.git log --oneline -1 main
bbec598 yard: late 2

$ git -C srv/yard.git log --oneline main | wc -l
42
```

The lab is a bare repository and one clone of it. `base` has forty commits on `main` and the two branches `east` and `west`, which left `main` at entries ten and twenty-five and have three commits each — 138 objects in a single pack. Since the clone was taken, two more commits have landed on the remote's `main`, so the server is at forty-two and the clone does not know it.

Every experiment below starts from a copy of `base`, so each one negotiates from exactly the same starting point. That is the only way to compare them: a fetch changes what the client has, and the second measurement of a repository is never the first measurement again.

## The default walk

```console runnable
$ cp -r base cons

$ GIT_TRACE_PACKET=1 git -C cons -c fetch.negotiationAlgorithm=consecutive fetch -q origin main 2>&1 | sed "s/.*packet: *//" | grep "^fetch" > cons.txt

$ sed -n "/command=fetch/,/^fetch> 0000/p" cons.txt | grep -v "^fetch> have"
fetch> command=fetch
fetch> agent=git/2.53.0-Linux
fetch> object-format=sha1
fetch> 0001
fetch> thin-pack
fetch> no-progress
fetch> ofs-delta
fetch> want bbec598ed13d5cec627c0a834e69cccd0b8d4c3f
fetch> 0000

$ grep -c "^fetch> have " cons.txt
16

$ grep "^fetch> have " cons.txt | cut -d" " -f3 | git -C base log --no-walk=unsorted --format="%h %s" --stdin | head -10
5266556 yard: east 3
b7c69b0 yard: west 3
00e2f0c yard: east 2
c1fd521 yard: west 2
3d34bbe yard: east 1
52efa73 yard: west 1
f9d15ca yard: entry 40
dae9e51 yard: entry 39
a575707 yard: entry 38
bc9eefc yard: entry 37

$ grep "^fetch< " cons.txt | sed -n "/acknowledgments/,/packfile/p"
fetch< acknowledgments
fetch< ACK 52665567646ac5b90344f665d4bb49342605db71
fetch< ACK b7c69b0064230631324da88f19cef8c79929058b
fetch< ACK f9d15ca8452a6281d456f8a3c807a21c17f47825
fetch< ready
fetch< 0001
fetch< packfile
```

The request is the v2 `fetch` command from the previous lesson, with one `want` for the commit the client lacks. What the previous lesson did not show is the `have` lines, and there are sixteen of them — the batch size Git sends before pausing to listen.

Map those sixteen object names back to commits and the walk is obvious. The three branch tips first, since every ref is a starting point, then their parents in step, then `main` at entry forty and straight back down: thirty-nine, thirty-eight, thirty-seven. This is `consecutive`, the default, and it is exactly what the name says — offer the newest commits one after another until the server says it has enough.

The server's answer is the `acknowledgments` section: three `ACK` lines for commits it also has, then `ready`, which means *stop talking, I can build the pack now*. The negotiation took one round.

## Skipping

```console runnable
$ cp -r base skip

$ GIT_TRACE_PACKET=1 git -C skip -c fetch.negotiationAlgorithm=skipping fetch -q origin main 2>&1 | sed "s/.*packet: *//" | grep "^fetch" > skip.txt

$ grep -c "^fetch> have " skip.txt
15

$ grep "^fetch> have " skip.txt | cut -d" " -f3 | git -C base log --no-walk=unsorted --format="%h %s" --stdin
5266556 yard: east 3
b7c69b0 yard: west 3
f9d15ca yard: entry 40
3d34bbe yard: east 1
52efa73 yard: west 1
a575707 yard: entry 38
3a16ac7 yard: entry 8
e2646d1 yard: entry 23
d9d49b8 yard: entry 35
4680462 yard: entry 3
12e8b0a yard: entry 18
e094be0 yard: entry 30
a2dad4b yard: entry 1
f363674 yard: entry 26
36a6f59 yard: entry 11

$ grep -c "^fetch< ACK" skip.txt
15
```

The `skipping` algorithm sends fifteen haves and makes them count. After the tips it offers entry forty, then thirty-eight, then eight, twenty-three, thirty-five, three, eighteen, thirty, one, twenty-six, eleven — a binary search through the history rather than a march down it.

Every one of those is acknowledged, which on this repository means the server recognised all fifteen. The point is not the fifteen, it is the spread: with a thousand commits of common history, `consecutive` offers the first sixteen and pauses, while `skipping` has already bracketed the fork point. Fewer rounds, at the price of sometimes naming a commit the server does not have and learning nothing from it.

## What negotiation is worth

```console runnable
$ cp -r base none

$ GIT_TRACE_PACKET=1 git -C none -c fetch.negotiationAlgorithm=noop fetch -q origin main 2>&1 | sed "s/.*packet: *//" | grep "^fetch" > none.txt

$ grep -c "^fetch> have " none.txt
0

$ sed -n "/command=fetch/,/^fetch> 0000/p" none.txt
fetch> command=fetch
fetch> agent=git/2.53.0-Linux
fetch> object-format=sha1
fetch> 0001
fetch> thin-pack
fetch> no-progress
fetch> ofs-delta
fetch> want bbec598ed13d5cec627c0a834e69cccd0b8d4c3f
fetch> done
fetch> 0000

$ grep "^fetch< " none.txt | tail -4
fetch< 0000
fetch< bbec598ed13d5cec627c0a834e69cccd0b8d4c3f refs/heads/main
fetch< 0000
fetch< packfile
```

`noop` answers the obvious question — what if the client says nothing? The request carries the `want`, then `done`, and no haves at all. There is no `acknowledgments` section in the reply, because there is nothing to acknowledge; the server goes straight to `packfile`.

It still works. The client gets what it asked for. It just pays for every object behind it.

## The cost in objects

```console runnable
$ git -C cons count-objects -v | sed -n "1p;3p;4p"
count: 6
in-pack: 138
packs: 1

$ git -C none count-objects -v | sed -n "1p;3p;4p"
count: 0
in-pack: 264
packs: 2

$ git -C cons log --oneline -1 FETCH_HEAD
bbec598 yard: late 2

$ git -C none log --oneline -1 FETCH_HEAD
bbec598 yard: late 2
```

Here is the bill. The negotiated fetch received six loose objects — two commits, two trees and two blobs — leaving the original pack of 138 untouched. The `noop` fetch received a second pack and now holds 264 objects: the entire history, again, because the server had no reason to believe the client had any of it.

Both repositories end with `FETCH_HEAD` at `yard: late 2`. The answer is identical and the transfer is twenty-one times the size. That is what the `have` lines buy, and it is why a fetch of two commits over a slow link is usually quick and occasionally, when negotiation goes wrong, is not. [[packs-and-performance]] is where the pack the server builds gets taken apart.

## Narrowing the tips

```console runnable
$ cp -r base tip

$ GIT_TRACE_PACKET=1 git -C tip fetch -q --negotiation-tip=main origin main 2>&1 | sed "s/.*packet: *//" | grep "^fetch" > tip.txt

$ grep -c "^fetch> have " tip.txt
16

$ grep "^fetch> have " tip.txt | cut -d" " -f3 | git -C base log --no-walk=unsorted --format="%h %s" --stdin | head -4
f9d15ca yard: entry 40
dae9e51 yard: entry 39
a575707 yard: entry 38
bc9eefc yard: entry 37

$ grep -c "^fetch< ACK" tip.txt
1
```

`--negotiation-tip=main` changes which refs the client is willing to talk about. The count is still sixteen, but all sixteen are now `main` commits — entry forty, thirty-nine, thirty-eight and down — where the default spent six of its sixteen on `east` and `west`.

That is the trade. The server gets a deeper look at the branch being fetched and no look at the others, which is the right shape when the repository has a thousand stale topic branches whose tips tell the server nothing useful about `main`. One `ACK` came back instead of three, and the pack was the same six objects.

The option takes a ref, a glob or an object name, and may be repeated. [[remotes-and-collaboration]] covers the refspecs that decide what a fetch updates; this decides what it offers.

## Negotiating without fetching

```console runnable
$ cp -r base probe

$ git -C probe fetch --negotiate-only --negotiation-tip=main origin; print "status $?"
f9d15ca8452a6281d456f8a3c807a21c17f47825
status 0

$ C=$(git -C probe fetch --negotiate-only --negotiation-tip=main origin); git -C probe log --no-walk --format="%h %s" "$C"
f9d15ca yard: entry 40

$ git -C probe log --format="%h %s" -1 origin/main
f9d15ca yard: entry 40

$ git -C probe count-objects -v | sed -n "1p;3p"
count: 0
in-pack: 138
```

`--negotiate-only` runs the conversation and stops there. It prints the object names the server acknowledged — here one commit, `yard: entry 40`, the newest commit both sides have — exits 0, and changes nothing: `origin/main` still points where it did, and the repository has not gained an object.

This is a question, not a transfer: *what is the latest commit we agree on?* Build systems use it to decide whether a fetch is worth starting, and it is the cheapest way to find the real fork point between a clone and a remote without downloading anything.

## When it refuses

```console runnable
$ git -C probe fetch --negotiate-only origin; print "status $?"
fatal: --negotiate-only needs one or more --negotiation-tip=*
status 128

$ git -C probe -c protocol.version=0 fetch --negotiate-only --negotiation-tip=main origin 2>&1 | head -2
warning: --negotiate-only requires protocol v2
fatal: the remote end hung up unexpectedly

$ git -C probe -c fetch.negotiationAlgorithm=bogus fetch -q origin main; print "status $?"
fatal: unknown fetch negotiation algorithm 'bogus'
status 128

$ git -C base config get fetch.negotiationAlgorithm; print "status $?"
status 1
```

Three refusals worth recognising. Without a `--negotiation-tip`, `--negotiate-only` has nothing to offer and exits 128 saying so. Forced onto protocol version 0 it warns that it needs v2 and the connection ends — the negotiate-only exchange has no v0 spelling, because v0 has no way to ask for a negotiation and no pack. And an unknown algorithm name is refused before anything is sent.

`fetch.negotiationAlgorithm` is unset in this repository, which `git config get` reports by printing nothing and exiting 1. The accepted values are `default`, `consecutive`, `skipping` and `noop`, and the one to reach for deliberately is `skipping` on a repository with deep shared history, measured — as above — by copying the clone and counting what arrives.

## Practice

```task
id: neg-count-the-haves
title: Count what the client offers
goal: |
  `~/lab/protocols-and-negotiation/walk` holds a bare repository in `srv` and a clone in `base` that is two commits behind it.

  Copy `base` twice and fetch `main` in each copy with packet tracing on, once with `fetch.negotiationAlgorithm=consecutive` and once with `skipping`, keeping the client's trace lines. Write four files in the lab directory:

  - `cons-haves.txt`: how many `have` lines the consecutive fetch sent;
  - `skip-haves.txt`: how many the skipping fetch sent;
  - `cons-acks.txt`: how many `ACK` lines came back for the consecutive fetch;
  - `skip-acks.txt`: how many came back for the skipping fetch.
hints:
  - 'Never measure twice in the same clone: `cp -r base cons` and `cp -r base skip` give each algorithm the same starting point.'
  - '`sed "s/.*packet: *//" | grep "^fetch"` keeps the client''s own packets and drops the server process logging into the same stream.'
  - 'A sent have is `fetch> have <oid>`; an acknowledgement is `fetch< ACK <oid>`.'
checks:
  - name: Consecutive sends a batch of sixteen
    run: "cd /home/learner/lab/protocols-and-negotiation/walk && cat cons-haves.txt"
    expect: "16"
  - name: Skipping sends fifteen
    run: "cd /home/learner/lab/protocols-and-negotiation/walk && cat skip-haves.txt"
    expect: "15"
  - name: Three acknowledgements
    run: "cd /home/learner/lab/protocols-and-negotiation/walk && cat cons-acks.txt"
    expect: "3"
  - name: Fifteen acknowledgements
    run: "cd /home/learner/lab/protocols-and-negotiation/walk && cat skip-acks.txt"
    expect: "15"
setup: |
  NEG_DIR=/home/learner/lab/protocols-and-negotiation/walk
  @include shared/neg-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/walk
  rm -rf cons skip
  cp -r base cons
  cp -r base skip
  GIT_TRACE_PACKET=1 git -C cons -c fetch.negotiationAlgorithm=consecutive fetch -q origin main 2>&1 | sed "s/.*packet: *//" | grep "^fetch" > cons.txt
  GIT_TRACE_PACKET=1 git -C skip -c fetch.negotiationAlgorithm=skipping fetch -q origin main 2>&1 | sed "s/.*packet: *//" | grep "^fetch" > skip.txt
  grep -c "^fetch> have " cons.txt > cons-haves.txt
  grep -c "^fetch> have " skip.txt > skip-haves.txt
  grep -c "^fetch< ACK" cons.txt > cons-acks.txt
  grep -c "^fetch< ACK" skip.txt > skip-acks.txt
  cat cons-haves.txt skip-haves.txt cons-acks.txt skip-acks.txt
```

```task
id: neg-measure-the-saving
title: Measure what negotiation saves
goal: |
  `~/lab/protocols-and-negotiation/none` holds the same bare repository and a `base` clone two commits behind it.

  Fetch `main` twice from copies of `base`: once normally, and once with `fetch.negotiationAlgorithm=noop` so the client offers nothing. Then measure both. Write four files in the lab directory:

  - `haves.txt`: how many `have` lines the `noop` fetch sent;
  - `loose.txt`: the `count:` line of `git count-objects -v` in the normal copy;
  - `packed.txt`: the `in-pack:` line in the `noop` copy;
  - `same.txt`: the subject of the commit at `FETCH_HEAD` in the `noop` copy.
hints:
  - 'A small pack is exploded into loose objects on arrival, so a short fetch shows up in `count:` rather than `in-pack:`.'
  - '`git count-objects -v | grep "^count:"` and `grep "^in-pack:"` pick out one line each.'
  - '`git log --format=%s -1 FETCH_HEAD` prints the subject of what was fetched.'
checks:
  - name: Noop offers nothing
    run: "cd /home/learner/lab/protocols-and-negotiation/none && cat haves.txt"
    expect: "0"
  - name: Six objects negotiated
    run: "cd /home/learner/lab/protocols-and-negotiation/none && cat loose.txt"
    expect: "count: 6"
  - name: The whole history otherwise
    run: "cd /home/learner/lab/protocols-and-negotiation/none && cat packed.txt"
    expect: "in-pack: 264"
  - name: Same answer either way
    run: "cd /home/learner/lab/protocols-and-negotiation/none && cat same.txt"
    expect: "yard: late 2"
setup: |
  NEG_DIR=/home/learner/lab/protocols-and-negotiation/none
  @include shared/neg-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/none
  rm -rf normal quiet
  cp -r base normal
  cp -r base quiet
  git -C normal fetch -q origin main
  GIT_TRACE_PACKET=1 git -C quiet -c fetch.negotiationAlgorithm=noop fetch -q origin main 2>&1 | sed "s/.*packet: *//" | grep "^fetch" > quiet.txt
  grep -c "^fetch> have " quiet.txt > haves.txt
  git -C normal count-objects -v | grep "^count:" > loose.txt
  git -C quiet count-objects -v | grep "^in-pack:" > packed.txt
  git -C quiet log --format=%s -1 FETCH_HEAD > same.txt
  cat haves.txt loose.txt packed.txt same.txt
```

```task
id: neg-narrow-the-tips
title: Narrow what the client offers
goal: |
  `~/lab/protocols-and-negotiation/tips` holds the same bare repository and a `base` clone two commits behind it.

  Fetch `main` from two copies of `base`, once with the default negotiation and once with `--negotiation-tip=main`, and compare which commits each one offered. Write four files in the lab directory:

  - `default-main.txt`: how many of the default fetch's haves are commits on `main`;
  - `tipped-main.txt`: how many of the tipped fetch's haves are on `main`;
  - `acks.txt`: how many `ACK` lines came back for the tipped fetch;
  - `first.txt`: the subject of the first have the tipped fetch sent.
hints:
  - 'Every commit on `main` in this repository has a subject beginning `yard: entry`; the branch commits do not.'
  - 'Turn object names into subjects with `git -C base log --no-walk=unsorted --format=%s --stdin`, which keeps the order they arrived in.'
  - 'The haves are the lines matching `^fetch> have `, and `cut -d" " -f3` is the object name.'
checks:
  - name: Six haves went to the branches
    run: "cd /home/learner/lab/protocols-and-negotiation/tips && cat default-main.txt"
    expect: "10"
  - name: The tipped fetch spent all sixteen on main
    run: "cd /home/learner/lab/protocols-and-negotiation/tips && cat tipped-main.txt"
    expect: "16"
  - name: One acknowledgement
    run: "cd /home/learner/lab/protocols-and-negotiation/tips && cat acks.txt"
    expect: "1"
  - name: Starting at the tip of main
    run: "cd /home/learner/lab/protocols-and-negotiation/tips && cat first.txt"
    expect: "yard: entry 40"
setup: |
  NEG_DIR=/home/learner/lab/protocols-and-negotiation/tips
  @include shared/neg-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/tips
  rm -rf plain tipped
  cp -r base plain
  cp -r base tipped
  GIT_TRACE_PACKET=1 git -C plain fetch -q origin main 2>&1 | sed "s/.*packet: *//" | grep "^fetch" > plain.txt
  GIT_TRACE_PACKET=1 git -C tipped fetch -q --negotiation-tip=main origin main 2>&1 | sed "s/.*packet: *//" | grep "^fetch" > tipped.txt
  grep "^fetch> have " plain.txt | cut -d" " -f3 | git -C base log --no-walk=unsorted --format=%s --stdin | grep -c "^yard: entry" > default-main.txt
  grep "^fetch> have " tipped.txt | cut -d" " -f3 | git -C base log --no-walk=unsorted --format=%s --stdin | grep -c "^yard: entry" > tipped-main.txt
  grep -c "^fetch< ACK" tipped.txt > acks.txt
  grep "^fetch> have " tipped.txt | head -1 | cut -d" " -f3 | git -C base log --no-walk --format=%s --stdin > first.txt
  cat default-main.txt tipped-main.txt acks.txt first.txt
```

```task
id: neg-negotiate-only
title: Ask without fetching
goal: |
  `~/lab/protocols-and-negotiation/probe` holds the same bare repository and a `base` clone two commits behind it.

  Working in a copy of `base`, find out the newest commit the two sides agree on without transferring anything, and then show what happens when the option is used wrongly. Write four files in the lab directory:

  - `common.txt`: the subject of the commit the server acknowledged;
  - `refs.txt`: the subject of the commit `origin/main` points at afterwards;
  - `objects.txt`: the `count:` line of `git count-objects -v` afterwards;
  - `status.txt`: the exit status of the same command with no `--negotiation-tip`.
hints:
  - '`git fetch --negotiate-only --negotiation-tip=main origin` prints object names and fetches nothing.'
  - 'Capture the printed object name in a variable and turn it into a subject with `git log --no-walk --format=%s`.'
  - 'Send the failing command''s output to `/dev/null` and record `$?` on the next line.'
checks:
  - name: The newest agreed commit
    run: "cd /home/learner/lab/protocols-and-negotiation/probe && cat common.txt"
    expect: "yard: entry 40"
  - name: The remote ref did not move
    run: "cd /home/learner/lab/protocols-and-negotiation/probe && cat refs.txt"
    expect: "yard: entry 40"
  - name: Nothing arrived
    run: "cd /home/learner/lab/protocols-and-negotiation/probe && cat objects.txt"
    expect: "count: 0"
  - name: And it needs a tip
    run: "cd /home/learner/lab/protocols-and-negotiation/probe && cat status.txt"
    expect: "128"
setup: |
  NEG_DIR=/home/learner/lab/protocols-and-negotiation/probe
  @include shared/neg-start.sh
solution: |
  cd ~/lab/protocols-and-negotiation/probe
  rm -rf ask
  cp -r base ask
  C=$(git -C ask fetch --negotiate-only --negotiation-tip=main origin)
  git -C ask log --no-walk --format=%s "$C" > common.txt
  git -C ask log --format=%s -1 origin/main > refs.txt
  git -C ask count-objects -v | grep "^count:" > objects.txt
  git -C ask fetch --negotiate-only origin > /dev/null 2>&1
  echo $? > status.txt
  cat common.txt refs.txt objects.txt status.txt
```

```quiz
id: neg-why-sixteen
question: "A fetch sends sixteen `have` lines and then waits. What decides the sixteen?"
options:
  - id: a
    text: "It is the batch size the client sends before pausing to read the server's acknowledgements"
    correct: true
  - id: b
    text: "The number of refs in the client repository"
  - id: c
    text: "The number of commits the client is behind"
  - id: d
    text: "The maximum number of object names that fit in one pkt-line"
explanation: |
  Negotiation is a conversation in rounds. The client offers a batch of commits, reads what the server acknowledges, and either stops — because the server said `ready` — or offers another batch. On this repository one batch was enough, which is why the trace shows a single round.
```

```quiz
id: neg-skipping-shape
question: "Under `skipping`, the haves after the tips are entries 40, 38, 8, 23, 35, 3, 18, 30, 1, 26 and 11. Why that order?"
options:
  - id: a
    text: "It is probing the history at widening intervals, so a few offers bracket the fork point instead of marching towards it"
    correct: true
  - id: b
    text: "It is the order the commits appear in the pack, which is reverse chronological by tree"
  - id: c
    text: "It offers only commits whose object name begins with a digit, which is what makes it faster"
  - id: d
    text: "It is random, to avoid the server caching an answer from a previous fetch"
explanation: |
  `skipping` assumes the fork point could be anywhere and spreads its guesses out, roughly doubling the gap each time. On deep shared history that finds the boundary in one or two rounds where `consecutive` would need many. The cost is offers the server has never heard of, which teach it nothing.
```

```quiz
id: neg-noop-cost
question: "The `noop` fetch and the negotiated fetch both ended with `FETCH_HEAD` at the same commit. What was different?"
options:
  - id: a
    text: "The negotiated fetch received six objects; the `noop` fetch received the whole history again, 126 more objects in a second pack"
    correct: true
  - id: b
    text: "Nothing measurable — `noop` only skips the acknowledgements, and the pack is built the same way"
  - id: c
    text: "The `noop` fetch left the repository corrupt until the next `git gc`"
  - id: d
    text: "The `noop` fetch updated `origin/main` but not `FETCH_HEAD`"
explanation: |
  Without `have` lines the server cannot exclude anything, so it packs everything reachable from the wants. The result is correct and enormous. `noop` exists for the rare case where the client knows its haves are worthless, and measuring the objects that arrive is how you tell the difference.
```

```quiz
id: neg-negotiate-only-use
question: "What is `git fetch --negotiate-only --negotiation-tip=main` for?"
options:
  - id: a
    text: "Finding the newest commit the client and server agree on, with no objects transferred and no refs updated"
    correct: true
  - id: b
    text: "Fetching only the refs that need updating, skipping the pack for refs already current"
  - id: c
    text: "Checking that the remote is reachable before a push"
  - id: d
    text: "Pre-warming the server's negotiation cache so the next real fetch is faster"
explanation: |
  It runs the negotiation and prints what the server acknowledged. Nothing is downloaded and no ref moves, which makes it the cheapest way to ask how far apart two repositories are — and it needs both a `--negotiation-tip` and protocol v2, since there is no v0 way to have the conversation without the pack.
```
