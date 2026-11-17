---
id: logs-vs-metrics
title: "Logs vs metrics vs traces"
summary: "Logs, metrics and traces are not three competing ways to do observability; they are three different shapes of data that answer three different questions, and reaching for the wrong one is why a team drowns in log volume trying to compute a rate, or blows up a metrics backend trying to store a user id. A metric answers how much and is it healthy, cheaply and continuously, but only in aggregate. A log answers what exactly happened in this one case, in full detail, but one event at a time. A trace answers where did this request's time go across services. This lesson derives a metric from a stream of log events to show the relationship and the cost, and settles when to reach for each."
minutes: 26
objectives:
  - "State the one question each of logs, metrics and traces is shaped to answer, and the shape of data each is"
  - "Explain why a metric is cheap and continuous but aggregate-only, and why a log is detailed but one event at a time"
  - "Derive an aggregate metric from a stream of structured log events, and say what that rollup costs at scale"
  - "Explain the cardinality limit that makes a metric the wrong home for a high-cardinality value"
  - "Choose the right pillar for a given question: alerting, drill-down, and cross-service latency"
sources:
  - title: "Site Reliability Engineering -- Monitoring Distributed Systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
  - title: "The Site Reliability Workbook -- Monitoring"
    url: https://sre.google/workbook/monitoring/
resources:
  - title: "Peter Bourgon -- Metrics, tracing, and logging"
    url: https://peter.bourgon.org/blog/2017/02/21/metrics-tracing-and-logging.html
    kind: article
    note: "The clearest short account of what distinguishes the three and where they overlap."
  - title: "OpenTelemetry -- Observability primer"
    url: https://opentelemetry.io/docs/concepts/observability-primer/
    kind: reference
    note: "Signals and their roles in one place, from the project that unifies all three."
---

You now have structured logs and a correlation id that threads them. It is tempting to think logging,
done well enough, is all the observability you need -- after all, if every event is recorded, cannot
every question be answered by querying the events? In principle, yes. In practice, no, and the reason
is cost. The three pillars of observability -- **logs, metrics and traces** -- are not three brands of
the same thing where you pick a favorite. They are three *shapes of data*, each shaped to answer a
different question cheaply, and each ruinous at the job the others are good at.

The one-sentence version, which is worth memorizing because it settles most arguments:

- A **metric** answers *how much, how many, is it healthy, is it trending* -- continuously and cheaply,
  but only in **aggregate**.
- A **log** answers *what exactly happened in this one case* -- in full detail, but one **event** at a
  time.
- A **trace** answers *where did this one request's time go as it crossed services* -- the **path and
  timing** of a single request.

```mermaid
flowchart TB
  Q["a question about your system"] --> M{what shape is the answer?}
  M -->|"a number over time<br/>rate, error %, p99, saturation"| MET["METRIC<br/>aggregate, cheap, continuous<br/>bounded cardinality"]
  M -->|"the detail of one specific event<br/>what were the fields, what was the error"| LOG["LOG<br/>per-event, detailed, high cardinality<br/>volume grows with traffic"]
  M -->|"where did one request's time go<br/>which call was slow, what called what"| TR["TRACE<br/>one request's spans<br/>path + timing across services"]
```

## Why a metric is not just a cheaper log

A metric is a number measured over time, usually a counter that only goes up (requests served,
errors), or a gauge that moves (queue depth, memory used), or a histogram of a distribution
(latency). Crucially, a metric is **pre-aggregated**: the system does not keep each request, it keeps
a running count, incremented as requests happen. That is why a metric is cheap no matter how much
traffic you serve -- a counter at a billion requests a day costs the same handful of bytes as a counter
at a thousand, because it is one number, not a billion rows. And it is why you can keep a metric for
years and scrape it every few seconds: *is the error rate climbing right now* is a question you can
afford to ask constantly.

The price of that pre-aggregation is that the individual events are gone. A metric that says *the error
rate is 4%* cannot tell you *which* requests errored, or for which users, or with what payload, because
it never stored them -- it only ever incremented a count. The moment your question is about a
particular case rather than the whole, the metric has nothing to give you. That is not a shortcoming to
fix; it is the trade that makes the metric cheap.

A log is the opposite trade. It keeps every event in full, so it can answer any question about any
specific case -- but it keeps *every event in full*, so its cost grows directly with your traffic, and
computing an aggregate from logs means reading all of them. The two are duals: a metric throws away the
events to keep the summary cheap; a log keeps the events and pays for the detail.

## Derive the metric from the logs

The cleanest way to feel the relationship is to compute a metric from logs by hand, which is exactly
what a metric counter does continuously and for free as events happen. Here is a fixed batch of request
events -- the same structured shape as the last two lessons:

```console runnable
$ cat > /tmp/reqs.ndjson <<'EOF'
{"ts":"2026-11-13T10:00:00Z","service":"api","event":"http_request","path":"/cart","status":200,"latency_ms":40}
{"ts":"2026-11-13T10:00:01Z","service":"api","event":"http_request","path":"/checkout","status":500,"latency_ms":1832}
{"ts":"2026-11-13T10:00:02Z","service":"api","event":"http_request","path":"/cart","status":200,"latency_ms":55}
{"ts":"2026-11-13T10:00:03Z","service":"api","event":"http_request","path":"/item","status":404,"latency_ms":12}
{"ts":"2026-11-13T10:00:04Z","service":"api","event":"http_request","path":"/checkout","status":200,"latency_ms":210}
{"ts":"2026-11-13T10:00:05Z","service":"api","event":"http_request","path":"/cart","status":503,"latency_ms":9}
EOF
```

The RED metrics -- Rate, Errors, Duration -- are just aggregates over these events. Count them (rate),
count the server errors (errors), and take the slowest (a crude stand-in for the duration tail):

```console runnable
$ jq -s 'length' /tmp/reqs.ndjson
6
$ jq -s 'map(select(.status >= 500)) | length' /tmp/reqs.ndjson
2
$ jq -s 'map(.latency_ms) | max' /tmp/reqs.ndjson
1832
```

Six requests, two server errors, a worst case of 1832ms. A metrics system computes exactly these
rollups, but incrementally and forever: every request bumps a total counter and, if it failed, an error
counter, and drops its latency into a histogram bucket. It never stores the six events, so it answers
*rate and error percentage and p99* for pennies -- and it cannot tell you that the 1832ms one was the
`/checkout` that returned 500. For *that* you go back to the logs, which kept it:

```console runnable
$ jq -c 'select(.latency_ms == 1832) | {path, status, latency_ms}' /tmp/reqs.ndjson
{"path":"/checkout","status":500,"latency_ms":1832}
```

That hand-off is the whole workflow: the metric tells you *something is wrong and roughly how much*,
the log tells you *exactly what*. Neither replaces the other, and computing the metric from the logs
every time -- scanning all of them to get a count you could have incremented for free -- is the mistake
that makes log bills explode.

## The cardinality wall

Metrics have one hard limit that decides more architecture than any other fact in observability, and
it is worth stating as a rule: **a metric costs one time series per unique combination of its label
values.** A counter `http_requests_total` labelled by `status` and `method` has maybe a few dozen
series -- a handful of statuses times a handful of methods. Cheap. Add a `path` label on a service with
templated routes and it is still fine. Add a `user_id` label and you have just asked the metrics
backend to keep one time series *per user*, forever, and the memory and index cost grows with your user
count until the backend falls over. This is **cardinality explosion**, and it is the single most common
way teams take down their own monitoring.

The rule that follows is clean: low-cardinality dimensions go on metrics as labels; high-cardinality
values go in logs (or trace attributes) as fields. You count by `status` with a metric and you look up
the one failing `user_id` in the logs. Watch what happens to the series count as you add the wrong
label:

```console runnable
$ jq -rs 'map(.status) | unique | length' /tmp/reqs.ndjson
4
$ jq -rs 'map(.latency_ms) | unique | length' /tmp/reqs.ndjson
6
```

A `status` label yields a small, bounded number of series no matter how much traffic you serve -- the
set of HTTP statuses is fixed. A label keyed on `latency_ms`, which is effectively unique per request,
yields as many series as you have requests, which is unbounded. The first is a fine metric dimension;
the second is a log field pretending to be one. The cardinality of a value is what decides which pillar
it belongs to, and getting that wrong is what the structured-logging lesson warned about from the log
side -- here it is from the metric side.

## Which pillar, for which question

Put the three together and the division of labor is practical, not philosophical. You alert on
**metrics**, because they are cheap and continuous and an alert must evaluate constantly -- *error rate
over 2% for five minutes* is a metric expression. When an alert fires, you reach for a **trace** to see
*where the latency went* -- which service, which call, in what order -- because a trace shows the path
and timing a metric flattened away and logs never had. Then you drill into **logs** to see *exactly what
happened* in the specific failing requests the trace pointed at -- the error message, the fields, the
user, the payload shape. The flow is aggregate to path to detail, and each pillar hands off to the
next.

```mermaid
flowchart LR
  A["METRIC fires an alert<br/>error rate up, p99 up"] --> B["TRACE shows where<br/>which service and call is slow"]
  B --> C["LOG shows exactly what<br/>the error, the fields, the case"]
```

The exception that proves the division: you can often derive logs-into-metrics and metrics-point-to-
traces at ingest time, which is what unified observability pipelines like OpenTelemetry do, and what
exemplars (a metric sample carrying an example trace id, built in the tracing module) are for. But the
*shapes* do not merge. Whenever a question is about an aggregate, a metric is the cheap right answer;
whenever it is about one specific case, a log is; whenever it is about one request's path across
services, a trace is. Reach for the shape that matches the question, and most observability cost
problems never happen.

## Putting it away

```console runnable
$ rm -f /tmp/reqs.ndjson
```

Logs, metrics and traces are three shapes of one goal. A metric is an aggregate number over time:
cheap, continuous, bounded-cardinality, and blind to any individual case. A log is a full event: rich,
queryable, high-cardinality, and priced by your traffic. A trace is one request's path and timing
across services. Alert on metrics, localize with traces, root-cause in logs, and keep high-cardinality
values out of metric labels and in logs where they belong. That closes the structured-logs module; the
tracing module that follows turns the correlation id into a full trace, and the metrics modules give the
RED rollups you computed by hand here a real backend.

```quiz
id: lvm-three-questions
question: "Match the pillar to the question it is shaped to answer cheaply: (a) is the error rate climbing right now, (b) what were the exact fields and error of the one request that failed for user 4821, (c) which downstream call made this slow request slow."
options:
  - text: "(a) metric, (b) log, (c) trace -- a metric is an aggregate over time, a log is the full detail of one event, and a trace is one request's path and timing across services"
    correct: true
  - text: "(a) log, (b) metric, (c) trace -- logs are cheapest for rates and metrics hold per-request detail"
    correct: false
  - text: "(a) trace, (b) metric, (c) log -- traces are continuous and metrics hold per-event detail"
    correct: false
  - text: "All three are answered equally well by logs if the logs are structured"
    correct: false
explain: "Each pillar is a different shape of data. 'Is the error rate climbing' is an aggregate over time, which is a metric. 'The exact fields and error of one specific request' is the full detail of one event, which a log keeps and a metric threw away. 'Which call made a request slow' is the path and timing of one request across services, which only a trace has. In principle logs can compute an aggregate, but at a cost that makes it the wrong tool; the shapes are chosen to make each question cheap."
```

```quiz
id: lvm-metric-cheap
question: "Why does a request-counter metric cost roughly the same at a billion requests a day as at a thousand, while a log of each request does not?"
options:
  - text: "The metric is pre-aggregated -- it keeps a running count that each request increments, so it is one number regardless of traffic -- whereas a log keeps every event in full, so its cost grows directly with traffic"
    correct: true
  - text: "The metric is compressed and the log is not"
    correct: false
  - text: "The metric samples one request in a million, so it is always cheap"
    correct: false
  - text: "They cost the same; logs are just stored more slowly"
    correct: false
explain: "A counter is a single number that each request increments, so a billion requests and a thousand both leave one number behind -- that pre-aggregation is exactly what makes a metric cheap and continuous. The price is that the individual events are gone, so the metric cannot tell you which requests errored or for whom. A log makes the opposite trade: it keeps every event in full, answering any per-case question, and pays for it with a cost that scales with your traffic."
```

```quiz
id: lvm-cardinality
question: "A team adds a `user_id` label to their `http_requests_total` metric so they can count requests per user. What happens, and what should they have done?"
options:
  - text: "Cardinality explodes -- one time series per user, growing with the user base until the metrics backend falls over; user_id is a high-cardinality value that belongs as a log field, looked up after narrowing with low-cardinality labels like status"
    correct: true
  - text: "Nothing bad; metrics labels are free, so any field can be a label"
    correct: false
  - text: "The metric becomes more accurate, since more labels mean more detail per series"
    correct: false
  - text: "The counter stops incrementing, because user_id is a string"
    correct: false
explain: "A metric costs one time series per unique combination of label values. A status label is a few dozen series forever; a user_id label is one series per user, unbounded, and it grows until the backend's memory and index give out. High-cardinality values belong in logs or trace attributes, where you look them up after narrowing with low-cardinality dimensions. Counting requests per user is a log query, not a metric label -- the same cardinality rule the structured-logging lesson gave, seen from the metrics side."
```

```quiz
id: lvm-workflow
question: "An error-rate alert fires. In what order do the three pillars typically hand off, and why that order?"
options:
  - text: "Metric to trace to log: the metric alert says something is wrong and roughly how much, the trace localizes where the time or error went across services, and the logs give the exact detail of the specific failing requests the trace pointed at"
    correct: true
  - text: "Log to metric to trace: you read the logs first to find the error, then compute a metric, then trace it"
    correct: false
  - text: "Trace to metric to log: traces run continuously and raise the alert, then metrics narrow it"
    correct: false
  - text: "There is no typical order; any pillar can start and the others are redundant"
    correct: false
explain: "You alert on metrics because they are cheap enough to evaluate constantly -- the alert is the metric saying aggregate health crossed a line. From there a trace localizes the problem to a service and a call by showing the request's path and timing, and then the logs give the full per-case detail of the specific requests involved. Aggregate to path to detail: each pillar answers the question the previous one raised, which is why unified pipelines link them with exemplars and shared ids."
```

## Practice

```task
id: lvm-rollup
title: "Roll a log stream into RED metrics, and spot the cardinality trap"
goal: |
  Work in `/home/learner/lab/obs/pillars`. The setup has written `requests.ndjson`, a fixed batch of
  ten structured request events, each with a `status` (number), a `path`, and a `latency_ms` (number).

  Compute, from the events, the aggregate metrics a metrics system would keep -- and then show which
  field is safe as a metric label and which is not. Write `metrics.txt` with exactly three lines, in
  this order and format:

  1. `rate=<n>` -- the total number of request events.
  2. `errors=<n>` -- the number of events whose status is 500 or more.
  3. `max_ms=<n>` -- the largest `latency_ms` across the events.

  Then write `cardinality.txt` with exactly two lines:

  1. `status=<n>` -- the number of distinct `status` values (a safe, low-cardinality metric label).
  2. `latency_ms=<n>` -- the number of distinct `latency_ms` values (a high-cardinality value that
     would blow up as a label).

  Every number must be derived by querying the fields, not by counting characters.
folder: /home/learner/lab/obs/pillars
setup: |
  mkdir -p /home/learner/lab/obs/pillars
  rm -f /home/learner/lab/obs/pillars/metrics.txt /home/learner/lab/obs/pillars/cardinality.txt
  cat > /home/learner/lab/obs/pillars/requests.ndjson <<'EOF'
  {"ts":"2026-11-13T10:00:00Z","path":"/cart","status":200,"latency_ms":40}
  {"ts":"2026-11-13T10:00:01Z","path":"/checkout","status":500,"latency_ms":1832}
  {"ts":"2026-11-13T10:00:02Z","path":"/cart","status":200,"latency_ms":55}
  {"ts":"2026-11-13T10:00:03Z","path":"/item","status":404,"latency_ms":12}
  {"ts":"2026-11-13T10:00:04Z","path":"/checkout","status":200,"latency_ms":210}
  {"ts":"2026-11-13T10:00:05Z","path":"/cart","status":503,"latency_ms":9}
  {"ts":"2026-11-13T10:00:06Z","path":"/item","status":200,"latency_ms":31}
  {"ts":"2026-11-13T10:00:07Z","path":"/checkout","status":500,"latency_ms":640}
  {"ts":"2026-11-13T10:00:08Z","path":"/cart","status":200,"latency_ms":40}
  {"ts":"2026-11-13T10:00:09Z","path":"/item","status":200,"latency_ms":18}
  EOF
hints:
  - "`jq -s 'length' requests.ndjson` is the rate; the slurp flag -s reads the whole NDJSON into one array."
  - "Errors are `map(select(.status >= 500)) | length` -- a numeric comparison on the field, never a text match on 500."
  - "Distinct counts come from `map(.status) | unique | length`; do the same for latency_ms to see the cardinality gap."
checks:
  - name: "metrics.txt has the right rate, errors and max"
    run: cd /home/learner/lab/obs/pillars && cat metrics.txt
    expect: |
      rate=10
      errors=3
      max_ms=1832
  - name: "cardinality.txt shows the low- vs high-cardinality gap"
    run: cd /home/learner/lab/obs/pillars && cat cardinality.txt
    expect: |
      status=4
      latency_ms=9
solution: |
  cd /home/learner/lab/obs/pillars
  {
    printf 'rate=%s\n'    "$(jq -s 'length' requests.ndjson)"
    printf 'errors=%s\n'  "$(jq -s 'map(select(.status >= 500)) | length' requests.ndjson)"
    printf 'max_ms=%s\n'  "$(jq -s 'map(.latency_ms) | max' requests.ndjson)"
  } > metrics.txt
  {
    printf 'status=%s\n'     "$(jq -rs 'map(.status) | unique | length' requests.ndjson)"
    printf 'latency_ms=%s\n' "$(jq -rs 'map(.latency_ms) | unique | length' requests.ndjson)"
  } > cardinality.txt
```
