---
id: persistence-and-restart
title: "Persistence and restart"
summary: "Everything the Raft from the last three lessons knows lives in memory, so a crash forgets it -- and a node that forgets its vote can vote twice in one term and elect two leaders, breaking the safety you just built. This lesson persists the three pieces of state that must outlive a restart: the current term, the vote, and the log. You write them to disk before replying to any RPC, reload them on open, and prove a restarted node keeps its term and vote (so it refuses a second vote in the same term) and its full log, while the volatile state like the commit index is correctly rebuilt from the leader."
minutes: 32
objectives:
  - "Name the three pieces of Raft state that must be persisted, and why each one matters for safety"
  - "Explain why commitIndex, role, and the leader's nextIndex/matchIndex are volatile and must not be persisted"
  - "Persist current term, vote, and log to disk before responding to an RPC, and reload them on open"
  - "Show a restarted node keeps its vote and refuses to vote a second time in the same term"
  - "Show a restarted node recovers its full log and rejoins, rebuilding commitIndex from the leader"
sources:
  - title: "In Search of an Understandable Consensus Algorithm (Raft, Ongaro, Ousterhout, 2014)"
    url: https://raft.github.io/raft.pdf
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
resources:
  - title: "Raft refloated: Do We Have Consensus? (Howard et al.)"
    url: https://www.cl.cam.ac.uk/~ms705/pub/papers/2015-osr-raft.pdf
    kind: reference
---

The Raft you have is correct against every fault except the one that happens most: a node restarting.
A network partition heals and the nodes are still the same nodes with the same memory. A crash is
different -- the process dies, its memory is gone, and when it comes back it has forgotten everything.
If it forgets the wrong thing, the safety argument from the last lesson collapses, because that
argument assumed nodes remember what they did. This lesson makes a node's essential state survive a
restart, which is the difference between a Raft that tolerates a network fault and one that tolerates a
power cut.

## Three things, and only three

Raft divides a node's state into **persistent** and **volatile**, and the division is exact. Three
pieces must be on stable storage before the node acts on them:

- **currentTerm.** The term is the logical clock, and the whole algorithm assumes it never goes
  backward. A node that forgets its term and restarts at a lower one would accept messages it already
  rejected and re-run elections it already lost, breaking the monotonicity everything depends on.
- **votedFor.** This is the one that bites hardest. A node votes at most once per term -- that is half
  the proof that only one leader can be elected. If a node grants a vote, crashes, forgets, restarts,
  and grants a *second* vote to a different candidate in the same term, two candidates can each reach a
  majority and two leaders can be elected in one term. Safety gone, from a single forgotten byte.
- **log.** The entries themselves. A committed entry must survive, and it survives because a majority
  hold it on disk. A node that loses its log loses its share of that majority; lose enough and a
  committed entry is gone.

Everything else is **volatile** and is deliberately *not* persisted, because it can be safely rebuilt:

- **commitIndex** and **lastApplied** reset to zero and are recovered from the leader's next
  AppendEntries, which carries leaderCommit. Persisting commitIndex would be at best redundant and at
  worst a liability if it got ahead of the log.
- **role** resets to follower. A restarted leader does not get to resume leading; it waits, hears a
  heartbeat or times out, and the cluster sorts out leadership through the normal election path.
- **nextIndex** and **matchIndex** are leader-only bookkeeping, meaningless to a node that just
  restarted as a follower, and are rebuilt when it next becomes leader.

```mermaid
flowchart LR
  subgraph Persistent [on disk, survives a crash]
    T[currentTerm]
    V[votedFor]
    L[log]
  end
  subgraph Volatile [in memory, rebuilt after a crash]
    C[commitIndex]
    R["role -> follower"]
    NI[nextIndex / matchIndex]
  end
  Persistent -->|loaded on open| Node
  Volatile -->|reset on open| Node
```

## Write before you reply

The rule that makes persistence correct is about *timing*, not just *what*. A node must write the
persistent state to stable storage **before it sends the reply that depends on it.** If it replied
"vote granted" and then crashed before the vote reached disk, it would restart believing it had not
voted, and could vote again -- the reply promised something the node did not actually remember. So the
order is: update term/vote/log in memory, fsync to disk, then reply. In our simulation the nodes have
no sockets, so we enforce the rule by persisting at the end of every public operation -- `step`,
`tick`, and `propose` -- before the returned messages are handed back to be delivered. Persist first,
communicate second, always.

## Build it

This crate is the safety crate with a persistence layer wrapped around it. Each node has an optional
store path; `open` loads the three persistent fields from it, and a thin wrapper around `step`, `tick`,
and `propose` writes them back before returning. The volatile fields start at their defaults and are
never written. Read it, then run the restart tests.

```console runnable
$ mkdir -p ~/lab/raft/persist/src && cd ~/lab/raft/persist
$ cat > Cargo.toml <<'EOF'
[package]
name = "raftcore"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
//! Raft with a persistence layer. currentTerm, votedFor and the log are
//! written to disk before any reply; the volatile state is rebuilt on restart.

use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};

pub type NodeId = u64;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Role {
    Follower,
    Candidate,
    Leader,
}

#[derive(Clone, Debug, PartialEq)]
pub struct LogEntry {
    pub term: u64,
    pub command: String,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Msg {
    RequestVote {
        term: u64,
        candidate: NodeId,
        last_log_index: u64,
        last_log_term: u64,
    },
    RequestVoteReply { term: u64, granted: bool },
    AppendEntries {
        term: u64,
        leader: NodeId,
        prev_log_index: u64,
        prev_log_term: u64,
        entries: Vec<LogEntry>,
        leader_commit: u64,
    },
    AppendEntriesReply { term: u64, success: bool, match_index: u64 },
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
    store: Option<PathBuf>,
}

impl Node {
    /// An in-memory node with no persistence (store is None, persist is a no-op).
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
            store: None,
        }
    }

    /// A persistent node: load currentTerm, votedFor and the log from `path` if
    /// it exists, and reset the volatile state (role, commitIndex, cursors).
    pub fn open(path: &Path, id: NodeId, peers: Vec<NodeId>, election_timeout: u64) -> Node {
        let mut node = Node::new(id, peers, election_timeout);
        node.store = Some(path.to_path_buf());
        node.load();
        node
    }

    /// Read the three persistent fields from the store. Format: line 1 is the
    /// term, line 2 is the vote ("-" for none), the rest are "term<TAB>command".
    fn load(&mut self) {
        let path = match &self.store {
            Some(p) => p.clone(),
            None => return,
        };
        if !path.exists() {
            return;
        }
        let content = fs::read_to_string(&path).unwrap_or_default();
        let mut lines = content.lines();
        if let Some(t) = lines.next() {
            self.current_term = t.trim().parse().unwrap_or(0);
        }
        if let Some(v) = lines.next() {
            self.voted_for = if v.trim() == "-" {
                None
            } else {
                v.trim().parse().ok()
            };
        }
        for line in lines {
            if line.is_empty() {
                continue;
            }
            let mut parts = line.splitn(2, '\t');
            let term = parts.next().and_then(|x| x.parse().ok()).unwrap_or(0);
            let command = parts.next().unwrap_or("").to_string();
            self.log.push(LogEntry { term, command });
        }
    }

    /// Write the three persistent fields to the store, overwriting it. Called
    /// after every public operation, before the reply is handed back.
    fn persist(&self) {
        let path = match &self.store {
            Some(p) => p,
            None => return,
        };
        let mut s = String::new();
        s.push_str(&format!("{}\n", self.current_term));
        match self.voted_for {
            Some(v) => s.push_str(&format!("{}\n", v)),
            None => s.push_str("-\n"),
        }
        for e in &self.log {
            s.push_str(&format!("{}\t{}\n", e.term, e.command));
        }
        let _ = fs::write(path, s);
    }

    fn cluster_size(&self) -> usize {
        self.peers.len() + 1
    }
    fn is_majority(&self, n: usize) -> bool {
        n * 2 > self.cluster_size()
    }

    pub fn last_log_index(&self) -> u64 {
        self.log.len() as u64
    }
    pub fn term_at(&self, index: u64) -> u64 {
        if index == 0 {
            return 0;
        }
        self.log.get((index - 1) as usize).map(|e| e.term).unwrap_or(0)
    }
    pub fn last_log_term(&self) -> u64 {
        self.term_at(self.last_log_index())
    }

    fn log_is_current(&self, cand_last_index: u64, cand_last_term: u64) -> bool {
        let my = self.last_log_term();
        cand_last_term > my
            || (cand_last_term == my && cand_last_index >= self.last_log_index())
    }

    // Public operations persist before they return.
    pub fn tick(&mut self) -> Vec<Envelope> {
        let out = self.tick_inner();
        self.persist();
        out
    }

    pub fn step(&mut self, env: Envelope) -> Vec<Envelope> {
        let out = self.step_inner(env);
        self.persist();
        out
    }

    pub fn propose(&mut self, command: &str) -> Vec<Envelope> {
        let out = self.propose_inner(command);
        self.persist();
        out
    }

    fn tick_inner(&mut self) -> Vec<Envelope> {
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
        let (lli, llt) = (self.last_log_index(), self.last_log_term());
        self.peers
            .iter()
            .map(|&p| Envelope {
                from: self.id,
                to: p,
                msg: Msg::RequestVote {
                    term: self.current_term,
                    candidate: self.id,
                    last_log_index: lli,
                    last_log_term: llt,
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

    fn propose_inner(&mut self, command: &str) -> Vec<Envelope> {
        if self.role != Role::Leader {
            return Vec::new();
        }
        self.log.push(LogEntry {
            term: self.current_term,
            command: command.to_string(),
        });
        self.broadcast_append()
    }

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
        if term < self.current_term {
            return vec![Envelope {
                from: self.id,
                to: from,
                msg: Msg::AppendEntriesReply {
                    term: self.current_term,
                    success: false,
                    match_index: 0,
                },
            }];
        }
        self.role = Role::Follower;
        self.current_term = term;
        self.leader = Some(leader);
        self.election_elapsed = 0;
        if prev_log_index > self.last_log_index() || self.term_at(prev_log_index) != prev_log_term {
            return vec![Envelope {
                from: self.id,
                to: from,
                msg: Msg::AppendEntriesReply {
                    term: self.current_term,
                    success: false,
                    match_index: 0,
                },
            }];
        }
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

    fn advance_commit(&mut self) {
        let last = self.last_log_index();
        let mut n = self.commit_index + 1;
        while n <= last {
            if self.term_at(n) == self.current_term {
                let mut count = 1;
                for p in &self.peers {
                    if self.match_index.get(p).copied().unwrap_or(0) >= n {
                        count += 1;
                    }
                }
                if self.is_majority(count) {
                    self.commit_index = n;
                }
            }
            n += 1;
        }
    }

    fn step_inner(&mut self, env: Envelope) -> Vec<Envelope> {
        let from = env.from;
        if env.msg.term() > self.current_term {
            self.become_follower(env.msg.term());
        }
        match env.msg {
            Msg::RequestVote {
                term,
                candidate,
                last_log_index,
                last_log_term,
            } => {
                let can_vote =
                    self.voted_for.is_none() || self.voted_for == Some(candidate);
                let up_to_date = self.log_is_current(last_log_index, last_log_term);
                let granted = term == self.current_term && can_vote && up_to_date;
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
    use std::path::PathBuf;

    fn tmp(tag: &str) -> PathBuf {
        let t = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        std::env::temp_dir().join(format!("raftp_{tag}_{t}"))
    }

    #[test]
    fn term_and_vote_survive_a_restart() {
        let path = tmp("vote");
        {
            let mut n = Node::open(&path, 2, vec![1, 3], 8);
            let out = n.step(Envelope {
                from: 1,
                to: 2,
                msg: Msg::RequestVote {
                    term: 5,
                    candidate: 1,
                    last_log_index: 0,
                    last_log_term: 0,
                },
            });
            assert!(matches!(out[0].msg, Msg::RequestVoteReply { granted: true, .. }));
            assert_eq!(n.current_term, 5);
            assert_eq!(n.voted_for, Some(1));
        } // crash: the in-memory node is dropped, only the file remains

        let mut n = Node::open(&path, 2, vec![1, 3], 8);
        assert_eq!(n.current_term, 5, "term survived the crash");
        assert_eq!(n.voted_for, Some(1), "vote survived the crash");
        // a different candidate asks in the SAME term -> must be refused
        let out = n.step(Envelope {
            from: 3,
            to: 2,
            msg: Msg::RequestVote {
                term: 5,
                candidate: 3,
                last_log_index: 0,
                last_log_term: 0,
            },
        });
        assert!(
            matches!(out[0].msg, Msg::RequestVoteReply { granted: false, .. }),
            "a restarted node must not vote twice in one term"
        );
    }

    #[test]
    fn log_survives_and_commit_index_is_rebuilt() {
        let path = tmp("log");
        {
            let mut n = Node::open(&path, 2, vec![1, 3], 8);
            let out = n.step(Envelope {
                from: 1,
                to: 2,
                msg: Msg::AppendEntries {
                    term: 3,
                    leader: 1,
                    prev_log_index: 0,
                    prev_log_term: 0,
                    entries: vec![
                        LogEntry { term: 3, command: "x=1".into() },
                        LogEntry { term: 3, command: "y=2".into() },
                    ],
                    leader_commit: 2,
                },
            });
            assert!(matches!(out[0].msg, Msg::AppendEntriesReply { success: true, .. }));
            assert_eq!(n.log.len(), 2);
            assert_eq!(n.commit_index, 2);
        } // crash

        let n = Node::open(&path, 2, vec![1, 3], 8);
        assert_eq!(n.log.len(), 2, "log survived the crash");
        assert_eq!(n.log[0].command, "x=1");
        assert_eq!(n.log[1].command, "y=2");
        assert_eq!(n.current_term, 3);
        // commitIndex is volatile: it resets to 0 and is recovered from the leader
        assert_eq!(n.commit_index, 0, "commit index is not persisted");
        assert_eq!(n.role, Role::Follower, "a restarted node starts as a follower");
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

The first test is the one that matters most for safety. Node 2 grants a vote to candidate 1 in term 5,
and that term and vote are written to disk by the `persist` call at the end of `step`. Then the node is
dropped -- a crash -- and reopened from the same file. It comes back still in term 5 and still
remembering it voted for 1, so when a *different* candidate asks for a vote in the same term, it refuses.
Without persistence it would have forgotten, voted again, and the cluster could have two leaders in term
5. One small file is the whole defense.

The second test shows the division of labor. The log survives the crash in full, and the term comes
back, because those are persistent. But the commit index comes back as zero even though it was 2 before
the crash, and the role comes back as follower even if the node had been something else -- those are
volatile by design. The restarted node will relearn its commit index from the very next heartbeat, whose
leaderCommit tells it how far the leader has committed. Persisting the commit index would buy nothing and
risk letting it drift ahead of a log that a crash left shorter.

The persisted file is plain text, so you can read exactly what a node remembers across a crash -- the
term, the vote, then the log:

```console runnable
$ cat "$(find /tmp -name 'raftp_log_*' | head -1)"
3
-
3	x=1
3	y=2
```

## What you have built

Four lessons in, you have a Raft: it elects exactly one leader per term, replicates a log and commits on
a majority, keeps committed entries safe across leader changes with the election and commit restrictions,
and now survives a crash because the state that must not be forgotten is on disk. It is deterministic, it
is tested, and it is small enough to hold in your head -- which was the entire point of Raft over Paxos.

What it is not yet is *distributed*. Every node in this module lived in one test process, with a test
playing the network. The next module takes exactly this code, puts each node in its own container with a
real socket between them, and subjects it to the things a test harness cannot fake: a leader killed
mid-write, a partition that isolates the leader into the minority, messages genuinely lost and reordered
by the network. The algorithm does not change at all. That is the test of whether you built it right.

```quiz
id: pr-what-persists
question: "Which pieces of a Raft node's state must be persisted to stable storage, and which are intentionally volatile?"
options:
  - text: "Persist currentTerm, votedFor, and the log; commitIndex, role, nextIndex and matchIndex are volatile and rebuilt after a restart"
    correct: true
  - text: "Persist everything, since any forgotten state could cause a bug"
    correct: false
  - text: "Persist commitIndex and the log; the term and vote can be re-derived from the log"
    correct: false
  - text: "Persist only the log; term and vote are recovered from other nodes on restart"
    correct: false
explain: "Exactly three fields are persistent: currentTerm (the clock must never go backward), votedFor (so a node cannot vote twice in a term), and the log (a node's share of the majority that holds a committed entry). commitIndex, role, nextIndex and matchIndex are volatile: a restarted node resets role to follower, relearns commitIndex from the leader's next leaderCommit, and rebuilds the leader cursors if it is elected again. The term and vote cannot be re-derived from the log -- a node can be in a later term than its last log entry's term -- and they cannot be fetched from peers safely, which is exactly why they must be on local disk."
```

```quiz
id: pr-double-vote
question: "A node grants a vote in term 7, replies 'granted', then crashes before the vote reaches disk. Why is that specific ordering a bug?"
options:
  - text: "On restart it has forgotten the vote and can grant a second one in term 7, so two candidates could each win a majority and two leaders could be elected in one term"
    correct: true
  - text: "It will restart in term 8, skipping term 7 entirely and stalling the election"
    correct: false
  - text: "The candidate it voted for will crash in sympathy, losing the election"
    correct: false
  - text: "There is no bug: a vote that was sent is binding even if it was not written down"
    correct: false
explain: "The persistence rule is to write before you reply. If the node replies 'granted' and the vote is still only in memory when it crashes, the node restarts believing it has not voted in term 7 and can grant a second vote to a different candidate. Two candidates each collecting a majority -- one with the lost vote counted, one with the second vote -- means two leaders in term 7, which is the exact safety property persistence exists to protect. The fix is ordering: update and fsync votedFor, then send the reply, so the reply never promises something the node has not durably recorded."
```

```quiz
id: pr-commit-volatile
question: "Why is commitIndex deliberately NOT persisted, and how does a restarted node recover it?"
options:
  - text: "It is rebuilt from the leader's next AppendEntries, whose leaderCommit tells the node how far to advance; persisting it would be redundant and could let it drift ahead of a log a crash left shorter"
    correct: true
  - text: "It is persisted, just in a separate file from the term and vote"
    correct: false
  - text: "A restarted node recovers it by counting how many peers reply to its first heartbeat"
    correct: false
  - text: "commitIndex never changes, so there is nothing to persist or recover"
    correct: false
explain: "commitIndex is derivable, so Raft keeps it volatile. A follower learns the commit index from the leaderCommit field on the next AppendEntries it receives, and a leader recomputes it from matchIndex once it has re-replicated. Persisting it would add nothing and introduces a hazard: if a crash truncated an unsynced tail of the log, a persisted commitIndex could point past the end of the recovered log, asserting an entry is committed that the node no longer has. Keeping it volatile and rebuilding it from the authoritative source -- the leader -- is simpler and strictly safer."
```

```mistakes
- mistake: "Replying to a RequestVote or AppendEntries before the state change is on disk"
  fix: "Persist currentTerm, votedFor and any log change, fsync, and only then send the reply. A reply that outruns the disk write promises something a crash can un-remember, which is how a node ends up voting twice in a term or losing an acknowledged entry."
- mistake: "Persisting commitIndex (or role, or the leader cursors) along with the durable state"
  fix: "Only currentTerm, votedFor and the log are persistent. commitIndex is relearned from the leader's leaderCommit, role resets to follower, and nextIndex/matchIndex are rebuilt on the next election. Persisting commitIndex can let it drift ahead of a log that a crash left shorter."
- mistake: "Letting a restarted leader resume as leader"
  fix: "A node always restarts as a follower. It has no live leader cursors and no proof it is still leader; it waits for a heartbeat or times out, and the cluster re-establishes leadership through a normal election. Resuming as leader with stale cursors re-sends from the wrong indices."
- mistake: "Reconstructing the term or vote from the log instead of persisting them"
  fix: "The term can be higher than the last log entry's term -- a node can advance its term in an election that appended nothing -- and the vote is not in the log at all. Neither is derivable, so both must be written to local disk directly."
```

## Practice

```task
id: xpr-persist-and-recover
title: "Persist the state and recover it"
goal: |
  The crate at `/home/learner/lab/raft/persist-task` is the full Raft with the persistence layer's two
  core methods stubbed with `todo!()`:

  - `persist` -- if the node has a store path, write the three persistent fields: line 1 the current
    term, line 2 the vote (the node id, or `-` for none), then one line per log entry as
    `term<TAB>command`. A node with no store does nothing.
  - `load` -- if the store path exists, read it back into currentTerm, votedFor (parsing `-` as none)
    and the log, in the same format.

  The public `step`, `tick` and `propose` already call `persist` after running, and `open` already calls
  `load`. The volatile fields are already left at their defaults. Implement the two methods so a
  restarted node keeps its term, vote and log. `cargo test` must pass.
folder: /home/learner/lab/raft/persist-task
setup: |
  if [ ! -e /home/learner/lab/raft/persist-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/raft/persist-task/src
    cd /home/learner/lab/raft/persist-task
    printf '[package]\nname = "raftcore"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  use std::collections::{HashMap, HashSet};
  use std::fs;
  use std::path::{Path, PathBuf};

  pub type NodeId = u64;

  #[derive(Clone, Copy, Debug, PartialEq, Eq)]
  pub enum Role { Follower, Candidate, Leader }

  #[derive(Clone, Debug, PartialEq)]
  pub struct LogEntry { pub term: u64, pub command: String }

  #[derive(Clone, Debug, PartialEq)]
  pub enum Msg {
      RequestVote { term: u64, candidate: NodeId, last_log_index: u64, last_log_term: u64 },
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
      store: Option<PathBuf>,
  }

  impl Node {
      pub fn new(id: NodeId, peers: Vec<NodeId>, election_timeout: u64) -> Node {
          Node { id, peers, role: Role::Follower, current_term: 0, voted_for: None, leader: None,
              log: Vec::new(), commit_index: 0, election_elapsed: 0, election_timeout,
              votes: HashSet::new(), next_index: HashMap::new(), match_index: HashMap::new(), store: None }
      }

      pub fn open(path: &Path, id: NodeId, peers: Vec<NodeId>, election_timeout: u64) -> Node {
          let mut node = Node::new(id, peers, election_timeout);
          node.store = Some(path.to_path_buf());
          node.load();
          node
      }

      fn load(&mut self) {
          todo!("if the store path exists, read line 1 as current_term, line 2 as voted_for (- is None), \
                 and each remaining `term<TAB>command` line into self.log")
      }

      fn persist(&self) {
          todo!("if self.store is Some, write line 1 current_term, line 2 voted_for (id or -), \
                 then one `term<TAB>command` line per log entry")
      }

      fn cluster_size(&self) -> usize { self.peers.len() + 1 }
      fn is_majority(&self, n: usize) -> bool { n * 2 > self.cluster_size() }

      pub fn last_log_index(&self) -> u64 { self.log.len() as u64 }
      pub fn term_at(&self, index: u64) -> u64 {
          if index == 0 { return 0; }
          self.log.get((index - 1) as usize).map(|e| e.term).unwrap_or(0)
      }
      pub fn last_log_term(&self) -> u64 { self.term_at(self.last_log_index()) }

      fn log_is_current(&self, cand_last_index: u64, cand_last_term: u64) -> bool {
          let my = self.last_log_term();
          cand_last_term > my || (cand_last_term == my && cand_last_index >= self.last_log_index())
      }

      pub fn tick(&mut self) -> Vec<Envelope> { let out = self.tick_inner(); self.persist(); out }
      pub fn step(&mut self, env: Envelope) -> Vec<Envelope> { let out = self.step_inner(env); self.persist(); out }
      pub fn propose(&mut self, command: &str) -> Vec<Envelope> { let out = self.propose_inner(command); self.persist(); out }

      fn tick_inner(&mut self) -> Vec<Envelope> {
          if self.role == Role::Leader { return self.broadcast_append(); }
          self.election_elapsed += 1;
          if self.election_elapsed >= self.election_timeout { self.become_candidate() } else { Vec::new() }
      }

      fn become_follower(&mut self, term: u64) {
          self.current_term = term; self.role = Role::Follower; self.voted_for = None;
          self.leader = None; self.votes.clear(); self.election_elapsed = 0;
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
          let (lli, llt) = (self.last_log_index(), self.last_log_term());
          self.peers.iter().map(|&p| Envelope { from: self.id, to: p,
              msg: Msg::RequestVote { term: self.current_term, candidate: self.id,
                  last_log_index: lli, last_log_term: llt } }).collect()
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

      fn propose_inner(&mut self, command: &str) -> Vec<Envelope> {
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
              if self.term_at(n) == self.current_term {
                  let mut count = 1;
                  for p in &self.peers {
                      if self.match_index.get(p).copied().unwrap_or(0) >= n { count += 1; }
                  }
                  if self.is_majority(count) { self.commit_index = n; }
              }
              n += 1;
          }
      }

      fn step_inner(&mut self, env: Envelope) -> Vec<Envelope> {
          let from = env.from;
          if env.msg.term() > self.current_term { self.become_follower(env.msg.term()); }
          match env.msg {
              Msg::RequestVote { term, candidate, last_log_index, last_log_term } => {
                  let can_vote = self.voted_for.is_none() || self.voted_for == Some(candidate);
                  let up_to_date = self.log_is_current(last_log_index, last_log_term);
                  let granted = term == self.current_term && can_vote && up_to_date;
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
  - "persist: let path = match &self.store { Some(p) => p, None => return }; build a String with format!(\"{}\\n\", self.current_term), then the vote (Some(v) => v, None => \"-\"), then a `term<TAB>command` line per entry; fs::write(path, s)."
  - "load: let path = match &self.store { Some(p) => p.clone(), None => return }; if !path.exists() { return; } read_to_string, then lines.next() for term, lines.next() for vote (\"-\" => None else parse), then each remaining line splitn(2, '\\t')."
  - "The tab is a real tab character '\\t'; write it with \\t in the format string and split on it with splitn(2, '\\t')."
checks:
  - name: "term, vote and log all survive a restart and block a double vote"
    run: |
      sy-test /home/learner/lab/raft/persist-task <<'RS'
      use raftcore::*;
      use std::path::PathBuf;

      fn tmp(tag: &str) -> PathBuf {
          let t = std::time::SystemTime::now()
              .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
          std::env::temp_dir().join(format!("raftptask_{tag}_{t}"))
      }

      #[test]
      fn vote_survives_and_blocks_a_second_vote() {
          let path = tmp("v");
          {
              let mut n = Node::open(&path, 2, vec![1, 3], 8);
              let out = n.step(Envelope { from: 1, to: 2,
                  msg: Msg::RequestVote { term: 5, candidate: 1, last_log_index: 0, last_log_term: 0 } });
              assert!(matches!(out[0].msg, Msg::RequestVoteReply { granted: true, .. }));
          }
          let mut n = Node::open(&path, 2, vec![1, 3], 8);
          assert_eq!(n.current_term, 5);
          assert_eq!(n.voted_for, Some(1));
          let out = n.step(Envelope { from: 3, to: 2,
              msg: Msg::RequestVote { term: 5, candidate: 3, last_log_index: 0, last_log_term: 0 } });
          assert!(matches!(out[0].msg, Msg::RequestVoteReply { granted: false, .. }));
      }

      #[test]
      fn log_survives_and_commit_is_volatile() {
          let path = tmp("l");
          {
              let mut n = Node::open(&path, 2, vec![1, 3], 8);
              n.step(Envelope { from: 1, to: 2, msg: Msg::AppendEntries {
                  term: 3, leader: 1, prev_log_index: 0, prev_log_term: 0,
                  entries: vec![LogEntry { term: 3, command: "x=1".into() },
                                LogEntry { term: 3, command: "y=2".into() }],
                  leader_commit: 2 } });
          }
          let n = Node::open(&path, 2, vec![1, 3], 8);
          assert_eq!(n.log.len(), 2);
          assert_eq!(n.log[1].command, "y=2");
          assert_eq!(n.current_term, 3);
          assert_eq!(n.commit_index, 0);
          assert_eq!(n.role, Role::Follower);
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stubbed methods are implemented"
    run: |
      cd /home/learner/lab/raft/persist-task
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo WIRED; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/raft/persist-task
  cat > src/lib.rs <<'RS'
  use std::collections::{HashMap, HashSet};
  use std::fs;
  use std::path::{Path, PathBuf};

  pub type NodeId = u64;

  #[derive(Clone, Copy, Debug, PartialEq, Eq)]
  pub enum Role { Follower, Candidate, Leader }

  #[derive(Clone, Debug, PartialEq)]
  pub struct LogEntry { pub term: u64, pub command: String }

  #[derive(Clone, Debug, PartialEq)]
  pub enum Msg {
      RequestVote { term: u64, candidate: NodeId, last_log_index: u64, last_log_term: u64 },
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
      store: Option<PathBuf>,
  }

  impl Node {
      pub fn new(id: NodeId, peers: Vec<NodeId>, election_timeout: u64) -> Node {
          Node { id, peers, role: Role::Follower, current_term: 0, voted_for: None, leader: None,
              log: Vec::new(), commit_index: 0, election_elapsed: 0, election_timeout,
              votes: HashSet::new(), next_index: HashMap::new(), match_index: HashMap::new(), store: None }
      }

      pub fn open(path: &Path, id: NodeId, peers: Vec<NodeId>, election_timeout: u64) -> Node {
          let mut node = Node::new(id, peers, election_timeout);
          node.store = Some(path.to_path_buf());
          node.load();
          node
      }

      fn load(&mut self) {
          let path = match &self.store { Some(p) => p.clone(), None => return };
          if !path.exists() { return; }
          let content = fs::read_to_string(&path).unwrap_or_default();
          let mut lines = content.lines();
          if let Some(t) = lines.next() { self.current_term = t.trim().parse().unwrap_or(0); }
          if let Some(v) = lines.next() {
              self.voted_for = if v.trim() == "-" { None } else { v.trim().parse().ok() };
          }
          for line in lines {
              if line.is_empty() { continue; }
              let mut parts = line.splitn(2, '\t');
              let term = parts.next().and_then(|x| x.parse().ok()).unwrap_or(0);
              let command = parts.next().unwrap_or("").to_string();
              self.log.push(LogEntry { term, command });
          }
      }

      fn persist(&self) {
          let path = match &self.store { Some(p) => p, None => return };
          let mut s = String::new();
          s.push_str(&format!("{}\n", self.current_term));
          match self.voted_for {
              Some(v) => s.push_str(&format!("{}\n", v)),
              None => s.push_str("-\n"),
          }
          for e in &self.log { s.push_str(&format!("{}\t{}\n", e.term, e.command)); }
          let _ = fs::write(path, s);
      }

      fn cluster_size(&self) -> usize { self.peers.len() + 1 }
      fn is_majority(&self, n: usize) -> bool { n * 2 > self.cluster_size() }

      pub fn last_log_index(&self) -> u64 { self.log.len() as u64 }
      pub fn term_at(&self, index: u64) -> u64 {
          if index == 0 { return 0; }
          self.log.get((index - 1) as usize).map(|e| e.term).unwrap_or(0)
      }
      pub fn last_log_term(&self) -> u64 { self.term_at(self.last_log_index()) }

      fn log_is_current(&self, cand_last_index: u64, cand_last_term: u64) -> bool {
          let my = self.last_log_term();
          cand_last_term > my || (cand_last_term == my && cand_last_index >= self.last_log_index())
      }

      pub fn tick(&mut self) -> Vec<Envelope> { let out = self.tick_inner(); self.persist(); out }
      pub fn step(&mut self, env: Envelope) -> Vec<Envelope> { let out = self.step_inner(env); self.persist(); out }
      pub fn propose(&mut self, command: &str) -> Vec<Envelope> { let out = self.propose_inner(command); self.persist(); out }

      fn tick_inner(&mut self) -> Vec<Envelope> {
          if self.role == Role::Leader { return self.broadcast_append(); }
          self.election_elapsed += 1;
          if self.election_elapsed >= self.election_timeout { self.become_candidate() } else { Vec::new() }
      }

      fn become_follower(&mut self, term: u64) {
          self.current_term = term; self.role = Role::Follower; self.voted_for = None;
          self.leader = None; self.votes.clear(); self.election_elapsed = 0;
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
          let (lli, llt) = (self.last_log_index(), self.last_log_term());
          self.peers.iter().map(|&p| Envelope { from: self.id, to: p,
              msg: Msg::RequestVote { term: self.current_term, candidate: self.id,
                  last_log_index: lli, last_log_term: llt } }).collect()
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

      fn propose_inner(&mut self, command: &str) -> Vec<Envelope> {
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
              if self.term_at(n) == self.current_term {
                  let mut count = 1;
                  for p in &self.peers {
                      if self.match_index.get(p).copied().unwrap_or(0) >= n { count += 1; }
                  }
                  if self.is_majority(count) { self.commit_index = n; }
              }
              n += 1;
          }
      }

      fn step_inner(&mut self, env: Envelope) -> Vec<Envelope> {
          let from = env.from;
          if env.msg.term() > self.current_term { self.become_follower(env.msg.term()); }
          match env.msg {
              Msg::RequestVote { term, candidate, last_log_index, last_log_term } => {
                  let can_vote = self.voted_for.is_none() || self.voted_for == Some(candidate);
                  let up_to_date = self.log_is_current(last_log_index, last_log_term);
                  let granted = term == self.current_term && can_vote && up_to_date;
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

That is the Raft: election, replication, safety, and durability, built from an understandable state
machine and tested at every step. The next module runs these same four pieces across real containers and
tries to break them with kills and partitions -- and if you implemented the rules in these lessons, it
will not be able to.
