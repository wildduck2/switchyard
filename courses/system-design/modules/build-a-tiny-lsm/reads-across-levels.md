---
id: reads-across-levels
title: "Reads across levels"
summary: "A write landed in the memtable, then in an SSTable, and newer writes to the same key sit in newer tables on top of older ones. A read has to find the one current value among all of them. The rule is newest-first: check the memtable, then the SSTables from newest to oldest, and stop at the first level that mentions the key -- even when what it holds is a tombstone. This lesson assembles the whole store into one Db with a single get, and proves it returns the latest value and honours a delete that shadows an older value below."
minutes: 30
objectives:
  - "Assemble the memtable, the WAL and the SSTables into one store with a single read path"
  - "Implement get as a newest-first search: memtable, then SSTables newest to oldest"
  - "Stop the search at the first level that mentions the key, so a newer tombstone shadows an older value"
  - "Prove the read returns the latest value across several tables and across a reopen"
  - "Explain why read cost grows with the number of levels, and what bounds it"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 3: Storage and Retrieval"
    url: https://dataintensive.net/
  - title: "The Log-Structured Merge-Tree (LSM-Tree), O'Neil, Cheng, Gawlick and O'Neil, 1996"
    url: https://www.cs.umb.edu/~poneil/lsmtree.pdf
resources:
  - title: "Database Internals (Petrov) -- Part I: Storage Engines"
    url: https://www.databass.dev/
    kind: book
  - title: "RocksDB -- Read Path and MergingIterator"
    url: https://github.com/facebook/rocksdb/wiki/Iterator
    kind: docs
---

You now have every piece: a memtable with a write-ahead log, SSTables that hold flushed data on disk,
and compaction to keep the tables from sprawling. The one thing left is the read, and the read is where
the whole design has to pay off. A write to a key is fast because it just lands in the memtable. The
cost of that speed is deferred to read time: the current value for a key could be in the memtable, or in
the newest SSTable, or -- if it has not been touched lately -- in an old table near the bottom. A read
has to look in the right places, in the right order, and know when to stop.

The order is the key idea, and it is the same word that has run through every lesson in this module:
**newest-first**. Newer data sits on top of older data, never overwriting it in place, so to find the
current value you look at the newest source first and take the first answer you get.

```mermaid
flowchart TB
  G[get key] --> M{In the memtable?}
  M -->|value or tombstone| R1[Return it -- this is the newest]
  M -->|not present| S1{In the newest SSTable?}
  S1 -->|value or tombstone| R2[Return it -- stop here]
  S1 -->|not present| S2{In the next-older SSTable?}
  S2 -->|value or tombstone| R3[Return it -- stop here]
  S2 -->|not present| S3[... older tables ...]
  S3 -->|none mention the key| R4[Return absent]
```

## Mention, not value

The subtle part is what counts as an answer. A level answers the read if it *mentions* the key at all --
and "mentions" includes a tombstone. If the memtable holds a tombstone for the key, the read stops at
the memtable and returns "absent", even though an old value for that key is sitting in a table below.
That is the entire reason tombstones exist: a delete is a newer record than the old value, so a
newest-first read meets the tombstone first and never falls through to the value the delete was meant to
hide.

Contrast the two cases a level can report, because collapsing them is the classic bug:

- The level **mentions** the key: it has a value (return the value) or a tombstone (return absent). In
  both cases the search is over -- this level's record is the newest, so it is the answer.
- The level **does not mention** the key: keep going to the next-older level. The key was simply never
  written here.

This is exactly the three-state return you built into both the memtable's `entry` and the SSTable's
`get`. The outer `Option` is "does this level mention the key"; the inner `Option` is "value or
tombstone". The read walks levels until the outer `Option` is `Some`, then returns the inner one.

```mermaid
sequenceDiagram
  participant R as Db::get("k")
  participant M as memtable
  participant N as SSTable (newest)
  participant O as SSTable (oldest)
  R->>M: entry("k")
  M-->>R: None (not here)
  R->>N: get("k")
  N-->>R: Some(None) -- a tombstone
  Note over R: a level mentioned the key; stop.
  Note over R: return absent. The old value in O is never read.
```

## The store

`Db` ties the pieces together. It owns the memtable, the ordered list of SSTables (oldest first, so the
newest is at the end), and the sequence number for the next flush. `open` scans the directory for
`NNNNNN.sst` files and loads them in order; `put` and `delete` go straight to the memtable; `flush`
writes the memtable to the next-numbered table and starts a fresh one; and `get` is the newest-first
search. Read `get` closely -- it is the lesson in six lines.

```rust
use crate::{Memtable, SSTable};
use std::io;
use std::path::{Path, PathBuf};

/// The whole store: a memtable in front of a stack of SSTables.
pub struct Db {
    dir: PathBuf,
    memtable: Memtable,
    sstables: Vec<SSTable>, // oldest first; the newest is last
    next_seq: u64,
}

impl Db {
    /// Opens the store in `dir`, loading its SSTables and replaying the log.
    pub fn open(dir: &Path) -> io::Result<Db> {
        std::fs::create_dir_all(dir)?;
        let mut found: Vec<(u64, PathBuf)> = Vec::new();
        for entry in std::fs::read_dir(dir)? {
            let path = entry?.path();
            if path.extension().and_then(|s| s.to_str()) == Some("sst") {
                if let Some(stem) = path.file_stem().and_then(|s| s.to_str()) {
                    if let Ok(seq) = stem.parse::<u64>() {
                        found.push((seq, path));
                    }
                }
            }
        }
        found.sort_by_key(|(seq, _)| *seq);
        let next_seq = found.last().map(|(s, _)| s + 1).unwrap_or(0);
        let sstables = found.iter().map(|(_, p)| SSTable::open(p)).collect();
        let memtable = Memtable::open(&dir.join("wal.log"))?;
        Ok(Db { dir: dir.to_path_buf(), memtable, sstables, next_seq })
    }

    pub fn put(&mut self, key: &str, value: &str) -> io::Result<()> {
        self.memtable.put(key, value)
    }

    pub fn delete(&mut self, key: &str) -> io::Result<()> {
        self.memtable.delete(key)
    }

    /// Reads newest-first: the memtable, then the SSTables from newest to
    /// oldest. The first level that mentions the key wins, even if what it
    /// holds is a tombstone.
    pub fn get(&self, key: &str) -> io::Result<Option<String>> {
        if let Some(entry) = self.memtable.entry(key) {
            return Ok(entry.map(|s| s.to_string()));
        }
        for table in self.sstables.iter().rev() {
            if let Some(found) = table.get(key)? {
                return Ok(found);
            }
        }
        Ok(None)
    }

    /// Flushes the memtable to a new SSTable and starts an empty one.
    pub fn flush(&mut self) -> io::Result<()> {
        if self.memtable.is_empty() {
            return Ok(());
        }
        let path = self.dir.join(format!("{:06}.sst", self.next_seq));
        let table = SSTable::create(&path, self.memtable.iter())?;
        self.sstables.push(table);
        self.next_seq += 1;
        let wal = self.dir.join("wal.log");
        std::fs::remove_file(&wal)?;
        self.memtable = Memtable::open(&wal)?;
        Ok(())
    }
}
```

The two loops in `get` are the memtable check and the table walk, and both lean on the same `if let
Some(...)` pattern: a `Some` on the outer `Option` means the level mentioned the key, so return its
inner value immediately; a `None` means fall through. The memtable is checked first because it is always
the newest. The tables are walked with `.rev()` because the vector is oldest-first and the newest table
is the one whose record is current. The moment a level answers, the loop returns -- the older levels are
never consulted, which is both correct (their data is stale) and what keeps a read from always touching
every file.

The demo builds a store, writes the same key three times with a flush between each, then deletes it,
then writes it once more, and reads after each step. Watch the value track the newest write, the delete
shadow everything below it, and the final value survive a close-and-reopen.

```console runnable
$ mkdir -p ~/lab/lsm-demo4/src ~/lab/lsm-demo4/tests && cd ~/lab/lsm-demo4
$ cat > Cargo.toml <<'EOF'
[package]
name = "tinylsm"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
//! A tiny LSM store, assembled: memtable, WAL, SSTables, compaction, and Db.

use std::collections::BTreeMap;
use std::fs::{File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::path::{Path, PathBuf};

mod sstable;
pub use sstable::SSTable;
mod compaction;
pub use compaction::compact;
mod db;
pub use db::Db;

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
EOF
$ cat > src/sstable.rs <<'EOF'
use std::fs::File;
use std::io::{self, BufRead, BufReader, BufWriter, Write};
use std::path::{Path, PathBuf};

pub struct SSTable {
    path: PathBuf,
}

impl SSTable {
    pub fn create<'a, I>(path: &Path, entries: I) -> io::Result<SSTable>
    where
        I: IntoIterator<Item = (&'a String, &'a Option<String>)>,
    {
        let file = File::create(path)?;
        let mut w = BufWriter::new(file);
        for (key, value) in entries {
            match value {
                Some(v) => writeln!(w, "{key}\t1\t{v}")?,
                None => writeln!(w, "{key}\t0\t")?,
            }
        }
        w.flush()?;
        w.into_inner()?.sync_all()?;
        Ok(SSTable { path: path.to_path_buf() })
    }

    pub fn open(path: &Path) -> SSTable {
        SSTable { path: path.to_path_buf() }
    }

    pub fn get(&self, key: &str) -> io::Result<Option<Option<String>>> {
        let f = File::open(&self.path)?;
        for line in BufReader::new(f).lines() {
            let line = line?;
            let mut parts = line.splitn(3, '\t');
            let k = parts.next().unwrap_or("");
            if k == key {
                let tag = parts.next().unwrap_or("0");
                let val = parts.next().unwrap_or("");
                return Ok(Some(if tag == "1" { Some(val.to_string()) } else { None }));
            }
            if k > key { break; }
        }
        Ok(None)
    }

    pub fn path(&self) -> &Path { &self.path }
}
EOF
$ cat > src/compaction.rs <<'EOF'
use crate::SSTable;
use std::collections::BTreeMap;
use std::fs::File;
use std::io::{self, BufRead, BufReader};
use std::path::Path;

pub fn compact(tables: &[SSTable], out: &Path) -> io::Result<SSTable> {
    let mut merged: BTreeMap<String, Option<String>> = BTreeMap::new();
    for table in tables {
        let f = File::open(table.path())?;
        for line in BufReader::new(f).lines() {
            let line = line?;
            let mut parts = line.splitn(3, '\t');
            let k = parts.next().unwrap_or("").to_string();
            let tag = parts.next().unwrap_or("0");
            let v = parts.next().unwrap_or("");
            merged.insert(k, if tag == "1" { Some(v.to_string()) } else { None });
        }
    }
    SSTable::create(out, merged.iter().filter(|(_, v)| v.is_some()))
}
EOF
$ cat > src/db.rs <<'EOF'
use crate::{Memtable, SSTable};
use std::io;
use std::path::{Path, PathBuf};

pub struct Db {
    dir: PathBuf,
    memtable: Memtable,
    sstables: Vec<SSTable>,
    next_seq: u64,
}

impl Db {
    pub fn open(dir: &Path) -> io::Result<Db> {
        std::fs::create_dir_all(dir)?;
        let mut found: Vec<(u64, PathBuf)> = Vec::new();
        for entry in std::fs::read_dir(dir)? {
            let path = entry?.path();
            if path.extension().and_then(|s| s.to_str()) == Some("sst") {
                if let Some(stem) = path.file_stem().and_then(|s| s.to_str()) {
                    if let Ok(seq) = stem.parse::<u64>() {
                        found.push((seq, path));
                    }
                }
            }
        }
        found.sort_by_key(|(seq, _)| *seq);
        let next_seq = found.last().map(|(s, _)| s + 1).unwrap_or(0);
        let sstables = found.iter().map(|(_, p)| SSTable::open(p)).collect();
        let memtable = Memtable::open(&dir.join("wal.log"))?;
        Ok(Db { dir: dir.to_path_buf(), memtable, sstables, next_seq })
    }

    pub fn put(&mut self, key: &str, value: &str) -> io::Result<()> {
        self.memtable.put(key, value)
    }

    pub fn delete(&mut self, key: &str) -> io::Result<()> {
        self.memtable.delete(key)
    }

    pub fn get(&self, key: &str) -> io::Result<Option<String>> {
        if let Some(entry) = self.memtable.entry(key) {
            return Ok(entry.map(|s| s.to_string()));
        }
        for table in self.sstables.iter().rev() {
            if let Some(found) = table.get(key)? {
                return Ok(found);
            }
        }
        Ok(None)
    }

    pub fn flush(&mut self) -> io::Result<()> {
        if self.memtable.is_empty() { return Ok(()); }
        let path = self.dir.join(format!("{:06}.sst", self.next_seq));
        let table = SSTable::create(&path, self.memtable.iter())?;
        self.sstables.push(table);
        self.next_seq += 1;
        let wal = self.dir.join("wal.log");
        std::fs::remove_file(&wal)?;
        self.memtable = Memtable::open(&wal)?;
        Ok(())
    }
}
EOF
$ cat > tests/db.rs <<'EOF'
use tinylsm::Db;

fn tmp() -> std::path::PathBuf {
    let t = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
    let p = std::env::temp_dir().join(format!("lsm4demo_{t}"));
    std::fs::create_dir_all(&p).unwrap();
    p
}

#[test]
fn newest_wins_across_levels() {
    let dir = tmp();
    let mut db = Db::open(&dir).unwrap();
    db.put("k", "v1").unwrap(); db.flush().unwrap();
    db.put("k", "v2").unwrap(); db.flush().unwrap();
    assert_eq!(db.get("k").unwrap(), Some("v2".to_string())); // newer table
    db.delete("k").unwrap();
    assert_eq!(db.get("k").unwrap(), None);                   // memtable tombstone
    db.put("k", "v3").unwrap();
    assert_eq!(db.get("k").unwrap(), Some("v3".to_string()));
    db.flush().unwrap();
    drop(db);
    let db2 = Db::open(&dir).unwrap();
    assert_eq!(db2.get("k").unwrap(), Some("v3".to_string())); // survives reopen
}
EOF
$ cargo test -q

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

## Why read cost grows, and what bounds it

Follow the demo's cost. A read for `k` checks the memtable, then the newest table, and so on until a
level answers. If `k` is in the memtable, that is one lookup. If the current value is in the oldest of
ten tables -- and nothing newer mentions `k` -- the read checks the memtable and nine tables before it
finds the value in the tenth. Read cost grows with the number of levels a read may have to cross, which
is exactly the read amplification the compaction lesson named.

Two things bound it, and both are things you have already met. **Compaction** reduces the number of
tables, so a read crosses fewer levels; levelled compaction goes further and keeps each level's tables
non-overlapping, so a read touches at most one table per level. And the **Bloom filter** lets a read
skip a table it is about to check when the filter says the key is definitely not there, which on a
negative lookup turns "check every table" into "check almost none". The honest `get` you built is the
correct core; a production engine wraps it in those two bounds so the newest-first walk rarely has to go
deep. The design is a bet that reads are willing to pay a little to make writes cheap, and compaction and
the filter are how you keep the little from becoming a lot.

```quiz
id: read-order
question: "In what order does Db::get consult the levels, and why that order?"
options:
  - text: "Memtable first, then SSTables newest to oldest, because newer writes sit on top of older ones and the first level that mentions the key holds the current value"
    correct: true
  - text: "SSTables oldest to newest, then the memtable, so the newest write is checked last and overrides"
    correct: false
  - text: "All levels in parallel, returning whichever answers first"
    correct: false
  - text: "Only the memtable; the SSTables are consulted by compaction, not by reads"
    correct: false
explain: "An LSM store never overwrites in place: a newer value for a key is written to a newer level on top of the old one. So the current value is whatever the newest level that mentions the key holds, and the read goes newest-first -- memtable, then tables from newest to oldest -- and returns the first answer. Checking oldest-first would require reading every level to be sure a newer one did not override, which is both slower and easy to get wrong."
```

```quiz
id: read-tombstone-stop
question: "A key has an old value in the oldest SSTable and a tombstone in the memtable. What does get return, and why?"
options:
  - text: "Absent -- the memtable is the newest level and it mentions the key with a tombstone, so the read stops there and never reaches the old value"
    correct: true
  - text: "The old value from the oldest SSTable, because a tombstone is not a real value"
    correct: false
  - text: "An error, because the key is in two levels with conflicting records"
    correct: false
  - text: "Absent, but only after reading every table to confirm the delete"
    correct: false
explain: "A tombstone counts as the level mentioning the key. Because the memtable is newest and it holds the tombstone, the newest-first read meets the delete before the old value and returns absent immediately. This is the whole job of a tombstone: a delete is a newer record than the value it hides, so it shadows that value on every read until a full compaction removes both."
```

```quiz
id: read-cost
question: "A point read may have to check the memtable and then several SSTables. What bounds how expensive that walk gets?"
options:
  - text: "Compaction, which reduces how many tables a read crosses (levelled compaction bounds it to one table per level), and a Bloom filter, which lets a read skip tables that definitely lack the key"
    correct: true
  - text: "The write-ahead log, which caches recent reads"
    correct: false
  - text: "Nothing -- read cost is fixed regardless of how many tables exist"
    correct: false
  - text: "The memtable size, which is the only thing a read ever touches"
    correct: false
explain: "Read amplification grows with the number of levels a read may cross. Compaction keeps that number down by merging tables, and levelled compaction keeps each level non-overlapping so a read checks at most one table per level. A Bloom filter cuts it further by answering 'definitely not here' for a table without reading it, which is decisive for negative lookups. The newest-first walk is correct on its own; these two keep it cheap."
```

## Practice

```task
id: lx-reads-across-levels
title: "Return the latest value across levels"
goal: |
  The crate at `/home/learner/lab/lsm/levels` is the whole store assembled: `Memtable`, `SSTable`,
  `compact`, and a `Db` whose `open`, `put`, `delete` and `flush` are written. `Db::get` is stubbed with
  `todo!()`.

  Implement `get` as a newest-first search that returns the current value for a key:

  - Check the memtable first with `self.memtable.entry(key)`. It returns `Option<Option<&str>>`. If it
    is `Some(inner)`, the memtable mentions the key, so return `Ok(inner.map(|s| s.to_string()))` -- that
    turns a value into `Some(value)` and a tombstone into `None`, and either way the search is over.
  - Otherwise walk the SSTables from newest to oldest with `self.sstables.iter().rev()`. For each,
    `table.get(key)?` returns `Option<Option<String>>`. The first table that returns `Some(found)`
    mentions the key, so return `Ok(found)`.
  - If no level mentions the key, return `Ok(None)`.

  The rule is: stop at the first level that mentions the key, even if what it holds is a tombstone. When
  you are done, `cargo test` must pass.
folder: /home/learner/lab/lsm/levels
setup: |
  if [ ! -e /home/learner/lab/lsm/levels/Cargo.toml ]; then
    mkdir -p /home/learner/lab/lsm/levels/src /home/learner/lab/lsm/levels/tests
    cd /home/learner/lab/lsm/levels
    printf '[package]\nname = "tinylsm"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! A tiny LSM store, assembled: memtable, WAL, SSTables, compaction, and Db.

  use std::collections::BTreeMap;
  use std::fs::{File, OpenOptions};
  use std::io::{self, BufRead, BufReader, Write};
  use std::path::{Path, PathBuf};

  mod sstable;
  pub use sstable::SSTable;
  mod compaction;
  pub use compaction::compact;
  mod db;
  pub use db::Db;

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
    cat > src/sstable.rs <<'RS'
  use std::fs::File;
  use std::io::{self, BufRead, BufReader, BufWriter, Write};
  use std::path::{Path, PathBuf};

  pub struct SSTable {
      path: PathBuf,
  }

  impl SSTable {
      pub fn create<'a, I>(path: &Path, entries: I) -> io::Result<SSTable>
      where
          I: IntoIterator<Item = (&'a String, &'a Option<String>)>,
      {
          let file = File::create(path)?;
          let mut w = BufWriter::new(file);
          for (key, value) in entries {
              match value {
                  Some(v) => writeln!(w, "{key}\t1\t{v}")?,
                  None => writeln!(w, "{key}\t0\t")?,
              }
          }
          w.flush()?;
          w.into_inner()?.sync_all()?;
          Ok(SSTable { path: path.to_path_buf() })
      }

      pub fn open(path: &Path) -> SSTable {
          SSTable { path: path.to_path_buf() }
      }

      pub fn get(&self, key: &str) -> io::Result<Option<Option<String>>> {
          let f = File::open(&self.path)?;
          for line in BufReader::new(f).lines() {
              let line = line?;
              let mut parts = line.splitn(3, '\t');
              let k = parts.next().unwrap_or("");
              if k == key {
                  let tag = parts.next().unwrap_or("0");
                  let val = parts.next().unwrap_or("");
                  return Ok(Some(if tag == "1" { Some(val.to_string()) } else { None }));
              }
              if k > key { break; }
          }
          Ok(None)
      }

      pub fn path(&self) -> &Path { &self.path }
  }
  RS
    cat > src/compaction.rs <<'RS'
  use crate::SSTable;
  use std::collections::BTreeMap;
  use std::fs::File;
  use std::io::{self, BufRead, BufReader};
  use std::path::Path;

  pub fn compact(tables: &[SSTable], out: &Path) -> io::Result<SSTable> {
      let mut merged: BTreeMap<String, Option<String>> = BTreeMap::new();
      for table in tables {
          let f = File::open(table.path())?;
          for line in BufReader::new(f).lines() {
              let line = line?;
              let mut parts = line.splitn(3, '\t');
              let k = parts.next().unwrap_or("").to_string();
              let tag = parts.next().unwrap_or("0");
              let v = parts.next().unwrap_or("");
              merged.insert(k, if tag == "1" { Some(v.to_string()) } else { None });
          }
      }
      SSTable::create(out, merged.iter().filter(|(_, v)| v.is_some()))
  }
  RS
    cat > src/db.rs <<'RS'
  use crate::{Memtable, SSTable};
  use std::io;
  use std::path::{Path, PathBuf};

  pub struct Db {
      dir: PathBuf,
      memtable: Memtable,
      sstables: Vec<SSTable>,
      next_seq: u64,
  }

  impl Db {
      pub fn open(dir: &Path) -> io::Result<Db> {
          std::fs::create_dir_all(dir)?;
          let mut found: Vec<(u64, PathBuf)> = Vec::new();
          for entry in std::fs::read_dir(dir)? {
              let path = entry?.path();
              if path.extension().and_then(|s| s.to_str()) == Some("sst") {
                  if let Some(stem) = path.file_stem().and_then(|s| s.to_str()) {
                      if let Ok(seq) = stem.parse::<u64>() {
                          found.push((seq, path));
                      }
                  }
              }
          }
          found.sort_by_key(|(seq, _)| *seq);
          let next_seq = found.last().map(|(s, _)| s + 1).unwrap_or(0);
          let sstables = found.iter().map(|(_, p)| SSTable::open(p)).collect();
          let memtable = Memtable::open(&dir.join("wal.log"))?;
          Ok(Db { dir: dir.to_path_buf(), memtable, sstables, next_seq })
      }

      pub fn put(&mut self, key: &str, value: &str) -> io::Result<()> {
          self.memtable.put(key, value)
      }

      pub fn delete(&mut self, key: &str) -> io::Result<()> {
          self.memtable.delete(key)
      }

      pub fn get(&self, key: &str) -> io::Result<Option<String>> {
          todo!("newest-first: memtable.entry, then sstables.iter().rev(); first level that mentions the key wins")
      }

      pub fn flush(&mut self) -> io::Result<()> {
          if self.memtable.is_empty() { return Ok(()); }
          let path = self.dir.join(format!("{:06}.sst", self.next_seq));
          let table = SSTable::create(&path, self.memtable.iter())?;
          self.sstables.push(table);
          self.next_seq += 1;
          let wal = self.dir.join("wal.log");
          std::fs::remove_file(&wal)?;
          self.memtable = Memtable::open(&wal)?;
          Ok(())
      }
  }
  RS
  fi
hints:
  - "if let Some(entry) = self.memtable.entry(key) { return Ok(entry.map(|s| s.to_string())); } handles the memtable, tombstone included."
  - "for table in self.sstables.iter().rev() walks newest to oldest; the vector is oldest-first."
  - "if let Some(found) = table.get(key)? { return Ok(found); } stops at the first table that mentions the key; after the loop return Ok(None)."
checks:
  - name: "get returns the newest value and honours deletes across levels"
    run: |
      sy-test /home/learner/lab/lsm/levels <<'RS'
      use tinylsm::Db;

      fn tmp(tag: &str) -> std::path::PathBuf {
          let t = std::time::SystemTime::now()
              .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
          let p = std::env::temp_dir().join(format!("lsm4task_{tag}_{t}"));
          std::fs::create_dir_all(&p).unwrap();
          p
      }

      #[test]
      fn newest_across_levels() {
          let dir = tmp("levels");
          let mut db = Db::open(&dir).unwrap();
          db.put("k", "v1").unwrap(); db.flush().unwrap();
          db.put("k", "v2").unwrap(); db.put("other", "o").unwrap(); db.flush().unwrap();
          assert_eq!(db.get("k").unwrap(), Some("v2".to_string()));   // newer table beats older
          assert_eq!(db.get("other").unwrap(), Some("o".to_string()));
          assert_eq!(db.get("missing").unwrap(), None);               // no level mentions it
          db.put("fresh", "mem").unwrap();
          assert_eq!(db.get("fresh").unwrap(), Some("mem".to_string())); // from the memtable
          db.delete("k").unwrap();
          assert_eq!(db.get("k").unwrap(), None);                     // memtable tombstone shadows both tables
      }

      #[test]
      fn survives_reopen() {
          let dir = tmp("reopen");
          {
              let mut db = Db::open(&dir).unwrap();
              db.put("k", "a").unwrap(); db.flush().unwrap();
              db.put("k", "b").unwrap(); db.flush().unwrap();
          }
          let db = Db::open(&dir).unwrap();
          assert_eq!(db.get("k").unwrap(), Some("b".to_string()));
      }
      RS
    expect: ok
    timeout: 180
  - name: "the read is implemented"
    run: |
      cd /home/learner/lab/lsm/levels
      grep -q 'todo!' src/db.rs && echo STILL_STUBBED || echo DONE
    expect: DONE
solution: |
  cd /home/learner/lab/lsm/levels
  cat > src/db.rs <<'RS'
  use crate::{Memtable, SSTable};
  use std::io;
  use std::path::{Path, PathBuf};

  pub struct Db {
      dir: PathBuf,
      memtable: Memtable,
      sstables: Vec<SSTable>,
      next_seq: u64,
  }

  impl Db {
      pub fn open(dir: &Path) -> io::Result<Db> {
          std::fs::create_dir_all(dir)?;
          let mut found: Vec<(u64, PathBuf)> = Vec::new();
          for entry in std::fs::read_dir(dir)? {
              let path = entry?.path();
              if path.extension().and_then(|s| s.to_str()) == Some("sst") {
                  if let Some(stem) = path.file_stem().and_then(|s| s.to_str()) {
                      if let Ok(seq) = stem.parse::<u64>() {
                          found.push((seq, path));
                      }
                  }
              }
          }
          found.sort_by_key(|(seq, _)| *seq);
          let next_seq = found.last().map(|(s, _)| s + 1).unwrap_or(0);
          let sstables = found.iter().map(|(_, p)| SSTable::open(p)).collect();
          let memtable = Memtable::open(&dir.join("wal.log"))?;
          Ok(Db { dir: dir.to_path_buf(), memtable, sstables, next_seq })
      }

      pub fn put(&mut self, key: &str, value: &str) -> io::Result<()> {
          self.memtable.put(key, value)
      }

      pub fn delete(&mut self, key: &str) -> io::Result<()> {
          self.memtable.delete(key)
      }

      pub fn get(&self, key: &str) -> io::Result<Option<String>> {
          if let Some(entry) = self.memtable.entry(key) {
              return Ok(entry.map(|s| s.to_string()));
          }
          for table in self.sstables.iter().rev() {
              if let Some(found) = table.get(key)? {
                  return Ok(found);
              }
          }
          Ok(None)
      }

      pub fn flush(&mut self) -> io::Result<()> {
          if self.memtable.is_empty() { return Ok(()); }
          let path = self.dir.join(format!("{:06}.sst", self.next_seq));
          let table = SSTable::create(&path, self.memtable.iter())?;
          self.sstables.push(table);
          self.next_seq += 1;
          let wal = self.dir.join("wal.log");
          std::fs::remove_file(&wal)?;
          self.memtable = Memtable::open(&wal)?;
          Ok(())
      }
  }
  RS
  cargo test -q
```

That `get` is the whole module in six lines, and every lesson fed into it: the memtable and its log from
the first, the SSTable read from the second, the compaction that keeps the table list short from the
third, and the newest-first order here. You have built a real log-structured key-value store -- the same
shape as the engine under RocksDB, LevelDB and Cassandra, minus the sparse index, the Bloom filter, the
levelled compaction strategy and the binary record format, each of which you can now name and reason
about because you built the thing they optimise. The write is an append and an in-memory insert; the
read is a newest-first walk; durability is the log, and the log is freed by a flush; and the sprawl is
held back by a merge. That is an LSM store.
