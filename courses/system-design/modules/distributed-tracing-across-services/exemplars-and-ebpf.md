---
id: exemplars-and-ebpf
title: "Exemplars and eBPF"
summary: "Metrics and traces answer different questions, and the gap between them is annoying: your dashboard shows the p99 just spiked, but a histogram is an aggregate and cannot hand you a single slow request to look at. An exemplar closes that gap by letting a histogram bucket carry the trace id of one request that landed in it, so a spike on the graph becomes a click to the exact trace. This lesson shows the exemplar wire format and extracts the trace id off a tail bucket, then turns to eBPF -- telemetry pulled from the kernel with no change to your code -- and is honest about what it sees and what it cannot. The sandbox shares a kernel with Docker, so eBPF here is studied, not run."
minutes: 26
objectives:
  - "Explain the gap between an aggregate metric and a single trace, and how an exemplar bridges it"
  - "Read the OpenMetrics exemplar format and extract the trace id attached to a histogram bucket"
  - "Describe what eBPF observes -- syscalls, network, function latency -- without any change to application code"
  - "Contrast code instrumentation with eBPF: what each sees, what each misses, and why they complement"
  - "Say why eBPF is not run in this sandbox and what that implies about where it belongs"
sources:
  - title: "OpenMetrics Specification -- Exemplars"
    url: https://github.com/OpenObservability/OpenMetrics/blob/main/specification/OpenMetrics.md
  - title: "Prometheus -- Exemplars"
    url: https://prometheus.io/docs/prometheus/latest/feature_flags/
  - title: "eBPF -- What is eBPF?"
    url: https://ebpf.io/what-is-ebpf/
resources:
  - title: "Brendan Gregg -- Linux Extended BPF (eBPF) Tracing Tools"
    url: https://www.brendangregg.com/ebpf.html
    kind: reference
    note: "A survey of what eBPF tracing tools observe at the kernel boundary and how."
---

You have the two previous lessons working: traces that show a request's path, and metrics that show
the shape of the whole fleet. In practice you live in the metrics -- a dashboard of rates, errors and
latency quantiles -- because they are cheap and always on, and you reach for a trace only when
something looks wrong. That handoff is where the friction is. The dashboard says the 99th percentile
of checkout latency jumped from 200ms to 1.4 seconds at 14:03. Now you want to *see* one of those slow
requests. But a latency quantile comes from a histogram, and a histogram is a pile of counts -- 980
requests under 100ms, 20 between 100ms and a second, 2 above -- with no memory of *which* requests
they were. The metric told you there is a slow request; it cannot hand you one.

## The exemplar: a sample the aggregate remembers

An **exemplar** is the fix, and it is a small, almost sneaky idea. When your instrumentation records a
request's latency into a histogram bucket, it can also attach, to that bucket, a tiny pointer to one
concrete request that landed there: a trace id, the actual value, and a timestamp. The histogram stays
an aggregate -- it is still just counts -- but each bucket now also carries a *for instance*. The
slowest bucket's exemplar is a real slow request you can go look at.

In the OpenMetrics exposition format an exemplar is appended to a sample line after a `#`:

```
http_request_duration_seconds_bucket{le="0.1"} 980 # {trace_id="7f3a2b..."} 0.087 1700000000.1
http_request_duration_seconds_bucket{le="0.5"} 998 # {trace_id="b2c901..."} 0.342 1700000000.4
http_request_duration_seconds_bucket{le="1.0"} 1000 # {trace_id="e51d7c..."} 0.934 1700000000.7
http_request_duration_seconds_bucket{le="+Inf"} 1000
```

Read one line. `http_request_duration_seconds_bucket{le="1.0"} 1000` is the ordinary metric: a
thousand requests took at most one second. Everything after the `#` is the exemplar: a label set
`{trace_id="e51d7c..."}`, the measured value `0.934` (this example request took 934ms), and when it
happened. So the bucket that holds your slow requests also holds the trace id of one of them. A graph
that renders exemplars draws them as dots on the latency line, and clicking the dot on the spike opens
that trace in the tracing UI. The p99 told you *that* it is slow; the exemplar takes you to *why*,
with one hop from metric to trace.

```mermaid
flowchart LR
  G["latency graph<br/>p99 spikes at 14:03"] -->|exemplar dot on the spike| X["exemplar:<br/>trace_id=e51d7c, 0.934s"]
  X -->|open trace| T["the actual slow request,<br/>span by span"]
```

The reason this is the right design and not just a convenience: it keeps the cheap thing cheap. You do
not trace every request -- that would be expensive and most requests are boring. You sample traces,
and you keep full metrics on everything. The exemplar links the always-on aggregate to the
sometimes-on detail, so the one slow request you need is exactly the kind of request a sampler should
have kept. Metrics for breadth, traces for depth, exemplars for the bridge.

## Pull the trace id off the tail bucket

Here is the exemplar move by hand: given a service's metric exposition, find the trace id attached to
the bucket a slow request falls into. The leaf of the skill is just parsing the format, but the habit
-- spike, bucket, exemplar, trace -- is the thing to internalize.

```console runnable
$ cat > ~/exemplars.txt <<'OM'
# HELP http_request_duration_seconds Request latency
# TYPE http_request_duration_seconds histogram
http_request_duration_seconds_bucket{le="0.1"} 980 # {trace_id="7f3a2b1c4d5e6f70"} 0.087 1700000000.1
http_request_duration_seconds_bucket{le="0.5"} 998 # {trace_id="b2c90133aa55cc77"} 0.342 1700000000.4
http_request_duration_seconds_bucket{le="1.0"} 1000 # {trace_id="e51d7c9088abef12"} 0.934 1700000000.7
http_request_duration_seconds_bucket{le="+Inf"} 1000
http_request_duration_seconds_count 1000
http_request_duration_seconds_sum 118.4
OM
$ grep 'le="1.0"' ~/exemplars.txt | sed -n 's/.*trace_id="\([^"]*\)".*/\1/p'
e51d7c9088abef12
```

That one trace id is the request to open. A near-second request fell into the `le="1.0"` bucket, and
its exemplar is the thread from the dashboard straight to the span tree. Everything a backend like
Grafana does when you click an exemplar dot is this lookup, dressed up.

## eBPF: telemetry without touching the code

Everything so far needed you to instrument -- add the SDK, record the histogram, propagate the header.
There is a whole other family of observability that needs none of that, because it watches from
*underneath* the application, in the kernel. That family is **eBPF**.

eBPF lets you load small, safe, verified programs into the Linux kernel that run on events: a syscall
is made, a packet is sent, a function is entered, a TCP connection changes state. Because almost
everything an application does eventually becomes a syscall or a network operation, a tool attached at
that layer can see an enormous amount -- which processes are talking to which, how long each syscall
takes, the latency of every outbound connection -- for any program on the box, in any language,
without recompiling it, relinking it, or adding a single line to it. Tools like `bpftrace`, Pixie,
Parca and Cilium's Hubble are all this idea pointed at different questions.

```mermaid
flowchart TB
  subgraph user["user space"]
    APP["your service<br/>(no tracing code needed)"]
  end
  subgraph kernel["kernel"]
    SYS["syscalls / sockets / scheduler"]
    BPF["eBPF program on the event"]
  end
  APP --> SYS
  SYS --> BPF
  BPF --> OUT["counts, latencies, connections<br/>exported to your tooling"]
```

The trade is a clean one and worth holding in your head next to instrumentation. Code instrumentation
(OpenTelemetry) knows *what the application means*: this span is "charge the card", this attribute is
the customer tier, this is the business transaction. The kernel cannot see any of that -- from down
there a charge and a refund are both "a write to a socket." What eBPF sees instead is *what the system
did*, cheaply and universally: the real syscall latencies, the actual packets, every process, with no
cooperation from the code. So they complement rather than compete. eBPF is unbeatable for "what is
this black-box process doing to my machine" and for getting baseline network and syscall telemetry
across a fleet for free; OpenTelemetry is unbeatable for "which business operation was slow and why,"
because it carries meaning the kernel never had. Mature setups run both: eBPF for broad, zero-code
coverage, and OTel spans where the application's own semantics matter.

A caution that is specific to where you are sitting. eBPF programs run *in the kernel*, and this
sandbox shares its kernel and disk with the Docker VM -- a kernel-level experiment here does not stay
in a container; it can take the whole virtual machine down with it. So this lesson studies eBPF rather
than loading a program, and that limitation is itself the lesson about where eBPF belongs: on a host
you own and can afford to perturb, run by tooling built to attach safely, not casually poked at on a
shared box. The verifier knows what eBPF observes; you do not need to run `bpftrace` to learn it, and
on this machine you should not.

```task
id: exemplar-off-the-tail
title: "Jump from the spike to the trace"
goal: |
  The setup has written a metric exposition to `/home/learner/lab/exemplars/metrics.txt` for the
  histogram `http_request_duration_seconds`. The 99th percentile just spiked, and the slow requests
  landed in the `le="1.0"` bucket, whose sample line carries an exemplar.

  Act like the backend does when you click the exemplar dot on the spike: pull the `trace_id` out of
  the exemplar attached to the `le="1.0"` bucket and write just that id, on one line, to
  `/home/learner/lab/exemplars/answer.txt`.

  The grader extracts the exemplar the same way and compares, so it asserts you read the right bucket's
  exemplar rather than checking a fixed string.
hints:
  - "An exemplar follows a `#` on the sample line: `... } 1000 # {trace_id=\"...\"} 0.934 <ts>`."
  - "`grep 'le=\"1.0\"'` selects the tail bucket's line; a `sed` substitution pulls out the quoted trace_id."
  - "`sed -n 's/.*trace_id=\"\\([^\"]*\\)\".*/\\1/p'` captures everything between the quotes after `trace_id=`."
setup: |
  mkdir -p /home/learner/lab/exemplars
  rm -f /home/learner/lab/exemplars/*.txt
  SLOW=$(head -c8 /dev/urandom | od -An -tx1 | tr -d ' \n')
  FAST=$(head -c8 /dev/urandom | od -An -tx1 | tr -d ' \n')
  MID=$(head -c8 /dev/urandom | od -An -tx1 | tr -d ' \n')
  {
    echo '# HELP http_request_duration_seconds Request latency'
    echo '# TYPE http_request_duration_seconds histogram'
    echo "http_request_duration_seconds_bucket{le=\"0.1\"} 980 # {trace_id=\"$FAST\"} 0.087 1700000000.1"
    echo "http_request_duration_seconds_bucket{le=\"0.5\"} 998 # {trace_id=\"$MID\"} 0.342 1700000000.4"
    echo "http_request_duration_seconds_bucket{le=\"1.0\"} 1000 # {trace_id=\"$SLOW\"} 0.934 1700000000.7"
    echo 'http_request_duration_seconds_bucket{le="+Inf"} 1000'
    echo 'http_request_duration_seconds_count 1000'
    echo 'http_request_duration_seconds_sum 118.4'
  } > /home/learner/lab/exemplars/metrics.txt
checks:
  - name: "answer.txt holds the tail bucket's exemplar trace id"
    run: cd /home/learner/lab/exemplars && test -s answer.txt && test "$(cat answer.txt)" = "$(grep 'le="1.0"' metrics.txt | sed -n 's/.*trace_id="\([^"]*\)".*/\1/p')" && echo OK
    expect: OK
  - name: "it is not the fast bucket's exemplar"
    run: cd /home/learner/lab/exemplars && test "$(cat answer.txt)" != "$(grep 'le="0.1"' metrics.txt | sed -n 's/.*trace_id="\([^"]*\)".*/\1/p')" && echo OK
    expect: OK
solution: |
  cd /home/learner/lab/exemplars
  grep 'le="1.0"' metrics.txt | sed -n 's/.*trace_id="\([^"]*\)".*/\1/p' > answer.txt
```

An exemplar is a histogram bucket remembering one of its requests by trace id, which is the one-hop
bridge from a spike on a graph to the trace that explains it -- metrics for breadth, traces for depth,
the exemplar between them. eBPF is the other way to get telemetry: from the kernel, with no change to
the code, seeing what the system did rather than what it meant, which is why real setups run it
alongside instrumentation rather than instead of it. That closes the observability part: you can
instrument rate, errors and duration, follow a request across services, route it all through one
collector, and cross from an aggregate to a single trace and back.

```quiz
id: exemplar-gap
question: "Your dashboard shows the checkout p99 spiked to 1.4s. Why can the histogram behind that number not, by itself, hand you a slow request to inspect?"
options:
  - text: "A histogram is an aggregate -- counts per bucket -- with no memory of which individual requests produced the counts, so it can say a slow request exists but cannot point to one"
    correct: true
  - text: "The histogram stores every request, but the dashboard hides them for performance"
    correct: false
  - text: "p99 is computed from averages, which discard the slow requests entirely"
    correct: false
  - text: "Histograms only store the maximum, so there is just one request and it is already shown"
    correct: false
explain: "A histogram is buckets of counts -- 980 under 100ms, a couple above a second -- and that is all it keeps. Computing a quantile from it tells you the shape of the distribution, including that there is a tail, but the counts have no attached identity, so there is no request to click through to. That missing link between the aggregate and a concrete example is exactly the gap an exemplar fills, by attaching a trace id to the bucket a request fell into."
```

```quiz
id: exemplar-format
question: "In the line `http_request_duration_seconds_bucket{le=\"1.0\"} 1000 # {trace_id=\"e51d7c...\"} 0.934 1700000000.7`, what is everything after the `#`?"
options:
  - text: "An exemplar: a label set pointing at one request (its trace id), the value that request measured (0.934s), and when it happened -- a concrete example attached to the bucket"
    correct: true
  - text: "A comment the scraper ignores, left in by the developer"
    correct: false
  - text: "A second metric sample that happens to share the line"
    correct: false
  - text: "The bucket's error bars, giving the uncertainty of the count 1000"
    correct: false
explain: "In OpenMetrics the `#` on a sample line introduces an exemplar, not a comment: a label set (here just a trace_id, the thread to the trace), the actual measured value for that example request, and an optional timestamp. It rides alongside the ordinary count (1000) without changing it. A UI draws these as dots on the latency graph, so the exemplar on the spiking bucket is one click from the trace that produced the spike."
```

```quiz
id: ebpf-what-it-sees
question: "What does eBPF-based tracing give you that code instrumentation does not, and what does it miss?"
options:
  - text: "It observes syscalls, network and function latency for any process with no code change, so it sees what the system did; it misses application meaning -- which business operation, which customer -- because the kernel cannot see that"
    correct: true
  - text: "It gives higher-resolution timestamps on the same spans your SDK already emits"
    correct: false
  - text: "It replaces OpenTelemetry entirely, since it sees everything the application does with more detail"
    correct: false
  - text: "It can only run if the application is already instrumented with OpenTelemetry"
    correct: false
explain: "eBPF attaches to kernel events -- syscalls, sockets, the scheduler -- so it sees real system behavior (who talks to whom, syscall and connection latencies) for any program, in any language, with no recompile and no added code. What it cannot see is semantics: at the kernel boundary a charge and a refund are both a socket write. Instrumentation carries that meaning (this span is 'charge the card,' this attribute is the tier). They complement -- eBPF for broad zero-code coverage, OTel for business-level depth -- which is why mature setups run both rather than choosing one."
```

```quiz
id: ebpf-sandbox
question: "Why does this lesson study eBPF rather than running a program like `bpftrace` in the sandbox?"
options:
  - text: "eBPF programs run in the kernel, and the sandbox shares its kernel with the Docker VM, so a kernel-level experiment can take the whole virtual machine down rather than staying contained"
    correct: true
  - text: "bpftrace is not available for Linux"
    correct: false
  - text: "eBPF requires a cloud account the sandbox does not have"
    correct: false
  - text: "Running eBPF would change the application's code, which the course forbids"
    correct: false
explain: "An eBPF program loads into and runs in the kernel, and this sandbox's kernel and disk are shared with the Docker VM, so a kernel-level experiment is not confined to a container -- it can crash the VM. That constraint is also the real-world lesson: eBPF belongs on a host you own and can afford to perturb, driven by tooling built to attach safely, not poked at casually on a shared box. You can learn exactly what it observes without loading one here."
```
