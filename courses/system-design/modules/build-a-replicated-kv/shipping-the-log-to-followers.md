---
id: shipping-the-log-to-followers
title: "Shipping the log to followers"
summary: "The log from the last lesson sits on one machine. This lesson puts a network between the leader and a second node and has the follower pull the log and replay it, so a second machine arrives at the leader's exact state. You build the networked node in Rust -- one binary that runs as a leader, a follower or a client -- run a real leader and follower as two processes, and watch the follower converge. The heart of it is one rule: a follower applies entries strictly in sequence-number order and advances a cursor, which makes catching up, re-pulling after a hiccup and staying read-only all fall out of the same small method."
minutes: 36
sandbox: { profile: linux, addons: [docker, docker-tools, rust, netsim], nodes: 1 }
objectives:
  - "Describe the pull model: a follower names its cursor and the leader returns the entries after it, in order"
  - "Stream the leader's log to a follower over a TCP connection and apply each entry in sequence-number order"
  - "Make the apply idempotent, so an overlapping re-pull neither double-applies nor moves the cursor backward"
  - "Prove a follower converges to the leader's exact state and that a follower refuses writes"
  - "Explain why ordered apply, not merely delivery, is what keeps the two copies identical"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Chapter 6)"
    url: https://dataintensive.net/
  - title: "Database Internals (Petrov) -- Part II: Distributed Systems"
    url: https://www.databass.dev/
resources:
  - title: "Rust std -- std::net::TcpStream"
    url: https://doc.rust-lang.org/std/net/struct.TcpStream.html
    kind: reference
  - title: "Rust std -- std::sync::Mutex"
    url: https://doc.rust-lang.org/std/sync/struct.Mutex.html
    kind: reference
---

The last lesson left you with a leader's log: durable, ordered, and addressable by a sequence number.
Nothing was replicated, because nothing shipped the log anywhere. This lesson adds the second node and
the network between them, and turns the log into actual replication.

There are two ways to move a log between nodes, and the choice colours everything after it. The leader
could **push**: every time it appends, it immediately sends the new entry to each follower. Or a
follower could **pull**: it periodically asks the leader "what have you got after sequence number N?"
and applies whatever comes back. We build the pull model, because it is the one that survives a
follower being slow or briefly gone without the leader having to track and retry per follower: the
follower owns its own cursor and simply asks again from where it was. PostgreSQL's physical streaming
is closer to a push with backpressure; Kafka consumers and many replicated stores pull. The mechanics
differ, the invariant does not: **a follower applies the leader's entries in sequence-number order and
remembers how far it got.**

```mermaid
sequenceDiagram
  participant C as client
  participant L as leader
  participant F as follower (cursor = 40)
  C->>L: PUT k=v
  L->>L: append (seq 41), fsync, apply
  L-->>C: OK 41
  loop every interval
    F->>L: SINCE 40
    L-->>F: entries 41..=43, END 43
    F->>F: apply 41, 42, 43 in order
    F->>F: cursor = 43
  end
  Note over F: a GET here now returns v;<br/>before the pull it returned the old value
```

## The invariant that does all the work

Read the follower's job in that diagram carefully, because three different things you might think of as
separate features are all the same line of code.

**Catching up** is applying the entries after your cursor. A follower that has been running since the
start and one that just joined differ only in the cursor they start from -- 40 versus 0 -- and both run
the identical loop. There is no special "initial sync" path; catching up from behind and keeping up at
the front are the same operation with a different starting number.

**Surviving a hiccup** is re-pulling. If a pull half-completes or the follower restarts, it asks again
from its last durable cursor. That might re-deliver an entry it already applied -- so the apply has to
be **idempotent**: applying entry 41 a second time must be a no-op, and the cursor must never move
backward. We get that for free by guarding every apply with "only if this entry's sequence number is
greater than my cursor." Delivery can repeat; application cannot.

**Staying read-only** is not even an extra rule. A follower's only way to change its state is to apply
an entry from the leader's log. It has no path that invents an entry of its own, so there is nothing to
forbid -- a write sent to a follower is simply refused, because a follower has no log to append to. The
read-only guarantee you proved by hand in the single-leader module here is structural: the follower
*cannot* originate a write, the same way a PostgreSQL standby in recovery cannot.

Order is the subtle part, and it is worth being pedantic. It is not enough that every entry eventually
arrives. They must be *applied* in sequence-number order, because the operations are not commutative:
`PUT alice=100` then `DEL alice` leaves `alice` gone, but apply them in the other order and `alice`
survives with 100. The log fixes the order once, at the leader; the follower's one responsibility is to
honour it. A system that delivered every entry but applied them as they happened to arrive would be a
system whose replicas quietly disagree.

## The node, in one binary

We build a single program, `kvrepl`, that is a leader, a follower or a one-shot client depending on its
first argument. The store logic -- the log from last lesson, plus the follower's `consume` -- lives in
`lib.rs`; the networking lives in `main.rs`. Here is the new piece in the library, the follower's
materialised state and the apply-in-order step:

```rust
/// A follower's materialised state: the map it serves reads from, and the
/// sequence number of the last entry it has applied.
#[derive(Default)]
pub struct Follower {
    pub map: BTreeMap<String, String>,
    pub offset: u64,
}

impl Follower {
    pub fn new() -> Follower {
        Follower { map: BTreeMap::new(), offset: 0 }
    }

    /// Apply a batch of entries pulled from the leader, in order. An entry is
    /// applied only when it is newer than what we already have, so a re-pull
    /// that overlaps is harmless (idempotent) and the offset only moves forward.
    pub fn consume(&mut self, entries: &[Entry]) {
        for e in entries {
            if e.seq > self.offset {
                apply(&mut self.map, &e.op);
                self.offset = e.seq;
            }
        }
    }

    pub fn get(&self, key: &str) -> Option<&str> {
        self.map.get(key).map(|s| s.as_str())
    }
}
```

That `if e.seq > self.offset` is the idempotency guard and the monotonic-cursor guarantee in one line.
The networking around it is a small line protocol over TCP, one request per connection: a follower
sends `SINCE <n>` and the leader replies with the encoded entries after `n` followed by `END <last>`;
clients send `PUT`, `DEL`, `GET` or `OFFSET`. The leader holds the log behind a mutex and serves each
connection on its own thread; the follower runs a background thread that pulls on an interval and a
listener that answers reads from its replica.

## Run a leader and a follower

Scaffold the whole crate -- the library and the networked binary -- then build it.

```console runnable
$ mkdir -p ~/lab/kvrepl/node/src && cd ~/lab/kvrepl/node
$ cat > Cargo.toml <<'EOF'
[package]
name = "kvrepl"
version = "0.1.0"
edition = "2021"

[[bin]]
name = "kvrepl"
path = "src/main.rs"

[dependencies]
EOF
$ cat > src/lib.rs <<'LIB'
//! A replicated key-value store: the replication log and the follower's
//! apply-in-order consume step. The networking lives in main.rs.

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

#[derive(Default)]
pub struct Follower {
    pub map: BTreeMap<String, String>,
    pub offset: u64,
}

impl Follower {
    pub fn new() -> Follower { Follower { map: BTreeMap::new(), offset: 0 } }

    pub fn consume(&mut self, entries: &[Entry]) {
        for e in entries {
            if e.seq > self.offset {
                apply(&mut self.map, &e.op);
                self.offset = e.seq;
            }
        }
    }

    pub fn get(&self, key: &str) -> Option<&str> {
        self.map.get(key).map(|s| s.as_str())
    }
}
LIB
$ cat > src/main.rs <<'MAIN'
//! The replicated key-value node: run it as a leader, a follower, or a
//! one-shot client (put/del/get/offset). The store logic is in lib.rs.

use kvrepl::{apply, encode_entry, parse_entry, Follower, Op, ReplLog};
use std::collections::BTreeMap;
use std::io::{BufRead, BufReader, Write};
use std::net::{TcpListener, TcpStream, ToSocketAddrs};
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::Duration;

struct Leader {
    log: ReplLog,
    map: BTreeMap<String, String>,
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let cmd = args.get(1).map(String::as_str).unwrap_or("");
    let r = match cmd {
        "leader" => run_leader(
            &flag(&args, "--listen").unwrap_or_else(|| "0.0.0.0:7000".into()),
            Path::new(&flag(&args, "--wal").unwrap_or_else(|| "/tmp/kvrepl.log".into())),
        ),
        "follower" => run_follower(
            &flag(&args, "--listen").unwrap_or_else(|| "0.0.0.0:7001".into()),
            &flag(&args, "--leader").unwrap_or_else(|| "127.0.0.1:7000".into()),
            flag(&args, "--interval").and_then(|s| s.parse().ok()).unwrap_or(200),
        ),
        "put" => client_put(&args),
        "del" => client_del(&args),
        "get" => client_get(&args),
        "offset" => client_offset(&args),
        _ => {
            eprintln!("usage: kvrepl <leader|follower|put|del|get|offset> ...");
            std::process::exit(2);
        }
    };
    if let Err(e) = r {
        eprintln!("kvrepl: {e}");
        std::process::exit(1);
    }
}

fn flag(args: &[String], name: &str) -> Option<String> {
    args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).cloned()
}

fn run_leader(addr: &str, wal: &Path) -> std::io::Result<()> {
    let log = ReplLog::open(wal)?;
    let mut map = BTreeMap::new();
    for e in log.entries_after(0) {
        apply(&mut map, &e.op);
    }
    let state = Arc::new(Mutex::new(Leader { log, map }));
    let listener = TcpListener::bind(addr)?;
    eprintln!("leader on {addr}, log {}", wal.display());
    for conn in listener.incoming() {
        if let Ok(conn) = conn {
            let state = Arc::clone(&state);
            std::thread::spawn(move || {
                let _ = serve_leader(conn, state);
            });
        }
    }
    Ok(())
}

fn serve_leader(stream: TcpStream, state: Arc<Mutex<Leader>>) -> std::io::Result<()> {
    let mut reader = BufReader::new(stream.try_clone()?);
    let mut writer = stream;
    let mut line = String::new();
    if reader.read_line(&mut line)? == 0 {
        return Ok(());
    }
    let line = line.trim_end();
    let mut parts = line.splitn(3, ' ');
    match parts.next().unwrap_or("") {
        "PUT" => {
            let k = parts.next().unwrap_or("").to_string();
            let v = parts.next().unwrap_or("").to_string();
            let mut g = state.lock().unwrap();
            let seq = g.log.append(Op::Put(k.clone(), v.clone()))?;
            apply(&mut g.map, &Op::Put(k, v));
            writeln!(writer, "OK {seq}")?;
        }
        "DEL" => {
            let k = parts.next().unwrap_or("").to_string();
            let mut g = state.lock().unwrap();
            let seq = g.log.append(Op::Delete(k.clone()))?;
            apply(&mut g.map, &Op::Delete(k));
            writeln!(writer, "OK {seq}")?;
        }
        "GET" => {
            let k = parts.next().unwrap_or("");
            let g = state.lock().unwrap();
            match g.map.get(k) {
                Some(v) => writeln!(writer, "VALUE {v}")?,
                None => writeln!(writer, "NONE")?,
            }
        }
        "OFFSET" => {
            let g = state.lock().unwrap();
            writeln!(writer, "{}", g.log.last_seq())?;
        }
        "SINCE" => {
            let after: u64 = parts.next().unwrap_or("0").trim().parse().unwrap_or(0);
            let g = state.lock().unwrap();
            for e in g.log.entries_after(after) {
                writeln!(writer, "{}", encode_entry(e.seq, &e.op))?;
            }
            writeln!(writer, "END {}", g.log.last_seq())?;
        }
        _ => {
            writeln!(writer, "ERR unknown")?;
        }
    }
    Ok(())
}

fn run_follower(addr: &str, leader: &str, interval_ms: u64) -> std::io::Result<()> {
    let state = Arc::new(Mutex::new(Follower::new()));
    {
        let state = Arc::clone(&state);
        let leader = leader.to_string();
        std::thread::spawn(move || loop {
            let _ = pull_once(&leader, &state);
            std::thread::sleep(Duration::from_millis(interval_ms));
        });
    }
    let listener = TcpListener::bind(addr)?;
    eprintln!("follower on {addr}, pulling {leader}");
    for conn in listener.incoming() {
        if let Ok(conn) = conn {
            let state = Arc::clone(&state);
            std::thread::spawn(move || {
                let _ = serve_follower(conn, state);
            });
        }
    }
    Ok(())
}

fn pull_once(leader: &str, state: &Arc<Mutex<Follower>>) -> std::io::Result<()> {
    let after = state.lock().unwrap().offset;
    let stream = connect_timeout(leader, Duration::from_millis(800))?;
    stream.set_read_timeout(Some(Duration::from_secs(2)))?;
    let mut writer = stream.try_clone()?;
    writeln!(writer, "SINCE {after}")?;
    writer.flush()?;
    let mut batch = Vec::new();
    for line in BufReader::new(stream).lines() {
        let line = line?;
        if line.starts_with("END ") {
            break;
        }
        if let Some(e) = parse_entry(&line) {
            batch.push(e);
        }
    }
    state.lock().unwrap().consume(&batch);
    Ok(())
}

fn serve_follower(stream: TcpStream, state: Arc<Mutex<Follower>>) -> std::io::Result<()> {
    let mut reader = BufReader::new(stream.try_clone()?);
    let mut writer = stream;
    let mut line = String::new();
    if reader.read_line(&mut line)? == 0 {
        return Ok(());
    }
    let line = line.trim_end();
    let mut parts = line.splitn(3, ' ');
    match parts.next().unwrap_or("") {
        "GET" => {
            let k = parts.next().unwrap_or("");
            let g = state.lock().unwrap();
            match g.get(k) {
                Some(v) => writeln!(writer, "VALUE {v}")?,
                None => writeln!(writer, "NONE")?,
            }
        }
        "OFFSET" => {
            writeln!(writer, "{}", state.lock().unwrap().offset)?;
        }
        "PUT" | "DEL" => {
            writeln!(writer, "ERR readonly")?;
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

fn request(addr: &str, line: &str) -> std::io::Result<String> {
    let stream = connect_timeout(addr, Duration::from_secs(3))?;
    stream.set_read_timeout(Some(Duration::from_secs(3)))?;
    let mut writer = stream.try_clone()?;
    writeln!(writer, "{line}")?;
    writer.flush()?;
    let mut buf = String::new();
    BufReader::new(stream).read_line(&mut buf)?;
    Ok(buf.trim_end().to_string())
}

fn client_put(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let key = args.get(3).cloned().unwrap_or_default();
    let value = args.get(4..).map(|s| s.join(" ")).unwrap_or_default();
    println!("{}", request(&addr, &format!("PUT {key} {value}"))?);
    Ok(())
}

fn client_del(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let key = args.get(3).cloned().unwrap_or_default();
    println!("{}", request(&addr, &format!("DEL {key}"))?);
    Ok(())
}

fn client_get(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    let key = args.get(3).cloned().unwrap_or_default();
    let r = request(&addr, &format!("GET {key}"))?;
    match r.strip_prefix("VALUE ") {
        Some(v) => println!("{v}"),
        None => println!(),
    }
    Ok(())
}

fn client_offset(args: &[String]) -> std::io::Result<()> {
    let addr = args.get(2).cloned().unwrap_or_default();
    println!("{}", request(&addr, "OFFSET")?);
    Ok(())
}
MAIN
$ cargo build -q
```

Start a leader and a follower as two background processes. The leader keeps its log in `/tmp`, the
follower pulls from it every 200 ms. Wait for each to be answering before you touch it -- the readiness
rule the whole course runs on -- rather than sleeping a guessed amount.

```console runnable
$ cd ~/lab/kvrepl/node
$ pkill -x kvrepl 2>/dev/null; rm -f /tmp/kv-leader.log; true
$ ./target/debug/kvrepl leader --listen 127.0.0.1:7000 --wal /tmp/kv-leader.log &
[1] 26181
leader on 127.0.0.1:7000, log /tmp/kv-leader.log
$ ./target/debug/kvrepl follower --listen 127.0.0.1:7001 --leader 127.0.0.1:7000 --interval 200 &
[2] 26191
follower on 127.0.0.1:7001, pulling 127.0.0.1:7000
$ wait-for "./target/debug/kvrepl offset 127.0.0.1:7000" --timeout 20
$ wait-for "./target/debug/kvrepl offset 127.0.0.1:7001" --timeout 20
```

Write to the leader. Each write comes back with the sequence number the log assigned it:

```console runnable
$ cd ~/lab/kvrepl/node
$ ./target/debug/kvrepl put 127.0.0.1:7000 alice 100
OK 1
$ ./target/debug/kvrepl put 127.0.0.1:7000 bob 50
OK 2
$ ./target/debug/kvrepl del 127.0.0.1:7000 alice
OK 3
$ ./target/debug/kvrepl put 127.0.0.1:7000 carol 7
OK 4
```

The follower has never been sent any of those writes directly -- it pulled them. Wait for its cursor to
reach the leader's, then read the keys back from the follower:

```console runnable
$ cd ~/lab/kvrepl/node
$ wait-for 'test "$(./target/debug/kvrepl offset 127.0.0.1:7001)" = "$(./target/debug/kvrepl offset 127.0.0.1:7000)"' --timeout 15
$ echo "follower offset: $(./target/debug/kvrepl offset 127.0.0.1:7001)"
follower offset: 4
$ echo "bob   -> $(./target/debug/kvrepl get 127.0.0.1:7001 bob)"
bob   -> 50
$ echo "carol -> $(./target/debug/kvrepl get 127.0.0.1:7001 carol)"
carol -> 7
$ echo "alice -> [$(./target/debug/kvrepl get 127.0.0.1:7001 alice)]"
alice -> []
```

The follower's offset reached 4, `bob` and `carol` read back, and `alice` is empty -- it was put at
seq 1 and deleted at seq 3, and the follower applied both in order, so the delete won on the follower
exactly as it did on the leader. Two machines, one state, and the only thing that crossed the network
was the log.

Now prove the read-only guarantee. A write sent to the follower is refused, because a follower has no
log to append to:

```console runnable
$ cd ~/lab/kvrepl/node
$ ./target/debug/kvrepl put 127.0.0.1:7001 mallory 999
ERR readonly
```

Tear the two processes down:

```console runnable
$ pkill -x kvrepl 2>/dev/null; true
[1]-  Terminated                 ./target/debug/kvrepl leader --listen 127.0.0.1:7000 --wal /tmp/kv-leader.log
[2]+  Terminated                 ./target/debug/kvrepl follower --listen 127.0.0.1:7001 --leader 127.0.0.1:7000 --interval 200
```

## Why this is enough, and what it ignores

This is a real, if small, single-leader replicated store, and it keeps its two copies identical for the
same reason PostgreSQL's streaming replication does: there is one ordered log and the follower replays
it faithfully. The design scales reads -- add more followers, each with its own cursor, each pulling the
same log -- and it does not scale writes, because every write still goes through the one leader's log.
Those are the single-leader trade-offs from the start of this part, now in code you wrote.

Three things it quietly ignores, each a later lesson. It ignores *when* the follower is behind: between
a leader write and the next pull, the follower serves the old value, which is replication lag, and the
next lesson makes you look straight at it. It ignores the follower *vanishing*: pull just fails and
retries, but if the follower is gone long enough the leader must keep the entries it still needs, which
is the last lesson's problem. And it ignores the leader vanishing, which is failover -- out of scope for
this module, but the module on failover built it earlier in this part. For now you have the thing those
problems are problems *about*: a log that ships, and a follower that replays it in order.

```quiz
id: sh-pull-model
question: "In the pull model this node uses, how does a follower get the writes it is missing?"
options:
  - text: "It periodically sends the leader its own cursor (SINCE N) and the leader returns the entries after N; the follower owns how far it has got"
    correct: true
  - text: "The leader pushes each new entry to every follower the instant it is appended, and tracks per-follower acknowledgements"
    correct: false
  - text: "The follower asks the leader for a full snapshot of the map on every interval"
    correct: false
  - text: "The leader broadcasts every write to the network and followers keep whatever they happen to receive"
    correct: false
explain: "In a pull model the follower drives: it tells the leader the last sequence number it applied and the leader replies with everything after it, in order. The follower owning its cursor is what makes a slow or briefly-absent follower cheap for the leader -- there is no per-follower retry state to keep, the follower just asks again from where it was. A push model (which PostgreSQL's streaming resembles) is also valid but puts the tracking on the leader. A full snapshot every interval would work and be absurdly wasteful; broadcasting and keeping whatever arrives would lose order and entries."
```

```quiz
id: sh-order-not-delivery
question: "A follower receives every entry the leader produced, but a bug applies them in arrival order rather than sequence-number order. For the log PUT alice=100 (seq 1), DEL alice (seq 3), what can go wrong?"
options:
  - text: "If DEL alice is applied before PUT alice=100, the follower ends with alice=100 while the leader has alice deleted -- the copies disagree even though every entry was delivered"
    correct: true
  - text: "Nothing: as long as every entry arrives, the final state is the same regardless of apply order"
    correct: false
  - text: "The follower will crash, because applying a delete before the matching put is an error"
    correct: false
  - text: "The leader will reject the follower for applying out of order"
    correct: false
explain: "The operations do not commute: put-then-delete leaves the key gone, delete-then-put leaves it present. Delivery of every entry is necessary but not sufficient; the replica is only identical to the leader if it applies the entries in the one order the leader's log fixed. This is why the follower's consume walks the batch in sequence-number order and advances a cursor, and why 'replication is log shipping' means shipping an *ordered* log, not just a bag of changes."
```

```quiz
id: sh-idempotent
question: "After a restart a follower re-requests SINCE 40 but had actually applied up to 42 before it crashed, so the leader re-delivers 41 and 42. Why does consume's `if e.seq > self.offset` matter here?"
options:
  - text: "It makes the apply idempotent: entries 41 and 42 are skipped because they are not newer than the cursor, so a re-delivered entry is never applied twice and the cursor never moves backward"
    correct: true
  - text: "It speeds up the loop by skipping entries, but applying them twice would be harmless anyway"
    correct: false
  - text: "It prevents the follower from ever pulling the same range twice"
    correct: false
  - text: "It is only a safety check for malformed entries from the leader"
    correct: false
explain: "Delivery can repeat -- a half-finished pull, a restart from a slightly stale durable cursor, a retry after a timeout -- so application must be idempotent. The guard applies an entry only when its sequence number is beyond the cursor, so a re-delivered 41 and 42 are no-ops and the cursor only ever advances. Applying twice is not always harmless (a second PUT is, but reasoning that way is fragile, and non-idempotent operations exist), so the store makes the cursor, not the caller, the authority on what has been applied."
```

```mistakes
- mistake: "Assuming that delivering every entry is enough for the replica to match the leader"
  fix: "The replica matches only if it applies the entries in sequence-number order, because the operations do not commute. Ship an ordered log and apply it in order; a system that delivers everything but applies it as it arrives has replicas that silently disagree."
- mistake: "Making the apply non-idempotent and relying on exactly-once delivery"
  fix: "Over a network there is no exactly-once delivery; a pull can half-complete or repeat after a restart. Guard each apply with 'only if newer than my cursor' so a re-delivered entry is a no-op and the cursor only moves forward. Let the cursor, not the sender, be the authority on what has been applied."
- mistake: "Letting a follower accept a write directly to spread write load"
  fix: "A follower has no log of its own to append to, so a write to it is refused. Single-leader replication scales reads, not writes -- every write goes to the one leader. If the follower could invent entries, the two copies would diverge, which is the whole thing the design prevents."
- mistake: "Reading the follower immediately after a leader write and expecting the new value"
  fix: "The follower pulls on an interval, so for a window after each write it still serves the old value -- that is replication lag. If a read must see a just-made write, read from the leader or wait for the follower's cursor to reach the write's sequence number. The next lesson measures that window."
```

## Practice

```task
id: xsh-apply-in-order
title: "Replay the log in order"
goal: |
  The crate at `/home/learner/lab/kvrepl/ship` is the networked node. The replication log, the leader,
  the networking and the client are all written. One method is stubbed with `todo!()`: the follower's
  `Follower::consume`.

  Implement it so a follower replays the leader's entries correctly:

  - Walk `entries` in order. Apply an entry (with `apply(&mut self.map, &e.op)`) only when its sequence
    number is greater than `self.offset`, and when you apply it, advance `self.offset` to that entry's
    sequence number.
  - The guard is what makes the apply idempotent: a re-pulled, overlapping batch must not apply an entry
    twice, and the offset must never move backward.

  When you are done, `cargo test` must pass, including the test that feeds an overlapping re-pull and a
  delete and checks the final state and offset.
folder: /home/learner/lab/kvrepl/ship
setup: |
  if [ ! -e /home/learner/lab/kvrepl/ship/Cargo.toml ]; then
    mkdir -p /home/learner/lab/kvrepl/ship/src
    cd /home/learner/lab/kvrepl/ship
    printf '[package]\nname = "kvrepl"\nversion = "0.1.0"\nedition = "2021"\n\n[[bin]]\nname = "kvrepl"\npath = "src/main.rs"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! A replicated key-value store: log + follower consume. Networking in main.rs.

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

  #[derive(Default)]
  pub struct Follower {
      pub map: BTreeMap<String, String>,
      pub offset: u64,
  }

  impl Follower {
      pub fn new() -> Follower { Follower { map: BTreeMap::new(), offset: 0 } }

      pub fn consume(&mut self, entries: &[Entry]) {
          todo!("apply each entry in order only if e.seq > self.offset, then set self.offset = e.seq")
      }

      pub fn get(&self, key: &str) -> Option<&str> {
          self.map.get(key).map(|s| s.as_str())
      }
  }
  RS
    cat > src/main.rs <<'RS'
  use kvrepl::{apply, encode_entry, parse_entry, Follower, Op, ReplLog};
  use std::collections::BTreeMap;
  use std::io::{BufRead, BufReader, Write};
  use std::net::{TcpListener, TcpStream, ToSocketAddrs};
  use std::path::Path;
  use std::sync::{Arc, Mutex};
  use std::time::Duration;

  struct Leader { log: ReplLog, map: BTreeMap<String, String> }

  fn main() {
      let args: Vec<String> = std::env::args().collect();
      let cmd = args.get(1).map(String::as_str).unwrap_or("");
      let r = match cmd {
          "leader" => run_leader(
              &flag(&args, "--listen").unwrap_or_else(|| "0.0.0.0:7000".into()),
              Path::new(&flag(&args, "--wal").unwrap_or_else(|| "/tmp/kvrepl.log".into()))),
          "follower" => run_follower(
              &flag(&args, "--listen").unwrap_or_else(|| "0.0.0.0:7001".into()),
              &flag(&args, "--leader").unwrap_or_else(|| "127.0.0.1:7000".into()),
              flag(&args, "--interval").and_then(|s| s.parse().ok()).unwrap_or(200)),
          "put" => client_put(&args),
          "del" => client_del(&args),
          "get" => client_get(&args),
          "offset" => client_offset(&args),
          _ => { eprintln!("usage: kvrepl <leader|follower|put|del|get|offset> ..."); std::process::exit(2); }
      };
      if let Err(e) = r { eprintln!("kvrepl: {e}"); std::process::exit(1); }
  }

  fn flag(args: &[String], name: &str) -> Option<String> {
      args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).cloned()
  }

  fn run_leader(addr: &str, wal: &Path) -> std::io::Result<()> {
      let log = ReplLog::open(wal)?;
      let mut map = BTreeMap::new();
      for e in log.entries_after(0) { apply(&mut map, &e.op); }
      let state = Arc::new(Mutex::new(Leader { log, map }));
      let listener = TcpListener::bind(addr)?;
      eprintln!("leader on {addr}, log {}", wal.display());
      for conn in listener.incoming() {
          if let Ok(conn) = conn {
              let state = Arc::clone(&state);
              std::thread::spawn(move || { let _ = serve_leader(conn, state); });
          }
      }
      Ok(())
  }

  fn serve_leader(stream: TcpStream, state: Arc<Mutex<Leader>>) -> std::io::Result<()> {
      let mut reader = BufReader::new(stream.try_clone()?);
      let mut writer = stream;
      let mut line = String::new();
      if reader.read_line(&mut line)? == 0 { return Ok(()); }
      let line = line.trim_end();
      let mut parts = line.splitn(3, ' ');
      match parts.next().unwrap_or("") {
          "PUT" => {
              let k = parts.next().unwrap_or("").to_string();
              let v = parts.next().unwrap_or("").to_string();
              let mut g = state.lock().unwrap();
              let seq = g.log.append(Op::Put(k.clone(), v.clone()))?;
              apply(&mut g.map, &Op::Put(k, v));
              writeln!(writer, "OK {seq}")?;
          }
          "DEL" => {
              let k = parts.next().unwrap_or("").to_string();
              let mut g = state.lock().unwrap();
              let seq = g.log.append(Op::Delete(k.clone()))?;
              apply(&mut g.map, &Op::Delete(k));
              writeln!(writer, "OK {seq}")?;
          }
          "GET" => {
              let k = parts.next().unwrap_or("");
              let g = state.lock().unwrap();
              match g.map.get(k) { Some(v) => writeln!(writer, "VALUE {v}")?, None => writeln!(writer, "NONE")? }
          }
          "OFFSET" => { let g = state.lock().unwrap(); writeln!(writer, "{}", g.log.last_seq())?; }
          "SINCE" => {
              let after: u64 = parts.next().unwrap_or("0").trim().parse().unwrap_or(0);
              let g = state.lock().unwrap();
              for e in g.log.entries_after(after) { writeln!(writer, "{}", encode_entry(e.seq, &e.op))?; }
              writeln!(writer, "END {}", g.log.last_seq())?;
          }
          _ => { writeln!(writer, "ERR unknown")?; }
      }
      Ok(())
  }

  fn run_follower(addr: &str, leader: &str, interval_ms: u64) -> std::io::Result<()> {
      let state = Arc::new(Mutex::new(Follower::new()));
      {
          let state = Arc::clone(&state);
          let leader = leader.to_string();
          std::thread::spawn(move || loop {
              let _ = pull_once(&leader, &state);
              std::thread::sleep(Duration::from_millis(interval_ms));
          });
      }
      let listener = TcpListener::bind(addr)?;
      eprintln!("follower on {addr}, pulling {leader}");
      for conn in listener.incoming() {
          if let Ok(conn) = conn {
              let state = Arc::clone(&state);
              std::thread::spawn(move || { let _ = serve_follower(conn, state); });
          }
      }
      Ok(())
  }

  fn pull_once(leader: &str, state: &Arc<Mutex<Follower>>) -> std::io::Result<()> {
      let after = state.lock().unwrap().offset;
      let stream = connect_timeout(leader, Duration::from_millis(800))?;
      stream.set_read_timeout(Some(Duration::from_secs(2)))?;
      let mut writer = stream.try_clone()?;
      writeln!(writer, "SINCE {after}")?;
      writer.flush()?;
      let mut batch = Vec::new();
      for line in BufReader::new(stream).lines() {
          let line = line?;
          if line.starts_with("END ") { break; }
          if let Some(e) = parse_entry(&line) { batch.push(e); }
      }
      state.lock().unwrap().consume(&batch);
      Ok(())
  }

  fn serve_follower(stream: TcpStream, state: Arc<Mutex<Follower>>) -> std::io::Result<()> {
      let mut reader = BufReader::new(stream.try_clone()?);
      let mut writer = stream;
      let mut line = String::new();
      if reader.read_line(&mut line)? == 0 { return Ok(()); }
      let line = line.trim_end();
      let mut parts = line.splitn(3, ' ');
      match parts.next().unwrap_or("") {
          "GET" => {
              let k = parts.next().unwrap_or("");
              let g = state.lock().unwrap();
              match g.get(k) { Some(v) => writeln!(writer, "VALUE {v}")?, None => writeln!(writer, "NONE")? }
          }
          "OFFSET" => { writeln!(writer, "{}", state.lock().unwrap().offset)?; }
          "PUT" | "DEL" => { writeln!(writer, "ERR readonly")?; }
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

  fn request(addr: &str, line: &str) -> std::io::Result<String> {
      let stream = connect_timeout(addr, Duration::from_secs(3))?;
      stream.set_read_timeout(Some(Duration::from_secs(3)))?;
      let mut writer = stream.try_clone()?;
      writeln!(writer, "{line}")?;
      writer.flush()?;
      let mut buf = String::new();
      BufReader::new(stream).read_line(&mut buf)?;
      Ok(buf.trim_end().to_string())
  }

  fn client_put(args: &[String]) -> std::io::Result<()> {
      let addr = args.get(2).cloned().unwrap_or_default();
      let key = args.get(3).cloned().unwrap_or_default();
      let value = args.get(4..).map(|s| s.join(" ")).unwrap_or_default();
      println!("{}", request(&addr, &format!("PUT {key} {value}"))?); Ok(())
  }
  fn client_del(args: &[String]) -> std::io::Result<()> {
      let addr = args.get(2).cloned().unwrap_or_default();
      let key = args.get(3).cloned().unwrap_or_default();
      println!("{}", request(&addr, &format!("DEL {key}"))?); Ok(())
  }
  fn client_get(args: &[String]) -> std::io::Result<()> {
      let addr = args.get(2).cloned().unwrap_or_default();
      let key = args.get(3).cloned().unwrap_or_default();
      let r = request(&addr, &format!("GET {key}"))?;
      match r.strip_prefix("VALUE ") { Some(v) => println!("{v}"), None => println!() }
      Ok(())
  }
  fn client_offset(args: &[String]) -> std::io::Result<()> {
      let addr = args.get(2).cloned().unwrap_or_default();
      println!("{}", request(&addr, "OFFSET")?); Ok(())
  }
  RS
  fi
hints:
  - "The whole body is a for loop: for e in entries { if e.seq > self.offset { apply(&mut self.map, &e.op); self.offset = e.seq; } }"
  - "apply is the free function in this crate: apply(&mut self.map, &e.op) mutates the follower's map."
  - "Advance the offset only inside the guard, so an entry that is not newer than the cursor leaves the offset untouched."
checks:
  - name: "consume applies in order and is idempotent under an overlapping re-pull"
    run: |
      sy-test /home/learner/lab/kvrepl/ship <<'RS'
      use kvrepl::{Entry, Follower, Op};

      fn put(seq: u64, k: &str, v: &str) -> Entry { Entry { seq, op: Op::Put(k.into(), v.into()) } }

      #[test]
      fn converges_in_order() {
          let mut f = Follower::new();
          f.consume(&[
              put(1, "alice", "100"),
              put(2, "bob", "50"),
              Entry { seq: 3, op: Op::Delete("alice".into()) },
              put(4, "carol", "7"),
          ]);
          assert_eq!(f.offset, 4);
          assert_eq!(f.get("bob"), Some("50"));
          assert_eq!(f.get("carol"), Some("7"));
          assert_eq!(f.get("alice"), None); // put then deleted, delete wins
      }

      #[test]
      fn idempotent_re_pull() {
          let mut f = Follower::new();
          f.consume(&[put(1, "a", "1"), put(2, "b", "2")]);
          assert_eq!(f.offset, 2);
          // an overlapping re-pull: 1 and 2 again, then 3
          f.consume(&[put(1, "a", "CHANGED"), put(2, "b", "CHANGED"), put(3, "c", "3")]);
          assert_eq!(f.offset, 3);
          assert_eq!(f.get("a"), Some("1")); // overlap ignored, not re-applied
          assert_eq!(f.get("b"), Some("2"));
          assert_eq!(f.get("c"), Some("3"));
          // a stale batch strictly behind the cursor changes nothing
          f.consume(&[put(1, "a", "STALE")]);
          assert_eq!(f.offset, 3);
          assert_eq!(f.get("a"), Some("1"));
      }
      RS
    expect: ok
    timeout: 180
  - name: "the consume stub is implemented with the cursor guard"
    run: |
      cd /home/learner/lab/kvrepl/ship
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED
      elif grep -q 'e.seq > self.offset' src/lib.rs; then echo WIRED
      else echo NO_GUARD; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/kvrepl/ship
  python3 - <<'PY'
  src = open("src/lib.rs").read()
  src = src.replace(
      '    pub fn consume(&mut self, entries: &[Entry]) {\n'
      '        todo!("apply each entry in order only if e.seq > self.offset, then set self.offset = e.seq")\n'
      '    }',
      '    pub fn consume(&mut self, entries: &[Entry]) {\n'
      '        for e in entries {\n'
      '            if e.seq > self.offset {\n'
      '                apply(&mut self.map, &e.op);\n'
      '                self.offset = e.seq;\n'
      '            }\n'
      '        }\n'
      '    }')
  open("src/lib.rs", "w").write(src)
  PY
  cargo test -q
```

You have a store that replicates: a leader with an ordered log, and a follower that pulls it and
replays it in order to the leader's exact state, read-only by construction. The next lesson stops
treating the lag between them as a nuisance to wait out and starts measuring it -- because a read served
from a follower is only as fresh as that follower's last pull.
