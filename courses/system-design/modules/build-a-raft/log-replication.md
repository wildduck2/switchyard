---
id: log-replication
title: "Log replication"
summary: "A leader is only useful if it can get work done, and in Raft the work is a replicated log: an ordered list of commands that every node holds identically. This lesson gives the leader a log and the AppendEntries RPC that ships it to followers, tracks how far each follower has caught up, and advances a commit index once a majority holds an entry. You replicate entries to three nodes, show a majority commits without waiting for the slowest, and watch a lagging follower catch up on the next heartbeat."
minutes: 36
objectives:
  - "Explain the replicated log: one ordered list of commands that every node applies in the same order"
  - "Implement AppendEntries with the log-matching consistency check on prevLogIndex and prevLogTerm"
  - "Track nextIndex and matchIndex per follower and back nextIndex off when a follower rejects"
  - "Advance the commit index to the highest entry stored on a majority, and carry it to followers"
  - "Show that a majority commits an entry without waiting for a lagging or unreachable follower"
sources:
  - title: "In Search of an Understandable Consensus Algorithm (Raft, Ongaro, Ousterhout, 2014)"
    url: https://raft.github.io/raft.pdf
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
resources:
  - title: "The Secret Lives of Data: Raft visualization"
    url: https://thesecretlivesofdata.com/raft/
    kind: reference
---

You have a leader. The point of having one is that it can impose an order on writes without asking
anyone's permission, and then make everyone else agree to that order. The object that carries the order
is the **replicated log**: an append-only list of entries, each a command plus the term in which it was
created, held in the same order on every node. If every node applies the same commands in the same
order to the same starting state, every node ends in the same state -- this is the state-machine
replication idea from the broadcast module, and the log is the total order it needs.

So replication in Raft is log shipping, exactly like the replication log you built two parts ago, with
one crucial difference: there the leader was trusted and the followers simply replayed. Here the leader
can change at any moment, and a new leader may have a different idea of what the log should contain. The
machinery in this lesson -- the consistency check, the per-follower cursors, the majority commit rule --
all exists so that the log stays consistent *across* leader changes. This lesson builds the happy path,
where one leader stays in charge; the next lesson is what keeps it correct when that is not true.

## One RPC does both jobs

Raft replicates with a single RPC, **AppendEntries**, and it is doing two jobs at once. It carries new
entries from the leader to a follower, and it is the heartbeat that keeps the leader in power -- an
AppendEntries with no entries is a heartbeat, and the same message resets the follower's election timer
either way. Folding heartbeat and replication into one message is one of Raft's small elegances: there
is no separate "I am still alive" protocol to get subtly wrong.

Every AppendEntries carries a consistency check. Before a follower accepts new entries at position
`prevLogIndex + 1`, the leader tells it what it believes is already there: the index and term of the
entry just before the new ones, as `prevLogIndex` and `prevLogTerm`. The follower accepts the new
entries only if its own log has an entry at `prevLogIndex` with exactly that term. This is the **log
matching property**, and it is load-bearing: if two logs agree on an entry's index and term, Raft
guarantees they agree on *every* entry up to that point, so checking one position vouches for the whole
prefix. When the check fails, the follower rejects, and the leader walks `nextIndex` for that follower
backward and tries again from an earlier point until it finds where the two logs last agreed.

```mermaid
sequenceDiagram
  participant L as Leader (log: a,b)
  participant F as Follower (log: a)
  L->>F: AppendEntries(prevIndex=1, prevTerm=1, entries=[b], commit=1)
  Note over F: has entry 1 with term 1 -> check passes
  F->>F: append b at index 2
  F-->>L: success, matchIndex=2
  Note over L: majority now holds b -> commitIndex=2
  L->>F: AppendEntries(prevIndex=2, prevTerm=1, entries=[], commit=2)
  Note over F: heartbeat carries commit=2 -> follower commits b
```

## Three cursors the leader keeps

For each follower the leader tracks two numbers. **nextIndex** is the index of the next entry it will
try to send that follower; it starts optimistically at the leader's last index plus one, and backs off
on rejection. **matchIndex** is the highest index the leader *knows* is replicated on that follower; it
starts at zero and only moves forward on a successful reply. The distinction matters: `nextIndex` is a
guess the leader uses to decide what to send, while `matchIndex` is a fact the leader has confirmed, and
only facts count toward commitment.

The third cursor is shared: **commitIndex**, the highest log entry known to be safely replicated. An
entry is **committed** once it is stored on a majority of the cluster; committed means it will survive
any sequence of failures the cluster can tolerate and will never be lost or reordered. The leader
computes commitIndex by looking for the highest index N such that a majority of matchIndex values
(counting its own log) are at least N. Because the entry is on a majority, and any future leader must be
elected by a majority, the two majorities overlap -- so a committed entry is guaranteed to be present in
the next leader's log. That overlap is the same one that gave you election safety, used again to make
commitment durable.

```mermaid
flowchart TB
  C[client: propose x=1] --> A["leader appends x=1 to its log<br/>at the current term"]
  A --> R["AppendEntries to each follower<br/>from that follower's nextIndex"]
  R --> M["replies move matchIndex forward"]
  M --> Q{"majority of matchIndex >= N?"}
  Q -->|yes| K["commitIndex = N<br/>(entry is now durable)"]
  Q -->|no| W[wait for more followers]
  K --> H["next AppendEntries carries<br/>the new commitIndex to followers"]
```

## Build it

This crate is the election crate grown a log. The heartbeat is now an AppendEntries with no entries, the
leader keeps the per-follower cursors, and a new `propose` method appends a client command and ships it.
Read it, then run it.

```console runnable
$ mkdir -p ~/lab/raft/replication/src && cd ~/lab/raft/replication
$ cat > Cargo.toml <<'EOF'
[package]
name = "raftcore"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
//! Raft with a replicated log. AppendEntries ships entries and serves as the
//! heartbeat; the leader advances a commit index once a majority holds an entry.

use std::collections::{HashMap, HashSet};

pub type NodeId = u64;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Role {
    Follower,
    Candidate,
    Leader,
}

/// One log entry: the term it was created in, and the command to apply.
#[derive(Clone, Debug, PartialEq)]
pub struct LogEntry {
    pub term: u64,
    pub command: String,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Msg {
    RequestVote { term: u64, candidate: NodeId },
    RequestVoteReply { term: u64, granted: bool },
    AppendEntries {
        term: u64,
        leader: NodeId,
        prev_log_index: u64,
        prev_log_term: u64,
        entries: Vec<LogEntry>,
        leader_commit: u64,
    },
    AppendEntriesReply {
        term: u64,
        success: bool,
        match_index: u64,
    },
}

impl Msg {
    pub fn term(&self) -> u64 {
        match self {
            Msg::RequestVote { term, .. }
            | Msg::RequestVoteReply { term, .. }
            | Msg::AppendEntries { term, .. }
            | Msg::AppendEntriesReply { term, .. } => *term,
        }
    }
}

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
    pub log: Vec<LogEntry>,
    pub commit_index: u64,
    pub election_elapsed: u64,
    pub election_timeout: u64,
    votes: HashSet<NodeId>,
    next_index: HashMap<NodeId, u64>,
    match_index: HashMap<NodeId, u64>,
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
            log: Vec::new(),
            commit_index: 0,
            election_elapsed: 0,
            election_timeout,
            votes: HashSet::new(),
            next_index: HashMap::new(),
            match_index: HashMap::new(),
        }
    }

    fn cluster_size(&self) -> usize {
        self.peers.len() + 1
    }
    fn is_majority(&self, n: usize) -> bool {
        n * 2 > self.cluster_size()
    }

    /// The highest log index, 1-based. Zero means an empty log.
    pub fn last_log_index(&self) -> u64 {
        self.log.len() as u64
    }

    /// The term of the entry at a 1-based index; 0 for the empty slot before entry 1.
    pub fn term_at(&self, index: u64) -> u64 {
        if index == 0 {
            return 0;
        }
        self.log.get((index - 1) as usize).map(|e| e.term).unwrap_or(0)
    }

    pub fn tick(&mut self) -> Vec<Envelope> {
        if self.role == Role::Leader {
            return self.broadcast_append();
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
        let last = self.last_log_index();
        self.next_index.clear();
        self.match_index.clear();
        for &p in &self.peers {
            self.next_index.insert(p, last + 1);
            self.match_index.insert(p, 0);
        }
        self.broadcast_append()
    }

    /// A client command enters the cluster here: the leader appends it to its
    /// own log at the current term, then replicates. A non-leader refuses.
    pub fn propose(&mut self, command: &str) -> Vec<Envelope> {
        if self.role != Role::Leader {
            return Vec::new();
        }
        self.log.push(LogEntry {
            term: self.current_term,
            command: command.to_string(),
        });
        self.broadcast_append()
    }

    /// Build one AppendEntries for a follower, starting from its nextIndex.
    /// With nothing new to send it is empty -- a heartbeat.
    fn append_to(&self, to: NodeId) -> Vec<Envelope> {
        let ni = self
            .next_index
            .get(&to)
            .copied()
            .unwrap_or(self.last_log_index() + 1);
        let prev = ni - 1;
        let entries: Vec<LogEntry> = self.log.get((prev as usize)..).unwrap_or(&[]).to_vec();
        vec![Envelope {
            from: self.id,
            to,
            msg: Msg::AppendEntries {
                term: self.current_term,
                leader: self.id,
                prev_log_index: prev,
                prev_log_term: self.term_at(prev),
                entries,
                leader_commit: self.commit_index,
            },
        }]
    }

    fn broadcast_append(&self) -> Vec<Envelope> {
        self.peers.iter().flat_map(|&p| self.append_to(p)).collect()
    }

    fn on_vote(&mut self, from: NodeId, term: u64, granted: bool) -> Vec<Envelope> {
        if self.role == Role::Candidate && term == self.current_term && granted {
            self.votes.insert(from);
            if self.is_majority(self.votes.len()) {
                return self.become_leader();
            }
        }
        Vec::new()
    }

    /// Follower side of AppendEntries: run the consistency check, append any new
    /// entries that are not already present, and adopt the leader's commit index.
    fn on_append(
        &mut self,
        from: NodeId,
        term: u64,
        leader: NodeId,
        prev_log_index: u64,
        prev_log_term: u64,
        entries: Vec<LogEntry>,
        leader_commit: u64,
    ) -> Vec<Envelope> {
        let reject = |me: &Node| {
            vec![Envelope {
                from: me.id,
                to: from,
                msg: Msg::AppendEntriesReply {
                    term: me.current_term,
                    success: false,
                    match_index: 0,
                },
            }]
        };
        if term < self.current_term {
            return reject(self);
        }
        // A valid leader for this term: follow it and reset the election timer.
        self.role = Role::Follower;
        self.current_term = term;
        self.leader = Some(leader);
        self.election_elapsed = 0;
        // Log-matching check: we must already hold prev_log_index at prev_log_term.
        if prev_log_index > self.last_log_index() || self.term_at(prev_log_index) != prev_log_term {
            return reject(self);
        }
        // Append new entries, deleting only a conflicting suffix (Raft 5.3).
        for (k, e) in entries.iter().enumerate() {
            let pos = prev_log_index + 1 + k as u64;
            if pos <= self.last_log_index() {
                if self.term_at(pos) != e.term {
                    self.log.truncate((pos - 1) as usize);
                    self.log.push(e.clone());
                }
            } else {
                self.log.push(e.clone());
            }
        }
        let new_last = prev_log_index + entries.len() as u64;
        if leader_commit > self.commit_index {
            self.commit_index = leader_commit.min(new_last);
        }
        vec![Envelope {
            from: self.id,
            to: from,
            msg: Msg::AppendEntriesReply {
                term: self.current_term,
                success: true,
                match_index: new_last,
            },
        }]
    }

    /// Leader side of a reply: move the follower's cursors, or back off on reject.
    fn on_append_reply(
        &mut self,
        from: NodeId,
        term: u64,
        success: bool,
        match_index: u64,
    ) -> Vec<Envelope> {
        if self.role != Role::Leader || term != self.current_term {
            return Vec::new();
        }
        if success {
            self.match_index.insert(from, match_index);
            self.next_index.insert(from, match_index + 1);
            self.advance_commit();
            Vec::new()
        } else {
            let ni = self.next_index.get(&from).copied().unwrap_or(1);
            self.next_index.insert(from, ni.saturating_sub(1).max(1));
            self.append_to(from)
        }
    }

    /// Advance commitIndex to the highest N held by a majority. (This lesson's
    /// rule; the safety lesson adds the term restriction it is missing.)
    fn advance_commit(&mut self) {
        let last = self.last_log_index();
        let mut n = self.commit_index + 1;
        while n <= last {
            let mut count = 1; // the leader itself holds entry n
            for p in &self.peers {
                if self.match_index.get(p).copied().unwrap_or(0) >= n {
                    count += 1;
                }
            }
            if self.is_majority(count) {
                self.commit_index = n;
            }
            n += 1;
        }
    }

    pub fn step(&mut self, env: Envelope) -> Vec<Envelope> {
        let from = env.from;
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
            Msg::AppendEntries {
                term,
                leader,
                prev_log_index,
                prev_log_term,
                entries,
                leader_commit,
            } => self.on_append(
                from,
                term,
                leader,
                prev_log_index,
                prev_log_term,
                entries,
                leader_commit,
            ),
            Msg::AppendEntriesReply {
                term,
                success,
                match_index,
            } => self.on_append_reply(from, term, success, match_index),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::VecDeque;

    fn drain(nodes: &mut [Node], seed: Vec<Envelope>, blocked: Option<NodeId>) {
        let mut q: VecDeque<Envelope> = seed
            .into_iter()
            .filter(|e| Some(e.to) != blocked && Some(e.from) != blocked)
            .collect();
        while let Some(env) = q.pop_front() {
            let to = env.to;
            let i = nodes.iter().position(|n| n.id == to).unwrap();
            for out in nodes[i].step(env) {
                if Some(out.to) != blocked && Some(out.from) != blocked {
                    q.push_back(out);
                }
            }
        }
    }

    fn run(nodes: &mut [Node], rounds: usize, blocked: Option<NodeId>) {
        for _ in 0..rounds {
            let mut seed = Vec::new();
            for n in nodes.iter_mut() {
                seed.extend(n.tick());
            }
            drain(nodes, seed, blocked);
        }
    }

    fn cluster() -> Vec<Node> {
        vec![
            Node::new(1, vec![2, 3], 3),
            Node::new(2, vec![1, 3], 8),
            Node::new(3, vec![1, 2], 9),
        ]
    }

    fn cmds(n: &Node) -> Vec<String> {
        n.log.iter().map(|e| e.command.clone()).collect()
    }

    #[test]
    fn entries_replicate_and_commit() {
        let mut nodes = cluster();
        run(&mut nodes, 6, None);
        assert_eq!(nodes[0].role, Role::Leader);
        let out = nodes[0].propose("x=1");
        drain(&mut nodes, out, None);
        let out = nodes[0].propose("y=2");
        drain(&mut nodes, out, None);
        run(&mut nodes, 2, None); // heartbeats carry the commit index to followers
        for n in &nodes {
            assert_eq!(cmds(n), vec!["x=1".to_string(), "y=2".to_string()]);
            assert_eq!(n.commit_index, 2);
        }
    }

    #[test]
    fn a_majority_commits_without_the_laggard() {
        let mut nodes = cluster();
        run(&mut nodes, 6, None);
        assert_eq!(nodes[0].role, Role::Leader);
        // node 3 is unreachable; node 1 and node 2 are a majority of three.
        let out = nodes[0].propose("x=1");
        drain(&mut nodes, out, Some(3));
        let out = nodes[0].propose("y=2");
        drain(&mut nodes, out, Some(3));
        assert_eq!(nodes[0].commit_index, 2, "committed on the 1+2 majority");
        assert!(nodes[2].log.is_empty(), "the laggard has nothing yet");
        // heal: node 3 catches up on the next heartbeats
        run(&mut nodes, 4, None);
        for n in &nodes {
            assert_eq!(cmds(n), vec!["x=1".to_string(), "y=2".to_string()]);
            assert_eq!(n.commit_index, 2);
        }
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

The first test is the happy path end to end. A leader is elected, two commands are proposed, and after
a couple of heartbeats every node holds the same two-entry log and every node's commit index is 2. The
leader committed as soon as it saw a majority of matchIndex reach each entry; the followers learned the
commit index from the leader_commit field on the next heartbeat, which is why the extra `run` ticks are
there. A follower never decides for itself that an entry is committed -- it is told.

The second test is the one worth dwelling on. Node 3 is cut off while two commands are proposed, and the
leader commits both anyway, because node 1 and node 2 are a majority of three. **Commitment does not
wait for every node; it waits for a majority.** This is the entire point of replicating to an odd number
of nodes: you can lose a minority and keep taking writes. When node 3 comes back, the next heartbeat's
consistency check lets it accept the whole log it missed in one go -- its log was empty, so `prevLogIndex`
of 0 matches trivially and the leader hands it everything. A follower that was only slightly behind would
be caught up by nextIndex backing off a step at a time until it hit the last entry the two logs shared.

## The commit rule has a hole

Look again at `advance_commit`. It advances the commit index to any entry a majority holds. That is
correct as long as one leader stays in charge for the whole run -- which is exactly the case these tests
exercise -- but it is subtly, dangerously wrong the moment leadership changes while old entries are still
uncommitted. A new leader can see an old entry on a majority and conclude it is committed, only for that
entry to be overwritten later. Raft fixes this with one extra condition on commitment and one restriction
on who may be elected, and getting those right is the difference between a Raft that looks correct in a
demo and one that actually is. That is the next lesson, and it is the heart of the algorithm.

```quiz
id: lr-consistency-check
question: "A follower receives AppendEntries with prevLogIndex=5, prevLogTerm=3. Its own log has 7 entries but the entry at index 5 has term 2. What does it do, and why?"
options:
  - text: "Reject the request; the leader then decrements nextIndex for this follower and retries from an earlier index until the logs are found to agree"
    correct: true
  - text: "Accept the entries and overwrite index 5 onward, since the leader is always right"
    correct: false
  - text: "Accept the entries at index 6 onward without touching index 5"
    correct: false
  - text: "Reply success with matchIndex=5, since it does have an entry there"
    correct: false
explain: "The consistency check requires the follower to hold prevLogIndex at exactly prevLogTerm. Index 5 exists but with term 2, not 3, so the logs disagree there and the follower rejects. On a rejection the leader walks nextIndex backward for that follower and retries from an earlier point, repeating until it finds the last index where the two logs match; from there it overwrites the follower's divergent suffix. This is how Raft repairs a follower whose log diverged under a previous leader, and it rests on the log-matching property: agreement at one index and term implies agreement on the whole prefix."
```

```quiz
id: lr-commit-majority
question: "In a five-node cluster the leader has replicated entry 8 to itself and two followers (three of five). Is entry 8 committed?"
options:
  - text: "Yes: three of five is a majority, so entry 8 is on enough nodes that any future leader must also have it, which is what committed means"
    correct: true
  - text: "No: an entry is committed only when all five nodes hold it"
    correct: false
  - text: "No: the leader must also wait for the two remaining followers to acknowledge before committing"
    correct: false
  - text: "Only if the two slow followers are in the same datacenter as the leader"
    correct: false
explain: "Committed means stored on a majority, not on everyone. Three of five is a majority, and that is sufficient because any future election also needs a majority, and two majorities of five overlap in at least one node -- so a committed entry is guaranteed to be in the next leader's log and can never be lost. Waiting for all five would sacrifice the whole benefit of replication: the cluster could not make progress while any single node was slow or down. The location of the nodes does not enter into it."
```

```quiz
id: lr-next-vs-match
question: "What is the difference between nextIndex and matchIndex for a follower, and which one is used to decide whether an entry is committed?"
options:
  - text: "nextIndex is the leader's guess of what to send next and backs off on rejection; matchIndex is the confirmed highest replicated index. Commitment counts matchIndex, because only confirmed facts make an entry durable"
    correct: true
  - text: "They are always equal, so it does not matter which one commitment uses"
    correct: false
  - text: "matchIndex is the guess and nextIndex is the confirmed value; commitment counts nextIndex"
    correct: false
  - text: "nextIndex is for heartbeats and matchIndex is for real entries; neither is used for commitment"
    correct: false
explain: "nextIndex starts optimistically at the leader's last index + 1 and is decremented until an AppendEntries succeeds -- it is a guess that drives what the leader sends. matchIndex starts at 0 and only advances when a follower confirms it has stored up to some index. Commitment must count matchIndex: an entry is committed when a majority have confirmed they hold it, and acting on the optimistic guess instead could commit an entry a follower does not actually have, which would break durability if the leader then failed."
```

```mistakes
- mistake: "Letting a follower commit an entry as soon as it appends it"
  fix: "A follower does not know whether an entry is on a majority -- only the leader does. The follower learns the commit index from the leader_commit field on a later AppendEntries and never advances it on its own. Commitment is a leader decision, carried to followers after the fact."
- mistake: "Overwriting a follower's whole log suffix on every AppendEntries"
  fix: "Delete only entries that actually conflict. Walk the incoming entries against your log; where the terms differ, truncate from there and append the rest; where they already match, leave them. Blindly truncating can throw away committed entries that a delayed or duplicate heartbeat happens to arrive before."
- mistake: "Advancing matchIndex from a rejected reply, or committing on nextIndex"
  fix: "Only a successful AppendEntries reply moves matchIndex forward; a rejection moves nextIndex backward instead. Commitment counts matchIndex, the confirmed value, never nextIndex, the optimistic guess."
- mistake: "Waiting for all followers before committing"
  fix: "An entry is committed once a majority hold it. Waiting for everyone means one slow or dead node stalls every write, which defeats the point of replication. Size the cluster odd and commit on the majority."
```

## Practice

```task
id: xlr-replicate-and-commit
title: "Replicate the log and commit on a majority"
goal: |
  The crate at `/home/learner/lab/raft/replication-task` is the Raft from this lesson, with the leader's
  commit rule and the follower's append logic stubbed with `todo!()`:

  - `advance_commit` -- walk every index above the current commit index up to the last; for each, count
    the leader plus every peer whose matchIndex reaches that index, and raise commitIndex to the highest
    such index that a majority hold.
  - `on_append` -- the follower side. Reject (success false, matchIndex 0) if the leader's term is behind
    ours. Otherwise follow the leader and reset the election clock; reject if the log-matching check on
    prevLogIndex/prevLogTerm fails; otherwise append the new entries (deleting only a conflicting suffix),
    adopt leader_commit clamped to the last new index, and reply success with the new last index.

  Everything else -- election, AppendEntries construction, the reply handler -- is already written.
  Implement the two methods so entries replicate and a majority commits. `cargo test` must pass.
folder: /home/learner/lab/raft/replication-task
setup: |
  if [ ! -e /home/learner/lab/raft/replication-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/raft/replication-task/src
    cd /home/learner/lab/raft/replication-task
    printf '[package]\nname = "raftcore"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  use std::collections::{HashMap, HashSet};

  pub type NodeId = u64;

  #[derive(Clone, Copy, Debug, PartialEq, Eq)]
  pub enum Role { Follower, Candidate, Leader }

  #[derive(Clone, Debug, PartialEq)]
  pub struct LogEntry { pub term: u64, pub command: String }

  #[derive(Clone, Debug, PartialEq)]
  pub enum Msg {
      RequestVote { term: u64, candidate: NodeId },
      RequestVoteReply { term: u64, granted: bool },
      AppendEntries { term: u64, leader: NodeId, prev_log_index: u64, prev_log_term: u64,
          entries: Vec<LogEntry>, leader_commit: u64 },
      AppendEntriesReply { term: u64, success: bool, match_index: u64 },
  }

  impl Msg {
      pub fn term(&self) -> u64 {
          match self {
              Msg::RequestVote { term, .. } | Msg::RequestVoteReply { term, .. }
              | Msg::AppendEntries { term, .. } | Msg::AppendEntriesReply { term, .. } => *term,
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
      pub log: Vec<LogEntry>,
      pub commit_index: u64,
      pub election_elapsed: u64,
      pub election_timeout: u64,
      votes: HashSet<NodeId>,
      next_index: HashMap<NodeId, u64>,
      match_index: HashMap<NodeId, u64>,
  }

  impl Node {
      pub fn new(id: NodeId, peers: Vec<NodeId>, election_timeout: u64) -> Node {
          Node { id, peers, role: Role::Follower, current_term: 0, voted_for: None, leader: None,
              log: Vec::new(), commit_index: 0, election_elapsed: 0, election_timeout,
              votes: HashSet::new(), next_index: HashMap::new(), match_index: HashMap::new() }
      }

      fn cluster_size(&self) -> usize { self.peers.len() + 1 }
      fn is_majority(&self, n: usize) -> bool { n * 2 > self.cluster_size() }

      pub fn last_log_index(&self) -> u64 { self.log.len() as u64 }
      pub fn term_at(&self, index: u64) -> u64 {
          if index == 0 { return 0; }
          self.log.get((index - 1) as usize).map(|e| e.term).unwrap_or(0)
      }

      pub fn tick(&mut self) -> Vec<Envelope> {
          if self.role == Role::Leader { return self.broadcast_append(); }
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
          let last = self.last_log_index();
          self.next_index.clear();
          self.match_index.clear();
          for &p in &self.peers { self.next_index.insert(p, last + 1); self.match_index.insert(p, 0); }
          self.broadcast_append()
      }

      pub fn propose(&mut self, command: &str) -> Vec<Envelope> {
          if self.role != Role::Leader { return Vec::new(); }
          self.log.push(LogEntry { term: self.current_term, command: command.to_string() });
          self.broadcast_append()
      }

      fn append_to(&self, to: NodeId) -> Vec<Envelope> {
          let ni = self.next_index.get(&to).copied().unwrap_or(self.last_log_index() + 1);
          let prev = ni - 1;
          let entries: Vec<LogEntry> = self.log.get((prev as usize)..).unwrap_or(&[]).to_vec();
          vec![Envelope { from: self.id, to, msg: Msg::AppendEntries {
              term: self.current_term, leader: self.id, prev_log_index: prev,
              prev_log_term: self.term_at(prev), entries, leader_commit: self.commit_index } }]
      }

      fn broadcast_append(&self) -> Vec<Envelope> {
          self.peers.iter().flat_map(|&p| self.append_to(p)).collect()
      }

      fn on_vote(&mut self, from: NodeId, term: u64, granted: bool) -> Vec<Envelope> {
          if self.role == Role::Candidate && term == self.current_term && granted {
              self.votes.insert(from);
              if self.is_majority(self.votes.len()) { return self.become_leader(); }
          }
          Vec::new()
      }

      fn on_append(&mut self, from: NodeId, term: u64, leader: NodeId, prev_log_index: u64,
          prev_log_term: u64, entries: Vec<LogEntry>, leader_commit: u64) -> Vec<Envelope> {
          todo!("reject if term < current; else follow leader + reset clock; reject if the \
                 prevLogIndex/prevLogTerm check fails; else append new entries (delete only a \
                 conflicting suffix), adopt leader_commit clamped to the new last index, reply success")
      }

      fn on_append_reply(&mut self, from: NodeId, term: u64, success: bool, match_index: u64) -> Vec<Envelope> {
          if self.role != Role::Leader || term != self.current_term { return Vec::new(); }
          if success {
              self.match_index.insert(from, match_index);
              self.next_index.insert(from, match_index + 1);
              self.advance_commit();
              Vec::new()
          } else {
              let ni = self.next_index.get(&from).copied().unwrap_or(1);
              self.next_index.insert(from, ni.saturating_sub(1).max(1));
              self.append_to(from)
          }
      }

      fn advance_commit(&mut self) {
          todo!("raise commit_index to the highest N <= last_log_index that the leader plus a \
                 majority of peers' match_index values hold")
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
              Msg::AppendEntries { term, leader, prev_log_index, prev_log_term, entries, leader_commit }
                  => self.on_append(from, term, leader, prev_log_index, prev_log_term, entries, leader_commit),
              Msg::AppendEntriesReply { term, success, match_index }
                  => self.on_append_reply(from, term, success, match_index),
          }
      }
  }
  RS
  fi
hints:
  - "advance_commit: let last = self.last_log_index(); for n in (self.commit_index+1)..=last { count the leader (1) plus peers with match_index[p] >= n; if is_majority(count) set commit_index = n; }"
  - "on_append, first lines: if term < self.current_term { return a reply with success:false, match_index:0 }. Then self.role = Role::Follower; self.current_term = term; self.leader = Some(leader); self.election_elapsed = 0;"
  - "on_append check: if prev_log_index > self.last_log_index() || self.term_at(prev_log_index) != prev_log_term { reject }. Then for (k,e) in entries.iter().enumerate() append at pos = prev_log_index+1+k, truncating only where term_at(pos) != e.term."
  - "on_append tail: let new_last = prev_log_index + entries.len() as u64; if leader_commit > self.commit_index { self.commit_index = leader_commit.min(new_last); } reply success with match_index = new_last."
checks:
  - name: "entries replicate to all nodes and a majority commits them"
    run: |
      sy-test /home/learner/lab/raft/replication-task <<'RS'
      use raftcore::*;
      use std::collections::VecDeque;

      fn drain(nodes: &mut [Node], seed: Vec<Envelope>, blocked: Option<NodeId>) {
          let mut q: VecDeque<Envelope> = seed.into_iter()
              .filter(|e| Some(e.to) != blocked && Some(e.from) != blocked).collect();
          while let Some(env) = q.pop_front() {
              let to = env.to;
              let i = nodes.iter().position(|n| n.id == to).unwrap();
              for out in nodes[i].step(env) {
                  if Some(out.to) != blocked && Some(out.from) != blocked { q.push_back(out); }
              }
          }
      }
      fn run(nodes: &mut [Node], rounds: usize, blocked: Option<NodeId>) {
          for _ in 0..rounds {
              let mut seed = Vec::new();
              for n in nodes.iter_mut() { seed.extend(n.tick()); }
              drain(nodes, seed, blocked);
          }
      }
      fn cmds(n: &Node) -> Vec<String> { n.log.iter().map(|e| e.command.clone()).collect() }

      #[test]
      fn replicates_and_commits() {
          let mut nodes = vec![
              Node::new(1, vec![2, 3], 3),
              Node::new(2, vec![1, 3], 8),
              Node::new(3, vec![1, 2], 9),
          ];
          run(&mut nodes, 6, None);
          assert_eq!(nodes[0].role, Role::Leader);
          let out = nodes[0].propose("x=1");
          drain(&mut nodes, out, None);
          let out = nodes[0].propose("y=2");
          drain(&mut nodes, out, None);
          run(&mut nodes, 2, None);
          for n in &nodes {
              assert_eq!(cmds(n), vec!["x=1".to_string(), "y=2".to_string()]);
              assert_eq!(n.commit_index, 2);
          }
      }

      #[test]
      fn majority_commits_without_laggard() {
          let mut nodes = vec![
              Node::new(1, vec![2, 3], 3),
              Node::new(2, vec![1, 3], 8),
              Node::new(3, vec![1, 2], 9),
          ];
          run(&mut nodes, 6, None);
          let out = nodes[0].propose("a");
          drain(&mut nodes, out, Some(3));
          assert_eq!(nodes[0].commit_index, 1);
          assert!(nodes[2].log.is_empty());
          run(&mut nodes, 4, None);
          assert_eq!(cmds(&nodes[2]), vec!["a".to_string()]);
          assert_eq!(nodes[2].commit_index, 1);
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stubbed methods are implemented"
    run: |
      cd /home/learner/lab/raft/replication-task
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo WIRED; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/raft/replication-task
  cat > src/lib.rs <<'RS'
  use std::collections::{HashMap, HashSet};

  pub type NodeId = u64;

  #[derive(Clone, Copy, Debug, PartialEq, Eq)]
  pub enum Role { Follower, Candidate, Leader }

  #[derive(Clone, Debug, PartialEq)]
  pub struct LogEntry { pub term: u64, pub command: String }

  #[derive(Clone, Debug, PartialEq)]
  pub enum Msg {
      RequestVote { term: u64, candidate: NodeId },
      RequestVoteReply { term: u64, granted: bool },
      AppendEntries { term: u64, leader: NodeId, prev_log_index: u64, prev_log_term: u64,
          entries: Vec<LogEntry>, leader_commit: u64 },
      AppendEntriesReply { term: u64, success: bool, match_index: u64 },
  }

  impl Msg {
      pub fn term(&self) -> u64 {
          match self {
              Msg::RequestVote { term, .. } | Msg::RequestVoteReply { term, .. }
              | Msg::AppendEntries { term, .. } | Msg::AppendEntriesReply { term, .. } => *term,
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
      pub log: Vec<LogEntry>,
      pub commit_index: u64,
      pub election_elapsed: u64,
      pub election_timeout: u64,
      votes: HashSet<NodeId>,
      next_index: HashMap<NodeId, u64>,
      match_index: HashMap<NodeId, u64>,
  }

  impl Node {
      pub fn new(id: NodeId, peers: Vec<NodeId>, election_timeout: u64) -> Node {
          Node { id, peers, role: Role::Follower, current_term: 0, voted_for: None, leader: None,
              log: Vec::new(), commit_index: 0, election_elapsed: 0, election_timeout,
              votes: HashSet::new(), next_index: HashMap::new(), match_index: HashMap::new() }
      }

      fn cluster_size(&self) -> usize { self.peers.len() + 1 }
      fn is_majority(&self, n: usize) -> bool { n * 2 > self.cluster_size() }

      pub fn last_log_index(&self) -> u64 { self.log.len() as u64 }
      pub fn term_at(&self, index: u64) -> u64 {
          if index == 0 { return 0; }
          self.log.get((index - 1) as usize).map(|e| e.term).unwrap_or(0)
      }

      pub fn tick(&mut self) -> Vec<Envelope> {
          if self.role == Role::Leader { return self.broadcast_append(); }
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
          let last = self.last_log_index();
          self.next_index.clear();
          self.match_index.clear();
          for &p in &self.peers { self.next_index.insert(p, last + 1); self.match_index.insert(p, 0); }
          self.broadcast_append()
      }

      pub fn propose(&mut self, command: &str) -> Vec<Envelope> {
          if self.role != Role::Leader { return Vec::new(); }
          self.log.push(LogEntry { term: self.current_term, command: command.to_string() });
          self.broadcast_append()
      }

      fn append_to(&self, to: NodeId) -> Vec<Envelope> {
          let ni = self.next_index.get(&to).copied().unwrap_or(self.last_log_index() + 1);
          let prev = ni - 1;
          let entries: Vec<LogEntry> = self.log.get((prev as usize)..).unwrap_or(&[]).to_vec();
          vec![Envelope { from: self.id, to, msg: Msg::AppendEntries {
              term: self.current_term, leader: self.id, prev_log_index: prev,
              prev_log_term: self.term_at(prev), entries, leader_commit: self.commit_index } }]
      }

      fn broadcast_append(&self) -> Vec<Envelope> {
          self.peers.iter().flat_map(|&p| self.append_to(p)).collect()
      }

      fn on_vote(&mut self, from: NodeId, term: u64, granted: bool) -> Vec<Envelope> {
          if self.role == Role::Candidate && term == self.current_term && granted {
              self.votes.insert(from);
              if self.is_majority(self.votes.len()) { return self.become_leader(); }
          }
          Vec::new()
      }

      fn on_append(&mut self, from: NodeId, term: u64, leader: NodeId, prev_log_index: u64,
          prev_log_term: u64, entries: Vec<LogEntry>, leader_commit: u64) -> Vec<Envelope> {
          if term < self.current_term {
              return vec![Envelope { from: self.id, to: from,
                  msg: Msg::AppendEntriesReply { term: self.current_term, success: false, match_index: 0 } }];
          }
          self.role = Role::Follower;
          self.current_term = term;
          self.leader = Some(leader);
          self.election_elapsed = 0;
          if prev_log_index > self.last_log_index() || self.term_at(prev_log_index) != prev_log_term {
              return vec![Envelope { from: self.id, to: from,
                  msg: Msg::AppendEntriesReply { term: self.current_term, success: false, match_index: 0 } }];
          }
          for (k, e) in entries.iter().enumerate() {
              let pos = prev_log_index + 1 + k as u64;
              if pos <= self.last_log_index() {
                  if self.term_at(pos) != e.term { self.log.truncate((pos - 1) as usize); self.log.push(e.clone()); }
              } else {
                  self.log.push(e.clone());
              }
          }
          let new_last = prev_log_index + entries.len() as u64;
          if leader_commit > self.commit_index { self.commit_index = leader_commit.min(new_last); }
          vec![Envelope { from: self.id, to: from,
              msg: Msg::AppendEntriesReply { term: self.current_term, success: true, match_index: new_last } }]
      }

      fn on_append_reply(&mut self, from: NodeId, term: u64, success: bool, match_index: u64) -> Vec<Envelope> {
          if self.role != Role::Leader || term != self.current_term { return Vec::new(); }
          if success {
              self.match_index.insert(from, match_index);
              self.next_index.insert(from, match_index + 1);
              self.advance_commit();
              Vec::new()
          } else {
              let ni = self.next_index.get(&from).copied().unwrap_or(1);
              self.next_index.insert(from, ni.saturating_sub(1).max(1));
              self.append_to(from)
          }
      }

      fn advance_commit(&mut self) {
          let last = self.last_log_index();
          let mut n = self.commit_index + 1;
          while n <= last {
              let mut count = 1;
              for p in &self.peers {
                  if self.match_index.get(p).copied().unwrap_or(0) >= n { count += 1; }
              }
              if self.is_majority(count) { self.commit_index = n; }
              n += 1;
          }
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
              Msg::AppendEntries { term, leader, prev_log_index, prev_log_term, entries, leader_commit }
                  => self.on_append(from, term, leader, prev_log_index, prev_log_term, entries, leader_commit),
              Msg::AppendEntriesReply { term, success, match_index }
                  => self.on_append_reply(from, term, success, match_index),
          }
      }
  }
  RS
  cargo test -q
```

The log replicates and a majority commits. But the commit rule you wrote has the hole the last section
named, and a Raft that stops here will lose a committed entry the first time an election interrupts an
in-flight write. The next lesson plugs it with the two rules that make Raft actually safe: a restriction
on which candidate may win, and one extra condition before an old entry counts as committed.
