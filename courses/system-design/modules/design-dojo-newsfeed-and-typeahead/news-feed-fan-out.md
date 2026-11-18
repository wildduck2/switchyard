---
id: news-feed-fan-out
title: "News feed fan-out"
summary: "A news feed is one read and one write, and the whole design is which one you make expensive. Fan-out on write copies every post into each follower's precomputed feed, so reads are trivial and a post by a popular account costs a write per follower. Fan-out on read keeps one copy per author and merges a reader's feed at request time, so writes are trivial and the read costs a lookup per followed account. This lesson builds both over Redis, drives real posts and reads through a follower graph, and measures the work each strategy does rather than arguing about it. Then it builds the hybrid every large feed actually runs -- push for ordinary accounts, pull for the few with enormous followings -- and measures the write load the split removes."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain fan-out on write and fan-out on read, and which cost each one makes expensive"
  - "Build both over Redis and route real posts and reads through a follower graph"
  - "Measure write amplification under push: one feed write per follower of the poster"
  - "Measure read amplification under pull: one outbox read per account the reader follows"
  - "Build the hybrid that pushes ordinary accounts and pulls the celebrities, and measure the write load it removes"
sources:
  - title: "System Design Interview, vol 2 -- Design a News Feed System"
    url: https://bytebytego.com/
  - title: "Designing Data-Intensive Applications, 2nd ed -- Describing Load (Chapter 1, the Twitter fan-out example)"
    url: https://dataintensive.net/
resources:
  - title: "Redis commands -- LPUSH and LRANGE"
    url: https://redis.io/docs/latest/commands/lpush/
    kind: reference
  - title: "Redis commands -- SADD and SCARD"
    url: https://redis.io/docs/latest/commands/sadd/
    kind: reference
---

A news feed has exactly two operations. A user posts, and a user opens the app and reads the posts of
everyone they follow, newest first. That is the whole product, and it is deceptively small, because
the two operations pull in opposite directions and you cannot make both cheap. The entire design is a
single decision: when a post happens, do you do the work of spreading it out, or do you leave the work
for the reader who asks for it later?

That decision has a name in two halves. **Fan-out on write** -- also called push -- does the work at
post time: when you post, the system writes a copy of your post into the precomputed feed of every one
of your followers. Reading is then trivial, because the reader's feed already exists as a single list;
you just hand it back. **Fan-out on read** -- also called pull -- does the opposite: a post is written
once, to the author's own timeline, and nothing else happens. When a reader opens the app, the system
gathers the recent posts of everyone they follow and merges them on the spot.

Both are correct. Both produce the same feed. They differ only in where the cost lands, and the cost
is not small, so which one you pick is the difference between a feed that scales and one that falls
over. This lesson builds both, runs a real follower graph through them, and counts the work -- because
"push is better for reads" is an adjective, and the thing an interview and a production system both
want is the number.

```mermaid
flowchart TB
  subgraph Push["Fan-out on write (push)"]
    P1["alice posts"] --> P2["for each follower f:<br/>write post into feed:f"]
    P2 --> P3["reader opens app:<br/>read feed:r (1 list)"]
  end
  subgraph Pull["Fan-out on read (pull)"]
    Q1["alice posts"] --> Q2["write post into outbox:alice (1 write)"]
    Q3["reader opens app:<br/>for each g they follow:<br/>read outbox:g and merge"]
  end
```

## The follower graph

A feed is built on a graph: who follows whom. Two directions of the same edge matter, and you need
both, because the two strategies walk the graph in opposite directions. Push, at post time, needs the
poster's **followers** -- the people to copy the post to. Pull, at read time, needs the reader's
**following** -- the accounts to gather from. Store both as Redis sets: `followers:<u>` holds everyone
who follows `u`, and `following:<u>` holds everyone `u` follows.

Stand up one Redis and a client with `redis-cli`, and wait for it to answer before touching it -- a
bounded poll, never a blind sleep:

```console runnable
$ docker network create feed
693649cae92fc62a4805dfdd23e17935f47488ca60523adfd59d4a1e1f90e8e2
$ docker run -d --name store --network feed redis:7-alpine
977cdd9be56839206e3c963e17aaa73fc40da09c535bb66c423166e20e1e4f18
$ docker run -d --name app --network feed redis:7-alpine tail -f /dev/null
796a6605e31fc5a1862c59d54fb81a1dbd8acfa853a924a82a8d3b6b5f37e363
$ wait-for --timeout 30 -- docker exec app redis-cli -h store PING
```

Build a graph with two very different accounts in it, because the difference between them is the whole
lesson. `celeb` has three hundred followers; `alice` has five. Add the edge in both directions as you
go, so `followers` and `following` stay consistent:

```console runnable
$ for i in $(seq 0 299); do \
    docker exec app redis-cli -h store SADD followers:celeb "f$i" >/dev/null; \
    docker exec app redis-cli -h store SADD following:f$i celeb >/dev/null; \
  done
$ for i in $(seq 0 4); do \
    docker exec app redis-cli -h store SADD followers:alice "a$i" >/dev/null; \
    docker exec app redis-cli -h store SADD following:a$i alice >/dev/null; \
  done
$ docker exec app redis-cli -h store SCARD followers:celeb
300
$ docker exec app redis-cli -h store SCARD followers:alice
5
```

The number of followers is the only thing that will matter for push cost. `celeb` has three hundred,
`alice` has five, and that ratio is about to show up directly in the work each post does.

## Push: one feed write per follower

Fan-out on write delivers a post by copying it into every follower's feed list. When an account posts,
the system reads that account's follower set and does one `LPUSH feed:<follower> <post>` for each
member. The work of a single post is therefore exactly the poster's follower count -- five writes for
`alice`, three hundred for `celeb`. Each of those writes is transient and depends on the store being
up at that instant, so capture every one to evidence and assert the invariant over the record rather
than counting live.

```console runnable
$ : > /tmp/evidence.jsonl
$ post_push() { \
    u="$1"; postid="$2"; \
    for f in $(docker exec app redis-cli -h store SMEMBERS followers:$u); do \
      docker exec app redis-cli -h store LPUSH "feed:$f" "$postid" >/dev/null; \
      cap fanout poster="$u" post="$postid"; \
    done; \
  }
$ post_push alice alice:p1
$ post_push celeb celeb:p1
$ assert-evidence fanout --where poster=alice --count 5
assert-evidence ok: event=fanout where=poster=alice matches=5
$ assert-evidence fanout --where poster=celeb --count 300
assert-evidence ok: event=fanout where=poster=celeb matches=300
```

Five writes for Alice's post, three hundred for the celebrity's -- the same post, sixty times the
work, decided entirely by who posted it. That is **write amplification**, and it is the whole danger
of push: a single account with ten million followers turns one post into ten million writes, a burst
that lands on the store in the time it takes to tap send. The reader, meanwhile, gets the best deal in
computing: their feed is already a list, so a read is one `LRANGE` no matter how many people they
follow.

```console runnable
$ docker exec app redis-cli -h store LRANGE feed:f0 0 -1
celeb:p1
```

`f0` follows only `celeb`, so their precomputed feed holds exactly the celebrity's post, served in one
list read. That is the promise of push: reads are O(1) in the number of accounts you follow, bought
with write work proportional to the number of followers you have.

## Pull: one outbox read per followed account

Fan-out on read refuses to do any of that at post time. A post is one write, into the author's own
outbox, and the follower graph is not touched at all. The cost moves to the reader: when they open the
app, the system walks their following set and reads each account's outbox, then merges. The work of a
single read is the reader's following count.

```console runnable
$ : > /tmp/evidence.jsonl
$ post_pull() { docker exec app redis-cli -h store LPUSH "outbox:$1" "$2" >/dev/null; cap post author="$1"; }
$ post_pull alice alice:p2
$ post_pull celeb celeb:p2
$ assert-evidence post --count 2
assert-evidence ok: event=post matches=2
```

Two posts, two writes, regardless of how many followers either account has -- the celebrity's post is
no more expensive than Alice's. Now read a feed. `f0` follows one account, so their read is one outbox
lookup; a reader who follows two hundred accounts would do two hundred:

```console runnable
$ read_pull() { \
    r="$1"; n=0; \
    for g in $(docker exec app redis-cli -h store SMEMBERS following:$r); do \
      docker exec app redis-cli -h store LRANGE "outbox:$g" 0 4 >/dev/null; \
      n=$((n + 1)); \
    done; \
    cap feedread reader="$r" ops="$n"; \
  }
$ read_pull f0
$ assert-evidence feedread --where ops=1 --count 1
assert-evidence ok: event=feedread where=ops=1 matches=1
```

The symmetry is exact and it is the point. Push makes the post expensive and the read free; pull makes
the post free and the read expensive. Neither is wrong; each is right for a different shape of load. A
read-heavy feed where most accounts have modest followings wants push, because reads vastly outnumber
posts and push makes them trivial. An account with a colossal following breaks push, because one post
is millions of writes -- and that account is exactly where pull shines, since the post stays one write
and only the handful of people reading right now pay to gather it.

```mermaid
sequenceDiagram
  participant A as author
  participant G as follower graph
  participant F as feeds / outboxes
  Note over A,F: push -- work at post time
  A->>G: read followers(author)
  A->>F: LPUSH feed:f for every follower
  Note over A,F: pull -- work at read time
  A->>F: LPUSH outbox:author (one write)
  F-->>A: reader later gathers outbox of each followed account
```

## The hybrid: push the many, pull the few

No large feed is purely one or the other, because the follower graph has both shapes in it at once:
millions of ordinary accounts with a few hundred followers, and a few thousand celebrities with
millions. Push is perfect for the first group and ruinous for the second; pull is the reverse. So the
real design is a **hybrid**: pick per poster. If an account's follower count is below a threshold, push
its posts into follower feeds as normal. If it is above the threshold, do not push at all -- leave the
post in the author's outbox and let the (relatively few) readers who open the celebrity's content pull
it in and merge it with their pushed feed.

The threshold is a tuning knob, not a law; here it is a hundred. Walk the two accounts, decide push or
pull by follower count, and under push capture each feed write so you can measure the write load the
split removed:

```console runnable
$ : > /tmp/evidence.jsonl
$ T=100
$ for u in alice celeb; do \
    n=$(docker exec app redis-cli -h store SCARD followers:$u); \
    if [ "$n" -ge "$T" ]; then \
      cap decision outcome="${u}_pull"; \
    else \
      cap decision outcome="${u}_push"; \
      for f in $(docker exec app redis-cli -h store SMEMBERS followers:$u); do \
        docker exec app redis-cli -h store LPUSH "feed:$f" "$u:hybrid" >/dev/null; \
        cap hwrite poster="$u"; \
      done; \
    fi; \
  done
$ assert-evidence decision --where outcome=celeb_pull --count 1
assert-evidence ok: event=decision where=outcome=celeb_pull matches=1
$ assert-evidence decision --where outcome=alice_push --count 1
assert-evidence ok: event=decision where=outcome=alice_push matches=1
$ assert-evidence hwrite --count 5
assert-evidence ok: event=hwrite matches=5
```

The celebrity was pulled, so its post cost zero feed writes instead of three hundred; Alice was pushed,
costing five. The hybrid's total write work is five, down from three hundred and five, and every one of
those removed writes was a write the push-everything design would have done for one post by one
account. Scale that to a real graph and the handful of celebrities you divert to pull are the accounts
that would otherwise generate the overwhelming majority of all fan-out writes in the system. The split
is the difference between a feed that survives a celebrity posting and one that does not.

## The practice: measure both fan-outs and the hybrid

```task
id: xnf-fanout-and-hybrid
title: "Fan a post out by write, then prove the hybrid removes the celebrity's writes"
goal: |
  The setup has built a docker network `feed` with a Redis `store` and a client `app`, and a follower
  graph with two accounts: `celeb` has 300 followers (`f0`..`f299`) and `alice` has 5 (`a0`..`a4`),
  with `followers:<u>` and `following:<u>` sets both populated. The evidence file is truncated.

  Do two things and capture evidence for each.

  1. Fan-out on write. For a post by `alice` and a post by `celeb`, read the poster's follower set and
     do one `LPUSH feed:<follower> <post>` per follower. Capture the event `fanout` with field
     `poster=<u>` once per feed write. The invariant is that the number of feed writes a post does
     equals the poster's follower count: 5 for alice, 300 for celeb.

  2. The hybrid, with a threshold of 100 followers. For each of `alice` and `celeb`, read the follower
     count. If it is 100 or more, do not push -- capture `decision outcome=<u>_pull`. Otherwise push
     every follower as above and capture `decision outcome=<u>_push` plus one `hwrite poster=<u>` per
     feed write. The invariant is that celeb is pulled, alice is pushed, and the total hybrid feed
     writes are 5 -- the 300 the celebrity would have cost are gone. (Encode the poster and the mode in
     one `outcome` field, because `assert-evidence --where` matches a single field.)

  Capture each write with `cap` so the checks assert stable counts, not a live re-count.
folder: /home/learner/lab/feed/fanout
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f store app >/dev/null 2>&1 || true
  docker network rm feed >/dev/null 2>&1 || true
  docker network create feed >/dev/null
  docker run -d --name store --network feed redis:7-alpine >/dev/null
  docker run -d --name app --network feed redis:7-alpine tail -f /dev/null >/dev/null
  mkdir -p /home/learner/lab/feed/fanout
  wait-for --timeout 30 -- docker exec app redis-cli -h store PING
  docker exec app redis-cli -h store FLUSHALL >/dev/null
  docker exec app sh -c 'for i in $(seq 0 299); do echo "SADD followers:celeb f$i"; echo "SADD following:f$i celeb"; done | redis-cli -h store' >/dev/null
  docker exec app sh -c 'for i in $(seq 0 4); do echo "SADD followers:alice a$i"; echo "SADD following:a$i alice"; done | redis-cli -h store' >/dev/null
hints:
  - "SMEMBERS followers:$u lists the followers to push to; loop over it and LPUSH feed:$f for each."
  - "cap fanout poster=\"$u\" once inside the loop records one event per feed write; assert-evidence fanout --where poster=celeb --count 300 is the write-amplification invariant."
  - "For the hybrid, n=$(docker exec app redis-cli -h store SCARD followers:$u); then if [ \"$n\" -ge 100 ]; cap decision outcome=\"${u}_pull\" and push nothing."
  - "assert-evidence hwrite --count 5 proves the hybrid did only alice's writes -- the celebrity's 300 were skipped."
checks:
  - name: "alice's post did 5 feed writes"
    run: assert-evidence fanout --where poster=alice --count 5 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "celeb's post did 300 feed writes -- write amplification by follower count"
    run: assert-evidence fanout --where poster=celeb --count 300 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the hybrid pulled celeb and pushed alice"
    run: assert-evidence decision --where outcome=celeb_pull --count 1 >/dev/null && assert-evidence decision --where outcome=alice_push --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the hybrid did only 5 feed writes -- the celebrity's 300 are gone"
    run: assert-evidence hwrite --count 5 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  : > /tmp/evidence.jsonl
  for u in alice celeb; do
    for f in $(docker exec app redis-cli -h store SMEMBERS followers:$u); do
      docker exec app redis-cli -h store LPUSH "feed:$f" "$u:p1" >/dev/null
      cap fanout poster="$u"
    done
  done
  assert-evidence fanout --where poster=alice --count 5 >/dev/null
  assert-evidence fanout --where poster=celeb --count 300 >/dev/null
  T=100
  for u in alice celeb; do
    n=$(docker exec app redis-cli -h store SCARD followers:$u)
    if [ "$n" -ge "$T" ]; then
      cap decision outcome="${u}_pull"
    else
      cap decision outcome="${u}_push"
      for f in $(docker exec app redis-cli -h store SMEMBERS followers:$u); do
        docker exec app redis-cli -h store LPUSH "feed:$f" "$u:hybrid" >/dev/null
        cap hwrite poster="$u"
      done
    fi
  done
```

Clean up:

```console runnable
$ docker rm -f store app
store
app
$ docker network rm feed
feed
```

You built both fan-outs and measured their cost instead of debating it. Push does a feed write per
follower, so a popular account's single post is a write storm; pull does one write and makes the reader
pay to gather. The hybrid takes the cheap half of each: push the ordinary accounts whose reads you want
free, pull the few whose follower counts would wreck the write path. The next lesson builds the other
piece of a feed product -- the typeahead that completes a query as you type -- and measures its two
index structures the same way: by the numbers, not by the diagram.

```quiz
id: nf-push-cost
question: "Under fan-out on write, an account with 10 million followers makes one post. What work does that single post do, and what does it buy?"
options:
  - text: "10 million feed writes -- one per follower -- which buys every follower an O(1) read, since each feed is already a precomputed list"
    correct: true
  - text: "One write to the author's outbox, which every follower reads lazily on their next visit"
    correct: false
  - text: "10 million reads of the follower set, but only one write, because the post is shared by reference"
    correct: false
  - text: "No writes until a follower actually opens the app, at which point the post is copied to them"
    correct: false
explain: "Push delivers the post by copying it into each follower's feed at post time, so the write count equals the follower count -- 10 million writes for one post. That is the write amplification that makes push dangerous for popular accounts. What it buys is the cheapest possible read: the follower's feed is already a single list, so reading it is one LRANGE regardless of how many accounts they follow. Push trades expensive writes for trivial reads, which is the right trade only when the poster's following is modest."
```

```quiz
id: nf-pull-cost
question: "Under fan-out on read, what is the cost of a post and the cost of a read?"
options:
  - text: "A post is one write to the author's outbox; a read costs one outbox lookup per account the reader follows, merged at request time"
    correct: true
  - text: "A post costs one write per follower; a read is a single list lookup"
    correct: false
  - text: "Both a post and a read are O(1), because the outbox is shared across all readers"
    correct: false
  - text: "A post is free and a read is free; pull avoids both costs by caching the merged feed"
    correct: false
explain: "Pull does no fan-out at post time -- the post is a single write to the author's own outbox, independent of follower count, which is exactly why it suits a celebrity. The cost moves to the reader: opening the app gathers the recent posts of every followed account and merges them, so a read does one outbox lookup per followed account. Pull trades expensive reads for trivial writes, the mirror image of push, and it wins precisely where push loses -- accounts with enormous followings."
```

```quiz
id: nf-hybrid
question: "Why does a large feed push ordinary accounts but pull the few accounts with enormous followings, rather than choosing one strategy for everyone?"
options:
  - text: "The graph has both shapes at once: push gives ordinary accounts' many readers free reads at low write cost, while pulling the few celebrities keeps one post from becoming millions of writes -- each strategy is applied where its cost is cheap"
    correct: true
  - text: "The hybrid is only for saving memory; either pure strategy would perform just as well"
    correct: false
  - text: "Pulling celebrities is faster to read than pushing them, so the hybrid optimizes read latency for popular posts"
    correct: false
  - text: "Pushing is deprecated, and the hybrid is a migration step toward making everything pull"
    correct: false
explain: "An account with a few hundred followers is cheap to push and read-heavy, so push makes its readers' feeds free for a trivial write cost. An account with millions of followers would turn one post into millions of writes under push, so it is left in its outbox and pulled by the comparatively few readers viewing it right now. Applying each strategy to the shape it fits removes the write storm that push-everything would suffer whenever a celebrity posts, which is where almost all the fan-out writes in a pure-push system would come from."
```

```mistakes
- mistake: "Choosing fan-out on write for everyone because reads must be fast"
  fix: "Push makes a post cost one write per follower, so a single account with millions of followers produces millions of writes per post -- a storm that can take the write path down. Measure the follower distribution first: push the long tail of ordinary accounts and pull the few with enormous followings, so no one post becomes a flood."
- mistake: "Treating push and pull as a correctness choice"
  fix: "Both produce the same feed; they differ only in where the cost lands -- push makes the post expensive and the read free, pull the reverse. Pick by the load shape: read-heavy with modest followings favors push, write-light with huge followings favors pull. It is a cost placement decision, not a right-or-wrong one."
- mistake: "Claiming push helps reads without stating the write cost it incurs"
  fix: "A feed design is two numbers, not one. Push's O(1) read is bought with write amplification equal to the follower count; pull's O(1) write is bought with read amplification equal to the following count. Quote both, and measure them on your graph, because which one dominates depends entirely on your follower distribution."
- mistake: "Counting fan-out work live inside the grading check"
  fix: "Whether a given write landed depends on the store being up at that instant, so a live re-count races the system. Capture each feed write to evidence with cap as it happens, then assert the stable invariant -- writes per post equal follower count -- over the record with assert-evidence."
```
