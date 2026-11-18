---
id: sstables-on-disk
title: "SSTables on disk"
summary: "The memtable and log only grow, and memory is finite, so an LSM store periodically writes the memtable out to an immutable sorted file on disk -- a Sorted String Table, or SSTable -- and starts a fresh, empty log. Because the file is sorted and never changes, reading a key back is a scan that can stop early, and a real engine adds a sparse index and a Bloom filter on top. In this lesson you flush a memtable to an SSTable and implement the read that finds a key in it, including the tombstone case that a delete leaves behind."
minutes: 32
objectives:
  - "Explain why flushing the memtable to disk is what lets an LSM store hold more than fits in memory"
  - "Write the sorted memtable out to an immutable on-disk table and free the log it covered"
  - "Implement a read that scans a sorted table and stops early once it passes where the key would be"
  - "Return the three states a table read has: absent, tombstone, and live value"
  - "Name the sparse index and Bloom filter a real SSTable adds, and what each one saves"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 3: Storage and Retrieval"
    url: https://dataintensive.net/
  - title: "Bigtable: A Distributed Storage System for Structured Data (Chang et al., 2006)"
    url: https://research.google/pubs/bigtable-a-distributed-storage-system-for-structured-data/
resources:
  - title: "Database Internals (Petrov) -- Part I: Storage Engines"
    url: https://www.databass.dev/
    kind: book
  - title: "RocksDB -- Block-based Table Format"
    url: https://github.com/facebook/rocksdb/wiki/Rocksdb-BlockBasedTable-Format
    kind: docs
---

The write path you built in the last lesson has a hole in it: the memtable and its log only grow. Every
write adds to both, nothing is ever removed, and memory is finite. Left alone, the memtable fills RAM
and the log fills the disk, and a restart that has to replay a month of log takes a month's worth of
writes to come back up. An LSM store closes this hole with one move, and the move is the reason the
letters stand for *log-structured merge*: when the memtable gets big enough, write its entire contents
out to a single file on disk, sorted, and throw the log away.

That file is an **SSTable** -- a Sorted String Table. The name is from Google's Bigtable paper, and the
idea has three properties that everything later depends on:

- It is **sorted** by key. The memtable was already a sorted map, so the flush is just an in-order
  walk; no sorting work is needed at flush time.
- It is **immutable**. Once written, an SSTable is never modified. A later write to the same key does
  not go back and edit the file; it lands in the memtable and, eventually, in a newer SSTable that sits
  on top. Immutability is what makes an SSTable safe to read without locks, safe to cache, and safe to
  copy for a backup while the database runs.
- It is **self-contained**. The file holds its keys and values in full, so a read needs only the file,
  not the log and not the memtable that produced it.

```mermaid
flowchart LR
  subgraph mem [In memory]
    M[Memtable: sorted map<br/>+ its write-ahead log]
  end
  subgraph disk [On disk]
    S1[SSTable 1<br/>immutable, sorted]
    S2[SSTable 2<br/>immutable, sorted]
  end
  M -->|flush: walk in key order,<br/>write one file, fsync| S2
  M -.->|then truncate the log<br/>and start a fresh memtable| M
```

## What flushing buys and what it costs

The flush is what turns the write path into a storage engine that outgrows memory. After a flush, the
memtable is empty, the old log is gone, and the data lives in an immutable file that the operating
system can page in and out as reads need it. You can now hold a terabyte of keys with a gigabyte of RAM,
because only the memtable and the hot pages of the SSTables have to be resident.

It is not free. The moment you have more than one SSTable, a key can live in several of them -- an old
value in an old file, a newer value in a newer file -- and a read that misses the memtable has to know
which file to trust and may have to look in more than one. That is the read cost the next two lessons
are about: reads across levels, and the compaction that bounds how many files a read must touch. For
now we build and read a single table.

## Reading a sorted, immutable file

Because the file is sorted, a read does not have to scan all of it. Walk the lines in order; if you find
the key, you are done; and the instant you see a key *greater* than the one you want, you can stop,
because everything after it is greater still. That early stop is the whole value of keeping the file
sorted, and it is a preview of the real thing: a production SSTable stores a **sparse index** -- every
Nth key and its byte offset -- so a read binary-searches the index to jump near the key instead of
scanning from the top, and a **Bloom filter** so a read can usually answer "this key is definitely not
in this file" without touching the file at all. We build the honest scan; the index and the filter are
optimisations on top of it, not a different design.

A table read has three possible answers, and the middle one is the one people forget:

```mermaid
stateDiagram-v2
  [*] --> Scanning
  Scanning --> Absent: passed the key, or hit end of file
  Scanning --> Tombstone: found key, tag 0
  Scanning --> Live: found key, tag 1 with a value
  note right of Tombstone
    "This table deleted the key."
    Not the same as absent: it must
    stop a read from falling through
    to an older table below.
  end note
```

The file format is one line per entry, `key\tTAG\tvalue`, where `TAG` is `1` for a live value and `0`
for a tombstone. So `get` returns `Option<Option<String>>`: the outer `None` means the key is not in
this table; `Some(None)` is a tombstone, the table's record that the key was deleted; `Some(Some(v))`
is a live value. Keeping those three apart is what lets a read across levels, in the lesson after next,
let a newer tombstone correctly hide an older value.

```rust
use std::fs::File;
use std::io::{self, BufRead, BufReader, BufWriter, Write};
use std::path::{Path, PathBuf};

/// An immutable sorted string table on disk.
///
/// Each line is `key\tTAG\tvalue`: TAG `1` for a value, `0` for a tombstone.
/// Lines are written in ascending key order and never change again.
pub struct SSTable {
    path: PathBuf,
}

impl SSTable {
    /// Writes `entries` (which must already be in ascending key order) to
    /// `path`, fsyncs, and returns a handle to the new table.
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

    /// Opens an existing table at `path` without reading it.
    pub fn open(path: &Path) -> SSTable {
        SSTable { path: path.to_path_buf() }
    }

    /// Looks `key` up. `None` means the key is not in this table at all;
    /// `Some(None)` is a tombstone; `Some(Some(v))` is a live value. The scan
    /// stops as soon as it passes where the key would be, since the file is
    /// sorted.
    pub fn get(&self, key: &str) -> io::Result<Option<Option<String>>> {
        let f = File::open(&self.path)?;
        for line in BufReader::new(f).lines() {
            let line = line?;
            let mut parts = line.splitn(3, '\t');
            let k = parts.next().unwrap_or("");
            if k == key {
                let tag = parts.next().unwrap_or("0");
                let val = parts.next().unwrap_or("");
                return Ok(Some(if tag == "1" {
                    Some(val.to_string())
                } else {
                    None
                }));
            }
            if k > key {
                break; // sorted: we have passed where the key would be
            }
        }
        Ok(None)
    }

    /// The path of the table file.
    pub fn path(&self) -> &Path {
        &self.path
    }
}
```

Flushing is one call: hand `SSTable::create` the memtable's sorted iterator and it writes the file. The
demo below fills a memtable, flushes it, then reads keys back -- a live key, a deleted key, and an
absent one -- and also prints the raw file so you can see the sorted lines and the tags.

```console runnable
$ mkdir -p ~/lab/lsm-demo2/src ~/lab/lsm-demo2/tests && cd ~/lab/lsm-demo2
$ cat > Cargo.toml <<'EOF'
[package]
name = "tinylsm"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
//! A tiny LSM store: memtable, WAL, and an on-disk SSTable.

use std::collections::BTreeMap;
use std::fs::{File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::path::{Path, PathBuf};

mod sstable;
pub use sstable::SSTable;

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
$ cat > tests/flush.rs <<'EOF'
use tinylsm::{Memtable, SSTable};

fn tmp(tag: &str) -> std::path::PathBuf {
    let t = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
    let p = std::env::temp_dir().join(format!("lsm2_{tag}_{t}"));
    std::fs::create_dir_all(&p).unwrap();
    p
}

#[test]
fn flush_then_read() {
    let dir = tmp("flush");
    let mut mt = Memtable::open(&dir.join("wal.log")).unwrap();
    mt.put("apple", "red").unwrap();
    mt.put("pear", "green").unwrap();
    mt.delete("quince").unwrap();
    let sst = SSTable::create(&dir.join("000.sst"), mt.iter()).unwrap();
    assert_eq!(sst.get("apple").unwrap(), Some(Some("red".to_string())));
    assert_eq!(sst.get("quince").unwrap(), Some(None));     // tombstone
    assert_eq!(sst.get("banana").unwrap(), None);           // absent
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

The flushed file is sorted and tagged -- you can read it straight off the disk:

```console runnable
$ cat "$(find /tmp -name '000.sst' -path '*lsm2_flush*' | head -1)"
apple	1	red
pear	1	green
quince	0
```

## What a real SSTable adds

Our table is honest and slow: a read scans from the top. Two additions make the scan rare, and every
production LSM engine has both.

A **sparse index** stores every Nth key together with its byte offset in the file. A read binary-searches
the index -- which is small enough to keep in memory -- to find the block the key must be in, seeks to
that offset, and scans only one block instead of the whole file. "Sparse" because it indexes one key per
block, not every key; the block scan covers the gap. This turns a read from O(file) into O(log index) +
O(block).

A **Bloom filter** is a small bit array that answers "is this key in this file?" with either "no,
definitely not" or "maybe". It never says "no" wrongly, so a read can skip a file entirely on a "no"
without opening it. On a store with many SSTables, this is the difference between a point read touching
every file and touching only the one or two that might hold the key. The filter costs a few bits per key
in memory and saves a disk read per negative lookup, which is why it is one of the highest-leverage
structures in the whole design.

Neither changes the contract of the table -- sorted, immutable, three-state reads -- so we leave them as
the named next step and keep the scan you can read.

```quiz
id: sst-immutable
question: "An SSTable is immutable: once written it is never modified. What does a write to a key that already has a value in an existing SSTable do?"
options:
  - text: "Nothing to that file -- the write lands in the memtable and later in a newer SSTable that sits on top, and the old value is shadowed, not edited"
    correct: true
  - text: "It opens the existing SSTable and overwrites the value in place"
    correct: false
  - text: "It is rejected, because an SSTable cannot hold two values for a key"
    correct: false
  - text: "It rewrites the whole SSTable with the new value substituted in"
    correct: false
explain: "Immutability is the point. A newer write never edits an old file; it goes to the memtable and eventually flushes to a newer SSTable. A read then takes the newest table's answer, so the old value is shadowed. This is what makes an SSTable safe to read lock-free, cache, and copy for a backup while the database runs -- and it is why compaction, later, is the only thing that ever reclaims the space the shadowed value still occupies."
```

```quiz
id: sst-early-stop
question: "Why can a read of a single SSTable stop scanning the moment it sees a key greater than the one it is looking for?"
options:
  - text: "The file is written in ascending key order, so once the scan passes where the key would be, every remaining line is larger and the key cannot appear later"
    correct: true
  - text: "The Bloom filter guarantees the key is absent after that point"
    correct: false
  - text: "SSTables are deduplicated, so a larger key means the read already saw the value"
    correct: false
  - text: "The scan stops to avoid reading a tombstone that would shadow the value"
    correct: false
explain: "Sortedness is what the early stop rests on. In an ascending file, a key larger than the target means the target was not present up to that point and cannot be present after it, so the scan returns absent immediately. A production table does better still, binary-searching a sparse index to jump near the key rather than scanning from the top, but the early stop is the same idea applied to a linear scan."
```

```quiz
id: sst-three-states
question: "SSTable::get returns Option<Option<String>>. Why not a plain Option<String>?"
options:
  - text: "A table has three answers, not two: the key is absent from this table (None), the table says the key was deleted (Some(None), a tombstone), or the table holds a value (Some(Some(v))) -- and a read across levels needs to tell absent from deleted"
    correct: true
  - text: "The outer Option is for I/O errors and the inner for the value"
    correct: false
  - text: "Rust requires nested Options for any value read from disk"
    correct: false
  - text: "The inner Option is always Some; the outer is a historical artifact"
    correct: false
explain: "If get collapsed absent and deleted into one None, a read that missed the memtable and found a tombstone in a newer table would not know to stop -- it would fall through to an older table and return the stale value the delete was meant to hide. Keeping absent (outer None) apart from tombstone (Some(None)) is exactly what lets the newest-first read, two lessons on, make a delete win over an older value."
```

## Practice

```task
id: lx-sstable-read
title: "Read a key back from a flushed table"
goal: |
  The crate at `/home/learner/lab/lsm/sstable` has a complete `Memtable` and an `SSTable` whose
  `create` (the flush) is written. The read method `SSTable::get` is stubbed with `todo!()`.

  Implement `get` so it scans the sorted file and returns the three states correctly:

  - Open the file and read it line by line. Each line is `key<TAB>tag<TAB>value`.
  - If the line's key equals the one you want, return `Ok(Some(Some(value)))` when the tag is `1`, and
    `Ok(Some(None))` -- a tombstone -- when the tag is `0`.
  - Because the file is sorted ascending, as soon as a line's key is greater than the one you want,
    stop: the key is not in this table, so return `Ok(None)`.
  - If you reach the end of the file without a match, also return `Ok(None)`.

  Split each line with `line.splitn(3, '\t')`. When you are done, `cargo test` must pass.
folder: /home/learner/lab/lsm/sstable
setup: |
  if [ ! -e /home/learner/lab/lsm/sstable/Cargo.toml ]; then
    mkdir -p /home/learner/lab/lsm/sstable/src /home/learner/lab/lsm/sstable/tests
    cd /home/learner/lab/lsm/sstable
    printf '[package]\nname = "tinylsm"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! A tiny LSM store: memtable, WAL, and an on-disk SSTable.

  use std::collections::BTreeMap;
  use std::fs::{File, OpenOptions};
  use std::io::{self, BufRead, BufReader, Write};
  use std::path::{Path, PathBuf};

  mod sstable;
  pub use sstable::SSTable;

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
          todo!("scan the sorted file; return None past the key, Some(None) for a tombstone, Some(Some(v)) for a value")
      }

      pub fn path(&self) -> &Path { &self.path }
  }
  RS
  fi
hints:
  - "let f = File::open(&self.path)?; then for line in BufReader::new(f).lines() { let line = line?; ... }."
  - "let mut parts = line.splitn(3, '\\t'); let k = parts.next().unwrap_or(\"\"); compare k with key."
  - "On a match read the tag with parts.next() and the value with parts.next(); tag \"1\" is Some(value.to_string()), anything else is a tombstone None."
  - "After the loop, and on the branch where k > key, return Ok(None)."
checks:
  - name: "get returns absent, tombstone and value correctly"
    run: |
      sy-test /home/learner/lab/lsm/sstable <<'RS'
      use tinylsm::{Memtable, SSTable};

      fn tmp(tag: &str) -> std::path::PathBuf {
          let t = std::time::SystemTime::now()
              .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
          let p = std::env::temp_dir().join(format!("lsm2task_{tag}_{t}"));
          std::fs::create_dir_all(&p).unwrap();
          p
      }

      #[test]
      fn three_states() {
          let dir = tmp("three");
          let mut mt = Memtable::open(&dir.join("wal.log")).unwrap();
          mt.put("apple", "red").unwrap();
          mt.put("cherry", "dark").unwrap();
          mt.put("pear", "green").unwrap();
          mt.delete("quince").unwrap();
          let sst = SSTable::create(&dir.join("000.sst"), mt.iter()).unwrap();

          assert_eq!(sst.get("apple").unwrap(), Some(Some("red".to_string())));
          assert_eq!(sst.get("pear").unwrap(), Some(Some("green".to_string())));
          assert_eq!(sst.get("quince").unwrap(), Some(None));
          assert_eq!(sst.get("banana").unwrap(), None);
          assert_eq!(sst.get("zebra").unwrap(), None);
          assert_eq!(sst.get("aardvark").unwrap(), None);
      }
      RS
    expect: ok
    timeout: 180
  - name: "the read is implemented"
    run: |
      cd /home/learner/lab/lsm/sstable
      grep -q 'todo!' src/sstable.rs && echo STILL_STUBBED || echo DONE
    expect: DONE
solution: |
  cd /home/learner/lab/lsm/sstable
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
  cargo test -q
```

A flush turns a full memtable into a sorted file on disk and lets the log be freed, which is what lets
the store hold more than memory. But flushing again gives you a second table, and now a key can live in
two files at once -- an older value below a newer one. The next lesson, compaction, merges tables to
keep that from growing without bound; the lesson after it reads across whatever tables remain and
returns the newest answer.
