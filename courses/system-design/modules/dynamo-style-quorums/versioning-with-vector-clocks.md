---
id: versioning-with-vector-clocks
title: "Versioning with vector clocks"
summary: "A store that never blocks a write will sometimes take two writes it cannot order -- two clients updating the same key during a partition, neither aware of the other. A single version number cannot tell apart 'this write came after that one' from 'these two writes happened at the same time', so a store that uses one silently drops a write on every tie. Dynamo attaches a vector clock to each value instead: a per-node counter set that records causality exactly, so the store can tell a newer version (keep it, discard the old) from a genuine conflict (keep both as siblings and hand them to the client to reconcile). You build a small vector-clock store in Rust, drive two concurrent writes into a conflict, surface the siblings, and collapse them with a reconciling write that descends from both."
minutes: 36
objectives:
  - "Explain why a single version number or a wall-clock timestamp loses a write when two updates are concurrent"
  - "Define a vector clock and the descends-from relation, and use it to tell a newer version from a concurrent one"
  - "Produce a conflict by writing twice from the same context, and read back both siblings"
  - "Surface the conflict to the client and reconcile it with a write whose context covers both siblings"
  - "Say what Dynamo pushes to the application (semantic reconciliation) and the hazard of clock truncation"
sources:
  - title: "Dynamo: Amazon's Highly Available Key-value Store (DeCandia et al., 2007)"
    url: https://www.allthingsdistributed.com/files/amazon-dynamo-sosp2007.pdf
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 6: Detecting Concurrent Writes"
    url: https://dataintensive.net/
resources:
  - title: "Why Vector Clocks Are Easy (Basho / Riak)"
    url: https://riak.com/why-vector-clocks-are-easy/
    kind: article
  - title: "Leslie Lamport, Time, Clocks, and the Ordering of Events in a Distributed System"
    url: https://lamport.azurewebsites.net/pubs/time-clocks.pdf
    kind: reference
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

The previous lesson left a promise unpaid. Dynamo accepts a write without checking anyone else's copy
first, which means two clients can each update the same key at what is, as far as the system can tell,
the same moment -- two people adding to the same shared cart, or one person on two devices, while a
partition keeps the two writes from meeting. The store took both. Now a read arrives. Which value is
the current one?

The honest answer is sometimes *neither* -- they are equally current, and picking one throws the
other away. The whole job of versioning is to notice when that is the case, instead of guessing. A
store that guesses loses data quietly, and quiet data loss is the worst kind, because nothing in the
logs ever says so.

## Why a version number is not enough

The obvious scheme is a counter: each new value gets a higher version number, and a read keeps the
highest. This works perfectly as long as writes are a single line -- v1, then v2 on top of v1, then v3
on top of v2. The number encodes *came after*, and higher wins.

It breaks the instant two writes are not on a single line. Suppose the current value is v1. Two
clients both read v1 and both write back, each calling their result v2, neither having seen the
other's. Now there are two different values both labelled v2. The counter cannot tell you they are
concurrent; it just has a tie, and a tie-break -- take the later wall-clock timestamp, say -- picks
one and silently discards the other. That is **last-write-wins**, and it is not a bug in the
implementation, it is the version number being asked a question it cannot answer. The two writes did
not come one after the other; they happened concurrently, and *concurrently* is a value the counter
has no way to represent.

```mermaid
flowchart TB
  V1["v1: cart=[milk]"] --> A["client A reads v1,<br/>writes cart=[milk, eggs]"]
  V1 --> B["client B reads v1,<br/>writes cart=[milk, bread]"]
  A --> Q{"same version number<br/>on both?"}
  B --> Q
  Q -->|"last-write-wins"| L["keep one, lose the other item"]
  Q -->|"vector clocks"| S["keep both as siblings,<br/>let the client merge to<br/>cart=[milk, eggs, bread]"]
```

The shopping cart is the example the Dynamo paper uses, and it is chosen because the right answer is
obvious to a human and invisible to a counter. Two concurrent adds should *both* survive -- the
customer wants eggs and bread. Last-write-wins keeps one item and drops the other, and the customer
only finds out at checkout. The counter had no way to know the two writes were not sequential, so it
could not know a merge was wanted.

## A vector clock records causality exactly

A vector clock replaces the single counter with one counter per node that has ever written the value.
Writing `[Sx:2, Sy:1]` means *node Sx has applied two writes to this value and node Sy has applied
one, in a history where those counts are consistent*. The rule for updating it is tiny: when a node
coordinates a write, it takes the vector clock the client supplied (the **context** of the value the
client last read), increments its own entry, and attaches the result to the new value.

The power is in comparing two clocks. Clock A **descends from** clock B -- A is a newer version of the
same line of history -- when every entry in A is greater than or equal to the matching entry in B
(a missing entry counts as zero). If A descends from B, then A was written with full knowledge of B,
so B is an ancestor and can be discarded. The interesting case is when *neither* descends from the
other: A has a higher count somewhere and B has a higher count somewhere else. That means the two were
written on branches that never saw each other -- they are **concurrent**, and the store keeps both as
**siblings** rather than choosing.

```mermaid
stateDiagram-v2
  [*] --> v1 : "Sx:1  cart=[milk]"
  v1 --> vA : "Sx:2  (A adds eggs)"
  v1 --> vB : "Sy:1 on top of Sx:1 (B adds bread)"
  vA --> conflict : neither descends the other
  vB --> conflict
  conflict --> merged : "Sx:3,Sy:1  client merges"
  merged --> [*]
```

Build the store so you can watch this happen. It is a few lines of Rust -- a counter map per value,
a descends-from test, and a put that drops ancestors and keeps concurrent siblings -- and it compiles
with `rustc` directly. It keeps its state in a file so each command builds on the last.

```console runnable
$ cd /home/learner
$ cat > vclock.rs <<'EOF'
use std::collections::BTreeMap;
use std::env;
use std::fs;

type Clock = BTreeMap<String, u64>;
const STORE: &str = "/tmp/vc.store";

fn parse(s: &str) -> Clock {
    let mut c = Clock::new();
    if s == "-" || s.is_empty() { return c; }
    for part in s.split(',') {
        let mut it = part.splitn(2, ':');
        let k = it.next().unwrap().to_string();
        let v: u64 = it.next().unwrap_or("0").parse().unwrap_or(0);
        c.insert(k, v);
    }
    c
}
fn fmt(c: &Clock) -> String {
    if c.is_empty() { return "-".into(); }
    c.iter().map(|(k, v)| format!("{}:{}", k, v)).collect::<Vec<_>>().join(",")
}
// a descends from b: a >= b in every component (missing == 0)
fn descends(a: &Clock, b: &Clock) -> bool {
    b.iter().all(|(k, bv)| a.get(k).copied().unwrap_or(0) >= *bv)
}
fn load() -> Vec<(Clock, String)> {
    let mut v = Vec::new();
    if let Ok(s) = fs::read_to_string(STORE) {
        for line in s.lines() {
            if line.trim().is_empty() { continue; }
            let mut it = line.splitn(2, '\t');
            let clk = parse(it.next().unwrap());
            let val = it.next().unwrap_or("").to_string();
            v.push((clk, val));
        }
    }
    v
}
fn save(sibs: &[(Clock, String)]) {
    let mut out = String::new();
    for (c, val) in sibs { out.push_str(&format!("{}\t{}\n", fmt(c), val)); }
    fs::write(STORE, out).unwrap();
}
fn main() {
    let a: Vec<String> = env::args().collect();
    match a.get(1).map(|s| s.as_str()) {
        Some("reset") => { let _ = fs::remove_file(STORE); }
        Some("put") => {
            let (node, value) = (a[2].clone(), a[3].clone());
            let ctx = a.get(4).map(|s| s.as_str()).unwrap_or("-");
            let mut newc = parse(ctx);
            *newc.entry(node).or_insert(0) += 1;
            let sibs = load();
            // drop every existing sibling the new clock descends from (ancestors)
            let mut kept: Vec<(Clock, String)> =
                sibs.into_iter().filter(|(c, _)| !descends(&newc, c)).collect();
            // add the new value unless a kept sibling already descends from it
            if !kept.iter().any(|(c, _)| descends(c, &newc)) {
                kept.push((newc.clone(), value));
            }
            save(&kept);
            println!("put ok clock={}", fmt(&newc));
        }
        Some("get") => {
            let sibs = load();
            let mut ctx = Clock::new();
            for (c, val) in &sibs {
                println!("sib {} {}", fmt(c), val);
                for (k, v) in c {
                    let e = ctx.entry(k.clone()).or_insert(0);
                    if *v > *e { *e = *v; }
                }
            }
            println!("context {}", fmt(&ctx));
            println!("siblings {}", sibs.len());
        }
        _ => { eprintln!("usage: vclock reset|put <node> <value> <context>|get"); }
    }
}
EOF
$ rustc -O vclock.rs -o vclock
```

## Driving two writes into a conflict

Start clean, then write the first value. The client had no prior context, so it passes `-`, and the
coordinating node `Sx` stamps the value `Sx:1`:

```console runnable
$ ./vclock reset
$ ./vclock put Sx "cart=milk" -
put ok clock=Sx:1
$ ./vclock get
sib Sx:1 cart=milk
context Sx:1
siblings 1
```

Now the two concurrent writes. Both clients read the value above, so both hold the same context
`Sx:1`. Client one's write is coordinated by `Sx` and becomes `Sx:2`; client two's is coordinated by
`Sy` and becomes `Sx:1,Sy:1`. Crucially they are branches off the *same* `Sx:1`, and neither saw the
other:

```console runnable
$ ./vclock put Sx "cart=milk,eggs" Sx:1
put ok clock=Sx:2
$ ./vclock put Sy "cart=milk,bread" Sx:1
put ok clock=Sx:1,Sy:1
$ ./vclock get
sib Sx:2 cart=milk,eggs
sib Sx:1,Sy:1 cart=milk,bread
context Sx:2,Sy:1
siblings 2
```

The `get` now returns **two siblings**. Compare their clocks by hand: `Sx:2` has a higher `Sx` than
`Sx:1,Sy:1`, but `Sx:1,Sy:1` has a higher `Sy`. Neither descends from the other, so the store is
correctly refusing to choose -- it kept both and told the client there is a conflict to resolve. That
is the moment last-write-wins would have thrown an item in the cart away. Capture it, because whether
both writes land before the read is a timing detail you do not want a check racing:

```console runnable
$ n=$(./vclock get | sed -n 's/^siblings //p')
$ echo "siblings after concurrent writes: $n"
siblings after concurrent writes: 2
$ cap diverged n=$n
$ assert-evidence diverged --where n=2
assert-evidence ok: event=diverged where=n=2 matches=1
```

## Surfacing the conflict and reconciling it

Dynamo does not resolve the conflict for you, and that is deliberate. The store does the part it can
do mechanically -- it detects concurrency with the clocks -- and hands the part that needs meaning to
the application. This split has names: the store does **syntactic** reconciliation (when one clock
descends from another, the newer simply wins and the store collapses the siblings on its own), and
the application does **semantic** reconciliation (when the clocks are concurrent, only code that
understands a cart knows that two adds should union, not overwrite).

For a cart the merge is a set union: `cart=milk,eggs` and `cart=milk,bread` reconcile to
`cart=milk,eggs,bread`. The client writes that merged value back with a context that covers *both*
siblings -- the merged clock the `get` reported, `Sx:2,Sy:1`. The coordinating node increments its
entry, producing `Sx:3,Sy:1`, which descends from both old siblings at once, so the store drops both
and is left with a single, reconciled value:

```console runnable
$ ./vclock put Sx "cart=milk,eggs,bread" Sx:2,Sy:1
put ok clock=Sx:3,Sy:1
$ ./vclock get
sib Sx:3,Sy:1 cart=milk,eggs,bread
context Sx:3,Sy:1
siblings 1
$ n=$(./vclock get | sed -n 's/^siblings //p')
$ cap merged n=$n
$ assert-evidence merged --where n=1
assert-evidence ok: event=merged where=n=1 matches=1
```

One sibling, clock `Sx:3,Sy:1`, value `cart=milk,eggs,bread`. The conflict is gone not because the
store guessed but because the client supplied a value that genuinely supersedes both branches, and
the clock proves it does. This is the Dynamo contract in miniature: the store guarantees it will never
silently drop a concurrent write, and in exchange the application must be willing to merge siblings
when it reads them.

The hazard the paper is candid about is the merge that is *not* a clean union. If one of the two
concurrent writes was a *remove* -- take bread out of the cart -- then merging by union resurrects the
removed item, because a union has no way to represent a deletion. Dynamo's own cart could resurrect
deleted items for exactly this reason, and the usual fix is to make deletes explicit (a tombstone the
merge knows to honour) rather than an absence the merge cannot see. The lesson is that semantic
reconciliation is real application logic with real edge cases, not a checkbox.

## The cost the paper measured: clock growth

A vector clock grows an entry for every node that ever coordinates a write to a value. In a healthy
cluster that is a small, stable set, but a value that bounces between coordinators during a long run
of failures can accumulate a long clock. Dynamo caps it: when a clock passes a threshold (the paper
uses ten), the oldest entry is dropped, each paired with a timestamp so the oldest is identifiable.

Truncation is not free. Dropping an entry can make two clocks look like one descends from the other
when in truth they were concurrent, which means the store can occasionally collapse a genuine
conflict it should have surfaced -- a rare, bounded data loss traded for a bounded clock size. The
paper reports it was never observed to matter in production, which is the honest shape of most
distributed-systems engineering: a theoretical hole, measured, judged small enough, and shipped with
the measurement written down.

```quiz
id: vc-why-not-counter
question: "Two clients both read version v1 of a key and both write back without seeing each other. Why does a single version number (or a wall-clock timestamp) lose data here?"
options:
  - text: "The two writes are concurrent, but a single number can only express 'came after', so it has to break the tie by discarding one write -- last-write-wins -- even though both should survive"
    correct: true
  - text: "The version number overflows after v1, so the second write cannot be stored"
    correct: false
  - text: "Wall-clock timestamps are always identical on two machines, so the store cannot order them at all and rejects both"
    correct: false
  - text: "A single version number is fine; the data loss comes from the network, not the versioning scheme"
    correct: false
explain: "A counter encodes a single line of history: each value came after the one with the next-lower number. Two writes that both branch off v1 are not on a single line -- they are concurrent -- and the counter has no value for 'concurrent'. So it treats them as a tie and resolves the tie by keeping one, usually the later timestamp, which drops the other write with no error. The writes were not sequential, so the merge the situation called for never happened. Vector clocks exist precisely to represent the concurrency the counter cannot."
```

```quiz
id: vc-descends
question: "A value has two siblings with clocks Sx:2 and Sx:1,Sy:1. What is the correct reading, and what should the store do?"
options:
  - text: "Neither clock descends from the other (Sx:2 is higher in Sx, Sx:1,Sy:1 is higher in Sy), so the writes are concurrent and the store keeps both siblings for the client to reconcile"
    correct: true
  - text: "Sx:2 descends from Sx:1,Sy:1 because 2 is greater than 1, so the store keeps only Sx:2"
    correct: false
  - text: "Sx:1,Sy:1 descends from Sx:2 because it names more nodes, so the store keeps only Sx:1,Sy:1"
    correct: false
  - text: "They are the same version written twice, so the store deduplicates to one"
    correct: false
explain: "A clock descends from another only when it is greater than or equal in every component, treating a missing entry as zero. Sx:2 versus Sx:1,Sy:1: the first has Sx=2 >= 1 but Sy=0 < 1; the second has Sy=1 >= 0 but Sx=1 < 2. Each is ahead of the other somewhere, so neither descends, which is the definition of concurrent. The store cannot and must not choose between them -- it keeps both as siblings and surfaces the conflict so application code that understands the data can merge them."
```

```quiz
id: vc-reconcile
question: "Why does Dynamo hand concurrent siblings back to the application instead of merging them itself, and what is the hazard?"
options:
  - text: "Only the application knows the data's meaning -- that two cart adds should union, say -- so the store does syntactic reconciliation (a descendant wins) and leaves semantic merges to the client; the hazard is that a naive union can resurrect an item a concurrent write had removed"
    correct: true
  - text: "Merging is too slow to do on the server, so it is offloaded purely for performance, with no correctness concern"
    correct: false
  - text: "The store merges everything itself; the application is only notified after the fact"
    correct: false
  - text: "Concurrent siblings are always identical, so the application just picks either one and there is no hazard"
    correct: false
explain: "The store can resolve a conflict mechanically only when one clock descends from another -- then the newer value simply wins. When clocks are concurrent, the right merge depends on what the value means: carts union, counters add, a last-known-location might take the newest timestamp. The store has no way to know, so it surfaces the siblings and lets the application reconcile. The classic hazard is that a merge by set union has no representation for a deletion, so merging a concurrent add and remove resurrects the removed item -- which is why real systems use explicit tombstones rather than absence."
```

## Practice

```task
id: vx-conflict-and-merge
title: "Make a conflict, then resolve it"
goal: |
  The setup has compiled the vector-clock store to `/home/learner/vclock`, reset its state, and left
  a fresh evidence file. You will reproduce a concurrent conflict on a key and then reconcile it.

  1. Write the starting value: coordinator `Sx`, value `doc=v1`, empty context `-`.
  2. Two clients both read that value (context `Sx:1`) and write concurrently: coordinator `Sx` writes
     `doc=title` with context `Sx:1`, and coordinator `Sy` writes `doc=body` with context `Sx:1`.
  3. Read the store and capture the number of siblings as `cap split n=<siblings>`.
  4. Reconcile: write the merged value `doc=title+body`, coordinator `Sx`, with the context that covers
     both siblings (the merged clock the get reported, `Sx:2,Sy:1`).
  5. Read again and capture the number of siblings as `cap joined n=<siblings>`.

  Whether both concurrent writes land before you read is a timing detail, so capture the sibling
  counts and let the checks assert on the evidence.
folder: /home/learner
hints:
  - "The sibling count is the last line of `./vclock get`; extract it with `./vclock get | sed -n 's/^siblings //p'`."
  - "The two concurrent writes both pass context `Sx:1`, because both clients read the Sx:1 value; that is what makes them branch."
  - "The reconciling write passes context `Sx:2,Sy:1` -- the merged clock across both siblings -- so its new clock Sx:3,Sy:1 descends from both and collapses them."
setup: |
  : > /tmp/evidence.jsonl
  cd /home/learner
  cat > vclock.rs <<'EOF'
  use std::collections::BTreeMap;
  use std::env;
  use std::fs;
  type Clock = BTreeMap<String, u64>;
  const STORE: &str = "/tmp/vc.store";
  fn parse(s: &str) -> Clock {
      let mut c = Clock::new();
      if s == "-" || s.is_empty() { return c; }
      for part in s.split(',') {
          let mut it = part.splitn(2, ':');
          let k = it.next().unwrap().to_string();
          let v: u64 = it.next().unwrap_or("0").parse().unwrap_or(0);
          c.insert(k, v);
      }
      c
  }
  fn fmt(c: &Clock) -> String {
      if c.is_empty() { return "-".into(); }
      c.iter().map(|(k, v)| format!("{}:{}", k, v)).collect::<Vec<_>>().join(",")
  }
  fn descends(a: &Clock, b: &Clock) -> bool {
      b.iter().all(|(k, bv)| a.get(k).copied().unwrap_or(0) >= *bv)
  }
  fn load() -> Vec<(Clock, String)> {
      let mut v = Vec::new();
      if let Ok(s) = fs::read_to_string(STORE) {
          for line in s.lines() {
              if line.trim().is_empty() { continue; }
              let mut it = line.splitn(2, '\t');
              let clk = parse(it.next().unwrap());
              let val = it.next().unwrap_or("").to_string();
              v.push((clk, val));
          }
      }
      v
  }
  fn save(sibs: &[(Clock, String)]) {
      let mut out = String::new();
      for (c, val) in sibs { out.push_str(&format!("{}\t{}\n", fmt(c), val)); }
      fs::write(STORE, out).unwrap();
  }
  fn main() {
      let a: Vec<String> = env::args().collect();
      match a.get(1).map(|s| s.as_str()) {
          Some("reset") => { let _ = fs::remove_file(STORE); }
          Some("put") => {
              let (node, value) = (a[2].clone(), a[3].clone());
              let ctx = a.get(4).map(|s| s.as_str()).unwrap_or("-");
              let mut newc = parse(ctx);
              *newc.entry(node).or_insert(0) += 1;
              let sibs = load();
              let mut kept: Vec<(Clock, String)> =
                  sibs.into_iter().filter(|(c, _)| !descends(&newc, c)).collect();
              if !kept.iter().any(|(c, _)| descends(c, &newc)) {
                  kept.push((newc.clone(), value));
              }
              save(&kept);
              println!("put ok clock={}", fmt(&newc));
          }
          Some("get") => {
              let sibs = load();
              let mut ctx = Clock::new();
              for (c, val) in &sibs {
                  println!("sib {} {}", fmt(c), val);
                  for (k, v) in c {
                      let e = ctx.entry(k.clone()).or_insert(0);
                      if *v > *e { *e = *v; }
                  }
              }
              println!("context {}", fmt(&ctx));
              println!("siblings {}", sibs.len());
          }
          _ => { eprintln!("usage"); }
      }
  }
  EOF
  rustc -O vclock.rs -o vclock
  ./vclock reset
checks:
  - name: "the concurrent writes produced two siblings"
    run: assert-evidence split --where n=2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the reconciling write collapsed them to one"
    run: assert-evidence joined --where n=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the surviving value is the merged one"
    run: cd /home/learner && ./vclock get | grep '^sib '
    expect: "sib Sx:3,Sy:1 doc=title+body"
solution: |
  cd /home/learner
  ./vclock put Sx "doc=v1" -
  ./vclock put Sx "doc=title" Sx:1
  ./vclock put Sy "doc=body" Sx:1
  cap split n=$(./vclock get | sed -n 's/^siblings //p')
  ./vclock put Sx "doc=title+body" Sx:2,Sy:1
  cap joined n=$(./vclock get | sed -n 's/^siblings //p')
```

Vector clocks are how a store that never blocks a write keeps its promise not to lose one: they record
causality precisely enough to tell a newer version from a true conflict, so the store can collapse what
it understands and surface what it does not. The remaining debt is the replicas that drifted apart
while all this was going on, and the last lesson pays it without shipping the whole dataset.
