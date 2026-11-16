---
id: rebalancing-without-downtime
title: "Rebalancing without downtime"
summary: "The routing tier made moving a shard look like a one-line map edit, but that only moved the pointer. This lesson moves the data under it while the shard keeps serving, and proves not one request was dropped. The protocol is an ordering discipline: copy the state to the new node first, keep the old node serving the whole time, dual-write any change that arrives during the copy, and flip the routing map last and atomically. You run a continuous reader against a shard through its move, capture every read's outcome, and assert that zero reads failed and that a write arriving mid-move survived."
minutes: 34
objectives:
  - "Move a partition's data from one node to another while the partition keeps serving reads"
  - "Order the move so no read is dropped: transfer state first, keep the old node serving, flip the map last and atomically"
  - "Dual-write a change that arrives during the copy window so it is not lost at cutover"
  - "Explain what the atomic map swap guarantees and why flipping before the copy completes drops requests"
  - "Prove no request was dropped by capturing every read's outcome and asserting zero failures on the evidence"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Sharding, Rebalancing and Request Routing (Chapter 7)"
    url: https://dataintensive.net/
resources:
  - title: "Vitess -- MoveTables and Reshard, moving data while serving"
    url: https://vitess.io/docs/
    kind: docs
  - title: "Apache ZooKeeper -- the authoritative map a live cutover flips"
    url: https://zookeeper.apache.org/doc/current/zookeeperOver.html
    kind: docs
---

The last lesson moved a shard by rewriting one line of the routing map, and the key immediately routed
to a new node. That was a trick and a lie by omission: the new node did not have the data. We only
proved that the *pointer* moved. Rebalancing for real means the shard's *bytes* move from one node to
another -- gigabytes, maybe -- and the uncomfortable constraint is that the shard cannot stop serving
while they do. Users do not accept "this slice of the keyspace is down for twenty minutes while we
copy it." A rebalance that takes the shard offline is not a rebalance you can run on a Tuesday
afternoon; it is an outage you schedule. The goal of this lesson is to move the data with the shard
fully live, and to be able to *prove* afterwards that nothing was dropped.

## The hazard is ordering

Everything turns on the order of two events: *copying the data to the new node* and *flipping the map
to point at it*. There are two orders and only one is safe.

Flip first, then copy, and you have an outage: the instant you point the map at the new node, requests
go there, and it is empty. Every read misses and every write lands on a node that is not where the
data will end up. That is the obvious disaster.

Copy first, then flip, and the window is safe: while the copy runs, the map still points at the old
node, which has all the data and keeps serving normally. The new node fills up in the background with
nobody reading from it yet. Only when the copy is complete do you flip the map, and now the new node
has everything the old one had, so the first request it sees is a hit.

```mermaid
sequenceDiagram
  participant R as Reader (continuous)
  participant M as Routing map
  participant Old as Old owner (p0)
  participant New as New owner (p2)
  Note over M: map: s3 -> p0
  R->>Old: read (served by old)
  Note over New: state transfer: copy shard s3 from p0
  R->>Old: read (still served by old, copy in progress)
  Note over M: atomic swap: s3 -> p2
  R->>New: read (served by new, which now has the data)
```

The move has a clean set of states, and the shard is *serving in every one of them* -- it is never
dark:

```mermaid
stateDiagram-v2
  [*] --> OnOld: served by old owner
  OnOld --> Copying: start state transfer
  Copying --> Copying: old still serves every read
  Copying --> Flipped: copy complete, atomic map swap
  Flipped --> OnNew: served by new owner
  OnNew --> [*]
```

## Two things make the window safe

**The copy comes first, the flip comes last.** That is the ordering above, and it is what guarantees a
read is always served by a node that has the data -- old before the flip, new after.

**The flip is atomic.** From the routing tier lesson: you swap the whole map by renaming a complete new
file over the old one, never by editing in place. A read evaluates the map at one instant and gets
either `s3 -> p0` or `s3 -> p2`, never a torn half-line. If the flip were not atomic, there would be a
sliver of time where a read could resolve to nothing, and that sliver is a dropped request. The whole
no-downtime claim rests on the map swap being a single indivisible step.

## The write that arrives mid-move

Reads are the easy half, because reading from the old node during the copy is harmless. Writes are the
trap. Suppose the copy has already streamed a key across, and then a client updates that key. The
update lands on the old node -- the map still points there -- but the copy already passed that key, so
the new node will never see it. At the flip, the update vanishes. The shard served every request, yet
it silently lost a write.

The fix is **dual-writing** during the copy window. While a shard is being moved, every write to it is
applied to *both* the old owner and the new owner. Reads still come from the old owner until the flip,
so dual-writing does not change what anyone reads; it just makes sure the new node's copy stays current
with changes the bulk copy may have already passed. When the flip happens, the new node is not merely a
stale snapshot -- it is caught up. This is why a live rebalance is more than `scp`: it is a bulk copy
plus a change stream, and the routing tier is the natural place to fan the writes out to both nodes for
the duration of the move. Vitess does exactly this in MoveTables: it copies the existing rows, then
tails the binlog to keep the target current, and only cuts over when the target has caught up.

## Set up a shard worth moving

Reuse the routing tier: three nodes serving files by key, a `router` holding the map and a per-key
forwarding script. The move will take shard `s3` from `p0` to `p2`. One key in `s3` is seeded on `p0`
with the value `hello`; that is the key the reader will hammer throughout the move.

```console runnable
$ docker network create shards
0b65c17334d666b8dc5d5ca2ff3b86e5b0f734dd87b91ba0f222e5f9459749ea
$ for i in 0 1 2; do \
    docker run -d --name p$i --network shards -w /www alpine:3.21 \
      sh -c "echo p$i > /www/ping && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www"; \
  done
eafd4ef5470c22629a89f0e11f50a9b1f19f546a9a205e275b51cc44faa8990d
c7201cb8e42f9f1cce01ce13a0093167170a179e828b7f8ced15068eb7199028
a30d99b21d88b202a1895645038b3ff315c15ccd4b4e381877bd6724ec900375
$ docker run -d --name router --network shards alpine:3.21 tail -f /dev/null
541373aea6f8f5bb02440f8156957477caf8b5afe70f8c1c0bd341afb1913fde
$ docker exec router sh -c 'printf "%s\n" "s0 p0" "s1 p1" "s2 p2" "s3 p0" "s4 p1" "s5 p2" > /etc/route.map'
$ docker exec router sh -c 'echo az0iJDEiCnM9JCgoICQocHJpbnRmICclcycgIiRrIiB8IGNrc3VtIHwgY3V0IC1kJyAnIC1mMSkgJSA2ICkpCnA9JChncmVwICJecyRzICIgL2V0Yy9yb3V0ZS5tYXAgfCBjdXQgLWQnICcgLWYyKQp3Z2V0IC1xIC1PLSAiaHR0cDovLyRwLyRrIgo= | base64 -d > /route.sh'
$ wait-for "docker exec router wget -q -T 2 -O- http://p0/ping" --timeout 30
```

The per-key script forwards `GET /<key>` to whichever node the map says owns the key's shard, so
`sh /route.sh <key>` reads a key through the tier.

```console runnable
$ MK=$(docker exec router sh -c 'i=0; while :; do s=$(( $(printf "k%s" "$i" | cksum | cut -d" " -f1) % 6 )); [ "$s" -eq 3 ] && { echo "k$i"; break; }; i=$((i+1)); done')
$ docker exec p0 sh -c "echo hello > /www/$MK"
$ docker exec router sh /route.sh "$MK"
hello
```

## Run the move with a reader watching

Start a reader that fetches the moving key again and again, recording each outcome, and perform the
move underneath it: copy the key to `p2`, flip the map atomically. Because the copy finishes before the
flip and the old node serves the whole time, every read is a hit.

```console runnable
$ ( i=0; while [ $i -lt 20 ]; do \
      r=$(docker exec router sh /route.sh "$MK" 2>/dev/null); \
      [ "$r" = "hello" ] && cap req ok=1 || cap req ok=0; \
      i=$((i+1)); \
    done ) &
[1] 38147
$ docker exec p0 cat /www/"$MK" | docker exec -i p2 sh -c "cat > /www/$MK"
$ docker exec router sh -c "sed 's/^s3 .*/s3 p2/' /etc/route.map > /etc/route.map.new && mv /etc/route.map.new /etc/route.map"
$ wait
[1]+  Done                       ( i=0; while [ $i -lt 20 ]; do
    r=$(docker exec router sh /route.sh "$MK" 2> /dev/null); [ "$r" = "hello" ] && cap req ok=1 || cap req ok=0; i=$((i+1));
done )
```

Now assert the invariant on the captured evidence, not on a live read: no read recorded a failure, and
reads did happen across the move.

```console runnable
$ assert-evidence req --where ok=0 --count 0
assert-evidence ok: event=req where=ok=0 matches=0
$ assert-evidence req --where ok=1 --min 10
assert-evidence ok: event=req where=ok=1 matches=20
```

```console runnable
$ docker rm -f p0 p1 p2 router
p0
p1
p2
router
$ docker network rm shards
shards
```

## Prove it, including the mid-move write

The practice task runs the whole move and makes you handle the write trap as well as the read path. A
second key in shard `s3` stands in for a write that arrives while the copy is in flight: you dual-write
it to both owners, and after the cutover you confirm the new owner has it. The reader proves no read
was dropped; the dual-write proves no write was lost.

```task
id: rebalance-no-drops
title: "Move a shard live, drop nothing"
goal: |
  The setup has built a network `shards`, three nodes `p0`, `p1`, `p2` serving files by key, and a
  `router` with `/etc/route.map` (six shards, `s3` on `p0`) and the per-key script `/route.sh`
  (`sh /route.sh <key>` reads a key through the tier). The moving key is in `/tmp/movekey`, already
  seeded on `p0` with value `hello`. A second shard-`s3` key is in `/tmp/writekey` and is not stored
  anywhere yet -- it stands for a write that arrives during the move.

  Move shard `s3` from `p0` to `p2` with the shard serving the whole time, and drop nothing:

  1. Start a reader loop that fetches the moving key through the router at least 20 times, recording
     each read as event `req` with `ok=1` when it returns `hello` and `ok=0` otherwise.
  2. While that runs, copy the moving key's value from `p0` to `p2` (state transfer).
  3. A write for the second key arrives mid-move with value `world`: apply it to BOTH `p0` and `p2`
     (dual-write), because the bulk copy may have already passed it.
  4. Flip the map for `s3` from `p0` to `p2` atomically -- write a new file and `mv` it over the old
     one. Do this only after the copy is complete.
  5. After the cutover, read the second key through the router and capture event `writedemo` with
     `survived=yes` when it returns `world`, else `survived=no`.

  Assert on the captured evidence, not on a live read.
hints:
  - "Background the reader with `( ... ) &` and `wait` for it after the flip; each read is `r=$(docker exec router sh /route.sh \"$K\" 2>/dev/null)` then `[ \"$r\" = hello ] && cap req ok=1 || cap req ok=0`."
  - "Copy with a pipe: `docker exec p0 cat /www/\"$K\" | docker exec -i p2 sh -c \"cat > /www/$K\"`."
  - "Flip atomically inside the router: `sed 's/^s3 .*/s3 p2/' /etc/route.map > /etc/route.map.new && mv /etc/route.map.new /etc/route.map` -- never edit in place, or a read can catch a torn map."
  - "Dual-write the second key to both owners before the flip: `echo world > /www/$K2` on `p0` and on `p2`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f p0 p1 p2 router >/dev/null 2>&1
  docker network rm shards >/dev/null 2>&1
  docker network create shards >/dev/null
  for i in 0 1 2; do
    docker run -d --name p$i --network shards -w /www alpine:3.21 \
      sh -c "echo p$i > /www/ping && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www" >/dev/null
  done
  docker run -d --name router --network shards alpine:3.21 tail -f /dev/null >/dev/null
  docker exec router sh -c 'printf "%s\n" "s0 p0" "s1 p1" "s2 p2" "s3 p0" "s4 p1" "s5 p2" > /etc/route.map'
  docker exec router sh -c 'echo az0iJDEiCnM9JCgoICQocHJpbnRmICclcycgIiRrIiB8IGNrc3VtIHwgY3V0IC1kJyAnIC1mMSkgJSA2ICkpCnA9JChncmVwICJecyRzICIgL2V0Yy9yb3V0ZS5tYXAgfCBjdXQgLWQnICcgLWYyKQp3Z2V0IC1xIC1PLSAiaHR0cDovLyRwLyRrIgo= | base64 -d > /route.sh'
  wait-for "docker exec router wget -q -T 2 -O- http://p0/ping" --timeout 30
  docker exec router sh -c 'n=0; i=0; while [ $n -lt 2 ]; do s=$(( $(printf "k%s" "$i" | cksum | cut -d" " -f1) % 6 )); if [ "$s" -eq 3 ]; then n=$((n+1)); echo "k$i"; fi; i=$((i+1)); done' > /tmp/s3keys
  sed -n 1p /tmp/s3keys > /tmp/movekey
  sed -n 2p /tmp/s3keys > /tmp/writekey
  docker exec p0 sh -c "echo hello > /www/$(cat /tmp/movekey)"
checks:
  - name: "no read failed during the move"
    run: assert-evidence req --where ok=0 --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "reads were served continuously across the move"
    run: assert-evidence req --where ok=1 --min 20 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the write that arrived mid-move survived the cutover"
    run: assert-evidence writedemo --where survived=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the shard is now owned by the new node"
    run: docker exec router awk '$1=="s3"{print $2}' /etc/route.map
    expect: p2
    within: 15
  - name: "the moving key reads correctly from the new owner"
    run: docker exec router sh /route.sh "$(cat /tmp/movekey)"
    expect: hello
    within: 15
solution: |
  K=$(cat /tmp/movekey)
  K2=$(cat /tmp/writekey)
  ( i=0; while [ $i -lt 30 ]; do
      r=$(docker exec router sh /route.sh "$K" 2>/dev/null)
      if [ "$r" = "hello" ]; then cap req ok=1; else cap req ok=0; fi
      i=$((i+1))
    done ) &
  RPID=$!
  docker exec p0 cat /www/"$K" | docker exec -i p2 sh -c "cat > /www/$K"
  docker exec p0 sh -c "echo world > /www/$K2"
  docker exec p2 sh -c "echo world > /www/$K2"
  docker exec router sh -c "sed 's/^s3 .*/s3 p2/' /etc/route.map > /etc/route.map.new && mv /etc/route.map.new /etc/route.map"
  wait $RPID
  w=$(docker exec router sh /route.sh "$K2" 2>/dev/null)
  if [ "$w" = "world" ]; then cap writedemo key="$K2" survived=yes; else cap writedemo key="$K2" survived=no; fi
  cap cutover key="$K" newowner=p2
```

A live rebalance is an ordering discipline, not a copy command. Transfer the state while the old owner
keeps serving; dual-write every change so the new owner catches up instead of going stale; flip the map
last and in one atomic step so no request ever resolves to an empty node. Get the order wrong -- flip
before the copy -- and you have an outage; skip the dual-write and you have a silent lost write that no
dashboard will show you. Get it right and the shard moves with nobody noticing, which is the only kind
of rebalance you can run while customers are awake. The evidence is the proof: zero `ok=0` reads across
the whole move.

```quiz
id: rwd-ordering
question: "During a live shard move, why must you copy the data to the new node before flipping the routing map, and never the other way round?"
options:
  - text: "Until the flip the map still points at the old node, which has all the data and keeps serving; the new node fills up unread in the background, so reads are always served by a node that has the data. Flipping first sends every request to an empty node"
    correct: true
  - text: "Copying first is faster because the new node can accept writes during the copy"
    correct: false
  - text: "The order does not matter as long as the flip is atomic"
    correct: false
  - text: "Flipping first is correct; it reserves the new node so the copy has somewhere to land"
    correct: false
explain: "The two events are copy and flip, and only copy-then-flip keeps a node-with-the-data in the request path at every instant. While the copy runs, the map still routes to the old owner, which serves normally; the new owner is filling up with nobody reading it. The flip happens only once the new owner has everything, so its first request is a hit. Flip-first points live traffic at an empty node -- an outage -- which is exactly the mistake the ordering discipline exists to prevent."
```

```quiz
id: rwd-atomic
question: "The cutover flips the map by writing a new file and renaming it over the old one. What would go wrong if it edited the map file in place instead?"
options:
  - text: "A read evaluating the map during the edit could catch a torn or empty map and resolve to no node -- a dropped request. The atomic rename guarantees every read sees either the whole old map or the whole new map"
    correct: true
  - text: "Nothing: in-place edits are also atomic on modern filesystems"
    correct: false
  - text: "The file's inode would change and the router would need restarting"
    correct: false
  - text: "In-place editing is slower, so the shard would be unavailable for longer"
    correct: false
explain: "Routers read the map on every request, so the map must be consistent at every instant. An in-place edit -- truncate then write -- has a window where a reader sees a partial or empty file and resolves the shard to nothing, which is a dropped request even though both nodes are healthy. Renaming a complete new file over the old one swaps the whole map in one indivisible step. The entire no-downtime guarantee rests on that swap being atomic."
```

```quiz
id: rwd-dualwrite
question: "The bulk copy has already streamed a key to the new node when a client updates that key. The update lands on the old node (the map still points there). Without dual-writing, what happens at cutover, and what is the fix?"
options:
  - text: "The update is lost: the copy already passed that key, so the new node never sees it, and at the flip the shard silently drops a write it acknowledged. The fix is to apply every write during the move to both the old and new owner"
    correct: true
  - text: "Nothing is lost, because the copy runs again at cutover and picks up the change"
    correct: false
  - text: "The read path breaks, because the old and new nodes now disagree on that key's value"
    correct: false
  - text: "The update is rejected, because a shard being moved is read-only"
    correct: false
explain: "A one-shot bulk copy is a snapshot; a change to an already-copied key after the snapshot never reaches the target, so the flip loses it -- a silent lost write while every read still succeeds. Dual-writing closes the gap: during the move the routing tier applies each write to both owners, so the target stays caught up with changes the bulk copy missed. That is why a live rebalance is a bulk copy plus a change stream -- the same shape as Vitess MoveTables copying rows and then tailing the binlog until the target catches up."
```
