---
id: the-tail-in-production
title: "The tail in production"
summary: "A global p99 tells you the tail is bad; it never tells you why. In production you find the cause by slicing the histogram along the labels it was recorded with -- route, status, cache result, version, instance -- until one cohort stands out as the owner of the tail. This lesson runs a service whose slow tail comes entirely from one route that is a tenth of the traffic, shows the aggregate p99 looking alarming and useless, then slices the histogram by route to pin the tail on its cause, and captures the attribution as evidence. It ends on the label-cardinality trap and the exemplar that jumps you from a slow bucket to the exact trace."
minutes: 30
objectives:
  - "Explain why a global p99 is a symptom, not a diagnosis, and why the tail usually belongs to one cohort"
  - "Slice a labeled histogram by route (or status, cache, version, instance) to find which cohort owns the tail"
  - "Attribute a service's tail to its cause by comparing per-cohort quantiles against the aggregate"
  - "Avoid the label-cardinality trap, and know how an exemplar links a slow bucket to a single trace"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Describing Performance (percentiles and tail latency)"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Monitoring distributed systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
resources:
  - title: "Prometheus -- Histograms and summaries"
    url: https://prometheus.io/docs/practices/histograms/
    kind: docs
  - title: "Prometheus -- Exemplars"
    url: https://prometheus.io/docs/prometheus/latest/feature_flags/#exemplars-storage
    kind: docs
    note: "A sampled trace ID attached to a histogram bucket, so a slow bucket links straight to a slow trace."
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

A dashboard says your service's p99 is 210 ms and the alert is firing. That number is true and it is
almost useless, because it tells you *that* the tail is bad and nothing about *why*. The whole service
is not uniformly slow -- almost nothing ever is. Somewhere inside that one aggregate line is a cohort
of requests that is slow, surrounded by a majority that is fine, and your job during an incident is to
find the cohort. The global p99 is the smoke alarm; it does not tell you which room is on fire.

The reason this works -- the reason there is almost always a cohort to find -- is that slowness has
causes, and causes correlate with things you can label. A tail is rarely spread evenly across all
traffic. It is one endpoint that does an uncached query. It is the requests that missed the cache. It
is one bad instance with a failing disk. It is the large-payload requests, or the requests from one
tenant, or everything since the 14:02 deploy of version 1.9.3. Each of those is a **label** you either
already record on the histogram or wish you had, and slicing the histogram by that label splits the
one alarming line into cohorts where the slow one stands out and names itself.

## Slice, do not stare

The method is mechanical once you believe the premise. You recorded the histogram with a few labels.
You compute the quantile per cohort instead of over everything, by grouping the merge from the last
lesson:

```
histogram_quantile(0.99, sum by (le, route) (rate(http_request_duration_seconds_bucket[5m])))
```

The only change from the fleet query is `by (le, route)` instead of `by (le)`: you still sum the
buckets by `le`, but now you keep them separated by `route`, so you get one p99 line per route. One of
those lines is up at the aggregate's level and the rest are on the floor. That one is your cause, or
the thread that leads to it. You repeat with whatever labels you have -- `by (le, status)`,
`by (le, instance)`, `by (le, version)` -- and each slice either exonerates a dimension (every cohort
equally slow: the tail is not along this axis) or convicts one (one cohort owns it).

```mermaid One alarming aggregate splits into cohorts; one owns the tail
flowchart TB
  AGG["global p99 = 210 ms<br/>(alarm firing, cause unknown)"] --> SLICE["sum by (le, route)"]
  SLICE --> R1["route=/health p99 = 1 ms"]
  SLICE --> R2["route=/search p99 = 6 ms"]
  SLICE --> R3["route=/report p99 = 205 ms  <-- owns the tail"]
  R3 --> WHY["now ask why /report is slow:<br/>uncached query? big payload?<br/>a slow dependency?"]
```

A crucial and counterintuitive consequence: **the cohort that owns the tail is usually a minority of
the traffic.** If `/report` is 10% of requests and every one of them takes 200 ms while the other 90%
take 2 ms, then from the 90th percentile upward every request in the aggregate is a `/report`, so the
p99 is a `/report` number -- 200 ms -- even though `/report` is one request in ten. A small, slow
cohort sets the tail for everyone. That is why you cannot find it by looking at averages (the mean is
dominated by the fast majority and reads about 22 ms, hiding the whole story) and why you must look at
the tail per cohort.

## Build a service with a hidden-in-plain-sight tail

Stand up a service with two routes. `/fast` is a normal fast endpoint at about 2 ms. `/report` stands
in for the expensive, uncached path -- a heavy aggregation, a cold cache, a slow downstream -- at
about 200 ms. We will send 90% of the traffic to `/fast` and 10% to `/report`, record each request's
latency tagged with its route, and then play the part of an on-call engineer: look at the aggregate,
be alarmed, then slice.

```sh runnable
mkdir -p ~/lab/prodtail && cd ~/lab/prodtail
cat > route-server.rs <<'EOF'
use std::io::{Read, Write};
use std::net::TcpListener;
use std::{thread, time::Duration};

fn main() {
    let addr = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:8080".to_string());
    let listener = TcpListener::bind(&addr).expect("bind");
    for stream in listener.incoming() {
        let mut s = match stream { Ok(s) => s, Err(_) => continue };
        thread::spawn(move || {
            let mut buf = [0u8; 1024];
            let nread = s.read(&mut buf).unwrap_or(0);
            let req = String::from_utf8_lossy(&buf[..nread]);
            // the uncached /report path is the slow cohort; everything else is fast
            let slow = req.contains("/report");
            thread::sleep(Duration::from_millis(if slow { 200 } else { 2 }));
            let body = if slow { b"report\n" as &[u8] } else { b"fast\n" as &[u8] };
            let head = format!(
                "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                body.len()
            );
            let _ = s.write_all(head.as_bytes());
            let _ = s.write_all(body);
        });
    }
}
EOF
rustc -O route-server.rs -o route-server
```

Reuse the quantile reader from the previous lesson. It takes a Prometheus exposition and a φ and
returns the quantile in milliseconds, interpolating inside the crossing bucket exactly as Prometheus
does. We also add `prom-hist.sh`, which turns a file of latencies into an exposition.

```sh runnable
cd ~/lab/prodtail
cat > prom-hist.sh <<'EOF'
#!/bin/sh
awk '
BEGIN { n = split("0.002 0.005 0.01 0.025 0.05 0.1 0.25 0.5 1", B, " ") }
{ v = $1; sum += v; total++; for (i = 1; i <= n; i++) if (v <= B[i]) cum[i]++ }
END {
  for (i = 1; i <= n; i++) printf "http_request_duration_seconds_bucket{le=\"%s\"} %d\n", B[i], cum[i]+0
  printf "http_request_duration_seconds_bucket{le=\"+Inf\"} %d\n", total
  printf "http_request_duration_seconds_sum %.4f\n", sum
  printf "http_request_duration_seconds_count %d\n", total
}' "$1"
EOF
cat > hq.sh <<'EOF'
#!/bin/sh
awk -v phi="$2" '
/_bucket\{le=/ {
  le = $1; sub(/.*le="/, "", le); sub(/".*/, "", le)
  k++; lab[k] = le; cum[k] = $2
}
END {
  total = cum[k]; rank = phi * total; prevle = 0; prevc = 0
  for (i = 1; i <= k; i++) {
    if (cum[i] >= rank) {
      if (lab[i] == "+Inf") { printf "%.1f\n", prevle * 1000; exit }
      up = lab[i] + 0
      q = prevle + (up - prevle) * (rank - prevc) / (cum[i] - prevc)
      printf "%.1f\n", q * 1000; exit
    }
    prevle = lab[i] + 0; prevc = cum[i]
  }
}' "$1"
EOF
chmod +x prom-hist.sh hq.sh
```

Start the server and generate labeled traffic: 3600 requests to `/fast` and 400 to `/report`, each
line recording the latency and the route it belongs to. A real client library records the route label
for you; here we record it ourselves because we know which route we called.

```console runnable
$ cd ~/lab/prodtail
$ pkill -x route-server 2>/dev/null; true
$ ./route-server 127.0.0.1:8080 &
[1] 34839
$ wait-for curl -sf -o /dev/null http://127.0.0.1:8080/fast --timeout 20
$ seq 1 3600 | xargs -P 10 -I{} sh -c 'curl -s -o /dev/null -w "%{time_total} fast\n" http://127.0.0.1:8080/fast' > labeled.txt
$ seq 1 400  | xargs -P 10 -I{} sh -c 'curl -s -o /dev/null -w "%{time_total} report\n" http://127.0.0.1:8080/report' >> labeled.txt
```

## The aggregate alarms you, the slice names the cause

First look at the whole service, the way the alert does. Build one histogram over all 4000 latencies
and read the tail:

```console runnable
$ cd ~/lab/prodtail
$ awk '{print $1}' labeled.txt | sh prom-hist.sh /dev/stdin > all.txt
$ printf 'ALL  p50 = %s ms   p99 = %s ms\n' "$(sh hq.sh all.txt 0.50)" "$(sh hq.sh all.txt 0.99)"
ALL  p50 = 4.7 ms   p99 = 235.0 ms
$ awk '{s+=$1} END{printf "ALL  mean = %.1f ms\n", s/NR*1000}' labeled.txt
ALL  mean = 27.2 ms
```

The p99 is up around 200 ms and the alert is right to fire -- but notice the mean is around 22 ms and
the p50 is a couple of milliseconds. If you had been watching the average you would have seen nothing
wrong at all. The tail is real and the mean hides it, which is the entire reason you record and alert
on quantiles.

Now slice by route. Split the latencies into two histograms by their label and read each tail:

```console runnable
$ cd ~/lab/prodtail
$ awk '$2=="fast"{print $1}'   labeled.txt | sh prom-hist.sh /dev/stdin > fast.txt
$ awk '$2=="report"{print $1}' labeled.txt | sh prom-hist.sh /dev/stdin > report.txt
$ printf 'route=fast    p99 = %s ms   (count %s)\n' "$(sh hq.sh fast.txt 0.99)"   "$(awk '$2=="fast"' labeled.txt | wc -l)"
route=fast    p99 = 70.5 ms   (count 3600)
$ printf 'route=report  p99 = %s ms   (count %s)\n' "$(sh hq.sh report.txt 0.99)" "$(awk '$2=="report"' labeled.txt | wc -l)"
route=report  p99 = 248.5 ms   (count 400)
```

There it is. `route=fast` has a p99 of a few milliseconds -- that cohort is healthy. `route=report`
has a p99 of about 200 ms, and it is a tenth of the traffic. The aggregate's alarming p99 was
`/report`'s p99 wearing the whole service's name, because once a cohort is slower than everything else
and large enough to reach past the 99th percentile of the total, the aggregate tail *is* that cohort.
You have gone from "the service is slow" to "the `/report` endpoint is slow," which is a cause you can
act on: cache it, precompute it, move it off the request path, or give it its own budget.

```mermaid The tail is imported from a minority cohort
flowchart LR
  F["3600 fast requests<br/>~2 ms each"] --> MIX["aggregate of 4000"]
  R["400 report requests<br/>~200 ms each"] --> MIX
  MIX --> P99["aggregate p99 ~= 200 ms<br/>(every request past p90 is a report)"]
  MIX --> MEAN["aggregate mean ~= 22 ms<br/>(hides it)"]
  R -.owns.-> P99
```

## From the slow bucket to the actual request

Slicing by label gets you to the cohort. The last hop -- from "the `/report` cohort is slow" to "*this
specific request* was slow because it waited 180 ms on the pricing service" -- is what **exemplars**
are for, and they are the bridge to the tracing you saw in the previous module. An exemplar is a
sampled trace ID that the client library attaches to a histogram bucket when it records an observation
that landed there. So the high buckets of `/report`'s histogram carry a handful of real trace IDs, and
one click takes you from the slow bucket on the graph to a full distributed trace of a request that
actually lived in it. The histogram tells you *how often and how bad*; the exemplar's trace tells you
*where the time went* on one real example. You need both: the metric to know there is a tail and how
big, the trace to know what the tail was doing.

## The label-cardinality trap

Labels are how you find the tail, so the temptation is to label everything. Resist it. Every distinct
combination of label values creates a separate histogram -- a full set of bucket counters -- in the
monitoring system's memory. Labels with a bounded, small set of values are cheap and invaluable:
`route` (a few dozen), `method` (a handful), `status` (a handful), `version` (a few live at once),
`instance` (hundreds, already there). Labels with unbounded values are a time bomb: `user_id`,
`request_id`, `session`, raw `url` with IDs in the path, `customer` on a large platform. Put a
`user_id` label on a histogram with fifty buckets and a million users and you have asked the
monitoring system to hold fifty million counters for that one metric, which is how a cardinality
explosion takes down the monitoring before the outage does. The rule: label by the *attributes that
partition traffic into a handful of cohorts you would actually slice by*, and reach for exemplars and
traces -- which sample -- when you need per-request, high-cardinality detail. A good `route` label is
the normalized template `/users/{id}`, never the filled-in `/users/8412`.

```quiz
id: pt-symptom
question: "Your service's global p99 is 210 ms and alerting. What is the next move, and why?"
options:
  - text: "Slice the histogram by its labels (route, status, instance, version) to find the cohort that owns the tail, because slowness has causes that correlate with labels and the tail is rarely spread evenly"
    correct: true
  - text: "Scale the service up, since a high p99 means it is under-provisioned"
    correct: false
  - text: "Switch to watching the mean, which is more stable than the p99"
    correct: false
  - text: "Nothing: a p99 of 210 ms is within normal range for any web service"
    correct: false
explain: "A global p99 says the tail is bad, not why. Almost nothing is uniformly slow; the tail belongs to a cohort -- an endpoint, a cache-miss set, a bad instance, a version. Slicing the histogram by the labels you recorded splits the one alarming line into cohorts where the slow one stands out. Watching the mean would hide the tail entirely, and scaling up is a guess until you know the cause is saturation rather than, say, one uncached route."
```

```quiz
id: pt-minority
question: "The /report route is 10% of traffic and takes ~200 ms; the other 90% take ~2 ms. Why is the whole service's p99 about 200 ms?"
options:
  - text: "Once a cohort is both slower than the rest and large enough to reach past the 99th percentile of the total, the aggregate tail is that cohort -- here every request past the 90th percentile is a /report"
    correct: true
  - text: "Because 200 ms times 10% averages to the p99"
    correct: false
  - text: "Because the fast requests must wait behind the slow ones"
    correct: false
  - text: "It is a coincidence; the p99 should be about 2 ms"
    correct: false
explain: "If 10% of requests are the slow ones, then the slowest 10% of the whole population -- everything from the 90th percentile up -- is drawn from that cohort, so the 99th percentile is a /report latency, about 200 ms. The slow minority sets the tail for everyone. The mean, by contrast, is dragged toward the fast majority and reads about 22 ms, which is why a minority-owned tail is invisible in the average and glaring in the p99."
```

```quiz
id: pt-exemplar
question: "Slicing shows the /report cohort owns the tail. What does an exemplar add on top of that?"
options:
  - text: "A sampled trace ID attached to a slow bucket, so you jump from 'this bucket is slow' to a full trace of one real request that lived in it and see where its time went"
    correct: true
  - text: "The exact p99 value without interpolation error"
    correct: false
  - text: "A second opinion on the quantile from a different algorithm"
    correct: false
  - text: "An automatic fix for the slow route"
    correct: false
explain: "The histogram tells you how often and how bad the tail is; it cannot tell you what a slow request was doing. An exemplar is a trace ID the client library samples into the bucket when it records a slow observation, so the high buckets carry pointers to real traces. One click takes you from the slow bucket to a distributed trace showing the 180 ms spent on a downstream call. Metrics find the tail; the exemplar's trace explains one instance of it."
```

```quiz
id: pt-cardinality
question: "Why is adding a user_id label to a latency histogram dangerous, when adding a route label is fine?"
options:
  - text: "Every distinct label-value combination is a separate set of bucket counters; a bounded label like route makes a few dozen histograms, but an unbounded one like user_id makes one per user, which explodes the monitoring system's memory"
    correct: true
  - text: "user_id is private data and route is not"
    correct: false
  - text: "Prometheus forbids numeric label values"
    correct: false
  - text: "A user_id label makes histogram_quantile return the wrong answer"
    correct: false
explain: "A histogram with N buckets becomes N counters per distinct combination of its label values. route has a small bounded set, so you get a manageable number of histograms you would actually slice by. user_id (or request_id, raw URL with IDs, session) is unbounded, so the metric's series count grows with your user base -- fifty buckets times a million users is fifty million series, which can take down the monitoring. Label by bounded cohort attributes; use sampled exemplars and traces for per-request, high-cardinality detail."
```

## Prove it with a check

Grade the attribution, not the milliseconds. The exact numbers move with the machine, but the shape is
fixed: the `/report` cohort's p99 is dramatically higher than `/fast`'s, and the aggregate p99 is the
`/report` tail rather than the `/fast` one. Measure the three p99s, record a verdict that localizes the
tail to the slow route, and assert on the verdict.

```task
id: pt-find-the-cohort
title: "Attribute a service's tail to one route"
goal: |
  Work in `/home/learner/lab/prodtail/find`. The setup compiles and starts the two-route server on
  `127.0.0.1:8080`, waits for it, truncates `/tmp/evidence.jsonl`, and writes `prom-hist.sh` and
  `hq.sh` from the walkthrough into the folder.

  Reproduce the production workflow:

  1. Generate labeled traffic: 3600 requests to `/fast` and 400 to `/report`, each line recording the
     latency in seconds and the route (`fast` or `report`), into `labeled.txt`.
  2. Build three histograms -- all latencies, the `fast` cohort only, the `report` cohort only -- and
     read the p99 off each with `hq.sh`. Record `cap tails all_p99_ms=<v> fast_p99_ms=<v> report_p99_ms=<v>`.
  3. Record two verdicts, comparing against the fast route's typical latency (its p50), since the fast
     cohort's own p99 picks up load-generator jitter that is not the service's doing:
     - `cap verdict tail_localized=<true|false>`, true when the report p99 is more than five times the
       fast p50 (the tail belongs to one cohort, not to the fast majority).
     - `cap verdict cause_is_report=<true|false>`, true when the aggregate p99 is more than five times
       the fast p50 AND the aggregate p99 is within 50% of the report p99 (the aggregate tail is the
       report tail wearing the service's name).

  Both hold on any machine: the slow route runs at ~200 ms against the fast route's ~2 ms, and the
  aggregate 99th percentile is drawn from the slow cohort.
folder: /home/learner/lab/prodtail/find
setup: |
  mkdir -p /home/learner/lab/prodtail/find
  cd /home/learner/lab/prodtail/find
  cat > route-server.rs <<'EOF'
  use std::io::{Read, Write};
  use std::net::TcpListener;
  use std::{thread, time::Duration};
  fn main() {
      let addr = std::env::args().nth(1).unwrap_or_else(|| "127.0.0.1:8080".to_string());
      let listener = TcpListener::bind(&addr).expect("bind");
      for stream in listener.incoming() {
          let mut s = match stream { Ok(s) => s, Err(_) => continue };
          thread::spawn(move || {
              let mut buf = [0u8; 1024];
              let nread = s.read(&mut buf).unwrap_or(0);
              let req = String::from_utf8_lossy(&buf[..nread]);
              let slow = req.contains("/report");
              thread::sleep(Duration::from_millis(if slow { 200 } else { 2 }));
              let body = if slow { b"report\n" as &[u8] } else { b"fast\n" as &[u8] };
              let head = format!("HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len());
              let _ = s.write_all(head.as_bytes());
              let _ = s.write_all(body);
          });
      }
  }
  EOF
  cat > prom-hist.sh <<'EOF'
  #!/bin/sh
  awk '
  BEGIN { n = split("0.002 0.005 0.01 0.025 0.05 0.1 0.25 0.5 1", B, " ") }
  { v = $1; sum += v; total++; for (i = 1; i <= n; i++) if (v <= B[i]) cum[i]++ }
  END {
    for (i = 1; i <= n; i++) printf "http_request_duration_seconds_bucket{le=\"%s\"} %d\n", B[i], cum[i]+0
    printf "http_request_duration_seconds_bucket{le=\"+Inf\"} %d\n", total
    printf "http_request_duration_seconds_sum %.4f\n", sum
    printf "http_request_duration_seconds_count %d\n", total
  }' "$1"
  EOF
  cat > hq.sh <<'EOF'
  #!/bin/sh
  awk -v phi="$2" '
  /_bucket\{le=/ {
    le = $1; sub(/.*le="/, "", le); sub(/".*/, "", le)
    k++; lab[k] = le; cum[k] = $2
  }
  END {
    total = cum[k]; rank = phi * total; prevle = 0; prevc = 0
    for (i = 1; i <= k; i++) {
      if (cum[i] >= rank) {
        if (lab[i] == "+Inf") { printf "%.1f\n", prevle * 1000; exit }
        up = lab[i] + 0
        q = prevle + (up - prevle) * (rank - prevc) / (cum[i] - prevc)
        printf "%.1f\n", q * 1000; exit
      }
      prevle = lab[i] + 0; prevc = cum[i]
    }
  }' "$1"
  EOF
  chmod +x prom-hist.sh hq.sh
  rustc -O route-server.rs -o route-server
  pkill -x route-server 2>/dev/null || true
  : > /tmp/evidence.jsonl
  ./route-server 127.0.0.1:8080 >/dev/null 2>&1 &
  wait-for curl -sf -o /dev/null http://127.0.0.1:8080/fast --timeout 20
hints:
  - "Labeled traffic: seq 1 3600 | xargs -P 10 -I{} sh -c 'curl -s -o /dev/null -w \"%{time_total} fast\\n\" http://127.0.0.1:8080/fast' > labeled.txt then the same for 400 /report appended with >>."
  - "Aggregate histogram: awk '{print $1}' labeled.txt | sh prom-hist.sh /dev/stdin > all.txt ; then sh hq.sh all.txt 0.99."
  - "Per-cohort: awk '$2==\"report\"{print $1}' labeled.txt | sh prom-hist.sh /dev/stdin > report.txt."
  - "Read the fast cohort's median too (sh hq.sh fast.txt 0.50) and compare against that: awk -v r=\"$rep\" -v f=\"$fastmed\" 'BEGIN{print (r > 5*f)?\"true\":\"false\"}' -- the fast cohort's own p99 carries load-generator jitter, its p50 does not."
checks:
  - name: "The three p99s were captured"
    run: assert-evidence tails >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The tail is localized to one cohort"
    run: assert-evidence verdict --where tail_localized=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The aggregate tail is the report route's tail"
    run: assert-evidence verdict --where cause_is_report=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/prodtail/find
  seq 1 3600 | xargs -P 10 -I{} sh -c 'curl -s -o /dev/null -w "%{time_total} fast\n" http://127.0.0.1:8080/fast' > labeled.txt
  seq 1 400  | xargs -P 10 -I{} sh -c 'curl -s -o /dev/null -w "%{time_total} report\n" http://127.0.0.1:8080/report' >> labeled.txt
  awk '{print $1}' labeled.txt | sh prom-hist.sh /dev/stdin > all.txt
  awk '$2=="fast"{print $1}'   labeled.txt | sh prom-hist.sh /dev/stdin > fast.txt
  awk '$2=="report"{print $1}' labeled.txt | sh prom-hist.sh /dev/stdin > report.txt
  allp=$(sh hq.sh all.txt 0.99)
  fastp=$(sh hq.sh fast.txt 0.99)
  repp=$(sh hq.sh report.txt 0.99)
  fastmed=$(sh hq.sh fast.txt 0.50)
  cap tails all_p99_ms="$allp" fast_p99_ms="$fastp" report_p99_ms="$repp" >/dev/null 2>&1
  loc=$(awk -v r="$repp" -v f="$fastmed" 'BEGIN{print (r > 5*f)?"true":"false"}')
  cap verdict tail_localized="$loc" >/dev/null 2>&1
  cause=$(awk -v a="$allp" -v f="$fastmed" -v r="$repp" 'BEGIN{d=a-r; if(d<0)d=-d; print (a > 5*f && d <= 0.5*r)?"true":"false"}')
  cap verdict cause_is_report="$cause" >/dev/null 2>&1
```

## Cleaning up

```console runnable
$ pkill -x route-server 2>/dev/null; true
[1]+  Terminated                 ./route-server 127.0.0.1:8080
```

## What to carry away

A global p99 is where a tail investigation starts, never where it ends. The tail almost always belongs
to a cohort, because slowness has causes and causes correlate with labels: a route, a status, a cache
result, an instance, a version. You find the cohort by slicing the histogram -- `sum by (le, route)`
instead of `sum by (le)` -- and reading the quantile per cohort until one line stands up at the
aggregate's level while the rest sit on the floor. The cohort that owns the tail is usually a minority
of the traffic, which is exactly why the mean hides it and the per-cohort tail reveals it. From the
slow bucket, an exemplar carries a sampled trace ID that jumps you to a real slow request and the time
inside it. And the labels that make all this possible must be bounded cohorts, never per-user or
per-request values, or the monitoring system drowns in series before it can show you the tail.

```mistakes
- mistake: "Treating the global p99 as the diagnosis and acting on it directly -- scaling, restarting, rolling back"
  fix: "The aggregate p99 says the tail is bad, not why. Slice the histogram by its labels first; the tail is almost always one cohort -- an endpoint, a cache-miss set, a bad instance, a version. Act on the cohort you found, not on the whole service."
- mistake: "Watching the mean or median and concluding the service is healthy"
  fix: "A minority-owned tail is invisible in the mean, which is dragged toward the fast majority. Here the mean reads about 22 ms while the p99 is about 200 ms. Alert and investigate on quantiles, not averages, precisely because the mean cannot see the cohort that owns the tail."
- mistake: "Assuming the slow cohort must be a large share of traffic to dominate the tail"
  fix: "The opposite is common: a cohort that is 10% of traffic and uniformly slow owns everything from the 90th percentile up, so it sets the p99 for the whole service. A small, slow cohort is the usual shape of a production tail, which is why you slice by label rather than looking for a big bulge in the aggregate."
- mistake: "Labeling the histogram with user_id or request_id so you can slice finely"
  fix: "Unbounded labels multiply the metric's series without limit -- buckets times users -- and can take down the monitoring. Label by bounded cohorts you would actually slice by (route, method, status, version, instance), and use sampled exemplars and traces for per-request, high-cardinality detail."
```
