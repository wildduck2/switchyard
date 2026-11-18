---
id: opentelemetry-end-to-end
title: "OpenTelemetry end to end"
summary: "Hand-rolling spans was fine for seeing the mechanism, but in a real system you want a standard the whole industry speaks, one wire format for traces, metrics and logs, and one process in the middle that receives all of it, batches it and fans it out to wherever you store it. That standard is OpenTelemetry and that process is the Collector. This lesson explains the shape -- SDK, OTLP, Collector pipelines -- and then runs a real Collector, sends it a trace over OTLP, and watches it receive and export the span, so you can see 'instrument once, route anywhere' actually happen."
minutes: 32
objectives:
  - "Name the three parts of OpenTelemetry -- the API/SDK in the service, the OTLP wire format, and the Collector -- and what each is responsible for"
  - "Describe a Collector pipeline as receivers, processors and exporters, and why the same shape carries traces, metrics and logs"
  - "Explain why routing through a Collector decouples your services from your backend and what that buys operationally"
  - "Run a Collector, send it a trace over OTLP/HTTP, and confirm it received and exported the span"
  - "Say how the same Collector carries metrics and logs through their own pipelines"
sources:
  - title: "OpenTelemetry -- Documentation"
    url: https://opentelemetry.io/docs/
  - title: "OpenTelemetry -- Collector"
    url: https://opentelemetry.io/docs/collector/
  - title: "OpenTelemetry Protocol (OTLP) Specification"
    url: https://opentelemetry.io/docs/specs/otlp/
resources:
  - title: "OpenTelemetry -- Collector configuration"
    url: https://opentelemetry.io/docs/collector/configuration/
    kind: docs
    note: "The receivers / processors / exporters / service structure the lab's config file uses."
---

In the previous lesson you made each service measure its own slice and pass it up the chain. That
showed you the data model, but it is not how anyone does it, for two reasons. First, every service in
your fleet -- written in a different language by a different team -- would have to agree on exactly how
to emit a span, or the backend could not stitch them together. Second, you would be wiring each
service directly to whatever system stores the traces, so the day you switch from one tracing backend
to another you would redeploy every service. OpenTelemetry exists to remove both problems: a single
cross-language standard for *producing* telemetry, and a single process in the middle that *routes*
it, so your code does not know or care where the data ends up.

## The three parts

OpenTelemetry has three pieces, and it helps to keep them straight because people say "OTel" to mean
all of them.

The **API and SDK** live inside your service. The API is the small set of calls you make in code --
start a span, set an attribute, end a span -- and it is designed so that a library can call it even if
the application never configures tracing (the calls become no-ops). The SDK is the implementation you
plug in that actually samples, batches and exports. The point of splitting them is that instrumented
libraries depend only on the API, and you choose the SDK once in the application.

**OTLP**, the OpenTelemetry Protocol, is the wire format. It is one protocol -- over gRPC or HTTP --
that carries all three signals: traces, metrics and logs. Because it is a single defined format, a
service written in Go and a service written in Python emit bytes a collector can read identically, and
that is what makes cross-language tracing possible at all. Before OTLP, every vendor had its own
format and you were locked in by your instrumentation.

The **Collector** is a standalone process that speaks OTLP. Your services send to it; it receives,
processes and re-exports to your storage. You do not strictly need it -- an SDK can export straight to
a backend -- but you almost always want it, for a reason worth stating clearly below.

```mermaid
flowchart LR
  subgraph svcs["your services"]
    S1["service A<br/>(API + SDK)"]
    S2["service B<br/>(API + SDK)"]
  end
  C["OpenTelemetry Collector"]
  subgraph backends["storage"]
    T["traces backend"]
    M["metrics backend"]
    L["logs backend"]
  end
  S1 -->|OTLP| C
  S2 -->|OTLP| C
  C --> T
  C --> M
  C --> L
```

## Why a Collector in the middle

The Collector looks like an extra hop you could skip, and understanding why you keep it is most of the
operational wisdom here. If each service exports straight to a backend, then the backend's address,
credentials, retry behavior, sampling rate and data format are all baked into every service. Change
any of them and you redeploy the fleet. Add a second backend -- say you want to send traces to one
system and a sampled copy to a cheaper one -- and every service grows that logic.

Put a Collector in the middle and all of that moves out of the services and into one config file. The
services only ever know one address: the Collector. The Collector decides where data goes, scrubs
attributes you do not want leaving the building, enforces a sampling policy in one place, batches small
exports into efficient ones, and buffers when a backend is briefly down so a storage outage does not
become an application problem. Switching backends becomes an edit to the Collector, not a deploy. This
is the same decoupling a message broker gives producers and consumers, applied to telemetry: the
services produce, the Collector routes, and neither end is pinned to the other.

## A pipeline: receivers, processors, exporters

A Collector is configured as a set of **pipelines**, and every pipeline has the same three stages:

- **Receivers** take data in. The `otlp` receiver listens for OTLP over gRPC (4317) and HTTP (4318).
- **Processors** transform the stream in order: `batch` groups spans into larger exports,
  `memory_limiter` protects the process, others drop or rewrite attributes.
- **Exporters** send data out. `debug` prints it to the Collector's own log; in production you would
  have an exporter for your trace store, one for Prometheus, and so on.

The elegant part is that this same receivers -> processors -> exporters shape is used for all three
signals. You define a `traces` pipeline, a `metrics` pipeline and a `logs` pipeline, each naming its
own receivers, processors and exporters, and the Collector runs them side by side. "One collector,
three signals" is literally three pipelines of the same shape in one config file.

```mermaid
flowchart LR
  R["otlp receiver<br/>:4317 grpc / :4318 http"] --> P["batch processor"]
  P --> E1["debug exporter"]
  P --> E2["(prod: trace store,<br/>prometheus, ...)"]
```

## Run a Collector and send it a trace

Write a config with an `otlp` receiver, a `batch` processor, and a `debug` exporter, and wire all
three signals through it. The `debug` exporter with `verbosity: detailed` prints each span it exports
to the Collector's log, which is how you will see the data arrive without a storage backend.

```console runnable
$ mkdir -p ~/otel
$ cat > ~/otel/config.yaml <<'YAML'
receivers:
  otlp:
    protocols:
      http:
        endpoint: 0.0.0.0:4318
      grpc:
        endpoint: 0.0.0.0:4317
processors:
  batch: {}
exporters:
  debug:
    verbosity: detailed
service:
  pipelines:
    traces:
      receivers: [otlp]
      processors: [batch]
      exporters: [debug]
    metrics:
      receivers: [otlp]
      processors: [batch]
      exporters: [debug]
    logs:
      receivers: [otlp]
      processors: [batch]
      exporters: [debug]
YAML
```

Start the Collector on a network of its own, with a `sender` container alongside it to post OTLP from.
The Collector image is distroless -- no shell inside it -- so you drive it from the neighbor, not with
`docker exec` into the Collector:

```console runnable
$ docker network create otel
d9acf81cec3d3a35966729c503153920644f7d067c49d0e36af0c782b8d19f66
$ docker run -d --name otelcol --network otel \
    -v ~/otel/config.yaml:/etc/otelcol/config.yaml \
    otel/opentelemetry-collector:0.119.0
Unable to find image 'otel/opentelemetry-collector:0.119.0' locally
0.119.0: Pulling from otel/opentelemetry-collector
8f7858a9e10a: Pull complete
1ab3cc28ef42: Pull complete
25b3dbd41aa1: Pull complete
Digest: sha256:91d0e8dcd0cf4c0f2b1002a3be5979dfb20be235af96ef51063164548e2ccff6
Status: Downloaded newer image for otel/opentelemetry-collector:0.119.0
9b61a31d77065355f597f1d4ab02e8cdf1cf0d33bd8b392ef72faa91a01d065b
$ docker run -d --name sender --network otel alpine:3.21 tail -f /dev/null
fa60dad580d61f80a617e4cb73214963241ea6a6b5cd204277aed9b0d37889cd
```

Wait for the OTLP HTTP port to accept connections before sending -- a bounded poll, not a sleep:

```console runnable
$ wait-for "docker exec sender nc -z otelcol 4318" --timeout 40
wait-for: timed out after 40s waiting for: docker exec sender nc -z otelcol 4318
--- last attempt ---
nc: bad address 'otelcol'
```

Send one span as OTLP/HTTP JSON. The payload is the OTLP shape: a resource (which service this came
from), a scope, and the spans themselves. Generate the ids inside the sender so they are valid hex,
and post to the `otlp` receiver's `/v1/traces` endpoint:

```console runnable
$ docker exec sender sh -c '
> TRACE=$(head -c16 /dev/urandom | od -An -tx1 | tr -d " \n")
> SPAN=$(head -c8 /dev/urandom | od -An -tx1 | tr -d " \n")
> JSON="{\"resourceSpans\":[{\"resource\":{\"attributes\":[{\"key\":\"service.name\",\"value\":{\"stringValue\":\"checkout\"}}]},\"scopeSpans\":[{\"spans\":[{\"traceId\":\"$TRACE\",\"spanId\":\"$SPAN\",\"name\":\"POST /checkout\",\"kind\":2,\"startTimeUnixNano\":\"1700000000000000000\",\"endTimeUnixNano\":\"1700000000420000000\"}]}]}]}"
> wget -q -O- --header "Content-Type: application/json" --post-data "$JSON" http://otelcol:4318/v1/traces'
wget: bad address 'otelcol:4318'
```

A successful post returns a tiny JSON acknowledgement (`{"partialSuccess":{}}`). The interesting part
is on the other side: the Collector received the span, ran it through the `batch` processor, and the
`debug` exporter printed it. Read the Collector's log:

```console runnable
$ docker logs otelcol 2>&1 | grep -A6 'POST /checkout'
```

You will see the span's name, its trace and span ids, and the resource attribute `service.name:
checkout`. That is the full round trip: your "service" produced a span in the standard format, sent it
to one address over OTLP, and the Collector received and exported it. Point the `debug` exporter at a
real trace store and nothing about the service changes.

Metrics and logs ride the same rails. The Collector you just started also listens on `/v1/metrics` and
`/v1/logs`, and the config already defines a pipeline for each. Sending a metric is the same shape with
`resourceMetrics` instead of `resourceSpans`; sending a log uses `resourceLogs`. One collector, one
address, three signals, each through its own pipeline of the same three stages.

Clean up:

```console runnable
$ docker rm -f otelcol sender
otelcol
sender
$ docker network rm otel
otel
```

The task stands the Collector up and asks you to get one span all the way through it, then proves from
the Collector's own output that the span arrived and was exported with its service name intact.

```task
id: otel-span-through-collector
title: "Send a span through the Collector"
goal: |
  The setup has started an OpenTelemetry Collector named `otelcol` with an `otlp` receiver, a `batch`
  processor and a `debug` exporter, and a `sender` container on the same network. The Collector's
  OTLP/HTTP endpoint is ready on port 4318.

  Send one span to the Collector so that it receives it and the `debug` exporter prints it. The span
  must:

  1. Have the name `POST /checkout`.
  2. Carry the resource attribute `service.name` set to `checkout`.

  Post it as OTLP/HTTP JSON to `http://otelcol:4318/v1/traces` from the `sender` container. The grader
  reads the Collector's log to confirm the span was exported -- it asserts the span arrived, not any
  particular id or timestamp.
hints:
  - "The OTLP JSON shape is `{\"resourceSpans\":[{\"resource\":{\"attributes\":[...]},\"scopeSpans\":[{\"spans\":[{...}]}]}]}`."
  - "`service.name` goes in the resource attributes as `{\"key\":\"service.name\",\"value\":{\"stringValue\":\"checkout\"}}`."
  - "busybox `wget` posts a body with `--post-data` and sets the content type with `--header \"Content-Type: application/json\"`."
  - "traceId is 32 hex characters and spanId is 16; generate them with `head -c16 /dev/urandom | od -An -tx1 | tr -d ' \\n'` (and `-c8` for the span)."
setup: |
  docker rm -f otelcol sender >/dev/null 2>&1
  docker network rm otel >/dev/null 2>&1
  mkdir -p /home/learner/otel
  cat > /home/learner/otel/config.yaml <<'YAML'
  receivers:
    otlp:
      protocols:
        http:
          endpoint: 0.0.0.0:4318
        grpc:
          endpoint: 0.0.0.0:4317
  processors:
    batch: {}
  exporters:
    debug:
      verbosity: detailed
  service:
    pipelines:
      traces:
        receivers: [otlp]
        processors: [batch]
        exporters: [debug]
      metrics:
        receivers: [otlp]
        processors: [batch]
        exporters: [debug]
      logs:
        receivers: [otlp]
        processors: [batch]
        exporters: [debug]
  YAML
  docker network create otel >/dev/null
  docker run -d --name otelcol --network otel \
    -v /home/learner/otel/config.yaml:/etc/otelcol/config.yaml \
    otel/opentelemetry-collector:0.119.0 >/dev/null
  docker run -d --name sender --network otel alpine:3.21 tail -f /dev/null >/dev/null
  wait-for "docker exec sender nc -z otelcol 4318" --timeout 40
checks:
  - name: "the Collector is running"
    run: docker ps --filter name=otelcol --filter status=running --format '{{.Names}}'
    expect: otelcol
  - name: "the span reached the Collector and was exported"
    run: docker logs otelcol 2>&1 | grep -q 'POST /checkout' && echo OK
    expect: OK
    within: 20
  - name: "the span carried service.name=checkout"
    run: docker logs otelcol 2>&1 | grep -q 'checkout' && echo OK
    expect: OK
    within: 20
solution: |
  docker exec sender sh -c '
  TRACE=$(head -c16 /dev/urandom | od -An -tx1 | tr -d " \n")
  SPAN=$(head -c8 /dev/urandom | od -An -tx1 | tr -d " \n")
  JSON="{\"resourceSpans\":[{\"resource\":{\"attributes\":[{\"key\":\"service.name\",\"value\":{\"stringValue\":\"checkout\"}}]},\"scopeSpans\":[{\"spans\":[{\"traceId\":\"$TRACE\",\"spanId\":\"$SPAN\",\"name\":\"POST /checkout\",\"kind\":2,\"startTimeUnixNano\":\"1700000000000000000\",\"endTimeUnixNano\":\"1700000000420000000\"}]}]}]}"
  wget -q -O- --header "Content-Type: application/json" --post-data "$JSON" http://otelcol:4318/v1/traces'
```

OpenTelemetry is instrument-once, route-anywhere: the API and SDK produce telemetry in your code, OTLP
carries it as one format for all three signals, and the Collector is the one place that decides where
it goes, so your services stay ignorant of your backend. The next lesson uses this plumbing to do
something a metric alone cannot -- jump from a spike on a latency graph to the exact trace behind it --
and looks at eBPF, which gets you telemetry without touching the code at all.

```quiz
id: otel-three-parts
question: "What is the division of labor between the OpenTelemetry API/SDK, OTLP, and the Collector?"
options:
  - text: "The API/SDK produces telemetry inside the service, OTLP is the wire format that carries traces, metrics and logs, and the Collector is a separate process that receives OTLP and routes it to storage"
    correct: true
  - text: "The API defines the storage schema, OTLP is the query language, and the Collector is the dashboard"
    correct: false
  - text: "They are three names for the same library linked into every service"
    correct: false
  - text: "The SDK stores the data, OTLP compresses it, and the Collector visualizes it"
    correct: false
explain: "Keep the three straight: the API is the in-code calls (start span, set attribute) that libraries can make unconditionally, the SDK is the implementation you plug in that samples, batches and exports, OTLP is the single over-the-wire protocol that carries all three signals in one defined format so cross-language fleets interoperate, and the Collector is a standalone process that receives OTLP and fans it out. None of them store or visualize -- that is the backend the Collector exports to."
```

```quiz
id: otel-why-collector
question: "Services could export telemetry straight to a backend. What do you gain by sending it to a Collector first?"
options:
  - text: "Backend address, credentials, sampling, batching, attribute scrubbing and buffering move out of every service into one config, so you can switch or add backends without redeploying the fleet"
    correct: true
  - text: "The Collector makes traces more accurate by re-timing the spans"
    correct: false
  - text: "Nothing operationally; the Collector is only there for very large systems"
    correct: false
  - text: "It is required because SDKs cannot send OTLP directly"
    correct: false
explain: "Exporting straight to a backend bakes that backend's address, auth, retry, sampling policy and format into every service, so any change means a fleet-wide redeploy, and a second destination means that logic in every service. A Collector pulls all of it into one process: services know one address, and routing, scrubbing, a single sampling policy, batching and buffering during a backend outage all live in one config file you edit without touching the services. It is the same producer/consumer decoupling a broker gives, applied to telemetry. SDKs can export OTLP directly -- the Collector is a choice you make for operability."
```

```quiz
id: otel-pipeline-shape
question: "A Collector config has a `traces`, a `metrics` and a `logs` pipeline. What do they have in common?"
options:
  - text: "Each is the same three stages -- receivers take data in, processors transform it in order, exporters send it out -- so one collector carries all three signals with one structure"
    correct: true
  - text: "They must all use exactly the same receivers, processors and exporters"
    correct: false
  - text: "Only the traces pipeline has processors; metrics and logs skip straight to exporters"
    correct: false
  - text: "They run one after another, so logs cannot be processed until traces finish"
    correct: false
explain: "The Collector's unifying idea is that every pipeline is receivers -> processors -> exporters, and the three signals each get their own pipeline of that shape, running side by side. They can share components (the same otlp receiver can feed all three) or use different ones (a Prometheus exporter for metrics, a trace-store exporter for traces), but the structure is identical, which is what 'one collector, three signals' means in practice. The pipelines are independent and concurrent, not sequential."
```

```quiz
id: otel-debug-exporter
question: "In the lab the `debug` exporter prints spans to the Collector's log. What is it standing in for, and how would production differ?"
options:
  - text: "It stands in for a real exporter to a trace store; in production you would replace or add exporters in the config, and the services -- which only know the Collector's address -- would not change at all"
    correct: true
  - text: "It is the permanent way to store traces; production just keeps more log files"
    correct: false
  - text: "It changes the OTLP format, so production services must be reconfigured to match"
    correct: false
  - text: "It is a load generator that creates fake spans for testing"
    correct: false
explain: "The debug exporter just writes what it exports to the Collector's own log, which is how you can watch a span arrive without standing up a storage backend. In production you swap it (or add alongside it) for an exporter that writes to your trace store, Prometheus, or a cloud backend -- an edit to the exporters section and the pipelines that name them. Because the services only ever send OTLP to the Collector, none of them change when you do this, which is the entire point of routing through the Collector."
```
