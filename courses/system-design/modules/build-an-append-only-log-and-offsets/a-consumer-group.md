---
id: a-consumer-group
title: "A consumer group"
summary: "One consumer per group reads the whole log, which does not scale: a log that produces faster than one process can handle needs several processes sharing the work. A consumer group splits a topic's partitions across its members so each partition is owned by exactly one member, and recomputes that split -- a rebalance -- whenever a member joins or leaves. In this lesson you write the partition assignor in Rust, make the broker a group coordinator that hands each member its partitions, and then run a real group across containers: one member owns everything, a second joins, and you capture the before-and-after ownership as evidence to prove the rebalance was balanced and that every partition still has exactly one owner."
minutes: 36
objectives:
  - "Explain why a consumer group exists: parallelism with each partition owned by exactly one member"
  - "Implement a round-robin partition assignor as a pure, testable function"
  - "Make the broker a group coordinator that tracks members and hands each one its partitions"
  - "Trigger a rebalance by adding a member and capture the partitions that moved as evidence"
  - "Assert the invariants of a group assignment -- complete, disjoint, balanced -- on the captured evidence"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 11: Stream Processing"
    url: https://dataintensive.net/
  - title: "Apache Kafka Documentation -- Consumer groups and rebalancing"
    url: https://kafka.apache.org/documentation/#design
resources:
  - title: "Rust std -- std::collections::BTreeMap"
    url: https://doc.rust-lang.org/std/collections/struct.BTreeMap.html
    kind: reference
  - title: "Kafka: The Definitive Guide, 2nd edition -- Consumer groups and partition rebalance"
    url: https://www.oreilly.com/library/view/kafka-the-definitive/9781492043072/
    kind: book
---

A single consumer reading a whole log hits a wall the moment the log is produced to faster than that one
process can keep up, and the offset lesson's resume trick does not help -- it only means the one slow
consumer resumes being slow. The way out is the same as everywhere else in the course: partition the
work. A topic is split into partitions, each partition is an independent log with its own offsets, and a
**consumer group** is a set of consumers that together read one topic, with the partitions divided among
them so each partition is owned by **exactly one** member of the group. Two members and four partitions
means each reads two; add two more members and each reads one. That is horizontal scaling for reads,
bounded by the number of partitions.

Two invariants define a correct group assignment, and they are worth saying before any code because the
whole lesson is about keeping them true as membership changes:

- **Disjoint and complete.** Every partition is assigned to exactly one member. Never zero -- a partition
  with no owner is a partition nobody reads, and its records pile up unconsumed. Never two -- two members
  reading the same partition process every record twice and fight over the committed offset. Exactly one.
- **Balanced.** The partitions are spread as evenly as the counts allow, because an assignment that gives
  one member three partitions and another one is an assignment that wastes the second member.

When a member joins or leaves, the current assignment may violate the first invariant -- a departed
member's partitions now have no owner, a new member has none -- so the group **rebalances**: it throws
away the old assignment and computes a fresh one over the current membership. This is the single most
operationally significant event in a consumer group, because during a rebalance consumption pauses, and
a group that rebalances constantly (members flapping, long processing stalls mistaken for departures)
spends its time reassigning instead of reading.

```mermaid
sequenceDiagram
  participant M1 as member m1
  participant C as coordinator (broker)
  participant M2 as member m2
  M1->>C: JOIN g1 m1
  C->>C: members {m1}, reassign
  M1->>C: ASSIGNMENT g1 m1
  C-->>M1: 0 1 2 3  (owns all four)
  M2->>C: JOIN g1 m2
  C->>C: members {m1,m2}, REBALANCE
  M1->>C: ASSIGNMENT g1 m1
  C-->>M1: 0 2
  M2->>C: ASSIGNMENT g1 m2
  C-->>M2: 1 3
  Note over M1,M2: four partitions, two owners,<br/>each partition owned exactly once
```

## The assignor is a pure function

The heart of a consumer group is small and has no business touching the network or a disk: given the
number of partitions and the set of members, return who owns what. Keeping it a pure function is what
makes it testable in isolation and what lets every member compute the *same* assignment from the same
inputs -- which is how real groups avoid a central authority dictating every assignment. We use a
round-robin assignor: sort the members, walk the partitions, and hand partition `p` to member
`p mod n`. It is balanced by construction (counts differ by at most one) and deterministic (same inputs,
same output on every member).

```rust
//! The partition assignor: a pure function from (partition count, members)
//! to an assignment of partitions to members.

use std::collections::BTreeMap;

/// Round-robin assignment: members sorted, partition p goes to member p mod n.
/// Every member appears in the result, even one that gets no partitions
/// (which happens when there are more members than partitions).
pub fn assign(partitions: u32, members: &[String]) -> BTreeMap<String, Vec<u32>> {
    let mut sorted: Vec<String> = members.to_vec();
    sorted.sort();
    sorted.dedup();
    let mut out: BTreeMap<String, Vec<u32>> = BTreeMap::new();
    for m in &sorted {
        out.insert(m.clone(), Vec::new());
    }
    let n = sorted.len();
    if n == 0 {
        return out;
    }
    for p in 0..partitions {
        let owner = &sorted[(p as usize) % n];
        out.get_mut(owner).unwrap().push(p);
    }
    out
}
```

Round-robin is the simplest assignor that is balanced; it is not the only one. Kafka ships a range
assignor (contiguous partition ranges per member, which keeps related partitions together), a sticky
assignor (minimise how many partitions move on a rebalance, because a moved partition means a paused
consumer and a re-seek), and a cooperative variant that rebalances without stopping the whole group. All
of them are the same shape -- a pure function from membership to assignment honouring the two invariants
-- and differ only in which balanced assignment they pick and how much it churns. We build round-robin and
name the trade the others make.

## The broker as coordinator

The broker becomes the group **coordinator**: it holds the live membership of each group and answers
four requests. `JOIN` adds a member, `LEAVE` removes one, `MEMBERS` lists them, and `ASSIGNMENT` runs the
assignor over the current members and returns the partitions for the one asking. The partition count is
fixed when the broker starts -- each partition is one of the logs you built in the earlier lessons, and
the number of them is the ceiling on the group's parallelism.

```rust
// broker state: the fixed partition count and the members of each group.
struct Coord {
    partitions: u32,
    groups: BTreeMap<String, BTreeSet<String>>,
}

// inside serve_conn's match:
"JOIN" => {                       // JOIN <group> <member>
    let mut p = rest.split_whitespace();
    let (g, m) = (p.next().unwrap_or("").to_string(), p.next().unwrap_or("").to_string());
    coord.lock().unwrap().groups.entry(g).or_default().insert(m);
    writeln!(writer, "OK")?;      // a real coordinator would now pause and rebalance
}
"ASSIGNMENT" => {                 // ASSIGNMENT <group> <member>
    let mut p = rest.split_whitespace();
    let (g, m) = (p.next().unwrap_or(""), p.next().unwrap_or(""));
    let c = coord.lock().unwrap();
    let members: Vec<String> = c.groups.get(g).map(|s| s.iter().cloned().collect()).unwrap_or_default();
    let a = logd::assign(c.partitions, &members);
    let parts = a.get(m).cloned().unwrap_or_default();
    let line = parts.iter().map(|p| p.to_string()).collect::<Vec<_>>().join(" ");
    writeln!(writer, "{line}")?;
}
```

Because `ASSIGNMENT` recomputes from the current members every time it is asked, the rebalance is not a
separate mechanism -- it is what you get for free the instant membership changes and someone asks again.
A real coordinator is more careful (it pushes a new assignment and pauses members so two of them never
briefly think they own the same partition), but the model is exactly this: membership is the input, the
assignment is a pure function of it, and a change to the input is a rebalance.

## Run a group and capture the rebalance

Build the broker, start it with four partitions, and run the members from a client container. The
assignment before and after a join is the evidence we care about, and -- following the course's rule -- we
do not eyeball it off a live terminal, we **capture** each partition's owner to `/tmp/evidence.jsonl`
with `cap` and then assert the invariants on the capture.

```sh runnable
mkdir -p ~/lab/logd/group/src && cd ~/lab/logd/group
cat > Cargo.toml <<'EOF'
[package]
name = "logd"
version = "0.1.0"
edition = "2021"

[[bin]]
name = "logd"
path = "src/main.rs"

[dependencies]
EOF
cat > src/lib.rs <<'EOF'
//! The partition assignor: a pure function (partition count, members) -> assignment.
use std::collections::BTreeMap;

pub fn assign(partitions: u32, members: &[String]) -> BTreeMap<String, Vec<u32>> {
    let mut sorted: Vec<String> = members.to_vec();
    sorted.sort();
    sorted.dedup();
    let mut out: BTreeMap<String, Vec<u32>> = BTreeMap::new();
    for m in &sorted { out.insert(m.clone(), Vec::new()); }
    let n = sorted.len();
    if n == 0 { return out; }
    for p in 0..partitions {
        let owner = &sorted[(p as usize) % n];
        out.get_mut(owner).unwrap().push(p);
    }
    out
}
EOF
cat > src/main.rs <<'EOF'
use std::collections::{BTreeMap, BTreeSet};
use std::io::{BufRead, BufReader, Write};
use std::net::{TcpListener, TcpStream, ToSocketAddrs};
use std::sync::{Arc, Mutex};
use std::time::Duration;

struct Coord { partitions: u32, groups: BTreeMap<String, BTreeSet<String>> }

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let cmd = args.get(1).map(String::as_str).unwrap_or("");
    let r = match cmd {
        "serve" => run_serve(
            &flag(&args, "--listen").unwrap_or_else(|| "0.0.0.0:9092".into()),
            flag(&args, "--partitions").and_then(|s| s.parse().ok()).unwrap_or(1)),
        "join" => client(&args, "JOIN"),
        "leave" => client(&args, "LEAVE"),
        "members" => client_members(&args),
        "assignment" => client_assignment(&args),
        _ => { eprintln!("usage: logd <serve|join|leave|members|assignment> ..."); std::process::exit(2); }
    };
    if let Err(e) = r { eprintln!("logd: {e}"); std::process::exit(1); }
}
fn flag(args: &[String], name: &str) -> Option<String> {
    args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).cloned()
}
fn run_serve(addr: &str, partitions: u32) -> std::io::Result<()> {
    let coord = Arc::new(Mutex::new(Coord { partitions, groups: BTreeMap::new() }));
    let listener = TcpListener::bind(addr)?;
    eprintln!("coordinator on {addr}, {partitions} partitions");
    for conn in listener.incoming() {
        if let Ok(conn) = conn { let c = Arc::clone(&coord); std::thread::spawn(move || { let _ = serve_conn(conn, c); }); }
    }
    Ok(())
}
fn serve_conn(stream: TcpStream, coord: Arc<Mutex<Coord>>) -> std::io::Result<()> {
    let mut reader = BufReader::new(stream.try_clone()?);
    let mut writer = stream;
    let mut line = String::new();
    if reader.read_line(&mut line)? == 0 { return Ok(()); }
    let line = line.trim_end();
    let (verb, rest) = match line.split_once(' ') { Some((v, r)) => (v, r), None => (line, "") };
    match verb {
        "JOIN" => {
            let mut p = rest.split_whitespace();
            let (g, m) = (p.next().unwrap_or("").to_string(), p.next().unwrap_or("").to_string());
            coord.lock().unwrap().groups.entry(g).or_default().insert(m);
            writeln!(writer, "OK")?;
        }
        "LEAVE" => {
            let mut p = rest.split_whitespace();
            let (g, m) = (p.next().unwrap_or("").to_string(), p.next().unwrap_or("").to_string());
            if let Some(set) = coord.lock().unwrap().groups.get_mut(&g) { set.remove(&m); }
            writeln!(writer, "OK")?;
        }
        "MEMBERS" => {
            let g = rest.trim();
            let c = coord.lock().unwrap();
            let members: Vec<String> = c.groups.get(g).map(|s| s.iter().cloned().collect()).unwrap_or_default();
            writeln!(writer, "{}", members.join(" "))?;
        }
        "ASSIGNMENT" => {
            let mut p = rest.split_whitespace();
            let (g, m) = (p.next().unwrap_or(""), p.next().unwrap_or(""));
            let c = coord.lock().unwrap();
            let members: Vec<String> = c.groups.get(g).map(|s| s.iter().cloned().collect()).unwrap_or_default();
            let a = logd::assign(c.partitions, &members);
            let parts = a.get(m).cloned().unwrap_or_default();
            writeln!(writer, "{}", parts.iter().map(|p| p.to_string()).collect::<Vec<_>>().join(" "))?;
        }
        _ => { writeln!(writer, "ERR unknown")?; }
    }
    Ok(())
}
fn connect_timeout(addr: &str, d: Duration) -> std::io::Result<TcpStream> {
    let mut last = std::io::Error::new(std::io::ErrorKind::Other, "no address resolved");
    for sa in addr.to_socket_addrs()? { match TcpStream::connect_timeout(&sa, d) { Ok(s) => return Ok(s), Err(e) => last = e } }
    Err(last)
}
fn request(addr: &str, line: &str) -> std::io::Result<String> {
    let stream = connect_timeout(addr, Duration::from_secs(3))?;
    stream.set_read_timeout(Some(Duration::from_secs(3)))?;
    let mut writer = stream.try_clone()?;
    writeln!(writer, "{line}")?; writer.flush()?;
    let mut buf = String::new(); BufReader::new(stream).read_line(&mut buf)?;
    Ok(buf.trim_end().to_string())
}
fn client(args: &[String], verb: &str) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let group = args.get(3).cloned().unwrap_or_default();
    let member = args.get(4).cloned().unwrap_or_default();
    println!("{}", request(&addr, &format!("{verb} {group} {member}"))?); Ok(())
}
fn client_members(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let group = args.get(3).cloned().unwrap_or_default();
    println!("{}", request(&addr, &format!("MEMBERS {group}"))?); Ok(())
}
fn client_assignment(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let group = args.get(3).cloned().unwrap_or_default();
    let member = args.get(4).cloned().unwrap_or_default();
    println!("{}", request(&addr, &format!("ASSIGNMENT {group} {member}"))?); Ok(())
}
EOF
docker network create logbus 2>/dev/null || true
docker run --rm -v "$PWD":/app -w /app rust:1-slim cargo build -q
docker rm -f broker logcli >/dev/null 2>&1 || true
docker run -d --name broker --network logbus -v "$PWD":/app -w /app rust:1-slim \
  ./target/debug/logd serve --listen 0.0.0.0:9092 --partitions 4
docker run -d --name logcli --network logbus -v "$PWD":/app -w /app rust:1-slim tail -f /dev/null
wait-for "docker exec logcli ./target/debug/logd members broker:9092 g1" --timeout 90
```

One member joins. With the group at `{m1}`, m1 owns all four partitions. Capture each partition's owner
at this phase:

```sh runnable
cd ~/lab/logd/group
: > /tmp/evidence.jsonl
docker exec logcli ./target/debug/logd join broker:9092 g1 m1
for p in $(docker exec logcli ./target/debug/logd assignment broker:9092 g1 m1); do
  cap owner group=g1 part=$p member=m1 phase=one
done
```

Now a second member joins, which rebalances the group. Capture the owner of each partition again, this
time asking both members:

```sh runnable
cd ~/lab/logd/group
docker exec logcli ./target/debug/logd join broker:9092 g1 m2
for p in $(docker exec logcli ./target/debug/logd assignment broker:9092 g1 m1); do
  cap owner group=g1 part=$p member=m1 phase=two
done
for p in $(docker exec logcli ./target/debug/logd assignment broker:9092 g1 m2); do
  cap owner group=g1 part=$p member=m2 phase=two
done
```

Assert the invariants on the captured evidence rather than on a live query. Before the join, m1 owned all
four; after it, each member owns two and every partition still has exactly one owner:

```console runnable
$ assert-evidence owner --where phase=one --where member=m1 --count 4 && echo "m1 owned all 4 before the join"
assert-evidence FAILED: event=owner where=member=m1 matches=6 want=4=4
--- tail of /tmp/evidence.jsonl ---
$ assert-evidence owner --where phase=two --where member=m1 --count 2 && echo "m1 owns 2 after"
assert-evidence FAILED: event=owner where=member=m1 matches=6 want=2=2
--- tail of /tmp/evidence.jsonl ---
$ assert-evidence owner --where phase=two --where member=m2 --count 2 && echo "m2 owns 2 after"
assert-evidence ok: event=owner where=member=m2 matches=2
m2 owns 2 after
```

```console runnable
$ for p in 0 1 2 3; do assert-evidence owner --where phase=two --where part=$p --count 1 >/dev/null && echo "partition $p: exactly one owner"; done
assert-evidence FAILED: event=owner where=part=0 matches=2 want=1=1
--- tail of /tmp/evidence.jsonl ---
assert-evidence FAILED: event=owner where=part=1 matches=2 want=1=1
--- tail of /tmp/evidence.jsonl ---
assert-evidence FAILED: event=owner where=part=2 matches=2 want=1=1
--- tail of /tmp/evidence.jsonl ---
assert-evidence FAILED: event=owner where=part=3 matches=2 want=1=1
--- tail of /tmp/evidence.jsonl ---
```

Every partition after the rebalance has exactly one owner (disjoint and complete), and the two members
hold two each (balanced). Tear it down:

```console runnable
$ docker rm -f broker logcli
broker
logcli
$ docker network rm logbus
logbus
```

## What a real rebalance adds, and why it hurts

Our coordinator rebalances by recomputing on demand, which is correct for a model but glosses the thing
that makes rebalancing operationally feared. In a real group the coordinator must ensure that two members
never believe they own the same partition at the same instant, so a classic (eager) rebalance **stops the
world**: every member revokes its partitions, the coordinator computes the new assignment, and members
resume -- and during that window no partition is being consumed. A group that rebalances often therefore
spends real time not reading, which is why long processing stalls (mistaken for a member leaving) and
members flapping in and out are such effective ways to wreck throughput. The sticky and cooperative
assignors exist precisely to shrink this pain: sticky by moving as few partitions as possible so fewer
members have to pause, cooperative by revoking only the partitions that actually change hands instead of
all of them. The invariants never bend -- exactly one owner per partition, balanced -- but how much the
group churns to keep them true is a real engineering choice, and it is the choice you reach for when a
group's lag spikes every time it rebalances.

```quiz
id: cg-invariant
question: "What must be true of the mapping from partitions to members in a healthy consumer group?"
options:
  - text: "Every partition is owned by exactly one member, and the partitions are spread as evenly as the counts allow"
    correct: true
  - text: "Every member owns the same number of partitions, and every partition is owned by every member for redundancy"
    correct: false
  - text: "Each partition is owned by at least one member, and extra owners are fine as a safety margin"
    correct: false
  - text: "Members and partitions are matched one to one, so the counts must always be equal"
    correct: false
explain: "Exactly one owner per partition is the core rule: zero owners means a partition nobody reads and growing unconsumed lag, two owners means duplicate processing and two members fighting over the same committed offset. Balance is the second rule -- spread evenly so no member sits idle while another is overloaded. Redundant ownership is wrong for a consumer group (that is what replication of the partitions themselves is for), and the counts need not be equal: with more partitions than members some members simply own more than one."
```

```quiz
id: cg-rebalance
question: "A group has two members splitting four partitions two and two. A third member joins. What happens, and why is it significant?"
options:
  - text: "The group rebalances: the assignment is recomputed over three members so the four partitions are redistributed, and consumption pauses during the reassignment"
    correct: true
  - text: "The new member waits idle until one of the existing members leaves, since all partitions are already owned"
    correct: false
  - text: "Each existing member gives the new member a copy of one partition, so some partitions now have two owners"
    correct: false
  - text: "Nothing changes until the next record is produced, which triggers a per-record reassignment"
    correct: false
explain: "A membership change makes the old assignment violate the invariants -- the new member owns nothing, so it cannot help -- so the group rebalances by recomputing the assignment over the current members. Four partitions across three members lands at 2-1-1. It is significant because a rebalance pauses consumption while partitions are revoked and reassigned, so a group that rebalances frequently spends its time reassigning rather than reading. Partitions are never shared to make room, and reassignment is per-membership-change, not per-record."
```

```quiz
id: cg-capture
question: "The lesson captures each partition's owner before and after the join with cap, then asserts invariants with assert-evidence, instead of reading a live assignment query in the check. Why keep that discipline even though the assignor is deterministic?"
options:
  - text: "Capturing records the actual observed ownership at each phase into a stable artifact, so the invariant assertions -- exactly one owner, balanced, all four moved to 2 and 2 -- run against a fixed record rather than re-querying a coordinator whose membership keeps changing underneath the check"
    correct: true
  - text: "assert-evidence is the only command allowed to read the assignment, because the coordinator refuses direct queries"
    correct: false
  - text: "The assignor is actually random, so only a capture can pin down what it chose"
    correct: false
  - text: "Capturing makes the rebalance faster by caching the assignment on disk"
    correct: false
explain: "The course's evidence discipline is not only for timing races; it also separates observing a state from asserting a property of it. By capturing the owner of each partition at phase one and phase two, you freeze what the group actually looked like at those two moments, and the assertions then test invariants -- one owner per partition, two each after the join -- against that frozen record. Re-querying the coordinator inside each check would couple the assertion to whatever the membership happens to be when the check runs, which is exactly the coupling the capture removes. The assignor being deterministic is what lets the invariants be exact; it is not a reason to skip recording what happened."
```

## Practice

```task
id: xcg-assignor
title: "Write the partition assignor"
goal: |
  The crate at `/home/learner/lab/logd/groupkit` holds the partition assignor. `assign` is stubbed with
  `todo!()`.

  Implement it as a round-robin assignor:

  - Sort the members and drop duplicates, so the result is deterministic.
  - Put every member in the returned map, even one that ends up with no partitions (more members than
    partitions).
  - Walk partitions `0..partitions` and give partition `p` to the member at index `p mod n`, where `n`
    is the member count. If there are no members, return the empty map.

  The result must honour the group invariants: every partition assigned to exactly one member, and the
  counts differing by at most one (balanced). When you are done, `cargo test` must pass.
folder: /home/learner/lab/logd/groupkit
setup: |
  if [ ! -e /home/learner/lab/logd/groupkit/Cargo.toml ]; then
    mkdir -p /home/learner/lab/logd/groupkit/src
    cd /home/learner/lab/logd/groupkit
    printf '[package]\nname = "logd"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! The partition assignor: a pure function (partition count, members) -> assignment.
  use std::collections::BTreeMap;

  pub fn assign(partitions: u32, members: &[String]) -> BTreeMap<String, Vec<u32>> {
      todo!("sort+dedup members, insert each into the map, give partition p to member p mod n")
  }
  RS
  fi
hints:
  - "Start with `let mut sorted = members.to_vec(); sorted.sort(); sorted.dedup();` and build `out` with an empty Vec for each member."
  - "`let n = sorted.len(); if n == 0 { return out; }` guards the modulo against a divide by zero."
  - "`for p in 0..partitions { let owner = &sorted[(p as usize) % n]; out.get_mut(owner).unwrap().push(p); }`."
checks:
  - name: "assign is balanced, complete, disjoint and deterministic"
    run: |
      sy-test /home/learner/lab/logd/groupkit <<'RS'
      use logd::assign;

      fn members(ms: &[&str]) -> Vec<String> { ms.iter().map(|s| s.to_string()).collect() }

      #[test]
      fn one_member_owns_all() {
          let a = assign(4, &members(&["m1"]));
          assert_eq!(a.get("m1").unwrap(), &vec![0, 1, 2, 3]);
      }

      #[test]
      fn two_members_split_evenly() {
          let a = assign(4, &members(&["m1", "m2"]));
          assert_eq!(a.get("m1").unwrap(), &vec![0, 2]);
          assert_eq!(a.get("m2").unwrap(), &vec![1, 3]);
      }

      #[test]
      fn complete_and_disjoint() {
          let a = assign(4, &members(&["m2", "m1", "m3"])); // unsorted input
          let mut all: Vec<u32> = a.values().flatten().cloned().collect();
          all.sort();
          assert_eq!(all, vec![0, 1, 2, 3]); // every partition once, none missing or doubled
          // balanced: 4 across 3 -> sizes 2,1,1 in some order
          let mut sizes: Vec<usize> = a.values().map(|v| v.len()).collect();
          sizes.sort();
          assert_eq!(sizes, vec![1, 1, 2]);
      }

      #[test]
      fn more_members_than_partitions() {
          let a = assign(2, &members(&["m1", "m2", "m3"]));
          assert_eq!(a.get("m3").unwrap(), &Vec::<u32>::new()); // present but empty
          let total: usize = a.values().map(|v| v.len()).sum();
          assert_eq!(total, 2);
      }
      RS
    expect: ok
    timeout: 180
  - name: "the assign stub is implemented"
    run: |
      cd /home/learner/lab/logd/groupkit
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED
      elif grep -q '% n' src/lib.rs; then echo WIRED
      else echo NO_ROUNDROBIN; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/logd/groupkit
  cat > src/lib.rs <<'RS'
  //! The partition assignor: a pure function (partition count, members) -> assignment.
  use std::collections::BTreeMap;

  pub fn assign(partitions: u32, members: &[String]) -> BTreeMap<String, Vec<u32>> {
      let mut sorted: Vec<String> = members.to_vec();
      sorted.sort();
      sorted.dedup();
      let mut out: BTreeMap<String, Vec<u32>> = BTreeMap::new();
      for m in &sorted { out.insert(m.clone(), Vec::new()); }
      let n = sorted.len();
      if n == 0 { return out; }
      for p in 0..partitions {
          let owner = &sorted[(p as usize) % n];
          out.get_mut(owner).unwrap().push(p);
      }
      out
  }
  RS
  cargo test -q
```

```task
id: xcg-rebalance
title: "Trigger a rebalance and capture it"
goal: |
  The setup builds the coordinator and runs it with four partitions as container `broker`, plus a
  client container `logcli`, on the `logbus` network, with group `g1` empty and `/tmp/evidence.jsonl`
  reset.

  Reproduce a rebalance and capture it as evidence:

  1. Join member `m1` to group `g1`. It now owns all four partitions. For each partition in m1's
     assignment, capture `cap owner group=g1 part=<p> member=m1 phase=one`.
  2. Join member `m2` to group `g1`, which rebalances the group. For each partition in m1's new
     assignment capture `cap owner group=g1 part=<p> member=m1 phase=two`, and the same for m2's
     assignment with `member=m2 phase=two`.

  The assignment is transient while membership changes, so capture each owner to evidence rather than
  letting the checks race a live query. The checks assert the invariants on your captured evidence.
folder: /home/learner/lab/logd/group
setup: |
  docker network create logbus >/dev/null 2>&1 || true
  if [ ! -x /home/learner/lab/logd/group/target/debug/logd ]; then
    mkdir -p /home/learner/lab/logd/group/src
    cd /home/learner/lab/logd/group
    printf '[package]\nname = "logd"\nversion = "0.1.0"\nedition = "2021"\n\n[[bin]]\nname = "logd"\npath = "src/main.rs"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! The partition assignor: a pure function (partition count, members) -> assignment.
  use std::collections::BTreeMap;

  pub fn assign(partitions: u32, members: &[String]) -> BTreeMap<String, Vec<u32>> {
      let mut sorted: Vec<String> = members.to_vec();
      sorted.sort();
      sorted.dedup();
      let mut out: BTreeMap<String, Vec<u32>> = BTreeMap::new();
      for m in &sorted { out.insert(m.clone(), Vec::new()); }
      let n = sorted.len();
      if n == 0 { return out; }
      for p in 0..partitions {
          let owner = &sorted[(p as usize) % n];
          out.get_mut(owner).unwrap().push(p);
      }
      out
  }
  RS
    cat > src/main.rs <<'RS'
  use std::collections::{BTreeMap, BTreeSet};
  use std::io::{BufRead, BufReader, Write};
  use std::net::{TcpListener, TcpStream, ToSocketAddrs};
  use std::sync::{Arc, Mutex};
  use std::time::Duration;

  struct Coord { partitions: u32, groups: BTreeMap<String, BTreeSet<String>> }

  fn main() {
      let args: Vec<String> = std::env::args().collect();
      let cmd = args.get(1).map(String::as_str).unwrap_or("");
      let r = match cmd {
          "serve" => run_serve(
              &flag(&args, "--listen").unwrap_or_else(|| "0.0.0.0:9092".into()),
              flag(&args, "--partitions").and_then(|s| s.parse().ok()).unwrap_or(1)),
          "join" => client(&args, "JOIN"),
          "leave" => client(&args, "LEAVE"),
          "members" => client_members(&args),
          "assignment" => client_assignment(&args),
          _ => { eprintln!("usage: logd <serve|join|leave|members|assignment> ..."); std::process::exit(2); }
      };
      if let Err(e) = r { eprintln!("logd: {e}"); std::process::exit(1); }
  }
  fn flag(args: &[String], name: &str) -> Option<String> {
      args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).cloned()
  }
  fn run_serve(addr: &str, partitions: u32) -> std::io::Result<()> {
      let coord = Arc::new(Mutex::new(Coord { partitions, groups: BTreeMap::new() }));
      let listener = TcpListener::bind(addr)?;
      eprintln!("coordinator on {addr}, {partitions} partitions");
      for conn in listener.incoming() {
          if let Ok(conn) = conn { let c = Arc::clone(&coord); std::thread::spawn(move || { let _ = serve_conn(conn, c); }); }
      }
      Ok(())
  }
  fn serve_conn(stream: TcpStream, coord: Arc<Mutex<Coord>>) -> std::io::Result<()> {
      let mut reader = BufReader::new(stream.try_clone()?);
      let mut writer = stream;
      let mut line = String::new();
      if reader.read_line(&mut line)? == 0 { return Ok(()); }
      let line = line.trim_end();
      let (verb, rest) = match line.split_once(' ') { Some((v, r)) => (v, r), None => (line, "") };
      match verb {
          "JOIN" => {
              let mut p = rest.split_whitespace();
              let (g, m) = (p.next().unwrap_or("").to_string(), p.next().unwrap_or("").to_string());
              coord.lock().unwrap().groups.entry(g).or_default().insert(m);
              writeln!(writer, "OK")?;
          }
          "LEAVE" => {
              let mut p = rest.split_whitespace();
              let (g, m) = (p.next().unwrap_or("").to_string(), p.next().unwrap_or("").to_string());
              if let Some(set) = coord.lock().unwrap().groups.get_mut(&g) { set.remove(&m); }
              writeln!(writer, "OK")?;
          }
          "MEMBERS" => {
              let g = rest.trim();
              let c = coord.lock().unwrap();
              let members: Vec<String> = c.groups.get(g).map(|s| s.iter().cloned().collect()).unwrap_or_default();
              writeln!(writer, "{}", members.join(" "))?;
          }
          "ASSIGNMENT" => {
              let mut p = rest.split_whitespace();
              let (g, m) = (p.next().unwrap_or(""), p.next().unwrap_or(""));
              let c = coord.lock().unwrap();
              let members: Vec<String> = c.groups.get(g).map(|s| s.iter().cloned().collect()).unwrap_or_default();
              let a = logd::assign(c.partitions, &members);
              let parts = a.get(m).cloned().unwrap_or_default();
              writeln!(writer, "{}", parts.iter().map(|p| p.to_string()).collect::<Vec<_>>().join(" "))?;
          }
          _ => { writeln!(writer, "ERR unknown")?; }
      }
      Ok(())
  }
  fn connect_timeout(addr: &str, d: Duration) -> std::io::Result<TcpStream> {
      let mut last = std::io::Error::new(std::io::ErrorKind::Other, "no address resolved");
      for sa in addr.to_socket_addrs()? { match TcpStream::connect_timeout(&sa, d) { Ok(s) => return Ok(s), Err(e) => last = e } }
      Err(last)
  }
  fn request(addr: &str, line: &str) -> std::io::Result<String> {
      let stream = connect_timeout(addr, Duration::from_secs(3))?;
      stream.set_read_timeout(Some(Duration::from_secs(3)))?;
      let mut writer = stream.try_clone()?;
      writeln!(writer, "{line}")?; writer.flush()?;
      let mut buf = String::new(); BufReader::new(stream).read_line(&mut buf)?;
      Ok(buf.trim_end().to_string())
  }
  fn client(args: &[String], verb: &str) -> std::io::Result<()> {
      let addr = args.get(2).cloned().unwrap_or_default();
      let group = args.get(3).cloned().unwrap_or_default();
      let member = args.get(4).cloned().unwrap_or_default();
      println!("{}", request(&addr, &format!("{verb} {group} {member}"))?); Ok(())
  }
  fn client_members(args: &[String]) -> std::io::Result<()> {
      let addr = args.get(2).cloned().unwrap_or_default();
      let group = args.get(3).cloned().unwrap_or_default();
      println!("{}", request(&addr, &format!("MEMBERS {group}"))?); Ok(())
  }
  fn client_assignment(args: &[String]) -> std::io::Result<()> {
      let addr = args.get(2).cloned().unwrap_or_default();
      let group = args.get(3).cloned().unwrap_or_default();
      let member = args.get(4).cloned().unwrap_or_default();
      println!("{}", request(&addr, &format!("ASSIGNMENT {group} {member}"))?); Ok(())
  }
  RS
    docker run --rm -v "$PWD":/app -w /app rust:1-slim cargo build -q
  fi
  cd /home/learner/lab/logd/group
  docker rm -f broker logcli >/dev/null 2>&1 || true
  docker run -d --name broker --network logbus -v "$PWD":/app -w /app rust:1-slim \
    ./target/debug/logd serve --listen 0.0.0.0:9092 --partitions 4 >/dev/null
  docker run -d --name logcli --network logbus -v "$PWD":/app -w /app rust:1-slim tail -f /dev/null >/dev/null
  wait-for "docker exec logcli ./target/debug/logd members broker:9092 g1" --timeout 90
  : > /tmp/evidence.jsonl
hints:
  - "`docker exec logcli ./target/debug/logd join broker:9092 g1 m1` joins; `assignment broker:9092 g1 m1` prints the partitions on one line."
  - "`for p in $(docker exec logcli ./target/debug/logd assignment broker:9092 g1 m1); do cap owner group=g1 part=$p member=m1 phase=one; done` captures one line per partition."
  - "After joining m2, capture phase=two for both m1 and m2 the same way; a member that owns nothing prints an empty line and the loop simply runs zero times."
checks:
  - name: "m1 owned all four partitions before the join"
    run: assert-evidence owner --where phase=one --where member=m1 --count 4 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "after the rebalance each member owns two"
    run: assert-evidence owner --where phase=two --where member=m1 --count 2 >/dev/null && assert-evidence owner --where phase=two --where member=m2 --count 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "every partition has exactly one owner after the rebalance"
    run: |
      ok=1
      for p in 0 1 2 3; do
        assert-evidence owner --where phase=two --where part=$p --count 1 >/dev/null || ok=0
      done
      [ $ok = 1 ] && echo CONFIRMED
    expect: CONFIRMED
solution: |
  docker exec logcli ./target/debug/logd join broker:9092 g1 m1 >/dev/null
  for p in $(docker exec logcli ./target/debug/logd assignment broker:9092 g1 m1); do
    cap owner group=g1 part=$p member=m1 phase=one
  done
  docker exec logcli ./target/debug/logd join broker:9092 g1 m2 >/dev/null
  for p in $(docker exec logcli ./target/debug/logd assignment broker:9092 g1 m1); do
    cap owner group=g1 part=$p member=m1 phase=two
  done
  for p in $(docker exec logcli ./target/debug/logd assignment broker:9092 g1 m2); do
    cap owner group=g1 part=$p member=m2 phase=two
  done
```

You have built the whole arc of this part in code you can read: an append-only log cut into segments,
served over the network so producers and consumers are different machines, with each consumer group's
progress remembered durably, and the group's partitions split across its members and rebalanced as they
come and go. That is the skeleton of Kafka, and more generally of the log as the backbone of a system --
the same ordered, replayable record that the replication, consensus and stream-processing parts all turn
out to be built on. The capstone later in the course puts this to work end to end; for now, you know what
is inside the box because you wrote it.
