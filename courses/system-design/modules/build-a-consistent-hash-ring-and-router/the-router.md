---
id: the-router
title: "The router"
summary: "A ring that computes an owner in memory is half a router. The other half sends the request to that node and gets an answer back, and the only way to know the whole thing works is to point it at real nodes on a real network. In this lesson you give the Rust ring a tiny HTTP client built on the standard library's TcpStream -- no dependency -- so the router both decides the owner and fetches from it, then you stand up real node containers, route a few hundred keys through the binary, and capture where each key landed as evidence. The invariant is that the node that served each request is the node the ring chose."
minutes: 32
objectives:
  - "Give the Rust ring a std-only HTTP client over TcpStream so the router fetches from the owning node"
  - "Stand up real node containers that serve their own names and publish them to host ports"
  - "Route keys through the router binary and have it return which node served each one"
  - "Capture where each key landed as evidence and assert the served node matched the ring's choice"
  - "Explain why the router and a client agree on owners without exchanging any routing state"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Sharding, Request Routing (Chapter 7)"
    url: https://dataintensive.net/
  - title: "Dynamo: Amazon's Highly Available Key-value Store (SOSP 2007)"
    url: https://dl.acm.org/doi/10.1145/1294261.1294281
resources:
  - title: "Rust std -- std::net::TcpStream"
    url: https://doc.rust-lang.org/std/net/struct.TcpStream.html
    kind: reference
---

You have a ring that, given a key, names the node that owns it. A router is that plus the part that
actually moves the request: it connects to the owning node, sends the request, and returns the reply.
The routing-tier lesson in the sharding part built this shape with a shell script and a static shard
map; here the brain is the consistent-hash ring you wrote in Rust, and the point of the lesson is to run
it against *real* nodes on a *real* network, because an owner function that is never connected to a
socket has not been shown to route anything.

The nodes are plain containers that serve their own name over HTTP. The router is the Rust binary, and
we give it just enough of an HTTP client to fetch a page -- not a crate, just a `TcpStream`, a hand-written
`GET`, and a read of the reply. Speaking HTTP/1.0 over a raw socket is a few lines and it keeps the lab
dependency-free, which is the same discipline every Rust lab in this course follows. Seeing the request
line go out and the body come back also demystifies what an HTTP client is: a string written to a
socket and a string read back.

```mermaid
flowchart LR
  K[key] --> R["router (Rust)"]
  R -->|"ring.owner(key)"| O["owner = nodeB"]
  O -->|"TcpStream to nodeB's host port"| N["nodeB container<br/>httpd serving 'nodeB'"]
  N -->|"body: nodeB"| R
  R -->|"owner=nodeB served=nodeB"| OUT[stdout]
```

## The router binary

The crate carries the ring from the last two lessons, a `http_get` that speaks HTTP/1.0 over a socket,
and a `main` that parses the key and a list of `name=host:port` nodes, computes the owner, fetches from
it, and prints both. The owner is computed from node *names* so it matches what any other process would
compute; the `name=addr` list only tells the router where to reach each node.

```rust
use std::env;
use std::io::{Read, Write};
use std::net::TcpStream;
use std::time::Duration;

const RING: u64 = 1 << 32;

pub fn hash(s: &str) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;
    for b in s.bytes() {
        h ^= b as u64;
        h = h.wrapping_mul(0x00000100000001b3);
    }
    h % RING
}

pub struct Ring {
    points: Vec<(u64, String)>,
}

impl Ring {
    pub fn new(names: &[String], vnodes: u32) -> Ring {
        let mut points = Vec::new();
        for n in names {
            for i in 0..vnodes {
                points.push((hash(&format!("{n}#{i}")), n.clone()));
            }
        }
        points.sort();
        Ring { points }
    }

    pub fn owner(&self, key: &str) -> &str {
        let p = hash(key);
        let i = self.points.partition_point(|(pos, _)| *pos < p) % self.points.len();
        &self.points[i].1
    }
}

/// A one-shot HTTP/1.0 GET of "/", returning the trimmed response body.
/// No dependency: write the request line to a socket, read the reply, split
/// the headers off at the blank line.
fn http_get(addr: &str) -> std::io::Result<String> {
    let mut sock = TcpStream::connect(addr)?;
    sock.set_read_timeout(Some(Duration::from_secs(3)))?;
    write!(sock, "GET / HTTP/1.0\r\nHost: {addr}\r\nConnection: close\r\n\r\n")?;
    let mut raw = String::new();
    sock.read_to_string(&mut raw)?;
    let body = raw.splitn(2, "\r\n\r\n").nth(1).unwrap_or("").trim().to_string();
    Ok(body)
}

fn main() {
    // args: <key> name=host:port name=host:port ...
    let mut args = env::args().skip(1);
    let key = args.next().expect("usage: router <key> name=addr ...");
    let mut names = Vec::new();
    let mut addr_of = Vec::new(); // (name, addr)
    for a in args {
        let (n, addr) = a.split_once('=').expect("node must be name=host:port");
        names.push(n.to_string());
        addr_of.push((n.to_string(), addr.to_string()));
    }

    let ring = Ring::new(&names, 100);
    let owner = ring.owner(&key).to_string();
    let addr = &addr_of.iter().find(|(n, _)| *n == owner).unwrap().1;
    let served = http_get(addr).unwrap_or_else(|_| "ERR".to_string());
    println!("owner={owner} served={served}");
}
```

`http_get` is the whole HTTP client. `GET / HTTP/1.0` with `Connection: close` tells the server to send
the page and hang up, so `read_to_string` gets the full reply and then sees end-of-stream; `splitn(2,
"\r\n\r\n")` drops the status line and headers and keeps the body. A real client would check the status
code and handle chunked encoding, but against a static page this is faithful and complete. The read
timeout means a node that has gone silent yields `ERR` after three seconds instead of hanging the
router forever -- the timeout-is-a-guess lesson from Part 0, in three words of Rust.

## Stand up real nodes and build the router

Three node containers, each serving its own name, each published to a host port so the router -- which
runs on the host -- can reach it at `127.0.0.1:<port>`. Then scaffold and build the binary.

```console runnable
$ docker network create ringnet
097e9cf866b00d466b09748c639273ee344fb01d9b7e25dcb24b2a8366bbf05c
$ for pair in "nodeA 18080" "nodeB 18081" "nodeC 18082"; do \
    set -- $pair; \
    docker run -d --name $1 --network ringnet -p 127.0.0.1:$2:80 -w /www alpine:3.21 \
      sh -c "echo $1 > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www"; \
  done
8eeb96654e02dd6634758ad836829f70e80889f47b66ffcac9ae0428bcb6f4cf
3b7cd38a56b1e07a71dfebfcba14eee049e15a2be979e8ff6be6727802d3e77a
ea50936d9596f78470cc948dfd4e17bb9356d16e8cdb418b6a381d3c26cafd49
$ wait-for "curl -sf http://127.0.0.1:18080/" --timeout 30
```

```console runnable
$ mkdir -p ~/lab/router/src && cd ~/lab/router
$ cat > Cargo.toml <<'EOF'
[package]
name = "router"
version = "0.1.0"
edition = "2021"

[[bin]]
name = "router"
path = "src/main.rs"

[dependencies]
EOF
$ cat > src/main.rs <<'EOF'
use std::env;
use std::io::{Read, Write};
use std::net::TcpStream;
use std::time::Duration;

const RING: u64 = 1 << 32;

pub fn hash(s: &str) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;
    for b in s.bytes() {
        h ^= b as u64;
        h = h.wrapping_mul(0x00000100000001b3);
    }
    h % RING
}

pub struct Ring {
    points: Vec<(u64, String)>,
}

impl Ring {
    pub fn new(names: &[String], vnodes: u32) -> Ring {
        let mut points = Vec::new();
        for n in names {
            for i in 0..vnodes {
                points.push((hash(&format!("{n}#{i}")), n.clone()));
            }
        }
        points.sort();
        Ring { points }
    }

    pub fn owner(&self, key: &str) -> &str {
        let p = hash(key);
        let i = self.points.partition_point(|(pos, _)| *pos < p) % self.points.len();
        &self.points[i].1
    }
}

/// A one-shot HTTP/1.0 GET of "/", returning the trimmed response body.
/// No dependency: write the request line to a socket, read the reply, split
/// the headers off at the blank line.
fn http_get(addr: &str) -> std::io::Result<String> {
    let mut sock = TcpStream::connect(addr)?;
    sock.set_read_timeout(Some(Duration::from_secs(3)))?;
    write!(sock, "GET / HTTP/1.0\r\nHost: {addr}\r\nConnection: close\r\n\r\n")?;
    let mut raw = String::new();
    sock.read_to_string(&mut raw)?;
    let body = raw.splitn(2, "\r\n\r\n").nth(1).unwrap_or("").trim().to_string();
    Ok(body)
}

fn main() {
    // args: <key> name=host:port name=host:port ...
    let mut args = env::args().skip(1);
    let key = args.next().expect("usage: router <key> name=addr ...");
    let mut names = Vec::new();
    let mut addr_of = Vec::new(); // (name, addr)
    for a in args {
        let (n, addr) = a.split_once('=').expect("node must be name=host:port");
        names.push(n.to_string());
        addr_of.push((n.to_string(), addr.to_string()));
    }

    let ring = Ring::new(&names, 100);
    let owner = ring.owner(&key).to_string();
    let addr = &addr_of.iter().find(|(n, _)| *n == owner).unwrap().1;
    let served = http_get(addr).unwrap_or_else(|_| "ERR".to_string());
    println!("owner={owner} served={served}");
}
EOF
$ cargo build -q
```

Route a key and watch the owner and the server agree:

```console runnable
$ cd ~/lab/router
$ ./target/debug/router user:42 nodeA=127.0.0.1:18080 nodeB=127.0.0.1:18081 nodeC=127.0.0.1:18082
owner=nodeB served=nodeB
```

The `owner=` field is what the ring computed from the node names alone; the `served=` field is what came
back over the socket from that node. They are equal because the router fetched from exactly the node it
chose. That is the thing to prove at scale.

## Capture where every key landed

Route a few hundred keys and record, for each, the node the ring picked and the node that answered. Each
result is transient -- it depends on the containers being up at that instant -- so capture it to evidence
with `cap` and assert an invariant over the records rather than re-routing inside the check. The
invariant has two halves: the served node equals the chosen owner for every key (routing is correct),
and every served node is one of the real nodes (routing is total).

```console runnable
$ cd ~/lab/router
$ : > /tmp/evidence.jsonl
$ for i in $(seq 0 299); do \
    out=$(./target/debug/router "key:$i" nodeA=127.0.0.1:18080 nodeB=127.0.0.1:18081 nodeC=127.0.0.1:18082); \
    owner=${out#owner=}; owner=${owner%% *}; \
    served=${out##*served=}; \
    if [ "$owner" = "$served" ]; then m=1; else m=0; fi; \
    case " nodeA nodeB nodeC " in *" $served "*) real=1;; *) real=0;; esac; \
    cap routed key="key:$i" owner="$owner" served="$served" match="$m" real="$real"; \
  done
$ assert-evidence routed --min 300
assert-evidence ok: event=routed matches=300
$ assert-evidence routed --where match=0 --count 0
assert-evidence ok: event=routed where=match=0 matches=0
$ assert-evidence routed --where real=0 --count 0
assert-evidence ok: event=routed where=real=0 matches=0
```

The first assertion says all three hundred keys were routed; the second says the server always matched
the ring's choice; the third says every key reached a real node. Those are the invariants -- not "key:7
lives on nodeB", which is a hash accident, but "the router sends each key to the node it computed, and
that node answers."

## Why the router needs no shared routing state

Notice what the router did *not* do: it did not ask a coordination service who owns `key:42`, and it did
not look the key up in a map someone else maintains. It computed the owner from the key and the node
names, the same computation a client could run, the same computation every other router would run. The
only shared state is the *membership* -- the list of node names -- and as long as everyone has the same
list, everyone agrees on every owner with no further coordination. That is the quiet superpower of
consistent hashing as a routing scheme: placement is a pure function of membership, so routing scales
without a routing database. The cost is that when membership *changes*, everyone must learn the new list,
which is exactly the problem the next lesson takes on -- adding a node to the running ring.

```quiz
id: tr-http-get
question: "The router's http_get sends 'GET / HTTP/1.0\\r\\nConnection: close\\r\\n\\r\\n' and then calls read_to_string. Why Connection: close?"
options:
  - text: "It tells the server to send the response and close the socket, so read_to_string reaches end-of-stream and returns the whole reply instead of blocking for more"
    correct: true
  - text: "It encrypts the connection so the body cannot be read in transit"
    correct: false
  - text: "It is required by HTTP or the request is rejected"
    correct: false
  - text: "It makes the server skip the response headers, leaving only the body"
    correct: false
  - text: "It reconnects automatically if the node is slow"
    correct: false
explain: "read_to_string reads until end-of-stream. On a keep-alive connection the server holds the socket open for more requests, so the read would block; Connection: close makes the server hang up after the response, which signals end-of-stream and lets the read complete with the full reply. The headers are still sent -- the code splits them off at the blank line -- and nothing here encrypts or reconnects. The read timeout, not this header, is what bounds a silent node."
```

```quiz
id: tr-invariant
question: "The evidence check asserts match=0 appears zero times and real=0 appears zero times, rather than that specific keys mapped to specific nodes. Why those invariants?"
options:
  - text: "They state what a router must guarantee for any key: the node that served equals the owner the ring chose (correct routing), and every served node is a real member (total routing). Specific assignments are just hash outputs"
    correct: true
  - text: "Specific assignments cannot be captured with cap, only booleans can"
    correct: false
  - text: "match and real are faster to assert than key names"
    correct: false
  - text: "The ring is random per run, so specific keys would map differently each time"
    correct: false
  - text: "assert-evidence can only count, it cannot match string fields"
    correct: false
explain: "The correctness of a router is that it delivers each request to the node its placement function names, and that the node is a real member -- not that key:7 happens to land on nodeB, which is a meaningless accident of the hash. Capturing match and real per key and asserting both are never violated proves the router routes correctly and totally. The ring is deterministic, not random, and assert-evidence can match arbitrary string fields; those options misstate the tools."
```

```quiz
id: tr-no-shared-state
question: "What shared state does the router need to agree with a client (or another router) about who owns a key?"
options:
  - text: "Only the membership list -- the set of node names. Given the same names, both compute the same owners with no routing database or coordination lookup"
    correct: true
  - text: "A live connection to a coordination service that answers each ownership query"
    correct: false
  - text: "A shared map from every key to its node, replicated to all routers"
    correct: false
  - text: "Nothing at all; each router can route with its own private node list"
    correct: false
explain: "Placement is a pure function of the key and the node names, so any two parties holding the same membership list compute identical owners without exchanging per-key routing state -- that is what lets consistent-hash routing scale without a routing database. They do need to agree on the membership itself; a router with a stale node list routes wrongly. Keeping that list current as nodes join and leave is the coordination problem the next lesson addresses."
```

## Practice

```task
id: xtr-route-and-capture
title: "Route every key and prove it reached its owner"
goal: |
  The setup has built a network `ringnet` with three node containers `nodeA`, `nodeB`, `nodeC` -- each
  serving its own name and published on `127.0.0.1:18080`, `18081`, `18082` -- and a prebuilt router
  binary at `/home/learner/lab/router/target/debug/router`. The binary takes a key and a list of
  `name=host:port` nodes, computes the owner from the names with the consistent-hash ring, fetches from
  that node over HTTP, and prints `owner=<name> served=<name>`.

  Route 300 keys named `key:0` through `key:299` through the router, and for each key capture the event
  `routed` with fields: the `key`, the `owner` the ring chose, the `served` node that answered, a flag
  `match` that is 1 when `served` equals `owner` and 0 otherwise, and a flag `real` that is 1 when
  `served` is one of nodeA/nodeB/nodeC and 0 otherwise.

  Capture each result with `cap` rather than having the checks re-route, so the checks assert a stable
  record. The invariant is that the node that served each request is the node the ring chose, and that
  every served node is real.
folder: /home/learner/lab/router
hints:
  - "Run the binary as: out=$(/home/learner/lab/router/target/debug/router \"key:$i\" nodeA=127.0.0.1:18080 nodeB=127.0.0.1:18081 nodeC=127.0.0.1:18082)."
  - "Parse the fields with parameter expansion: owner=${out#owner=}; owner=${owner%% *}; served=${out##*served=}."
  - "cap routed key=... owner=... served=... match=... real=... appends one JSON line; assert-evidence routed --where match=0 --count 0 asserts zero mismatches."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f nodeA nodeB nodeC >/dev/null 2>&1
  docker network rm ringnet >/dev/null 2>&1
  docker network create ringnet >/dev/null
  for pair in "nodeA 18080" "nodeB 18081" "nodeC 18082"; do
    set -- $pair
    docker run -d --name $1 --network ringnet -p 127.0.0.1:$2:80 -w /www alpine:3.21 \
      sh -c "echo $1 > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www" >/dev/null
  done
  wait-for "curl -sf http://127.0.0.1:18080/" --timeout 30
  if [ ! -x /home/learner/lab/router/target/debug/router ]; then
    mkdir -p /home/learner/lab/router/src
    cd /home/learner/lab/router
    printf '[package]\nname = "router"\nversion = "0.1.0"\nedition = "2021"\n\n[[bin]]\nname = "router"\npath = "src/main.rs"\n\n[dependencies]\n' > Cargo.toml
    cat > src/main.rs <<'RS'
  use std::env;
  use std::io::{Read, Write};
  use std::net::TcpStream;
  use std::time::Duration;

  const RING: u64 = 1 << 32;

  pub fn hash(s: &str) -> u64 {
      let mut h: u64 = 0xcbf29ce484222325;
      for b in s.bytes() {
          h ^= b as u64;
          h = h.wrapping_mul(0x00000100000001b3);
      }
      h % RING
  }

  pub struct Ring { points: Vec<(u64, String)> }

  impl Ring {
      pub fn new(names: &[String], vnodes: u32) -> Ring {
          let mut points = Vec::new();
          for n in names {
              for i in 0..vnodes {
                  points.push((hash(&format!("{n}#{i}")), n.clone()));
              }
          }
          points.sort();
          Ring { points }
      }
      pub fn owner(&self, key: &str) -> &str {
          let p = hash(key);
          let i = self.points.partition_point(|(pos, _)| *pos < p) % self.points.len();
          &self.points[i].1
      }
  }

  fn http_get(addr: &str) -> std::io::Result<String> {
      let mut sock = TcpStream::connect(addr)?;
      sock.set_read_timeout(Some(Duration::from_secs(3)))?;
      write!(sock, "GET / HTTP/1.0\r\nHost: {addr}\r\nConnection: close\r\n\r\n")?;
      let mut raw = String::new();
      sock.read_to_string(&mut raw)?;
      Ok(raw.splitn(2, "\r\n\r\n").nth(1).unwrap_or("").trim().to_string())
  }

  fn main() {
      let mut args = env::args().skip(1);
      let key = args.next().expect("usage: router <key> name=addr ...");
      let mut names = Vec::new();
      let mut addr_of = Vec::new();
      for a in args {
          let (n, addr) = a.split_once('=').expect("node must be name=host:port");
          names.push(n.to_string());
          addr_of.push((n.to_string(), addr.to_string()));
      }
      let ring = Ring::new(&names, 100);
      let owner = ring.owner(&key).to_string();
      let addr = &addr_of.iter().find(|(n, _)| *n == owner).unwrap().1;
      let served = http_get(addr).unwrap_or_else(|_| "ERR".to_string());
      println!("owner={owner} served={served}");
  }
  RS
    cargo build -q
  fi
checks:
  - name: "all 300 keys were routed"
    run: assert-evidence routed --min 300 && echo ok
    expect: ok
  - name: "the server always matched the ring's chosen owner"
    run: assert-evidence routed --where match=0 --count 0 && echo ok
    expect: ok
  - name: "every key reached a real node"
    run: assert-evidence routed --where real=0 --count 0 && echo ok
    expect: ok
solution: |
  R=/home/learner/lab/router/target/debug/router
  for i in $(seq 0 299); do
    out=$("$R" "key:$i" nodeA=127.0.0.1:18080 nodeB=127.0.0.1:18081 nodeC=127.0.0.1:18082)
    owner=${out#owner=}; owner=${owner%% *}
    served=${out##*served=}
    if [ "$owner" = "$served" ]; then m=1; else m=0; fi
    case " nodeA nodeB nodeC " in *" $served "*) real=1;; *) real=0;; esac
    cap routed key="key:$i" owner="$owner" served="$served" match="$m" real="$real"
  done
```

```console runnable
$ docker rm -f nodeA nodeB nodeC
nodeA
nodeB
nodeC
$ docker network rm ringnet
ringnet
```

A router is the ring plus a socket: the ring decides the owner, the socket carries the request, and the
only shared state is the membership list everyone computes from. You proved at scale that each key
reaches the node the ring chose, which is the correctness a router owes. What it has not yet survived is
a *change* to the membership -- a new node arriving while traffic flows. That is the last lesson: add a
node to the running ring and prove only its share of keys moved, with no key churning between the nodes
that were already there.

```mistakes
- mistake: "Reaching for an HTTP client crate to make the router fetch a page"
  fix: "A one-shot GET of a static page is a few lines over TcpStream: write the request line, read to end-of-stream, split the body off at the blank line. It keeps the lab dependency-free and shows that an HTTP client is a string written to a socket and a string read back."
- mistake: "Using Connection: keep-alive and then reading to end-of-stream"
  fix: "A keep-alive server holds the socket open for more requests, so read_to_string blocks. Send Connection: close so the server hangs up after the response, which gives read_to_string its end-of-stream. Pair it with a read timeout so a silent node yields an error instead of hanging the router."
- mistake: "Asserting that particular keys land on particular nodes"
  fix: "That pins a hash accident. Assert the router's actual guarantees: the node that served equals the owner the ring chose for every key, and every served node is a real member. Capture match and real per key and assert each is never violated."
- mistake: "Assuming the router needs a routing database shared across instances"
  fix: "Consistent-hash placement is a pure function of the key and the membership list, so any router with the same node names computes the same owners with no per-key shared state. The only thing to keep in sync is membership, which is the coordination problem for when nodes join or leave."
```
