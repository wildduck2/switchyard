---
id: compaction
title: "Compaction"
summary: "Every flush writes another SSTable, so left alone the store accumulates files -- old values and tombstones that are shadowed but never removed -- and a read has to consult more and more of them. Compaction is the background merge that reads several tables and writes one, keeping the newest value for each key and, in a full merge, dropping tombstones. It is the price an LSM store pays on the write side (extra bytes written) to bound the read side and reclaim space. In this lesson you implement a merge, drop a tombstone safely, and measure the amplification you traded."
minutes: 33
objectives:
  - "Explain why an LSM store must merge SSTables, and what grows without bound if it does not"
  - "Implement a merge of several tables into one, keeping the newest value per key"
  - "Drop a tombstone during a full compaction, and say why a partial compaction must keep it"
  - "Define write, read and space amplification and say which way compaction moves each"
  - "Measure the bytes a compaction rewrote against the live data it kept"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 3: Storage and Retrieval"
    url: https://dataintensive.net/
  - title: "The Log-Structured Merge-Tree (LSM-Tree), O'Neil, Cheng, Gawlick and O'Neil, 1996"
    url: https://www.cs.umb.edu/~poneil/lsmtree.pdf
resources:
  - title: "Database Internals (Petrov) -- Part I: Storage Engines"
    url: https://www.databass.dev/
    kind: book
  - title: "RocksDB -- Compaction"
    url: https://github.com/facebook/rocksdb/wiki/Compaction
    kind: docs
---

Each time the memtable fills, you flush it to a new SSTable. Do that for a day and you have a day's
worth of files. Nothing in the design so far ever removes one. A key you overwrote a thousand times has
a thousand copies spread across a thousand tables, all but the newest dead weight; a key you deleted has
a tombstone in one table and its old value still sitting in another. Two things grow without bound: the
space on disk, holding values no read will ever return, and the number of files a read must consult to
be sure it found the newest value. Compaction is the answer to both.

Compaction is a background job that takes several SSTables, merges them into one (or a few), keeps only
the newest value for each key, and deletes the inputs when the output is safely written. Because the
inputs are each sorted, the merge is a k-way merge -- the same move as merging sorted lists -- and the
output is sorted too, so it is a valid SSTable. It is called *merge* for exactly this reason, and it is
the "M" in LSM.

```mermaid
flowchart TB
  subgraph before [Before: three tables, a key in each]
    T1["Table 1 (oldest)<br/>k=1, x=old"]
    T2["Table 2<br/>k=2, y=hi"]
    T3["Table 3 (newest)<br/>k=3, x=del"]
  end
  T1 --> C[Compact: newest wins per key]
  T2 --> C
  T3 --> C
  C --> OUT["Table 4<br/>k=3, y=hi<br/>(x is gone: its newest record was a tombstone)"]
```

## The merge, and who wins

The rule for a merge is simple to state and easy to get subtly wrong: for each key, the value from the
*newest* input table wins. If you feed the tables to the merge oldest-first and let each later table
overwrite the earlier one in a map, the newest value is what survives -- including when the newest
record is a tombstone. A key whose newest record across the inputs is a tombstone has been deleted, and
after the merge its value is gone.

That last point is where space is actually reclaimed, and it hides a trap. Dropping a tombstone is only
safe in a **full compaction** -- one that merges *every* table that could hold the key. If the merge is
**partial** -- it takes the three newest tables but leaves older ones underneath -- then an old value
for the deleted key may still live in a table the merge did not read, and dropping the tombstone would
let a read fall through and resurrect that value. So the rule is: keep the tombstone unless you are
merging all the way down to the bottom; drop it only when there is nothing below for it to shadow. Our
`compact` merges a given set of tables into one standalone table, so when you hand it the whole store it
is a full compaction and tombstones go; the signature makes you pass the tables explicitly so you can
see exactly what is being merged.

```rust
use crate::SSTable;
use std::collections::BTreeMap;
use std::fs::File;
use std::io::{self, BufRead, BufReader};
use std::path::Path;

/// Merges `tables` (oldest first) into a single table at `out`, keeping the
/// newest value for each key. Tombstones are dropped: this is a full
/// compaction, so a deleted key has nothing older left to shadow.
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
            // a later table in the list is newer, so this overwrites earlier
            merged.insert(k, if tag == "1" { Some(v.to_string()) } else { None });
        }
    }
    // full compaction: a tombstone has nothing below to hide, so drop it
    SSTable::create(out, merged.iter().filter(|(_, v)| v.is_some()))
}
```

Reading every table fully into a `BTreeMap` is the clear version and it is fine at this scale. A
production compaction streams the inputs with a heap, holding one entry per input table in memory rather
than the whole dataset, so it can merge tables far larger than RAM. The result is identical; the
streaming version just bounds its own memory. We take the readable path and name the real one.

## The three amplifications

Compaction is a trade, and the currency is *amplification* -- the ratio between the work the engine
actually does and the logical work you asked for. There are three, and an LSM store's whole character is
where it chooses to sit on them.

- **Write amplification**: bytes written to disk per byte of data you wrote. An LSM store writes each
  value once on flush, and then *again* every time a compaction rewrites the table that value lives in.
  A value that survives five rounds of compaction was written six times. Compaction is the source of
  write amplification, and more aggressive compaction means more of it.
- **Read amplification**: tables a read must consult per lookup. With no compaction, a point read may
  have to check every SSTable (the Bloom filter helps, but in the worst case). Compaction reduces the
  number of tables, so it *lowers* read amplification. This is what you are buying.
- **Space amplification**: bytes on disk per byte of live data. Shadowed old values and tombstones are
  space you are paying for and will never read. A full compaction reclaims all of it, dropping space
  amplification toward 1.0; skip compaction and it climbs without bound.

```mermaid
flowchart LR
  CO[More / more aggressive<br/>compaction] -->|raises| WA[Write amplification]
  CO -->|lowers| RA[Read amplification]
  CO -->|lowers| SA[Space amplification]
  note1["The LSM trade: spend write<br/>amplification now to buy down<br/>read and space amplification."]
```

So compaction spends write amplification -- the one cost that is pure overhead -- to buy down read and
space amplification. Where you set the dial is the difference between compaction *strategies*:
size-tiered compaction (merge tables of similar size) keeps write amplification low and tolerates higher
space and read amplification; levelled compaction (the RocksDB and LevelDB default) keeps each level
non-overlapping and sorted, which drives read and space amplification down at the cost of more rewriting.
The amplification lesson in the B-tree-versus-LSM module measures these against a B-tree; here you see
where they come from inside the engine.

The demo builds three tables with overlapping keys and a delete, compacts them into one, and shows the
result plus the byte sizes, so you can watch space amplification collapse in one merge.

```console runnable
$ mkdir -p ~/lab/lsm-demo3/src ~/lab/lsm-demo3/tests && cd ~/lab/lsm-demo3
$ cat > Cargo.toml <<'EOF'
[package]
name = "tinylsm"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
//! A tiny LSM store: memtable, WAL, SSTable, and compaction.

use std::collections::BTreeMap;
use std::fs::{File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::path::{Path, PathBuf};

mod sstable;
pub use sstable::SSTable;
mod compaction;
pub use compaction::compact;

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
$ cat > tests/compact.rs <<'EOF'
use tinylsm::{compact, SSTable};

fn tmp(tag: &str) -> std::path::PathBuf {
    let t = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
    let p = std::env::temp_dir().join(format!("lsm3_{tag}_{t}"));
    std::fs::create_dir_all(&p).unwrap();
    p
}

fn table(dir: &std::path::Path, name: &str, rows: &[(&str, Option<&str>)]) -> SSTable {
    let map: std::collections::BTreeMap<String, Option<String>> = rows.iter()
        .map(|(k, v)| (k.to_string(), v.map(|s| s.to_string())))
        .collect();
    SSTable::create(&dir.join(name), map.iter()).unwrap()
}

#[test]
fn newest_wins_and_tombstone_drops() {
    let dir = tmp("merge");
    let t1 = table(&dir, "1.sst", &[("x", Some("old")), ("a", Some("1"))]);
    let t2 = table(&dir, "2.sst", &[("y", Some("hi"))]);
    let t3 = table(&dir, "3.sst", &[("x", None)]); // delete x (newest)
    let merged = compact(&[t1, t2, t3], &dir.join("out.sst")).unwrap();

    assert_eq!(merged.get("a").unwrap(), Some(Some("1".to_string())));
    assert_eq!(merged.get("y").unwrap(), Some(Some("hi".to_string())));
    assert_eq!(merged.get("x").unwrap(), None); // tombstone dropped, value gone
}
EOF
$ cargo test -q

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The compacted table has one line per live key, the tombstone and the shadowed value gone. Watch the
bytes: the three inputs together are larger than the single output, because the output carries no dead
records. That shrinkage is space amplification being reclaimed.

```console runnable
$ D=$(find /tmp -type d -name 'lsm3_merge*' | head -1); wc -c "$D"/1.sst "$D"/2.sst "$D"/3.sst "$D"/out.sst
14 /tmp/lsm3_merge_1794679576144527926/1.sst
 7 /tmp/lsm3_merge_1794679576144527926/2.sst
 5 /tmp/lsm3_merge_1794679576144527926/3.sst
13 /tmp/lsm3_merge_1794679576144527926/out.sst
39 total
```

```quiz
id: comp-why
question: "If an LSM store never compacted, which two quantities would grow without bound?"
options:
  - text: "The bytes on disk holding shadowed and deleted values, and the number of SSTables a read must consult"
    correct: true
  - text: "The size of the memtable and the length of the write-ahead log"
    correct: false
  - text: "The depth of the B-tree and the height of its index"
    correct: false
  - text: "The number of bits in the Bloom filter and the width of the sparse index"
    correct: false
explain: "Every flush adds a table, and nothing removes the old values and tombstones that newer tables shadow, so disk space holding dead records grows (space amplification) and the number of tables a point read may have to check grows (read amplification). The memtable and log are bounded precisely because flushing resets them; it is the files on disk that accumulate until compaction merges them."
```

```quiz
id: comp-tombstone-drop
question: "Our compact drops tombstones. When is dropping a tombstone during a merge actually safe?"
options:
  - text: "Only in a full compaction that merges every table which could hold the key, so there is no older value left below for the deleted key to shadow"
    correct: true
  - text: "Always -- a tombstone has served its purpose once the delete has been written to the log"
    correct: false
  - text: "Only when the key being deleted has never been read"
    correct: false
  - text: "Never -- tombstones must be kept forever to stay correct"
    correct: false
explain: "A tombstone exists to stop a read from falling through to an older value. If a partial compaction drops the tombstone but leaves an older table underneath that still holds the key's old value, a later read finds that value and the delete is undone. Dropping is safe only when the merge includes everything below, so nothing survives for the resurrected value to come from. That is why real engines only purge tombstones at the bottom level."
```

```quiz
id: comp-amplification
question: "Compaction changes all three amplifications. Which direction does each move as you compact more aggressively?"
options:
  - text: "Write amplification rises; read and space amplification fall"
    correct: true
  - text: "All three fall, which is why compaction is free"
    correct: false
  - text: "Write amplification falls; read and space amplification rise"
    correct: false
  - text: "Only space amplification changes; the other two are fixed by the schema"
    correct: false
explain: "Compaction rewrites data that was already on disk, so each round adds to how many times a byte has been written -- write amplification goes up. In return it reduces the number of tables a read consults (read amplification down) and reclaims the space held by shadowed values and tombstones (space amplification down). Spending the one pure-overhead cost to buy down the other two is the entire LSM bargain, and where you set the dial is what distinguishes size-tiered from levelled compaction."
```

## Practice

```task
id: lx-compaction
title: "Merge three tables into one"
goal: |
  The crate at `/home/learner/lab/lsm/compaction` has a complete `Memtable` and `SSTable`. The function
  `compact` in `src/compaction.rs` is stubbed with `todo!()`.

  Implement `compact(tables: &[SSTable], out: &Path)` as a full compaction:

  - Walk `tables` in order -- they are passed oldest first, so a later table's record for a key is
    newer and must overwrite an earlier one. Accumulate into a `BTreeMap<String, Option<String>>`,
    reading each line as `key<TAB>tag<TAB>value`; tag `1` stores `Some(value)`, anything else stores
    `None` (a tombstone).
  - Write the result with `SSTable::create`, but keep only the live keys: filter out the entries whose
    value is `None`. Because this is a full compaction, a dropped tombstone has nothing left below it to
    shadow.

  Return the new `SSTable`. When you are done, `cargo test` must pass.
folder: /home/learner/lab/lsm/compaction
setup: |
  if [ ! -e /home/learner/lab/lsm/compaction/Cargo.toml ]; then
    mkdir -p /home/learner/lab/lsm/compaction/src /home/learner/lab/lsm/compaction/tests
    cd /home/learner/lab/lsm/compaction
    printf '[package]\nname = "tinylsm"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! A tiny LSM store: memtable, WAL, SSTable, and compaction.

  use std::collections::BTreeMap;
  use std::fs::{File, OpenOptions};
  use std::io::{self, BufRead, BufReader, Write};
  use std::path::{Path, PathBuf};

  mod sstable;
  pub use sstable::SSTable;
  mod compaction;
  pub use compaction::compact;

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
      todo!("merge tables oldest-first, newest value wins, drop tombstones, write with SSTable::create")
  }
  RS
  fi
hints:
  - "Build a BTreeMap<String, Option<String>>; for table in tables reads them oldest to newest, and map.insert overwrites, so the newest record for a key stays."
  - "Read each line with let mut parts = line.splitn(3, '\\t'); tag == \"1\" means Some(value.to_string()), else None."
  - "SSTable::create(out, merged.iter().filter(|(_, v)| v.is_some())) writes only the live keys and drops the tombstones."
checks:
  - name: "compact keeps the newest value and drops the tombstone"
    run: |
      sy-test /home/learner/lab/lsm/compaction <<'RS'
      use tinylsm::{compact, SSTable};
      use std::collections::BTreeMap;
      use std::path::Path;

      fn tmp(tag: &str) -> std::path::PathBuf {
          let t = std::time::SystemTime::now()
              .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
          let p = std::env::temp_dir().join(format!("lsm3task_{tag}_{t}"));
          std::fs::create_dir_all(&p).unwrap();
          p
      }

      fn table(dir: &Path, name: &str, rows: &[(&str, Option<&str>)]) -> SSTable {
          let map: BTreeMap<String, Option<String>> = rows.iter()
              .map(|(k, v)| (k.to_string(), v.map(|s| s.to_string())))
              .collect();
          SSTable::create(&dir.join(name), map.iter()).unwrap()
      }

      #[test]
      fn merge() {
          let dir = tmp("merge");
          let t1 = table(&dir, "1.sst", &[("a", Some("1")), ("x", Some("old"))]);
          let t2 = table(&dir, "2.sst", &[("x", Some("new")), ("y", Some("hi"))]);
          let t3 = table(&dir, "3.sst", &[("y", None), ("z", Some("end"))]);
          let m = compact(&[t1, t2, t3], &dir.join("out.sst")).unwrap();

          assert_eq!(m.get("a").unwrap(), Some(Some("1".to_string())));
          assert_eq!(m.get("x").unwrap(), Some(Some("new".to_string()))); // t2 beat t1
          assert_eq!(m.get("y").unwrap(), None);                          // t3 tomb dropped
          assert_eq!(m.get("z").unwrap(), Some(Some("end".to_string())));
      }
      RS
    expect: ok
    timeout: 180
  - name: "the merged table carries no tombstones"
    run: |
      sy-test /home/learner/lab/lsm/compaction <<'RS'
      use tinylsm::{compact, SSTable};
      use std::collections::BTreeMap;

      fn tmp() -> std::path::PathBuf {
          let t = std::time::SystemTime::now()
              .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
          let p = std::env::temp_dir().join(format!("lsm3notomb_{t}"));
          std::fs::create_dir_all(&p).unwrap();
          p
      }

      #[test]
      fn no_tombstones_in_output() {
          let dir = tmp();
          let rows: BTreeMap<String, Option<String>> =
              [("k".to_string(), None), ("live".to_string(), Some("v".to_string()))]
              .into_iter().collect();
          let t = SSTable::create(&dir.join("in.sst"), rows.iter()).unwrap();
          let out = dir.join("out.sst");
          compact(&[t], &out).unwrap();
          let body = std::fs::read_to_string(&out).unwrap();
          assert!(!body.contains("\t0\t"), "output still has a tombstone line");
          assert!(body.contains("live\t1\tv"));
      }
      RS
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/lsm/compaction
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
  cargo test -q
```

Compaction is the quiet half of an LSM store: the writes are loud and fast, and a background merge keeps
the file count and the dead bytes in check so the reads stay cheap. You have now built every piece --
the memtable and log that take a write, the SSTable that holds it durably, and the compaction that keeps
the collection of tables from sprawling. The last lesson ties them together into a single `get` that
reads the memtable and the tables in the right order and returns the one answer that is current.
