---
id: surviving-a-follower-loss
title: "Surviving a follower loss"
summary: "A follower that stays perfectly in step is the easy case. The real world cuts the follower off from the leader -- a partition, a crash, a maintenance window -- and the follower falls arbitrarily far behind while the leader keeps taking writes. This lesson puts the leader and a follower in real containers on a network you can sever, uses netsim to partition the follower from the leader, writes to the leader while the follower is cut off, then heals the partition and proves the follower catches up from the log with nothing lost. The thing that makes catch-up possible -- the leader retaining the entries the absent follower still needs -- is the last idea the module leaves you with, and the one that can itself go wrong."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, rust, netsim], nodes: 1 }
objectives:
  - "Run the leader and a follower as containers on a network you can cut, and say why a static binary makes that portable"
  - "Partition a follower from the leader with netsim and show its cursor stops while the leader's keeps climbing"
  - "Capture that the follower fell behind during the partition and that the leader kept taking writes"
  - "Heal the partition and prove the follower catches up from the log with nothing lost"
  - "Explain what a leader must retain for an absent follower, and how that retention can itself fail"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Chapter 6) and The Trouble with Distributed Systems (Chapter 8)"
    url: https://dataintensive.net/
  - title: "Jepsen -- analyses of partition behaviour in distributed databases"
    url: https://jepsen.io/analyses
    kind: article
resources:
  - title: "PostgreSQL -- Replication Slots"
    url: https://www.postgresql.org/docs/17/warm-standby.html
    kind: reference
  - title: "Rust -- the x86_64-unknown-linux-musl target (static linking)"
    url: https://doc.rust-lang.org/rustc/platform-support.html
    kind: reference
---

So far the leader and follower have been two processes on one machine with a reliable loopback between
them. That let you build the mechanism, but it hid the problem this whole part exists for: the network
between replicas is not reliable. A follower can be cut off by a partition, killed for a deploy, or
simply fall behind under load, and when it does the leader does not stop -- it keeps taking writes. The
question that decides whether single-leader replication is usable is what happens when that follower
comes back. This lesson answers it: the follower catches up from the log, from exactly where it left
off, and loses nothing.

To cut the network we need the nodes to *be* on a real network, not loopback, so this lesson runs the
leader and follower as containers on a bridge network -- the cluster model from Part 0 -- and uses
`netsim` to sever the link between them. The store is the same `kvrepl` you have been building; the only
new trick is how it gets into a container. The sandbox has the Rust toolchain but the containers do
not, so we compile the node **statically** against musl, which produces a single self-contained
executable with no shared-library dependencies, and copy that one file into each container. A static
binary runs on any Linux of the same architecture -- including the minimal `netshoot` image we partition
with -- which is exactly why static linking is the standard way to ship a Rust service into a container.

```mermaid
stateDiagram-v2
  [*] --> InSync: follower caught up (offset = leader)
  InSync --> Partitioned: netsim partition f1 leader
  Partitioned --> Partitioned: leader takes writes;<br/>follower's pulls fail, offset frozen
  Partitioned --> CatchingUp: netsim heal f1 leader
  CatchingUp --> InSync: follower pulls everything<br/>it missed, from its old cursor
  note right of Partitioned
    leader last_seq climbs,
    follower offset stuck.
    lag = the writes it missed.
  end note
```

## Build the node as a container-ready binary

Scaffold and build the node, statically linked. `cargo build --release --target <arch>-unknown-linux-musl`
produces the self-contained executable; `$(uname -m)` picks the right architecture for this machine.

```console runnable
$ mkdir -p ~/lab/kvrepl/survive/src && cd ~/lab/kvrepl/survive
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
use std::collections::BTreeMap;
use std::fs::{File, OpenOptions};
use std::io::{self, BufRead, BufReader, Write};
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, PartialEq)]
pub enum Op { Put(String, String), Delete(String) }

#[derive(Clone, Debug, PartialEq)]
pub struct Entry { pub seq: u64, pub op: Op }

pub struct ReplLog { entries: Vec<Entry>, file: File, path: PathBuf }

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
    pub fn last_seq(&self) -> u64 { self.entries.last().map(|e| e.seq).unwrap_or(0) }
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
pub struct Follower { pub map: BTreeMap<String, String>, pub offset: u64 }

impl Follower {
    pub fn new() -> Follower { Follower { map: BTreeMap::new(), offset: 0 } }
    pub fn consume(&mut self, entries: &[Entry]) {
        for e in entries {
            if e.seq > self.offset { apply(&mut self.map, &e.op); self.offset = e.seq; }
        }
    }
    pub fn get(&self, key: &str) -> Option<&str> { self.map.get(key).map(|s| s.as_str()) }
}
LIB
$ cat > src/main.rs <<'MAIN'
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
MAIN
$ TARGET="$(uname -m)-unknown-linux-musl"
$ cargo build --release --target "$TARGET" -q
$ ls -la "target/$TARGET/release/kvrepl"
-rwxr-xr-x 2 learner learner 746808 Nov 14 19:18 target/aarch64-unknown-linux-musl/release/kvrepl
```

Put the leader and one follower on a bridge network of their own, as `netshoot` containers launched
with `--cap-add NET_ADMIN` so `netsim` can shape their link. Copy the static binary into each, then
start the leader and the follower inside them.

```console runnable
$ cd ~/lab/kvrepl/survive
$ BIN="target/$(uname -m)-unknown-linux-musl/release/kvrepl"
$ docker rm -f leader f1 >/dev/null 2>&1; docker network rm kvnet >/dev/null 2>&1; true
$ docker network create kvnet
a1437ecd84cf4c81329dfa14318c1e63bea9ebc6bf7642ca09a0ff5bd7853a63
$ docker run -d --name leader --network kvnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
0159336e41328af68d8d8f7ad21392e41d3ae6363dc2f29f09f285fd0898fc22
$ docker run -d --name f1 --network kvnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
de7f7c559b7877f0a1d3f5606f88eea8643c948ef01e07acf7d8e5c7e5efb1e6
$ docker cp "$BIN" leader:/usr/local/bin/kvrepl
Successfully copied 747kB (transferred 749kB) to leader:/usr/local/bin/kvrepl
$ docker cp "$BIN" f1:/usr/local/bin/kvrepl
Successfully copied 747kB (transferred 749kB) to f1:/usr/local/bin/kvrepl
$ docker exec -d leader kvrepl leader --listen 0.0.0.0:7000 --wal /tmp/leader.log
$ docker exec -d f1 kvrepl follower --listen 0.0.0.0:7001 --leader leader:7000 --interval 300
$ wait-for "docker exec leader kvrepl offset 127.0.0.1:7000" --timeout 40
$ wait-for "docker exec f1 kvrepl offset 127.0.0.1:7001" --timeout 40
```

Seed one write and confirm the follower is in sync -- this is the `InSync` state before anything goes
wrong:

```console runnable
$ docker exec leader kvrepl put 127.0.0.1:7000 a 1
OK 1
$ wait-for 'test "$(docker exec f1 kvrepl offset 127.0.0.1:7001)" = "$(docker exec leader kvrepl offset 127.0.0.1:7000)"' --timeout 15
$ echo "follower a = $(docker exec f1 kvrepl get 127.0.0.1:7001 a)"
follower a = 1
```

## Cut the follower off

Now sever the link between `f1` and `leader`. `netsim partition` installs a drop rule in both
containers, so every packet between them is dropped in both directions -- the follower's pulls now fail,
and it cannot advance.

```console runnable
$ netsim partition f1 leader
netsim: partitioned f1<->leader
```

Keep writing to the leader while the follower is cut off. The leader does not care that a follower is
gone -- it appends and acknowledges as normal, and its sequence number climbs:

```console runnable
$ : > /tmp/evidence.jsonl
$ docker exec leader kvrepl put 127.0.0.1:7000 b 2
OK 2
$ docker exec leader kvrepl put 127.0.0.1:7000 c 3
OK 3
$ LF=$(docker exec leader kvrepl offset 127.0.0.1:7000)
$ FF=$(docker exec f1 kvrepl offset 127.0.0.1:7001)
$ echo "leader last_seq=$LF  follower offset=$FF  behind by $((LF - FF)) writes"
leader last_seq=3  follower offset=1  behind by 2 writes
$ echo "follower GET b during partition: [$(docker exec f1 kvrepl get 127.0.0.1:7001 b)]"
follower GET b during partition: []
$ [ "$FF" -lt "$LF" ] && cap during_partition behind=1 || cap during_partition behind=0
```

The leader is at sequence number 3, the follower is frozen at 1, and a read of `b` from the follower is
empty -- it never received the writes made during the partition. This is a follower that has fallen
behind and cannot catch up while the cut is in place. Crucially, the leader lost nothing: every write
is in its log, waiting.

## Heal, and watch it catch up

Heal the link. The follower's next pull succeeds, it asks `SINCE 1`, and the leader hands back entries 2
and 3 -- the writes it missed -- which it applies in order. Poll for its cursor to reach the leader's;
do not sleep and guess.

```console runnable
$ netsim heal f1 leader
netsim: healed f1<->leader
$ wait-for 'test "$(docker exec f1 kvrepl offset 127.0.0.1:7001)" = "$(docker exec leader kvrepl offset 127.0.0.1:7000)"' --timeout 20
$ echo "follower offset now $(docker exec f1 kvrepl offset 127.0.0.1:7001)"
follower offset now 3
$ echo "b = $(docker exec f1 kvrepl get 127.0.0.1:7001 b)"
b = 2
$ echo "c = $(docker exec f1 kvrepl get 127.0.0.1:7001 c)"
c = 3
$ cap recovered caught_up=true
$ cat /tmp/evidence.jsonl
{"t":1794683893250,"event":"during_partition","behind":1}
{"t":1794683896511,"event":"recovered","caught_up":"true"}
```

The follower is back at the leader's sequence number, and `b` and `c` -- the writes made while it was
cut off -- are there. Nothing was lost, and the follower did not need a full rebuild: it resumed from
its own cursor and pulled exactly the entries it had missed. That resume-from-the-cursor property, which
you built back in the first lesson, is what makes a transient follower loss a non-event rather than a
disaster.

Tear it down.

```console runnable
$ docker rm -f leader f1
leader
f1
$ docker network rm kvnet
kvnet
$ netsim reset 2>/dev/null; true
netsim: reset
```

## What has to be true for catch-up to work

The follower recovered because the leader still had entries 2 and 3 when it asked. In this store that is
free: the log is an ever-growing `Vec`, so the leader never forgets anything. A real leader cannot do
that -- a log that only grows fills the disk -- so it bounds the log, discarding old entries once every
follower has them. And there is the trap. If a follower is gone *longer* than the leader keeps its
entries, the leader discards entries the follower still needs, and when the follower returns it asks for
a sequence number the leader no longer has. Now catch-up is impossible, and the follower needs a full
resync from a fresh snapshot -- the `pg_basebackup` path from the start of this part, done all over
again.

This is exactly what the **replication slot** in the single-leader module is for: it is the leader's
record of how far each follower has got, and its promise not to discard any entry a follower still
needs. The promise has a cost that is itself a failure mode -- a follower that leaves and never comes
back pins the log forever, so the leader's disk fills with entries kept for a ghost. That is why
production systems put a bound on slot retention and will, past some limit, drop a too-far-behind
follower on purpose and force it to resync, choosing a cheap full rebuild over an unbounded log. The
trade is the same one this whole part keeps returning to: how far behind is a follower allowed to get
before you stop treating it as a follower at all.

```quiz
id: sl-static-binary
question: "Why is the node compiled as a static (musl) binary before being copied into the containers?"
options:
  - text: "A statically linked binary has no shared-library dependencies, so the single file runs on any Linux of the same architecture -- including the minimal container image -- without a toolchain or libraries inside the container"
    correct: true
  - text: "Static linking makes the binary run faster, which matters for replication"
    correct: false
  - text: "The containers cannot run 64-bit binaries unless they are static"
    correct: false
  - text: "netsim only works on statically linked programs"
    correct: false
explain: "The sandbox has the Rust toolchain; the containers are a minimal image that does not. A dynamically linked binary would need the right shared libraries present inside the container, which they are not. A static musl build bundles everything into one self-contained executable, so copying that single file into any Linux container of the same CPU architecture is enough to run it. This is the standard way to ship a Rust service into a small container image, and it is unrelated to speed, word size, or netsim."
```

```quiz
id: sl-partition-behaviour
question: "While netsim has partitioned f1 from the leader and clients keep writing to the leader, what happens to the leader's sequence number and the follower's offset?"
options:
  - text: "The leader's sequence number keeps climbing as it appends and acknowledges writes; the follower's offset is frozen, because its pulls fail, and the gap between them is the writes it is missing"
    correct: true
  - text: "The leader stops accepting writes until the follower is reachable again, so both stay equal"
    correct: false
  - text: "The follower keeps serving and advancing from a cached copy of the leader's log"
    correct: false
  - text: "Both the leader and the follower freeze, because a partition halts the whole cluster"
    correct: false
explain: "A single leader does not wait for an asynchronous follower -- it appends each write to its log, fsyncs, acknowledges, and its sequence number rises. The partitioned follower's pulls fail (its connection to the leader is dropped), so its offset does not move. The difference between the two is precisely the set of writes the follower has missed and will have to pull once the link is restored. Nothing halts the leader; the cost of the partition is borne entirely as follower lag, not as lost availability for writes."
```

```quiz
id: sl-catch-up
question: "The partition heals and the follower, whose offset is 1, pulls again. How does it recover, and what had to be true for recovery to be possible?"
options:
  - text: "It asks SINCE 1, the leader returns entries 2 and 3 (the ones it missed), and it applies them in order; this works only because the leader still had those entries -- it had not discarded them"
    correct: true
  - text: "It discards its state and copies the leader's whole map over the network from scratch"
    correct: false
  - text: "The leader re-sends every entry from the beginning and the follower replays all of them"
    correct: false
  - text: "It cannot recover without a human promoting it and resetting its cursor"
    correct: false
explain: "Recovery is just the normal pull loop resuming from the follower's durable cursor: it names the last sequence number it applied, the leader returns everything after it, and the follower applies those in order -- no full rebuild, no replay from zero. The one precondition is retention: the leader must still hold the entries after the follower's cursor. If the leader had bounded its log and discarded entries 2 and 3 because it thought every follower had them, the returning follower would ask for a sequence number that no longer exists and would need a full resync instead. That retention promise is what a replication slot tracks."
```

```mistakes
- mistake: "Expecting a leader to stop taking writes when a follower is partitioned away"
  fix: "An asynchronous single leader does not wait for followers -- it keeps appending and acknowledging, and its sequence number climbs. The cost of the partition is the follower's growing lag, not write availability. If you need the leader to wait for a follower, that is synchronous replication, which trades write availability for freshness."
- mistake: "Rebuilding a returning follower from scratch when it was only briefly gone"
  fix: "A follower resumes from its durable cursor and pulls only the entries it missed, which is far cheaper than a full snapshot. Rebuild from a snapshot only when the leader has discarded entries the follower needs -- when the follower was gone longer than the log's retention."
- mistake: "Assuming an ever-growing log, so catch-up always works"
  fix: "A real leader bounds its log or the disk fills. Bounding means it can discard entries an absent follower still needs, after which that follower cannot catch up and must resync. Track how far each follower has got (a replication slot) and keep entries until the slowest follower has them -- within a retention limit, past which you drop the follower deliberately."
- mistake: "Letting a replication slot pin the log forever for a follower that never returns"
  fix: "A slot that holds entries for an absent follower keeps the leader's log from being reclaimed, and the disk fills with entries kept for a ghost. Bound slot retention: past some lag or age, drop the dead follower and let a future one resync from a fresh snapshot, trading a cheap rebuild for a bounded log."
```

## Practice

```task
id: xsl-partition-and-recover
title: "Cut it off, heal it, prove it caught up"
goal: |
  The setup has built the static `kvrepl` binary, created a bridge network `kvnet`, started a `leader`
  and a follower `f1` as netshoot containers (both with NET_ADMIN), seeded the leader with `a 1`, and
  waited for `f1` to be in sync. It truncated `/tmp/evidence.jsonl`. Inside the containers, the leader
  listens on `0.0.0.0:7000` and the follower on `0.0.0.0:7001`; run the binary with
  `docker exec <container> kvrepl ...`.

  Reproduce a follower loss and prove it recovers.

  1. Partition `f1` from the `leader` with `netsim partition f1 leader`.
  2. While the partition is up, write `b 2` and `c 3` to the leader. Read the leader's offset and the
     follower's offset; the follower is now behind. Capture the event `during_partition` with
     `behind=1` when the follower's offset is less than the leader's (and `behind=0` otherwise).
  3. Heal the link with `netsim heal f1 leader`, then wait -- poll, do not sleep -- for the follower's
     offset to reach the leader's. Capture the event `recovered` with `caught_up=true`.

  Capture the transient partition state with `cap`; the checks assert the invariants -- the follower
  fell behind, then caught up and serves the writes it had missed.
folder: /home/learner/lab
hints:
  - "netsim partition f1 leader cuts both directions between just those two containers."
  - "Offsets: L=$(docker exec leader kvrepl offset 127.0.0.1:7000); F=$(docker exec f1 kvrepl offset 127.0.0.1:7001); then [ \"$F\" -lt \"$L\" ] && cap during_partition behind=1 || cap during_partition behind=0"
  - "After netsim heal f1 leader, wait-for \"test \\\"$(docker exec f1 kvrepl offset 127.0.0.1:7001)\\\" = \\\"$(docker exec leader kvrepl offset 127.0.0.1:7000)\\\"\" --timeout 20, then cap recovered caught_up=true"
setup: |
  pkill -x kvrepl 2>/dev/null || true
  docker rm -f leader f1 >/dev/null 2>&1 || true
  docker network rm kvnet >/dev/null 2>&1 || true
  : > /tmp/evidence.jsonl
  if [ ! -e /home/learner/lab/kvrepl/survive-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/kvrepl/survive-task/src
    cd /home/learner/lab/kvrepl/survive-task
    printf '[package]\nname = "kvrepl"\nversion = "0.1.0"\nedition = "2021"\n\n[[bin]]\nname = "kvrepl"\npath = "src/main.rs"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  use std::collections::BTreeMap;
  use std::fs::{File, OpenOptions};
  use std::io::{self, BufRead, BufReader, Write};
  use std::path::{Path, PathBuf};
  #[derive(Clone, Debug, PartialEq)]
  pub enum Op { Put(String, String), Delete(String) }
  #[derive(Clone, Debug, PartialEq)]
  pub struct Entry { pub seq: u64, pub op: Op }
  pub struct ReplLog { entries: Vec<Entry>, file: File, path: PathBuf }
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
      pub fn last_seq(&self) -> u64 { self.entries.last().map(|e| e.seq).unwrap_or(0) }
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
  pub struct Follower { pub map: BTreeMap<String, String>, pub offset: u64 }
  impl Follower {
      pub fn new() -> Follower { Follower { map: BTreeMap::new(), offset: 0 } }
      pub fn consume(&mut self, entries: &[Entry]) {
          for e in entries { if e.seq > self.offset { apply(&mut self.map, &e.op); self.offset = e.seq; } }
      }
      pub fn get(&self, key: &str) -> Option<&str> { self.map.get(key).map(|s| s.as_str()) }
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
          "leader" => run_leader(&flag(&args, "--listen").unwrap_or_else(|| "0.0.0.0:7000".into()),
              Path::new(&flag(&args, "--wal").unwrap_or_else(|| "/tmp/kvrepl.log".into()))),
          "follower" => run_follower(&flag(&args, "--listen").unwrap_or_else(|| "0.0.0.0:7001".into()),
              &flag(&args, "--leader").unwrap_or_else(|| "127.0.0.1:7000".into()),
              flag(&args, "--interval").and_then(|s| s.parse().ok()).unwrap_or(200)),
          "put" => client_put(&args), "del" => client_del(&args),
          "get" => client_get(&args), "offset" => client_offset(&args),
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
      eprintln!("leader on {addr}");
      for conn in listener.incoming() {
          if let Ok(conn) = conn { let state = Arc::clone(&state);
              std::thread::spawn(move || { let _ = serve_leader(conn, state); }); }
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
      { let state = Arc::clone(&state); let leader = leader.to_string();
          std::thread::spawn(move || loop {
              let _ = pull_once(&leader, &state);
              std::thread::sleep(Duration::from_millis(interval_ms));
          }); }
      let listener = TcpListener::bind(addr)?;
      eprintln!("follower on {addr}");
      for conn in listener.incoming() {
          if let Ok(conn) = conn { let state = Arc::clone(&state);
              std::thread::spawn(move || { let _ = serve_follower(conn, state); }); }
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
  cd /home/learner/lab/kvrepl/survive-task
  TARGET="$(uname -m)-unknown-linux-musl"
  cargo build --release --target "$TARGET" -q
  BIN="target/$TARGET/release/kvrepl"
  docker network create kvnet >/dev/null
  docker run -d --name leader --network kvnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name f1 --network kvnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker cp "$BIN" leader:/usr/local/bin/kvrepl
  docker cp "$BIN" f1:/usr/local/bin/kvrepl
  docker exec -d leader kvrepl leader --listen 0.0.0.0:7000 --wal /tmp/leader.log
  docker exec -d f1 kvrepl follower --listen 0.0.0.0:7001 --leader leader:7000 --interval 300
  wait-for "docker exec leader kvrepl offset 127.0.0.1:7000" --timeout 40
  wait-for "docker exec f1 kvrepl offset 127.0.0.1:7001" --timeout 40
  docker exec leader kvrepl put 127.0.0.1:7000 a 1 >/dev/null
  wait-for 'test "$(docker exec f1 kvrepl offset 127.0.0.1:7001)" = "$(docker exec leader kvrepl offset 127.0.0.1:7000)"' --timeout 15
checks:
  - name: "the follower was recorded behind during the partition"
    run: assert-evidence during_partition --where behind=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "recovery was recorded"
    run: assert-evidence recovered --where caught_up=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the follower caught up from the log: it now serves the writes made during the partition"
    run: |
      cd /home/learner/lab
      b=$(docker exec f1 kvrepl get 127.0.0.1:7001 b)
      c=$(docker exec f1 kvrepl get 127.0.0.1:7001 c)
      [ "$b" = "2" ] && [ "$c" = "3" ] && echo CONFIRMED || echo "b=$b c=$c"
    expect: "CONFIRMED"
    within: 25
  - name: "the follower's offset is back level with the leader's"
    run: |
      cd /home/learner/lab
      L=$(docker exec leader kvrepl offset 127.0.0.1:7000)
      F=$(docker exec f1 kvrepl offset 127.0.0.1:7001)
      [ "$L" = "$F" ] && echo CONFIRMED || echo "L=$L F=$F"
    expect: "CONFIRMED"
    within: 25
solution: |
  cd /home/learner/lab
  netsim partition f1 leader
  docker exec leader kvrepl put 127.0.0.1:7000 b 2
  docker exec leader kvrepl put 127.0.0.1:7000 c 3
  L=$(docker exec leader kvrepl offset 127.0.0.1:7000)
  F=$(docker exec f1 kvrepl offset 127.0.0.1:7001)
  echo "leader=$L follower=$F behind=$((L - F))"
  [ "$F" -lt "$L" ] && cap during_partition behind=1 || cap during_partition behind=0
  netsim heal f1 leader
  wait-for 'test "$(docker exec f1 kvrepl offset 127.0.0.1:7001)" = "$(docker exec leader kvrepl offset 127.0.0.1:7000)"' --timeout 20
  cap recovered caught_up=true
```

You have built a replicated key-value store that does the thing the module promised: it keeps a leader
and a follower consistent through an ordered log, serves reads from the follower with a lag you can
measure, and survives losing the follower -- the follower comes back and catches up from exactly where
it left off, with nothing lost. Every piece traces to the first lesson's log: the order that keeps the
copies identical, the cursor that lets a reader ask for what it missed, and the retention that makes a
reunion a pull rather than a rebuild. What this store does not do is survive losing the *leader* -- that
is failover, which the failover module in this part built, with its own hazards of lost writes and split
brain. A log that one node owns is simple and strong right up to the moment that node is gone, and
everything past that point is the story of agreeing, without a single owner, on what the log should say.
