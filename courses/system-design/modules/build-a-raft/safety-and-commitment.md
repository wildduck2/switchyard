---
id: safety-and-commitment
title: "Safety and commitment"
summary: "The replication from the last lesson is correct only while one leader stays in charge. This lesson adds the two rules that make Raft safe across leader changes: the election restriction, which refuses a vote to any candidate whose log is less up-to-date than the voter's, and the commit restriction, which stops a leader from counting an entry from an earlier term as committed on a majority alone. You reproduce the subtle bug where an entry reaches a majority, is declared committed, and is then overwritten, and you watch the two rules close it."
minutes: 38
objectives:
  - "State the Leader Completeness property: a committed entry is present in the log of every future leader"
  - "Implement the election restriction: grant a vote only to a candidate whose log is at least as up-to-date"
  - "Implement the commit restriction: a leader commits an entry from a prior term only by committing a current-term entry above it"
  - "Reproduce an entry that reaches a majority but must not be treated as committed after a leader change"
  - "Explain why these two rules together guarantee a committed entry is never lost or overwritten"
sources:
  - title: "In Search of an Understandable Consensus Algorithm (Raft, Ongaro, Ousterhout, 2014)"
    url: https://raft.github.io/raft.pdf
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
resources:
  - title: "Students' Guide to Raft (MIT 6.824)"
    url: https://thesquareplanet.com/blog/students-guide-to-raft/
    kind: guide
---

The last lesson built replication that works perfectly as long as one leader stays in charge for the
whole run. That is the easy case, and it is also the case that lulls people into shipping a broken
Raft. The hard case -- the one the whole algorithm exists for -- is what happens when a leader fails
mid-write and a new one is elected. If a new leader can be elected without the entries an old leader
committed, or can throw away entries a majority already holds, then "committed" means nothing and the
replicated log is a lie. This lesson adds the two rules that make committed mean committed, and it does
it by first building the bug, so you can see exactly what the rules are buying.

The property we are protecting is **Leader Completeness**: if an entry is committed, it is present in
the log of every leader elected afterward, for all higher terms. If that holds, a committed entry can
never be lost, because every future leader already has it and only leaders create entries. Everything
in this lesson serves that one property.

## Rule one: you cannot vote for a less complete log

The replication lesson let any candidate win an election on term alone. That is unsafe. Imagine a
follower that fell behind and is missing the last several committed entries. If it could be elected
leader, it would force its short log onto everyone else and erase committed history. So Raft adds the
**election restriction**: a voter grants its vote only if the candidate's log is *at least as
up-to-date* as its own.

"Up-to-date" has a precise definition, and it compares the logs by their last entry. The log whose last
entry has the higher term is more up-to-date; if the last terms are equal, the longer log is more
up-to-date. Term first, then length. The candidate puts its last index and last term in the
`RequestVote`, and the voter refuses unless the candidate is at least its equal by that comparison.

```mermaid
flowchart TB
  V["RequestVote arrives:<br/>candidate lastTerm, lastIndex"] --> T{"candidate lastTerm<br/>vs my lastTerm"}
  T -->|higher| G[grant]
  T -->|lower| R[refuse: my log is more complete]
  T -->|equal| L{"candidate lastIndex<br/>>= my lastIndex?"}
  L -->|yes| G
  L -->|no| R
```

Because a committed entry is on a majority, and a candidate needs a majority to win, at least one voter
in any winning election holds that committed entry. The restriction guarantees that voter refuses any
candidate whose log is behind its own -- so a candidate missing the committed entry cannot assemble a
majority. That is the argument for Leader Completeness, and it is why the restriction is on the *voter*,
not the candidate: the voter is the one holding the entry that must not be lost.

## Rule two: do not commit an old entry on a count alone

The second rule is subtler, and it is the one almost everyone gets wrong the first time. Your
`advance_commit` from last lesson commits any entry a majority holds. Here is the problem, which is
Figure 8 in the Raft paper. A leader in term 2 replicates an entry to a majority but crashes before
telling anyone it is committed. A new leader in term 3 sees that term-2 entry sitting on a majority and,
by the count-alone rule, would mark it committed. But a *different* node could still be elected in a
later term with a log that does not contain that entry -- legally, because the entry was never truly
committed -- and overwrite it. An entry you called committed just got erased. Leader Completeness
violated.

The fix is a restriction on what a leader may commit: **a leader only ever marks an entry committed by
counting replicas of an entry from its own current term.** Entries from earlier terms are committed only
indirectly -- when a current-term entry above them is committed, everything below it commits too, because
the log is contiguous. One extra condition in the loop: an index counts toward commitment only if the
entry there was created in the current term.

```mermaid
sequenceDiagram
  participant L2 as Leader term 2
  participant M as Majority
  participant L3 as Leader term 3
  L2->>M: replicate entry e (term 2)
  Note over L2: crashes before committing e
  L3->>L3: elected, sees e on a majority
  Note over L3: count-alone rule would commit e here -- UNSAFE
  Note over L3: term rule: e is term 2, not 3, so do NOT commit it yet
  L3->>M: replicate entry f (term 3)
  Note over L3: f reaches a majority -> commit f, and e below it commits too
```

The intuition: by committing a current-term entry on a majority, the leader proves *its own* leadership
reaches a majority in the current term, which (with the election restriction) locks out any node that
could have overwritten the old entry. Until it has done that, an old entry on a majority is merely
*probably* safe, and Raft does not act on probably.

## Build it

This crate is the replication crate with the two rules added: `RequestVote` now carries the candidate's
last index and term, the vote decision calls `log_is_current`, and `advance_commit` has the term check.
Read the two changes, then run the test that reproduces the bug and shows the fix.

```console runnable
$ mkdir -p ~/lab/raft/safety/src && cd ~/lab/raft/safety
$ cat > Cargo.toml <<'EOF'
[package]
name = "raftcore"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
//! Raft with the two safety rules: the election restriction and the
//! current-term commit restriction. Together they give Leader Completeness.

use std::collections::{HashMap, HashSet};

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

    /// The election restriction: is a candidate's log at least as up-to-date as
    /// mine? Higher last term wins; equal last term, the longer log wins.
    fn log_is_current(&self, cand_last_index: u64, cand_last_term: u64) -> bool {
        let my_term = self.last_log_term();
        cand_last_term > my_term
            || (cand_last_term == my_term && cand_last_index >= self.last_log_index())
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

    /// The commit restriction: raise commitIndex to the highest N on a majority
    /// ONLY if the entry at N is from the current term. Earlier-term entries
    /// commit indirectly, when a current-term entry above them commits.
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

    pub fn step(&mut self, env: Envelope) -> Vec<Envelope> {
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
    use std::collections::VecDeque;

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

    fn run(nodes: &mut [Node], rounds: usize) {
        for _ in 0..rounds {
            let mut seed = Vec::new();
            for n in nodes.iter_mut() {
                seed.extend(n.tick());
            }
            drain(nodes, seed);
        }
    }

    fn cluster() -> Vec<Node> {
        vec![
            Node::new(1, vec![2, 3], 3),
            Node::new(2, vec![1, 3], 8),
            Node::new(3, vec![1, 2], 9),
        ]
    }

    #[test]
    fn a_behind_candidate_is_refused() {
        let mut n = cluster().remove(0); // node 1, fresh
        n.log = vec![
            LogEntry { term: 1, command: "a".into() },
            LogEntry { term: 2, command: "b".into() },
        ];
        n.current_term = 2;
        // candidate at a higher term, but its log ends at term 1 -- behind us
        let out = n.step(Envelope {
            from: 2,
            to: 1,
            msg: Msg::RequestVote {
                term: 3,
                candidate: 2,
                last_log_index: 1,
                last_log_term: 1,
            },
        });
        assert!(matches!(
            out[0].msg,
            Msg::RequestVoteReply { granted: false, .. }
        ));
    }

    #[test]
    fn an_up_to_date_candidate_is_granted() {
        let mut n = cluster().remove(0);
        n.log = vec![
            LogEntry { term: 1, command: "a".into() },
            LogEntry { term: 2, command: "b".into() },
        ];
        n.current_term = 2;
        let out = n.step(Envelope {
            from: 3,
            to: 1,
            msg: Msg::RequestVote {
                term: 3,
                candidate: 3,
                last_log_index: 2,
                last_log_term: 2,
            },
        });
        assert!(matches!(
            out[0].msg,
            Msg::RequestVoteReply { granted: true, .. }
        ));
    }

    #[test]
    fn a_prior_term_entry_is_not_committed_by_majority_alone() {
        let mut nodes = cluster();
        run(&mut nodes, 6);
        assert_eq!(nodes[0].role, Role::Leader);
        assert_eq!(nodes[0].current_term, 1);

        // node 1 proposes "a" and it reaches both followers' logs, but we drop
        // the success replies so node 1 never advances its commit index.
        let out = nodes[0].propose("a");
        for env in out {
            let i = nodes.iter().position(|n| n.id == env.to).unwrap();
            let _dropped = nodes[i].step(env);
        }
        assert_eq!(nodes[0].commit_index, 0, "leader never saw the replies");
        assert_eq!(nodes[1].log.len(), 1);
        assert_eq!(nodes[2].log.len(), 1);

        // node 2 times out and wins term 2 -- its log holds "a", so it is
        // up-to-date and the restriction lets it collect votes.
        let mut seed = Vec::new();
        for _ in 0..20 {
            seed = nodes[1].tick();
            if nodes[1].role == Role::Candidate {
                break;
            }
        }
        drain(&mut nodes, seed);
        assert_eq!(nodes[1].role, Role::Leader);
        assert_eq!(nodes[1].current_term, 2);

        // node 2 heartbeats; followers confirm they hold index 1, but it is a
        // term-1 entry, so the commit restriction keeps it uncommitted.
        run(&mut nodes, 2);
        assert_eq!(
            nodes[1].commit_index, 0,
            "a prior-term entry on a majority is NOT committed"
        );

        // node 2 proposes a current-term entry; committing it commits "a" too.
        let out = nodes[1].propose("b");
        drain(&mut nodes, out);
        run(&mut nodes, 2);
        assert_eq!(
            nodes[1].commit_index, 2,
            "a current-term commit carries the old entry with it"
        );
        assert_eq!(nodes[1].term_at(1), 1);
        assert_eq!(nodes[1].term_at(2), 2);
    }
}
EOF
$ cargo test -q

running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The third test is the lesson. Node 1 leads term 1 and gets "a" onto both followers, but the replies are
thrown away, so from node 1's point of view "a" is replicated but not committed -- commit index stays 0.
Then node 2 wins term 2. It legally holds "a" and is up-to-date, so the election restriction lets it
through. Now the trap: "a" is on all three nodes, a clear majority, and the old count-alone rule would
have node 2 declare it committed on its first heartbeat. The term restriction refuses -- "a" is a term-1
entry and node 2 is in term 2 -- so commit index stays 0. Only when node 2 proposes its own term-2 entry
"b" and that reaches a majority does the commit index jump to 2, carrying "a" with it. The moment node 2
proves its leadership on a current-term entry, the old entry is safe, and not one instant sooner.

## Why the two rules are enough

Put them together and you have Leader Completeness. A committed entry is, by the commit restriction, one
that a leader committed by replicating a current-term entry to a majority -- so a majority holds it and
its whole prefix. Any future election needs a majority, which overlaps that one in at least one node,
and that node holds the committed entry. The election restriction then refuses to elect anyone whose log
is behind that node -- so the winner must also hold the entry. The committed entry is therefore in every
future leader's log, which is exactly Leader Completeness, and from it follows the State Machine Safety
property: no two nodes ever apply different commands at the same log index. These two small rules are the
entire reason Raft is correct, and skipping either is how real implementations ship data-loss bugs.

```quiz
id: sc-election-restriction
question: "A voter's log ends with an entry from term 5. A candidate requests a vote with lastLogTerm 4, lastLogIndex 1000 (a much longer log). Does the voter grant it?"
options:
  - text: "No: up-to-date is judged by last term first, and the candidate's last term (4) is lower than the voter's (5), so a longer log does not save it"
    correct: true
  - text: "Yes: the candidate's log is far longer, so it is more up-to-date"
    correct: false
  - text: "Yes, but only if the candidate's term in the RequestVote is higher than the voter's current term"
    correct: false
  - text: "No, because a candidate may never have a longer log than the voter"
    correct: false
explain: "Up-to-date compares the last entry: higher last term wins, and only when the last terms are equal does the longer log win. The candidate's last term is 4 against the voter's 5, so the voter's log is more up-to-date regardless of length, and the vote is refused. This is the case the restriction exists for: a node with many entries from an old term is behind a node with even one entry from a newer term, because the newer-term entry reflects a more recent leader. Length alone is never the tiebreak unless the last terms match."
```

```quiz
id: sc-commit-restriction
question: "A term-3 leader finds an entry from term 2 replicated on a majority of the cluster. May it mark that entry committed?"
options:
  - text: "Not on that basis alone; it may only commit the term-2 entry indirectly, by committing a term-3 entry above it on a majority"
    correct: true
  - text: "Yes: an entry on a majority is committed by definition, regardless of term"
    correct: false
  - text: "Yes, as long as the leader also holds the entry itself"
    correct: false
  - text: "No, and it must delete the term-2 entry since it belongs to an old term"
    correct: false
explain: "This is the Figure 8 hazard. An entry from an earlier term sitting on a majority is not safe to commit on the count alone, because a different node could still be elected in a later term without it and overwrite it. Raft commits an entry by majority only when the entry is from the leader's current term; earlier-term entries commit as a side effect when a current-term entry above them commits, since the log is contiguous. The leader must not delete the old entry -- it is a legitimate part of the log -- it simply must not call it committed until a current-term commit locks it in."
```

```quiz
id: sc-leader-completeness
question: "How do the election restriction and the commit restriction together guarantee a committed entry is in every future leader's log?"
options:
  - text: "A committed entry is on a majority (commit restriction); any election needs a majority, which overlaps in a node holding the entry; that node refuses to vote for any less up-to-date candidate (election restriction), so the winner must also hold the entry"
    correct: true
  - text: "The leader broadcasts committed entries to all nodes before stepping down, so everyone has them"
    correct: false
  - text: "Committed entries are written to a shared disk that every future leader reads on startup"
    correct: false
  - text: "A majority of nodes veto any candidate that is missing a committed entry by a direct vote on each entry"
    correct: false
explain: "The two rules interlock. The commit restriction ensures a committed entry sits on a majority together with the current-term entry that locked it in. Any future leader is elected by a majority, and two majorities of the same cluster share at least one node -- a node that holds the committed entry. The election restriction makes that node refuse its vote to any candidate whose log is less up-to-date than its own, so no candidate missing the entry can win. The winner therefore holds every committed entry: Leader Completeness, and from it State Machine Safety. There is no shared disk, no broadcast-before-stepping-down, and no per-entry vote."
```

```mistakes
- mistake: "Granting a vote on term alone, ignoring how up-to-date the candidate's log is"
  fix: "A voter must refuse any candidate whose log is less up-to-date than its own -- lower last term, or equal last term and shorter. Without this a node missing committed entries can be elected and erase them. The check belongs on the voter, because the voter is the one holding the entry that must survive."
- mistake: "Comparing logs by length to decide which is more up-to-date"
  fix: "Compare the last term first; only when the last terms are equal does the longer log win. A long log full of old-term entries is behind a short log whose last entry is from a newer term."
- mistake: "Committing any entry a majority holds, regardless of its term"
  fix: "A leader commits by majority only an entry from its own current term; earlier-term entries commit indirectly when a current-term entry above them commits. Committing an old entry on the count alone is the Figure 8 bug and can lose data after a leader change."
- mistake: "Deleting an old-term entry because the new leader is in a higher term"
  fix: "An entry from an earlier term is a legitimate part of the log and is kept; the only question is when it may be called committed. Deleting it would itself destroy history. Hold it, and let a current-term commit above it make it durable."
```

## Practice

```task
id: xsc-make-it-safe
title: "Add the two safety rules"
goal: |
  The crate at `/home/learner/lab/raft/safety-task` is the full Raft with the two safety rules stubbed
  with `todo!()`:

  - `log_is_current(cand_last_index, cand_last_term)` -- the election restriction. Return true when the
    candidate's log is at least as up-to-date as ours: its last term is higher than ours, or the last
    terms are equal and its last index is at least ours.
  - `advance_commit` -- the commit restriction. Walk every index above the current commit index up to the
    last; an index counts only if the entry there is from the current term; for a qualifying index,
    count the leader plus every peer whose matchIndex reaches it, and raise commitIndex to the highest
    such index a majority hold.

  The vote handler already calls `log_is_current`, and the reply handler already calls `advance_commit`.
  Implement both so a behind candidate is refused and a prior-term entry is not committed on a count
  alone. `cargo test` must pass.
folder: /home/learner/lab/raft/safety-task
setup: |
  if [ ! -e /home/learner/lab/raft/safety-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/raft/safety-task/src
    cd /home/learner/lab/raft/safety-task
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
      pub fn last_log_term(&self) -> u64 { self.term_at(self.last_log_index()) }

      fn log_is_current(&self, cand_last_index: u64, cand_last_term: u64) -> bool {
          todo!("true if cand_last_term > my last term, or equal last terms and cand_last_index >= my last index")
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
          todo!("raise commit_index to the highest N <= last whose entry is from the CURRENT term and \
                 which the leader plus a majority of peers' match_index values hold")
      }

      pub fn step(&mut self, env: Envelope) -> Vec<Envelope> {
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
  - "log_is_current: let my = self.last_log_term(); cand_last_term > my || (cand_last_term == my && cand_last_index >= self.last_log_index())"
  - "advance_commit: for n in (self.commit_index+1)..=self.last_log_index() { if self.term_at(n) != self.current_term { continue; } count leader (1) + peers with match_index[p] >= n; if is_majority(count) { self.commit_index = n; } }"
  - "The term check in advance_commit is the whole fix: without `self.term_at(n) == self.current_term`, a new leader would commit a prior-term entry on a majority and could then lose it."
checks:
  - name: "the two safety rules behave correctly"
    run: |
      sy-test /home/learner/lab/raft/safety-task <<'RS'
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
      fn cluster() -> Vec<Node> {
          vec![Node::new(1, vec![2,3], 3), Node::new(2, vec![1,3], 8), Node::new(3, vec![1,2], 9)]
      }

      #[test]
      fn behind_is_refused_up_to_date_is_granted() {
          let mut n = Node::new(1, vec![2,3], 5);
          n.log = vec![LogEntry{term:1,command:"a".into()}, LogEntry{term:2,command:"b".into()}];
          n.current_term = 2;
          let out = n.step(Envelope{from:2,to:1,
              msg:Msg::RequestVote{term:3,candidate:2,last_log_index:1,last_log_term:1}});
          assert!(matches!(out[0].msg, Msg::RequestVoteReply{granted:false,..}));

          let mut m = Node::new(1, vec![2,3], 5);
          m.log = vec![LogEntry{term:1,command:"a".into()}, LogEntry{term:2,command:"b".into()}];
          m.current_term = 2;
          let out = m.step(Envelope{from:3,to:1,
              msg:Msg::RequestVote{term:3,candidate:3,last_log_index:2,last_log_term:2}});
          assert!(matches!(out[0].msg, Msg::RequestVoteReply{granted:true,..}));
      }

      #[test]
      fn prior_term_entry_waits_for_a_current_term_commit() {
          let mut nodes = cluster();
          run(&mut nodes, 6);
          assert_eq!(nodes[0].role, Role::Leader);
          let out = nodes[0].propose("a");
          for env in out {
              let i = nodes.iter().position(|n| n.id == env.to).unwrap();
              let _dropped = nodes[i].step(env);
          }
          assert_eq!(nodes[0].commit_index, 0);
          let mut seed = Vec::new();
          for _ in 0..20 {
              seed = nodes[1].tick();
              if nodes[1].role == Role::Candidate { break; }
          }
          drain(&mut nodes, seed);
          assert_eq!(nodes[1].role, Role::Leader);
          assert_eq!(nodes[1].current_term, 2);
          run(&mut nodes, 2);
          assert_eq!(nodes[1].commit_index, 0, "term-1 entry not committed by majority alone");
          let out = nodes[1].propose("b");
          drain(&mut nodes, out);
          run(&mut nodes, 2);
          assert_eq!(nodes[1].commit_index, 2, "current-term commit carries the old entry");
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stubbed methods are implemented"
    run: |
      cd /home/learner/lab/raft/safety-task
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo WIRED; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/raft/safety-task
  cat > src/lib.rs <<'RS'
  use std::collections::{HashMap, HashSet};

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
      pub fn last_log_term(&self) -> u64 { self.term_at(self.last_log_index()) }

      fn log_is_current(&self, cand_last_index: u64, cand_last_term: u64) -> bool {
          let my = self.last_log_term();
          cand_last_term > my || (cand_last_term == my && cand_last_index >= self.last_log_index())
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

      pub fn step(&mut self, env: Envelope) -> Vec<Envelope> {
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

Your Raft is now safe: a committed entry survives any election the cluster can hold, because no node
missing it can be elected and no leader calls an entry committed before a current-term commit locks it
in. One thing is still missing, and it is the difference between a Raft that survives a network fault and
one that survives a power cut. Everything the node knows -- its term, its vote, its log -- lives in
memory, so a crash forgets it, and a node that forgets its vote can vote twice in one term and elect two
leaders. The last lesson persists the three pieces of state that must outlive a restart.
