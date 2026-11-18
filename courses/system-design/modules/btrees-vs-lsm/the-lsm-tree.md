---
id: the-lsm-tree
title: "The LSM-tree"
summary: "The LSM-tree makes the opposite bet to the B-tree. A write never seeks: it appends to a log for durability and inserts into an in-memory sorted table, and when that table fills it is flushed to disk as one immutable sorted file, written sequentially. Reads pay for it, checking the memtable and then the on-disk files newest-first until the key is found. This lesson traces a write into the memtable and a read across the levels using a small log-structured store you compile and run in the sandbox, and shows why a fresh write wins over an old one even though the old one is still on disk. It is the structure under RocksDB, Cassandra, LevelDB and BigTable."
minutes: 36
objectives:
  - Trace a write as an append to the WAL plus an insert into the in-memory memtable
  - Explain the flush that turns a full memtable into one immutable sorted file (an SSTable) written sequentially
  - Trace a read that checks the memtable and then the SSTables newest-first and returns the newest version of the key
  - Say why converting random writes into sequential appends and flushes is what makes an LSM favour writes
  - "Name the costs the write path defers: obsolete versions on disk and reads that may touch several files"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Storage and Retrieval"
    url: https://dataintensive.net/
  - title: "The Log-Structured Merge-Tree (O'Neil, Cheng, Gawlick, O'Neil, 1996)"
    url: https://www.cs.umb.edu/~poneil/lsmtree.pdf
resources:
  - title: "Database Internals -- Part I, LSM Trees"
    url: https://www.databass.dev/
    kind: book
  - title: "RocksDB Overview"
    url: https://github.com/facebook/rocksdb/wiki/RocksDB-Overview
    kind: reference
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

The B-tree keeps the keys sorted on disk and pays for it by rewriting a whole page, in a random
location, on every modification. Random writes are the slowest thing a disk does -- on a spinning disk
it is a seek, and on an SSD it is a read-erase-write of a flash block -- so a structure that could turn
every write into a *sequential* append would win hugely on write throughput. That structure is the
**log-structured merge-tree**, and it is under RocksDB, LevelDB, Cassandra, ScyllaDB, HBase and
Google's BigTable, which is to say under most systems built to ingest a firehose of writes.

The trick is to stop trying to keep the on-disk data sorted *as you write*. Instead the LSM keeps a
small sorted structure in memory and only ever writes to disk in big sequential batches.

## The write path

A write does two things and neither one seeks. First it appends the key and value to a **write-ahead
log** -- a plain append to the end of a file, sequential and fast -- so the write is durable the
instant it returns, even though it is not yet in any sorted file. Second it inserts the key into the
**memtable**, an in-memory sorted map (a balanced tree or skip list). That is the entire cost of a
write: one sequential append and one in-memory insert. No page is read, no page is rewritten, nothing
on disk is moved.

The memtable cannot grow forever. When it reaches a size threshold it is **flushed**: the engine
writes the whole sorted memtable out as a single immutable file called an **SSTable** (sorted string
table), from first key to last, in one sequential sweep. Because the memtable was already sorted, the
file is sorted, and because the file is never modified after it is written, the engine can pack it
tightly and attach an index and a Bloom filter. The WAL for that memtable can then be discarded -- its
contents are safely in the SSTable. A new empty memtable takes over and the cycle repeats.

```mermaid The write path: append to the log, insert into memory, flush to a sorted file
flowchart TB
  W["write key=value"] --> WAL["append to WAL<br/>(sequential, durable now)"]
  W --> M["insert into memtable<br/>(in-memory sorted map)"]
  M -->|"memtable full"| F["flush: write the whole<br/>sorted memtable to disk"]
  F --> S0["SSTable seg-0001<br/>(immutable, sorted)"]
  F -.discard.-> WAL
  S0 --> C["later: compaction merges<br/>SSTables and drops old versions"]
```

The consequence is that **every write becomes sequential**. Individual writes go to the WAL's tail;
batches of them go to disk as whole-file flushes. There is never a random page overwrite. On an SSD
this also spares the flash from the read-erase-write cycle that in-place updates cause, and on any
medium it lets the engine coalesce thousands of logical writes into one large contiguous write. That
is the whole reason an LSM favours writes: it has converted the worst disk access pattern (small
random writes) into the best one (large sequential writes).

## Build a tiny one and watch it write

The rust add-on gives us a compiler, so we can build a log-structured store small enough to read in
one sitting and real enough to leave files on disk. It replays a script of commands on standard input:
`put k v` appends to the WAL and inserts into the memtable, `flush` writes the memtable out as the next
numbered SSTable, and `get k` performs the read we trace in the next section. Compile it with `rustc`
directly -- no dependencies, no network.

```sh runnable
mkdir -p ~/lab/lsm && cd ~/lab/lsm
cat > lsm.rs <<'EOF'
use std::collections::BTreeMap;
use std::env;
use std::fs::{self, File, OpenOptions};
use std::io::{BufRead, BufReader, Write};

fn main() {
    let dir = env::args().nth(1).unwrap_or_else(|| "lsmdata".into());
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).unwrap();
    let wal_path = format!("{}/wal.log", dir);
    let mut wal = OpenOptions::new().create(true).append(true).open(&wal_path).unwrap();
    let mut memtable: BTreeMap<String, String> = BTreeMap::new();
    let mut seg: u32 = 0;
    let mut segs: Vec<String> = Vec::new(); // newest first

    let stdin = std::io::stdin();
    for line in stdin.lock().lines() {
        let line = line.unwrap();
        let p: Vec<&str> = line.split_whitespace().collect();
        match p.as_slice() {
            ["put", k, v] => {
                writeln!(wal, "{} {}", k, v).unwrap();          // durable first
                memtable.insert(k.to_string(), v.to_string());  // then in memory
                println!("put {}={}  (appended to WAL, inserted into memtable)", k, v);
            }
            ["flush"] => {
                seg += 1;
                let name = format!("seg-{:04}.sst", seg);
                let path = format!("{}/{}", dir, name);
                let mut f = File::create(&path).unwrap();
                for (k, v) in &memtable {          // BTreeMap iterates in sorted key order
                    writeln!(f, "{} {}", k, v).unwrap();
                }
                f.sync_all().unwrap();
                segs.insert(0, path);              // push newest to the front
                println!("flush -> {} ({} keys, sorted)", name, memtable.len());
                memtable.clear();
            }
            ["get", k] => {
                if let Some(v) = memtable.get(*k) {
                    println!("get {}={}  (served from memtable)", k, v);
                    continue;
                }
                let mut hit: Option<(String, String)> = None;
                for path in &segs {                // newest SSTable first
                    let f = BufReader::new(File::open(path).unwrap());
                    for l in f.lines() {
                        let l = l.unwrap();
                        let mut it = l.splitn(2, ' ');
                        let kk = it.next().unwrap();
                        let vv = it.next().unwrap_or("");
                        if kk == *k { hit = Some((vv.to_string(),
                            path.rsplit('/').next().unwrap().to_string())); }
                    }
                    if let Some((vv, name)) = &hit {
                        println!("get {}={}  (served from {})", k, vv, name);
                        break;
                    }
                }
                if hit.is_none() { println!("get {}=<absent>", k); }
            }
            [] => {}
            _ => eprintln!("unknown: {}", line),
        }
    }
}
EOF
rustc -O lsm.rs -o lsm
```

Feed it a short script: write a key, read it back from memory, flush it to disk, read it again from
the SSTable. The read source changes even though the key did not.

```console runnable
$ cd ~/lab/lsm
$ printf 'put city oslo\nget city\nflush\nget city\n' | ./lsm demo
put city=oslo  (appended to WAL, inserted into memtable)
get city=oslo  (served from memtable)
flush -> seg-0001.sst (1 keys, sorted)
get city=oslo  (served from seg-0001.sst)
```

The first `get` is served from the memtable (the write never left memory), and after the flush the
same `get` is served from `seg-0001.sst`. Look at the files the store left behind -- the WAL with the
one write, and the immutable sorted segment:

```console runnable
$ cat ~/lab/lsm/demo/wal.log
city oslo
$ cat ~/lab/lsm/demo/seg-0001.sst
city oslo
```

## The read path, and newest-wins

Here is the cost the write path deferred. Because the LSM never modified anything in place, a key that
has been written several times exists in several places: the newest version in the memtable or the
newest SSTable, older versions in older SSTables. A read must therefore find the *newest* version, and
it does so by checking locations in newest-to-oldest order and stopping at the first hit: memtable
first, then SSTables from the most recently flushed to the oldest.

```mermaid A read checks the newest location first and stops at the first hit
flowchart TB
  G["get key"] --> M{"in memtable?"}
  M -->|yes| RM["return it (newest)"]
  M -->|no| S2{"in newest SSTable?"}
  S2 -->|yes| RS2["return it, stop<br/>(older copies ignored)"]
  S2 -->|no| S1{"in older SSTable?"}
  S1 -->|yes| RS1["return it, stop"]
  S1 -->|no| ABSENT["not found"]
```

Watch newest-wins directly. Write a key, flush it, overwrite it with a new value, flush again, then
read it. The old value is in `seg-0001.sst` and the new value is in `seg-0002.sst`; the read checks the
newer segment first and returns the new value, and the old value sits on disk untouched.

```console runnable
$ cd ~/lab/lsm
$ printf 'put k v1\nflush\nput k v2\nflush\nget k\n' | ./lsm two
put k=v1  (appended to WAL, inserted into memtable)
flush -> seg-0001.sst (1 keys, sorted)
put k=v2  (appended to WAL, inserted into memtable)
flush -> seg-0002.sst (1 keys, sorted)
get k=v2  (served from seg-0002.sst)
$ echo '--- seg-0001 (old version still here) ---'; cat ~/lab/lsm/two/seg-0001.sst
--- seg-0001 (old version still here) ---
k v1
$ echo '--- seg-0002 (new version) ---'; cat ~/lab/lsm/two/seg-0002.sst
--- seg-0002 (new version) ---
k v2
```

Two facts fall out of this, and they are the costs the write path pushed into the future. First, a
read may have to probe several files before it finds the key, or to confirm the key is absent it must
be sure it is in none of them -- this is **read amplification**, and it is why real engines keep a
**Bloom filter** per SSTable (to skip files that certainly lack the key) and a min/max key range (to
skip files whose range excludes it). Second, the old versions linger on disk long after they are dead,
so the store uses more space than the live data needs -- **space amplification**. A **delete** makes
this sharper: there is nothing to overwrite, so the engine writes a **tombstone**, a marker that says
"this key is gone", which a read must find before the older live value and which itself occupies space
until compaction removes it.

## Compaction pays the debt back

The job that stops SSTables from accumulating forever, reads from touching ever more files, and dead
versions from wasting ever more space is **compaction**: a background process that reads several
SSTables, merges their sorted contents, keeps only the newest version of each key, drops tombstoned
keys, and writes the result as new SSTables, then deletes the inputs. Because the inputs are already
sorted, the merge is a sequential streaming merge -- sequential reads and sequential writes, no random
access, running off the hot path of your writes.

Compaction is itself write work: every key is rewritten each time it is merged down, so the bytes an
LSM writes to disk over a key's life are several times the bytes the application wrote -- the LSM's own
write amplification, deferred and sequential rather than immediate and random. How aggressively to
compact is the central tuning knob of every LSM, a dial between write cost on one side and read and
space cost on the other. The next lesson measures all three amplifications and shows the trade as a
number; the one after decides, from a workload, which structure's trade you actually want.

```console runnable
$ rm -rf ~/lab/lsm/demo ~/lab/lsm/two
```

```quiz
id: lsm-write-path
question: "What exactly happens on a single write to an LSM-tree, before any flush?"
options:
  - text: "The key-value is appended to the write-ahead log (sequential, durable) and inserted into the in-memory memtable; nothing on disk is read or overwritten"
    correct: true
  - text: "The engine descends to the correct on-disk page and rewrites it in place, as a B-tree does"
    correct: false
  - text: "The key is written directly to a new SSTable, one file per write"
    correct: false
  - text: "The key is held only in memory with no durability until the next flush"
    correct: false
explain: "A write is an append to the WAL plus an insert into the memtable -- a sequential log write and an in-memory operation, with no seek and no page rewrite. The WAL makes it durable immediately even though it is not yet in any sorted file; the memtable keeps it sorted and fast to read. Writing a whole SSTable per write would destroy throughput; SSTables are produced only in bulk when the memtable fills and is flushed."
```

```quiz
id: lsm-flush
question: "The memtable fills up and is flushed. What is written to disk, and why is it cheap?"
options:
  - text: "The entire sorted memtable is written out as one immutable SSTable in a single sequential sweep, which is the fastest access pattern a disk offers"
    correct: true
  - text: "Each key in the memtable is written to its correct position in an existing on-disk tree"
    correct: false
  - text: "Only the keys that changed since the last flush are written, scattered across existing files"
    correct: false
  - text: "The memtable is merged into the newest SSTable in place, rewriting that file's pages"
    correct: false
explain: "A flush turns the whole memtable into a brand-new immutable file, written from first key to last in one contiguous sequential write. Because the memtable was already sorted, so is the file, and because the file is never modified after writing it can be packed tightly with an index and a Bloom filter. Sequential writes of whole files are exactly the access pattern disks and SSDs are fastest at, which is the point of the design."
```

```quiz
id: lsm-newest-wins
question: "A key was written as v1, flushed, written again as v2, and flushed again. A read for that key returns v2. Where is v1, and how did the read avoid it?"
options:
  - text: "v1 is still on disk in the older SSTable; the read checks locations newest-first and stops at the first hit, so it finds v2 in the newer SSTable and never consults the older one"
    correct: true
  - text: "v1 was overwritten in place when v2 was written, so it is gone"
    correct: false
  - text: "v1 was deleted immediately at the second flush, which is why the read is correct"
    correct: false
  - text: "Both versions are returned and the engine picks the larger value"
    correct: false
explain: "The LSM never overwrites, so v1 physically remains in the older SSTable until compaction removes it. Correctness comes from search order: a read consults the memtable, then SSTables from newest to oldest, and stops at the first version it finds, which is guaranteed to be the newest. v1 lingering is space amplification; having to potentially probe several files is read amplification; both are the deferred cost of making writes sequential."
```

```quiz
id: lsm-delete
question: "How does an LSM-tree delete a key, given that it never modifies data in place?"
options:
  - text: "It writes a tombstone -- a marker recording that the key is deleted -- which a read must find before any older live value, and which occupies space until compaction removes it and the shadowed versions"
    correct: true
  - text: "It finds the key's SSTable and erases the entry from that file"
    correct: false
  - text: "It removes the key from the memtable, which propagates to disk on the next flush"
    correct: false
  - text: "It cannot delete; keys live forever in an LSM-tree"
    correct: false
explain: "There is nothing to overwrite, so a delete is itself a write: a tombstone for the key. Because reads go newest-first and stop at the first hit, the tombstone correctly shadows older live versions of the key. The tombstone and every version it shadows take up space until compaction streams through, sees the tombstone as the newest record, and drops them all. A deluge of deletes can therefore temporarily *increase* space before compaction catches up."
```

## Practice

```task
id: lsm-prove-newest-wins
title: "Prove the newest version wins while the old one stays on disk"
goal: |
  The setup writes and compiles a small log-structured store `lsm` in `/home/learner/lab/lsm-lab`.
  It reads commands on standard input: `put k v`, `flush`, and `get k`. A flush writes the current
  memtable to the next numbered SSTable (`seg-0001.sst`, `seg-0002.sst`, ...) in the data directory
  you name as its first argument.

  Drive it so that key `k` is written as `v1`, flushed, written again as `v2`, flushed again, then
  read. Use the data directory `run`. Write two files into `/home/learner/lab/lsm-lab`:

  1. `out.txt`: the full standard output of that run.
  2. nothing else -- the store itself writes `run/seg-0001.sst` and `run/seg-0002.sst`.

  The invariants: the read of `k` returns `v2` and names the newer segment it came from, and the older
  segment `run/seg-0001.sst` still physically contains the line `k v1`. That is newest-wins plus the
  space amplification of an obsolete version left on disk.
folder: /home/learner/lab/lsm-lab
setup: |
  mkdir -p /home/learner/lab/lsm-lab
  cd /home/learner/lab/lsm-lab
  rm -f out.txt
  rm -rf run
  cat > lsm.rs <<'EOF'
  use std::collections::BTreeMap;
  use std::env;
  use std::fs::{self, File, OpenOptions};
  use std::io::{BufRead, BufReader, Write};
  fn main() {
      let dir = env::args().nth(1).unwrap_or_else(|| "lsmdata".into());
      let _ = fs::remove_dir_all(&dir);
      fs::create_dir_all(&dir).unwrap();
      let wal_path = format!("{}/wal.log", dir);
      let mut wal = OpenOptions::new().create(true).append(true).open(&wal_path).unwrap();
      let mut memtable: BTreeMap<String, String> = BTreeMap::new();
      let mut seg: u32 = 0;
      let mut segs: Vec<String> = Vec::new();
      let stdin = std::io::stdin();
      for line in stdin.lock().lines() {
          let line = line.unwrap();
          let p: Vec<&str> = line.split_whitespace().collect();
          match p.as_slice() {
              ["put", k, v] => {
                  writeln!(wal, "{} {}", k, v).unwrap();
                  memtable.insert(k.to_string(), v.to_string());
                  println!("put {}={}  (appended to WAL, inserted into memtable)", k, v);
              }
              ["flush"] => {
                  seg += 1;
                  let name = format!("seg-{:04}.sst", seg);
                  let path = format!("{}/{}", dir, name);
                  let mut f = File::create(&path).unwrap();
                  for (k, v) in &memtable { writeln!(f, "{} {}", k, v).unwrap(); }
                  f.sync_all().unwrap();
                  segs.insert(0, path);
                  println!("flush -> {} ({} keys, sorted)", name, memtable.len());
                  memtable.clear();
              }
              ["get", k] => {
                  if let Some(v) = memtable.get(*k) {
                      println!("get {}={}  (served from memtable)", k, v); continue;
                  }
                  let mut hit: Option<(String, String)> = None;
                  for path in &segs {
                      let f = BufReader::new(File::open(path).unwrap());
                      for l in f.lines() {
                          let l = l.unwrap();
                          let mut it = l.splitn(2, ' ');
                          let kk = it.next().unwrap();
                          let vv = it.next().unwrap_or("");
                          if kk == *k { hit = Some((vv.to_string(),
                              path.rsplit('/').next().unwrap().to_string())); }
                      }
                      if let Some((vv, name)) = &hit {
                          println!("get {}={}  (served from {})", k, vv, name); break;
                      }
                  }
                  if hit.is_none() { println!("get {}=<absent>", k); }
              }
              [] => {}
              _ => eprintln!("unknown: {}", line),
          }
      }
  }
  EOF
  rustc -O lsm.rs -o lsm
hints:
  - "Feed the commands on stdin: printf 'put k v1\\nflush\\nput k v2\\nflush\\nget k\\n' | ./lsm run > out.txt"
  - "The get line prints the value and the segment it came from; it should read k=v2 from seg-0002.sst."
  - "The old value is not erased: grep for 'k v1' in run/seg-0001.sst."
checks:
  - name: "The read returned the newest value"
    run: cd /home/learner/lab/lsm-lab && test -s out.txt && grep -q "get k=v2" out.txt && echo PASS
    expect: "PASS"
  - name: "The newest value came from the newer segment"
    run: cd /home/learner/lab/lsm-lab && grep -q "get k=v2  (served from seg-0002.sst)" out.txt && echo PASS
    expect: "PASS"
  - name: "The obsolete version is still on disk in the older segment"
    run: cd /home/learner/lab/lsm-lab && grep -qx "k v1" run/seg-0001.sst && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/lsm-lab
  printf 'put k v1\nflush\nput k v2\nflush\nget k\n' | ./lsm run > out.txt
```
