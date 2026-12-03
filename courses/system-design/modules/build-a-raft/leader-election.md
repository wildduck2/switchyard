---
id: leader-election
title: "Leader election"
summary: "Raft turns the consensus problem you met in the last part into something you can build, and it starts by electing one leader that every other node follows. This lesson builds that election in Rust as a deterministic state machine: terms as a logical clock, a vote each node casts at most once per term, and an election timeout that makes a lonely follower stand for office. You drive three nodes forward tick by tick, watch exactly one win, and prove the safety property that defines the whole algorithm -- at most one leader per term."
minutes: 34
objectives:
  - "Explain why Raft funnels all decisions through a single elected leader, and what a term is"
  - "Implement the three roles -- follower, candidate, leader -- and the transitions between them"
  - "Cast a vote at most once per term, and grant it only to a candidate whose term is current"
  - "Drive an election deterministically and show exactly one leader emerges, with every node agreeing on the term"
  - "State and test the election safety property: at most one leader can be elected in a given term"
sources:
  - title: "In Search of an Understandable Consensus Algorithm (Raft, Ongaro, Ousterhout, 2014)"
    url: https://raft.github.io/raft.pdf
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
resources:
  - title: "The Raft website: visualization and the extended paper"
    url: https://raft.github.io/
    kind: reference
  - title: "Rust std -- enums and pattern matching"
    url: https://doc.rust-lang.org/book/ch06-00-enums.html
    kind: guide
---

The last part left you with consensus as an idea: a set of nodes agreeing on a value, or on an order,
in spite of a network that can lose and delay messages and nodes that can crash. It also left you with
a warning -- FLP says no algorithm can guarantee both safety and liveness in a purely asynchronous
system -- and the escape hatch, which is to lean on timeouts as a failure detector and accept that
progress depends on the network eventually behaving. Raft is the algorithm that takes that escape hatch
and turns it into something an ordinary engineer can implement, read, and reason about. This module
builds one, four lessons to a working Raft whose tests pass, and this first lesson builds the part
everything else rests on: electing a leader.

Raft's central design choice is to **funnel every decision through one leader**. Instead of letting any
node propose values and running a symmetric agreement protocol between equals -- which is what Paxos
does, and why Paxos is so hard to hold in your head -- Raft first elects a single leader, and from then
on all writes go through that leader. The leader decides the order, tells the followers, and the
followers obey. Agreement becomes almost boring: there is one source of truth, and the hard problems
shrink to two questions. How do we elect exactly one leader? And how do we make sure a new leader never
destroys what an old one promised? This lesson answers the first. The rest of the module answers the
second, which is where the real subtlety lives.

## The term is the clock

The single most important idea in Raft is the **term**. A term is a number that only ever goes up. Time
in Raft is divided into terms, each beginning with an election; a term has at most one leader, and some
terms have none (when an election fails to produce a winner, the next term simply begins). Every node
stores the latest term it has seen, and **every message carries the term of its sender**. That one rule
does an astonishing amount of work:

- A message from an *older* term is stale. The receiver rejects it and tells the sender the current
  term, so the sender can catch up and step down.
- A message from a *newer* term means the receiver has fallen behind. Whatever it was doing -- leading,
  campaigning -- it immediately reverts to follower and adopts the new term.

The term is a logical clock, in exactly the Lamport sense from the clocks part: it does not measure
wall-clock time, it measures *how many elections have happened*. It is the mechanism that lets a node
detect that its information is out of date without any node ever reading a shared clock. Hold onto this,
because almost every bug you could write in Raft is really a failure to respect the term.

## Three roles and the timeout that drives them

At any moment a node is in one of three roles.

```mermaid
stateDiagram-v2
  [*] --> Follower
  Follower --> Candidate: election timeout elapses, no leader heard
  Candidate --> Leader: receives votes from a majority
  Candidate --> Follower: discovers a current leader or a higher term
  Candidate --> Candidate: election timed out, start a new term
  Leader --> Follower: discovers a higher term
```

A **follower** is passive. It answers requests from leaders and candidates and otherwise waits. If it
goes too long without hearing from a leader -- its **election timeout** elapses -- it suspects there is
no leader and promotes itself to **candidate**. A candidate increments the term, votes for itself, and
asks every other node for a vote. If it collects votes from a majority of the cluster, it becomes
**leader** and starts sending heartbeats to shut down other elections. If instead it hears from a
legitimate leader (a message in a term at least as new as its own), it accepts that it lost and reverts
to follower.

The election timeout is the whole engine. In a real Raft each node picks its timeout *randomly* from a
range, so that nodes rarely time out at the same instant and split the vote; the randomness is what
makes elections terminate. We are building a **deterministic** simulation so the tests are repeatable,
so instead of randomizing we give each node a fixed timeout and let the shortest one win. Same
mechanism, no dice.

```mermaid
sequenceDiagram
  participant N1 as Node 1 (timeout 3)
  participant N2 as Node 2 (timeout 8)
  participant N3 as Node 3 (timeout 9)
  Note over N1,N3: all followers, term 0
  N1->>N1: timeout elapses, term 1, vote for self
  N1->>N2: RequestVote(term 1)
  N1->>N3: RequestVote(term 1)
  N2-->>N1: granted (term 1)
  N3-->>N1: granted (term 1)
  Note over N1: 2 of 3 votes = majority, become leader
  N1->>N2: Heartbeat(term 1)
  N1->>N3: Heartbeat(term 1)
  Note over N2,N3: reset timers, follow leader 1
```

## Majority is the quorum

A candidate needs votes from a **majority** of the cluster -- more than half of all nodes, counting
itself. For three nodes that is two; for five it is three. This is the same quorum arithmetic you
derived in the quorums module, and the reason it is a majority and not some other threshold is exactly
the overlap property: any two majorities of the same set share at least one member. That shared member
is the node that cannot vote for two different candidates in the same term, which is precisely what
stops two leaders from being elected in one term. Election safety is quorum overlap plus one-vote-per-term,
nothing more.

## Build it

Make a library crate. The `Node` is a pure state machine: you feed it ticks of the clock and messages
from other nodes, and it returns the messages it wants sent. It never touches the network or the clock
itself, which is exactly what makes it testable -- a test can play the role of the whole network and
advance time by hand. Read it, then we run it.

```console runnable
$ mkdir -p ~/lab/raft/election/src && cd ~/lab/raft/election
$ cat > Cargo.toml <<'EOF'
[package]
name = "raftcore"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
//! Raft leader election as a deterministic state machine. You feed it clock
//! ticks and incoming messages; it returns the messages it wants sent. No
//! threads, no sockets, no wall-clock time -- so a test can be the network.

use std::collections::HashSet;

pub type NodeId = u64;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Role {
    Follower,
    Candidate,
    Leader,
}

/// Every message carries the sender's term, Raft's logical clock. A message
/// from a higher term always wins and forces the receiver to step down.
#[derive(Clone, Debug, PartialEq)]
pub enum Msg {
    RequestVote { term: u64, candidate: NodeId },
    RequestVoteReply { term: u64, granted: bool },
    Heartbeat { term: u64, leader: NodeId },
    HeartbeatReply { term: u64 },
}

impl Msg {
    /// The term stamped on any message, so the receiver can compare it to its own.
    pub fn term(&self) -> u64 {
        match self {
            Msg::RequestVote { term, .. }
            | Msg::RequestVoteReply { term, .. }
            | Msg::Heartbeat { term, .. }
            | Msg::HeartbeatReply { term } => *term,
        }
    }
}

/// A message addressed from one node to another. The test harness routes these.
#[derive(Clone, Debug, PartialEq)]
pub struct Envelope {
    pub from: NodeId,
    pub to: NodeId,
    pub msg: Msg,
}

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
        Node {
            id,
            peers,
            role: Role::Follower,
            current_term: 0,
            voted_for: None,
            leader: None,
            election_elapsed: 0,
            election_timeout,
            votes: HashSet::new(),
        }
    }

    fn cluster_size(&self) -> usize {
        self.peers.len() + 1
    }

    /// A majority is strictly more than half, counting this node.
    fn is_majority(&self, n: usize) -> bool {
        n * 2 > self.cluster_size()
    }

    /// Advance the logical clock by one tick. A leader uses the tick to send a
    /// heartbeat; anyone else counts down to an election.
    pub fn tick(&mut self) -> Vec<Envelope> {
        if self.role == Role::Leader {
            return self.broadcast_heartbeat();
        }
        self.election_elapsed += 1;
        if self.election_elapsed >= self.election_timeout {
            self.become_candidate()
        } else {
            Vec::new()
        }
    }

    fn become_follower(&mut self, term: u64) {
        self.current_term = term;
        self.role = Role::Follower;
        self.voted_for = None;
        self.leader = None;
        self.votes.clear();
        self.election_elapsed = 0;
    }

    /// Stand for election: a new term, a vote for self, and a RequestVote to
    /// every peer. In a one-node cluster the self-vote is already a majority.
    fn become_candidate(&mut self) -> Vec<Envelope> {
        self.role = Role::Candidate;
        self.current_term += 1;
        self.voted_for = Some(self.id);
        self.leader = None;
        self.votes.clear();
        self.votes.insert(self.id);
        self.election_elapsed = 0;
        if self.is_majority(self.votes.len()) {
            return self.become_leader();
        }
        self.peers
            .iter()
            .map(|&p| Envelope {
                from: self.id,
                to: p,
                msg: Msg::RequestVote {
                    term: self.current_term,
                    candidate: self.id,
                },
            })
            .collect()
    }

    fn become_leader(&mut self) -> Vec<Envelope> {
        self.role = Role::Leader;
        self.leader = Some(self.id);
        self.broadcast_heartbeat()
    }

    fn broadcast_heartbeat(&self) -> Vec<Envelope> {
        self.peers
            .iter()
            .map(|&p| Envelope {
                from: self.id,
                to: p,
                msg: Msg::Heartbeat {
                    term: self.current_term,
                    leader: self.id,
                },
            })
            .collect()
    }

    /// Count a vote. A candidate that reaches a majority becomes leader at once.
    fn on_vote(&mut self, from: NodeId, term: u64, granted: bool) -> Vec<Envelope> {
        if self.role == Role::Candidate && term == self.current_term && granted {
            self.votes.insert(from);
            if self.is_majority(self.votes.len()) {
                return self.become_leader();
            }
        }
        Vec::new()
    }

    /// Handle one incoming message and return anything to send in response.
    pub fn step(&mut self, env: Envelope) -> Vec<Envelope> {
        let from = env.from;
        // Rule that underlies everything: a higher term wins. Adopt it and
        // revert to follower before doing anything else.
        if env.msg.term() > self.current_term {
            self.become_follower(env.msg.term());
        }
        match env.msg {
            Msg::RequestVote { term, candidate } => {
                let can_vote =
                    self.voted_for.is_none() || self.voted_for == Some(candidate);
                let granted = term == self.current_term && can_vote;
                if granted {
                    self.voted_for = Some(candidate);
                    self.election_elapsed = 0;
                }
                vec![Envelope {
                    from: self.id,
                    to: from,
                    msg: Msg::RequestVoteReply {
                        term: self.current_term,
                        granted,
                    },
                }]
            }
            Msg::RequestVoteReply { term, granted } => self.on_vote(from, term, granted),
            Msg::Heartbeat { term, leader } => {
                if term < self.current_term {
                    return vec![Envelope {
                        from: self.id,
                        to: from,
                        msg: Msg::HeartbeatReply {
                            term: self.current_term,
                        },
                    }];
                }
                self.role = Role::Follower;
                self.current_term = term;
                self.leader = Some(leader);
                self.election_elapsed = 0;
                vec![Envelope {
                    from: self.id,
                    to: from,
                    msg: Msg::HeartbeatReply {
                        term: self.current_term,
                    },
                }]
            }
            Msg::HeartbeatReply { .. } => Vec::new(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::VecDeque;

    /// Deliver a batch of messages until the cluster goes quiet, routing each
    /// to its addressee and queueing whatever that node emits. FIFO order makes
    /// the run deterministic.
    fn drain(nodes: &mut [Node], seed: Vec<Envelope>) {
        let mut q: VecDeque<Envelope> = seed.into_iter().collect();
        while let Some(env) = q.pop_front() {
            let to = env.to;
            let i = nodes.iter().position(|n| n.id == to).unwrap();
            for out in nodes[i].step(env) {
                q.push_back(out);
            }
        }
    }

    /// One tick of the whole cluster: tick each node, then deliver everything.
    fn step_cluster(nodes: &mut [Node], rounds: usize) {
        for _ in 0..rounds {
            let mut seed = Vec::new();
            for n in nodes.iter_mut() {
                seed.extend(n.tick());
            }
            drain(nodes, seed);
        }
    }

    #[test]
    fn one_leader_is_elected() {
        let mut nodes = vec![
            Node::new(1, vec![2, 3], 3),
            Node::new(2, vec![1, 3], 8),
            Node::new(3, vec![1, 2], 9),
        ];
        step_cluster(&mut nodes, 12);
        let leaders: Vec<&Node> = nodes.iter().filter(|n| n.role == Role::Leader).collect();
        assert_eq!(leaders.len(), 1, "exactly one leader");
        assert_eq!(leaders[0].id, 1, "the shortest timeout wins");
        let term = nodes[0].current_term;
        assert!(term >= 1);
        for n in &nodes {
            assert_eq!(n.current_term, term, "every node agrees on the term");
            assert_eq!(n.leader, Some(1), "every node follows leader 1");
        }
    }

    #[test]
    fn a_higher_term_demotes_a_leader() {
        let mut nodes = vec![
            Node::new(1, vec![2, 3], 3),
            Node::new(2, vec![1, 3], 8),
            Node::new(3, vec![1, 2], 9),
        ];
        step_cluster(&mut nodes, 12);
        assert_eq!(nodes[0].role, Role::Leader);
        // A message from a far higher term arrives; the leader must step down.
        let out = nodes[0].step(Envelope {
            from: 3,
            to: 1,
            msg: Msg::RequestVote { term: 99, candidate: 3 },
        });
        assert_eq!(nodes[0].role, Role::Follower);
        assert_eq!(nodes[0].current_term, 99);
        assert!(matches!(
            out[0].msg,
            Msg::RequestVoteReply { granted: true, .. }
        ));
    }
}
EOF
$ cargo test -q

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Read the first test slowly, because it is the whole lesson in motion. Three followers start at term 0.
Node 1 has the shortest timeout, so after three ticks it alone times out, jumps to term 1, votes for
itself, and sends `RequestVote` to the other two. Both are still at term 0, so the higher term pulls
them up to term 1 and, having voted for nobody yet this term, they grant. Node 1 now holds two of three
votes -- a majority -- and becomes leader, immediately heartbeating. The heartbeats reset the other
two's timers, so nodes 2 and 3 never get to run their own elections. The cluster settles with one
leader and a term everyone agrees on.

The second test isolates the term rule. A legitimately elected leader receives a single message stamped
with term 99. It does not argue, does not check whether that term is real -- it adopts the term and
reverts to follower on the spot. A leader that clings to its role after seeing a higher term is the
classic Raft bug, and it is the one the term rule exists to prevent.

## Why at most one leader per term

The safety property that makes election correct is: **in any given term, at most one node is ever
elected leader.** It falls out of two facts in the code above. First, each node sets `voted_for` and
will not grant a second vote in the same term -- `can_vote` is false once `voted_for` is set to someone
else. Second, a candidate needs a majority to win. Two different majorities of the same cluster must
share at least one node, and that shared node voted for only one candidate, so two candidates cannot
both reach a majority in one term. No timing assumption, no leader lease, just one vote per node per
term and the overlap of majorities -- the same overlap that made `R + W > N` work for quorums.

This is why a term with a *split vote* -- where no candidate reaches a majority -- simply produces no
leader, and the cluster moves on to the next term and tries again. Safety is never at risk; only
liveness is, and liveness is what the randomized timeout protects by making repeated splits unlikely.
Raft trades a possible wasted term for a dead-simple safety argument, and it is a good trade.

```quiz
id: le-term
question: "A follower at term 4 receives a RequestVote stamped term 7. Before it even decides whether to grant the vote, what must it do?"
options:
  - text: "Adopt term 7 and revert to follower (clearing its vote for the new term), because a message from a higher term always wins"
    correct: true
  - text: "Reject the message, because 7 is more than one greater than 4 and terms must advance by one"
    correct: false
  - text: "Keep term 4 and grant the vote only if it has not voted in term 4"
    correct: false
  - text: "Ask the other nodes whether term 7 is legitimate before acting on it"
    correct: false
explain: "The term is Raft's logical clock and the rule is unconditional: any message carrying a higher term means this node is behind, so it adopts that term and becomes a follower before processing the message. Terms do not have to advance by one at a node -- a node can miss several elections and jump forward. Only after adopting term 7 does it evaluate the vote, and since it has not voted in term 7 yet it may grant it. Clinging to term 4 here is exactly the bug the term rule prevents."
```

```quiz
id: le-majority
question: "In a five-node Raft cluster, why can two different nodes never both be elected leader in the same term?"
options:
  - text: "Election needs votes from a majority (three of five), and any two majorities overlap in at least one node, which voted for only one candidate that term"
    correct: true
  - text: "The node with the lowest id always wins ties, so only one can ever be elected"
    correct: false
  - text: "A leader holds a lease that physically blocks other elections until it expires"
    correct: false
  - text: "Candidates coordinate before the election to make sure only one of them stands"
    correct: false
explain: "Two majorities of a five-node set are two three-node subsets, and any two three-node subsets of five share at least one node. That shared node casts at most one vote per term, so it cannot help both candidates to a majority. This quorum-overlap argument, plus the one-vote-per-term rule, is the entire proof of election safety -- there is no lowest-id tiebreak, no lease, and no pre-election coordination. A term with no majority winner simply elects no leader and the cluster retries in the next term."
```

```quiz
id: le-timeout
question: "Our simulation gives each node a fixed election timeout instead of a random one. What does the randomness buy a real Raft that the fixed version gives up?"
options:
  - text: "Liveness: random timeouts make it unlikely that two followers time out together and split the vote, so elections terminate quickly; fixed timeouts are only for deterministic tests"
    correct: true
  - text: "Safety: without randomness two leaders could be elected in the same term"
    correct: false
  - text: "Nothing -- randomness is purely cosmetic and the two behave identically"
    correct: false
  - text: "Durability: random timeouts ensure votes are written to disk before they are sent"
    correct: false
explain: "Randomized timeouts are a liveness mechanism. If many followers used the same timeout they would often become candidates at the same instant, split the vote so no one reaches a majority, and repeat -- elections could fail to terminate, which is the FLP liveness problem showing through. Spreading the timeouts out means one node usually times out first, wins, and silences the rest with heartbeats. Safety never depends on the timeout: at most one leader per term holds no matter how the timeouts are chosen, which is exactly why a deterministic test can pin them."
```

```mistakes
- mistake: "Letting a leader stay leader after it sees a message from a higher term"
  fix: "The term is the arbiter. Any message whose term exceeds yours means you are stale: adopt the term and revert to follower immediately, before processing the message. A leader that keeps leading past a higher term is how you end up with two leaders giving conflicting orders."
- mistake: "Granting more than one vote per term"
  fix: "Record votedFor when you grant, and refuse any other candidate in that term. One vote per node per term is half the proof that only one leader can win; drop it and quorum overlap no longer saves you."
- mistake: "Treating a split vote as a failure to be prevented"
  fix: "A term with no majority winner is normal and safe -- it just elects no leader, and the cluster advances to the next term. Randomized timeouts make splits rare, but the algorithm is correct even when they happen; only progress is delayed, never safety."
- mistake: "Counting a majority as half the cluster rather than more than half"
  fix: "A majority is strictly more than half, counting yourself: two of three, three of five. Exactly half (one of two, two of four) is not a majority, which is why even node counts buy you nothing and clusters are sized odd."
```

## Practice

```task
id: xle-elect-a-leader
title: "Make the election run"
goal: |
  The crate at `/home/learner/lab/raft/election-task` is the election state machine from this lesson,
  with two methods stubbed with `todo!()`:

  - `become_candidate` -- stand for election: switch to candidate, increment the term, vote for self,
    reset the vote set to just this node and reset the election clock, become leader at once if the
    self-vote already makes a majority (a one-node cluster), otherwise return a `RequestVote` to every
    peer carrying the new term.
  - `on_vote` -- count an incoming granted vote: only while still a candidate and only for the current
    term, add the voter to the vote set, and become leader (returning its first heartbeats) the moment
    the set is a majority.

  Everything else -- the term rule, vote granting, heartbeats -- is already written. Implement the two
  methods so an election produces exactly one leader. When you are done, `cargo test` must pass.
folder: /home/learner/lab/raft/election-task
setup: |
  if [ ! -e /home/learner/lab/raft/election-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/raft/election-task/src
    cd /home/learner/lab/raft/election-task
    printf '[package]\nname = "raftcore"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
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
          self.current_term = term;
          self.role = Role::Follower;
          self.voted_for = None;
          self.leader = None;
          self.votes.clear();
          self.election_elapsed = 0;
      }

      fn become_candidate(&mut self) -> Vec<Envelope> {
          todo!("new term, vote self, reset votes to self, majority -> leader, else RequestVote to peers")
      }

      fn become_leader(&mut self) -> Vec<Envelope> {
          self.role = Role::Leader;
          self.leader = Some(self.id);
          self.broadcast_heartbeat()
      }

      fn broadcast_heartbeat(&self) -> Vec<Envelope> {
          self.peers.iter().map(|&p| Envelope { from: self.id, to: p,
              msg: Msg::Heartbeat { term: self.current_term, leader: self.id } }).collect()
      }

      fn on_vote(&mut self, from: NodeId, term: u64, granted: bool) -> Vec<Envelope> {
          todo!("if candidate && term == current && granted: record vote; majority -> become_leader")
      }

      pub fn step(&mut self, env: Envelope) -> Vec<Envelope> {
          let from = env.from;
          if env.msg.term() > self.current_term { self.become_follower(env.msg.term()); }
          match env.msg {
              Msg::RequestVote { term, candidate } => {
                  let can_vote = self.voted_for.is_none() || self.voted_for == Some(candidate);
                  let granted = term == self.current_term && can_vote;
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
                  self.role = Role::Follower;
                  self.current_term = term;
                  self.leader = Some(leader);
                  self.election_elapsed = 0;
                  vec![Envelope { from: self.id, to: from,
                      msg: Msg::HeartbeatReply { term: self.current_term } }]
              }
              Msg::HeartbeatReply { .. } => Vec::new(),
          }
      }
  }
  RS
  fi
hints:
  - "become_candidate: self.role = Role::Candidate; self.current_term += 1; self.voted_for = Some(self.id); self.leader = None; self.votes.clear(); self.votes.insert(self.id); self.election_elapsed = 0;"
  - "Still in become_candidate: if self.is_majority(self.votes.len()) { return self.become_leader(); } then map over self.peers building a RequestVote Envelope to each."
  - "on_vote: if self.role == Role::Candidate && term == self.current_term && granted { self.votes.insert(from); if self.is_majority(self.votes.len()) { return self.become_leader(); } } then Vec::new()."
checks:
  - name: "an election elects exactly one leader and everyone agrees on it"
    run: |
      sy-test /home/learner/lab/raft/election-task <<'RS'
      use raftcore::*;
      use std::collections::VecDeque;

      fn drain(nodes: &mut [Node], seed: Vec<Envelope>) {
          let mut q: VecDeque<Envelope> = seed.into_iter().collect();
          while let Some(env) = q.pop_front() {
              let to = env.to;
              let i = nodes.iter().position(|n| n.id == to).unwrap();
              for out in nodes[i].step(env) { q.push_back(out); }
          }
      }
      fn run(nodes: &mut [Node], rounds: usize) {
          for _ in 0..rounds {
              let mut seed = Vec::new();
              for n in nodes.iter_mut() { seed.extend(n.tick()); }
              drain(nodes, seed);
          }
      }

      #[test]
      fn elects_one_leader() {
          let mut nodes = vec![
              Node::new(1, vec![2, 3], 3),
              Node::new(2, vec![1, 3], 8),
              Node::new(3, vec![1, 2], 9),
          ];
          run(&mut nodes, 12);
          let leaders: Vec<&Node> = nodes.iter().filter(|n| n.role == Role::Leader).collect();
          assert_eq!(leaders.len(), 1);
          assert_eq!(leaders[0].id, 1);
          let term = nodes[0].current_term;
          for n in &nodes {
              assert_eq!(n.current_term, term);
              assert_eq!(n.leader, Some(1));
          }
      }

      #[test]
      fn single_node_elects_itself() {
          let mut only = Node::new(1, vec![], 2);
          // no peers: the self-vote is already a majority of one
          for _ in 0..3 { only.tick(); }
          assert_eq!(only.role, Role::Leader);
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stubbed methods are implemented"
    run: |
      cd /home/learner/lab/raft/election-task
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo WIRED; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/raft/election-task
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
          self.current_term = term;
          self.role = Role::Follower;
          self.voted_for = None;
          self.leader = None;
          self.votes.clear();
          self.election_elapsed = 0;
      }

      fn become_candidate(&mut self) -> Vec<Envelope> {
          self.role = Role::Candidate;
          self.current_term += 1;
          self.voted_for = Some(self.id);
          self.leader = None;
          self.votes.clear();
          self.votes.insert(self.id);
          self.election_elapsed = 0;
          if self.is_majority(self.votes.len()) { return self.become_leader(); }
          self.peers.iter().map(|&p| Envelope { from: self.id, to: p,
              msg: Msg::RequestVote { term: self.current_term, candidate: self.id } }).collect()
      }

      fn become_leader(&mut self) -> Vec<Envelope> {
          self.role = Role::Leader;
          self.leader = Some(self.id);
          self.broadcast_heartbeat()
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
                  let can_vote = self.voted_for.is_none() || self.voted_for == Some(candidate);
                  let granted = term == self.current_term && can_vote;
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
                  self.role = Role::Follower;
                  self.current_term = term;
                  self.leader = Some(leader);
                  self.election_elapsed = 0;
                  vec![Envelope { from: self.id, to: from,
                      msg: Msg::HeartbeatReply { term: self.current_term } }]
              }
              Msg::HeartbeatReply { .. } => Vec::new(),
          }
      }
  }
  RS
  cargo test -q
```

You have one elected leader and a cluster that agrees who it is. That is the easy half of consensus.
The leader is now a single point through which all writes can flow, and the next lesson gives it
something to do: a replicated log, shipped from the leader to the followers one entry at a time, with a
commit rule that only counts an entry as safe once a majority holds it.
