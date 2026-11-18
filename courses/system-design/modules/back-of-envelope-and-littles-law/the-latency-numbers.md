---
id: the-latency-numbers
title: "The latency numbers"
summary: "Jeff Dean's latency numbers, updated for modern hardware: the handful of durations -- a cache hit, a memory read, an SSD read, a datacenter round trip, a cross-region round trip -- that let you guess W before you measure it. The point is not the exact nanoseconds, which drift with every hardware generation, but the ratios, which barely move: each tier is roughly a thousand times the one below, and a network round trip is a million times a memory access. This lesson builds the table, scales it to human time so it sticks, draws the speed-of-light floor nobody can buy their way past, and then proves the one lesson that pays the rent -- round trips dominate, so batch them."
minutes: 28
objectives:
  - "Recall the latency tiers by order of magnitude: L1, RAM, SSD, same-datacenter and cross-region round trips"
  - Explain why the ratios are stable even as the absolute numbers fall each hardware generation
  - Separate latency from bandwidth, and name the speed-of-light floor on cross-region round trips
  - Predict which of two designs is faster by counting round trips, not CPU work
  - Measure round-trip amortization on the box and confirm batching beats one-at-a-time by a wide margin
sources:
  - title: "Dean, J. / Norvig, P. -- Latency Numbers Every Programmer Should Know (Teach Yourself Programming in Ten Years)"
    url: https://norvig.com/21-days.html
  - title: "Scott, C. -- Latency Numbers Every Programmer Should Know (interactive, by year)"
    url: https://colin-scott.github.io/personal_website/research/interactive_latency.html
resources:
  - title: "Gregg, B. -- Systems Performance, 2nd edition (latency, USE method, methodology)"
    url: https://www.brendangregg.com/systems-performance-2nd-edition-book.html
    kind: reference
  - title: "Dean, J. & Barroso, L. -- The Tail at Scale (CACM 2013)"
    url: https://research.google/pubs/the-tail-at-scale/
    kind: reference
---

Little's law tells you `L` once you know `lambda` and `W`. But where does `W` come from before you
have built anything? It comes from a table you carry in your head. Jeff Dean's "latency numbers
every programmer should know" are a dozen durations that let you add up the cost of a design on a
napkin -- a cache hit here, a memory read there, a round trip to another machine -- and get within a
factor of a few of the truth. That factor of a few is enough to kill a bad design before it is
built, which is the entire job of this part.

The numbers below are modern (roughly 2020s hardware). Do not memorize the digits. Memorize the
**tiers**, because the digits fall every year and the ratios between tiers do not.

## The table

| Operation | Time | In nanoseconds |
| --- | --- | --- |
| L1 cache reference | 1 ns | 1 |
| Branch mispredict | 3 ns | 3 |
| L2 cache reference | 4 ns | 4 |
| Mutex lock / unlock | 17 ns | 17 |
| Main memory reference (RAM) | 100 ns | 100 |
| Compress 1 KB (Snappy) | 2 us | 2,000 |
| Read 1 MB sequentially from RAM | 3 us | 3,000 |
| SSD random read (4 KB) | 16 us | 16,000 |
| Read 1 MB sequentially from SSD | 50 us | 50,000 |
| Round trip, same datacenter | 500 us | 500,000 |
| Read 1 MB sequentially from disk (HDD) | 2 ms | 2,000,000 |
| Disk (HDD) seek | 5 ms | 5,000,000 |
| Round trip, cross-continent (e.g. CA to NL) | 150 ms | 150,000,000 |

Read it as a ladder of thousands. A cache hit is nanoseconds. A memory read is a hundred
nanoseconds -- call it a tenth of a microsecond. An SSD read is tens of microseconds. A round trip
inside a datacenter is hundreds of microseconds, call it half a millisecond. A round trip across the
planet is a hundred-odd milliseconds. From the top of the table to the bottom is eight orders of
magnitude: the slowest thing here is a hundred million times the fastest.

```mermaid
flowchart TB
  L1["L1 cache: ~1 ns"] --> RAM["main memory: ~100 ns<br/>(~100x L1)"]
  RAM --> SSD["SSD read: ~16 us<br/>(~160x RAM)"]
  SSD --> DC["same-DC round trip: ~500 us<br/>(~30x SSD)"]
  DC --> DISK["HDD seek: ~5 ms<br/>(~10x same-DC RT)"]
  DISK --> WAN["cross-region round trip: ~150 ms<br/>(~30x HDD seek)"]
```

## Why the ratios survive and the numbers do not

Every line in that table has gotten faster over thirty years, but not by the same factor, and that
is the whole reason to learn the ratios. CPU and memory got fast quickly; the speed of light did not
move at all. So the gap between a local computation and a remote round trip has *widened* over time,
not narrowed. An L1 hit went from a few nanoseconds to about one; a cross-continent round trip is
still a hundred-plus milliseconds and always will be, because it is set by physics. The practical
consequence is permanent: anything you can do on the local machine is effectively free compared to
talking to another machine, and talking to a machine in another region is in a category of its own.

That is also why you should resist updating the digits in your head too often. If you remember "RAM
is about 100 ns, SSD is about 100 times that, a datacenter round trip is about 100 times that
again, and a cross-region round trip is a hundred times *that*," you will estimate correctly on
hardware that has not shipped yet, because the tiers are about relationships between physical layers,
not about any one chip.

## Scale it to human time so it sticks

The numbers are too small to feel. Multiply every one by a billion -- pretend one nanosecond is one
second -- and the table turns into a calendar you can actually reason about:

| Operation | Real time | If 1 ns = 1 second |
| --- | --- | --- |
| L1 cache reference | 1 ns | 1 second |
| Main memory reference | 100 ns | ~1.5 minutes |
| SSD random read | 16 us | ~4.4 hours |
| Round trip, same datacenter | 500 us | ~5.8 days |
| Disk seek | 5 ms | ~8 weeks |
| Round trip, cross-continent | 150 ms | ~4.7 years |

Now the design advice is obvious. Grabbing something from a cache is a snap of the fingers. Going to
RAM is a coffee break. Hitting an SSD is "come back after lunch." A round trip within the datacenter
is "see you next week." And a round trip to another continent is leaving for university and coming
back with a degree. When you phrase a design as "it does three cache lookups, then one call to the
database, then one call to the payments provider in another region," the human-scale version makes
it obvious that the one cross-region call is the entire story and the three cache lookups round to
zero.

## Latency is not bandwidth

The single most common confusion in these estimates is treating latency and bandwidth as the same
knob. They are not, and you buy them differently.

- **Latency** is how long one operation takes from start to finish. A round trip to Europe is ~150
  ms no matter how fat the pipe is.
- **Bandwidth** is how much you can move per unit time. A 10 Gbps link moves ten times the bytes of
  a 1 Gbps link in the same second.

You can almost always buy more bandwidth: add links, add disks, add machines, and more bytes flow in
parallel. You usually cannot buy less latency, because the dominant term is distance over the speed
of light. Light in fiber travels about 200,000 km/s -- roughly 5 microseconds per kilometer, and a
round trip is there and back, so about 10 microseconds per kilometer of separation. San Francisco to
New York is about 4,000 km, giving a hard floor near 40 ms round trip before a single router,
queue or retransmit is added; real-world is 60-80 ms. No amount of money moves that floor, because
it is the distance and the speed of light. The only way to cut it is to not make the trip -- cache
closer, replicate to the region, or restructure so the round trip is not on the critical path.

```mermaid
flowchart LR
  A["add a parallel link / disk / node"] --> B["more bandwidth<br/>(buyable)"]
  C["shorten distance / remove the hop"] --> D["less latency<br/>(only way down)"]
  E["speed of light in fiber<br/>~10 us per km round trip"] --> D
```

## The one lesson that pays the rent: count round trips

Because a round trip dwarfs local work by three to six orders of magnitude, the performance of most
real systems is set by **how many round trips are on the critical path**, not by how much CPU they
burn. This is the mechanical-sympathy version of the N+1 query problem, the reason GraphQL
resolvers batch, the reason you denormalize, and the reason a chatty protocol across a WAN is a
disaster while the same protocol in a datacenter is merely wasteful.

Two designs that fetch the same 500 rows: design A makes 500 round trips (one row each); design B
makes one round trip that returns all 500. Even if each round trip is a cheap half-millisecond
inside the datacenter, design A spends 250 ms on round trips alone and design B spends half a
millisecond. The bytes transferred are nearly identical -- the difference is entirely the 499
round trips design A paid for nothing. That is the measurement below.

## Measure it on the box

Serve a small dataset two ways: one row per request, or the whole batch in one request. Fetch 500
rows each way, time both, and confirm one-at-a-time is dramatically slower -- not by a number that
depends on your box, but by a wide ratio that holds anywhere, because the extra cost is 499 round
trips that no amount of CPU speed removes.

Write a server with a single-row endpoint and a batch endpoint:

```console runnable
$ mkdir -p /home/learner/lab/latency && cd /home/learner/lab/latency
$ cat > rows.py <<'PY'
import http.server, socketserver
ROW = b'{"id":0,"name":"row"}\n'
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/batch"):
            body = ROW * 500
        else:
            body = ROW
        self.send_response(200); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a):
        pass
class Srv(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True
Srv(("127.0.0.1", 8097), H).serve_forever()
PY
$ python3 rows.py & echo started pid $!
[1] 69084
started pid 69084
```

Wait for it, then time both patterns. `wait-for` polls until the server answers so you never load a
socket that is not listening yet:

```console runnable
$ cd /home/learner/lab/latency
$ wait-for curl -sf http://127.0.0.1:8097/one
```

The fetcher makes 500 single-row round trips, then one batch round trip, and prints both durations
in milliseconds:

```console runnable
$ cd /home/learner/lab/latency
$ cat > fetch.py <<'PY'
import time, urllib.request
def ms(f):
    t0 = time.time(); f(); return (time.time() - t0) * 1000.0
def seq():
    for _ in range(500):
        urllib.request.urlopen("http://127.0.0.1:8097/one").read()
def batch():
    urllib.request.urlopen("http://127.0.0.1:8097/batch").read()
s = ms(seq); b = ms(batch)
print(f"{s:.1f} {b:.1f}")
PY
$ python3 fetch.py > run.out && cat run.out
144.6 0.3
```

Record the two times and a verdict: batching wins when 500 round trips cost at least ten times the
single batch call. That ratio is the invariant -- it holds on a fast box or a slow one, because both
patterns scale with the same per-trip cost and only the sequential one pays it 500 times:

```console runnable
$ cd /home/learner/lab/latency
$ SEQ=$(cut -d' ' -f1 run.out); BAT=$(cut -d' ' -f2 run.out)
$ WINS=$(awk -v s="$SEQ" -v b="$BAT" 'BEGIN{print (s >= 10*b)?"yes":"no"}')
$ cap roundtrips seq_ms="$SEQ" batch_ms="$BAT" batching_wins="$WINS"
$ cat /tmp/evidence.jsonl
{"t":1794611642076,"event":"roundtrips","seq_ms":144.6,"batch_ms":0.3,"batching_wins":"yes"}
```

The batch call transferred the same 500 rows as the sequential loop; the only difference was 499
round trips, and the ratio makes their cost impossible to miss. Stop the server:

```console runnable
$ pkill -f rows.py; echo stopped
stopped
[1]+  Terminated                 python3 rows.py
```

```quiz
id: ln-ratios
question: "Why is it better to memorize the ratios between latency tiers than the exact nanosecond figures?"
options:
  - text: "The absolute numbers fall with each hardware generation, but the ratios between tiers barely move, so the ratios keep estimating correctly on hardware that does not exist yet"
    correct: true
  - text: "The exact numbers are secret and only the ratios are published"
    correct: false
  - text: "Ratios are easier to multiply than nanoseconds"
    correct: false
  - text: "The ratios are fixed by the SQL standard"
    correct: false
explain: "Different tiers improve at different rates: CPU and memory got much faster over decades while the speed of light, which sets cross-region latency, did not move at all. So the gap between local work and a remote round trip has widened, not narrowed. Remembering 'RAM ~100 ns, SSD ~100x that, same-DC round trip ~100x that, cross-region ~100x that again' estimates correctly across hardware generations because it encodes the physical layers, not one chip."
```

```quiz
id: ln-latency-bandwidth
question: "Your service calls a database in another region and the call is too slow. The network team offers to upgrade the link from 1 Gbps to 10 Gbps. Does that fix it?"
options:
  - text: "No. The problem is round-trip latency, set by distance and the speed of light; more bandwidth moves more bytes per second but does not shorten a single round trip"
    correct: true
  - text: "Yes. Ten times the bandwidth is ten times less latency"
    correct: false
  - text: "Yes, but only for requests larger than 1 MB"
    correct: false
  - text: "No, because bandwidth and latency are the same thing measured in different units"
    correct: false
explain: "Latency and bandwidth are separate knobs bought separately. Bandwidth is bytes per second and you can add it with more links. Latency is how long one trip takes, dominated by distance over the speed of light -- about 10 microseconds per kilometer round trip in fiber -- which no link upgrade changes. The fix is to not make the trip: cache or replicate closer, or take the round trip off the critical path."
```

```quiz
id: ln-count-trips
question: "Design A fetches 500 rows with one request per row; design B fetches all 500 in a single request. Round trips inside this datacenter are about 0.5 ms. Roughly how much faster is B, and why?"
options:
  - text: "About 500x on round-trip time: A pays ~250 ms in 500 round trips while B pays ~0.5 ms, and the bytes transferred are nearly identical"
    correct: true
  - text: "About the same, since both transfer the same number of bytes"
    correct: false
  - text: "B is slower because one large response is harder to parse"
    correct: false
  - text: "Exactly 2x, the usual batching speedup"
    correct: false
explain: "Performance is set by round trips on the critical path, not bytes moved or CPU burned. Design A pays 500 round trips of about 0.5 ms each -- roughly 250 ms -- for the same payload design B gets in one 0.5 ms trip. The 499 extra round trips buy nothing. This is the N+1 query problem, and it is why batching, denormalizing and avoiding chatty protocols across a network matter so much."
```

```task
id: xn-batch-beats-chatty
title: "Prove that one request beats five hundred"
goal: |
  Work in `/home/learner/lab/latency/check`. The setup starts a server on `127.0.0.1:8097` that
  serves one row at `/one` and five hundred rows at `/batch`, and drops a fetcher next to it.

  Fetch the five hundred rows both ways -- five hundred single-row round trips, then one batch
  round trip -- time each in milliseconds, and record one line of evidence for the event
  `roundtrips` carrying `seq_ms`, `batch_ms`, and a verdict `batching_wins` that is `yes` when the
  sequential time is at least ten times the batch time.

  Both ways move the same five hundred rows; the only difference is 499 extra round trips, so the
  batch must win by a wide margin on any machine. Prove it won.
folder: /home/learner/lab/latency/check
setup: |
  mkdir -p /home/learner/lab/latency/check
  cd /home/learner/lab/latency/check
  rm -f /tmp/evidence.jsonl
  cat > rows.py <<'PY'
  import http.server, socketserver
  ROW = b'{"id":0,"name":"row"}\n'
  class H(http.server.BaseHTTPRequestHandler):
      def do_GET(self):
          if self.path.startswith("/batch"):
              body = ROW * 500
          else:
              body = ROW
          self.send_response(200); self.end_headers(); self.wfile.write(body)
      def log_message(self, *a):
          pass
  class Srv(socketserver.ThreadingTCPServer):
      allow_reuse_address = True
      daemon_threads = True
  Srv(("127.0.0.1", 8097), H).serve_forever()
  PY
  cat > fetch.py <<'PY'
  import time, urllib.request
  def ms(f):
      t0 = time.time(); f(); return (time.time() - t0) * 1000.0
  def seq():
      for _ in range(500):
          urllib.request.urlopen("http://127.0.0.1:8097/one").read()
  def batch():
      urllib.request.urlopen("http://127.0.0.1:8097/batch").read()
  s = ms(seq); b = ms(batch)
  print(f"{s:.1f} {b:.1f}")
  PY
  fuser -k 8097/tcp 2>/dev/null || true
  python3 rows.py >/dev/null 2>&1 &
hints:
  - "Use `wait-for curl -sf http://127.0.0.1:8097/one` before fetching, so you are not racing startup."
  - "`python3 fetch.py` prints `seq_ms batch_ms` on one line; read the fields with cut."
  - "Verdict with awk: batching_wins is yes when seq_ms >= 10 * batch_ms. Then `cap roundtrips seq_ms=... batch_ms=... batching_wins=...`."
checks:
  - name: "The server answered before the fetch started"
    run: wait-for curl -sf http://127.0.0.1:8097/one && echo ok
    expect: ok
  - name: "A roundtrips event was recorded"
    run: assert-evidence roundtrips --where batching_wins=yes && echo ok
    expect: ok
solution: |
  cd /home/learner/lab/latency/check
  wait-for curl -sf http://127.0.0.1:8097/one
  python3 fetch.py > run.out
  SEQ=$(cut -d' ' -f1 run.out); BAT=$(cut -d' ' -f2 run.out)
  WINS=$(awk -v s="$SEQ" -v b="$BAT" 'BEGIN{print (s >= 10*b)?"yes":"no"}')
  cap roundtrips seq_ms="$SEQ" batch_ms="$BAT" batching_wins="$WINS"
```

You now have `W` by feel and `lambda * W` for the count. The last lesson of the module puts them
together into a full back-of-the-envelope estimate -- storage, bandwidth and QPS for a system that
does not exist yet -- and then checks the estimate against something you can weigh.
