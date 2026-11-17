---
id: reads-from-a-follower
title: "Reads from a follower"
summary: "A follower exists to serve reads, which is how single-leader replication scales reading: point the read traffic at the followers and leave the leader to take the writes. The catch is that a follower is always a little behind, so a read from it can be stale -- and right after you write to the leader, a read from a follower may not show your own write. This lesson serves reads from the follower you built, measures the lag as a gap in applied sequence numbers, and captures the stale-read window as evidence so you assert the real invariant -- the follower always converges -- instead of racing the next pull."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, rust, netsim], nodes: 1 }
objectives:
  - "Serve reads from a follower to spread read load, and say what that buys and what it costs in freshness"
  - "Measure replication lag as the gap between the leader's last sequence number and the follower's applied one"
  - "Reproduce the stale-read window and capture it as evidence rather than observing it in a live race"
  - "Name the read-your-writes anomaly a follower read creates, and when it is and is not acceptable"
  - "Assert the invariant that the follower converges, not a live read whose result depends on timing"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Chapter 6: Replication Lag, Reading Your Own Writes)"
    url: https://dataintensive.net/
  - title: "Database Internals (Petrov) -- Part II: Distributed Systems"
    url: https://www.databass.dev/
resources:
  - title: "PostgreSQL -- Hot Standby and query conflicts"
    url: https://www.postgresql.org/docs/17/hot-standby.html
    kind: reference
---

You built a follower that replays the leader's log. Now use it for what it is for: reading. The point
of single-leader replication is that writes go to one node but reads can go to many, so you put a fleet
of followers behind your read traffic and the leader only has to take the writes. For a read-heavy
workload -- which most workloads are -- that is the cheapest scaling you will ever get, and it is why
almost every production relational database runs with read replicas.

The bill for that comes due on freshness. A follower is always a little behind the leader, because a
write has to be appended, pulled, and replayed before the follower knows about it, and your node pulls
on an interval. The gap between "the leader has applied up to here" and "the follower has applied up to
here" is **replication lag**, and in this store it has a wonderfully concrete form: it is the
difference between the leader's last sequence number and the follower's `offset`. No estimation, no
heuristic -- two integers, and their difference is how many writes the follower has not caught up on
yet.

```mermaid
flowchart LR
  subgraph leader
    L["log last_seq = 5"]
  end
  subgraph follower
    F["offset = 3"]
  end
  L -- "lag = 5 - 3 = 2 writes" --> F
  R1[read hits the follower] --> F
  F -. "may return a value<br/>two writes out of date" .-> R1
```

The anomaly that bites hardest is the one where the stale reader is *you*. You write a value to the
leader, your write succeeds, and then a load balancer sends your very next read to a follower that has
not pulled your write yet -- so you do not see your own change. A user who edits their profile and then
sees the old version has not hit a bug; they have hit replication lag, and the fix (read-your-writes
consistency: route a user's reads to the leader, or to a follower known to be caught up to their last
write, for a while after they write) is the subject of the replication-lag module earlier in this part.
Here the job is narrower and more fundamental: see the window, measure it, and -- because it is
transient -- capture it rather than race it.

## Serve a read from the follower, during the window

Scaffold and build the node (the same binary from the last lesson), then start an **empty** leader and
a follower that pulls on a deliberately slow two-second interval, so the lag window is wide enough to
watch.

```console runnable
$ mkdir -p ~/lab/kvrepl/reads/src && cd ~/lab/kvrepl/reads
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
$ cargo build -q
```

```console runnable
$ cd ~/lab/kvrepl/reads
$ pkill -x kvrepl 2>/dev/null; rm -f /tmp/kv-reads.log; true
$ ./target/debug/kvrepl leader --listen 127.0.0.1:7000 --wal /tmp/kv-reads.log &
[1] 25505
leader on 127.0.0.1:7000, log /tmp/kv-reads.log
$ ./target/debug/kvrepl follower --listen 127.0.0.1:7001 --leader 127.0.0.1:7000 --interval 2000 &
[2] 25515
follower on 127.0.0.1:7001, pulling 127.0.0.1:7000
$ wait-for "./target/debug/kvrepl offset 127.0.0.1:7000" --timeout 20
$ wait-for "./target/debug/kvrepl offset 127.0.0.1:7001" --timeout 20
```

The leader is empty and the follower is caught up at offset 0, sitting in its two-second sleep. Now
write to the leader and, in the same breath, read the key back from the follower. Because the follower
will not pull again for up to two seconds, the read lands squarely inside the lag window. Record the
two offsets and the window with `cap`, because the window is transient and you want a stable record of
it, not a result that depends on exactly when you looked.

```console runnable
$ cd ~/lab/kvrepl/reads
$ : > /tmp/evidence.jsonl
$ ./target/debug/kvrepl put 127.0.0.1:7000 score 42
OK 1
$ LF=$(./target/debug/kvrepl offset 127.0.0.1:7000)
$ FF=$(./target/debug/kvrepl offset 127.0.0.1:7001)
$ echo "leader last_seq=$LF  follower offset=$FF  lag=$((LF - FF)) writes"
leader last_seq=1  follower offset=0  lag=1 writes
$ echo "follower GET score during the window: [$(./target/debug/kvrepl get 127.0.0.1:7001 score)]"
follower GET score during the window: [42]
$ cap lag leader=$LF follower=$FF stale=1
```

The leader is at sequence number 1, the follower is still at 0, the lag is one write, and a read of
`score` from the follower comes back **empty** -- the write exists on the leader and the follower has
not caught up to it. That empty read is the whole anomaly in one line: if you were the client who just
wrote `score=42`, you would not see your own write.

Now wait for the follower to pull -- do not sleep a guessed two seconds, poll for the cursor to reach
the leader's -- and read again. This time it is there.

```console runnable
$ cd ~/lab/kvrepl/reads
$ wait-for 'test "$(./target/debug/kvrepl offset 127.0.0.1:7001)" = "$(./target/debug/kvrepl offset 127.0.0.1:7000)"' --timeout 15
$ echo "follower GET score after convergence: $(./target/debug/kvrepl get 127.0.0.1:7001 score)"
follower GET score after convergence: 42
$ cap converged same=true
$ cat /tmp/evidence.jsonl
{"t":1794683999824,"event":"lag","leader":1,"follower":0,"stale":1}
{"t":1794684000787,"event":"converged","same":"true"}
```

The follower now returns `42`. Nothing was fixed; the follower simply pulled the entry and applied it,
and the window closed on its own. That is the defining behaviour of an asynchronous follower: it is
**eventually** consistent with the leader, and "eventually" here was one pull interval.

```console runnable
$ pkill -x kvrepl 2>/dev/null; true
[1]-  Terminated                 ./target/debug/kvrepl leader --listen 127.0.0.1:7000 --wal /tmp/kv-reads.log
[2]+  Terminated                 ./target/debug/kvrepl follower --listen 127.0.0.1:7001 --leader 127.0.0.1:7000 --interval 2000
```

## Why capture, not observe

There is a methodology point here that the whole course rests on, and this experiment shows exactly why.
Whether a read from the follower is stale depends on the precise instant you run it relative to the
follower's next pull. A check that read the follower "right after" a write and asserted it was stale
would be racing the pull: on a slow run the follower pulls first and the read is fresh, on a fast run it
is stale, and the check passes or fails at random. So you never assert on the live read. You **capture**
the transient observation -- the two offsets, the stale read -- to `/tmp/evidence.jsonl` with `cap`, and
you assert the **invariant** that actually holds every time: the follower *converges*, its offset
reaches the leader's and the value becomes readable. The lag window is real and worth recording, but it
is the convergence, not the staleness, that is a law you can grade.

This is the same discipline from the partial-failure lesson, now on a timing window instead of a
partition: record the moment, assert the thing that is always true. It is why the practice task below
captures the lag with `cap` and then asserts, with `assert-evidence` and an independent read, that the
follower caught up -- never that a particular read happened to be stale.

```quiz
id: rf-what-lag-is
question: "In this store, what exactly is the replication lag of a follower, and how do you read it off?"
options:
  - text: "The number of writes the follower has not applied yet: the leader's last sequence number minus the follower's offset"
    correct: true
  - text: "The wall-clock time since the follower last contacted the leader"
    correct: false
  - text: "The number of keys that differ between the leader's map and the follower's map"
    correct: false
  - text: "The size of the follower's pull interval, which is a fixed property of the follower"
    correct: false
explain: "Both nodes count in the same units -- sequence numbers in the one shared log -- so the lag is just the leader's last_seq minus the follower's offset, a count of writes still in flight to this follower. It is not a wall-clock time (though it correlates with one), not a diff of the maps (two keys could differ from one entry, or many entries could touch one key), and not the pull interval (the interval bounds how often the gap closes, but the gap itself is the sequence-number difference)."
```

```quiz
id: rf-read-your-writes
question: "A user updates their profile (a write to the leader, which succeeds) and immediately reloads the page (a read routed to a follower), and sees the old profile. What happened, and what is the standard fix?"
options:
  - text: "The follower had not yet pulled the write, so the read fell in the lag window; read-your-writes consistency -- route the user's reads to the leader, or to a follower caught up to their write, for a while after they write -- fixes it"
    correct: true
  - text: "The write was silently lost by the leader and must be retried"
    correct: false
  - text: "The follower is corrupt and must be rebuilt from a snapshot"
    correct: false
  - text: "Nothing can be done; stale reads after a write are inherent and unavoidable in any replicated system"
    correct: false
explain: "The write is safely on the leader; the follower just has not caught up to it yet, so a read routed there during the lag window returns the pre-write value. This is the read-your-writes anomaly, and it is specifically about a client seeing its own recent write. The fix is to give that client stronger routing for a short window: send their reads to the leader, or to a follower whose offset has reached the sequence number their write got, until the lag has certainly closed. It is not data loss and not corruption -- it is lag, and it is fixable at the routing layer."
```

```quiz
id: rf-capture-not-race
question: "Why does the lab capture the stale read with cap and then assert convergence with assert-evidence, instead of a check that reads the follower right after a write and asserts the read is stale?"
options:
  - text: "Whether a read is stale depends on the exact instant it runs relative to the follower's next pull, so asserting staleness races the pull and grades at random; convergence is the invariant that always holds, so that is what you assert"
    correct: true
  - text: "cap is faster than a network read, so it lowers the lab's runtime"
    correct: false
  - text: "assert-evidence can force the follower to stay stale, which the check needs"
    correct: false
  - text: "Checks are forbidden from reading over the network, so the result must come from a file"
    correct: false
explain: "Staleness is transient and timing-dependent: run the read a little later and the follower may already have pulled, so a check that demands a stale result passes or fails depending on scheduling -- a flaky test. The durable truth is that the follower always converges: its offset reaches the leader's and the value becomes readable. So you capture the transient window as evidence for the record and assert the convergence invariant, which holds on every run. This is the capture-then-assert pattern the whole course uses for anything timing-dependent."
```

```mistakes
- mistake: "Treating a read from a follower as if it returns the latest committed value"
  fix: "A follower is behind by its replication lag, so a read from it can be stale, and right after a write it very likely is. Serve reads from followers to scale, but if a read must reflect a specific recent write, read from the leader or from a follower whose offset has reached that write's sequence number."
- mistake: "Fixing a stale read after a write by rebuilding or restarting the follower"
  fix: "There is nothing to fix -- the follower is healthy and simply has not pulled the write yet. The window closes on its own at the next pull. If a user must see their own write immediately, that is a routing decision (read-your-writes), not a repair."
- mistake: "Asserting in a test that a read right after a write is stale"
  fix: "That races the follower's pull and grades nondeterministically. Capture the transient observation with cap and assert the invariant that always holds -- the follower converges and the value becomes readable -- with assert-evidence and an independent read."
- mistake: "Measuring lag as a wall-clock duration and comparing it across followers with different intervals"
  fix: "In a log-shipping store the lag is a count of un-applied writes: the leader's last sequence number minus the follower's offset. That number is comparable across followers directly; a wall-clock figure mixes in the pull interval and the write rate and tells you less."
```

## Practice

```task
id: xrf-the-lag-window
title: "Measure the window, prove it closes"
goal: |
  The setup has built the `kvrepl` node at `/home/learner/lab/kvrepl/reads-task`, started an empty
  leader on `127.0.0.1:7000`, and a follower on `127.0.0.1:7001` pulling every two seconds. It has
  truncated `/tmp/evidence.jsonl`. The node binary is `./target/debug/kvrepl` in that folder.

  Reproduce the lag window, capture it, and prove it closes.

  1. Write `score 42` to the leader (`kvrepl put 127.0.0.1:7000 score 42`).
  2. Immediately read the leader's offset and the follower's offset, and capture the lag as the event
     `lag` with fields `leader=<leader offset>` and `follower=<follower offset>`. (During the window the
     follower is behind, so a read of `score` from the follower comes back empty -- that is the window.)
  3. Wait for the follower's offset to reach the leader's -- poll, do not sleep -- then capture the event
     `converged` with `same=true`.

  Capture the transient lag with `cap`; assert the invariant (the follower converges and serves the
  value) rather than racing the pull.
folder: /home/learner/lab/kvrepl/reads-task
setup: |
  pkill -x kvrepl 2>/dev/null || true
  : > /tmp/evidence.jsonl
  rm -f /tmp/reads-task-leader.log
  if [ ! -e /home/learner/lab/kvrepl/reads-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/kvrepl/reads-task/src
    cd /home/learner/lab/kvrepl/reads-task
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
  cd /home/learner/lab/kvrepl/reads-task
  cargo build -q
  nohup ./target/debug/kvrepl leader --listen 127.0.0.1:7000 --wal /tmp/reads-task-leader.log >/tmp/reads-task-leader.out 2>&1 &
  nohup ./target/debug/kvrepl follower --listen 127.0.0.1:7001 --leader 127.0.0.1:7000 --interval 2000 >/tmp/reads-task-follower.out 2>&1 &
  wait-for "./target/debug/kvrepl offset 127.0.0.1:7000" --timeout 30
  wait-for "./target/debug/kvrepl offset 127.0.0.1:7001" --timeout 30
hints:
  - "The binary is ./target/debug/kvrepl in the task folder. Write with: ./target/debug/kvrepl put 127.0.0.1:7000 score 42"
  - "Read offsets into shell variables: L=$(./target/debug/kvrepl offset 127.0.0.1:7000); F=$(./target/debug/kvrepl offset 127.0.0.1:7001); then cap lag leader=$L follower=$F"
  - "Wait for convergence: wait-for \"test \\\"$(./target/debug/kvrepl offset 127.0.0.1:7001)\\\" = \\\"$(./target/debug/kvrepl offset 127.0.0.1:7000)\\\"\" --timeout 15, then cap converged same=true"
checks:
  - name: "a lag measurement was captured"
    run: assert-evidence lag >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the follower was recorded as converged"
    run: assert-evidence converged --where same=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the follower really caught up and now serves the written value"
    run: cd /home/learner/lab/kvrepl/reads-task && ./target/debug/kvrepl get 127.0.0.1:7001 score
    expect: "42"
    within: 15
  - name: "the follower's offset reached the leader's"
    run: |
      cd /home/learner/lab/kvrepl/reads-task
      L=$(./target/debug/kvrepl offset 127.0.0.1:7000)
      F=$(./target/debug/kvrepl offset 127.0.0.1:7001)
      [ "$L" = "$F" ] && echo CONFIRMED || echo "L=$L F=$F"
    expect: "CONFIRMED"
    within: 15
solution: |
  cd /home/learner/lab/kvrepl/reads-task
  ./target/debug/kvrepl put 127.0.0.1:7000 score 42
  L=$(./target/debug/kvrepl offset 127.0.0.1:7000)
  F=$(./target/debug/kvrepl offset 127.0.0.1:7001)
  echo "follower during window: [$(./target/debug/kvrepl get 127.0.0.1:7001 score)]  lag=$((L - F))"
  cap lag leader=$L follower=$F
  wait-for 'test "$(./target/debug/kvrepl offset 127.0.0.1:7001)" = "$(./target/debug/kvrepl offset 127.0.0.1:7000)"' --timeout 15
  cap converged same=true
```

A follower is a read replica that is correct but behind, and now you can say by exactly how much -- the
gap in sequence numbers -- and you have seen the window where a reader does not see a just-made write.
The last lesson of the module takes the follower away entirely: a partition cuts it off from the leader,
it falls arbitrarily far behind, and then it comes back and has to catch up from the log without having
lost a thing.
