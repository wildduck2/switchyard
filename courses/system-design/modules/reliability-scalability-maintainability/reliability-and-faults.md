---
id: reliability-and-faults
title: "Reliability and faults"
summary: "A fault is one component deviating from its spec; a failure is the whole system no longer doing its job. Reliability is the art of stopping the first from becoming the second. This lesson draws that line precisely, works through the three kinds of fault DDIA names, and then makes the distinction concrete: you stand up a tiny replicated service, kill one of its backends, and measure that the service as a whole keeps answering. The fault is real; the failure never happens, and the evidence proves it."
minutes: 34
objectives:
  - Define a fault and a failure precisely, and explain why reliability is the work of keeping one from becoming the other
  - Name the three classes of fault -- hardware, software and human -- and say why software and human faults correlate in ways hardware faults do not
  - Explain why a fault-tolerant system deliberately triggers faults rather than waiting for them
  - Stand up a replicated service, inject a fault into it, and measure that the system tolerated it
  - State the invariant that separates "degraded" from "failed", and read it off captured evidence
sources:
  - title: "Designing Data-Intensive Applications, Chapter 1: Reliable, Scalable, and Maintainable Applications"
    url: https://dataintensive.net/
  - title: "Google SRE Book, Chapter 3: Embracing Risk"
    url: https://sre.google/sre-book/embracing-risk/
resources:
  - title: "Principles of Chaos Engineering"
    url: https://principlesofchaos.org/
    kind: reference
    note: "The case for injecting faults in production on purpose, from the team that built Chaos Monkey."
  - title: "Why Do Computers Stop and What Can Be Done About It? (Jim Gray, 1985)"
    url: https://www.hpl.hp.com/techreports/tandem/TR-85.7.pdf
    kind: reference
    note: "The paper that named Heisenbugs and argued that most faults in a well-run system are transient and operational, not hardware."
---

Two words get used as if they meant the same thing, and almost every muddled conversation about
reliability comes from the fact that they do not. A **fault** is one component of a system behaving
in a way its specification says it should not: a disk returns a wrong byte, a process runs out of
memory and is killed, a request arrives with a field no code expected, an operator runs the right
command against the wrong database. A **failure** is the system as a whole stopping doing the thing
the user needs it to do.

The entire discipline lives in the gap between those two words. A fault is local; a failure is
global. A system is reliable not because faults do not happen in it -- they happen constantly, at
the scale of thousands of machines they happen every few minutes -- but because its faults do not
turn into failures. Reliability is the engineering of that gap: you assume every component will
eventually misbehave, and you build the system so that when one does, the others carry the load and
the user never finds out.

```mermaid
flowchart LR
  F["Fault<br/>(one component off-spec)"] --> G{"Does it<br/>propagate?"}
  G -->|"tolerated"| D["Degraded<br/>(still serving)"]
  G -->|"propagates"| X["Failure<br/>(system not serving)"]
  D -->|"recovered"| H["Healthy"]
```

Notice that "degraded" is a win, not a loss. A system running on one backend instead of two, slower
than usual, is tolerating a fault exactly as designed. The line you care about is the one between
degraded and failed, and this lesson is going to make you draw it with a measurement rather than a
feeling.

## You cannot drive faults to zero, so you tolerate them instead

The naive goal is to prevent faults. Buy better disks, write code with fewer bugs, give operators a
checklist. All of that helps, and none of it is reliability, because the fault rate never reaches
zero and the cost of chasing it there is unbounded. A disk with a published mean time to failure of
fifty years, in a fleet of ten thousand, gives you a dead disk roughly every other day. You will
not out-engineer that with a better disk. You engineer around it.

So the goal is not a fault-free system but a **fault-tolerant** one: a system that continues to meet
its spec in the presence of certain faults. The word "certain" is load-bearing. No system tolerates
every fault -- a system that tolerates the loss of one data centre does not thereby tolerate a bug
that corrupts every replica at once. Part of designing for reliability is writing down which faults
you intend to survive, because that list is a promise you can test, and the faults not on it are
risks you have chosen to accept. The Google SRE book makes this explicit with error budgets: perfect
reliability is the wrong target because it is infinitely expensive and the user cannot tell 99.99%
from 100%, so you pick a number, spend the gap on moving faster, and treat the budget as the thing
you manage.

## The three kinds of fault

DDIA sorts faults into three bins, and the useful part is not the taxonomy but how differently each
one behaves.

**Hardware faults** are the friendly kind. Disks die, RAM flips a bit, a power supply fails, someone
unplugs the wrong cable. They are mostly independent -- this disk dying tells you almost nothing
about whether that disk is about to -- and that independence is what redundancy feeds on. Two disks
in a mirror, two power supplies, two machines: because the faults do not correlate, the probability
that both fail in the same small window is the product of two small numbers, which is a very small
number. For decades redundant hardware was the whole story of reliability.

**Software faults** are the dangerous kind, precisely because they are not independent. A bug that
crashes a process on a certain input will crash *every* process on that input, so your careful
redundancy buys you nothing: all three replicas receive the poison message and all three fall over
within the same second. A memory leak, a runaway retry storm, a cascading timeout, a leap-second
kernel bug -- these are systematic, they lie dormant until a trigger condition arrives, and then
they take the whole fleet at once. This is why "just add another node" is a real answer to hardware
faults and a false comfort against software faults.

**Human faults** are the most common kind. Configuration changes by operators are, in study after
study, the leading cause of outages, ahead of both hardware and software. And like software faults
they correlate: the same operator pushes the same bad config to every region. You do not fix this by
hiring more careful operators, because the error rate of careful humans under pressure at 3 a.m. is
still not zero. You fix it the way you fix the others -- by designing the system so a single bad
action does not become a failure: staged rollouts, quick rollback, config validation, a canary that
catches the bad change on 1% of traffic before it reaches the other 99%.

```mermaid
flowchart TB
  subgraph independent["Hardware: independent"]
    H1["disk A dies"] -.->|"no correlation"| H2["disk B fine"]
  end
  subgraph correlated["Software and human: correlated"]
    S1["poison input"] --> R1["replica 1 down"]
    S1 --> R2["replica 2 down"]
    S1 --> R3["replica 3 down"]
  end
```

The practical lesson: redundancy defends against independent faults and does nothing against
correlated ones. Most of the hard work in reliability is dragging correlated faults toward
independence -- different software versions on different replicas during a rollout, so one bad build
cannot take them all; a schema change that old and new code both accept, so the deploy can be half
done without a failure.

## Why you break it on purpose

Here is the part that sounds backwards the first time. The way you gain confidence that a system
tolerates a fault is to cause the fault, on purpose, and watch. This is chaos engineering, and the
argument for it is airtight once you see it: a fault-tolerance mechanism you have never exercised is
a fault-tolerance mechanism you have no reason to believe works. The failover you configured two
years ago and never triggered is, in expectation, broken -- the DNS TTL is wrong, the standby's
credentials expired, the alert fires to a pager nobody carries. You find all of that out either by
testing it on a Tuesday afternoon with an engineer watching, or by discovering it during the real
outage at 3 a.m. The first is cheaper.

So you inject faults deliberately and often: kill a process, fill a disk, add latency, drop a
region. The measurement you take is always the same shape -- does the fault stay a fault, or does it
become a failure? That is exactly the measurement you are about to make.

## Injecting a fault and measuring the tolerance

You will stand up a service that is reliable by construction: two identical backends behind a load
balancer that retries a dead one. Then you kill a backend and measure that the service as a whole
keeps serving. The fault is real -- a container is genuinely dead. The question is whether it
becomes a failure.

The pieces are three containers on one Docker network: two copies of `traefik/whoami` (a tiny HTTP
server that answers 200 and names itself) and an `nginx` in front configured to try the other
backend whenever one errors.

```console runnable
$ docker network create relnet
8344bcf764f23cf2c6cc09f137bb4bf703685b6cfeadf64c08c860436d3753de
$ docker run -d --name app1 --network relnet traefik/whoami
e8c703d7129ff5a51789571b0714a32290edaad3ce853ee142eb683a28e71ae7
$ docker run -d --name app2 --network relnet traefik/whoami
00412cb807da43dcfd73c3aa961e7d244f06ca8511b8efce8bf2eebf240e5c2a
```

The load balancer config is the whole reliability mechanism in a dozen lines. The `upstream` block
lists both backends; `proxy_next_upstream` is the line that matters, because it tells nginx that an
error from one backend is not an error to return to the client -- it is a cue to try the next
backend. `max_fails=1 fail_timeout=5s` tells nginx to stop sending traffic to a backend after a
single failure, for five seconds, so it stops knocking on a door it knows is shut.

```console runnable
$ cat > /tmp/lb.conf <<'EOF'
events {}
http {
  upstream app {
    server app1:80 max_fails=1 fail_timeout=5s;
    server app2:80 max_fails=1 fail_timeout=5s;
  }
  server {
    listen 80;
    location /healthz { return 200 "ready\n"; }
    location / {
      proxy_pass http://app;
      proxy_connect_timeout 1s;
      proxy_next_upstream error timeout http_502 http_503 http_504;
    }
  }
}
EOF
$ docker run -d --name lb --network relnet -p 8080:80 -v /tmp/lb.conf:/etc/nginx/nginx.conf:ro nginx
3c6df7c4b48ccea5e0ebc952b58f9d7602f274d35f76b5db661fa8f502ba76bb
```

Before you measure anything, wait for the service to actually be up. A fixed `sleep` here is a bet
on how fast your machine pulls and starts an image today, and it is the wrong bet half the time.
`wait-for` polls the readiness endpoint until it answers or the timeout runs out, and prints what it
last saw if it gives up, so a slow start is a slow pass rather than a flaky failure.

```console runnable
$ wait-for --timeout 30 "curl -fsS http://localhost:8080/healthz"
```

Now take a baseline: fire some requests while both backends are healthy, and record the outcome of
each one. `cap` appends one JSON object per call to `/tmp/evidence.jsonl`, which is how you turn
transient behaviour -- a request that happened and is gone -- into a durable fact you can assert on
later.

```console runnable
$ for i in $(seq 1 20); do code=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/); [ "$code" = 200 ] && cap request phase=before outcome=ok || cap request phase=before outcome=fail; done
```

Then inject the fault. `docker kill` sends SIGKILL, so `app1` dies instantly with no chance to
drain -- the rudest possible version of a backend vanishing, which is exactly what a crash or a
yanked cable looks like. Record that you did it.

```console runnable
$ docker kill app1
app1
$ cap fault kind=kill target=app1
```

Now measure again, with one backend dead, and record each outcome under a new phase:

```console runnable
$ for i in $(seq 1 40); do code=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/); [ "$code" = 200 ] && cap request phase=during outcome=ok || cap request phase=during outcome=fail; done
```

The claim you are testing is an invariant, not a number. You do not assert "100% of requests
succeeded" -- that varies with timing, and the first request after the kill may catch nginx before
it has marked `app1` down and come back on a retry. You assert the thing that actually defines
tolerance: **during the fault, the system was still serving.** At least one request in the `during`
phase returned 200. If that holds, the fault stayed a fault. If every `during` request had failed,
the fault had become a failure, and no amount of averaging would save it.

```console runnable
$ assert-evidence request --where phase=during --where outcome=ok && echo tolerated
assert-evidence ok: event=request where=outcome=ok matches=60
tolerated
```

That `tolerated` is the whole lesson in one word. A dead backend, and the service answered anyway.

```task
id: rf-inject-and-measure
title: "Kill a backend and prove the service survived"
goal: |
  Work in `/home/learner/lab/reliability/inject`. The setup has built the three-container service
  from the lesson -- `app1` and `app2` behind the `lb` load balancer on port 8080 -- and has already
  waited for it to be ready.

  Your job is to inject a fault and capture the evidence that the service tolerated it:

  1. Fire 20 requests at `http://localhost:8080/` while both backends are healthy, recording each
     as `cap request phase=before outcome=ok` (or `outcome=fail` on any non-200).
  2. Kill `app1` with `docker kill`, and record the fault as `cap fault kind=kill target=app1`.
  3. Fire 40 more requests, recording each as `cap request phase=during outcome=...`.

  The checks assert the invariants: the fault was injected, the backend is genuinely dead, and the
  service kept serving through the fault. Do not assert a success rate -- timing makes it vary.
folder: /home/learner/lab/reliability/inject
setup: |
  mkdir -p /home/learner/lab/reliability/inject
  : > /tmp/evidence.jsonl
  docker rm -f app1 app2 lb >/dev/null 2>&1 || true
  docker network rm relnet >/dev/null 2>&1 || true
  docker network create relnet >/dev/null
  docker run -d --name app1 --network relnet traefik/whoami >/dev/null
  docker run -d --name app2 --network relnet traefik/whoami >/dev/null
  cat > /tmp/lb.conf <<'EOF'
  events {}
  http {
    upstream app {
      server app1:80 max_fails=1 fail_timeout=5s;
      server app2:80 max_fails=1 fail_timeout=5s;
    }
    server {
      listen 80;
      location /healthz { return 200 "ready\n"; }
      location / {
        proxy_pass http://app;
        proxy_connect_timeout 1s;
        proxy_next_upstream error timeout http_502 http_503 http_504;
      }
    }
  }
  EOF
  docker run -d --name lb --network relnet -p 8080:80 -v /tmp/lb.conf:/etc/nginx/nginx.conf:ro nginx >/dev/null
  wait-for --timeout 30 "curl -fsS http://localhost:8080/healthz"
hints:
  - "curl -s -o /dev/null -w '%{http_code}' prints just the status code, which is all you need to decide ok vs fail."
  - "docker kill sends SIGKILL; the container is gone the instant the command returns, so you can start the during-phase loop right after."
  - "The during loop should be longer than the before loop so there is plenty of evidence even if the first request or two catch nginx mid-failover."
checks:
  - name: "The fault was recorded"
    run: assert-evidence fault --where kind=kill --where target=app1 && echo injected
    expect: injected
  - name: "The backend is really dead"
    run: docker inspect -f '{{.State.Running}}' app1
    expect: "false"
  - name: "The service served through the fault"
    run: assert-evidence request --where phase=during --where outcome=ok && echo tolerated
    expect: tolerated
  - name: "A baseline was taken first"
    run: assert-evidence request --where phase=before --where outcome=ok && echo baseline
    expect: baseline
solution: |
  cd /home/learner/lab/reliability/inject
  for i in $(seq 1 20); do
    code=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/)
    [ "$code" = 200 ] && cap request phase=before outcome=ok || cap request phase=before outcome=fail
  done
  docker kill app1
  cap fault kind=kill target=app1
  for i in $(seq 1 40); do
    code=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/)
    [ "$code" = 200 ] && cap request phase=during outcome=ok || cap request phase=during outcome=fail
  done
```

## What the measurement does and does not prove

You proved the service tolerated the loss of one backend. You did not prove it tolerates everything,
and it is worth being honest about the edges, because this is exactly where "it's fault-tolerant"
turns into a false promise.

You did not prove it tolerates the loss of *both* backends -- that is a failure, by design, and no
retry saves you from having nowhere to retry to. You did not prove it tolerates a backend that is
*slow* rather than dead; a backend that accepts the connection and then hangs is a nastier fault
than one that refuses it, because nginx waits on it, and tolerating that needs timeouts tuned for
it, which is its own lesson later in the course. And you did not prove it tolerates a correlated
fault: if the reason `app1` died was a bug in the whoami image, `app2` runs the same image and is
one poison request away from the same death. The redundancy you measured defends against the
independent fault and is blind to the correlated one, exactly as the earlier section warned.

That is not a weakness of the method -- it is the method working. Every fault-tolerance claim is
scoped to a list of faults, and the way you learn the real list is by injecting faults one at a time
and watching where the invariant finally breaks.

## Putting it away

```console runnable
$ docker rm -f app1 app2 lb
app1
app2
lb
$ docker network rm relnet
relnet
$ rm -f /tmp/lb.conf
```

A fault is one component off-spec; a failure is the system off-spec; reliability is the gap between
them, measured and defended. You tolerate faults rather than prevent them because the fault rate
never reaches zero. Hardware faults are independent and redundancy eats them; software and human
faults correlate and redundancy does not. And the only fault-tolerance you can trust is the kind you
have triggered on purpose and watched hold. The next lesson takes the same measuring habit to a
different property -- not "did it keep working" but "how does it behave as the load grows" -- and
shows why scalability is a question, not a yes or no.

```quiz
id: rf-fault-vs-failure
question: "A service runs on two backends behind a retrying load balancer. One backend crashes, the other keeps answering requests, and no user notices. In the vocabulary of this lesson, what happened?"
options:
  - text: "A fault occurred and was tolerated; there was no failure"
    correct: true
  - text: "A failure occurred but it was recovered automatically"
    correct: false
  - text: "Neither a fault nor a failure, because the users were unaffected"
    correct: false
  - text: "A fault and a failure, since one backend stopped working"
    correct: false
explain: "A fault is one component deviating from spec -- the crashed backend. A failure is the system as a whole no longer doing its job, which did not happen, because the other backend carried the load. Reliability is precisely this: faults that do not become failures. The fact that users were unaffected is the definition of tolerance, not evidence that nothing happened."
```

```quiz
id: rf-correlation
question: "You run three identical replicas of a service for reliability. Which kind of fault does this redundancy defend against least?"
options:
  - text: "A software bug that crashes the process on a particular input"
    correct: true
  - text: "A disk failing on one of the three machines"
    correct: false
  - text: "A power supply dying in one rack"
    correct: false
  - text: "A single machine losing network connectivity"
    correct: false
explain: "Redundancy works by independence: the chance that two independent components fail in the same instant is the product of two small numbers. A software bug is not independent -- the same poison input reaches all three replicas and crashes all three at once, so three copies buy you nothing against it. Hardware faults (disk, power, network on one machine) are roughly independent, which is exactly why extra machines help with them."
```

```quiz
id: rf-chaos
question: "Why do teams that care about reliability deliberately kill processes and cut networks in a running system?"
options:
  - text: "A fault-tolerance mechanism that is never exercised cannot be trusted to work when a real fault hits"
    correct: true
  - text: "Injecting faults makes the remaining components faster by shedding load"
    correct: false
  - text: "It is required to drive the fault rate of the system to zero"
    correct: false
  - text: "Real faults are so rare that they must be simulated to meet uptime targets"
    correct: false
explain: "Failover paths, standby credentials, alert routing and retry logic all rot silently when unused. The only way to know a tolerance mechanism works is to trigger the fault it defends against and watch it hold -- cheaply, on a Tuesday, with an engineer watching, instead of expensively at 3 a.m. during the real thing. You cannot drive the fault rate to zero, and injecting faults does not make anything faster; it buys justified confidence."
```

```quiz
id: rf-invariant
question: "In the lab you fire 40 requests while one backend is dead. Why assert 'at least one during-phase request returned 200' rather than 'at least 95% returned 200'?"
options:
  - text: "The invariant that defines tolerance is that the system kept serving; a success rate is a value that varies with timing and would make the check flaky"
    correct: true
  - text: "Ninety-five percent is too strict; the real target for a tolerated fault is always above 99%"
    correct: false
  - text: "curl cannot measure a percentage, only individual status codes"
    correct: false
  - text: "A percentage would pass even when the system had completely failed"
    correct: false
explain: "A check should assert an invariant, not a value that moves with sandbox state. 'The system was still serving during the fault' is the property that separates degraded from failed, and it is true or false regardless of exact timing. A fixed percentage depends on how fast nginx marked the dead backend down and how many requests caught it mid-failover, so it would fail intermittently without the system being any less reliable."
```
