---
id: consumer-offsets
title: "Consumer offsets"
summary: "The broker from last lesson keeps no idea where a consumer has read to, which is why many consumers can share one log -- and why a consumer that restarts has forgotten its place. This lesson gives the broker a durable offset store: a consumer commits the offset it has processed up to, and on restart it asks for the committed offset and resumes from there instead of re-reading the whole log. You build the store in Rust, wire COMMIT and COMMITTED into the broker, and prove across containers that a fresh consumer picks up exactly where the last one stopped. The subtle part is what the committed number means and when you are allowed to write it."
minutes: 32
objectives:
  - "Explain why a stateless broker needs somewhere durable to record a consumer's progress"
  - "Define the committed offset as the next offset to read, not the last one read"
  - "Implement a durable per-group offset store that survives a restart"
  - "Wire COMMIT and COMMITTED into the broker and have a consumer resume from the committed offset"
  - "Say why offsets are themselves kept in a log and what commit timing has to do with delivery semantics"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 11: Stream Processing"
    url: https://dataintensive.net/
  - title: "Apache Kafka Documentation -- Offset management and __consumer_offsets"
    url: https://kafka.apache.org/documentation/#design
resources:
  - title: "Rust std -- std::fs::File and sync_all"
    url: https://doc.rust-lang.org/std/fs/struct.File.html
    kind: reference
  - title: "Kafka: The Definitive Guide, 2nd edition -- Consumers and offsets"
    url: https://www.oreilly.com/library/view/kafka-the-definitive/9781492043072/
    kind: book
---

The broker you built keeps no per-consumer state, and that was the point: the read position is a cursor
the consumer carries, so many consumers can read the same immutable log at their own pace with no
coordination. But a cursor a consumer holds in memory is a cursor a consumer loses when it restarts. A
process that was at offset 4,000 crashes and comes back knowing nothing, and if it simply starts from
zero it re-processes four thousand records -- which, if processing means "send an email" or "charge a
card", is four thousand mistakes.

So somewhere the consumer's progress has to be written down durably. It could write it locally, but then
every consumer manages its own durability and a consumer that moves to a new machine loses it. The
pattern that won is to store the progress **on the broker side**, keyed by a consumer **group** name, so
the progress outlives any particular consumer process and any particular machine. A consumer periodically
**commits** the offset it has gotten through; on startup it asks for the **committed** offset for its
group and resumes from there. The broker is still stateless about live connections -- it does not track
who is connected -- but it now durably remembers one number per group: how far that group has read.

## What the committed offset means

Here is the detail that causes more bugs than any other in this area, so pin it down before you write a
line of code: the committed offset is the offset of the **next** record to read, not the last one read.
If a consumer has processed records 0, 1 and 2, it commits **3**, because 3 is where it wants to resume.
Commit the last-read offset instead and every restart re-reads the last record -- an off-by-one that is
invisible until the record is not idempotent. Kafka defines it this way for exactly this reason, and we
follow it: `committed = the next offset to fetch`, defaulting to 0 for a group that has never committed.

```mermaid
sequenceDiagram
  participant C1 as consumer (run 1)
  participant B as broker + offset store
  participant C2 as consumer (run 2, after restart)
  C1->>B: COMMITTED g1
  B-->>C1: 0 (never committed -> start at 0)
  C1->>B: FETCH 0 3
  B-->>C1: 0,1,2 then END 5
  C1->>B: COMMIT g1 3
  Note over C1: processed 0..2, crashes
  C2->>B: COMMITTED g1
  B-->>C2: 3 (resume here, not 0)
  C2->>B: FETCH 3 10
  B-->>C2: 3,4 then END 5
  C2->>B: COMMIT g1 5
```

## The offset store

A tiny durable map from group name to a single number. One file per group, holding the committed
offset, truncated and rewritten on each commit and fsynced before the commit returns -- the same
log-first discipline as every other durable write in this course, because a commit the consumer believes
succeeded must survive a crash or the resume is a lie.

```rust
//! A durable per-group committed-offset store: one small file per group.

use std::fs::{self, File};
use std::io::{self, Write};
use std::path::{Path, PathBuf};

pub struct OffsetStore {
    dir: PathBuf,
}

impl OffsetStore {
    pub fn open(dir: &Path) -> io::Result<OffsetStore> {
        fs::create_dir_all(dir)?;
        Ok(OffsetStore { dir: dir.to_path_buf() })
    }

    fn path(&self, group: &str) -> PathBuf {
        self.dir.join(format!("offset-{group}"))
    }

    /// Record that `group` has committed `offset` (the next offset to read).
    /// The write is fsynced before it returns, so a committed offset is durable.
    pub fn commit(&mut self, group: &str, offset: u64) -> io::Result<()> {
        let mut f = File::create(self.path(group))?;
        write!(f, "{offset}")?;
        f.sync_all()?;
        Ok(())
    }

    /// The committed offset for `group`, or None if it has never committed.
    pub fn committed(&self, group: &str) -> io::Result<Option<u64>> {
        let p = self.path(group);
        if !p.exists() {
            return Ok(None);
        }
        Ok(fs::read_to_string(&p)?.trim().parse::<u64>().ok())
    }
}
```

Two honesties about this store. First, rewriting a file in place is not perfectly crash-atomic: a crash
during the `write` could leave a torn number. A production store writes to a temporary file and renames
it, which is atomic, or -- better and more in keeping with this part -- appends the commit to a log and
keeps the latest. Which is the second honesty: real brokers store offsets **in a log**. Kafka's
committed offsets live in an internal, log-compacted topic called `__consumer_offsets`, so offset commits
are just more records in a log, replicated and durable by the same machinery as everything else. Storing
the thing that tracks a log inside a log is a recurring, pleasing move, and our file-per-group store is
the idea with the production details filed off.

The broker gains two request types that delegate straight to the store, alongside the produce and fetch
from last lesson:

```rust
// inside serve_conn's match, with the broker holding { log, offsets }:
"COMMIT" => {
    let mut parts = rest.split_whitespace();
    let group = parts.next().unwrap_or("");
    let offset: u64 = parts.next().and_then(|s| s.parse().ok()).unwrap_or(0);
    broker.lock().unwrap().offsets.commit(group, offset)?;
    writeln!(writer, "OK")?;
}
"COMMITTED" => {
    let group = rest.trim();
    let c = broker.lock().unwrap().offsets.committed(group)?;
    // -1 means "never committed"; the consumer reads that as "start at 0"
    writeln!(writer, "{}", c.map(|v| v as i64).unwrap_or(-1))?;
}
```

A consumer run is then three steps: ask for the committed offset, fetch a batch from there, and -- after
it has actually processed the batch -- commit the offset after the last record. The `consume` client does
exactly that, and the order of "process, then commit" is the whole ballgame for delivery semantics, which
is why the consumer-groups part spent a lesson on it: commit after processing and a crash between the two
replays the batch (at-least-once); commit before processing and a crash loses it (at-most-once). We
commit after, so a crash costs a replay, not a loss.

## Prove the resume across containers

Build the broker with the offset store and run it with a client container, as last lesson. Produce five
records, then run a consumer for group `g1` that takes three. It reads 0, 1, 2 and commits 3.

```console runnable
$ mkdir -p ~/lab/logd/offsets/src && cd ~/lab/logd/offsets
$ cat > Cargo.toml <<'EOF'
[package]
name = "logd"
version = "0.1.0"
edition = "2021"

[[bin]]
name = "logd"
path = "src/main.rs"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
//! A segmented append-only log plus a durable per-group offset store.
use std::fs::{self, File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::path::{Path, PathBuf};

pub struct Log { dir: PathBuf, seg_size: u64, bases: Vec<u64>, next: u64, active: File, active_count: u64 }
fn seg_name(base: u64) -> String { format!("{base:020}.log") }
fn count_lines(path: &Path) -> io::Result<u64> {
    if !path.exists() { return Ok(0); }
    let mut n = 0u64;
    for line in BufReader::new(File::open(path)?).lines() { if !line?.is_empty() { n += 1; } }
    Ok(n)
}
impl Log {
    pub fn open(dir: &Path, seg_size: u64) -> io::Result<Log> {
        assert!(seg_size >= 1);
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
            self.bases.push(base); self.active_count = 0;
        }
        let offset = self.next;
        writeln!(self.active, "{offset}\t{payload}")?;
        self.active.sync_all()?;
        self.next += 1; self.active_count += 1;
        Ok(offset)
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
                if o >= offset { out.push((o, it.next().unwrap_or("").to_string())); if out.len() >= max { return Ok(out); } }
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
}

pub struct OffsetStore { dir: PathBuf }
impl OffsetStore {
    pub fn open(dir: &Path) -> io::Result<OffsetStore> {
        fs::create_dir_all(dir)?;
        Ok(OffsetStore { dir: dir.to_path_buf() })
    }
    fn path(&self, group: &str) -> PathBuf { self.dir.join(format!("offset-{group}")) }
    pub fn commit(&mut self, group: &str, offset: u64) -> io::Result<()> {
        let mut f = File::create(self.path(group))?;
        write!(f, "{offset}")?;
        f.sync_all()?;
        Ok(())
    }
    pub fn committed(&self, group: &str) -> io::Result<Option<u64>> {
        let p = self.path(group);
        if !p.exists() { return Ok(None); }
        Ok(fs::read_to_string(&p)?.trim().parse::<u64>().ok())
    }
}
EOF
$ cat > src/main.rs <<'EOF'
use logd::{Log, OffsetStore};
use std::io::{BufRead, BufReader, Write};
use std::net::{TcpListener, TcpStream, ToSocketAddrs};
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::Duration;

struct Broker { log: Log, offsets: OffsetStore }

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let cmd = args.get(1).map(String::as_str).unwrap_or("");
    let r = match cmd {
        "serve" => run_serve(
            &flag(&args, "--listen").unwrap_or_else(|| "0.0.0.0:9092".into()),
            Path::new(&flag(&args, "--dir").unwrap_or_else(|| "/data".into())),
            flag(&args, "--seg").and_then(|s| s.parse().ok()).unwrap_or(1024)),
        "produce" => client_produce(&args),
        "fetch" => client_fetch(&args),
        "consume" => client_consume(&args),
        "committed" => client_committed(&args),
        "offset" => client_offset(&args),
        _ => { eprintln!("usage: logd <serve|produce|fetch|consume|committed|offset> ..."); std::process::exit(2); }
    };
    if let Err(e) = r { eprintln!("logd: {e}"); std::process::exit(1); }
}
fn flag(args: &[String], name: &str) -> Option<String> {
    args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).cloned()
}
fn run_serve(addr: &str, dir: &Path, seg: u64) -> std::io::Result<()> {
    let log = Log::open(&dir.join("log"), seg)?;
    let offsets = OffsetStore::open(&dir.join("offsets"))?;
    let broker = Arc::new(Mutex::new(Broker { log, offsets }));
    let listener = TcpListener::bind(addr)?;
    eprintln!("broker on {addr}, dir {}", dir.display());
    for conn in listener.incoming() {
        if let Ok(conn) = conn { let b = Arc::clone(&broker); std::thread::spawn(move || { let _ = serve_conn(conn, b); }); }
    }
    Ok(())
}
fn serve_conn(stream: TcpStream, broker: Arc<Mutex<Broker>>) -> std::io::Result<()> {
    let mut reader = BufReader::new(stream.try_clone()?);
    let mut writer = stream;
    let mut line = String::new();
    if reader.read_line(&mut line)? == 0 { return Ok(()); }
    let line = line.trim_end();
    let (verb, rest) = match line.split_once(' ') { Some((v, r)) => (v, r), None => (line, "") };
    match verb {
        "PRODUCE" => { let offset = broker.lock().unwrap().log.append(rest)?; writeln!(writer, "OK {offset}")?; }
        "FETCH" => {
            let mut parts = rest.split_whitespace();
            let offset: u64 = parts.next().and_then(|s| s.parse().ok()).unwrap_or(0);
            let max: usize = parts.next().and_then(|s| s.parse().ok()).unwrap_or(1024);
            let g = broker.lock().unwrap();
            for (o, p) in g.log.read_from(offset, max)? { writeln!(writer, "{o}\t{p}")?; }
            writeln!(writer, "END {}", g.log.next_offset())?;
        }
        "COMMIT" => {
            let mut parts = rest.split_whitespace();
            let group = parts.next().unwrap_or("");
            let offset: u64 = parts.next().and_then(|s| s.parse().ok()).unwrap_or(0);
            broker.lock().unwrap().offsets.commit(group, offset)?;
            writeln!(writer, "OK")?;
        }
        "COMMITTED" => {
            let group = rest.trim();
            let c = broker.lock().unwrap().offsets.committed(group)?;
            writeln!(writer, "{}", c.map(|v| v as i64).unwrap_or(-1))?;
        }
        "OFFSET" => { writeln!(writer, "{}", broker.lock().unwrap().log.next_offset())?; }
        _ => { writeln!(writer, "ERR unknown")?; }
    }
    Ok(())
}
fn connect_timeout(addr: &str, d: Duration) -> std::io::Result<TcpStream> {
    let mut last = std::io::Error::new(std::io::ErrorKind::Other, "no address resolved");
    for sa in addr.to_socket_addrs()? { match TcpStream::connect_timeout(&sa, d) { Ok(s) => return Ok(s), Err(e) => last = e } }
    Err(last)
}
fn send(addr: &str, line: &str) -> std::io::Result<TcpStream> {
    let stream = connect_timeout(addr, Duration::from_secs(3))?;
    stream.set_read_timeout(Some(Duration::from_secs(3)))?;
    let mut writer = stream.try_clone()?;
    writeln!(writer, "{line}")?; writer.flush()?;
    Ok(stream)
}
fn request(addr: &str, line: &str) -> std::io::Result<String> {
    let stream = send(addr, line)?;
    let mut buf = String::new(); BufReader::new(stream).read_line(&mut buf)?;
    Ok(buf.trim_end().to_string())
}
fn client_produce(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let payload = args.get(3..).map(|s| s.join(" ")).unwrap_or_default();
    println!("{}", request(&addr, &format!("PRODUCE {payload}"))?); Ok(())
}
fn client_fetch(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let offset = args.get(3).cloned().unwrap_or_else(|| "0".into());
    let stream = send(&addr, &format!("FETCH {offset}"))?;
    for line in BufReader::new(stream).lines() { let line = line?; if line.starts_with("END ") { break; } println!("{line}"); }
    Ok(())
}
fn client_committed(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let group = args.get(3).cloned().unwrap_or_default();
    println!("{}", request(&addr, &format!("COMMITTED {group}"))?); Ok(())
}
fn client_offset(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    println!("{}", request(&addr, "OFFSET")?); Ok(())
}
fn client_consume(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let group = args.get(3).cloned().unwrap_or_default();
    let max: usize = args.get(4).and_then(|s| s.parse().ok()).unwrap_or(10);
    let committed: i64 = request(&addr, &format!("COMMITTED {group}"))?.parse().unwrap_or(-1);
    let start = if committed < 0 { 0 } else { committed as u64 };
    let stream = send(&addr, &format!("FETCH {start} {max}"))?;
    let mut last: Option<u64> = None;
    for line in BufReader::new(stream).lines() {
        let line = line?;
        if line.starts_with("END ") { break; }
        if let Some((o, _)) = line.split_once('\t') {
            if let Ok(n) = o.parse::<u64>() { last = Some(n); }
        }
        println!("{line}");
    }
    if let Some(l) = last {
        request(&addr, &format!("COMMIT {group} {}", l + 1))?;
    }
    Ok(())
}
EOF
$ docker network create logbus 2>/dev/null || true
4b6b61f5dd0789ccc725b1262e9b15340d3657537efa47652aec4153dd6d4786
$ docker run --rm -v "$PWD":/app -w /app rust:1-slim cargo build -q
$ docker rm -f broker logcli >/dev/null 2>&1 || true
$ docker run -d --name broker --network logbus -v "$PWD":/app -w /app rust:1-slim \
  ./target/debug/logd serve --listen 0.0.0.0:9092 --dir /data --seg 4
9f03ef1dcf6200483968d66cd81fd50c8152a313a1e20c38a21fd3afa7523386
$ docker run -d --name logcli --network logbus -v "$PWD":/app -w /app rust:1-slim tail -f /dev/null
ba41beef536458a7b78e8dda473624eef426fe47577af019d31d7cf2038c2ea4
$ wait-for "docker exec logcli ./target/debug/logd offset broker:9092" --timeout 90
$ for i in 0 1 2 3 4; do docker exec logcli ./target/debug/logd produce broker:9092 "event-$i" >/dev/null; done
```

First consumer run for group `g1`, taking three records. It reads 0, 1, 2 and commits 3:

```console runnable
$ docker exec logcli ./target/debug/logd consume broker:9092 g1 3
0	event-0
1	event-1
2	event-2
$ echo "committed now: $(docker exec logcli ./target/debug/logd committed broker:9092 g1)"
committed now: 3
```

Now a *second* consumer run -- a fresh process, as if the first had crashed and restarted. It asks for
the committed offset, gets 3, and resumes there, reading only 3 and 4 rather than re-reading from 0:

```console runnable
$ docker exec logcli ./target/debug/logd consume broker:9092 g1 10
3	event-3
4	event-4
$ echo "committed now: $(docker exec logcli ./target/debug/logd committed broker:9092 g1)"
committed now: 5
```

The second run did not touch 0, 1 or 2. The committed offset carried the group's progress across the
restart, which is the entire feature. Tear it down:

```console runnable
$ docker rm -f broker logcli
broker
logcli
$ docker network rm logbus
logbus
```

## Commit timing is delivery semantics

The resume works, and the one thing left to respect is *when* to commit. We commit after printing the
batch, which stands in for "after processing it". That order is a choice with consequences the delivery-
semantics lesson named: commit after you have processed, and a crash between processing and the commit
means the next run re-fetches the batch and processes it again -- at-least-once, a duplicate. Commit
before processing, and a crash after the commit but before the work means the batch is skipped forever --
at-most-once, a loss. There is no commit order that gives exactly-once by itself; you get effective
exactly-once by making the processing idempotent or transactional, which is the outbox-and-inbox story
from earlier in this part. For now, hold the rule: commit the next offset, and commit it after the work,
so the failure you risk is a replay you can dedupe rather than a loss you cannot recover.

```quiz
id: co-meaning
question: "A consumer has fully processed records 0, 1 and 2. What offset should it commit, and why?"
options:
  - text: "3, because the committed offset is the next offset to read, so resuming at the committed value replays nothing and skips nothing"
    correct: true
  - text: "2, because that is the last offset it actually read and processed"
    correct: false
  - text: "0, because committing marks where the group started"
    correct: false
  - text: "5, the log's next offset, because the consumer should jump to the head"
    correct: false
explain: "The committed offset is defined as the position to resume from, which is one past the last processed record. Processed 0, 1, 2 means resume at 3, so commit 3. Committing the last-read offset (2) makes every restart re-read record 2, an off-by-one that stays invisible until that record's processing is not idempotent. Committing the log head (5) would skip 3 and 4 entirely. Resume-from semantics is why Kafka, and this broker, store the next offset."
```

```quiz
id: co-where
question: "Why store the committed offset on the broker side, keyed by a consumer group, rather than in each consumer process?"
options:
  - text: "So the progress outlives any single consumer process and machine: a restarted or relocated consumer in the same group asks the broker and resumes, and the broker still tracks no live-connection state"
    correct: true
  - text: "Because the broker can process records faster than the consumer, so it should own the cursor"
    correct: false
  - text: "Because consumers are not allowed to write to local disk in a distributed system"
    correct: false
  - text: "Because storing it on the consumer would make fetch stateful, which the broker forbids"
    correct: false
explain: "The whole reason to persist progress is to survive the loss of the consumer that made it, so storing it inside that consumer defeats the purpose. Keying it by group on the broker side lets a replacement consumer -- a restart, a new machine, a different instance in the same group -- pick up exactly where the group left off. The broker is still stateless about who is connected right now; it just durably remembers one number per group, which is a very different and much smaller kind of state than tracking live readers."
```

```quiz
id: co-timing
question: "The consumer commits the offset after it has processed the batch rather than before. What does that choice buy, and what does it cost?"
options:
  - text: "It gives at-least-once: a crash between processing and committing replays the batch on the next run, so you may see a duplicate but never a loss"
    correct: true
  - text: "It gives exactly-once, because committing after processing guarantees each record is handled once"
    correct: false
  - text: "It gives at-most-once: committing late means the batch is skipped after a crash"
    correct: false
  - text: "Nothing: commit order has no effect as long as the offset is durable"
    correct: false
explain: "Commit-after-process means the durable record of progress lags the work, so a crash in the gap leaves the committed offset pointing at the start of a batch that was already processed, and the next run redoes it -- a duplicate, not a loss. Commit-before-process reverses the risk: a crash after the commit skips unprocessed records. Neither is exactly-once on its own; you reach effective exactly-once by making the processing idempotent or transactional. The safe default is commit-after, because a replay you can dedupe beats a loss you cannot recover."
```

## Practice

```task
id: xco-offset-store
title: "Make committed offsets durable"
goal: |
  The crate at `/home/learner/lab/logd/offsetkit` holds the segmented log and the `OffsetStore`. The
  log and the store's `open` and `path` are written. Two methods are stubbed with `todo!()`:
  `OffsetStore::commit` and `OffsetStore::committed`.

  Implement both so a group's progress survives a restart:

  - `commit(group, offset)` writes `offset` to the file for that group (truncating any previous value)
    and fsyncs it with `sync_all` before returning, so a committed offset is durable.
  - `committed(group)` returns `Ok(None)` if the group has never committed (no file), otherwise reads
    the file and returns `Ok(Some(offset))`.

  Remember the committed offset is the next offset to read. When you are done, `cargo test` must pass,
  including the test that commits, drops the store, reopens it from disk, and reads the value back.
folder: /home/learner/lab/logd/offsetkit
setup: |
  if [ ! -e /home/learner/lab/logd/offsetkit/Cargo.toml ]; then
    mkdir -p /home/learner/lab/logd/offsetkit/src
    cd /home/learner/lab/logd/offsetkit
    printf '[package]\nname = "logd"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! The durable per-group offset store (the log is elided for this task).
  use std::fs::{self, File};
  use std::io::{self, Write};
  use std::path::{Path, PathBuf};

  pub struct OffsetStore { dir: PathBuf }

  impl OffsetStore {
      pub fn open(dir: &Path) -> io::Result<OffsetStore> {
          fs::create_dir_all(dir)?;
          Ok(OffsetStore { dir: dir.to_path_buf() })
      }

      fn path(&self, group: &str) -> PathBuf { self.dir.join(format!("offset-{group}")) }

      pub fn commit(&mut self, group: &str, offset: u64) -> io::Result<()> {
          todo!("write offset to path(group), truncating, and fsync with sync_all before returning")
      }

      pub fn committed(&self, group: &str) -> io::Result<Option<u64>> {
          todo!("None if the file does not exist, else read it and parse the offset")
      }
  }
  RS
  fi
hints:
  - "`File::create(self.path(group))?` opens the file for writing and truncates it; then `write!(f, \"{offset}\")?` and `f.sync_all()?`."
  - "In `committed`, build the path, `if !p.exists() { return Ok(None); }`, then `fs::read_to_string(&p)?.trim().parse::<u64>().ok()` wrapped in `Ok(...)`."
  - "sync_all is the fsync that makes the commit durable; without it a crash can lose a commit the consumer believed succeeded."
checks:
  - name: "commit and committed survive a reopen"
    run: |
      sy-test /home/learner/lab/logd/offsetkit <<'RS'
      use logd::OffsetStore;
      use std::path::PathBuf;

      fn tmp(tag: &str) -> PathBuf {
          let t = std::time::SystemTime::now()
              .duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
          let p = std::env::temp_dir().join(format!("offtask_{tag}_{t}"));
          std::fs::create_dir_all(&p).unwrap();
          p
      }

      #[test]
      fn none_until_committed() {
          let dir = tmp("none");
          let store = OffsetStore::open(&dir).unwrap();
          assert_eq!(store.committed("g1").unwrap(), None);
      }

      #[test]
      fn durable_across_reopen() {
          let dir = tmp("dur");
          {
              let mut store = OffsetStore::open(&dir).unwrap();
              store.commit("g1", 3).unwrap();
              store.commit("g2", 42).unwrap();
              store.commit("g1", 5).unwrap(); // overwrites g1
          }
          let store = OffsetStore::open(&dir).unwrap();
          assert_eq!(store.committed("g1").unwrap(), Some(5));
          assert_eq!(store.committed("g2").unwrap(), Some(42));
          assert_eq!(store.committed("absent").unwrap(), None);
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stubs are gone and commit fsyncs"
    run: |
      cd /home/learner/lab/logd/offsetkit
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED
      elif grep -q 'sync_all' src/lib.rs; then echo WIRED
      else echo NO_FSYNC; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/logd/offsetkit
  cat > src/lib.rs <<'RS'
  //! The durable per-group offset store (the log is elided for this task).
  use std::fs::{self, File};
  use std::io::{self, Write};
  use std::path::{Path, PathBuf};

  pub struct OffsetStore { dir: PathBuf }

  impl OffsetStore {
      pub fn open(dir: &Path) -> io::Result<OffsetStore> {
          fs::create_dir_all(dir)?;
          Ok(OffsetStore { dir: dir.to_path_buf() })
      }

      fn path(&self, group: &str) -> PathBuf { self.dir.join(format!("offset-{group}")) }

      pub fn commit(&mut self, group: &str, offset: u64) -> io::Result<()> {
          let mut f = File::create(self.path(group))?;
          write!(f, "{offset}")?;
          f.sync_all()?;
          Ok(())
      }

      pub fn committed(&self, group: &str) -> io::Result<Option<u64>> {
          let p = self.path(group);
          if !p.exists() { return Ok(None); }
          Ok(fs::read_to_string(&p)?.trim().parse::<u64>().ok())
      }
  }
  RS
  cargo test -q
```

The log now remembers where each group has read to, durably, so a consumer that dies and comes back
resumes instead of starting over. One consumer per group is still the whole story, though -- the group is
just a name on an offset. The next lesson makes the group real: several consumers sharing the work of one
log by splitting its partitions between them, and rebalancing when a member joins or leaves.
