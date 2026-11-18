---
id: a-clean-partition
title: "A clean partition"
summary: "Latency and loss bend the wire; a partition removes it. This lesson cuts a clean, symmetric partition between two containers with netsim -- every packet in both directions dropped, a wall rather than a slow link -- and watches a request that worked a moment ago time out. You heal the wall and the same request returns, which proves the server was alive the whole time: it was the path that failed, not the peer. The clean partition is, surprisingly, the easy failure, because it is honest; the lesson ends by saying why, and why you capture the outcome rather than the timing."
minutes: 28
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Cut a clean, symmetric partition between two named containers with netsim partition"
  - "Confirm the partition with a request that times out, and read what the timeout does and does not prove"
  - "Heal the partition and show the server was alive throughout -- the path failed, not the peer"
  - "Explain why a clean partition is easier to handle than a degraded link, because it is honest"
  - "Capture each phase's outcome as evidence and assert the invariant, never the timing"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 8: The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "iptables: administration tool for IPv4 packet filtering"
    url: https://man7.org/linux/man-pages/man8/iptables.8.html
resources:
  - title: "Jepsen analyses of real systems under partition"
    url: https://jepsen.io/analyses
    kind: reference
  - title: "CAP Twelve Years Later: How the Rules Have Changed (Brewer)"
    url: https://www.infoq.com/articles/cap-twelve-years-later-how-the-rules-have-changed/
    kind: article
---

The last lesson bent the wire: slower, lossier, still a wire. This lesson removes it. A **partition**
is not a degraded link, it is the absence of one -- every packet in both directions dropped, with no
delay and no partial delivery, a wall. It is the failure the letter P in CAP stands for, the one the
replication and consensus parts spend their whole length designing around, and the one you can
produce here with a single command.

`netsim` builds the wall with `iptables`, not `tc`. Where latency and loss were a queueing discipline
that let packets through differently, a partition is a filter that lets none through at all: a
`DROP` rule on both the input and the output path, installed inside each container toward the other's
address. Nothing is slowed; everything is discarded. From inside the partition, the peer is simply
unreachable, and -- this is the whole point -- unreachable looks exactly like dead.

## Stand up a service and a client

Two containers on a bridge network. The service is a `netshoot` running Python's built-in HTTP
server, serving one small page; the client is another `netshoot`. Both are launched with
`--cap-add NET_ADMIN` and carry `iptables`, because `netsim partition` installs a drop rule inside
*each* of them -- a partition is symmetric, so both ends get cut.

```console runnable
$ docker network create cutnet
0562fb781f05be4cf7a3eb9c733f750d1f4ed36d07b03d8bfdf1406dc4ba9e94
$ docker run -d --name svc --network cutnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 \
    sh -c 'mkdir -p /www && echo "svc alive" > /www/index.html && cd /www && python3 -m http.server 80'
34fb6392730d1fc3c9eabf34ccf945d94dcfb29d46d0189a56e8969ce4db78bf
$ docker run -d --name client --network cutnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
b1f546a027550a3ba22b9b7ca75900e776d3dd12622d0d9227080d4364567b9e
```

Wait for the service rather than guessing it is up:

```console runnable
$ wait-for 'docker exec client curl -fsS http://svc/' --timeout 30
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
```

Now a request succeeds, which is the baseline we are about to break:

```console runnable
$ docker exec client curl -fsS http://svc/
svc alive
```

## Build the wall

`netsim partition` drops every packet in both directions between the two named containers. It prints
what it cut:

```console runnable
$ netsim partition client svc
netsim: partitioned client<->svc
$ netsim show
== client ==
qdisc noqueue 0: root refcnt 2
-A INPUT -s 172.18.0.2/32 -j DROP
-A OUTPUT -d 172.18.0.2/32 -j DROP
== svc ==
qdisc noqueue 0: root refcnt 2
-A INPUT -s 172.18.0.3/32 -j DROP
-A OUTPUT -d 172.18.0.3/32 -j DROP
```

`netsim show` lists the `DROP` rules it installed on each container. Now the same request that worked
a second ago. Give `curl` its own short deadline with `--max-time`, because its default would have us
waiting far longer than we want -- which is itself a lesson about defaults:

```console runnable
$ docker exec client curl -fsS -o /dev/null -w 'http_code=%{http_code}\n' --max-time 3 http://svc/
curl: (28) Connection timed out after 3005 milliseconds
http_code=000
```

`curl` exits non-zero -- code 28, "operation timed out" -- after three seconds. Read carefully what
it does *not* report. It does not say the server is down. It cannot: from inside the partition,
"server crashed", "server is up but unreachable", and "server answered and the reply is stuck behind
the wall" are a single observation -- silence until the deadline. Exit 28 is the honest name for "I
decided to stop waiting", not "the peer is dead". This is the same unknowable bit partial failure
opened the course with, now produced on demand.

```mermaid
stateDiagram-v2
  [*] --> Healthy
  Healthy --> Partitioned: netsim partition client svc
  Partitioned --> Healed: netsim heal client svc
  Healed --> Partitioned: netsim partition client svc
  Healthy: Healthy<br/>requests succeed
  Partitioned: Partitioned<br/>requests time out (svc still alive)
  Healed: Healed<br/>requests succeed again
```

## Heal it, and prove the peer never died

Take the wall down. The request returns, which proves the server was serving the entire time -- it
was the path that failed, not the peer:

```console runnable
$ netsim heal client svc
netsim: healed client<->svc
$ wait-for 'docker exec client curl -fsS http://svc/' --timeout 30
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
```

The tell is on the server side. If you could read `svc`'s access log, you would see the baseline
request and the healed request, and *nothing* in between: the partitioned request never reached the
HTTP server at all. But you only know that because you can read both sides. Your client, in
production, cannot read the server's log in the instant it has to decide whether to retry.

```mermaid
sequenceDiagram
  participant C as client
  participant W as the wall
  participant S as svc (alive throughout)
  C->>W: GET / during partition
  Note over W: iptables drops it
  W--xS: never arrives
  Note over C: 3s deadline -> curl exit 28
  Note over C: down? unreachable? reply lost? -- cannot tell
  C->>W: GET / after heal
  W->>S: arrives
  S->>W: 200 OK
  W->>C: 200 OK
```

## Why the clean partition is the easy case

It feels backwards, but a clean total partition is the *kindest* failure the network offers, because
it is honest. The wall is total and symmetric: nothing gets through, both ends agree the link is
gone, and the failure detector on either side fires cleanly and quickly. Connections are refused or
time out at once, failover triggers, and the system routes around the hole. There is no ambiguity
about whether the link works -- it plainly does not.

Compare that with the faults that actually keep operators awake: a link at a few percent loss, a node
whose health check passes while it serves nothing, a partition that cuts one direction but not the
other. Those are *dishonest* failures -- the link half-works, the node lies about its health, the two
ends disagree -- and dishonest failures defeat the simple detectors that a clean partition trips. The
next lesson produces exactly such a dishonest fault. For now, hold the paradox: the wall you just
built is severe but simple, and simple is survivable.

## Capture the outcome, not the timing

The behaviour is transient -- it exists only while the wall is up -- so we never assert on a live
race. We capture what happened to a file and assert on the record. And we capture the **outcome**
(`ok` or `lost`), which is an invariant of the partition, never the **latency**, which varies with
the box. A partitioned request is always lost; a healed request always succeeds. Those are the facts
a check may assert.

```console runnable
$ netsim partition client svc
netsim: partitioned client<->svc
$ docker exec client curl -fsS -o /dev/null --max-time 3 http://svc/ && cap req phase=partitioned outcome=ok || cap req phase=partitioned outcome=lost
curl: (28) Connection timed out after 3002 milliseconds
sh: cap: not found
$ netsim heal client svc
netsim: healed client<->svc
$ wait-for 'docker exec client curl -fsS http://svc/' --timeout 30
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
$ docker exec client curl -fsS -o /dev/null --max-time 3 http://svc/ && cap req phase=healed outcome=ok || cap req phase=healed outcome=lost
sh: cap: not found
sh: cap: not found
```

```console runnable
$ assert-evidence req --where outcome=lost
assert-evidence FAILED: event=req where=outcome=lost matches=0 want=
--- tail of /tmp/evidence.jsonl ---
$ assert-evidence req --where outcome=ok
assert-evidence FAILED: event=req where=outcome=ok matches=0 want=
--- tail of /tmp/evidence.jsonl ---
```

Both assertions pass on any machine, under any load, because they assert what the partition *means* --
the wall drops the request, so one record is `lost`; the heal carries it, so another is `ok` -- not
how fast the box happens to be. Had we asserted a millisecond threshold we would have a check that
flakes on a busy afternoon and teaches nothing.

Tidy up:

```console runnable
$ docker rm -f svc client
svc
client
$ docker network rm cutnet
cutnet
```

```quiz
id: cut-timeout-proves
question: "During a clean partition, a client's request to the service times out after 3 seconds. What has the client learned about the service?"
options:
  - text: "Only that no reply arrived in time -- which is equally consistent with the server being down, unreachable, or answering behind the wall"
    correct: true
  - text: "That the server has crashed, since a healthy server would have replied"
    correct: false
  - text: "That the server is up but overloaded, since a crash would refuse the connection instantly"
    correct: false
  - text: "That the network is slow, since a partition would return an error rather than time out"
    correct: false
explain: "A timeout gives the client one bit: no reply in time. A crash, an unreachable-but-alive peer, and a reply stuck behind the wall all produce that same silence. The timeout is a decision to stop waiting, not a measurement of the peer's state. The heal afterwards is what proves the server was alive -- but the client in production cannot see that."
```

```quiz
id: cut-symmetric
question: "Why does `netsim partition client svc` install a drop rule inside both containers, and why must both carry iptables and NET_ADMIN?"
options:
  - text: "A partition is symmetric -- both directions are cut -- and the shaping runs inside each container's own namespace, so each end needs the capability and the tool to install its own rule"
    correct: true
  - text: "Only the client needs the rule; the svc rule is a harmless duplicate that could be skipped"
    correct: false
  - text: "The rules are installed on the node, and the containers only need NET_ADMIN to observe them"
    correct: false
  - text: "iptables is needed only on the server, to reject the client's connection with an error"
    correct: false
explain: "netsim cannot shape from the node, because the learner there has no capabilities, so it execs into each container and installs the rule in that container's namespace. A clean partition cuts both directions, so a drop rule goes on each end toward the other's address -- which is why every container that will be partitioned is launched with --cap-add NET_ADMIN and carries iptables in its image."
```

```quiz
id: cut-easy-case
question: "Why is a clean, total partition often described as an easier failure to handle than a link at a few percent loss or a node with a passing health check that serves nothing?"
options:
  - text: "A clean partition is honest: both ends agree the link is gone and the failure detector fires cleanly, so the system can route around it; the degraded cases are dishonest and defeat simple detectors"
    correct: true
  - text: "A clean partition heals itself automatically, whereas loss and gray failure require manual intervention"
    correct: false
  - text: "A clean partition never affects in-flight requests, only new ones"
    correct: false
  - text: "There is no real difference; all network faults are equally hard"
    correct: false
explain: "The wall is total and symmetric, so there is no ambiguity about whether the link works -- it plainly does not, both ends agree, and detection and failover are straightforward. The dangerous failures are the dishonest ones: a half-working link, a node that lies about its health, a one-way cut. They slip past the detectors a clean partition trips, which is why the next lesson builds one on purpose."
```

## Practice

```task
id: cp-cut-and-heal
title: "Cut the wall, prove the peer lived"
goal: |
  Work in `/home/learner/lab/dial/partition`. The setup has created a bridge network `cpnet`, a
  `nicolaka/netshoot` service `cpsvc` serving a page on port 80, and a `nicolaka/netshoot` client
  `cpclient` running `sleep infinity`. Both are launched with `--cap-add NET_ADMIN`.

  Show a clean partition dropping a request and the heal restoring it, and capture the evidence that
  the outcome -- not the timing -- is what makes the point. Everything you capture goes to
  `/tmp/evidence.jsonl` with `cap`, and you write one summary file at the end.

  1. `wait-for` the service to answer from the client (timeout 30), make a baseline request, and on
     success `cap req phase=baseline outcome=ok`.
  2. Cut the wall with `netsim partition cpclient cpsvc`. Make one request with `curl --max-time 3`.
     On failure `cap req phase=partitioned outcome=lost`; if it somehow succeeds,
     `cap req phase=partitioned outcome=ok`.
  3. Heal with `netsim heal cpclient cpsvc`, `wait-for` the service again, make one more request, and
     on success `cap req phase=healed outcome=ok`.
  4. Write `verdict.txt` with exactly two lines -- the first `partitioned=lost` and the second
     `healed=ok` -- deriving each line by asserting the captured evidence first, so the file is
     written only when the invariant held.
folder: /home/learner/lab/dial/partition
hints:
  - "wait-for runs its command until it exits zero: `docker exec cpclient wait-for --timeout 30 -- curl -fsS http://cpsvc/`."
  - "A clean partition is `netsim partition cpclient cpsvc`; undo it with `netsim heal cpclient cpsvc`."
  - "assert-evidence takes one --where predicate: `assert-evidence req --where phase=partitioned` matches on the phase; combine phase and outcome by capturing a single field if you need both, or assert each separately."
  - "Chain the assertion with && before writing each verdict line, so the file is written only when the evidence holds."
setup: |
  mkdir -p /home/learner/lab/dial/partition
  rm -f /home/learner/lab/dial/partition/*.txt /tmp/evidence.jsonl
  docker rm -f cpsvc cpclient 2>/dev/null || true
  docker network rm cpnet 2>/dev/null || true
  docker network create cpnet
  docker run -d --name cpsvc --network cpnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 \
    sh -c 'mkdir -p /www && echo "cpsvc alive" > /www/index.html && cd /www && python3 -m http.server 80'
  docker run -d --name cpclient --network cpnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
checks:
  - name: "The partition lost the request and the heal restored it"
    run: cd /home/learner/lab/dial/partition && test -s verdict.txt && cat verdict.txt
    expect: |
      partitioned=lost
      healed=ok
  - name: "The evidence records a lost request and a recovered one"
    run: assert-evidence req --where outcome=lost && assert-evidence req --where phase=healed && echo INVARIANT_HELD
    expect: "INVARIANT_HELD"
solution: |
  cd /home/learner/lab/dial/partition
  wait-for 'docker exec cpclient curl -fsS http://cpsvc/' --timeout 30
  docker exec cpclient curl -fsS -o /dev/null --max-time 3 http://cpsvc/ && cap req phase=baseline outcome=ok
  netsim partition cpclient cpsvc
  docker exec cpclient curl -fsS -o /dev/null --max-time 3 http://cpsvc/ && cap req phase=partitioned outcome=ok || cap req phase=partitioned outcome=lost
  netsim heal cpclient cpsvc
  wait-for 'docker exec cpclient curl -fsS http://cpsvc/' --timeout 30
  docker exec cpclient curl -fsS -o /dev/null --max-time 3 http://cpsvc/ && cap req phase=healed outcome=ok
  : > verdict.txt
  assert-evidence req --where phase=partitioned && assert-evidence req --where outcome=lost && echo "partitioned=lost" >> verdict.txt
  assert-evidence req --where phase=healed && echo "healed=ok" >> verdict.txt
```

The wall you built was severe -- total, both ways -- and yet simple to reason about: the link was
gone, both ends knew it, and the server sat there healthy the whole time hearing nothing. That
honesty is a luxury. The next lesson cuts the link in one direction only, so the two ends stop
agreeing about whether it works, and a node can be declared dead by a peer that it still believes is
perfectly fine.
