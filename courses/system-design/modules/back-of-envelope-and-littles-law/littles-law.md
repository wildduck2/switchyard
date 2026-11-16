---
id: littles-law
title: "Little's law"
summary: "One formula sizes almost every queue, pool and buffer you will ever build: L = lambda * W, the average number of things in a system equals the rate they arrive times the time each one stays. It assumes almost nothing, which is why it holds for a connection pool, a thread pool, a Kafka partition and a checkout line alike. This lesson derives the intuition, uses it to size a connection pool, separates open systems from closed ones, and then checks the law against a real measurement on the box: drive a server with a fixed number of clients and watch lambda * W land on that number."
minutes: 32
objectives:
  - State Little's law, its three quantities and their units, and the handful of assumptions it needs
  - Size a connection pool and a queue from an arrival rate and a service time, with headroom
  - Tell an open system from a closed one, and explain why a closed loop pins L to the client count
  - Measure lambda and W under load and confirm lambda * W equals the offered concurrency
  - Explain why a pool smaller than lambda * W turns into a queue, and where the wait goes
sources:
  - title: "Little, J. D. C. (1961). A Proof for the Queuing Formula L = lambda W. Operations Research 9(3)."
    url: https://www.jstor.org/stable/167570
  - title: "Designing Data-Intensive Applications, 2nd ed., Chapter 1: Reliable, Scalable, and Maintainable Applications"
    url: https://dataintensive.net/
resources:
  - title: "Little & Graves, Little's Law (chapter, with a readable proof)"
    url: https://www.mit.edu/~sgraves/www/papers/Little's%20Law-Published.pdf
    kind: reference
  - title: "Gunther, N. The Practical Performance Analyst (Little's law in capacity planning)"
    url: https://www.perfdynamics.com/
    kind: reference
---

There is one formula worth memorizing before any other in this course, because it sizes queues,
connection pools, thread pools, buffers, in-flight request limits and checkout lines with the same
three letters. It is Little's law:

```
L = lambda * W
```

The average number of items in a system (`L`) equals the average rate they arrive (`lambda`) times
the average time each one spends inside (`W`). That is the whole thing. It is not an approximation
and it is not a model of anything in particular -- it is an accounting identity about any boundary
you can draw a box around, as true for a database connection pool as for the queue at a coffee shop.

The reason it is worth more than a faster formula is that it needs almost no assumptions. It does
not care what the arrival pattern is, whether service is first-in-first-out or random, how many
servers there are, or what the distribution of service times looks like. It needs only that the
system is stable over the window you average across -- that on average as many things leave as
arrive, so the box is neither filling up forever nor draining to empty. Given that, the three
long-run averages are locked together, and if you know two of them you know the third.

## The three quantities, and their units

The units are where most mistakes live, so pin them down first.

- `lambda` is a **rate**: items per unit time. Requests per second, messages per second, customers
  per minute. Call it throughput when it helps.
- `W` is a **time**: how long one item stays in the box, start to finish. Seconds, milliseconds.
  This is the full residence time, including any time spent waiting, not just the time being
  served.
- `L` is a **count**: a dimensionless number of items inside the box at a typical instant. Open
  connections, queued messages, customers in the shop.

The units have to cancel. If `lambda` is 500 requests per second and `W` is 0.02 seconds, then
`L = 500 * 0.02 = 10` requests in flight, and the seconds cancel to leave a pure count. Get `W` in
milliseconds and forget to convert and you are off by a thousand, which is the single most common
back-of-the-envelope error in this whole part.

## Draw the box, then read off the law

The only skill in applying Little's law is drawing the box in the right place. Everything that is
inside the box at an instant counts toward `L`; `W` is measured from crossing in to crossing out;
`lambda` is the rate across the boundary.

```mermaid
flowchart LR
  A["arrivals<br/>lambda items/sec"] -->|cross in| B
  subgraph BOX["the system (average L items inside)"]
    B["queue (waiting)"] --> C["server (being served)"]
  end
  C -->|cross out| D["departures<br/>lambda items/sec (in steady state)"]
```

If you put the box around the queue only, `L` is the number waiting and `W` is the waiting time. Put
it around the server only and `L` is the number being served -- which is also the utilization times
the number of servers -- and `W` is the service time. Put it around both and `L` is everything in
flight and `W` is the total response time. Same law, three different boxes, three different answers,
all consistent. When someone's capacity math is wrong it is almost always because they drew the box
in one place and measured `W` in another.

## Sizing a connection pool

Here is the law earning its keep. You have a service that makes 500 database queries per second, and
each query holds a connection for an average of 20 ms (it runs, it waits on the server, it reads the
result, then it goes back to the pool). How many connections does the pool need?

Draw the box around the pool. An item is a borrowed connection; it arrives when a query checks one
out and departs when the query returns it. So `lambda = 500/s` and `W = 0.02 s`, and:

```
L = 500 * 0.02 = 10 connections held on average
```

Ten is the **average**. A pool sized at exactly ten will spend half its life empty of spare
connections, because real arrivals cluster and real service times vary, so the instantaneous count
swings above and below ten constantly. The average is the floor, not the target. You size the pool
above `L` by a margin that covers the variance -- a common rule of thumb is to leave enough headroom
that you are not blocking at the 99th percentile, which for bursty traffic can mean two to three
times `L`. The law gives you the number you build around; the variance tells you how much to add.

What it also tells you, flatly, is that a pool of five cannot serve this load. If connections only
free up ten-at-a-time-on-average and you have five slots, queries queue for a connection, their `W`
goes up (now it includes the wait for a slot), and -- because `W` went up while `lambda` is fixed by
your callers -- the required `L` goes up too. The system finds its new equilibrium by making every
query slower. That is the trap: an undersized pool does not drop load, it hides the shortage inside
latency, and you find it in a p99 graph, not an error rate.

## Open systems and closed systems

There is one distinction you must keep straight, because it changes which quantity is the cause and
which is the effect.

In an **open system**, arrivals come from outside and do not care what the system is doing. Users hit
your API; they do not wait politely for the previous request to finish before sending the next.
Here `lambda` is fixed by the world, `W` is whatever the system produces under that load, and `L`
follows. If the system slows down, `L` climbs -- more requests pile up in flight -- but `lambda` does
not fall, because the users are not watching your queue depth. Open systems can be driven past their
capacity, and when they are, `W` and `L` run away.

In a **closed system**, there is a fixed population of clients, and each one waits for its response
before sending the next request. A load test with 50 threads in a loop is closed: there are never
more than 50 requests in flight, because the 51st cannot exist until one of the 50 comes back. Here
the population is fixed, so `L` is pinned -- if every client is always either waiting for a response
or thinking for a fixed time, the number in flight is just the client count -- and `lambda` is the
effect. Slow the system down and `lambda` falls while `L` stays put.

```mermaid
stateDiagram-v2
  [*] --> Sending
  Sending --> InFlight: request sent
  InFlight --> Thinking: response received
  Thinking --> Sending: after think time
  note right of InFlight
    One closed client is in exactly
    one state at a time. With C clients
    and zero think time, L = C always.
  end note
```

This matters for two reasons. First, benchmarks lie about open-system behaviour: a closed load test
can never show you the runaway `W` that an open system suffers past capacity, because the closed
test throttles itself. Second, the closed case gives us a clean, machine-independent way to *check*
Little's law, which is the lab below. With `C` clients looping with no think time, `L = C` exactly,
so the law predicts `lambda * W = C` no matter how fast or slow the box is. We can measure `lambda`
and `W` and watch their product land on `C`.

## A note on utilization

One more reading of the law, because it explains why systems fall off a cliff rather than sliding.
Put the box around the servers only. If there are `c` servers and each busy server holds exactly one
item, then `L` at the server is the number of busy servers, which is `c` times the utilization
`rho`. So `rho = lambda * S / c`, where `S` is the service time. Utilization is just Little's law
read at the server, and it is bounded by one: you cannot have more than `c` servers busy. As
`lambda` pushes `rho` toward one, the queue in front of the servers -- a different box -- grows
without bound, and that growth is what the queueing-theory module turns into the hockey-stick
latency curve. For now the point is only that Little's law at the server tells you the ceiling, and
Little's law at the queue tells you the pain before it.

## Check it against the box

Enough on paper. Build a server with a known residence time, drive it with a fixed number of
looping clients, measure `lambda` and `W`, and confirm `lambda * W` equals the client count. Because
the loop is closed, that product is pinned to the client count on any machine, so the check is an
invariant, not a number that drifts with how loaded your sandbox is today.

Make a working directory and write a tiny threaded server. Each request sleeps for a fixed delay, so
its service time is known, and the server threads so concurrent requests really do overlap:

```console runnable
$ mkdir -p /home/learner/lab/littles && cd /home/learner/lab/littles
$ cat > server.py <<'PY'
import http.server, socketserver, time, os
DELAY = float(os.environ.get("DELAY", "0.05"))
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        time.sleep(DELAY)
        self.send_response(200); self.end_headers(); self.wfile.write(b"ok")
    def log_message(self, *a):
        pass
class Srv(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True
Srv(("127.0.0.1", 8080), H).serve_forever()
PY
$ DELAY=0.05 python3 server.py & echo started pid $!
[1] 68075
started pid 68075
```

Do not race the server. Wait for it to answer before you load it -- `wait-for` polls the command you
give it until it succeeds or it times out, and prints what it last saw if it gives up, so a check
never sleeps a fixed guess:

```console runnable
$ cd /home/learner/lab/littles
$ wait-for curl -sf http://127.0.0.1:8080/
```

Now the closed-loop driver. It starts `C` threads, each of which hammers the server in a tight loop
for `T` seconds, counting completions and summing response times. At the end it prints the client
count, the measured throughput `lambda`, the mean response time `W`, and their product:

```console runnable
$ cd /home/learner/lab/littles
$ cat > drive.py <<'PY'
import sys, time, threading, urllib.request
C = int(sys.argv[1]); T = float(sys.argv[2])
end = time.time() + T
count = 0; total = 0.0; lock = threading.Lock()
def worker():
    global count, total
    while time.time() < end:
        t0 = time.time()
        urllib.request.urlopen("http://127.0.0.1:8080/").read()
        dt = time.time() - t0
        with lock:
            count += 1; total += dt
ts = [threading.Thread(target=worker) for _ in range(C)]
for t in ts: t.start()
for t in ts: t.join()
lam = count / T
w = total / count
print(f"{C} {lam:.2f} {w:.4f} {lam*w:.3f}")
PY
$ python3 drive.py 4 10 > run.out && cat run.out
4 73.60 0.0546 4.015
```

Read the four numbers out, decide whether the law held to within fifteen percent (the slack absorbs
warm-up and timing granularity, not machine speed -- the identity itself is exact), and record the
whole thing as one line of evidence. `cap` appends one JSON object per call to `/tmp/evidence.jsonl`,
which is how this course pins down anything transient:

```console runnable
$ cd /home/learner/lab/littles
$ C=$(cut -d' ' -f1 run.out); LAM=$(cut -d' ' -f2 run.out); W=$(cut -d' ' -f3 run.out); PROD=$(cut -d' ' -f4 run.out)
$ HOLDS=$(awk -v p="$PROD" -v c="$C" 'BEGIN{d=p-c; if(d<0)d=-d; print (d/c<=0.15)?"yes":"no"}')
$ cap little c="$C" lambda="$LAM" w="$W" product="$PROD" holds="$HOLDS"
$ cat /tmp/evidence.jsonl
{"t":1794611629767,"event":"little","c":4,"lambda":73.60,"w":0.0546,"product":4.015,"holds":"yes"}
```

The number to look at is `product` against `c`. With four clients looping, four requests are always
in flight, so `L = 4`, and the server's throughput and mean latency arrange themselves so that
`lambda * W = 4` whatever the box's absolute speed. If you doubled `DELAY`, `W` would double and
`lambda` would halve, and the product would not move. That invariance is the law.

Stop the server when you are done:

```console runnable
$ pkill -f server.py; echo stopped
stopped
[1]+  Terminated                 DELAY=0.05 python3 server.py
```

```quiz
id: ll-units
question: "A service handles 2,000 requests per second, and each request holds a worker for 50 ms end to end. How many workers are busy on average?"
options:
  - text: "100, from L = 2000 * 0.050"
    correct: true
  - text: "40, from 2000 / 50"
    correct: false
  - text: "100,000, from 2000 * 50"
    correct: false
  - text: "Cannot say without the arrival distribution"
    correct: false
explain: "L = lambda * W with W in seconds: 2000 per second times 0.050 seconds is 100, and the seconds cancel to a pure count. The 40 answer divides instead of multiplying; the 100,000 forgets to convert milliseconds to seconds. Little's law needs no assumption about the arrival distribution, which is exactly why it is the first tool you reach for."
```

```quiz
id: ll-pool
question: "Your pool is sized at exactly L = lambda * W connections and p99 latency is climbing under steady load. What is the most likely cause?"
options:
  - text: "L is the long-run average, so a pool at exactly L runs out of spare connections during normal bursts, and the extra wait for a connection shows up as tail latency"
    correct: true
  - text: "Little's law is only approximate, so the real L is higher and the formula misled you"
    correct: false
  - text: "The pool is too large and connections are timing out while idle"
    correct: false
  - text: "lambda must have dropped, which always raises latency"
    correct: false
explain: "L is an average; the instantaneous count swings above and below it constantly because arrivals cluster and service times vary. A pool at exactly L has no room for the swings, so during bursts queries block waiting for a connection, and that wait is added to W. The law is exact; the mistake is treating the average as the ceiling instead of the floor you add headroom to."
```

```quiz
id: ll-closed
question: "You run a load test with 50 threads, each sending a request and waiting for the reply before sending the next. The system under test slows down badly. What happens to the number of requests in flight?"
options:
  - text: "It stays at 50, because a closed loop cannot have more requests in flight than it has clients; throughput falls instead"
    correct: true
  - text: "It climbs past 50 as requests pile up, the way a real user-facing system would"
    correct: false
  - text: "It drops toward zero because the slow system rejects requests"
    correct: false
  - text: "It is unpredictable without the service-time distribution"
    correct: false
explain: "A closed system has a fixed client population, so L is pinned at the client count (50 with zero think time): the 51st request cannot exist until one of the 50 returns. When the system slows, lambda falls and W rises so that lambda * W stays at 50. This is why a closed load test can never reproduce the runaway in-flight count of an overloaded open system, where arrivals keep coming regardless of queue depth."
```

```task
id: xl-check-littles-law
title: "Drive a server and watch lambda times W land on the client count"
goal: |
  Work in `/home/learner/lab/littles/check`. The setup starts a threaded HTTP server on
  `127.0.0.1:8080` whose every request takes a fixed delay, and drops the driver script next to it.

  Drive the server with a closed loop of EIGHT clients for ten seconds, measure the throughput
  `lambda` and the mean response time `W`, and record one line of evidence for the event `little`
  carrying `c`, `lambda`, `w`, `product` (which is `lambda * W`) and a verdict `holds` that is `yes`
  when `product` is within fifteen percent of the client count and `no` otherwise.

  Because the loop is closed with eight clients, eight requests are always in flight, so L = 8 and
  the law predicts `product` lands on 8 on any machine. Your job is to measure it and prove the law
  held, not to hit a particular throughput.
folder: /home/learner/lab/littles/check
setup: |
  mkdir -p /home/learner/lab/littles/check
  cd /home/learner/lab/littles/check
  rm -f /tmp/evidence.jsonl
  cat > server.py <<'PY'
  import http.server, socketserver, time, os
  DELAY = float(os.environ.get("DELAY", "0.05"))
  class H(http.server.BaseHTTPRequestHandler):
      def do_GET(self):
          time.sleep(DELAY)
          self.send_response(200); self.end_headers(); self.wfile.write(b"ok")
      def log_message(self, *a):
          pass
  class Srv(socketserver.ThreadingTCPServer):
      allow_reuse_address = True
      daemon_threads = True
  Srv(("127.0.0.1", 8080), H).serve_forever()
  PY
  cat > drive.py <<'PY'
  import sys, time, threading, urllib.request
  C = int(sys.argv[1]); T = float(sys.argv[2])
  end = time.time() + T
  count = 0; total = 0.0; lock = threading.Lock()
  def worker():
      global count, total
      while time.time() < end:
          t0 = time.time()
          urllib.request.urlopen("http://127.0.0.1:8080/").read()
          dt = time.time() - t0
          with lock:
              count += 1; total += dt
  ts = [threading.Thread(target=worker) for _ in range(C)]
  for t in ts: t.start()
  for t in ts: t.join()
  lam = count / T
  w = total / count
  print(f"{C} {lam:.2f} {w:.4f} {lam*w:.3f}")
  PY
  fuser -k 8080/tcp 2>/dev/null || true
  DELAY=0.05 python3 server.py >/dev/null 2>&1 &
hints:
  - "Use `wait-for curl -sf http://127.0.0.1:8080/` before you load the server, so you are not racing its startup."
  - "`python3 drive.py 8 10` prints `c lambda w product` on one line; read the fields with cut."
  - "Compute the verdict with awk: holds is yes when abs(product - c)/c <= 0.15. Then `cap little c=... lambda=... w=... product=... holds=...`."
checks:
  - name: "The server answered before the load started"
    run: wait-for curl -sf http://127.0.0.1:8080/ && echo ok
    expect: ok
  - name: "A little event was recorded for eight clients"
    run: assert-evidence little --where c=8 && echo ok
    expect: ok
  - name: "Little's law held: product landed within fifteen percent of the client count"
    run: assert-evidence little --where holds=yes && echo ok
    expect: ok
solution: |
  cd /home/learner/lab/littles/check
  wait-for curl -sf http://127.0.0.1:8080/
  python3 drive.py 8 10 > run.out
  C=$(cut -d' ' -f1 run.out); LAM=$(cut -d' ' -f2 run.out); W=$(cut -d' ' -f3 run.out); PROD=$(cut -d' ' -f4 run.out)
  HOLDS=$(awk -v p="$PROD" -v c="$C" 'BEGIN{d=p-c; if(d<0)d=-d; print (d/c<=0.15)?"yes":"no"}')
  cap little c="$C" lambda="$LAM" w="$W" product="$PROD" holds="$HOLDS"
```

Little's law is the plank the rest of this part stands on. The next lesson gives you the other half
of a good estimate: the latency numbers that tell you what `W` is going to be before you have
measured anything at all.
