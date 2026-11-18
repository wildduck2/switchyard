---
id: the-segmented-log
title: "The segmented log"
summary: "A log is an append-only sequence of records, each named by a monotonically increasing offset. One file that only grows is easy to append to and impossible to manage -- you can never delete the old part, and a lookup scans from the front. The fix every real log uses is segmentation: cut the log into a series of fixed-size files, each named by the offset of its first record, so a lookup picks a segment by arithmetic and old segments can be dropped whole. In this lesson you build a segmented append-only log in Rust, assign offsets, roll a new segment at a size bound, and look a record up by offset through the right segment."
minutes: 34
objectives:
  - "Define a log as an append-only sequence of records addressed by a monotonic offset"
  - "Explain why a single growing file is unmanageable and what segmentation buys"
  - "Implement append that assigns the next offset, fsyncs, and rolls a new segment at a size bound"
  - "Implement a by-offset read that selects the owning segment and scans only within it"
  - "Say what the base-offset filename gives you for free and where a real log keeps a sparse index"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 3: Storage and Retrieval"
    url: https://dataintensive.net/
  - title: "Apache Kafka Documentation -- The Log and persistence design"
    url: https://kafka.apache.org/documentation/#design
resources:
  - title: "Rust std -- std::fs::OpenOptions"
    url: https://doc.rust-lang.org/std/fs/struct.OpenOptions.html
    kind: reference
  - title: "Kafka: The Definitive Guide, 2nd edition -- Kafka internals"
    url: https://www.oreilly.com/library/view/kafka-the-definitive/9781492043072/
    kind: book
---

Strip a Kafka partition, a write-ahead log, and a database's redo log down to their shared idea and you
get the same thing: an **append-only log**. It is a sequence of records that you only ever add to the
end of, and every record gets a number, its **offset**, that is one greater than the record before it.
Offsets never repeat and never go backward. That one property -- a total order stamped on writes as
they arrive -- is what lets many readers agree on what happened and in what sequence, which is the whole
reason the log is the backbone of this part of the course.

Appending is the easy half. The hard half is living with a log that never stops growing. A single file
that you only append to has two problems that get worse every day. You can never reclaim space: the
events from a year ago sit in the same file as the ones from a second ago, so deleting the old ones
means rewriting the whole file. And a lookup by offset has nowhere to start but the front, so finding
record ten million means reading past the first ten million. A log you cannot trim and cannot index is
a log that works in a demo and collapses in production.

The fix is **segmentation**, and it is almost embarrassingly simple. Instead of one file, keep a series
of them. Each segment holds a contiguous run of offsets, and its filename is the offset of its first
record -- its **base offset**. When the active segment reaches a size bound, you close it and start a
new one whose base is the next offset. Now the two problems dissolve. Reclaiming space is deleting a
whole segment file, which drops every record in its offset range at once and touches nothing else. And
a lookup is arithmetic: the segment that owns offset `N` is the one with the greatest base offset not
greater than `N`, so you jump straight to the right file and scan only inside it.

```mermaid
flowchart LR
  subgraph Log
    direction LR
    S0["segment 00..=03<br/>base 0"]
    S1["segment 04..=07<br/>base 4"]
    S2["segment 08..=09 (active)<br/>base 8"]
  end
  A[append record] --> S2
  S2 -->|full at the bound| R[roll: new segment, base = next offset]
  Q[read offset 6] -->|greatest base &le; 6 is 4| S1
```

## What the base-offset filename is doing

The naming convention is not cosmetic; it is the index. Because each segment's filename *is* the offset
of its first record, the set of base offsets is a sorted directory of where every offset lives, and you
never had to write that directory down -- it fell out of the names. To find offset `N` you list the
bases, pick the greatest one that is `<= N`, open that file, and scan forward to the line whose offset
is `N`. The scan is bounded by the segment size, not the size of the whole log, which is the entire
point: a 10 GB log cut into 128 MB segments turns a 10 GB scan into a 128 MB one plus a cheap pick among
roughly eighty names.

Real logs go one step further and keep a **sparse index** beside each segment -- a small file mapping
every few kilobytes of records to a byte position, so the within-segment step is a binary search in the
index followed by a short scan rather than a scan of the whole segment. Kafka ships exactly this: a
`.log` segment and a `.index` next to it. We build the segment selection here, which is where the
interesting design decision is, and leave the per-segment sparse index as the named next step, because
it is an optimisation of the scan, not a change to the model.

One more thing the offset gives you for free: durability has the same shape as it did for the
write-ahead log two parts ago. The append writes the record to the end of the active segment and calls
`fsync` before it returns the offset, so a crash cannot lose a record whose offset the caller was told.
Log first, acknowledge after -- the same rule, applied to a segment instead of a WAL.

## Build it

A small library crate. `Log::open` scans the directory for existing segments, recovers the next offset
and the active segment, and is ready to append. `append` assigns the next offset, rolls first if the
active segment is full, writes the line, fsyncs, and returns the offset. `read` selects the owning
segment by base offset and scans it. The record format is one line, `offset<TAB>payload`, readable so
you can `cat` a segment while you learn -- a production log writes a length-prefixed binary record with
a checksum so a torn tail is detectable, which this text format cannot do.

```rust
//! A segmented append-only log. Records are lines `offset<TAB>payload`.
//! Segments are files named by their base offset, e.g. 00000000000000000004.log.

use std::fs::{self, File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::path::{Path, PathBuf};

pub struct Log {
    dir: PathBuf,
    seg_size: u64,       // max records per segment before it rolls
    bases: Vec<u64>,     // base offset of every segment, ascending
    next: u64,           // offset the next append will receive
    active: File,        // append handle to the highest-base segment
    active_count: u64,   // records already in the active segment
}

fn seg_name(base: u64) -> String {
    format!("{base:020}.log")
}

fn count_lines(path: &Path) -> io::Result<u64> {
    if !path.exists() {
        return Ok(0);
    }
    let mut n = 0u64;
    for line in BufReader::new(File::open(path)?).lines() {
        if !line?.is_empty() {
            n += 1;
        }
    }
    Ok(n)
}

impl Log {
    /// Open (or create) a log in `dir`, rolling a new segment every `seg_size`
    /// records. Recovers the next offset and the active segment from disk.
    pub fn open(dir: &Path, seg_size: u64) -> io::Result<Log> {
        assert!(seg_size >= 1, "seg_size must be at least 1");
        fs::create_dir_all(dir)?;
        let mut bases: Vec<u64> = Vec::new();
        for ent in fs::read_dir(dir)? {
            let p = ent?.path();
            if p.extension().and_then(|e| e.to_str()) == Some("log") {
                if let Some(stem) = p.file_stem().and_then(|s| s.to_str()) {
                    if let Ok(b) = stem.parse::<u64>() {
                        bases.push(b);
                    }
                }
            }
        }
        bases.sort_unstable();
        if bases.is_empty() {
            let active = OpenOptions::new().create(true).append(true).open(dir.join(seg_name(0)))?;
            bases.push(0);
            return Ok(Log { dir: dir.to_path_buf(), seg_size, bases, next: 0, active, active_count: 0 });
        }
        // Offsets are dense from 0, so the next offset is the total record count.
        let mut next = 0u64;
        for &b in &bases {
            next += count_lines(&dir.join(seg_name(b)))?;
        }
        let last_base = *bases.last().unwrap();
        let active_count = count_lines(&dir.join(seg_name(last_base)))?;
        let active = OpenOptions::new().create(true).append(true).open(dir.join(seg_name(last_base)))?;
        Ok(Log { dir: dir.to_path_buf(), seg_size, bases, next, active, active_count })
    }

    /// Append `payload`, assign it the next offset, fsync, and return the offset.
    /// Rolls a new segment first when the active one is full.
    pub fn append(&mut self, payload: &str) -> io::Result<u64> {
        if self.active_count >= self.seg_size {
            let base = self.next;
            self.active = OpenOptions::new().create(true).append(true).open(self.dir.join(seg_name(base)))?;
            self.bases.push(base);
            self.active_count = 0;
        }
        let offset = self.next;
        writeln!(self.active, "{offset}\t{payload}")?;
        self.active.sync_all()?;
        self.next += 1;
        self.active_count += 1;
        Ok(offset)
    }

    /// The payload at `offset`, or None if it is past the end of the log.
    pub fn read(&self, offset: u64) -> io::Result<Option<String>> {
        if offset >= self.next {
            return Ok(None);
        }
        let base = self.segment_for(offset);
        for line in BufReader::new(File::open(self.dir.join(seg_name(base)))?).lines() {
            let line = line?;
            if line.is_empty() {
                continue;
            }
            let mut it = line.splitn(2, '\t');
            let o: u64 = it.next().and_then(|s| s.parse().ok()).unwrap_or(u64::MAX);
            if o == offset {
                return Ok(Some(it.next().unwrap_or("").to_string()));
            }
        }
        Ok(None)
    }

    /// Up to `max` records at or after `offset`, in order, as (offset, payload).
    pub fn read_from(&self, offset: u64, max: usize) -> io::Result<Vec<(u64, String)>> {
        let mut out = Vec::new();
        if offset >= self.next || max == 0 {
            return Ok(out);
        }
        let start_base = self.segment_for(offset);
        let start_idx = self.bases.iter().position(|&b| b == start_base).unwrap();
        for &b in &self.bases[start_idx..] {
            for line in BufReader::new(File::open(self.dir.join(seg_name(b)))?).lines() {
                let line = line?;
                if line.is_empty() {
                    continue;
                }
                let mut it = line.splitn(2, '\t');
                let o: u64 = it.next().and_then(|s| s.parse().ok()).unwrap_or(u64::MAX);
                if o >= offset {
                    out.push((o, it.next().unwrap_or("").to_string()));
                    if out.len() >= max {
                        return Ok(out);
                    }
                }
            }
        }
        Ok(out)
    }

    /// The greatest base offset not greater than `offset`: the owning segment.
    fn segment_for(&self, offset: u64) -> u64 {
        let mut chosen = self.bases[0];
        for &b in &self.bases {
            if b <= offset {
                chosen = b;
            } else {
                break;
            }
        }
        chosen
    }

    pub fn next_offset(&self) -> u64 { self.next }
    pub fn len(&self) -> u64 { self.next }
    pub fn is_empty(&self) -> bool { self.next == 0 }
    pub fn segment_bases(&self) -> &[u64] { &self.bases }
    pub fn segment_count(&self) -> usize { self.bases.len() }
}
```

The one subtle method is `segment_for`, and it is subtle only because it is so small: the owning segment
is the one with the greatest base offset that does not exceed the target. Because offsets are dense from
zero and a new segment's base is exactly the next offset at the moment it rolls, the bases partition the
offset space into contiguous ranges with no gaps, and "greatest base `<= N`" names the range `N` falls
in. Everything else is bookkeeping around that fact.

Scaffold the crate and run a test that appends eleven records with a segment size of four, then reads a
few back by offset and checks the segment files rolled where they should.

```console runnable
$ mkdir -p ~/lab/seglog/src && cd ~/lab/seglog
$ cat > Cargo.toml <<'EOF'
[package]
name = "seglog"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
//! A segmented append-only log. Records are lines `offset<TAB>payload`.

use std::fs::{self, File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::path::{Path, PathBuf};

pub struct Log {
    dir: PathBuf,
    seg_size: u64,
    bases: Vec<u64>,
    next: u64,
    active: File,
    active_count: u64,
}

fn seg_name(base: u64) -> String { format!("{base:020}.log") }

fn count_lines(path: &Path) -> io::Result<u64> {
    if !path.exists() { return Ok(0); }
    let mut n = 0u64;
    for line in BufReader::new(File::open(path)?).lines() {
        if !line?.is_empty() { n += 1; }
    }
    Ok(n)
}

impl Log {
    pub fn open(dir: &Path, seg_size: u64) -> io::Result<Log> {
        assert!(seg_size >= 1, "seg_size must be at least 1");
        fs::create_dir_all(dir)?;
        let mut bases: Vec<u64> = Vec::new();
        for ent in fs::read_dir(dir)? {
            let p = ent?.path();
            if p.extension().and_then(|e| e.to_str()) == Some("log") {
                if let Some(stem) = p.file_stem().and_then(|s| s.to_str()) {
                    if let Ok(b) = stem.parse::<u64>() { bases.push(b); }
                }
            }
        }
        bases.sort_unstable();
        if bases.is_empty() {
            let active = OpenOptions::new().create(true).append(true).open(dir.join(seg_name(0)))?;
            bases.push(0);
            return Ok(Log { dir: dir.to_path_buf(), seg_size, bases, next: 0, active, active_count: 0 });
        }
        let mut next = 0u64;
        for &b in &bases { next += count_lines(&dir.join(seg_name(b)))?; }
        let last_base = *bases.last().unwrap();
        let active_count = count_lines(&dir.join(seg_name(last_base)))?;
        let active = OpenOptions::new().create(true).append(true).open(dir.join(seg_name(last_base)))?;
        Ok(Log { dir: dir.to_path_buf(), seg_size, bases, next, active, active_count })
    }

    pub fn append(&mut self, payload: &str) -> io::Result<u64> {
        if self.active_count >= self.seg_size {
            let base = self.next;
            self.active = OpenOptions::new().create(true).append(true).open(self.dir.join(seg_name(base)))?;
            self.bases.push(base);
            self.active_count = 0;
        }
        let offset = self.next;
        writeln!(self.active, "{offset}\t{payload}")?;
        self.active.sync_all()?;
        self.next += 1;
        self.active_count += 1;
        Ok(offset)
    }

    pub fn read(&self, offset: u64) -> io::Result<Option<String>> {
        if offset >= self.next { return Ok(None); }
        let base = self.segment_for(offset);
        for line in BufReader::new(File::open(self.dir.join(seg_name(base)))?).lines() {
            let line = line?;
            if line.is_empty() { continue; }
            let mut it = line.splitn(2, '\t');
            let o: u64 = it.next().and_then(|s| s.parse().ok()).unwrap_or(u64::MAX);
            if o == offset { return Ok(Some(it.next().unwrap_or("").to_string())); }
        }
        Ok(None)
    }

    pub fn read_from(&self, offset: u64, max: usize) -> io::Result<Vec<(u64, String)>> {
        let mut out = Vec::new();
        if offset >= self.next || max == 0 { return Ok(out); }
        let start_base = self.segment_for(offset);
        let start_idx = self.bases.iter().position(|&b| b == start_base).unwrap();
        for &b in &self.bases[start_idx..] {
            for line in BufReader::new(File::open(self.dir.join(seg_name(b)))?).lines() {
                let line = line?;
                if line.is_empty() { continue; }
                let mut it = line.splitn(2, '\t');
                let o: u64 = it.next().and_then(|s| s.parse().ok()).unwrap_or(u64::MAX);
                if o >= offset {
                    out.push((o, it.next().unwrap_or("").to_string()));
                    if out.len() >= max { return Ok(out); }
                }
            }
        }
        Ok(out)
    }

    fn segment_for(&self, offset: u64) -> u64 {
        let mut chosen = self.bases[0];
        for &b in &self.bases { if b <= offset { chosen = b; } else { break; } }
        chosen
    }

    pub fn next_offset(&self) -> u64 { self.next }
    pub fn len(&self) -> u64 { self.next }
    pub fn is_empty(&self) -> bool { self.next == 0 }
    pub fn segment_bases(&self) -> &[u64] { &self.bases }
    pub fn segment_count(&self) -> usize { self.bases.len() }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp(tag: &str) -> PathBuf {
        let t = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
        let p = std::env::temp_dir().join(format!("seglog_{tag}_{t}"));
        std::fs::create_dir_all(&p).unwrap();
        p
    }

    #[test]
    fn offsets_roll_and_read() {
        let dir = tmp("roll");
        let mut log = Log::open(&dir, 4).unwrap();
        for i in 0..11 {
            let off = log.append(&format!("event-{i}")).unwrap();
            assert_eq!(off, i); // offsets are dense and monotonic
        }
        assert_eq!(log.next_offset(), 11);
        // 11 records, 4 per segment -> bases 0, 4, 8 (three segments)
        assert_eq!(log.segment_bases(), &[0, 4, 8]);
        assert_eq!(log.read(0).unwrap().as_deref(), Some("event-0"));
        assert_eq!(log.read(6).unwrap().as_deref(), Some("event-6"));
        assert_eq!(log.read(10).unwrap().as_deref(), Some("event-10"));
        assert_eq!(log.read(11).unwrap(), None); // past the end
        let batch = log.read_from(8, 10).unwrap();
        assert_eq!(batch.len(), 3);
        assert_eq!(batch[0], (8, "event-8".to_string()));
    }

    #[test]
    fn recovers_after_reopen() {
        let dir = tmp("reopen");
        {
            let mut log = Log::open(&dir, 4).unwrap();
            for i in 0..6 { log.append(&format!("v{i}")).unwrap(); }
        } // dropped: in-memory state gone, only the segment files remain
        let mut log = Log::open(&dir, 4).unwrap();
        assert_eq!(log.next_offset(), 6);       // recovered from the files
        assert_eq!(log.segment_bases(), &[0, 4]);
        let off = log.append("v6").unwrap();
        assert_eq!(off, 6);                      // appends continue where they left off
        assert_eq!(log.read(6).unwrap().as_deref(), Some("v6"));
    }
}
EOF
$ cargo test -q

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The segments are plain text, so you can see the roll and the base-offset naming with your own eyes --
three files for eleven records at four per segment, each named by the offset it starts at:

```console runnable
$ ls -1 "$(find /tmp -type d -name 'seglog_roll*' | head -1)"
00000000000000000000.log
00000000000000000004.log
00000000000000000008.log
```

```console runnable
$ cat "$(find /tmp -type d -name 'seglog_roll*' | head -1)"/00000000000000000008.log
8	event-8
9	event-9
10	event-10
```

## What segmentation does and does not solve

Segmentation turns an unmanageable file into a manageable series of them, and it does it with naming
rather than cleverness. Trimming the log is deleting the oldest segment files, which is how both time-
and size-based retention work: drop whole segments off the back, never rewrite the middle. Lookups are
bounded by the segment size because the base offsets tell you which file to open. And because segments
below the active one are immutable -- nothing ever appends to a closed segment again -- they are safe to
memory-map, to serve to many readers at once, and to copy to another machine without a lock, which is
the property the next lessons lean on when the log starts serving fetches over the network.

What it does not solve is the within-segment lookup, which is still a linear scan in what we built. That
is the job of the sparse index file a real log keeps beside each segment, and it is a scan optimisation,
not a different design. It also does not, by itself, decide *when* to roll: we roll on a record count
for clarity, where Kafka rolls on segment bytes or age, because what you actually want to bound is file
size and retention granularity, not record count. The knob changes; the mechanism does not.

```quiz
id: seg-why
question: "Why does a log split itself into segments named by base offset instead of using one append-only file?"
options:
  - text: "A single file can never be trimmed without rewriting it and a lookup must scan from the front, while segments let you delete whole offset ranges by removing a file and jump to the owning file by arithmetic on the base offsets"
    correct: true
  - text: "A single file cannot be appended to safely from more than one thread, and segments remove the need for a lock"
    correct: false
  - text: "Segments make each record smaller, so the log uses less disk overall"
    correct: false
  - text: "A single file loses the ordering of records, which segmentation restores"
    correct: false
explain: "The two problems with one growing file are reclamation and lookup. You cannot delete old records without rewriting the file, and finding offset N means reading from the start. Segmentation fixes both with naming: each segment holds a contiguous offset range and is named by its first offset, so retention is deleting whole segment files off the back, and a lookup picks the segment whose base offset is the greatest one not exceeding the target. Ordering comes from the monotonic offset and holds in a single file too; segmentation does not add or restore it."
```

```quiz
id: seg-select
question: "A log has segments with base offsets 0, 4, and 8, and the next offset is 10. Which segment owns offset 6, and why?"
options:
  - text: "The segment with base 4, because 4 is the greatest base offset that is not greater than 6, so offset 6 falls in the range that segment starts"
    correct: true
  - text: "The segment with base 8, because 8 is the closest base offset to 6"
    correct: false
  - text: "The segment with base 0, because lookups always start from the first segment"
    correct: false
  - text: "You cannot tell without opening every segment and scanning for offset 6"
    correct: false
explain: "Because offsets are dense and a new segment's base is the next offset at roll time, the base offsets partition the offset space into gapless ranges: 0..=3, 4..=7, 8..=9. The owner of N is the segment with the greatest base <= N, which for 6 is base 4. That arithmetic is the whole benefit of the base-offset naming -- it is a sorted index of where offsets live that you never had to write down, and it bounds the within-segment scan to one segment's worth of records."
```

```quiz
id: seg-fsync
question: "append writes the record to the active segment and calls sync_all before returning the offset. Why in that order?"
options:
  - text: "So an acknowledged offset is durable: the record is on disk before the caller is told its offset, so a crash cannot lose a record the caller believes was written"
    correct: true
  - text: "Because sync_all assigns the offset, so it must run before the offset is known"
    correct: false
  - text: "Because the operating system refuses to append without an fsync first"
    correct: false
  - text: "To keep the segment files sorted, which sync_all is responsible for"
    correct: false
explain: "This is the write-ahead rule from the storage part applied to a log: make the write durable before you acknowledge it. The caller treats the returned offset as a promise that the record is persisted, so the fsync has to happen before the return. A crash can then only lose a record whose offset was never returned, which the caller, having gotten no acknowledgement, will retry. One fsync per append caps throughput at the disk's flush rate, which is why real logs batch many appends into one fsync -- the same group-commit idea as the WAL."
```

## Practice

```task
id: xseg-append-and-read
title: "Assign offsets, roll segments, read by offset"
goal: |
  The crate at `/home/learner/lab/seglog/kit` is a segmented append-only log. `Log::open`,
  `read_from`, `segment_for` and the accessors are written. Two methods are stubbed with `todo!()`:
  `append` and `read`.

  Implement both so the log assigns offsets, rolls segments, and looks records up:

  - `append(payload)` rolls a new segment first if the active one is full (base offset = the next
    offset, push it onto `bases`, reset `active_count` to 0), then writes the line
    `offset<TAB>payload` to the active segment, calls `sync_all` on it, advances `next` and
    `active_count`, and returns the offset it assigned.
  - `read(offset)` returns None if `offset` is past the end, otherwise finds the owning segment with
    `segment_for`, scans that one file, and returns the payload of the line whose offset matches.

  Offsets must be dense and monotonic from 0, and the fsync must happen before `append` returns, so an
  acknowledged offset is durable. When you are done, `cargo test` must pass, including the test that
  reopens the log from its files and keeps appending.
folder: /home/learner/lab/seglog/kit
setup: |
  if [ ! -e /home/learner/lab/seglog/kit/Cargo.toml ]; then
    mkdir -p /home/learner/lab/seglog/kit/src
    cd /home/learner/lab/seglog/kit
    printf '[package]\nname = "seglog"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! A segmented append-only log. Records are lines `offset<TAB>payload`.

  use std::fs::{self, File, OpenOptions};
  use std::io::{self, BufRead, BufReader, Write};
  use std::path::{Path, PathBuf};

  pub struct Log {
      dir: PathBuf,
      seg_size: u64,
      bases: Vec<u64>,
      next: u64,
      active: File,
      active_count: u64,
  }

  fn seg_name(base: u64) -> String { format!("{base:020}.log") }

  fn count_lines(path: &Path) -> io::Result<u64> {
      if !path.exists() { return Ok(0); }
      let mut n = 0u64;
      for line in BufReader::new(File::open(path)?).lines() {
          if !line?.is_empty() { n += 1; }
      }
      Ok(n)
  }

  impl Log {
      pub fn open(dir: &Path, seg_size: u64) -> io::Result<Log> {
          assert!(seg_size >= 1, "seg_size must be at least 1");
          fs::create_dir_all(dir)?;
          let mut bases: Vec<u64> = Vec::new();
          for ent in fs::read_dir(dir)? {
              let p = ent?.path();
              if p.extension().and_then(|e| e.to_str()) == Some("log") {
                  if let Some(stem) = p.file_stem().and_then(|s| s.to_str()) {
                      if let Ok(b) = stem.parse::<u64>() { bases.push(b); }
                  }
              }
          }
          bases.sort_unstable();
          if bases.is_empty() {
              let active = OpenOptions::new().create(true).append(true).open(dir.join(seg_name(0)))?;
              bases.push(0);
              return Ok(Log { dir: dir.to_path_buf(), seg_size, bases, next: 0, active, active_count: 0 });
          }
          let mut next = 0u64;
          for &b in &bases { next += count_lines(&dir.join(seg_name(b)))?; }
          let last_base = *bases.last().unwrap();
          let active_count = count_lines(&dir.join(seg_name(last_base)))?;
          let active = OpenOptions::new().create(true).append(true).open(dir.join(seg_name(last_base)))?;
          Ok(Log { dir: dir.to_path_buf(), seg_size, bases, next, active, active_count })
      }

      pub fn append(&mut self, payload: &str) -> io::Result<u64> {
          todo!("roll if full, write offset<TAB>payload, sync_all, advance next and active_count, return offset")
      }

      pub fn read(&self, offset: u64) -> io::Result<Option<String>> {
          todo!("None if past the end, else scan segment_for(offset) for the matching line")
      }

      pub fn read_from(&self, offset: u64, max: usize) -> io::Result<Vec<(u64, String)>> {
          let mut out = Vec::new();
          if offset >= self.next || max == 0 { return Ok(out); }
          let start_base = self.segment_for(offset);
          let start_idx = self.bases.iter().position(|&b| b == start_base).unwrap();
          for &b in &self.bases[start_idx..] {
              for line in BufReader::new(File::open(self.dir.join(seg_name(b)))?).lines() {
                  let line = line?;
                  if line.is_empty() { continue; }
                  let mut it = line.splitn(2, '\t');
                  let o: u64 = it.next().and_then(|s| s.parse().ok()).unwrap_or(u64::MAX);
                  if o >= offset {
                      out.push((o, it.next().unwrap_or("").to_string()));
                      if out.len() >= max { return Ok(out); }
                  }
              }
          }
          Ok(out)
      }

      fn segment_for(&self, offset: u64) -> u64 {
          let mut chosen = self.bases[0];
          for &b in &self.bases { if b <= offset { chosen = b; } else { break; } }
          chosen
      }

      pub fn next_offset(&self) -> u64 { self.next }
      pub fn len(&self) -> u64 { self.next }
      pub fn is_empty(&self) -> bool { self.next == 0 }
      pub fn segment_bases(&self) -> &[u64] { &self.bases }
      pub fn segment_count(&self) -> usize { self.bases.len() }
  }
  RS
  fi
hints:
  - "The roll guard is `if self.active_count >= self.seg_size { let base = self.next; self.active = OpenOptions::new().create(true).append(true).open(self.dir.join(seg_name(base)))?; self.bases.push(base); self.active_count = 0; }`."
  - "`writeln!(self.active, \"{offset}\\t{payload}\")?` then `self.active.sync_all()?`, before you touch `self.next`."
  - "In `read`, return `Ok(None)` when `offset >= self.next`, then open `seg_name(self.segment_for(offset))` and split each line on the tab with `splitn(2, '\\t')`."
checks:
  - name: "append and read assign dense offsets, roll, and look up"
    run: |
      sy-test /home/learner/lab/seglog/kit <<'RS'
      use seglog::Log;
      use std::path::PathBuf;

      fn tmp(tag: &str) -> PathBuf {
          let t = std::time::SystemTime::now()
              .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
          let p = std::env::temp_dir().join(format!("segtask_{tag}_{t}"));
          std::fs::create_dir_all(&p).unwrap();
          p
      }

      #[test]
      fn rolls_and_reads() {
          let dir = tmp("rr");
          let mut log = Log::open(&dir, 3).unwrap();
          for i in 0..7 { assert_eq!(log.append(&format!("e{i}")).unwrap(), i); }
          assert_eq!(log.next_offset(), 7);
          assert_eq!(log.segment_bases(), &[0, 3, 6]); // 7 records, 3 per segment
          assert_eq!(log.read(0).unwrap().as_deref(), Some("e0"));
          assert_eq!(log.read(4).unwrap().as_deref(), Some("e4"));
          assert_eq!(log.read(6).unwrap().as_deref(), Some("e6"));
          assert_eq!(log.read(7).unwrap(), None);
      }

      #[test]
      fn survives_reopen() {
          let dir = tmp("ro");
          { let mut log = Log::open(&dir, 3).unwrap(); for i in 0..5 { log.append(&format!("x{i}")).unwrap(); } }
          let mut log = Log::open(&dir, 3).unwrap();
          assert_eq!(log.next_offset(), 5);
          assert_eq!(log.append("x5").unwrap(), 5);
          assert_eq!(log.read(5).unwrap().as_deref(), Some("x5"));
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stubs are gone and append fsyncs"
    run: |
      cd /home/learner/lab/seglog/kit
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED
      elif grep -q 'sync_all' src/lib.rs; then echo WIRED
      else echo NO_FSYNC; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/seglog/kit
  python3 - <<'PY'
  src = open("src/lib.rs").read()
  src = src.replace(
      '    pub fn append(&mut self, payload: &str) -> io::Result<u64> {\n'
      '        todo!("roll if full, write offset<TAB>payload, sync_all, advance next and active_count, return offset")\n'
      '    }',
      '    pub fn append(&mut self, payload: &str) -> io::Result<u64> {\n'
      '        if self.active_count >= self.seg_size {\n'
      '            let base = self.next;\n'
      '            self.active = OpenOptions::new().create(true).append(true).open(self.dir.join(seg_name(base)))?;\n'
      '            self.bases.push(base);\n'
      '            self.active_count = 0;\n'
      '        }\n'
      '        let offset = self.next;\n'
      '        writeln!(self.active, "{offset}\\t{payload}")?;\n'
      '        self.active.sync_all()?;\n'
      '        self.next += 1;\n'
      '        self.active_count += 1;\n'
      '        Ok(offset)\n'
      '    }')
  src = src.replace(
      '    pub fn read(&self, offset: u64) -> io::Result<Option<String>> {\n'
      '        todo!("None if past the end, else scan segment_for(offset) for the matching line")\n'
      '    }',
      '    pub fn read(&self, offset: u64) -> io::Result<Option<String>> {\n'
      '        if offset >= self.next { return Ok(None); }\n'
      '        let base = self.segment_for(offset);\n'
      '        for line in BufReader::new(File::open(self.dir.join(seg_name(base)))?).lines() {\n'
      '            let line = line?;\n'
      '            if line.is_empty() { continue; }\n'
      '            let mut it = line.splitn(2, \'\\t\');\n'
      '            let o: u64 = it.next().and_then(|s| s.parse().ok()).unwrap_or(u64::MAX);\n'
      '            if o == offset { return Ok(Some(it.next().unwrap_or("").to_string())); }\n'
      '        }\n'
      '        Ok(None)\n'
      '    }')
  open("src/lib.rs", "w").write(src)
  PY
  cargo test -q
```

You have the spine of every log in this part: an append-only sequence with a monotonic offset, cut into
base-offset-named segments so it can be trimmed off the back and looked up by arithmetic. It is still a
library on one disk, though -- nothing serves it to anyone. The next lesson puts a network in front of
it, so a producer on one machine appends and a consumer on another fetches by offset, which is the move
that turns a log on disk into a log you can build a system around.
