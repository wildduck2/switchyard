---
id: produce-and-fetch
title: "Produce and fetch"
summary: "A log on disk is a library; a log you can build a system around has a network in front of it. This lesson wraps the segmented log in a tiny broker that speaks a line protocol over TCP: a producer appends a record and gets its offset back, a consumer fetches records from an offset onward. You build the broker as a Rust binary, run it and its clients as separate containers on a Docker network, and produce from one container while fetching from another -- the real shape of a log, where the thing that writes and the thing that reads are different machines that only share the log."
minutes: 34
objectives:
  - "Wrap the segmented log in a broker that serves a line protocol over TCP"
  - "Implement produce (append, return the assigned offset) and fetch (records from an offset onward)"
  - "Run the broker and its clients as separate containers on a Docker network and reach the broker by name"
  - "Produce from one container and fetch the same records by offset from another"
  - "Explain why fetch is a cursor the consumer carries, not state the broker keeps per consumer"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 11: Stream Processing"
    url: https://dataintensive.net/
  - title: "Apache Kafka Documentation -- Producer and consumer APIs, the log"
    url: https://kafka.apache.org/documentation/#design
resources:
  - title: "Rust std -- std::net::TcpListener"
    url: https://doc.rust-lang.org/std/net/struct.TcpListener.html
    kind: reference
  - title: "Kafka: The Definitive Guide, 2nd edition -- Kafka producers and consumers"
    url: https://www.oreilly.com/library/view/kafka-the-definitive/9781492043072/
    kind: book
---

The last lesson built a log that lives on one disk and is driven by one process that holds the `Log`
in memory. That is useful and it is not a system. In a real deployment the thing that writes to the log
and the thing that reads from it are different programs on different machines, and the only thing they
share is the log. So the log needs a front door: a server that accepts a connection, takes an append or
a read request over the wire, and answers. That server is a **broker**, and this lesson builds the
smallest honest one.

Two operations carry the whole model, and their asymmetry is the interesting part.

**Produce** is an append. A producer sends a record, the broker appends it to the log, and the reply is
the offset the record was assigned. The producer does not choose the offset -- the log does, in the act
of appending -- and the offset coming back is a receipt: *your record is durably in the log at position
N*. That is the same `append` from last lesson, now reachable over a socket.

**Fetch** is a read from a position. A consumer sends an offset and the broker returns the records from
that offset onward. The consumer, not the broker, decides where to read from, which is the single
design choice that separates a log from a message queue. A queue hands each message out once and forgets
it; the log keeps every record and hands out whatever range you ask for, as many times as you ask, to
as many consumers as want it. The broker does not remember that you read offset 5. If you want to
continue from 6, *you* send 6 next time. The read position is a cursor the consumer carries, and the
broker is stateless about it.

```mermaid
sequenceDiagram
  participant P as producer (container)
  participant B as broker (container)
  participant C as consumer (container)
  P->>B: PRODUCE "order-1 placed"
  B->>B: append -> offset 0, fsync
  B-->>P: OK 0
  P->>B: PRODUCE "order-2 placed"
  B-->>P: OK 1
  C->>B: FETCH 0
  B-->>C: 0 order-1 placed / 1 order-2 placed / END 2
  Note over C: consumer now holds cursor 2;<br/>the broker kept no per-consumer state
```

## The broker, in one binary

One program, `logd`, that is the broker or a one-shot client depending on its first argument. The
`Log` from last lesson lives in `lib.rs` unchanged; the networking is in `main.rs`. The broker holds one
`Log` behind a mutex and serves each connection on its own thread, one request per connection. The line
protocol is deliberately tiny:

- `PRODUCE <payload>` -- append the payload, reply `OK <offset>`.
- `FETCH <offset> [max]` -- reply with up to `max` lines `offset<TAB>payload` from `<offset>` onward,
  then a final `END <next>` line giving the log's next offset.
- `OFFSET` -- reply with the log's next offset, so a consumer can see how far the log goes.

That `END <next>` line matters more than it looks: it tells the consumer both that the batch is over and
where the log currently ends, so a consumer that has caught up knows it, and a consumer that wants to
keep going knows the next offset to ask for. Here is the whole networked binary.

```rust
//! logd: a tiny log broker over TCP, plus one-shot produce/fetch/offset clients.
//! The segmented Log lives in lib.rs; this file is only the network front door.

use logd::Log;
use std::io::{BufRead, BufReader, Write};
use std::net::{TcpListener, TcpStream, ToSocketAddrs};
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::Duration;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let cmd = args.get(1).map(String::as_str).unwrap_or("");
    let r = match cmd {
        "serve" => run_serve(
            &flag(&args, "--listen").unwrap_or_else(|| "0.0.0.0:9092".into()),
            Path::new(&flag(&args, "--dir").unwrap_or_else(|| "/data".into())),
            flag(&args, "--seg").and_then(|s| s.parse().ok()).unwrap_or(1024),
        ),
        "produce" => client_produce(&args),
        "fetch" => client_fetch(&args),
        "offset" => client_offset(&args),
        _ => {
            eprintln!("usage: logd <serve|produce|fetch|offset> ...");
            std::process::exit(2);
        }
    };
    if let Err(e) = r {
        eprintln!("logd: {e}");
        std::process::exit(1);
    }
}

fn flag(args: &[String], name: &str) -> Option<String> {
    args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).cloned()
}

fn run_serve(addr: &str, dir: &Path, seg: u64) -> std::io::Result<()> {
    let log = Arc::new(Mutex::new(Log::open(dir, seg)?));
    let listener = TcpListener::bind(addr)?;
    eprintln!("broker on {addr}, dir {}, seg {seg}", dir.display());
    for conn in listener.incoming() {
        if let Ok(conn) = conn {
            let log = Arc::clone(&log);
            std::thread::spawn(move || {
                let _ = serve_conn(conn, log);
            });
        }
    }
    Ok(())
}

fn serve_conn(stream: TcpStream, log: Arc<Mutex<Log>>) -> std::io::Result<()> {
    let mut reader = BufReader::new(stream.try_clone()?);
    let mut writer = stream;
    let mut line = String::new();
    if reader.read_line(&mut line)? == 0 {
        return Ok(());
    }
    let line = line.trim_end();
    let (verb, rest) = match line.split_once(' ') {
        Some((v, r)) => (v, r),
        None => (line, ""),
    };
    match verb {
        "PRODUCE" => {
            let offset = log.lock().unwrap().append(rest)?;
            writeln!(writer, "OK {offset}")?;
        }
        "FETCH" => {
            let mut parts = rest.split_whitespace();
            let offset: u64 = parts.next().and_then(|s| s.parse().ok()).unwrap_or(0);
            let max: usize = parts.next().and_then(|s| s.parse().ok()).unwrap_or(1024);
            let g = log.lock().unwrap();
            for (o, payload) in g.read_from(offset, max)? {
                writeln!(writer, "{o}\t{payload}")?;
            }
            writeln!(writer, "END {}", g.next_offset())?;
        }
        "OFFSET" => {
            writeln!(writer, "{}", log.lock().unwrap().next_offset())?;
        }
        _ => {
            writeln!(writer, "ERR unknown")?;
        }
    }
    Ok(())
}

fn connect_timeout(addr: &str, d: Duration) -> std::io::Result<TcpStream> {
    let mut last = std::io::Error::new(std::io::ErrorKind::Other, "no address resolved");
    for sa in addr.to_socket_addrs()? {
        match TcpStream::connect_timeout(&sa, d) {
            Ok(s) => return Ok(s),
            Err(e) => last = e,
        }
    }
    Err(last)
}

fn send(addr: &str, line: &str) -> std::io::Result<TcpStream> {
    let stream = connect_timeout(addr, Duration::from_secs(3))?;
    stream.set_read_timeout(Some(Duration::from_secs(3)))?;
    let mut writer = stream.try_clone()?;
    writeln!(writer, "{line}")?;
    writer.flush()?;
    Ok(stream)
}

fn client_produce(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let payload = args.get(3..).map(|s| s.join(" ")).unwrap_or_default();
    let stream = send(&addr, &format!("PRODUCE {payload}"))?;
    let mut buf = String::new();
    BufReader::new(stream).read_line(&mut buf)?;
    print!("{buf}");
    Ok(())
}

fn client_fetch(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let offset = args.get(3).cloned().unwrap_or_else(|| "0".into());
    let stream = send(&addr, &format!("FETCH {offset}"))?;
    for line in BufReader::new(stream).lines() {
        let line = line?;
        if line.starts_with("END ") {
            break;
        }
        println!("{line}");
    }
    Ok(())
}

fn client_offset(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let stream = send(&addr, "OFFSET")?;
    let mut buf = String::new();
    BufReader::new(stream).read_line(&mut buf)?;
    print!("{buf}");
    Ok(())
}
```

## Run it across containers

To make "different machines that share the log" true rather than a figure of speech, run the broker and
the clients as separate containers on a Docker network and let them find each other by name. Build the
binary once inside a Rust container, then run the broker and a client container from that same image, so
the binary they run is the one the image's libraries match. A user-defined Docker network gives the
containers DNS, so a client reaches the broker as `broker:9092` without anyone writing down an IP.

```console runnable
$ mkdir -p ~/lab/logd/broker/src && cd ~/lab/logd/broker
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
//! A segmented append-only log. Records are lines `offset<TAB>payload`.
use std::fs::{self, File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::path::{Path, PathBuf};

pub struct Log {
    dir: PathBuf, seg_size: u64, bases: Vec<u64>, next: u64, active: File, active_count: u64,
}
fn seg_name(base: u64) -> String { format!("{base:020}.log") }
fn count_lines(path: &Path) -> io::Result<u64> {
    if !path.exists() { return Ok(0); }
    let mut n = 0u64;
    for line in BufReader::new(File::open(path)?).lines() { if !line?.is_empty() { n += 1; } }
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
            self.bases.push(base); self.active_count = 0;
        }
        let offset = self.next;
        writeln!(self.active, "{offset}\t{payload}")?;
        self.active.sync_all()?;
        self.next += 1; self.active_count += 1;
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
    pub fn len(&self) -> u64 { self.next }
    pub fn is_empty(&self) -> bool { self.next == 0 }
    pub fn segment_bases(&self) -> &[u64] { &self.bases }
    pub fn segment_count(&self) -> usize { self.bases.len() }
}
EOF
$ cat > src/main.rs <<'EOF'
use logd::Log;
use std::io::{BufRead, BufReader, Write};
use std::net::{TcpListener, TcpStream, ToSocketAddrs};
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::Duration;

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
        "offset" => client_offset(&args),
        _ => { eprintln!("usage: logd <serve|produce|fetch|offset> ..."); std::process::exit(2); }
    };
    if let Err(e) = r { eprintln!("logd: {e}"); std::process::exit(1); }
}
fn flag(args: &[String], name: &str) -> Option<String> {
    args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).cloned()
}
fn run_serve(addr: &str, dir: &Path, seg: u64) -> std::io::Result<()> {
    let log = Arc::new(Mutex::new(Log::open(dir, seg)?));
    let listener = TcpListener::bind(addr)?;
    eprintln!("broker on {addr}, dir {}, seg {seg}", dir.display());
    for conn in listener.incoming() {
        if let Ok(conn) = conn {
            let log = Arc::clone(&log);
            std::thread::spawn(move || { let _ = serve_conn(conn, log); });
        }
    }
    Ok(())
}
fn serve_conn(stream: TcpStream, log: Arc<Mutex<Log>>) -> std::io::Result<()> {
    let mut reader = BufReader::new(stream.try_clone()?);
    let mut writer = stream;
    let mut line = String::new();
    if reader.read_line(&mut line)? == 0 { return Ok(()); }
    let line = line.trim_end();
    let (verb, rest) = match line.split_once(' ') { Some((v, r)) => (v, r), None => (line, "") };
    match verb {
        "PRODUCE" => { let offset = log.lock().unwrap().append(rest)?; writeln!(writer, "OK {offset}")?; }
        "FETCH" => {
            let mut parts = rest.split_whitespace();
            let offset: u64 = parts.next().and_then(|s| s.parse().ok()).unwrap_or(0);
            let max: usize = parts.next().and_then(|s| s.parse().ok()).unwrap_or(1024);
            let g = log.lock().unwrap();
            for (o, payload) in g.read_from(offset, max)? { writeln!(writer, "{o}\t{payload}")?; }
            writeln!(writer, "END {}", g.next_offset())?;
        }
        "OFFSET" => { writeln!(writer, "{}", log.lock().unwrap().next_offset())?; }
        _ => { writeln!(writer, "ERR unknown")?; }
    }
    Ok(())
}
fn connect_timeout(addr: &str, d: Duration) -> std::io::Result<TcpStream> {
    let mut last = std::io::Error::new(std::io::ErrorKind::Other, "no address resolved");
    for sa in addr.to_socket_addrs()? {
        match TcpStream::connect_timeout(&sa, d) { Ok(s) => return Ok(s), Err(e) => last = e }
    }
    Err(last)
}
fn send(addr: &str, line: &str) -> std::io::Result<TcpStream> {
    let stream = connect_timeout(addr, Duration::from_secs(3))?;
    stream.set_read_timeout(Some(Duration::from_secs(3)))?;
    let mut writer = stream.try_clone()?;
    writeln!(writer, "{line}")?; writer.flush()?;
    Ok(stream)
}
fn client_produce(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let payload = args.get(3..).map(|s| s.join(" ")).unwrap_or_default();
    let stream = send(&addr, &format!("PRODUCE {payload}"))?;
    let mut buf = String::new(); BufReader::new(stream).read_line(&mut buf)?;
    print!("{buf}"); Ok(())
}
fn client_fetch(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let offset = args.get(3).cloned().unwrap_or_else(|| "0".into());
    let stream = send(&addr, &format!("FETCH {offset}"))?;
    for line in BufReader::new(stream).lines() {
        let line = line?;
        if line.starts_with("END ") { break; }
        println!("{line}");
    }
    Ok(())
}
fn client_offset(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let stream = send(&addr, "OFFSET")?;
    let mut buf = String::new(); BufReader::new(stream).read_line(&mut buf)?;
    print!("{buf}"); Ok(())
}
EOF
$ docker network create logbus 2>/dev/null || true
9f3cbcf81650587c55ca252e6cd737fc779228835be544052c5d55efeb74a864
$ docker run --rm -v "$PWD":/app -w /app rust:1-slim cargo build -q
```

Start the broker as one container and a client container as another, both on `logbus`. Wait for the
broker to answer -- the course's readiness rule -- rather than sleeping and hoping.

```console runnable
$ cd ~/lab/logd/broker
$ docker rm -f broker logcli >/dev/null 2>&1 || true
$ docker run -d --name broker --network logbus -v "$PWD":/app -w /app rust:1-slim \
  ./target/debug/logd serve --listen 0.0.0.0:9092 --dir /data --seg 4
09613ea550a2596c739568f2df5ac9f87f5ae21b74b835f0639d6c3a6c8bbf50
$ docker run -d --name logcli --network logbus -v "$PWD":/app -w /app rust:1-slim tail -f /dev/null
3aea6d128ea7224470b25bbc112a2ea6b90d8b1e51b3c0599831b9e458a14bd2
$ wait-for "docker exec logcli ./target/debug/logd offset broker:9092" --timeout 60
```

Produce four records from the client container. Each reply is the offset the broker assigned -- the
producer never picked it:

```console runnable
$ docker exec logcli ./target/debug/logd produce broker:9092 order-1 placed
OK 0
$ docker exec logcli ./target/debug/logd produce broker:9092 order-2 placed
OK 1
$ docker exec logcli ./target/debug/logd produce broker:9092 order-3 shipped
OK 2
$ docker exec logcli ./target/debug/logd produce broker:9092 order-4 shipped
OK 3
```

Now fetch from offset 0 -- all four, in order -- and from offset 2 -- only the last two. The consumer
decides where to read from, and the broker serves whatever range is asked for:

```console runnable
$ docker exec logcli ./target/debug/logd fetch broker:9092 0
0	order-1 placed
1	order-2 placed
2	order-3 shipped
3	order-4 shipped
$ echo "--- from offset 2 ---"
--- from offset 2 ---
$ docker exec logcli ./target/debug/logd fetch broker:9092 2
2	order-3 shipped
3	order-4 shipped
```

The records live in segment files on the broker, rolled at four per segment just like last lesson, and
you can see them from inside the broker container:

```console runnable
$ docker exec broker ls -1 /data
00000000000000000000.log
```

Fetching the same range again returns the same records -- the read did not consume anything. That is the
log's defining behaviour, and it is worth proving to yourself:

```console runnable
$ docker exec logcli ./target/debug/logd fetch broker:9092 0
0	order-1 placed
1	order-2 placed
2	order-3 shipped
3	order-4 shipped
```

Tear the containers and the network down:

```console runnable
$ docker rm -f broker logcli
broker
logcli
$ docker network rm logbus
logbus
```

## Why fetch keeps no per-consumer state

The broker answered every fetch without remembering who asked or what they had seen, and that is not a
shortcut -- it is the design. If the broker tracked a read position per consumer, it would need to know
every consumer, keep that state durable, and update it on every read, and the moment two consumers want
to read the same records at different speeds the single remembered position breaks. By making the read
position a number the consumer sends, the broker stays stateless about consumers: it serves ranges of an
immutable log, and any number of consumers can each be at a different offset, re-read the past, or skip
ahead, with no coordination. This is exactly why the earlier brokers-versus-the-log lesson could say a
log feeds many independent consumers while a queue hands each message out once -- the difference is
entirely in who holds the cursor.

That statelessness has a cost we have quietly deferred: if the consumer carries the cursor, then a
consumer that restarts has forgotten where it was. Somebody has to remember the committed position
across a restart, durably, or every restart re-reads the whole log. That is the next lesson -- consumer
offsets -- and the natural place to keep them turns out to be a log as well.

```quiz
id: pf-offset-source
question: "A producer sends PRODUCE and gets back OK 7. Where did the offset 7 come from?"
options:
  - text: "The log assigned it during the append -- it is the next offset in sequence, returned as a receipt that the record is durably at position 7"
    correct: true
  - text: "The producer chose 7 and the broker confirmed it was free"
    correct: false
  - text: "The broker picked a random unused number to avoid collisions between producers"
    correct: false
  - text: "7 is the number of consumers currently connected to that offset"
    correct: false
explain: "Offsets are assigned by the log in the act of appending, not chosen by the producer. Because the active segment knows the next offset, the append stamps it on the record, fsyncs, and returns it. The returned offset is a durable receipt: the record is in the log at position 7 and a crash cannot lose it. A producer choosing offsets would have to coordinate with every other producer to avoid collisions, which is exactly the coordination the single ordered log removes."
```

```quiz
id: pf-fetch-cursor
question: "Two consumers fetch from the same broker, one from offset 0 and one from offset 100, and neither read affects the other. Why does the broker not get confused about who has read what?"
options:
  - text: "The broker keeps no per-consumer read position; the offset to read from is a cursor each consumer sends on every fetch, so the broker just serves the requested range of an immutable log"
    correct: true
  - text: "The broker locks the log per consumer so their reads cannot interleave"
    correct: false
  - text: "Each consumer gets its own private copy of the log on connect"
    correct: false
  - text: "The broker deletes records once the slower consumer has read them"
    correct: false
explain: "The read position lives with the consumer, not the broker. A fetch names the offset to start from, and the broker returns that range from the immutable log without recording anything about the caller. That is what lets many consumers sit at different offsets, re-read the past, or skip ahead with no coordination, and it is the structural difference from a queue, where the broker hands each message out once and must track what has been delivered. The cost is that a restarted consumer has forgotten its cursor, which the next lesson addresses."
```

```quiz
id: pf-end-line
question: "The fetch reply ends with a line END <next>, giving the log's current next offset. What is that line for?"
options:
  - text: "It marks the end of the batch and tells the consumer where the log currently ends, so a caught-up consumer knows it is caught up and a continuing one knows the next offset to request"
    correct: true
  - text: "It tells the consumer how many other consumers are connected"
    correct: false
  - text: "It is the offset the consumer must commit back to the broker before reading again"
    correct: false
  - text: "It signals that the records before it should be deleted after reading"
    correct: false
explain: "Over a stream of lines the consumer needs an unambiguous end-of-batch marker, and END serves that; carrying the next offset in it is the useful extra. A consumer whose requested offset equals the next offset gets an empty batch and an END equal to what it asked for, so it knows it has reached the head of the log. A consumer that got records knows exactly where to resume. None of this commits or deletes anything -- fetch is a pure read, and remembering the position is the consumer's job."
```

## Practice

```task
id: xpf-serve-fetch
title: "Serve fetch over the network"
goal: |
  The crate at `/home/learner/lab/logd/kit` is the broker from this lesson. The segmented log, the
  PRODUCE and OFFSET handlers, and all the clients are written. One thing is stubbed with `todo!()`:
  the FETCH branch of `serve_conn`.

  Implement the FETCH handler so a consumer can read records by offset:

  - Parse the first whitespace token of `rest` as the start offset (default 0) and the optional second
    token as `max` (default 1024).
  - Lock the log, and for each `(offset, payload)` from `read_from(offset, max)` write a line
    `offset<TAB>payload` to the connection.
  - After the records, write a final line `END <next>` where `<next>` is the log's `next_offset()`.

  The setup builds the binary in a Rust container and starts a `broker` and a `logcli` container on a
  Docker network. When you are done, producing four records and fetching from offset 0 returns all
  four, and fetching from offset 2 returns only the last two.
folder: /home/learner/lab/logd/kit
setup: |
  docker network create logbus >/dev/null 2>&1 || true
  if [ ! -e /home/learner/lab/logd/kit/Cargo.toml ]; then
    mkdir -p /home/learner/lab/logd/kit/src
    cd /home/learner/lab/logd/kit
    printf '[package]\nname = "logd"\nversion = "0.1.0"\nedition = "2021"\n\n[[bin]]\nname = "logd"\npath = "src/main.rs"\n\n[dependencies]\n' > Cargo.toml
    cp /home/learner/lab/logd/broker/src/lib.rs src/lib.rs 2>/dev/null || true
    if [ ! -e src/lib.rs ]; then
      cat > src/lib.rs <<'RS'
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
  RS
    fi
    cat > src/main.rs <<'RS'
  use logd::Log;
  use std::io::{BufRead, BufReader, Write};
  use std::net::{TcpListener, TcpStream, ToSocketAddrs};
  use std::path::Path;
  use std::sync::{Arc, Mutex};
  use std::time::Duration;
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
          "offset" => client_offset(&args),
          _ => { eprintln!("usage: logd <serve|produce|fetch|offset> ..."); std::process::exit(2); }
      };
      if let Err(e) = r { eprintln!("logd: {e}"); std::process::exit(1); }
  }
  fn flag(args: &[String], name: &str) -> Option<String> {
      args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).cloned()
  }
  fn run_serve(addr: &str, dir: &Path, seg: u64) -> std::io::Result<()> {
      let log = Arc::new(Mutex::new(Log::open(dir, seg)?));
      let listener = TcpListener::bind(addr)?;
      eprintln!("broker on {addr}, dir {}, seg {seg}", dir.display());
      for conn in listener.incoming() {
          if let Ok(conn) = conn { let log = Arc::clone(&log); std::thread::spawn(move || { let _ = serve_conn(conn, log); }); }
      }
      Ok(())
  }
  fn serve_conn(stream: TcpStream, log: Arc<Mutex<Log>>) -> std::io::Result<()> {
      let mut reader = BufReader::new(stream.try_clone()?);
      let mut writer = stream;
      let mut line = String::new();
      if reader.read_line(&mut line)? == 0 { return Ok(()); }
      let line = line.trim_end();
      let (verb, rest) = match line.split_once(' ') { Some((v, r)) => (v, r), None => (line, "") };
      match verb {
          "PRODUCE" => { let offset = log.lock().unwrap().append(rest)?; writeln!(writer, "OK {offset}")?; }
          "FETCH" => {
              todo!("parse offset and max from rest, write each record line, then END <next_offset>")
          }
          "OFFSET" => { writeln!(writer, "{}", log.lock().unwrap().next_offset())?; }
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
  fn client_produce(args: &[String]) -> std::io::Result<()> {
      let addr = args.get(2).cloned().unwrap_or_default();
      let payload = args.get(3..).map(|s| s.join(" ")).unwrap_or_default();
      let stream = send(&addr, &format!("PRODUCE {payload}"))?;
      let mut buf = String::new(); BufReader::new(stream).read_line(&mut buf)?;
      print!("{buf}"); Ok(())
  }
  fn client_fetch(args: &[String]) -> std::io::Result<()> {
      let addr = args.get(2).cloned().unwrap_or_default();
      let offset = args.get(3).cloned().unwrap_or_else(|| "0".into());
      let stream = send(&addr, &format!("FETCH {offset}"))?;
      for line in BufReader::new(stream).lines() { let line = line?; if line.starts_with("END ") { break; } println!("{line}"); }
      Ok(())
  }
  fn client_offset(args: &[String]) -> std::io::Result<()> {
      let addr = args.get(2).cloned().unwrap_or_default();
      let stream = send(&addr, "OFFSET")?;
      let mut buf = String::new(); BufReader::new(stream).read_line(&mut buf)?;
      print!("{buf}"); Ok(())
  }
  RS
  fi
  cd /home/learner/lab/logd/kit
  docker rm -f broker logcli >/dev/null 2>&1 || true
  docker run --rm -v "$PWD":/app -w /app rust:1-slim cargo build -q
  docker run -d --name broker --network logbus -v "$PWD":/app -w /app rust:1-slim \
    ./target/debug/logd serve --listen 0.0.0.0:9092 --dir /data --seg 4 >/dev/null
  docker run -d --name logcli --network logbus -v "$PWD":/app -w /app rust:1-slim tail -f /dev/null >/dev/null
  wait-for "docker exec logcli ./target/debug/logd offset broker:9092" --timeout 90
  docker exec logcli ./target/debug/logd produce broker:9092 order-1 placed >/dev/null
  docker exec logcli ./target/debug/logd produce broker:9092 order-2 placed >/dev/null
  docker exec logcli ./target/debug/logd produce broker:9092 order-3 shipped >/dev/null
  docker exec logcli ./target/debug/logd produce broker:9092 order-4 shipped >/dev/null
hints:
  - "Split rest with `rest.split_whitespace()`; first token is the offset, second (optional) is max."
  - "Lock once: `let g = log.lock().unwrap();` then loop `for (o, p) in g.read_from(offset, max)? { writeln!(writer, \"{o}\\t{p}\")?; }`."
  - "After the loop, `writeln!(writer, \"END {}\", g.next_offset())?;` so the consumer sees the end marker and the log's head."
checks:
  - name: "fetch from offset 0 returns all four records in order"
    run: docker exec logcli ./target/debug/logd fetch broker:9092 0
    expect: |
      0	order-1 placed
      1	order-2 placed
      2	order-3 shipped
      3	order-4 shipped
    timeout: 30
  - name: "fetch from offset 2 returns only the last two"
    run: docker exec logcli ./target/debug/logd fetch broker:9092 2
    expect: |
      2	order-3 shipped
      3	order-4 shipped
    timeout: 30
  - name: "the FETCH stub is implemented"
    run: |
      cd /home/learner/lab/logd/kit
      if grep -q 'todo!' src/main.rs; then echo STILL_STUBBED
      elif grep -q 'END {}' src/main.rs; then echo WIRED
      else echo NO_END; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/logd/kit
  python3 - <<'PY'
  src = open("src/main.rs").read()
  src = src.replace(
      '        "FETCH" => {\n'
      '            todo!("parse offset and max from rest, write each record line, then END <next_offset>")\n'
      '        }',
      '        "FETCH" => {\n'
      '            let mut parts = rest.split_whitespace();\n'
      '            let offset: u64 = parts.next().and_then(|s| s.parse().ok()).unwrap_or(0);\n'
      '            let max: usize = parts.next().and_then(|s| s.parse().ok()).unwrap_or(1024);\n'
      '            let g = log.lock().unwrap();\n'
      '            for (o, payload) in g.read_from(offset, max)? { writeln!(writer, "{o}\\t{payload}")?; }\n'
      '            writeln!(writer, "END {}", g.next_offset())?;\n'
      '        }')
  open("src/main.rs", "w").write(src)
  PY
  docker rm -f broker logcli >/dev/null 2>&1 || true
  docker run --rm -v "$PWD":/app -w /app rust:1-slim cargo build -q
  docker run -d --name broker --network logbus -v "$PWD":/app -w /app rust:1-slim \
    ./target/debug/logd serve --listen 0.0.0.0:9092 --dir /data --seg 4 >/dev/null
  docker run -d --name logcli --network logbus -v "$PWD":/app -w /app rust:1-slim tail -f /dev/null >/dev/null
  wait-for "docker exec logcli ./target/debug/logd offset broker:9092" --timeout 90
  docker exec logcli ./target/debug/logd produce broker:9092 order-1 placed >/dev/null
  docker exec logcli ./target/debug/logd produce broker:9092 order-2 placed >/dev/null
  docker exec logcli ./target/debug/logd produce broker:9092 order-3 shipped >/dev/null
  docker exec logcli ./target/debug/logd produce broker:9092 order-4 shipped >/dev/null
```

You have a log with a network in front of it: produce appends and hands back an offset, fetch serves any
range of the immutable log to any consumer, and the broker remembers nothing about who read what. That
last property is the log's great strength and the reason the next problem exists -- a consumer that
restarts has forgotten its place. Making a consumer resume where it left off is the next lesson.
