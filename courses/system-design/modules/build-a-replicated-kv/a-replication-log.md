---
id: a-replication-log
title: "A replication log"
summary: "Every replication scheme in this part -- single-leader, multi-leader, leaderless -- rests on the same object underneath: an ordered log of writes that a follower can replay. This lesson builds that log in Rust. It is an append-only file where each write gets a monotonically increasing sequence number, the write is fsynced before the append returns, and a follower asks for everything after the last sequence number it has seen. You build it, prove the order and the sequence survive a restart, and read the exact bytes a follower would pull. It is the foundation the next three lessons ship, serve and heal."
minutes: 32
objectives:
  - "Explain why a replicated store needs a single totally-ordered log of writes, and what the sequence number is for"
  - "Implement an append-only replication log that assigns a monotonic sequence number and fsyncs before it returns"
  - "Serve a follower's cursor: return the entries after a given sequence number, in order"
  - "Replay the log on open so the leader's state and its next sequence number survive a restart"
  - "Say what this log shares with a write-ahead log and where a replication log goes further"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Chapter 6)"
    url: https://dataintensive.net/
  - title: "Database Internals (Petrov) -- Part II: Distributed Systems"
    url: https://www.databass.dev/
resources:
  - title: "The Log: What every software engineer should know about real-time data's unifying abstraction"
    url: https://engineering.linkedin.com/distributed-systems/log-what-every-software-engineer-should-know-about-real-time-datas-unifying-abstraction
    kind: article
  - title: "Rust std -- BufRead::lines"
    url: https://doc.rust-lang.org/std/io/trait.BufRead.html
    kind: reference
---

This module builds the thing the whole part has been describing: a key-value store that keeps a leader
and a follower in step, serves reads from the follower, and survives losing the follower for a while.
Four lessons, one program. This first lesson builds the piece every replication scheme rests on, and
the one you have already met twice in this course wearing other names: an ordered log of writes.

You saw it in Part 2 as the **write-ahead log** -- the sequential file a storage engine appends to
before it touches its data, so a crash cannot lose an acknowledged write. You saw it again at the start
of this part, when a PostgreSQL leader streamed its WAL to its followers and they replayed it byte for
byte. The insight that ties those together, and that this lesson makes concrete, is that **replication
is log shipping**. If you can write every change to an ordered log, and you can hand a follower the
part of that log it has not seen yet, the follower can replay it and arrive at exactly the leader's
state. Not a similar state -- the same one, because it applied the same writes in the same order.

So the log has two jobs, and they pull in slightly different directions. For durability it must be on
disk before a write is acknowledged, which is the WAL's job. For replication it must be *addressable*:
a follower that has applied the first 40 writes needs to say "give me everything after 40", so each
entry needs a stable position a follower can name. That position is a **sequence number** -- a counter
that starts at 1 and goes up by one for every write, forever. It is the follower's cursor into the log
and the single most important field in this lesson.

```mermaid
flowchart TB
  C[client write: put k=v] --> A["leader: append to the log<br/>assign seq = last + 1"]
  A --> F["fsync: wait until the entry<br/>is on disk"]
  F --> K[acknowledge seq to the client]
  A -.the same ordered entries.-> P1["follower asks:<br/>SINCE 40"]
  P1 --> R["leader returns entries 41, 42, ...<br/>in order"]
  R --> AP[follower replays them and<br/>advances its cursor to 42]
```

Two properties of that picture carry the rest of the module. First, **the order is total**: there is
one log, one counter, and every write has exactly one position in it, decided by the single leader. A
follower that replays entries 1 through 42 in that order is never in a state the leader was not in on
its way to 42. Second, **the sequence number is monotonic and gapless**: because one leader assigns it
and only ever appends, entry *n* sits at position *n*, so "everything after 40" is just "the slice from
index 40 onward". We lean on both.

## What an entry is

An entry is a sequence number and a write. A write is either setting a key to a value or deleting a
key -- the two operations a key-value store supports. We encode each entry as one line of text so you
can read the log with your eyes, the way the LSM lesson did: `seq`, then the operation, then the key,
then (for a put) the value, tab-separated.

```mermaid
flowchart LR
  E1["1 PUT alice 100"] --> E2["2 PUT bob 50"] --> E3["3 DEL alice"] --> E4["4 PUT carol 7"]
```

That is the log as a follower sees it: a sequence of entries, each with its number, in the order the
leader applied them. Replaying it from the start builds the map `{bob: 50, carol: 7}` -- `alice` was
set and then deleted, and the delete, being later, wins. This is the same "a delete is a record, not
the absence of one" idea from the LSM memtable, except here the record carries its position in the
global order, which is what lets a follower apply it at the right moment relative to everything else.

## Build it

Make a library crate. The `ReplLog` holds the entries in memory (a `Vec`, because position *is* the
index) and an open append handle to the file. Read it, then we build and test it.

```rust
//! A replication log: an append-only, totally ordered list of writes.

use std::collections::BTreeMap;
use std::fs::{File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::path::{Path, PathBuf};

/// One write: set a key, or delete it.
#[derive(Clone, Debug, PartialEq)]
pub enum Op {
    Put(String, String),
    Delete(String),
}

/// A log entry: a sequence number and the write it records. The sequence
/// number is the follower's cursor -- it asks for everything after the last
/// one it has applied.
#[derive(Clone, Debug, PartialEq)]
pub struct Entry {
    pub seq: u64,
    pub op: Op,
}

/// The replication log, persisted one line per entry and fsynced before an
/// append returns.
pub struct ReplLog {
    entries: Vec<Entry>,
    file: File,
    path: PathBuf,
}

impl ReplLog {
    /// Open the log at `path`, replaying any entries already on disk so the
    /// in-memory list and the next sequence number survive a restart.
    pub fn open(path: &Path) -> io::Result<ReplLog> {
        let mut entries = Vec::new();
        if path.exists() {
            let f = File::open(path)?;
            for line in BufReader::new(f).lines() {
                let line = line?;
                if line.is_empty() {
                    continue;
                }
                if let Some(e) = parse_entry(&line) {
                    entries.push(e);
                }
            }
        }
        let file = OpenOptions::new().create(true).append(true).open(path)?;
        Ok(ReplLog { entries, file, path: path.to_path_buf() })
    }

    /// The highest sequence number in the log, or 0 when it is empty.
    pub fn last_seq(&self) -> u64 {
        self.entries.last().map(|e| e.seq).unwrap_or(0)
    }

    /// Append one write: assign the next sequence number, write the line to
    /// disk, fsync it, and only then keep it in memory. Returns the new seq.
    pub fn append(&mut self, op: Op) -> io::Result<u64> {
        let seq = self.last_seq() + 1;
        writeln!(self.file, "{}", encode_entry(seq, &op))?;
        self.file.sync_all()?;
        self.entries.push(Entry { seq, op });
        Ok(seq)
    }

    /// The entries whose sequence number is greater than `after`, in order.
    /// This is exactly what a follower pulls, given the last seq it applied.
    pub fn entries_after(&self, after: u64) -> &[Entry] {
        let start = (after as usize).min(self.entries.len());
        &self.entries[start..]
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    pub fn path(&self) -> &Path {
        &self.path
    }
}

/// Encode one entry as a log line: `seq<TAB>PUT<TAB>key<TAB>value` or
/// `seq<TAB>DEL<TAB>key`. Keys and values may not contain a tab or a newline.
pub fn encode_entry(seq: u64, op: &Op) -> String {
    match op {
        Op::Put(k, v) => format!("{seq}\tPUT\t{k}\t{v}"),
        Op::Delete(k) => format!("{seq}\tDEL\t{k}"),
    }
}

/// Parse a log line back into an entry, or `None` if it is malformed.
pub fn parse_entry(line: &str) -> Option<Entry> {
    let mut parts = line.splitn(4, '\t');
    let seq: u64 = parts.next()?.parse().ok()?;
    let op = match parts.next()? {
        "PUT" => Op::Put(parts.next()?.to_string(), parts.next().unwrap_or("").to_string()),
        "DEL" => Op::Delete(parts.next()?.to_string()),
        _ => return None,
    };
    Some(Entry { seq, op })
}

/// Apply one op to a materialised key-value map -- what a follower does with
/// each entry it pulls.
pub fn apply(map: &mut BTreeMap<String, String>, op: &Op) {
    match op {
        Op::Put(k, v) => {
            map.insert(k.clone(), v.clone());
        }
        Op::Delete(k) => {
            map.remove(k);
        }
    }
}
```

Three decisions worth naming. `append` does the WAL dance in the one safe order: it writes the line,
`sync_all` (the fsync) blocks until the disk confirms, and only then is the entry kept in memory and the
sequence number returned to the caller. If the process dies after the fsync but before the return, the
entry is on disk and `open` will replay it; the caller never got its `seq`, so it will retry, which is at
worst a duplicate. Do the memory insert first and a crash could acknowledge a write the log never
recorded -- the one thing a replicated store must never do, because then a follower replaying the log
would never see it and the two copies would silently disagree.

`entries_after(after)` is the whole replication interface in one method. Because the leader assigns
`seq = last + 1` and only appends, the entry with sequence number *n* is at index *n*-1, so "everything
after sequence number `after`" is the slice starting at index `after`. A follower that has applied up to
40 calls `entries_after(40)` and gets 41 onward, in order. That gapless, position-equals-index property
is a gift of the single leader; multi-leader and leaderless replication, which have no single counter,
have to work much harder to answer the same question.

`apply` is deliberately separate from the log. The log records *what happened*; `apply` is what a reader
-- the leader serving its own reads, or a follower replaying -- does to turn the log into a map it can
answer `get` from. Keeping them apart is what lets the next lesson put the log on one machine and the
`apply` on another.

Now scaffold the crate and run its test. The test appends four writes, checks the sequence numbers and
the follower's slice, drops the log to simulate the process ending, reopens from the same file, and
checks the order and the next sequence number came back.

```console runnable
$ mkdir -p ~/lab/kvrepl/log/src && cd ~/lab/kvrepl/log
$ cat > Cargo.toml <<'EOF'
[package]
name = "kvlog"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
//! A replication log: an append-only, totally ordered list of writes.

use std::collections::BTreeMap;
use std::fs::{File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, PartialEq)]
pub enum Op {
    Put(String, String),
    Delete(String),
}

#[derive(Clone, Debug, PartialEq)]
pub struct Entry {
    pub seq: u64,
    pub op: Op,
}

pub struct ReplLog {
    entries: Vec<Entry>,
    file: File,
    path: PathBuf,
}

impl ReplLog {
    pub fn open(path: &Path) -> io::Result<ReplLog> {
        let mut entries = Vec::new();
        if path.exists() {
            let f = File::open(path)?;
            for line in BufReader::new(f).lines() {
                let line = line?;
                if line.is_empty() { continue; }
                if let Some(e) = parse_entry(&line) { entries.push(e); }
            }
        }
        let file = OpenOptions::new().create(true).append(true).open(path)?;
        Ok(ReplLog { entries, file, path: path.to_path_buf() })
    }

    pub fn last_seq(&self) -> u64 {
        self.entries.last().map(|e| e.seq).unwrap_or(0)
    }

    pub fn append(&mut self, op: Op) -> io::Result<u64> {
        let seq = self.last_seq() + 1;
        writeln!(self.file, "{}", encode_entry(seq, &op))?;
        self.file.sync_all()?;
        self.entries.push(Entry { seq, op });
        Ok(seq)
    }

    pub fn entries_after(&self, after: u64) -> &[Entry] {
        let start = (after as usize).min(self.entries.len());
        &self.entries[start..]
    }

    pub fn len(&self) -> usize { self.entries.len() }
    pub fn is_empty(&self) -> bool { self.entries.is_empty() }
    pub fn path(&self) -> &Path { &self.path }
}

pub fn encode_entry(seq: u64, op: &Op) -> String {
    match op {
        Op::Put(k, v) => format!("{seq}\tPUT\t{k}\t{v}"),
        Op::Delete(k) => format!("{seq}\tDEL\t{k}"),
    }
}

pub fn parse_entry(line: &str) -> Option<Entry> {
    let mut parts = line.splitn(4, '\t');
    let seq: u64 = parts.next()?.parse().ok()?;
    let op = match parts.next()? {
        "PUT" => Op::Put(parts.next()?.to_string(), parts.next().unwrap_or("").to_string()),
        "DEL" => Op::Delete(parts.next()?.to_string()),
        _ => return None,
    };
    Some(Entry { seq, op })
}

pub fn apply(map: &mut BTreeMap<String, String>, op: &Op) {
    match op {
        Op::Put(k, v) => { map.insert(k.clone(), v.clone()); }
        Op::Delete(k) => { map.remove(k); }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp(tag: &str) -> PathBuf {
        let t = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
        let p = std::env::temp_dir().join(format!("kvlog_{tag}_{t}"));
        std::fs::create_dir_all(&p).unwrap();
        p
    }

    #[test]
    fn order_and_cursor_survive_a_restart() {
        let path = tmp("restart").join("repl.log");
        {
            let mut log = ReplLog::open(&path).unwrap();
            assert_eq!(log.last_seq(), 0);
            assert_eq!(log.append(Op::Put("alice".into(), "100".into())).unwrap(), 1);
            assert_eq!(log.append(Op::Put("bob".into(), "50".into())).unwrap(), 2);
            assert_eq!(log.append(Op::Delete("alice".into())).unwrap(), 3);
            assert_eq!(log.append(Op::Put("carol".into(), "7".into())).unwrap(), 4);
            // a follower at 2 pulls 3 and 4, in order
            let tail: Vec<Entry> = log.entries_after(2).to_vec();
            assert_eq!(tail.len(), 2);
            assert_eq!(tail[0].seq, 3);
            assert_eq!(tail[1].seq, 4);
            assert_eq!(log.entries_after(4).len(), 0);
        } // dropped: memory is gone, only the file remains
        let log = ReplLog::open(&path).unwrap();
        assert_eq!(log.last_seq(), 4); // next append would be 5
        let mut map = BTreeMap::new();
        for e in log.entries_after(0) { apply(&mut map, &e.op); }
        assert_eq!(map.get("bob").map(|s| s.as_str()), Some("50"));
        assert_eq!(map.get("carol").map(|s| s.as_str()), Some("7"));
        assert_eq!(map.get("alice"), None); // set then deleted, delete wins
    }
}
EOF
$ cargo test -q

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The log is just text, so read what the test wrote -- four entries, each with its position, in the order
they happened:

```console runnable
$ cat "$(find /tmp -name repl.log -path '*kvlog_restart*' | head -1)"
1	PUT	alice	100
2	PUT	bob	50
3	DEL	alice
4	PUT	carol	7
```

## What this log is, and is not, yet

What you have is the leader's half of replication: a durable, ordered record of every write, with a
cursor a follower can use to ask for the part it is missing. It is a superset of a write-ahead log. A
plain WAL exists to make one machine's writes survive a crash, and it can be truncated the moment the
data is safely in the main store, because nobody else will ever read it. A replication log cannot be
thrown away so eagerly: a follower that has been offline still needs the entries it missed, so the
leader has to keep them until every follower has them -- which is exactly the replication slot you met
in the single-leader module, and exactly the problem the last lesson of this module runs into.

What it is not yet is replicated. The log sits on one machine; nothing is shipping it anywhere, and
nothing is replaying it on a second node. That is the next lesson: a leader that serves `entries_after`
over the network, and a follower that pulls, applies in order with the `apply` you just wrote, and
advances its cursor. The log you built here is the thing that travels on the wire.

```quiz
id: rl-why-seq
question: "Why does every entry in the replication log carry a monotonically increasing sequence number?"
options:
  - text: "It is the follower's cursor: a follower that has applied up to seq N asks the leader for everything after N, and the leader can answer because position in the log equals the sequence number"
    correct: true
  - text: "To sort the writes, because they can arrive at the leader out of order"
    correct: false
  - text: "So the leader can detect and reject duplicate keys"
    correct: false
  - text: "It is a checksum that detects corruption in the log file"
    correct: false
explain: "The sequence number is an address into the log. A follower names the last position it applied, and the leader returns everything after it, in order. Because a single leader assigns seq = last + 1 and only appends, the numbers are gapless and position equals sequence number, so answering the pull is a slice. The writes are not out of order (one leader decides the order), it is not about duplicate keys, and it is not a checksum -- it is the cursor that makes a follower able to catch up from wherever it left off."
```

```quiz
id: rl-fsync-order
question: "append writes the line to the file, calls sync_all, and only then pushes the entry into the in-memory Vec and returns the seq. Why that order?"
options:
  - text: "So an acknowledged write is always on disk: a crash can only lose a write whose seq the caller never received, which the caller retries -- the log is never missing a write the leader claimed to take"
    correct: true
  - text: "Because Vec::push can fail and must run last so the file is not left half-written"
    correct: false
  - text: "sync_all empties the Vec, so it has to run before the push or the entry would be erased"
    correct: false
  - text: "The order does not matter here; it is only a style choice"
    correct: false
explain: "This is the write-ahead rule from Part 2 applied to replication. Durability is defined against the acknowledgement: once the leader returns a seq, that write must survive, because a follower will eventually replay it and the two copies must agree. Logging and fsyncing first makes 'it is on disk' true before the write is ever acknowledged, so the worst a crash does is drop an unacknowledged write the caller retries. Pushing to memory and acknowledging first would open a window where the leader has promised a write the log does not hold."
```

```quiz
id: rl-entries-after
question: "A follower has applied up to sequence number 40 and calls entries_after(40). How does the leader answer it so cheaply, and what property makes that possible?"
options:
  - text: "It returns the slice of the entry list from index 40 onward; because one leader assigns gapless sequence numbers by appending, the entry with seq N sits at index N-1, so 'after 40' is just a slice"
    correct: true
  - text: "It scans the whole log comparing each entry's seq to 40 and collecting the larger ones"
    correct: false
  - text: "It re-reads the file from disk and filters it every time a follower asks"
    correct: false
  - text: "It cannot answer cheaply; the follower must always replay from the beginning"
    correct: false
explain: "Because a single leader only ever appends and assigns seq = last + 1, the sequence numbers are contiguous from 1 and the entry with seq N is at index N-1. So 'everything after 40' is the slice starting at index 40 -- no scan, no filter, no re-read. This gapless, position-equals-seq property is a direct benefit of having one writer deciding the order, and it is precisely the thing multi-leader and leaderless systems give up and must replace with vector clocks or version vectors."
```

```mistakes
- mistake: "Acknowledging a write before the log entry is fsynced to disk"
  fix: "A replicated store must never claim a write it could lose, because a follower replays the log and the copies must agree. Append the entry, sync_all it, and only then return its sequence number. A crash can then only drop a write the caller never saw acknowledged, which it retries."
- mistake: "Letting a follower catch up by replaying the whole log from the beginning every time"
  fix: "Give each entry a sequence number and let the follower name the last one it applied; return only the entries after it. Replaying from zero is correct but gets slower every day and is wasteful for a follower that is only a little behind."
- mistake: "Treating the replication log like a write-ahead log you can truncate as soon as the data is stored"
  fix: "A WAL has one reader -- recovery -- so it can be freed once the data is durable. A replication log has followers that may be behind or temporarily gone, so the leader must retain entries until every follower has them. That retention is what a replication slot tracks, and forgetting it is how a reconnecting follower discovers the entries it needs are gone."
- mistake: "Recording a delete by dropping the key instead of logging a delete entry"
  fix: "The log is a record of what happened, in order. A delete is an event with its own position, and a follower must apply it at the right moment relative to a later re-put of the same key. Log DEL as an entry with a sequence number, exactly like a put."
```

## Practice

```task
id: xrl-log-and-cursor
title: "Assign the sequence number, serve the cursor"
goal: |
  The crate at `/home/learner/lab/kvrepl/log-task` is the replication log. `open` already replays the
  file, and `last_seq`, `encode_entry`, `parse_entry` and `apply` are written. Two methods are stubbed
  with `todo!()`: `append` and `entries_after`.

  Implement both so the log is durable and addressable:

  - `append(op)` assigns the next sequence number (`last_seq() + 1`), writes the entry's line to the
    file with `encode_entry`, fsyncs the file with `sync_all`, then pushes the `Entry` into `self.entries`
    and returns the new sequence number. The disk steps must come before the in-memory push, so a crash
    can never acknowledge a write the log does not hold.
  - `entries_after(after)` returns the slice of `self.entries` whose sequence number is greater than
    `after`, in order. Because sequence numbers are gapless and start at 1, that is the slice starting at
    index `after` (clamped to the length so a follower that is fully caught up gets an empty slice).

  When you are done, `cargo test` must pass, including the test that reopens the log and checks the order
  and the next sequence number survived.
folder: /home/learner/lab/kvrepl/log-task
setup: |
  if [ ! -e /home/learner/lab/kvrepl/log-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/kvrepl/log-task/src
    cd /home/learner/lab/kvrepl/log-task
    printf '[package]\nname = "kvlog"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! A replication log: an append-only, totally ordered list of writes.

  use std::collections::BTreeMap;
  use std::fs::{File, OpenOptions};
  use std::io::{self, BufRead, BufReader, Write};
  use std::path::{Path, PathBuf};

  #[derive(Clone, Debug, PartialEq)]
  pub enum Op {
      Put(String, String),
      Delete(String),
  }

  #[derive(Clone, Debug, PartialEq)]
  pub struct Entry {
      pub seq: u64,
      pub op: Op,
  }

  pub struct ReplLog {
      entries: Vec<Entry>,
      file: File,
      path: PathBuf,
  }

  impl ReplLog {
      pub fn open(path: &Path) -> io::Result<ReplLog> {
          let mut entries = Vec::new();
          if path.exists() {
              let f = File::open(path)?;
              for line in BufReader::new(f).lines() {
                  let line = line?;
                  if line.is_empty() { continue; }
                  if let Some(e) = parse_entry(&line) { entries.push(e); }
              }
          }
          let file = OpenOptions::new().create(true).append(true).open(path)?;
          Ok(ReplLog { entries, file, path: path.to_path_buf() })
      }

      pub fn last_seq(&self) -> u64 {
          self.entries.last().map(|e| e.seq).unwrap_or(0)
      }

      pub fn append(&mut self, op: Op) -> io::Result<u64> {
          todo!("assign last_seq()+1, writeln! the encoded entry, sync_all, push the Entry, return seq")
      }

      pub fn entries_after(&self, after: u64) -> &[Entry] {
          todo!("return the slice of self.entries starting at index `after`, clamped to the length")
      }

      pub fn len(&self) -> usize { self.entries.len() }
      pub fn is_empty(&self) -> bool { self.entries.is_empty() }
      pub fn path(&self) -> &Path { &self.path }
  }

  pub fn encode_entry(seq: u64, op: &Op) -> String {
      match op {
          Op::Put(k, v) => format!("{seq}\tPUT\t{k}\t{v}"),
          Op::Delete(k) => format!("{seq}\tDEL\t{k}"),
      }
  }

  pub fn parse_entry(line: &str) -> Option<Entry> {
      let mut parts = line.splitn(4, '\t');
      let seq: u64 = parts.next()?.parse().ok()?;
      let op = match parts.next()? {
          "PUT" => Op::Put(parts.next()?.to_string(), parts.next().unwrap_or("").to_string()),
          "DEL" => Op::Delete(parts.next()?.to_string()),
          _ => return None,
      };
      Some(Entry { seq, op })
  }

  pub fn apply(map: &mut BTreeMap<String, String>, op: &Op) {
      match op {
          Op::Put(k, v) => { map.insert(k.clone(), v.clone()); }
          Op::Delete(k) => { map.remove(k); }
      }
  }
  RS
  fi
hints:
  - "append: let seq = self.last_seq() + 1; writeln!(self.file, \"{}\", encode_entry(seq, &op))?; self.file.sync_all()?; self.entries.push(Entry { seq, op }); Ok(seq)"
  - "The fsync (sync_all) must happen before the push, so a crash cannot leave an acknowledged write out of the log."
  - "entries_after: let start = (after as usize).min(self.entries.len()); &self.entries[start..]  -- clamping to the length makes a caught-up follower get an empty slice instead of a panic."
checks:
  - name: "the log assigns seqs, serves the cursor, and survives a restart"
    run: |
      sy-test /home/learner/lab/kvrepl/log-task <<'RS'
      use kvlog::{apply, Entry, Op, ReplLog};
      use std::collections::BTreeMap;
      use std::path::PathBuf;

      fn tmp(tag: &str) -> PathBuf {
          let t = std::time::SystemTime::now()
              .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
          let p = std::env::temp_dir().join(format!("kvlogtask_{tag}_{t}"));
          std::fs::create_dir_all(&p).unwrap();
          p
      }

      #[test]
      fn seqs_and_cursor() {
          let path = tmp("c").join("repl.log");
          let mut log = ReplLog::open(&path).unwrap();
          assert_eq!(log.append(Op::Put("a".into(), "1".into())).unwrap(), 1);
          assert_eq!(log.append(Op::Put("b".into(), "2".into())).unwrap(), 2);
          assert_eq!(log.append(Op::Delete("a".into())).unwrap(), 3);
          assert_eq!(log.last_seq(), 3);
          let tail: Vec<Entry> = log.entries_after(1).to_vec();
          assert_eq!(tail.len(), 2);
          assert_eq!(tail[0].seq, 2);
          assert_eq!(tail[1].seq, 3);
          assert_eq!(log.entries_after(3).len(), 0);
          assert_eq!(log.entries_after(99).len(), 0); // caught-up, clamped, no panic
      }

      #[test]
      fn order_survives_reopen() {
          let path = tmp("r").join("repl.log");
          {
              let mut log = ReplLog::open(&path).unwrap();
              log.append(Op::Put("alice".into(), "100".into())).unwrap();
              log.append(Op::Put("bob".into(), "50".into())).unwrap();
              log.append(Op::Delete("alice".into())).unwrap();
          }
          let log = ReplLog::open(&path).unwrap();
          assert_eq!(log.last_seq(), 3);
          let mut map = BTreeMap::new();
          for e in log.entries_after(0) { apply(&mut map, &e.op); }
          assert_eq!(map.get("bob").map(|s| s.as_str()), Some("50"));
          assert_eq!(map.get("alice"), None);
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stubs are implemented and the append is fsynced"
    run: |
      cd /home/learner/lab/kvrepl/log-task
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED
      elif grep -q 'sync_all' src/lib.rs; then echo WIRED
      else echo NO_FSYNC; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/kvrepl/log-task
  cat > src/lib.rs <<'RS'
  //! A replication log: an append-only, totally ordered list of writes.

  use std::collections::BTreeMap;
  use std::fs::{File, OpenOptions};
  use std::io::{self, BufRead, BufReader, Write};
  use std::path::{Path, PathBuf};

  #[derive(Clone, Debug, PartialEq)]
  pub enum Op {
      Put(String, String),
      Delete(String),
  }

  #[derive(Clone, Debug, PartialEq)]
  pub struct Entry {
      pub seq: u64,
      pub op: Op,
  }

  pub struct ReplLog {
      entries: Vec<Entry>,
      file: File,
      path: PathBuf,
  }

  impl ReplLog {
      pub fn open(path: &Path) -> io::Result<ReplLog> {
          let mut entries = Vec::new();
          if path.exists() {
              let f = File::open(path)?;
              for line in BufReader::new(f).lines() {
                  let line = line?;
                  if line.is_empty() { continue; }
                  if let Some(e) = parse_entry(&line) { entries.push(e); }
              }
          }
          let file = OpenOptions::new().create(true).append(true).open(path)?;
          Ok(ReplLog { entries, file, path: path.to_path_buf() })
      }

      pub fn last_seq(&self) -> u64 {
          self.entries.last().map(|e| e.seq).unwrap_or(0)
      }

      pub fn append(&mut self, op: Op) -> io::Result<u64> {
          let seq = self.last_seq() + 1;
          writeln!(self.file, "{}", encode_entry(seq, &op))?;
          self.file.sync_all()?;
          self.entries.push(Entry { seq, op });
          Ok(seq)
      }

      pub fn entries_after(&self, after: u64) -> &[Entry] {
          let start = (after as usize).min(self.entries.len());
          &self.entries[start..]
      }

      pub fn len(&self) -> usize { self.entries.len() }
      pub fn is_empty(&self) -> bool { self.entries.is_empty() }
      pub fn path(&self) -> &Path { &self.path }
  }

  pub fn encode_entry(seq: u64, op: &Op) -> String {
      match op {
          Op::Put(k, v) => format!("{seq}\tPUT\t{k}\t{v}"),
          Op::Delete(k) => format!("{seq}\tDEL\t{k}"),
      }
  }

  pub fn parse_entry(line: &str) -> Option<Entry> {
      let mut parts = line.splitn(4, '\t');
      let seq: u64 = parts.next()?.parse().ok()?;
      let op = match parts.next()? {
          "PUT" => Op::Put(parts.next()?.to_string(), parts.next().unwrap_or("").to_string()),
          "DEL" => Op::Delete(parts.next()?.to_string()),
          _ => return None,
      };
      Some(Entry { seq, op })
  }

  pub fn apply(map: &mut BTreeMap<String, String>, op: &Op) {
      match op {
          Op::Put(k, v) => { map.insert(k.clone(), v.clone()); }
          Op::Delete(k) => { map.remove(k); }
      }
  }
  RS
  cargo test -q
```

You have the leader's half of replication: a durable log that assigns a total order and a cursor a
follower can read from. The next lesson puts a network between the two and has a follower pull this log
and replay it with the `apply` you wrote, so a second machine arrives at the leader's exact state.
