---
id: a-memtable-and-a-wal
title: "A memtable and a WAL"
summary: "An LSM store takes a write by doing two things in a fixed order: it appends the write to a log on disk, waits for that append to be durable, and only then puts the value in an in-memory table. The log is the write-ahead log, the table is the memtable, and the order is the whole trick -- it turns random key writes into a sequential append and still survives a crash. In this lesson you build both in Rust, prove a write survives dropping and reopening the process, and see exactly why the append has to come first."
minutes: 34
objectives:
  - "Explain why an LSM store appends to a log before it touches memory, and what the order buys"
  - "Implement a memtable over a sorted map with a tombstone for deletes"
  - "Implement a write-ahead log that is fsynced before the write is acknowledged"
  - "Replay the log on open to rebuild the memtable, and prove a write survives a restart"
  - "Say what the WAL does not protect against, and where group commit comes in"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 3: Storage and Retrieval"
    url: https://dataintensive.net/
  - title: "The Log-Structured Merge-Tree (LSM-Tree), O'Neil, Cheng, Gawlick and O'Neil, 1996"
    url: https://www.cs.umb.edu/~poneil/lsmtree.pdf
resources:
  - title: "Database Internals (Petrov) -- Part I: Storage Engines"
    url: https://www.databass.dev/
    kind: book
  - title: "RocksDB -- Write Ahead Log File Format"
    url: https://github.com/facebook/rocksdb/wiki/Write-Ahead-Log-File-Format
    kind: docs
---

A storage engine has one job that sounds simple and is not: take a write and never lose it. The hard
part is the "never lose it" against a process that can be killed between any two instructions, on a
machine that can lose power between any two disk writes. The log-structured merge-tree -- the family
behind RocksDB, LevelDB, Cassandra, HBase and the storage under a great many newer databases -- answers
this with a design you can hold in your head, and the first two pieces of it are a log and a table.

The B-tree, which the previous module traced, updates data *in place*: a write finds the page the key
lives on and overwrites it. That is a random write to a random spot on disk, and it is why a B-tree is
read-optimised but pays on writes. An LSM store refuses to do random writes on the hot path at all.
Every write becomes an *append* to the end of a file, which a disk -- spinning or solid-state -- does
far faster than a scattered overwrite, and the sorting and merging that make reads possible are pushed
off to later, off the write path. This lesson builds the write path. The reads come in the lessons
that follow.

The write path has exactly two components:

- The **memtable**: an in-memory, sorted table of the most recent writes. Sorted, because the whole
  LSM design leans on being able to hand out keys in order later. In memory, because that is what makes
  the write fast -- no disk seek, just an insert into a map.
- The **write-ahead log** (WAL): an append-only file on disk that records every write *before* it is
  applied to the memtable. Memory does not survive a crash; the log does. The log is the memtable's
  insurance policy.

## Why the log comes first

The ordering is the entire point, so it is worth being pedantic about it. When a write arrives, the
engine must do two things: record it durably, and make it visible to reads. It could do them in either
order. Only one order is safe.

```mermaid
flowchart TB
  W[Write arrives: put k=v] --> L[Append k=v to the WAL]
  L --> F[fsync: wait until the OS confirms it is on disk]
  F --> M[Insert k=v into the in-memory memtable]
  M --> A[Acknowledge the write to the caller]
```

Follow a crash through that diagram. Suppose the machine dies the instant after the memtable insert but
before the acknowledgement. The caller never heard "done", so it will retry -- and the WAL already has
the record, so no data was lost; the retry is at worst a duplicate, which the same key value handles.
Now suppose we had done it the other way round: insert into the memtable first, acknowledge, and append
to the log afterwards. A crash between the acknowledgement and the append loses a write the caller was
*told* had succeeded. That is the one outcome a storage engine may never produce. So the log goes
first, the fsync makes "it is in the log" a fact rather than a hope, and only then does the write
become visible and acknowledged.

This is the same write-ahead rule the WAL-and-buffer-pool module states for a B-tree: *log the
intention before you change the data*. The LSM store applies it to a memtable instead of a page, but
the rule and the reason are identical.

## The shape of the data

A memtable has to represent three states for a key, and the third one trips people up. A key can have
a value. A key can be absent -- never written. And a key can be *deleted*, which is not the same as
absent: the memtable may hold the freshest news about a key, and the freshest news might be "this key
is gone", which has to win over an older value sitting in a table on disk. We record a delete as a
**tombstone** -- a marker that says "deleted" rather than removing the entry. Here the value type is
`Option<String>`, and `None` is the tombstone.

```mermaid
stateDiagram-v2
  [*] --> Absent: key never written
  Absent --> Live: put k=v
  Live --> Live: put k=v2 (overwrite)
  Live --> Tombstone: delete k
  Tombstone --> Live: put k=v3
  note right of Tombstone
    A tombstone is a record, not
    the absence of one. It must
    outrank an older value on disk.
  end note
```

## Build it

Make a small library crate. The memtable is a `BTreeMap` -- Rust's sorted map, which keeps keys in
order for free and is exactly what the flush-to-disk lesson will want -- plus an open handle to the log
file. The crate below is the whole thing; read it, then we build it and test it.

```rust
//! A tiny LSM store: the memtable and its write-ahead log.

use std::collections::BTreeMap;
use std::fs::{File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::path::{Path, PathBuf};

/// The in-memory table, backed by a write-ahead log on disk.
///
/// A value of `None` is a tombstone: the record that a key was deleted.
pub struct Memtable {
    map: BTreeMap<String, Option<String>>,
    wal: File,
    path: PathBuf,
}

impl Memtable {
    /// Opens the memtable at `path`, replaying any existing log first.
    pub fn open(path: &Path) -> io::Result<Memtable> {
        let mut map = BTreeMap::new();
        if path.exists() {
            let f = File::open(path)?;
            for line in BufReader::new(f).lines() {
                let line = line?;
                if line.is_empty() {
                    continue;
                }
                let mut parts = line.splitn(3, '\t');
                let op = parts.next().unwrap_or("");
                let key = parts.next().unwrap_or("").to_string();
                match op {
                    "PUT" => {
                        let value = parts.next().unwrap_or("").to_string();
                        map.insert(key, Some(value));
                    }
                    "DEL" => {
                        map.insert(key, None);
                    }
                    _ => {}
                }
            }
        }
        let wal = OpenOptions::new().create(true).append(true).open(path)?;
        Ok(Memtable { map, wal, path: path.to_path_buf() })
    }

    /// Records `value` for `key`: to the log first, fsynced, then to memory.
    pub fn put(&mut self, key: &str, value: &str) -> io::Result<()> {
        writeln!(self.wal, "PUT\t{key}\t{value}")?;
        self.wal.sync_all()?;
        self.map.insert(key.to_string(), Some(value.to_string()));
        Ok(())
    }

    /// Records a tombstone for `key`: to the log first, fsynced, then to memory.
    pub fn delete(&mut self, key: &str) -> io::Result<()> {
        writeln!(self.wal, "DEL\t{key}")?;
        self.wal.sync_all()?;
        self.map.insert(key.to_string(), None);
        Ok(())
    }

    /// The current value for `key`, or `None` if it is absent or deleted.
    pub fn get(&self, key: &str) -> Option<&str> {
        match self.map.get(key) {
            Some(Some(value)) => Some(value.as_str()),
            _ => None,
        }
    }

    /// The raw entry: `None` if the key was never seen, `Some(None)` for a
    /// tombstone, `Some(Some(v))` for a live value. The three states a read
    /// across levels will need.
    pub fn entry(&self, key: &str) -> Option<Option<&str>> {
        self.map.get(key).map(|v| v.as_deref())
    }

    /// The entries in ascending key order, for flushing to a table later.
    pub fn iter(&self) -> impl Iterator<Item = (&String, &Option<String>)> {
        self.map.iter()
    }

    /// How many keys the table holds, tombstones included.
    pub fn len(&self) -> usize {
        self.map.len()
    }

    /// Whether the table holds no keys at all.
    pub fn is_empty(&self) -> bool {
        self.map.is_empty()
    }

    /// The path of the write-ahead log.
    pub fn path(&self) -> &Path {
        &self.path
    }
}
```

A few decisions worth naming. The log format is one line per write: `PUT\tkey\tvalue` or `DEL\tkey`,
tab-separated. It is human-readable, which is a gift while you are learning and a liability in
production -- a real engine writes a length-prefixed binary record with a checksum so a half-written
tail can be detected and discarded. This format also cannot hold a key or value containing a tab or a
newline; a real one escapes or length-prefixes. We trade those away for a log you can `cat`.

The durability line is `self.wal.sync_all()?`. A plain `write` only hands the bytes to the operating
system, which may hold them in its page cache for a while before the disk sees them; `sync_all` is the
fsync that blocks until the disk confirms. Without it, a power cut loses writes the OS had buffered.
With it after *every* write, the engine is correct but slow -- one disk flush per write caps you at the
disk's fsync rate, a few thousand a second on good hardware. The standard fix is **group commit**:
batch many writes into one fsync, so a hundred concurrent writers share a single flush. We do the
simple, correct thing here and leave group commit as a known next step.

Now scaffold the crate and run it. The test writes, drops the memtable to simulate the process ending,
reopens from the same log, and checks the writes came back.

```console runnable
$ mkdir -p ~/lab/lsm-demo/src && cd ~/lab/lsm-demo
$ cat > Cargo.toml <<'EOF'
[package]
name = "tinylsm"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
//! A tiny LSM store: the memtable and its write-ahead log.

use std::collections::BTreeMap;
use std::fs::{File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::path::{Path, PathBuf};

pub struct Memtable {
    map: BTreeMap<String, Option<String>>,
    wal: File,
    path: PathBuf,
}

impl Memtable {
    pub fn open(path: &Path) -> io::Result<Memtable> {
        let mut map = BTreeMap::new();
        if path.exists() {
            let f = File::open(path)?;
            for line in BufReader::new(f).lines() {
                let line = line?;
                if line.is_empty() { continue; }
                let mut parts = line.splitn(3, '\t');
                let op = parts.next().unwrap_or("");
                let key = parts.next().unwrap_or("").to_string();
                match op {
                    "PUT" => { map.insert(key, Some(parts.next().unwrap_or("").to_string())); }
                    "DEL" => { map.insert(key, None); }
                    _ => {}
                }
            }
        }
        let wal = OpenOptions::new().create(true).append(true).open(path)?;
        Ok(Memtable { map, wal, path: path.to_path_buf() })
    }

    pub fn put(&mut self, key: &str, value: &str) -> io::Result<()> {
        writeln!(self.wal, "PUT\t{key}\t{value}")?;
        self.wal.sync_all()?;
        self.map.insert(key.to_string(), Some(value.to_string()));
        Ok(())
    }

    pub fn delete(&mut self, key: &str) -> io::Result<()> {
        writeln!(self.wal, "DEL\t{key}")?;
        self.wal.sync_all()?;
        self.map.insert(key.to_string(), None);
        Ok(())
    }

    pub fn get(&self, key: &str) -> Option<&str> {
        match self.map.get(key) { Some(Some(v)) => Some(v.as_str()), _ => None }
    }

    pub fn entry(&self, key: &str) -> Option<Option<&str>> {
        self.map.get(key).map(|v| v.as_deref())
    }

    pub fn iter(&self) -> impl Iterator<Item = (&String, &Option<String>)> {
        self.map.iter()
    }

    pub fn len(&self) -> usize { self.map.len() }
    pub fn is_empty(&self) -> bool { self.map.is_empty() }
    pub fn path(&self) -> &Path { &self.path }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp(tag: &str) -> PathBuf {
        let t = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
        let p = std::env::temp_dir().join(format!("lsm_{tag}_{t}"));
        std::fs::create_dir_all(&p).unwrap();
        p
    }

    #[test]
    fn survives_a_restart() {
        let wal = tmp("restart").join("wal.log");
        {
            let mut mt = Memtable::open(&wal).unwrap();
            mt.put("alice", "1").unwrap();
            mt.put("bob", "2").unwrap();
            mt.delete("alice").unwrap();
        } // the memtable is dropped: memory is gone, only the log remains
        let mt = Memtable::open(&wal).unwrap();
        assert_eq!(mt.get("bob"), Some("2"));
        assert_eq!(mt.get("alice"), None);          // the delete was replayed
        assert_eq!(mt.entry("alice"), Some(None));  // present, as a tombstone
        assert_eq!(mt.entry("carol"), None);        // never written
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

The log is just text, so you can read exactly what the restart replayed -- three applied writes and
one delete, in the order they happened:

```console runnable
$ cat "$(find /tmp -name wal.log -path '*lsm_restart*' | head -1)"
PUT	alice	1
PUT	bob	2
DEL	alice
```

## What the WAL does and does not promise

The WAL promises that an *acknowledged* write is recoverable after a crash, because it was on disk
before the acknowledgement. That is a strong and specific promise, and it is worth being clear about
its edges.

It does not promise that an *unacknowledged* write survived -- if the crash happened before the fsync
returned, that write may or may not be in the log, and the caller, who never got an acknowledgement,
must treat it as not-done and retry. It does not protect against a disk that lies about fsync (cheap
drives sometimes acknowledge a flush that is still in their own cache), which is a hardware problem no
software can fully fix. And it does not, by itself, bound how big the memtable or the log can grow: a
log that only ever grows is a log that eventually fills the disk and a recovery that takes longer every
day. The fix is to periodically write the memtable out to a sorted file on disk and start a fresh,
empty log -- which is precisely the next lesson, flushing an SSTable. The WAL exists to cover the
window between a write and the moment it is safely on disk in a table; once the table is written, the
log records before it can be thrown away.

```quiz
id: lsm-wal-order
question: "Why does the engine append to the WAL and fsync it before inserting into the memtable, rather than after?"
options:
  - text: "A crash after the memtable insert but before a later log append would lose a write, and if the write was already acknowledged that is data loss the engine promised would not happen"
    correct: true
  - text: "The memtable insert is slower than the log append, so doing the log first hides the latency"
    correct: false
  - text: "The BTreeMap cannot be written to until the file handle is open and synced"
    correct: false
  - text: "fsync clears the memtable, so it has to run before the insert or the write would be erased"
    correct: false
explain: "Durability is defined relative to the acknowledgement: once the caller is told a write succeeded, a crash must not lose it. Logging first and fsyncing makes 'it is on disk' true before the write is ever made visible or acknowledged, so the worst a crash can do is leave an un-acknowledged write that the caller will retry. Doing the log after the acknowledgement opens a window where an acknowledged write exists only in volatile memory."
```

```quiz
id: lsm-tombstone
question: "Why is a delete recorded as a tombstone (value None) in the memtable rather than by removing the key from the map?"
options:
  - text: "An older value for the key may live in a table on disk; the tombstone is the newer record that the key is gone, and it has to outrank that older value on a read"
    correct: true
  - text: "Removing a key from a BTreeMap is an O(n) operation, so tombstones are faster"
    correct: false
  - text: "The WAL cannot represent a removal, only an insertion, so a tombstone is a workaround"
    correct: false
  - text: "Tombstones let the memtable skip the fsync, because a delete is not durable anyway"
    correct: false
explain: "An LSM store keeps old data in immutable tables on disk and layers newer data on top. If a delete just dropped the key from the memtable, a read that missed the memtable would find the stale value still sitting in a table below and return it. The tombstone is a positive record -- 'deleted' -- that a newest-first read finds before the old value, so the delete wins. The tombstone itself is cleaned up only during compaction, two lessons from now."
```

```quiz
id: lsm-fsync-cost
question: "Calling sync_all() after every single write is correct but caps throughput at the disk's fsync rate. What is the standard way to keep the durability and raise the throughput?"
options:
  - text: "Group commit: batch many pending writes and fsync them together, so concurrent writers share one flush"
    correct: true
  - text: "Drop the fsync and rely on the OS page cache to flush eventually"
    correct: false
  - text: "Write to the memtable first and skip the log for small values"
    correct: false
  - text: "Use a larger BTreeMap so fewer writes reach the disk"
    correct: false
explain: "One fsync per write makes the disk's flush latency the ceiling on write throughput. Group commit amortises it: writers that arrive close together are appended to the log and then flushed in a single fsync, so one disk flush durably commits a whole batch. Dropping the fsync raises throughput by giving up the durability promise -- a different system, not a faster version of the same one."
```

## Practice

```task
id: lx-memtable-wal
title: "Make the write survive a restart"
goal: |
  The crate at `/home/learner/lab/lsm/memtable` is a tiny LSM store. Its `Memtable` already replays the
  write-ahead log on `open`, and the `get`, `entry`, `iter`, `len`, `is_empty` and `path` methods are
  written. Two methods are stubbed with `todo!()`: `put` and `delete`.

  Implement both so that every write is durable before it is visible:

  - `put(key, value)` appends a line `PUT<TAB>key<TAB>value` to the log, fsyncs the log with
    `sync_all`, and only then inserts `Some(value)` into the map.
  - `delete(key)` appends a line `DEL<TAB>key`, fsyncs, and then inserts `None` (a tombstone) into the
    map.

  The order matters: the log append and its fsync must happen before the in-memory insert, so that a
  crash can never lose an applied write. When you are done, `cargo test` must pass, including the test
  that drops the memtable and reopens it from the log.
folder: /home/learner/lab/lsm/memtable
setup: |
  if [ ! -e /home/learner/lab/lsm/memtable/Cargo.toml ]; then
    mkdir -p /home/learner/lab/lsm/memtable/src
    cd /home/learner/lab/lsm/memtable
    printf '[package]\nname = "tinylsm"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! A tiny LSM store: the memtable and its write-ahead log.

  use std::collections::BTreeMap;
  use std::fs::{File, OpenOptions};
  use std::io::{self, BufRead, BufReader, Write};
  use std::path::{Path, PathBuf};

  pub struct Memtable {
      map: BTreeMap<String, Option<String>>,
      wal: File,
      path: PathBuf,
  }

  impl Memtable {
      pub fn open(path: &Path) -> io::Result<Memtable> {
          let mut map = BTreeMap::new();
          if path.exists() {
              let f = File::open(path)?;
              for line in BufReader::new(f).lines() {
                  let line = line?;
                  if line.is_empty() { continue; }
                  let mut parts = line.splitn(3, '\t');
                  let op = parts.next().unwrap_or("");
                  let key = parts.next().unwrap_or("").to_string();
                  match op {
                      "PUT" => { map.insert(key, Some(parts.next().unwrap_or("").to_string())); }
                      "DEL" => { map.insert(key, None); }
                      _ => {}
                  }
              }
          }
          let wal = OpenOptions::new().create(true).append(true).open(path)?;
          Ok(Memtable { map, wal, path: path.to_path_buf() })
      }

      pub fn put(&mut self, key: &str, value: &str) -> io::Result<()> {
          todo!("append PUT to the log, fsync, then insert Some(value)")
      }

      pub fn delete(&mut self, key: &str) -> io::Result<()> {
          todo!("append DEL to the log, fsync, then insert None")
      }

      pub fn get(&self, key: &str) -> Option<&str> {
          match self.map.get(key) { Some(Some(v)) => Some(v.as_str()), _ => None }
      }

      pub fn entry(&self, key: &str) -> Option<Option<&str>> {
          self.map.get(key).map(|v| v.as_deref())
      }

      pub fn iter(&self) -> impl Iterator<Item = (&String, &Option<String>)> {
          self.map.iter()
      }

      pub fn len(&self) -> usize { self.map.len() }
      pub fn is_empty(&self) -> bool { self.map.is_empty() }
      pub fn path(&self) -> &Path { &self.path }
  }
  RS
  fi
hints:
  - "writeln!(self.wal, \"PUT\\t{key}\\t{value}\")? appends the line; \\t is a tab and writeln! adds the newline."
  - "self.wal.sync_all()? is the fsync. It returns io::Result<()>, so the ? propagates an error."
  - "Do the two disk steps first, then self.map.insert(key.to_string(), Some(value.to_string())) for put and ... None for delete."
checks:
  - name: "put and delete are durable across a reopen"
    run: |
      sy-test /home/learner/lab/lsm/memtable <<'RS'
      use tinylsm::Memtable;
      use std::path::PathBuf;

      fn tmp(tag: &str) -> PathBuf {
          let t = std::time::SystemTime::now()
              .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
          let p = std::env::temp_dir().join(format!("lsmtask_{tag}_{t}"));
          std::fs::create_dir_all(&p).unwrap();
          p
      }

      #[test]
      fn writes_then_reads() {
          let wal = tmp("rw").join("wal.log");
          let mut mt = Memtable::open(&wal).unwrap();
          mt.put("a", "1").unwrap();
          mt.put("b", "2").unwrap();
          assert_eq!(mt.get("a"), Some("1"));
          assert_eq!(mt.get("b"), Some("2"));
          mt.delete("a").unwrap();
          assert_eq!(mt.get("a"), None);
          assert_eq!(mt.entry("a"), Some(None));
          assert_eq!(mt.entry("missing"), None);
      }

      #[test]
      fn survives_a_restart() {
          let wal = tmp("restart").join("wal.log");
          {
              let mut mt = Memtable::open(&wal).unwrap();
              mt.put("alice", "x").unwrap();
              mt.put("bob", "y").unwrap();
              mt.put("alice", "z").unwrap();
              mt.delete("bob").unwrap();
          }
          let mt = Memtable::open(&wal).unwrap();
          assert_eq!(mt.get("alice"), Some("z"));
          assert_eq!(mt.get("bob"), None);
          assert_eq!(mt.entry("bob"), Some(None));
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stubs are implemented and the log is fsynced"
    run: |
      cd /home/learner/lab/lsm/memtable
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED
      elif grep -q 'sync_all' src/lib.rs; then echo WIRED
      else echo NO_FSYNC; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/lsm/memtable
  cat > src/lib.rs <<'RS'
  //! A tiny LSM store: the memtable and its write-ahead log.

  use std::collections::BTreeMap;
  use std::fs::{File, OpenOptions};
  use std::io::{self, BufRead, BufReader, Write};
  use std::path::{Path, PathBuf};

  pub struct Memtable {
      map: BTreeMap<String, Option<String>>,
      wal: File,
      path: PathBuf,
  }

  impl Memtable {
      pub fn open(path: &Path) -> io::Result<Memtable> {
          let mut map = BTreeMap::new();
          if path.exists() {
              let f = File::open(path)?;
              for line in BufReader::new(f).lines() {
                  let line = line?;
                  if line.is_empty() { continue; }
                  let mut parts = line.splitn(3, '\t');
                  let op = parts.next().unwrap_or("");
                  let key = parts.next().unwrap_or("").to_string();
                  match op {
                      "PUT" => { map.insert(key, Some(parts.next().unwrap_or("").to_string())); }
                      "DEL" => { map.insert(key, None); }
                      _ => {}
                  }
              }
          }
          let wal = OpenOptions::new().create(true).append(true).open(path)?;
          Ok(Memtable { map, wal, path: path.to_path_buf() })
      }

      pub fn put(&mut self, key: &str, value: &str) -> io::Result<()> {
          writeln!(self.wal, "PUT\t{key}\t{value}")?;
          self.wal.sync_all()?;
          self.map.insert(key.to_string(), Some(value.to_string()));
          Ok(())
      }

      pub fn delete(&mut self, key: &str) -> io::Result<()> {
          writeln!(self.wal, "DEL\t{key}")?;
          self.wal.sync_all()?;
          self.map.insert(key.to_string(), None);
          Ok(())
      }

      pub fn get(&self, key: &str) -> Option<&str> {
          match self.map.get(key) { Some(Some(v)) => Some(v.as_str()), _ => None }
      }

      pub fn entry(&self, key: &str) -> Option<Option<&str>> {
          self.map.get(key).map(|v| v.as_deref())
      }

      pub fn iter(&self) -> impl Iterator<Item = (&String, &Option<String>)> {
          self.map.iter()
      }

      pub fn len(&self) -> usize { self.map.len() }
      pub fn is_empty(&self) -> bool { self.map.is_empty() }
      pub fn path(&self) -> &Path { &self.path }
  }
  RS
  cargo test -q
```

You have built the write path of an LSM store: a sorted table in memory, fronted by an append-only log
that is forced to disk before any write is acknowledged. It is fast because every write is a sequential
append and an in-memory insert, and it is durable because the append comes first. What it is not yet is
*bounded* -- the log and the memtable only grow. The next lesson flushes the memtable to an immutable
sorted file on disk and frees the log, which is the move that turns this into a storage engine that can
hold more than fits in memory.
