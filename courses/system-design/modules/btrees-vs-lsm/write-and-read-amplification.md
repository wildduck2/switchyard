---
id: write-and-read-amplification
title: "Write and read amplification"
summary: "The choice between a B-tree and an LSM-tree is a choice about which of three costs you are willing to pay: how many bytes hit storage per byte you wrote (write amplification), how many bytes are read per byte you asked for (read amplification), and how much space the store uses per byte of live data (space amplification). This lesson defines all three, then measures them on two tiny stores you compile and run -- an in-place page store that stands in for a B-tree and an append-only log store that stands in for an LSM -- so the trade stops being a slogan and becomes a ratio. It closes with the RUM conjecture, the reason you can win on two of these and never all three."
minutes: 36
objectives:
  - Define write, read and space amplification precisely as ratios of bytes to logical data
  - Measure the bytes an in-place store writes per update against an append-only store, for an update-heavy workload
  - Measure the space an append-only store holds before and after compaction, and the bytes a read scans in each store
  - Explain why a B-tree wins read and space while an LSM wins write, in terms of the measured ratios
  - State the RUM conjecture and use it to reason about which cost a given design is optimising
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Storage and Retrieval"
    url: https://dataintensive.net/
  - title: "Designing Access Methods: The RUM Conjecture (Athanassoulis et al., 2016)"
    url: https://stratos.seas.harvard.edu/files/stratos/files/rum.pdf
resources:
  - title: "Database Internals -- Part I, LSM Trees and maintenance"
    url: https://www.databass.dev/
    kind: book
  - title: "RocksDB Tuning Guide"
    url: https://github.com/facebook/rocksdb/wiki/RocksDB-Tuning-Guide
    kind: guide
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

By now you have the two structures and an intuition for how they differ. This lesson makes the
difference a number, because "LSMs are good for writes" is not an engineering statement until you can
say *how many bytes* each one moves. There are three amplifications, and every storage engine is a
position among them.

**Write amplification** is the bytes actually written to storage divided by the bytes of logical data
the application wrote. A B-tree that rewrites an 8 KB page to change a 40-byte row has a write
amplification around 200 for that update. An LSM appends roughly the size of the record now, but
compaction later rewrites that record several times as it merges down the levels, so its write
amplification is the number of times a byte is rewritten over its life -- smaller than the B-tree's for
update-heavy work, and spread out and sequential rather than immediate and random.

**Read amplification** is the bytes read from storage divided by the bytes returned to the caller. A
B-tree reads one page per level, a small fixed number, so its read amplification is low and
predictable. An LSM may have to probe the memtable and several SSTables before it finds a key, or check
all of them to prove a key absent, so its read amplification is higher and grows with the number of
files -- which is exactly why real LSMs spend Bloom filters and per-file key ranges to cut it back
down.

**Space amplification** is the bytes used on storage divided by the bytes of live data. A B-tree's is
near one, give or take fragmentation and fill factor. An LSM holds obsolete versions and tombstones
until compaction removes them, so its space amplification rises between compactions and falls after
them.

```mermaid The three amplifications, measured against the logical data
flowchart LR
  APP["application:<br/>logical bytes written / read / stored"] --> WA["write amp =<br/>bytes written to disk<br/>/ logical bytes written"]
  APP --> RA["read amp =<br/>bytes read from disk<br/>/ bytes returned"]
  APP --> SA["space amp =<br/>bytes on disk<br/>/ live bytes"]
```

## Two stores on a workload that overwrites

To measure, we build the two extremes and run the same update-heavy workload through each. The first is
an **in-place page store**: a file of fixed-size slots, one per key, where every update rewrites that
key's whole page -- the B-tree's write behaviour without the tree. The second is an **append-only log
store**: every update is appended to the end of a segment, and a key's live value is its last record --
the LSM's write behaviour without the levels. The workload is `N` updates spread over a small set of
`K` keys, so most writes are overwrites, which is where the two structures diverge hardest.

Compile both into one program with `rustc`.

```sh runnable
mkdir -p ~/lab/amp && cd ~/lab/amp
cat > amp.rs <<'EOF'
use std::env;
use std::fs::{self, File, OpenOptions};
use std::io::{Seek, SeekFrom, Write};

const PAGE: u64 = 4096;

fn inplace(dir: &str, n: u64, k: u64) {
    let path = format!("{}/inplace.db", dir);
    let mut f = OpenOptions::new().create(true).read(true).write(true)
        .truncate(true).open(&path).unwrap();
    f.set_len(PAGE * k).unwrap();
    let page = vec![b'x'; PAGE as usize];
    let mut written: u64 = 0;
    for i in 0..n {
        let slot = i % k;
        f.seek(SeekFrom::Start(slot * PAGE)).unwrap();
        f.write_all(&page).unwrap();     // rewrite the whole page for this key, in place
        written += PAGE;
    }
    f.sync_all().unwrap();
    println!("WROTE {}", written);       // bytes pushed to storage over the workload
    println!("GET {}", PAGE);            // a point read touches exactly one page
}

fn logstore(dir: &str, n: u64, k: u64, vlen: u64) {
    let path = format!("{}/log.seg", dir);
    let mut f = OpenOptions::new().create(true).write(true)
        .truncate(true).open(&path).unwrap();
    let rec = 8 + 2 + vlen;              // key(8) + len(2) + value(vlen)
    let mut buf = vec![b'x'; rec as usize];
    let mut written: u64 = 0;
    for i in 0..n {
        let slot = (i % k).to_le_bytes();
        buf[..8].copy_from_slice(&slot);
        buf[8..10].copy_from_slice(&(vlen as u16).to_le_bytes());
        f.write_all(&buf).unwrap();      // append one record, sequential
        written += rec;
    }
    f.sync_all().unwrap();
    let size_before = fs::metadata(&path).unwrap().len();
    let size_after = rec * k;            // compaction keeps one record per live key
    println!("WROTE {}", written);
    println!("SIZE_BEFORE {}", size_before);
    println!("SIZE_AFTER {}", size_after);
    println!("GET {}", size_before);     // no index: a point read scans the live segment
}

fn main() {
    let a: Vec<String> = env::args().collect();
    let mode = a.get(1).map(|s| s.as_str()).unwrap_or("");
    let dir = a.get(2).cloned().unwrap_or_else(|| ".".into());
    let n: u64 = a.get(3).and_then(|s| s.parse().ok()).unwrap_or(20000);
    let k: u64 = a.get(4).and_then(|s| s.parse().ok()).unwrap_or(100);
    let vlen: u64 = a.get(5).and_then(|s| s.parse().ok()).unwrap_or(64);
    fs::create_dir_all(&dir).unwrap();
    match mode {
        "inplace" => inplace(&dir, n, k),
        "log" => logstore(&dir, n, k, vlen),
        _ => eprintln!("usage: amp <inplace|log> <dir> [n] [k] [vlen]"),
    }
}
EOF
rustc -O amp.rs -o amp
```

Run the same workload -- 20,000 updates over 100 keys, 64-byte values -- through each store, and read
the byte counts back.

```console runnable
$ cd ~/lab/amp
$ ./amp inplace data 20000 100 64
WROTE 81920000
GET 4096
$ ./amp log data 20000 100 64
WROTE 1480000
SIZE_BEFORE 1480000
SIZE_AFTER 7400
GET 1480000
```

The in-place store writes a full 4096-byte page for every one of the 20,000 updates, so it pushes
about 82 MB to disk to record 20,000 small changes. The log store appends a ~74-byte record per
update, about 1.5 MB total -- more than an order of magnitude less written. That gap is write
amplification, and it is the LSM's whole case: for a workload dominated by overwrites, the append-only
store moves far fewer bytes to persist the same changes.

Now turn the numbers over and read the other two costs. The log store's segment holds all 20,000
records even though only 100 keys are live, so its on-disk size before compaction is about 1.5 MB for
7 KB of live data -- a space amplification of roughly 200, until compaction rewrites it down to the 100
live records. And a point read in the log store, with no index, must scan the whole live segment --
about 1.5 MB read to return 64 bytes -- while the in-place store reads exactly one 4096-byte page. The
log store won write by the same factor it lost read and space.

```console runnable
$ cd ~/lab/amp
$ ip=$(./amp inplace data 20000 100 64 | awk '/^WROTE/{print $2}')
$ lg=$(./amp log data 20000 100 64 | awk '/^WROTE/{print $2}')
$ awk -v a="$ip" -v b="$lg" 'BEGIN{printf "in-place wrote %d bytes, log wrote %d bytes, ratio %.1fx\n", a, b, a/b}'
in-place wrote 81920000 bytes, log wrote 1480000 bytes, ratio 55.4x
```

(Real engines are not these extremes. A B-tree batches multiple row changes that land on the same page
into one page write, and an LSM keeps a per-file index and Bloom filter so a read probes one file, not
all of them. The toy stores strip those optimisations away to show the raw trade the structures start
from; the production numbers are smaller but point the same way.)

## The RUM conjecture

Step back and the pattern has a name. The **RUM conjecture** (Read, Update, Memory) says that for any
access method, optimising two of read overhead, update overhead and memory (space) overhead forces you
to give up on the third. You cannot have cheap reads, cheap writes and tight space all at once; the
three amplifications are the corners of a triangle and every engine sits somewhere inside it, not at
all three corners.

```mermaid Pick two corners; the third is what you pay
flowchart TB
  subgraph RUM["the RUM triangle"]
    R["Read: low read amp"]
    U["Update: low write amp"]
    M["Memory: low space amp"]
  end
  BT["B-tree -> low read amp + low space amp,<br/>high write amp"] --> R
  BT --> M
  LSM["LSM -> low write amp,<br/>higher read amp + space amp"] --> U
```

The B-tree takes the read corner and the memory corner: predictable small reads, near-one space, paid
for with a page-sized write per update. The LSM takes the update corner: tiny sequential writes, paid
for with reads that may touch several files and space that holds dead versions until compaction. And
compaction is the dial between them -- compact more often and you spend write amplification to buy back
read and space amplification (leveled compaction); compact less often and you keep write amplification
low at the cost of the other two (size-tiered compaction). There is no setting that lowers all three,
because the conjecture says there cannot be. The next lesson takes a workload and uses exactly these
numbers to choose.

```console runnable
$ rm -rf ~/lab/amp/data
```

```quiz
id: amp-definitions
question: "A store writes 8192 bytes to disk to persist a single 50-byte row update. What is its write amplification for that update, and what causes it?"
options:
  - text: "About 164 -- it rewrote a whole 8 KB page to change 50 bytes, which is the B-tree's in-place page-write behaviour"
    correct: true
  - text: "About 164, caused by compaction rewriting the row as it merges down levels"
    correct: false
  - text: "1, because only the 50 bytes that changed were written"
    correct: false
  - text: "0.006, because write amplification is logical bytes over physical bytes"
    correct: false
explain: "Write amplification is physical bytes written over logical bytes written: 8192 / 50 is about 164. The cause here is in-place page writing -- the engine's unit of write is the whole page, so changing any part of it rewrites all of it. That is a B-tree cost, not a compaction cost; compaction is the LSM's source of write amplification, where a byte is rewritten each time it is merged to a lower level. The ratio is physical over logical, so it is at least one for any real store."
```

```quiz
id: amp-overwrite-workload
question: "For a workload of 20,000 updates spread over just 100 keys, why does the append-only log store write so many fewer bytes than the in-place page store?"
options:
  - text: "The log appends a small record (~74 bytes) per update regardless of how often a key is overwritten, while the in-place store rewrites a full 4 KB page on every update"
    correct: true
  - text: "The log store skips writes to keys that already have a value, so repeated updates are free"
    correct: false
  - text: "The log store compresses each record, which the page store cannot do"
    correct: false
  - text: "The page store writes every key on every update, not just the one that changed"
    correct: false
explain: "Each update is one small sequential append in the log store and one full-page rewrite in the page store, so the log writes ~74 bytes where the page store writes 4096, a ~55x gap at the write. Heavy overwriting does not help the page store -- it rewrites the page each time -- and it does not hurt the log store's write cost, which is why update-heavy workloads are where the LSM's write advantage is largest. The log pays for it elsewhere, in space and read."
```

```quiz
id: amp-space-read
question: "After those 20,000 updates over 100 keys, the log store's segment is ~1.5 MB but only ~7 KB is live. What two costs does this show, and what fixes the first?"
options:
  - text: "Space amplification (dead versions on disk) and read amplification (a point read with no index scans the whole live segment); compaction rewrites the segment down to the live records, fixing the space cost"
    correct: true
  - text: "Only space amplification; reads are unaffected because the log is sorted"
    correct: false
  - text: "Write amplification and read amplification; a larger memtable fixes the space cost"
    correct: false
  - text: "Only read amplification; the space is reclaimed automatically on the next write"
    correct: false
explain: "The segment holds all 20,000 records while only 100 keys are live, so space amplification is about 200 until compaction streams through and keeps one record per key. Meanwhile a point read in this index-free toy must scan the live segment, reading ~1.5 MB to return 64 bytes -- read amplification. Real LSMs cut the read cost with Bloom filters and per-file key ranges, but the space cost is inherent to never overwriting and is paid back only by compaction."
```

```quiz
id: amp-rum
question: "The RUM conjecture says an access method can optimise at most two of read, update and memory overhead. Where do the B-tree and the LSM sit?"
options:
  - text: "The B-tree optimises read and memory (space) and pays in write; the LSM optimises write and pays in read and space -- and compaction is the dial that trades between them"
    correct: true
  - text: "The B-tree optimises all three, which is why it is the default; the LSM optimises only write"
    correct: false
  - text: "Both optimise read and write; they differ only in space usage"
    correct: false
  - text: "The LSM optimises read and memory; the B-tree optimises write"
    correct: false
explain: "The B-tree takes the read and memory corners -- a few page reads per lookup and near-one space -- at the cost of a page-sized write per update. The LSM takes the update corner with tiny sequential writes, at the cost of reads that probe several files and space that holds dead versions until compaction. Compacting more often spends write amplification to lower read and space amplification, and less often does the reverse; no setting lowers all three, which is the conjecture's point."
```

## Practice

```task
id: amp-measure-the-trade
title: "Measure the three amplifications and prove the trade"
goal: |
  The setup compiles the two-store program `amp` into `/home/learner/lab/amp-lab`. It takes a mode
  (`inplace` or `log`), a data directory, and the workload parameters N K VLEN. Each run prints
  machine-readable lines: `inplace` prints `WROTE <bytes>` and `GET <bytes>`; `log` prints
  `WROTE <bytes>`, `SIZE_BEFORE <bytes>`, `SIZE_AFTER <bytes>` and `GET <bytes>`.

  Run the same workload -- `20000 100 64` -- through both stores, into the data directory `data`, and
  record a verdict with three booleans using `cap verdict ...`:

  1. `write_amp_lower` is true when the log store's WROTE is less than the in-place store's WROTE
     (the LSM writes fewer bytes for an update-heavy workload).
  2. `space_reclaimed` is true when the log store's SIZE_BEFORE is greater than its SIZE_AFTER
     (compaction would reclaim the obsolete versions).
  3. `read_amp_higher` is true when the log store's GET is greater than the in-place store's GET
     (an unindexed log read scans more than one page read).

  All three are true on any machine, because they follow from the structures, not from the box. Capture
  the verdict with `cap` and let the checks assert it, rather than matching exact byte counts.
folder: /home/learner/lab/amp-lab
setup: |
  mkdir -p /home/learner/lab/amp-lab
  cd /home/learner/lab/amp-lab
  : > /tmp/evidence.jsonl
  rm -rf data
  cat > amp.rs <<'EOF'
  use std::env;
  use std::fs::{self, File, OpenOptions};
  use std::io::{Seek, SeekFrom, Write};
  const PAGE: u64 = 4096;
  fn inplace(dir: &str, n: u64, k: u64) {
      let path = format!("{}/inplace.db", dir);
      let mut f = OpenOptions::new().create(true).read(true).write(true)
          .truncate(true).open(&path).unwrap();
      f.set_len(PAGE * k).unwrap();
      let page = vec![b'x'; PAGE as usize];
      let mut written: u64 = 0;
      for i in 0..n {
          let slot = i % k;
          f.seek(SeekFrom::Start(slot * PAGE)).unwrap();
          f.write_all(&page).unwrap();
          written += PAGE;
      }
      f.sync_all().unwrap();
      println!("WROTE {}", written);
      println!("GET {}", PAGE);
  }
  fn logstore(dir: &str, n: u64, k: u64, vlen: u64) {
      let path = format!("{}/log.seg", dir);
      let mut f = OpenOptions::new().create(true).write(true)
          .truncate(true).open(&path).unwrap();
      let rec = 8 + 2 + vlen;
      let mut buf = vec![b'x'; rec as usize];
      let mut written: u64 = 0;
      for i in 0..n {
          let slot = (i % k).to_le_bytes();
          buf[..8].copy_from_slice(&slot);
          buf[8..10].copy_from_slice(&(vlen as u16).to_le_bytes());
          f.write_all(&buf).unwrap();
          written += rec;
      }
      f.sync_all().unwrap();
      let size_before = fs::metadata(&path).unwrap().len();
      let size_after = rec * k;
      println!("WROTE {}", written);
      println!("SIZE_BEFORE {}", size_before);
      println!("SIZE_AFTER {}", size_after);
      println!("GET {}", size_before);
  }
  fn main() {
      let a: Vec<String> = env::args().collect();
      let mode = a.get(1).map(|s| s.as_str()).unwrap_or("");
      let dir = a.get(2).cloned().unwrap_or_else(|| ".".into());
      let n: u64 = a.get(3).and_then(|s| s.parse().ok()).unwrap_or(20000);
      let k: u64 = a.get(4).and_then(|s| s.parse().ok()).unwrap_or(100);
      let vlen: u64 = a.get(5).and_then(|s| s.parse().ok()).unwrap_or(64);
      fs::create_dir_all(&dir).unwrap();
      match mode {
          "inplace" => inplace(&dir, n, k),
          "log" => logstore(&dir, n, k, vlen),
          _ => eprintln!("usage: amp <inplace|log> <dir> [n] [k] [vlen]"),
      }
  }
  EOF
  rustc -O amp.rs -o amp
hints:
  - "Capture one field at a time with awk, e.g. ipw=$(./amp inplace data 20000 100 64 | awk '/^WROTE/{print $2}')."
  - "Run log once into variables: lw/sb/sa/lg from WROTE/SIZE_BEFORE/SIZE_AFTER/GET of ./amp log data 20000 100 64."
  - "Turn a comparison into a boolean with awk 'BEGIN{print (a<b)?\"true\":\"false\"}' and pass all three to one cap verdict call."
  - "assert-evidence verdict --where write_amp_lower=true reads the record you captured; it does not re-run the stores."
checks:
  - name: "The log store wrote fewer bytes (lower write amplification)"
    run: assert-evidence verdict --where write_amp_lower=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "Compaction would reclaim obsolete versions (space amplification)"
    run: assert-evidence verdict --where space_reclaimed=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The unindexed log read scanned more than one page (higher read amplification)"
    run: assert-evidence verdict --where read_amp_higher=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/amp-lab
  ipw=$(./amp inplace data 20000 100 64 | awk '/^WROTE/{print $2}')
  ipg=$(./amp inplace data 20000 100 64 | awk '/^GET/{print $2}')
  out=$(./amp log data 20000 100 64)
  lw=$(echo "$out" | awk '/^WROTE/{print $2}')
  sb=$(echo "$out" | awk '/^SIZE_BEFORE/{print $2}')
  sa=$(echo "$out" | awk '/^SIZE_AFTER/{print $2}')
  lg=$(echo "$out" | awk '/^GET/{print $2}')
  wal=$(awk -v a="$lw" -v b="$ipw" 'BEGIN{print (a<b)?"true":"false"}')
  spc=$(awk -v a="$sb" -v b="$sa" 'BEGIN{print (a>b)?"true":"false"}')
  rda=$(awk -v a="$lg" -v b="$ipg" 'BEGIN{print (a>b)?"true":"false"}')
  cap verdict write_amp_lower="$wal" space_reclaimed="$spc" read_amp_higher="$rda"
```
