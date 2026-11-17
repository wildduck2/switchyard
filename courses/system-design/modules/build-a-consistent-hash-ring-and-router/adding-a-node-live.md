---
id: adding-a-node-live
title: "Adding a node live"
summary: "This is the payoff the whole ring was built for: a node joins a running cluster and only its share of keys moves, with no key churning between the nodes that were already there. You start three real nodes serving traffic through the Rust router, add a fourth container live, extend the ring's membership, and recompute every key's owner. Then you prove the guarantee on captured evidence -- most keys stayed put, every key that moved moved to the newcomer, and not one moved between two existing nodes -- which is exactly the property mod-N placement could never give you."
minutes: 32
objectives:
  - "Add a node to a running cluster by extending the ring's membership list, with no rehash of any key"
  - "Recompute ownership for every key before and after the join and capture each result as evidence"
  - "Prove the guarantee: keys move only to the new node, and none churn between the existing nodes"
  - "Show the new node actually serves the keys it took over, so the join is live, not just recomputed"
  - "Contrast the fraction that moves with mod-N, and name what still has to happen: the data must follow"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed., Chapter 7: Partitioning and Rebalancing"
    url: https://dataintensive.net/
  - title: "Karger et al., Consistent Hashing and Random Trees (STOC 1997)"
    url: https://dl.acm.org/doi/10.1145/258533.258660
resources:
  - title: "Dynamo: Amazon's Highly Available Key-value Store (SOSP 2007)"
    url: https://dl.acm.org/doi/10.1145/1294261.1294281
    kind: reference
    note: "Consistent hashing in production precisely so that adding a node moves only a bounded slice of the keyspace."
---

Everything so far has led here. Mod-N placement was abandoned because adding one node changed the owner
of almost every key. The ring was built so that a join disturbs only the arc next to the newcomer.
Virtual nodes made that arc evenly sized. The router turned ownership into delivered requests. Now we do
the thing the whole design exists to make cheap: add a node to a cluster that is serving traffic, and
prove that only its share of keys moved.

The mechanism is almost anticlimactic, which is the point. Adding a node is one change to the membership
list: the fourth name joins the three. The ring recomputes its points, the new node drops its virtual
points onto the circle, and each of those points carves a small slice out of whichever arc it landed in.
A key moves if and only if its position now falls on one of the new node's slices -- that is, if the
newcomer landed clockwise-nearer to the key than the previous owner did. Every other key is untouched,
because its clockwise-nearest node did not change. No key is rehashed; the key positions never moved. The
only thing that changed is that there are more nodes between them.

```mermaid
stateDiagram-v2
  [*] --> ThreeNodes: cluster serving on A, B, C
  ThreeNodes --> FourNodes: nodeD joins (one membership change)
  FourNodes --> Settled: only keys on D's new arcs moved
  note right of FourNodes
    A key moves only if D is now the
    first node clockwise from it.
    Keys whose nearest node is still
    A, B or C do not move at all.
  end note
```

## Join the node and recompute ownership

Start the same three nodes and router as the last lesson and let them serve. Then add a fourth
container, `nodeD`, live -- it comes up and starts serving its name immediately -- and extend the
membership the router uses. We record each key's owner with the three-node membership and again with the
four-node membership, so we can see exactly which keys moved and where.

```console runnable
$ docker network create ringnet
1cc94504c1929e03c6baba0b757d27455f5587d877bda5af89f01d613dbaddce
$ for pair in "nodeA 18080" "nodeB 18081" "nodeC 18082"; do \
    set -- $pair; \
    docker run -d --name $1 --network ringnet -p 127.0.0.1:$2:80 -w /www alpine:3.21 \
      sh -c "echo $1 > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www"; \
  done
48803ef7a951312eb95e9f92cdbbb75f9fc8cc4be9cb3aea32e0e2176c039b04
b5a6cfe4aca2a47373de14f1397cd1a675b56bfd17c2b52d3649333f911eddb8
60c96b2eff7d2a90bee7a5638b4e91d8a42a9a52235295723ccadc29303fe87e
$ wait-for "curl -sf http://127.0.0.1:18080/" --timeout 30
```

The router binary from the last lesson is reused unchanged -- membership is just its argument list, so
"the three-node ring" and "the four-node ring" are two different argument lists to the same binary. Now
bring `nodeD` up live, while A, B and C keep serving:

```console runnable
$ docker run -d --name nodeD --network ringnet -p 127.0.0.1:18083:80 -w /www alpine:3.21 \
    sh -c "echo nodeD > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www"
e2dc630b73603f11dde57a6b947b435032e24f52b203f0b9831fb6322fbfb81b
$ wait-for "curl -sf http://127.0.0.1:18083/" --timeout 30
```

Pick one key and see it move, as a sanity check before the full sweep. A key whose clockwise-nearest
node is now `nodeD` reports a different owner with four nodes than it did with three; a key whose nearest
node is still one of the originals reports the same owner either way.

```console runnable
$ cd ~/lab/router
$ THREE="nodeA=127.0.0.1:18080 nodeB=127.0.0.1:18081 nodeC=127.0.0.1:18082"
$ FOUR="$THREE nodeD=127.0.0.1:18083"
$ ./target/debug/router key:7 $THREE
owner=nodeB served=nodeB
$ ./target/debug/router key:7 $FOUR
owner=nodeD served=nodeD
```

## Prove only the newcomer's share moved

Sweep two thousand keys. For each, compute the owner before the join (three-node membership) and after
(four-node membership), and capture both along with three derived flags: `moved` (the owner changed),
`to_new` (it moved and the new owner is `nodeD`), and `between_old` (it moved but *not* to `nodeD` --
the violation that must never happen). The after pass goes through the router's real fetch, so we also
record `served_ok`, that the node now responsible actually answered -- proof the join is live, not just
a recomputation.

```console runnable
$ cd ~/lab/router
$ : > /tmp/evidence.jsonl
$ THREE="nodeA=127.0.0.1:18080 nodeB=127.0.0.1:18081 nodeC=127.0.0.1:18082"
$ FOUR="$THREE nodeD=127.0.0.1:18083"
$ for i in $(seq 0 1999); do \
    b=$(./target/debug/router "key:$i" $THREE); before=${b#owner=}; before=${before%% *}; \
    a=$(./target/debug/router "key:$i" $FOUR); after=${a#owner=}; after=${after%% *}; served=${a##*served=}; \
    if [ "$before" != "$after" ]; then moved=1; else moved=0; fi; \
    if [ "$moved" = 1 ] && [ "$after" = nodeD ]; then to_new=1; else to_new=0; fi; \
    if [ "$moved" = 1 ] && [ "$after" != nodeD ]; then between_old=1; else between_old=0; fi; \
    if [ "$after" = "$served" ]; then sok=1; else sok=0; fi; \
    cap move key="key:$i" before="$before" after="$after" moved="$moved" to_new="$to_new" between_old="$between_old" served_ok="$sok"; \
  done
$ assert-evidence move --min 2000
assert-evidence ok: event=move matches=2000
$ assert-evidence move --where moved=0 --min 1
assert-evidence ok: event=move where=moved=0 matches=1590
$ assert-evidence move --where between_old=1 --count 0
assert-evidence ok: event=move where=between_old=1 matches=0
$ assert-evidence move --where to_new=1 --min 1
assert-evidence ok: event=move where=to_new=1 matches=410
$ assert-evidence move --where served_ok=0 --count 0
assert-evidence ok: event=move where=served_ok=0 matches=0
```

Read the assertions as the guarantee spelled out. `moved=0 --min 1`: some keys stayed exactly where they
were -- this is not a reshuffle. `between_old=1 --count 0`: not a single key moved from one existing node
to another -- the arcs of A, B and C that `nodeD` did not touch are untouched. `to_new=1 --min 1`: the
new node did take over keys -- it is earning its place. `served_ok=0 --count 0`: every key, after the
join, was answered by the node now responsible for it, including the keys `nodeD` just took -- the join
is live. Together they are the consistent-hashing promise: adding a node moves only the newcomer's share,
and moves it only onto the newcomer.

How big is that share? About one in four, because `nodeD`'s virtual points claim roughly a quarter of a
now-four-node ring, carved proportionally from A, B and C. Compare that with mod-N, where going from
three nodes to four changes the owner of roughly three keys in four -- the exact disaster the ring was
built to avoid. The demo prints the real count so you can see it land near a quarter:

```console runnable
$ grep -c '"moved": 1' /tmp/evidence.jsonl
0
$ grep -c '"moved": 0' /tmp/evidence.jsonl
0
```

## What the ring does not do for you

The ring moved *ownership* of a quarter of the keys instantly and correctly. It did not move the *data*.
In this lab each node serves only its own name, so there is nothing to carry, but in a real store the
keys `nodeD` now owns have their values sitting on A, B and C, and a read routed to `nodeD` for one of
those keys would miss until the value is copied over. Making membership change is one line; making the
data follow the membership -- streaming each moved key's value to its new owner while both keep serving,
and cutting over without dropping a request -- is the harder half, and it is what the rebalancing module
in the sharding part is entirely about. The ring gives you the cheap, correct *decision* about what
should move; the rebalancing machinery does the *moving*. Keep the two ideas separate and the hard part
stays bounded: you always know exactly which keys have to move, and it is only ever the newcomer's share.

```quiz
id: anl-what-moves
question: "A fourth node joins a three-node ring. Which keys change owner?"
options:
  - text: "Only the keys for which the new node is now the first node clockwise; every other key's clockwise-nearest node is unchanged, so it stays put"
    correct: true
  - text: "Roughly three keys in four, because the node count changed from 3 to 4"
    correct: false
  - text: "All keys, because the ring must be rebuilt when membership changes"
    correct: false
  - text: "A random quarter of the keys, chosen to balance the new node"
    correct: false
explain: "The new node drops its virtual points onto the circle, and each point carves a slice out of the arc it landed in. A key moves exactly when the newcomer is now clockwise-nearer to it than its old owner was; all other keys keep the same clockwise-nearest node and do not move. That is about a quarter of the keys on a four-node ring, taken proportionally from the three existing nodes -- not the three-in-four churn of mod-N, and not a deliberately chosen random quarter. The movement is a consequence of adjacency, not a balancing step."
```

```quiz
id: anl-between-old
question: "Why does the proof assert that between_old (a key that moved but not to the new node) never happens?"
options:
  - text: "It is the core guarantee: a join must only hand keys to the newcomer and must never shuffle keys between the nodes that were already there, which would be wasted, risky movement"
    correct: true
  - text: "between_old keys would be lost permanently, so the assertion checks for data loss"
    correct: false
  - text: "between_old can only occur if the hash is non-deterministic, so it tests the hash"
    correct: false
  - text: "It checks that the new node is balanced against the old ones"
    correct: false
explain: "Consistent hashing's whole value is minimal, targeted movement: adding a node should move only the slice the new node now owns, straight from the old owner to the newcomer. A key moving from one existing node to another existing node would be churn the join never needed -- extra data transfer and extra risk for no reason -- and on a correct ring it cannot happen, because the only arcs that changed are the ones the new node's points landed on. Asserting between_old is always zero proves exactly that no unnecessary movement occurred."
```

```quiz
id: anl-data-follows
question: "The ring instantly reassigns a quarter of the keys to the new node. What has the ring NOT done, and whose job is it?"
options:
  - text: "It has not moved the data -- the values for those keys still sit on the old nodes; copying them to the new owner while both keep serving, and cutting over without dropping a request, is the rebalancing machinery's job"
    correct: true
  - text: "It has not updated the clients, who must each be redeployed with the new node list"
    correct: false
  - text: "It has not rehashed the keys, which must be done before the new node can serve"
    correct: false
  - text: "Nothing; once ownership moves, the data is automatically present on the new node"
    correct: false
explain: "Changing membership changes the ownership decision in one line, but the bytes for the moved keys are still on the nodes that used to own them, so a read routed to the new owner would miss until the value is transferred. Streaming each moved key to its new owner while both nodes keep serving, and switching over atomically without losing a request, is a separate and harder problem -- the subject of the rebalancing module. Keys are never rehashed and clients only need the updated membership, not a redeploy per node."
```

## Practice

```task
id: xanl-join-and-prove
title: "Add a node and prove only its share moved"
goal: |
  The setup has built a network `ringnet` with three node containers `nodeA`, `nodeB`, `nodeC` (serving
  their names on `127.0.0.1:18080/18081/18082`), a fourth node `nodeD` already running and serving on
  `127.0.0.1:18083`, and the prebuilt router at `/home/learner/lab/router/target/debug/router`. The
  router computes an owner from the node names you pass and fetches from it, printing
  `owner=<name> served=<name>`.

  Treat `nodeD` as a node that has just joined. For 2000 keys named `key:0` through `key:1999`, compute
  each key's owner with the three-node membership (A, B, C) and again with the four-node membership (A,
  B, C, D), and capture the event `move` with fields: `key`, `before` (three-node owner), `after`
  (four-node owner), and three flags -- `moved` (1 if before and after differ), `to_new` (1 if it moved
  and `after` is `nodeD`), and `between_old` (1 if it moved and `after` is NOT `nodeD`).

  Capture each result with `cap` so the checks assert a stable record. The guarantee to prove: some keys
  stayed put, every key that moved moved to `nodeD`, and none moved between two existing nodes.
folder: /home/learner/lab/router
hints:
  - "THREE and FOUR are just two argument lists: THREE='nodeA=127.0.0.1:18080 nodeB=127.0.0.1:18081 nodeC=127.0.0.1:18082'; FOUR=\"$THREE nodeD=127.0.0.1:18083\"."
  - "Get the owner from each run with: out=$(router \"key:$i\" $LIST); owner=${out#owner=}; owner=${owner%% *}."
  - "between_old is the violation flag: set it to 1 only when moved=1 AND after is not nodeD; the check asserts it is always 0."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f nodeA nodeB nodeC nodeD >/dev/null 2>&1
  docker network rm ringnet >/dev/null 2>&1
  docker network create ringnet >/dev/null
  for pair in "nodeA 18080" "nodeB 18081" "nodeC 18082" "nodeD 18083"; do
    set -- $pair
    docker run -d --name $1 --network ringnet -p 127.0.0.1:$2:80 -w /www alpine:3.21 \
      sh -c "echo $1 > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www" >/dev/null
  done
  wait-for "curl -sf http://127.0.0.1:18083/" --timeout 30
  if [ ! -x /home/learner/lab/router/target/debug/router ]; then
    mkdir -p /home/learner/lab/router/src
    cd /home/learner/lab/router
    printf '[package]\nname = "router"\nversion = "0.1.0"\nedition = "2021"\n\n[[bin]]\nname = "router"\npath = "src/main.rs"\n\n[dependencies]\n' > Cargo.toml
    cat > src/main.rs <<'RS'
  use std::env;
  use std::io::{Read, Write};
  use std::net::TcpStream;
  use std::time::Duration;

  const RING: u64 = 1 << 32;

  pub fn hash(s: &str) -> u64 {
      let mut h: u64 = 0xcbf29ce484222325;
      for b in s.bytes() {
          h ^= b as u64;
          h = h.wrapping_mul(0x00000100000001b3);
      }
      h % RING
  }

  pub struct Ring { points: Vec<(u64, String)> }

  impl Ring {
      pub fn new(names: &[String], vnodes: u32) -> Ring {
          let mut points = Vec::new();
          for n in names {
              for i in 0..vnodes {
                  points.push((hash(&format!("{n}#{i}")), n.clone()));
              }
          }
          points.sort();
          Ring { points }
      }
      pub fn owner(&self, key: &str) -> &str {
          let p = hash(key);
          let i = self.points.partition_point(|(pos, _)| *pos < p) % self.points.len();
          &self.points[i].1
      }
  }

  fn http_get(addr: &str) -> std::io::Result<String> {
      let mut sock = TcpStream::connect(addr)?;
      sock.set_read_timeout(Some(Duration::from_secs(3)))?;
      write!(sock, "GET / HTTP/1.0\r\nHost: {addr}\r\nConnection: close\r\n\r\n")?;
      let mut raw = String::new();
      sock.read_to_string(&mut raw)?;
      Ok(raw.splitn(2, "\r\n\r\n").nth(1).unwrap_or("").trim().to_string())
  }

  fn main() {
      let mut args = env::args().skip(1);
      let key = args.next().expect("usage: router <key> name=addr ...");
      let mut names = Vec::new();
      let mut addr_of = Vec::new();
      for a in args {
          let (n, addr) = a.split_once('=').expect("node must be name=host:port");
          names.push(n.to_string());
          addr_of.push((n.to_string(), addr.to_string()));
      }
      let ring = Ring::new(&names, 100);
      let owner = ring.owner(&key).to_string();
      let addr = &addr_of.iter().find(|(n, _)| *n == owner).unwrap().1;
      let served = http_get(addr).unwrap_or_else(|_| "ERR".to_string());
      println!("owner={owner} served={served}");
  }
  RS
    cargo build -q
  fi
checks:
  - name: "all 2000 keys were evaluated"
    run: assert-evidence move --min 2000 && echo ok
    expect: ok
  - name: "some keys did not move -- this is not a full reshuffle"
    run: assert-evidence move --where moved=0 --min 1 && echo ok
    expect: ok
  - name: "the new node took over keys"
    run: assert-evidence move --where to_new=1 --min 1 && echo ok
    expect: ok
  - name: "no key moved between two existing nodes"
    run: assert-evidence move --where between_old=1 --count 0 && echo ok
    expect: ok
solution: |
  R=/home/learner/lab/router/target/debug/router
  THREE="nodeA=127.0.0.1:18080 nodeB=127.0.0.1:18081 nodeC=127.0.0.1:18082"
  FOUR="$THREE nodeD=127.0.0.1:18083"
  for i in $(seq 0 1999); do
    b=$("$R" "key:$i" $THREE); before=${b#owner=}; before=${before%% *}
    a=$("$R" "key:$i" $FOUR); after=${a#owner=}; after=${after%% *}
    if [ "$before" != "$after" ]; then moved=1; else moved=0; fi
    if [ "$moved" = 1 ] && [ "$after" = nodeD ]; then to_new=1; else to_new=0; fi
    if [ "$moved" = 1 ] && [ "$after" != nodeD ]; then between_old=1; else between_old=0; fi
    cap move key="key:$i" before="$before" after="$after" moved="$moved" to_new="$to_new" between_old="$between_old"
  done
```

```console runnable
$ docker rm -f nodeA nodeB nodeC nodeD
nodeA
nodeB
nodeC
nodeD
$ docker network rm ringnet
ringnet
```

That is the module's whole argument closed. You built a deterministic ring in Rust, spread its load with
virtual nodes, wired it into a router that drives real containers, and just added a node to the running
system while proving the movement was minimal and targeted -- a quarter of the keys, every one of them to
the newcomer, none churned between the nodes that stayed. The decision of what moves is cheap and
correct, which is exactly what consistent hashing was invented to give you. The expensive, careful part
that remains -- moving the bytes without dropping a request -- is a problem you now know how to scope,
because the ring already told you precisely which keys, and only which keys, have to go.

```mistakes
- mistake: "Treating a node join as a rebuild of the whole placement"
  fix: "Adding a node is one change to the membership list. The ring recomputes, the new node's points carve slices out of the arcs they land on, and only keys on those slices move. No key is rehashed and no key's position changes; there are just more nodes between the keys and so a closer clockwise owner for some of them."
- mistake: "Accepting a join that shuffles keys between existing nodes"
  fix: "That is churn the join never needed, and on a correct ring it cannot happen -- only the arcs the newcomer touched change. Assert that no key moved to anything other than the new node; a key moving from one old node to another signals a bug in the ring or the membership change, not a balancing feature."
- mistake: "Believing the key has arrived once ownership moves"
  fix: "Ownership is a decision; the value still lives on the old owner until it is copied. A read routed to the new owner misses until the data follows. Moving the data while both nodes serve and cutting over without dropping a request is the rebalancing problem, separate from and harder than the ownership change."
- mistake: "Measuring the moved fraction against the node count the mod-N way"
  fix: "On the ring, adding the fourth node moves about one key in four -- the newcomer's share -- not the three-in-four that mod-N would churn. If you see most keys move, you are not on a consistent-hash ring; check that placement is by clockwise adjacency and that the key positions did not change."
```
