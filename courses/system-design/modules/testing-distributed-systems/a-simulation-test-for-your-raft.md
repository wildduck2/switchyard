---
id: a-simulation-test-for-your-raft
title: "A simulation test for your Raft"
summary: "The Raft you built earlier in this part is a pure state machine -- you feed it clock ticks and messages and it hands back the messages it wants sent, touching no socket and no real clock. That is exactly the shape deterministic simulation testing demands, so your Raft was born simulable. This lesson wraps it in a seeded simulated network that reorders, drops and partitions messages, checks the core safety property after every event, and searches thousands of seeds for a violation. Because the whole run is a pure function of the seed, a seed that finds a bug replays the identical history every time, so you can step straight to the event where safety broke. You do this against a deliberately broken Raft, watch the simulator catch it, and then fix the one line that restores safety across every seed."
minutes: 36
objectives:
  - "Explain why a pure state-machine Raft -- no threads, no sockets, no wall-clock -- is simulable by construction"
  - "Build a seeded simulated network that ticks nodes and delivers, reorders, drops and partitions messages from one generator"
  - "Check the safety property 'at most one leader per term' after every simulated event"
  - "Search a range of seeds for a safety violation and understand why a correct Raft survives all of them"
  - "Reproduce a failing seed exactly and read the step index where safety first broke"
  - "Find and fix the one rule -- a vote granted without respecting voted_for -- whose removal lets two leaders share a term"
sources:
  - title: "In Search of an Understandable Consensus Algorithm (Raft, Ongaro and Ousterhout)"
    url: https://raft.github.io/raft.pdf
  - title: "FoundationDB: testing"
    url: https://apple.github.io/foundationdb/testing.html
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus"
    url: https://dataintensive.net/
resources:
  - title: "The Raft website: the extended paper and a visualization"
    url: https://raft.github.io/
    kind: reference
  - title: "TigerBeetle documentation -- the simulator"
    url: https://docs.tigerbeetle.com/
    kind: docs
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

The last lesson argued that deterministic simulation testing is bought at a price: the system has to be
written so its clock, its concurrency and its I/O are all injectable, with no ambient nondeterminism
leaking in. That sounds like a tall order until you look back at the Raft you built earlier in this
part. Its `Node` is a pure state machine: `tick` advances a logical clock by one and returns the
messages the node wants sent; `step` consumes one incoming message and returns the replies. It never
opens a socket, never reads the wall clock, never spawns a thread. All the real-world coupling -- the
network, the timers, the concurrency -- was pushed *out* of the node and into whatever drives it.

That design decision, which earlier was justified only as "it makes the node easy to unit-test," turns
out to be the whole ballgame. Because the node is a pure function of its inputs, **you can be the
network**, and you can be a seeded, deterministic network. Feed the same seed and every node receives
the same messages in the same order at the same logical time, so the entire cluster's behaviour is a
pure function of the seed. Your Raft was born simulable. This lesson collects on that.

## The property worth checking

Raft makes several safety promises, but the cleanest one to check in a simulator -- and the one that
catches the most devastating bugs -- is **election safety: at most one leader can be elected in a given
term.** If that ever fails, you have two nodes that both believe they are leader for the same term,
each accepting writes, each telling followers a different history. That is split brain, the failure
that loses committed data, and it is the exact thing the term-plus-one-vote machinery exists to
prevent.

The property is cheap to check: after every event, scan the nodes and confirm that no two of them are
`Leader` with the same `current_term`. Note what it does *not* forbid -- two leaders in *different*
terms is normal and expected, because an old leader partitioned away still thinks it leads its old term
while a new one leads the new term. Safety is about a single term, and the checker must be precise
about that or it will cry wolf on healthy runs.

```mermaid
stateDiagram-v2
  [*] --> Follower
  Follower --> Candidate: election timeout
  Candidate --> Leader: majority of votes this term
  Candidate --> Follower: sees a higher term
  Leader --> Follower: sees a higher term
  note right of Candidate
    One vote per node per term is
    what makes two majorities in one
    term impossible -- so one leader
    per term. Break that rule and
    the simulator finds split brain.
  end note
```

## The simulated network

Here is the harness. It owns the nodes and an in-flight message pool, and a seeded generator decides,
at each event, whether to tick a node, deliver a pending message (in a seeded order, which models
reordering and variable delay), drop a delivery, or toggle a partition between two nodes. Every choice
comes from the one `Rng`, so the run is reproducible. Build the crate -- it is your Raft from the
consensus part with the simulator added below it -- and read the simulator carefully, because it is the
reusable part.

```sh runnable
mkdir -p ~/lab/raft/sim/src && cd ~/lab/raft/sim
cat > Cargo.toml <<'EOF'
[package]
name = "raftsim"
version = "0.1.0"
edition = "2021"

[[bin]]
name = "raftsim"
path = "src/main.rs"

[dependencies]
EOF
cat > src/lib.rs <<'EOF'
//! Raft as a pure state machine (from the consensus part), plus a seeded
//! simulated network. The whole run is a function of the seed.
use std::collections::HashSet;

pub type NodeId = u64;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Role { Follower, Candidate, Leader }

#[derive(Clone, Debug, PartialEq)]
pub enum Msg {
    RequestVote { term: u64, candidate: NodeId },
    RequestVoteReply { term: u64, granted: bool },
    Heartbeat { term: u64, leader: NodeId },
    HeartbeatReply { term: u64 },
}

impl Msg {
    pub fn term(&self) -> u64 {
        match self {
            Msg::RequestVote { term, .. }
            | Msg::RequestVoteReply { term, .. }
            | Msg::Heartbeat { term, .. }
            | Msg::HeartbeatReply { term } => *term,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Envelope { pub from: NodeId, pub to: NodeId, pub msg: Msg }

pub struct Node {
    pub id: NodeId,
    pub peers: Vec<NodeId>,
    pub role: Role,
    pub current_term: u64,
    pub voted_for: Option<NodeId>,
    pub leader: Option<NodeId>,
    pub election_elapsed: u64,
    pub election_timeout: u64,
    votes: HashSet<NodeId>,
}

impl Node {
    pub fn new(id: NodeId, peers: Vec<NodeId>, election_timeout: u64) -> Node {
        Node { id, peers, role: Role::Follower, current_term: 0, voted_for: None,
            leader: None, election_elapsed: 0, election_timeout, votes: HashSet::new() }
    }
    fn cluster_size(&self) -> usize { self.peers.len() + 1 }
    fn is_majority(&self, n: usize) -> bool { n * 2 > self.cluster_size() }
    pub fn tick(&mut self) -> Vec<Envelope> {
        if self.role == Role::Leader { return self.broadcast_heartbeat(); }
        self.election_elapsed += 1;
        if self.election_elapsed >= self.election_timeout { self.become_candidate() }
        else { Vec::new() }
    }
    fn become_follower(&mut self, term: u64) {
        self.current_term = term; self.role = Role::Follower; self.voted_for = None;
        self.leader = None; self.votes.clear(); self.election_elapsed = 0;
    }
    fn become_candidate(&mut self) -> Vec<Envelope> {
        self.role = Role::Candidate; self.current_term += 1; self.voted_for = Some(self.id);
        self.leader = None; self.votes.clear(); self.votes.insert(self.id);
        self.election_elapsed = 0;
        if self.is_majority(self.votes.len()) { return self.become_leader(); }
        self.peers.iter().map(|&p| Envelope { from: self.id, to: p,
            msg: Msg::RequestVote { term: self.current_term, candidate: self.id } }).collect()
    }
    fn become_leader(&mut self) -> Vec<Envelope> {
        self.role = Role::Leader; self.leader = Some(self.id); self.broadcast_heartbeat()
    }
    fn broadcast_heartbeat(&self) -> Vec<Envelope> {
        self.peers.iter().map(|&p| Envelope { from: self.id, to: p,
            msg: Msg::Heartbeat { term: self.current_term, leader: self.id } }).collect()
    }
    fn on_vote(&mut self, from: NodeId, term: u64, granted: bool) -> Vec<Envelope> {
        if self.role == Role::Candidate && term == self.current_term && granted {
            self.votes.insert(from);
            if self.is_majority(self.votes.len()) { return self.become_leader(); }
        }
        Vec::new()
    }
    pub fn step(&mut self, env: Envelope) -> Vec<Envelope> {
        let from = env.from;
        if env.msg.term() > self.current_term { self.become_follower(env.msg.term()); }
        match env.msg {
            Msg::RequestVote { term, candidate } => {
                let granted = term == self.current_term && (self.voted_for.is_none() || self.voted_for == Some(candidate));
                if granted { self.voted_for = Some(candidate); self.election_elapsed = 0; }
                vec![Envelope { from: self.id, to: from,
                    msg: Msg::RequestVoteReply { term: self.current_term, granted } }]
            }
            Msg::RequestVoteReply { term, granted } => self.on_vote(from, term, granted),
            Msg::Heartbeat { term, leader } => {
                if term < self.current_term {
                    return vec![Envelope { from: self.id, to: from,
                        msg: Msg::HeartbeatReply { term: self.current_term } }];
                }
                self.role = Role::Follower; self.current_term = term;
                self.leader = Some(leader); self.election_elapsed = 0;
                vec![Envelope { from: self.id, to: from,
                    msg: Msg::HeartbeatReply { term: self.current_term } }]
            }
            Msg::HeartbeatReply { .. } => Vec::new(),
        }
    }
}

// ---------------------------------------------------------------------------
// The seeded simulated network. This is the reusable part.
// ---------------------------------------------------------------------------

/// A seeded xorshift64* generator -- the single source of all nondeterminism.
pub struct Rng(u64);
impl Rng {
    pub fn new(seed: u64) -> Rng { Rng(seed ^ 0x9E37_79B9_7F4A_7C15) }
    pub fn next_u64(&mut self) -> u64 {
        let mut x = self.0; x ^= x >> 12; x ^= x << 25; x ^= x >> 27;
        self.0 = x; x.wrapping_mul(0x2545_F491_4F6C_DD1D)
    }
    pub fn below(&mut self, n: u64) -> u64 { self.next_u64() % n }
    pub fn chance(&mut self, pct: u64) -> bool { self.below(100) < pct }
}

pub struct Sim {
    pub nodes: Vec<Node>,
    inflight: Vec<Envelope>,
    partitioned: Vec<(NodeId, NodeId)>,
    rng: Rng,
}

impl Sim {
    /// Build an n-node cluster. Election timeouts are drawn from the seed, so
    /// nodes stand for election at different simulated steps.
    pub fn new(seed: u64, n: usize) -> Sim {
        let mut rng = Rng::new(seed);
        let ids: Vec<NodeId> = (1..=n as u64).collect();
        let mut nodes = Vec::new();
        for &id in &ids {
            let peers: Vec<NodeId> = ids.iter().cloned().filter(|&p| p != id).collect();
            let timeout = 3 + rng.below(6);
            nodes.push(Node::new(id, peers, timeout));
        }
        Sim { nodes, inflight: Vec::new(), partitioned: Vec::new(), rng }
    }
    fn linked(&self, a: NodeId, b: NodeId) -> bool {
        !self.partitioned.iter().any(|&(x, y)| (x == a && y == b) || (x == b && y == a))
    }
    fn index(&self, id: NodeId) -> usize { self.nodes.iter().position(|n| n.id == id).unwrap() }
    fn enqueue(&mut self, out: Vec<Envelope>) {
        for e in out { if self.linked(e.from, e.to) { self.inflight.push(e); } }
    }
    fn toggle_partition(&mut self) {
        if !self.partitioned.is_empty() && self.rng.chance(50) {
            let k = self.rng.below(self.partitioned.len() as u64) as usize;
            self.partitioned.remove(k); // heal a link
        } else {
            let a = self.nodes[self.rng.below(self.nodes.len() as u64) as usize].id;
            let b = self.nodes[self.rng.below(self.nodes.len() as u64) as usize].id;
            if a != b && self.linked(a, b) { self.partitioned.push((a, b)); }
        }
    }
    /// Advance by one seeded event: toggle a partition, tick a node, or
    /// deliver a pending message (possibly dropping it).
    pub fn step(&mut self) {
        if self.rng.chance(5) { self.toggle_partition(); }
        let do_tick = self.inflight.is_empty() || self.rng.chance(40);
        if do_tick {
            let i = self.rng.below(self.nodes.len() as u64) as usize;
            let out = self.nodes[i].tick();
            self.enqueue(out);
        } else {
            let j = self.rng.below(self.inflight.len() as u64) as usize;
            let env = self.inflight.remove(j);
            if self.rng.chance(10) { return; }             // nemesis drops this delivery
            if !self.linked(env.from, env.to) { return; }  // cut while in flight
            let i = self.index(env.to);
            let out = self.nodes[i].step(env);
            self.enqueue(out);
        }
    }
    /// Election safety: no two leaders share a term. Different terms are fine.
    pub fn one_leader_per_term(&self) -> bool {
        let mut terms: Vec<u64> = Vec::new();
        for n in &self.nodes {
            if n.role == Role::Leader {
                if terms.contains(&n.current_term) { return false; }
                terms.push(n.current_term);
            }
        }
        true
    }
    /// Run up to `steps` events; return the step of the first safety violation,
    /// or None. A pure function of the seed the Sim was built with.
    pub fn run_until_violation(&mut self, steps: usize) -> Option<usize> {
        for step in 0..steps {
            self.step();
            if !self.one_leader_per_term() { return Some(step); }
        }
        None
    }
}

/// Search seeds 0..seeds for one that violates safety; return (seed, step).
pub fn find_bug(seeds: u64, steps: usize, n: usize) -> Option<(u64, usize)> {
    for s in 0..seeds {
        let mut sim = Sim::new(s, n);
        if let Some(step) = sim.run_until_violation(steps) { return Some((s, step)); }
    }
    None
}
EOF
cat > src/main.rs <<'EOF'
use raftsim::*;
fn main() {
    // Search 2000 seeds of a 3-node cluster, 300 events each, for a term with
    // two leaders. A correct Raft survives all of them.
    match find_bug(2000, 300, 3) {
        None => println!("no safety violation in 2000 seeds"),
        Some((seed, step)) => println!("VIOLATION at seed={} step={}", seed, step),
    }
}
EOF
cargo run -q
```

Running the search against your correct Raft finds nothing, and that is the result to understand:

```console runnable
$ cd ~/lab/raft/sim && cargo run -q
no safety violation in 2000 seeds
```

Two thousand seeds, each a different storm of reordered messages, dropped replies and flapping
partitions, and in none of them do two nodes ever lead the same term. That is not luck. It is the
one-vote-per-term rule doing its job: two candidates in term T would each need a majority, the
majorities must share a node, and that node voted at most once, so they cannot both win. The simulator
cannot find a counterexample because there is not one to find.

## Now break it, and watch the seed catch it

A clean test is only convincing if you have seen it fail. So introduce the classic Raft bug: grant a
vote without checking whether this node already voted this term. One clause removed, and a node will
vote for every candidate that asks, so two candidates in the same term can both collect a majority.
Patch a copy of the crate and run the same search.

```sh runnable
cd ~/lab/raft && rm -rf sim-buggy && cp -r sim sim-buggy && cd sim-buggy
# Remove the "have I already voted this term?" guard from vote granting.
sed -i 's/ && (self.voted_for.is_none() || self.voted_for == Some(candidate))//' src/lib.rs
cat > src/main.rs <<'EOF'
use raftsim::*;
fn main() {
    let (seed, step) = find_bug(5000, 400, 3).expect("the broken Raft should fail some seed");
    println!("found failing seed={} first violation at step={}", seed, step);
    // Replay that exact seed twice. Because the run is a pure function of the
    // seed, both reach the violation at the identical step.
    let mut a = Sim::new(seed, 3);
    let mut b = Sim::new(seed, 3);
    println!("replay a -> {:?}", a.run_until_violation(step + 1));
    println!("replay b -> {:?}", b.run_until_violation(step + 1));
}
EOF
cargo run -q
```

```console runnable
$ cd ~/lab/raft/sim-buggy && cargo run -q
found failing seed=2 first violation at step=27
replay a -> Some(27)
replay b -> Some(27)
```

The search now reports a seed and the exact step where two leaders first shared a term, and replaying
that seed twice lands on the identical step both times. That is the entire payoff of the method made
concrete. The bug was found by brute search over seeds, which a laptop does in a fraction of a second
and a fleet could do over a far larger space overnight. The reproduction is not a flaky rerun hoping
the timing lines up again -- it is the seed, and the seed is a complete, portable description of the
failing run. Hand the seed to a colleague and they see the same failure; keep the seed as a regression
test and it proves the fix forever.

To get from the seed to the line, you replay it and watch the state at the violating step: at step N,
two nodes are `Leader` with the same `current_term`, and winding back through the delivered envelopes
shows both of them collecting votes in that term from an overlapping set of nodes -- which is only
possible because a node granted a second vote it should have refused. The simulator did not just tell
you *that* safety broke; the deterministic replay lets you walk to *why*.

## The task: find the bug the simulator finds, and fix it

The crate in the task is the broken Raft -- the vote guard is gone, exactly as the `sed` above removed
it. The simulator will find a seed where two leaders share a term. Your job is to restore the rule so
that no seed can, across the whole search. This is the loop every simulation-tested system lives in:
the fuzzer finds a seed, the seed points you at the invariant that broke, and you fix the code until
every seed passes.

```task
id: sim-fix-the-vote
title: "Make every seed safe again"
goal: |
  The crate at `/home/learner/lab/raft/sim-task` is your Raft plus the seeded simulated network from
  this lesson, but with a bug: in `Node::step`, the `RequestVote` handler grants a vote without
  checking whether the node has already voted in this term. As a result a node will vote for every
  candidate that asks, so two candidates in the same term can each win a majority -- two leaders in one
  term, which is split brain.

  The simulator catches this: a search over seeds finds one whose history has two leaders sharing a
  term. Fix the vote-granting rule in `src/lib.rs` so that a node grants its vote in a term only if it
  has not already voted for a different candidate that term. Do not change the simulator or the safety
  check; fix the node.

  When you are done, no seed in the search may produce a violation, and the run must still be a pure
  function of its seed.
folder: /home/learner/lab/raft/sim-task
setup: |
  if [ ! -e /home/learner/lab/raft/sim-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/raft/sim-task/src
    cd /home/learner/lab/raft/sim-task
    printf '[package]\nname = "raftsim"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  use std::collections::HashSet;

  pub type NodeId = u64;

  #[derive(Clone, Copy, Debug, PartialEq, Eq)]
  pub enum Role { Follower, Candidate, Leader }

  #[derive(Clone, Debug, PartialEq)]
  pub enum Msg {
      RequestVote { term: u64, candidate: NodeId },
      RequestVoteReply { term: u64, granted: bool },
      Heartbeat { term: u64, leader: NodeId },
      HeartbeatReply { term: u64 },
  }

  impl Msg {
      pub fn term(&self) -> u64 {
          match self {
              Msg::RequestVote { term, .. }
              | Msg::RequestVoteReply { term, .. }
              | Msg::Heartbeat { term, .. }
              | Msg::HeartbeatReply { term } => *term,
          }
      }
  }

  #[derive(Clone, Debug, PartialEq)]
  pub struct Envelope { pub from: NodeId, pub to: NodeId, pub msg: Msg }

  pub struct Node {
      pub id: NodeId,
      pub peers: Vec<NodeId>,
      pub role: Role,
      pub current_term: u64,
      pub voted_for: Option<NodeId>,
      pub leader: Option<NodeId>,
      pub election_elapsed: u64,
      pub election_timeout: u64,
      votes: HashSet<NodeId>,
  }

  impl Node {
      pub fn new(id: NodeId, peers: Vec<NodeId>, election_timeout: u64) -> Node {
          Node { id, peers, role: Role::Follower, current_term: 0, voted_for: None,
              leader: None, election_elapsed: 0, election_timeout, votes: HashSet::new() }
      }
      fn cluster_size(&self) -> usize { self.peers.len() + 1 }
      fn is_majority(&self, n: usize) -> bool { n * 2 > self.cluster_size() }
      pub fn tick(&mut self) -> Vec<Envelope> {
          if self.role == Role::Leader { return self.broadcast_heartbeat(); }
          self.election_elapsed += 1;
          if self.election_elapsed >= self.election_timeout { self.become_candidate() }
          else { Vec::new() }
      }
      fn become_follower(&mut self, term: u64) {
          self.current_term = term; self.role = Role::Follower; self.voted_for = None;
          self.leader = None; self.votes.clear(); self.election_elapsed = 0;
      }
      fn become_candidate(&mut self) -> Vec<Envelope> {
          self.role = Role::Candidate; self.current_term += 1; self.voted_for = Some(self.id);
          self.leader = None; self.votes.clear(); self.votes.insert(self.id);
          self.election_elapsed = 0;
          if self.is_majority(self.votes.len()) { return self.become_leader(); }
          self.peers.iter().map(|&p| Envelope { from: self.id, to: p,
              msg: Msg::RequestVote { term: self.current_term, candidate: self.id } }).collect()
      }
      fn become_leader(&mut self) -> Vec<Envelope> {
          self.role = Role::Leader; self.leader = Some(self.id); self.broadcast_heartbeat()
      }
      fn broadcast_heartbeat(&self) -> Vec<Envelope> {
          self.peers.iter().map(|&p| Envelope { from: self.id, to: p,
              msg: Msg::Heartbeat { term: self.current_term, leader: self.id } }).collect()
      }
      fn on_vote(&mut self, from: NodeId, term: u64, granted: bool) -> Vec<Envelope> {
          if self.role == Role::Candidate && term == self.current_term && granted {
              self.votes.insert(from);
              if self.is_majority(self.votes.len()) { return self.become_leader(); }
          }
          Vec::new()
      }
      pub fn step(&mut self, env: Envelope) -> Vec<Envelope> {
          let from = env.from;
          if env.msg.term() > self.current_term { self.become_follower(env.msg.term()); }
          match env.msg {
              Msg::RequestVote { term, candidate } => {
                  // BUG: grants the vote whenever the term matches, ignoring that
                  // this node may already have voted for someone else this term.
                  let granted = term == self.current_term;
                  if granted { self.voted_for = Some(candidate); self.election_elapsed = 0; }
                  vec![Envelope { from: self.id, to: from,
                      msg: Msg::RequestVoteReply { term: self.current_term, granted } }]
              }
              Msg::RequestVoteReply { term, granted } => self.on_vote(from, term, granted),
              Msg::Heartbeat { term, leader } => {
                  if term < self.current_term {
                      return vec![Envelope { from: self.id, to: from,
                          msg: Msg::HeartbeatReply { term: self.current_term } }];
                  }
                  self.role = Role::Follower; self.current_term = term;
                  self.leader = Some(leader); self.election_elapsed = 0;
                  vec![Envelope { from: self.id, to: from,
                      msg: Msg::HeartbeatReply { term: self.current_term } }]
              }
              Msg::HeartbeatReply { .. } => Vec::new(),
          }
      }
  }

  pub struct Rng(u64);
  impl Rng {
      pub fn new(seed: u64) -> Rng { Rng(seed ^ 0x9E37_79B9_7F4A_7C15) }
      pub fn next_u64(&mut self) -> u64 {
          let mut x = self.0; x ^= x >> 12; x ^= x << 25; x ^= x >> 27;
          self.0 = x; x.wrapping_mul(0x2545_F491_4F6C_DD1D)
      }
      pub fn below(&mut self, n: u64) -> u64 { self.next_u64() % n }
      pub fn chance(&mut self, pct: u64) -> bool { self.below(100) < pct }
  }

  pub struct Sim {
      pub nodes: Vec<Node>,
      inflight: Vec<Envelope>,
      partitioned: Vec<(NodeId, NodeId)>,
      rng: Rng,
  }

  impl Sim {
      pub fn new(seed: u64, n: usize) -> Sim {
          let mut rng = Rng::new(seed);
          let ids: Vec<NodeId> = (1..=n as u64).collect();
          let mut nodes = Vec::new();
          for &id in &ids {
              let peers: Vec<NodeId> = ids.iter().cloned().filter(|&p| p != id).collect();
              let timeout = 3 + rng.below(6);
              nodes.push(Node::new(id, peers, timeout));
          }
          Sim { nodes, inflight: Vec::new(), partitioned: Vec::new(), rng }
      }
      fn linked(&self, a: NodeId, b: NodeId) -> bool {
          !self.partitioned.iter().any(|&(x, y)| (x == a && y == b) || (x == b && y == a))
      }
      fn index(&self, id: NodeId) -> usize { self.nodes.iter().position(|n| n.id == id).unwrap() }
      fn enqueue(&mut self, out: Vec<Envelope>) {
          for e in out { if self.linked(e.from, e.to) { self.inflight.push(e); } }
      }
      fn toggle_partition(&mut self) {
          if !self.partitioned.is_empty() && self.rng.chance(50) {
              let k = self.rng.below(self.partitioned.len() as u64) as usize;
              self.partitioned.remove(k);
          } else {
              let a = self.nodes[self.rng.below(self.nodes.len() as u64) as usize].id;
              let b = self.nodes[self.rng.below(self.nodes.len() as u64) as usize].id;
              if a != b && self.linked(a, b) { self.partitioned.push((a, b)); }
          }
      }
      pub fn step(&mut self) {
          if self.rng.chance(5) { self.toggle_partition(); }
          let do_tick = self.inflight.is_empty() || self.rng.chance(40);
          if do_tick {
              let i = self.rng.below(self.nodes.len() as u64) as usize;
              let out = self.nodes[i].tick();
              self.enqueue(out);
          } else {
              let j = self.rng.below(self.inflight.len() as u64) as usize;
              let env = self.inflight.remove(j);
              if self.rng.chance(10) { return; }
              if !self.linked(env.from, env.to) { return; }
              let i = self.index(env.to);
              let out = self.nodes[i].step(env);
              self.enqueue(out);
          }
      }
      pub fn one_leader_per_term(&self) -> bool {
          let mut terms: Vec<u64> = Vec::new();
          for n in &self.nodes {
              if n.role == Role::Leader {
                  if terms.contains(&n.current_term) { return false; }
                  terms.push(n.current_term);
              }
          }
          true
      }
      pub fn run_until_violation(&mut self, steps: usize) -> Option<usize> {
          for step in 0..steps {
              self.step();
              if !self.one_leader_per_term() { return Some(step); }
          }
          None
      }
  }
  RS
  fi
hints:
  - "The whole fix is in the `Msg::RequestVote` arm of `Node::step`: the `granted` computation."
  - "A node may grant its vote this term only if it has not voted, or already voted for this same candidate: `self.voted_for.is_none() || self.voted_for == Some(candidate)`."
  - "Rebuild the `granted` line as `term == self.current_term && (self.voted_for.is_none() || self.voted_for == Some(candidate))`."
  - "Do not touch the simulator or `one_leader_per_term`; the bug is in the node, and so is the fix."
checks:
  - name: "no seed elects two leaders in one term, across a search of 300 seeds"
    run: |
      sy-test /home/learner/lab/raft/sim-task <<'RS'
      use raftsim::*;

      #[test]
      fn election_safety_holds_for_every_seed() {
          for seed in 0u64..300 {
              let mut sim = Sim::new(seed, 3);
              assert!(
                  sim.run_until_violation(300).is_none(),
                  "seed {seed} produced two leaders in one term"
              );
          }
      }
      RS
    expect: ok
    timeout: 180
  - name: "the run is still a pure function of the seed -- a seed replays identically"
    run: |
      sy-test /home/learner/lab/raft/sim-task <<'RS'
      use raftsim::*;

      #[test]
      fn a_seed_replays_identically() {
          for seed in 0u64..60 {
              let mut a = Sim::new(seed, 3);
              let mut b = Sim::new(seed, 3);
              assert_eq!(
                  a.run_until_violation(300),
                  b.run_until_violation(300),
                  "seed {seed} did not replay identically"
              );
          }
      }
      RS
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/raft/sim-task
  sed -i 's/let granted = term == self.current_term;/let granted = term == self.current_term \&\& (self.voted_for.is_none() || self.voted_for == Some(candidate));/' src/lib.rs
  cargo build -q
```

## What you have built, and where it goes

You now have the full arc of the module in one crate. The node is a pure state machine, so it is
simulable. The simulator is a seeded network that reorders, drops and partitions messages from a single
generator, so a run is a pure function of its seed. The checker asserts election safety after every
event, so a violation is caught the instant it appears. And the search over seeds turns finding a bug
into a loop a machine runs unattended, with every failure reduced to a seed you can replay exactly.

This is a small simulator -- a toy network and a single safety property -- but nothing about the shape
changes as you grow it. Add log entries and check that a committed entry is never lost. Add a simulated
disk that tears writes and check that a node recovers correctly. Add swarm testing so each seed enables
a different mix of faults. Add buggify points in the node so the search explores unlikely-but-legal
timings. Every one of those is the same loop with a richer world and a stronger property, and it is
exactly how the systems you would trust with real money and real data -- FoundationDB, TigerBeetle --
are actually tested. The lesson to carry out of this part is that correctness in a distributed system
is not something you argue your way to once; it is something you search for, continuously, against a
world you can replay.

```quiz
id: sim-born-simulable
question: "Why is the Raft Node from the consensus part 'simulable by construction', while a Raft that opens its own sockets and reads the wall clock is not?"
options:
  - text: "The Node is a pure function of its inputs -- tick and step take ticks and messages and return messages, with no threads, sockets or wall-clock reads -- so a seeded driver can be the entire network and clock, making the run a function of the seed. A Node that does its own I/O and timing pulls in nondeterminism the seed cannot control"
    correct: true
  - text: "Because the Node is written in Rust, which is deterministic, whereas socket code in any language is not"
    correct: false
  - text: "Because the Node stores less state, so there is less to simulate"
    correct: false
  - text: "There is no difference; any Raft can be simulated by passing it a seed"
    correct: false
explain: "Deterministic simulation needs the clock, the concurrency and the I/O to be injectable, with nothing ambient leaking in. The pure state-machine Node pushed all of that out of itself: it advances a logical clock only when you call tick, and it sends and receives only through the Envelopes you hand it and it returns. So a seeded simulator supplies the time and the network, and the whole cluster becomes a function of the seed. A Node that opens sockets and calls the wall clock does its own nondeterministic I/O and timing, which no seed controls, so it cannot be driven deterministically without being rewritten."
```

```quiz
id: sim-property
question: "The checker asserts 'at most one leader per term' and explicitly allows two leaders in different terms. Why is that distinction essential?"
options:
  - text: "Two leaders in the same term is split brain, which Raft must prevent; but two leaders in different terms is normal -- an old leader partitioned away still thinks it leads its old term while a new one leads the new term -- so forbidding it would make the checker fail on healthy runs"
    correct: true
  - text: "There is no real distinction; the checker allows different terms only to run faster"
    correct: false
  - text: "Different-term leaders are also a bug, but a rarer one the checker ignores for simplicity"
    correct: false
  - text: "Raft never has two leaders at all, so the distinction never arises"
    correct: false
explain: "Raft's election safety is specifically per term: at most one leader can be elected in any given term. A stale leader that got partitioned off keeps believing it leads its term until it hears a higher term, so at any instant you can legitimately have two nodes that are Leader -- as long as their terms differ. That is not a bug; it resolves itself the moment the old leader hears the newer term. A checker that flagged different-term leaders would cry wolf on perfectly healthy runs. The dangerous case, and the only one the property forbids, is two leaders sharing one term."
```

```quiz
id: sim-one-vote
question: "Removing the guard so a node grants a vote even if it already voted this term lets the simulator find two leaders in one term. Why does that one change break election safety?"
options:
  - text: "Election safety rests on each node voting at most once per term: two majorities in a term must share a node, and a node that voted once cannot be in both. Let a node vote twice and two candidates can each gather a majority in the same term, so both become leader"
    correct: true
  - text: "The guard was what counted votes, so removing it makes vote counts random"
    correct: false
  - text: "Removing the guard makes the node skip incrementing its term, so terms collide"
    correct: false
  - text: "It breaks the logical clock, so timeouts fire at the wrong time"
    correct: false
explain: "The proof of one-leader-per-term is a counting argument: any two majorities of the cluster overlap in at least one node, and if every node grants at most one vote per term, that shared node cannot have voted for both candidates, so two candidates cannot both reach a majority in the same term. The single guard -- grant only if you have not already voted for someone else this term -- is what makes 'at most one vote per term' true. Delete it and a node happily votes for every asker, both candidates clear a majority, and both become leader for the same term. The simulator surfaces exactly that history."
```

```quiz
id: sim-replay
question: "The search prints a failing seed, and replaying that seed twice reaches the violation at the identical step. What has that bought you over a flaky failure in a real-timing test?"
options:
  - text: "The seed is a complete, portable description of the failing run: it reproduces on demand, on any machine, so you can debug it by replaying to the violating step, share it with a colleague, and keep it as a regression test that proves the fix forever"
    correct: true
  - text: "Nothing concrete; printing the seed is just for logging"
    correct: false
  - text: "It makes the test run faster, but the failure is still as hard to reproduce"
    correct: false
  - text: "It proves the bug is in the simulator rather than the node"
    correct: false
explain: "A real-timing test that fails leaves you with a schedule you cannot recreate, so you are reduced to guessing which interleaving caused it and rerunning in hope. A deterministic simulation gives you the seed, and the seed is the run: feed it back and you get the identical failure, step for step, every time and everywhere. That turns debugging into replaying to the violating step and reading the state, turns reproduction into a one-liner you can hand off, and turns the fix into something you can prove by checking that the formerly-failing seed now passes. The failure stops being an anecdote and becomes an artifact."
```

```mistakes
- mistake: "Checking safety only at the end of the run instead of after every event"
  fix: "A violation can appear and then heal -- two leaders share a term for a few events until one hears a higher term and steps down. Check the property after every step, so the instant it breaks is caught and its step index recorded. Checking only at the end misses transient violations, which are still bugs."
- mistake: "Writing the safety check as 'at most one leader', period"
  fix: "Two leaders in different terms is normal and transient in Raft; forbidding it makes the checker fail on healthy runs and trains you to ignore it. The property is at most one leader per term. Group leaders by current_term and only flag two sharing one term."
- mistake: "Letting any nondeterminism into the simulator -- real time, thread scheduling, or hash-map iteration order"
  fix: "The seed must be the only source of choices, or a failing seed will not reproduce. Draw every decision -- which node ticks, which message is delivered, whether it drops, which link partitions, every election timeout -- from the one seeded generator, and never iterate a structure whose order depends on addresses or a per-process seed in a way that affects behaviour."
- mistake: "Treating a green search as proof of correctness"
  fix: "A search that finds nothing has only told you no seed in the range you tried, with the faults you modelled and the property you checked, produced a violation. That is strong evidence, not a proof. Widen the seed range, model more faults with swarm testing, add buggify points, and check more properties. Simulation testing raises your confidence continuously; it does not end."
- mistake: "Finding a failing seed and not saving it"
  fix: "The failing seed is the most valuable output of the whole run -- it is the reproduction and the regression test. Record it, add it to a list of seeds the test always replays, and after the fix confirm that seed now passes. A bug found and not pinned to a seed can walk back in unnoticed."
```
