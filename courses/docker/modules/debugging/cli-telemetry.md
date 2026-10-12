---
id: cli-telemetry
title: OpenTelemetry for the Docker CLI
summary: "The docker CLI can report every command it runs to an OpenTelemetry collector. This lesson runs a collector that prints what arrives: the command.time metric, its attributes and resource, and the two HTTP metrics the docs leave out; where the CLI takes its endpoint from (a variable, or the context's metadata, which is how Docker Desktop collects them); which endpoint forms work; what a dead collector costs; the exit codes the metric gets wrong; the traces that are lost; what plugins send; and the docs' Compose and Prometheus recipe, which receives nothing until its receivers get an address, and the queries that count commands by name, status and team."
minutes: 50
objectives:
  - Send the CLI's metrics to a collector with DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT or with a context's otel metadata, and know which one wins
  - Read the command.time metric, its attributes and its resource, and the HTTP client metrics that come with it
  - Choose an endpoint form that works, and know what a wrong or dead endpoint costs and how to see its errors
  - Know which commands, exit codes and traces the telemetry gets wrong or loses
  - Run the docs' collector and Prometheus recipe, fix its receiver, and query the metric in Prometheus
sources:
  - title: OpenTelemetry for the Docker CLI
    url: https://docs.docker.com/engine/cli/otel/
resources:
  - title: Docker CLI telemetry source
    url: https://github.com/docker/cli/tree/master/cli/command
    kind: tool
    note: "telemetry.go, telemetry_docker.go and telemetry_utils.go: the endpoint lookup, the 50 ms export timeout, command.time and its attributes. Quoted here from v29.8.1."
  - title: OpenTelemetry Collector configuration
    url: https://opentelemetry.io/docs/collector/configuration/
    kind: reference
    note: "Receivers, exporters and pipelines, as used in the collector configs here."
  - title: OpenTelemetry SDK environment variables
    url: https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/
    kind: reference
    note: "OTEL_RESOURCE_ATTRIBUTES and OTEL_SERVICE_NAME, which the CLI reads, and OTEL_EXPORTER_OTLP_ENDPOINT, which it does not use to find its collector."
---

The docker CLI can time every command it runs and send the result to an OpenTelemetry collector. It sends nothing until it has somewhere to send to. The docs (from the docs):

> The Docker CLI doesn't emit telemetry data by default. Only if you've set an environment variable on your system will Docker CLI attempt to emit OpenTelemetry metrics, to the endpoint that you specify.

That is not the whole story. A Docker context can carry an endpoint too, and Docker Desktop's context does. Everything here was run in the sandbox node with the docker CLI 29.8.1 and the OpenTelemetry Collector 0.162.0.

A few words first:

- **OpenTelemetry** (OTel) is an open standard for traces, metrics and logs. The CLI uses its Go SDK.
- **OTLP** is its protocol. It runs over gRPC, on port 4317 by convention, or over HTTP, on port 4318. The CLI speaks only gRPC.
- A **collector** receives OTLP, can process it, and exports it: to its own log, a file, Prometheus and more. Its config has **receivers**, **exporters**, and **pipelines** that connect the two.
- A **resource** is the set of attributes that says who sent the data (`service.name` and so on). **Data point attributes** describe one measurement.

```diagram cli-otel
```

## A collector that prints what it receives

`otel/opentelemetry-collector` is the collector's core distribution. It runs `/otelcol` as user 10001 and declares the OTLP ports:

```console runnable
$ docker run --rm otel/opentelemetry-collector --version
otelcol version 0.162.0
$ docker image inspect -f "{{json .Config.Entrypoint}} {{json .Config.Cmd}} {{json .Config.ExposedPorts}} {{json .Config.User}}" otel/opentelemetry-collector
["/otelcol"] ["--config","/etc/otelcol/config.yaml"] {"4317/tcp":{},"4318/tcp":{},"55679/tcp":{}} "10001:10001"
```

It reads `/etc/otelcol/config.yaml`. This one writes everything it receives to the collector's log:

```console runnable
$ cat /root/lab/otel/otelcol.yaml
receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:4317
      http:
        endpoint: 0.0.0.0:4318
  otlp/unix:
    protocols:
      grpc:
        endpoint: /sock/otlp.sock
        transport: unix
exporters:
  debug:
    verbosity: detailed
service:
  pipelines:
    metrics:
      receivers: [otlp, otlp/unix]
      exporters: [debug]
    traces:
      receivers: [otlp, otlp/unix]
      exporters: [debug]
```

| Key | What it does |
| --- | --- |
| `receivers.otlp` | An OTLP receiver. The key is the component's type. |
| `protocols.grpc.endpoint: 0.0.0.0:4317` | OTLP over gRPC on every interface of the container, so a published port reaches it. Without `endpoint`, it listens on `localhost` only, as you will see with the docs' recipe. |
| `protocols.http.endpoint: 0.0.0.0:4318` | OTLP over HTTP. The CLI cannot use it. |
| `receivers.otlp/unix` | A second OTLP receiver. `type/name` gives a type a second instance with its own settings. |
| `transport: unix` | Listen on a Unix socket at `endpoint`, in `/sock`, a folder mounted from the node. |
| `exporters.debug` with `verbosity: detailed` | Write every item received to the collector's log, field by field. |
| `service.pipelines` | Connect them: metrics and traces from both receivers go to `debug`. A component that no pipeline names does not run. |

Start it with both ports published and the config and socket folder mounted:

```console runnable
$ docker run -d --name otel -p 4317:4317 -p 4318:4318 -v /root/lab/otel/otelcol.yaml:/etc/otelcol/config.yaml -v /root/lab/otel/sock:/sock otel/opentelemetry-collector:0.162.0
113cb279333e6c4ecdd3e2816eb5bd595f02922515447768fd04c28525622105
$ docker logs otel 2>&1 | grep -o -E 'Starting [A-Z]+ server|"otelcol.component.id": "[^"]+"|"endpoint": "[^"]+"|Everything is ready'
Starting GRPC server
"otelcol.component.id": "otlp/unix"
"endpoint": "/sock/otlp.sock"
Starting GRPC server
"otelcol.component.id": "otlp"
"endpoint": "[::]:4317"
Starting HTTP server
"otelcol.component.id": "otlp"
"endpoint": "[::]:4318"
Everything is ready
```

`0.0.0.0` is logged as `[::]`: every address, IPv4 and IPv6. The collector's log lines are tab-separated text with a JSON object at the end, so `grep -o` pulls out the parts that matter.

## Nothing is sent until you ask

With no variable set and the default context, a command sends nothing:

```console runnable
$ env | grep -c OTEL; docker version --format "{{.Server.Version}}"
0
29.8.1
$ docker logs otel 2>&1 | grep -c ResourceMetrics
0
```

## What one command sends

Set `DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT` for one command. `http://` means plain gRPC, without TLS:

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker version --format "{{.Server.Version}}"
29.8.1
```

The command's output is the same, and it prints nothing about telemetry. The collector's log now holds one `ResourceMetrics`: everything this run of the CLI sent. Read it from a shell without the variable, or the `docker logs` command reports itself too.

```console runnable
$ docker logs otel 2>&1 | sed -n '/ResourceMetrics #0/,$p'
2026-09-30T01:45:07.717Z	info	ResourceMetrics #0
Resource SchemaURL: https://opentelemetry.io/schemas/1.37.0
Resource attributes:
     -> service.instance.id: Str(ea4cf619-2897-49e1-81af-317bc24525fe)
     -> service.name: Str(docker)
     -> telemetry.sdk.language: Str(go)
     -> telemetry.sdk.name: Str(opentelemetry)
     -> telemetry.sdk.version: Str(1.46.0)
ScopeMetrics #0
ScopeMetrics SchemaURL: 
InstrumentationScope github.com/docker/cli 29.8.1
Metric #0
Descriptor:
     -> Name: command.time
     -> Description: Measures the duration of the cobra command
     -> Unit: ms
     -> DataType: Sum
     -> IsMonotonic: true
     -> AggregationTemporality: Delta
NumberDataPoints #0
Data point attributes:
     -> command.name: Str(version)
     -> command.status.code: Int(0)
     -> command.stderr.isatty: Bool(false)
     -> command.stdin.isatty: Bool(false)
     -> command.stdout.isatty: Bool(false)
StartTimestamp: 2026-09-30 01:45:07.652653717 +0000 UTC
Timestamp: 2026-09-30 01:45:07.679840676 +0000 UTC
Value: 27.006208
```

**The resource**, who sent it:

| Attribute | Value | Where it comes from (from the source, `telemetry.go`) |
| --- | --- | --- |
| `service.instance.id` | a new UUID | Made for every run of the CLI: "Use a unique instance id so OTEL knows that each invocation of the CLI is its own instance. Without this, downstream OTEL processors may think the same process is restarting continuously." |
| `service.name` | `docker` | The base name of the program the shell ran, `os.Args[0]`. |
| `telemetry.sdk.*` | `go`, `opentelemetry`, `1.46.0` | The OTel Go SDK built into this CLI. |
| `Resource SchemaURL` | semantic conventions 1.37.0 | The version of the attribute names the CLI follows. |

**The scope**, `github.com/docker/cli 29.8.1`: the name of the meter that made the metric, and the CLI's version.

**The metric**, `command.time`:

| Field | Value | Meaning |
| --- | --- | --- |
| `Unit` | `ms` | Milliseconds. |
| `DataType: Sum`, `IsMonotonic: true` | a counter | It only goes up. Each run adds its duration. |
| `AggregationTemporality: Delta` | delta | The value is what happened since the last report, not a running total. The source's reason: "it can help with cardinality concerns for downstream processors since they can perform aggregation for a time interval and then discard the data once that time period has passed." |
| `StartTimestamp` to `Timestamp` | 27 ms apart | When the command started and when the metric was read. |
| `Value` | `27.006208` | The command's duration. |

The timer covers the command's own work, not the whole process. The CLI wraps each command's function: "start the timer as the first step of every cobra command" (from the source, `telemetry_utils.go`). Parsing flags and loading the config come before it.

**The data point attributes**, one measurement:

| Attribute | Value here | Meaning |
| --- | --- | --- |
| `command.name` | `version` | The command, without `docker`. |
| `command.status.code` | `0` | The exit status as the telemetry sees it. It is often wrong, as you will see. |
| `command.stdin.isatty`, `command.stdout.isatty`, `command.stderr.isatty` | `false` | Whether each stream is a terminal. This script's are not. |

### Two metrics the docs do not list

The docs (from the docs): "Docker CLI exports a single metric, `command.time`". The same `ResourceMetrics` goes on with a second scope:

```console runnable
$ docker logs otel 2>&1 | sed -n '/ResourceMetrics #0/,$p'
…
ScopeMetrics #1
ScopeMetrics SchemaURL: 
InstrumentationScope go.opentelemetry.io/contrib/instrumentation/net/http/otelhttp 0.71.0
Metric #0
Descriptor:
     -> Name: http.client.request.body.size
     -> Description: Size of HTTP client request bodies.
     -> Unit: By
     -> DataType: Histogram
     -> AggregationTemporality: Delta
HistogramDataPoints #0
Data point attributes:
     -> http.request.method: Str(GET)
     -> http.response.status_code: Int(200)
     -> network.protocol.name: Str(http)
     -> network.protocol.version: Str(1.1)
     -> server.address: Str(/var/run/docker.sock)
     -> url.scheme: Str(http)
StartTimestamp: 2026-09-30 01:45:07.654220051 +0000 UTC
Timestamp: 2026-09-30 01:45:07.679860384 +0000 UTC
Count: 1
Sum: 0.000000
Min: 0.000000
Max: 0.000000
ExplicitBounds #0: 0.000000
ExplicitBounds #1: 5.000000
```

The Engine API client inside the CLI is wrapped by `otelhttp`, OpenTelemetry's instrumentation for Go's HTTP client, so every API request is measured:

- **`http.client.request.body.size`**, in bytes (`By`): a histogram, so each data point has a `Count`, a `Sum`, a `Min` and a `Max`, and a count per bucket. Fifteen bounds follow the two shown: 0, 5, 10, 25, 50, 75, 100, 250, 500, 750, 1000, 2500, 5000, 7500 and 10000 bytes. `docker version` sent one `GET` with an empty body.
- **A second data point** has `http.request.method: HEAD`. That is the CLI's `HEAD /_ping`, which asks the daemon for its API version before the real request.
- **`server.address`** is the socket, `/var/run/docker.sock`. The attributes never name the path of the request (`/version`), only its method and status.

The second metric is the time each request took:

```console runnable
$ docker logs otel 2>&1 | sed -n '/ResourceMetrics #0/,$p'
…
Metric #1
Descriptor:
     -> Name: http.client.request.duration
     -> Description: Duration of HTTP client requests.
     -> Unit: s
     -> DataType: Histogram
     -> AggregationTemporality: Delta
HistogramDataPoints #0
Data point attributes:
     -> http.request.method: Str(GET)
     -> http.response.status_code: Int(200)
     -> network.protocol.name: Str(http)
     -> network.protocol.version: Str(1.1)
     -> server.address: Str(/var/run/docker.sock)
     -> url.scheme: Str(http)
StartTimestamp: 2026-09-30 01:45:07.654285592 +0000 UTC
Timestamp: 2026-09-30 01:45:07.679881301 +0000 UTC
Count: 1
Sum: 0.021597
Min: 0.021597
Max: 0.021597
ExplicitBounds #0: 0.005000
ExplicitBounds #1: 0.010000
…
Exemplars:
Exemplar #0
     -> Trace ID: 8389f90844d398d8611c3ce79a4b89d9
     -> Span ID: 14e039af31a172bd
     -> Timestamp: 2026-09-30 01:45:07.679364676 +0000 UTC
     -> Value: 0.021597
```

- **`http.client.request.duration`**, in seconds: the `GET` took 0.021597 s, 21.6 ms of the command's 27 ms. The `HEAD /_ping` data point after it took 0.002994 s.
- **`Exemplars`** link a measurement to the trace span it happened in. The CLI makes a span for every API request; you will see below why they almost never arrive.

### Every run is its own instance

Run the same command again and list the instance IDs, metric names and values in the log:

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker version --format "{{.Server.Version}}"
29.8.1
$ docker logs otel 2>&1 | grep -E "service.instance.id: |-> Name: command.time|^Value:"
     -> service.instance.id: Str(ea4cf619-2897-49e1-81af-317bc24525fe)
     -> Name: command.time
Value: 27.006208
     -> service.instance.id: Str(366509c9-2929-4150-a0f4-f00403dabe6a)
     -> Name: command.time
Value: 23.564750
```

Two runs, two instances, each with one delta value. Nothing is added up in the CLI: adding up is the job of whatever stores the metric, as the Prometheus section shows.

## When it is sent, and what a dead collector costs

The CLI does not send on a timer. From the source (`telemetry.go`, `telemetry_utils.go` and `cmd/docker/docker.go`):

- The metrics wait in a **manual reader**, which reports only when asked.
- When the command returns, the CLI records `command.time` and asks for a **flush**: the first export.
- When the CLI exits, it **shuts the meter provider down**: a second export, of anything recorded after the flush.
- Each export gets 50 ms: `const exportTimeout = 50 * time.Millisecond`. The reason, in the source's words: "We don't want CLI metrics to prevent the CLI from exiting so if there's some kind of issue we need to abort pretty quickly."

So a collector that is down costs at most two waits of 50 ms. This loop times `docker version` five times for each endpoint: none, the running collector, a port with nothing listening, and an address that never answers:

```bash runnable
for ep in "" http://localhost:4317 http://localhost:4999 http://10.255.255.1:4317; do
  echo "endpoint=[$ep]"
  for i in 1 2 3 4 5; do t0=$EPOCHREALTIME; DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=$ep docker version --format '{{.Client.Version}}' >/dev/null 2>&1; t1=$EPOCHREALTIME; printf '%s ' "$(echo "($t1 - $t0)*1000" | bc | awk '{printf "%d", $1}')"; done; echo ms
done
```

```text
endpoint=[]
39 34 28 29 33 ms
endpoint=[http://localhost:4317]
58 77 43 42 37 ms
endpoint=[http://localhost:4999]
130 132 132 136 138 ms
endpoint=[http://10.255.255.1:4317]
139 132 156 167 133 ms
```

- **No endpoint**: about 30 ms.
- **A working collector**: 10 to 40 ms more, for the two exports.
- **Nothing listening, or no answer at all**: about 100 ms more, the two 50 ms timeouts, whatever the reason.

**Every failure is silent.** The command's output and exit status do not change. The CLI hands OTel errors to a handler that logs them at debug level (from the source, `cli/debug/debug.go`): "The default is to log to the debug level which is only enabled when debugging is enabled." `docker -D` turns debug on:

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4999 docker -D version --format '{{.Client.Version}}' 2>&1 | sort -u
29.8.1
time="2026-09-30T01:41:18Z" level=debug msg="otel error" error="failed to upload metrics: context deadline exceeded: rpc error: code = Unavailable desc = connection error: desc = \"transport: Error while dialing: dial tcp [::1]:4999: connect: connection refused\""
```

The same line comes twice, once for the flush and once for the shutdown; `sort -u` keeps one. `context deadline exceeded` is the 50 ms running out, and the part after it is why: `connection refused`. `localhost` resolved to `[::1]` first.

## Where the CLI takes the endpoint from

The CLI looks in two places (from the source, `dockerExporterOTLPEndpoint` in `telemetry_docker.go`):

1. The **current context's metadata**: a field `otel`, an object whose key `OTEL_EXPORTER_OTLP_ENDPOINT` holds the endpoint.
2. The **variable** `DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT`, which replaces the context's value when it is set and not empty. The source's comment: "Override with env var value if it exists AND IS SET (ignore otel defaults for this override when the key exists but is empty)".

With neither, the CLI makes no exporter at all.

### The standard variable does nothing on its own

OpenTelemetry SDKs read `OTEL_EXPORTER_OTLP_ENDPOINT`. The CLI finds its collector only through the two places above:

```console runnable
$ OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker -D version --format '{{.Client.Version}}'
29.8.1
$ got
0
$ OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4999 docker version --format '{{.Client.Version}}'
29.8.1
$ got
0
```

`got` is a small helper that counts the CLI's `ResourceMetrics` (lines with `service.name: Str(docker`) that reached the collector since the command. Zero both times: the first run had no endpoint at all, not even a debug error, and in the second the CLI's own variable pointed at the dead port.

### An endpoint in a context

A context is stored as `meta.json` in a folder named after the SHA-256 of the context's name:

```console runnable
$ docker context create lab-otel --docker host=unix:///var/run/docker.sock
lab-otel
Successfully created context "lab-otel"
$ printf lab-otel | sha256sum; ls ~/.docker/contexts/meta/
374050d3ffa0484ee58596f709aae94df9c3884b0e83e8d5f83ac8da0e625d22  -
374050d3ffa0484ee58596f709aae94df9c3884b0e83e8d5f83ac8da0e625d22
$ cat ~/.docker/contexts/meta/374050d3ffa0484ee58596f709aae94df9c3884b0e83e8d5f83ac8da0e625d22/meta.json; echo
{"Name":"lab-otel","Metadata":{},"Endpoints":{"docker":{"Host":"unix:///var/run/docker.sock","SkipTLSVerify":false}}}
```

`docker context create` and `docker context update` have no flag for `otel`, so write the field into `Metadata` with `jq`:

```console runnable
$ M=~/.docker/contexts/meta/$(printf lab-otel | sha256sum | cut -d' ' -f1)/meta.json && jq '.Metadata.otel = {"OTEL_EXPORTER_OTLP_ENDPOINT": "http://localhost:4317"}' $M > $M.new && mv $M.new $M
$ docker context inspect lab-otel | jq '.[0].Metadata'
{
  "otel": {
    "OTEL_EXPORTER_OTLP_ENDPOINT": "http://localhost:4317"
  }
}
```

Now every command that uses this context reports itself, with no variable:

```console runnable
$ docker --context lab-otel version --format "{{.Client.Version}}"
29.8.1
$ got
1
$ docker context use lab-otel && docker ps -q && docker context use default
lab-otel
Current context is now "lab-otel"
1452e9d56f3d
default
Current context is now "default"
$ got; since | grep -E "command.name"
2
     -> command.name: Str(ps)
     -> command.name: Str(context use)
```

`since` prints the collector's log from the helper's mark on, and `1452e9d56f3d` is the collector's container in that run. Two commands reported: `ps`, and the second `context use`, which ran while `lab-otel` was still the current context. The first `context use` ran under `default` and sent nothing.

The variable beats the context, and an empty variable does not:

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT= docker --context lab-otel version --format "{{.Client.Version}}"
29.8.1
$ got
1
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4999 docker --context lab-otel version --format "{{.Client.Version}}"
29.8.1
$ got
0
```

- **Empty**: ignored, so the context's endpoint is used and the metric arrives. You cannot turn the context's telemetry off with an empty variable.
- **Set**: used instead of the context's. Pointing it at a dead port is the one way to stop a context's reports without editing the context, at the cost of 100 ms per command.

`docker context export` writes `meta.json` into its archive as it is, `otel` field and all, so an imported context reports to the same place.

A wrong shape is skipped with a debug message. Here `otel` is a string instead of an object:

```console runnable
$ M=~/.docker/contexts/meta/$(printf lab-otel | sha256sum | cut -d" " -f1)/meta.json; jq -c ".Metadata.otel = \"http://localhost:4317\"" $M > $M.new && mv $M.new $M && cat $M; echo
{"Name":"lab-otel","Metadata":{"otel":"http://localhost:4317"},"Endpoints":{"docker":{"Host":"unix:///var/run/docker.sock","SkipTLSVerify":false}}}

$ docker --context lab-otel -D version --format "{{.Client.Version}}"
time="2026-09-30T01:41:42Z" level=debug msg="otel error" error="unexpected type for field \"otel\": string (expected: map[string]interface {})"
time="2026-09-30T01:41:42Z" level=debug msg="otel error" error="unexpected type for field \"otel\": string (expected: map[string]interface {})"
29.8.1
$ got
0
$ docker context rm lab-otel
lab-otel
```

The lookup runs twice, once for the metric exporter and once for the trace exporter, so the message comes twice.

### Docker Desktop reports every command this way

This is the `desktop-linux` context that Docker Desktop creates on a Mac (the home folder replaced by `<HOME>`):

```console runnable
$ docker context inspect desktop-linux | jq '.[0].Metadata'
{
  "Description": "Docker Desktop",
  "GODEBUG": "x509negativeserial=1",
  "otel": {
    "OTEL_EXPORTER_OTLP_ENDPOINT": "unix://<HOME>/.docker/run/user-analytics.otlp.grpc.sock"
  }
}
$ ls ~/.docker/run/ | grep otlp
user-analytics.otlp.grpc.sock
```

- **`otel`** points the CLI at a Unix socket that Docker Desktop listens on, named `user-analytics`. With this context, every `docker` command sends `command.time` and the HTTP metrics there, with no variable set. Setting `DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT` sends them to your collector instead, since the variable wins.
- **`GODEBUG`** is another field the CLI reads from a context: when the shell has no `GODEBUG` of its own and the context is not `default`, the CLI applies the context's value to itself (from the source, `cli.go`). `x509negativeserial=1` lets Go accept certificates with a negative serial number.

## Endpoint forms

The CLI parses the value as a URL and looks only at its scheme (from the source, `dockerExporterOTLPEndpoint`):

- **`unix`**: the path becomes a gRPC Unix socket address.
- **`https`**: TLS is used; for every other form the connection is plain.
- **`http`** and **`https`**: the host and the path are joined into the address.
- **Anything else**: the value is passed on unchanged.

Each form was tried with `docker -D version` against the collector above:

| Value | Result |
| --- | --- |
| `http://localhost:4317` | Arrives. |
| `localhost:4317` | Arrives. `localhost` parses as the scheme, so the value is passed on as it is, and it is a valid gRPC address. |
| `unix:///root/lab/otel/sock/otlp.sock` | Arrives, through the `otlp/unix` receiver. |
| `http://localhost:4318` | Lost: `error reading server preface: http2: failed reading the frame payload: http2: frame too large, note that the frame header looked like an HTTP/1.1 header`. Port 4318 is the collector's HTTP receiver, and the CLI speaks only gRPC. |
| `https://localhost:4317` | Lost: `transport: authentication handshake failed: tls: first record does not look like a TLS handshake`. The receiver has no TLS. |
| `grpc://localhost:4317` | Lost: `invalid target address grpc://localhost:4317, error info: address grpc://localhost:4317:443: too many colons in address`. `grpc` is not a scheme the CLI knows. |
| `http://localhost:4317/v1/metrics` | Lost: `dial tcp: lookup tcp/4317/v1/metrics: unknown port`. The path is joined to the host, and gRPC has no paths. |

The two that work without a scheme, `localhost:4317` and the socket:

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=localhost:4317 docker -D version --format '{{.Client.Version}}' 2>&1 | sort -u
29.8.1
$ got
1
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=unix:///root/lab/otel/sock/otlp.sock docker -D version --format '{{.Client.Version}}' 2>&1 | sort -u
29.8.1
$ got
1
```

The socket belongs to the collector's user, 10001, and its folder had to be writable for that user (`chmod 777` on `/root/lab/otel/sock`). It also outlives the collector. Remove the container and start a new one with the same folder, and the new one stops at once:

```console runnable
$ ls -l /root/lab/otel/sock
total 0
srwxr-xr-x    1 10001    10001            0 Sep 30 01:44 otlp.sock
$ docker run -d --name otel -p 4317:4317 -p 4318:4318 -v /root/lab/otel/otelcol.yaml:/etc/otelcol/config.yaml -v /root/lab/otel/sock:/sock otel/opentelemetry-collector:0.162.0 >/dev/null; sleep 2; docker ps -a --filter name=otel --format "{{.Names}} {{.Status}}"
otel Exited (1) 1 second ago
$ docker logs otel 2>&1 | grep -o -E 'Error: .*|error.*address already in use.*' | head -3 | cut -c1-300
error	graph/graph.go:454	Failed to start component	{"resource": {"service.instance.id": "5ba30bd5-54c7-4d0d-9cff-016be5d1d215", "service.name": "otelcol", "service.version": "0.162.0"}, "error": "listen unix /sock/otlp.sock: bind: address already in use", "type": "Receiver", "id": "otlp/unix"}
Error: cannot start pipelines: failed to start "otlp/unix" receiver: listen unix /sock/otlp.sock: bind: address already in use
$ rm /root/lab/otel/sock/otlp.sock
```

One receiver that cannot start stops the whole collector. Delete the old socket before each start.

## What the attributes say, and where they are wrong

For each command below, the collector's part shows the resource and the `command.time` point of each `ResourceMetrics` the CLI sent, and nothing else. An empty part means nothing arrived.

### Exit statuses

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker run --rm busybox:1.37 sh -c "exit 3"; echo "exit status $?"
exit status 3
## collector
Resource attributes:
     -> service.instance.id: Str(83f88046-53fe-49d6-89d9-22934a850563)
     -> service.name: Str(docker)
     -> telemetry.sdk.language: Str(go)
     -> telemetry.sdk.name: Str(opentelemetry)
     -> telemetry.sdk.version: Str(1.46.0)
     -> command.error.type: Str(generic)
     -> command.name: Str(run)
     -> command.status.code: Int(1)
     -> command.stderr.isatty: Bool(false)
     -> command.stdin.isatty: Bool(false)
     -> command.stdout.isatty: Bool(false)
Value: 393.460667
```

The shell got **3**; the metric says **1**. It also has an attribute the docs do not list, **`command.error.type: generic`**, which appears only when the command failed. From the source (`attributesFromError` in `telemetry_utils.go`):

```go
	if err != nil {
		exitCode = 1
		if stderr, ok := err.(statusError); ok {
```

`statusError` is a type defined in that same file. The commands report their exit statuses in another type, `cli.StatusError`, the one `cmd/docker/docker.go` turns into the process's exit status (from the source, `getExitCode`: "If err is a [cli.StatusError] and has a StatusCode set, it uses the status-code from it"). The check never matches, so every failure is recorded as 1:

| Command | Shell's exit status | `command.status.code` | `command.error.type` |
| --- | --- | --- | --- |
| `docker run --rm busybox:1.37 sh -c "exit 3"` | 3 | 1 | `generic` |
| `docker run --rm busybox:1.37 nosuchprogram` | 127 | 1 | `generic` |
| `docker nosuchcmd` | 1 | 1 | `generic` |
| `timeout -s INT 2 docker events` (Ctrl-C) | 130 | 1 | `generic` |
| `docker image ls --badflag` | 125 | nothing sent | |

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 timeout -s INT 2 docker events; echo "exit status $?"
exit status 130
## collector
Resource attributes:
     -> service.instance.id: Str(854747c5-44a9-4291-b599-0e6583c33f27)
     -> service.name: Str(docker)
     -> telemetry.sdk.language: Str(go)
     -> telemetry.sdk.name: Str(opentelemetry)
     -> telemetry.sdk.version: Str(1.46.0)
     -> command.error.type: Str(generic)
     -> command.name: Str(events)
     -> command.status.code: Int(1)
     -> command.stderr.isatty: Bool(false)
     -> command.stdin.isatty: Bool(false)
     -> command.stdout.isatty: Bool(false)
Value: 1989.599875
```

- **Ctrl-C** is recorded as `generic`, not `canceled`. The source gives `canceled` only when the error is Go's `context.Canceled`, and `docker events` returns something else when interrupted. The metric was still sent, after 1,990 ms: the export uses a new context so that "we get metrics for cancelled commands" (from the source).
- **A flag error** sends nothing at all. The flags are checked before the command's function runs, and the timer lives in that function.

So `command.status.code` tells you "worked" (0) or "failed" (1), no more. Count failures with `command_status_code != "0"`; do not expect 125, 126, 127 or a container's own status.

### Command names

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker nosuchcmd; echo "exit status $?"
docker: unknown command: docker nosuchcmd

Run 'docker --help' for more information
exit status 1
## collector
Resource attributes:
     -> service.instance.id: Str(64a104ed-7528-4525-94b9-f51dfe48d6c8)
     -> service.name: Str(docker)
     -> telemetry.sdk.language: Str(go)
     -> telemetry.sdk.name: Str(opentelemetry)
     -> telemetry.sdk.version: Str(1.46.0)
     -> command.error.type: Str(generic)
     -> command.name: Str()
     -> command.status.code: Int(1)
     -> command.stderr.isatty: Bool(false)
     -> command.stdin.isatty: Bool(false)
     -> command.stdout.isatty: Bool(false)
Value: 0.136750
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker image >/dev/null; echo "exit status $?"
…
exit status 0
## collector
Resource attributes:
     -> service.instance.id: Str(f1af1b52-81c3-4ecb-a2e9-950d1b290a13)
     -> service.name: Str(docker)
     -> telemetry.sdk.language: Str(go)
     -> telemetry.sdk.name: Str(opentelemetry)
     -> telemetry.sdk.version: Str(1.46.0)
     -> command.name: Str(image)
     -> command.status.code: Int(0)
     -> command.stderr.isatty: Bool(false)
     -> command.stdin.isatty: Bool(false)
     -> command.stdout.isatty: Bool(false)
Value: 196.040916
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker image ls --help >/dev/null; echo "exit status $?"
exit status 0
## collector
Resource attributes:
     -> service.instance.id: Str(62598ef9-ef40-4970-ac41-d21effd3e556)
     -> service.name: Str(docker)
     -> telemetry.sdk.language: Str(go)
     -> telemetry.sdk.name: Str(opentelemetry)
     -> telemetry.sdk.version: Str(1.46.0)
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker images -q
310a800ad69e
310a800ad69e
efd719c99d83
bdf57e528e45
## collector
Resource attributes:
     -> service.instance.id: Str(d9fe165a-3e2b-4c15-a1fb-959cfa20dd19)
     -> service.name: Str(docker)
     -> telemetry.sdk.language: Str(go)
     -> telemetry.sdk.name: Str(opentelemetry)
     -> telemetry.sdk.version: Str(1.46.0)
     -> command.name: Str(images)
     -> command.status.code: Int(0)
     -> command.stderr.isatty: Bool(false)
     -> command.stdin.isatty: Bool(false)
     -> command.stdout.isatty: Bool(false)
Value: 83.279833
```

- **`command.name`** is the command's full path without the first word (from the source, `getCommandName`: "The root command's name is excluded"). `docker nosuchcmd` ran the root command, so the name is **empty**. `docker image` alone prints the group's help (to stderr, the `…` above) and is recorded as `image`.
- **`--help`** sends a `ResourceMetrics` with no `command.time` in it: help is printed instead of running the command, so the timer never starts.
- **Aliases keep their own names.** `docker images` is recorded as `images`, `docker image ls` as `image ls`, `docker ps` as `ps` and `docker container ls` as `container ls`. Add them together when you count "list images".

### Terminals

The three `isatty` attributes say how the command was run. The same `docker version`, run three ways in a real terminal:

```text
     -> command.name: Str(version)
     -> command.stderr.isatty: Bool(true)
     -> command.stdin.isatty: Bool(true)
     -> command.stdout.isatty: Bool(true)
     -> command.name: Str(version)
     -> command.stderr.isatty: Bool(true)
     -> command.stdin.isatty: Bool(true)
     -> command.stdout.isatty: Bool(false)
     -> command.name: Str(version)
     -> command.stderr.isatty: Bool(false)
     -> command.stdin.isatty: Bool(false)
     -> command.stdout.isatty: Bool(true)
```

1. Plain, typed by a person: all three `true`.
2. `> /dev/null`: stdout is a file.
3. `echo | docker version … 2>/dev/null`: stdin is a pipe and stderr a file.

All three `false`, as in every script run in this lesson, means a script or CI job.

### Resource attributes you add

The CLI builds its resource with the SDK's standard environment reader, so the two standard variables work:

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 OTEL_RESOURCE_ATTRIBUTES="team=platform,docker.cli.fake=yes" OTEL_SERVICE_NAME=labcli docker version --format "{{.Client.Version}}"
29.8.1
## collector
Resource attributes:
     -> docker.cli.fake: Str(yes)
     -> service.instance.id: Str(8a53e2e5-39ff-4776-9c05-39988a0596ad)
     -> service.name: Str(labcli)
     -> team: Str(platform)
     -> telemetry.sdk.language: Str(go)
     -> telemetry.sdk.name: Str(opentelemetry)
     -> telemetry.sdk.version: Str(1.46.0)
     -> command.name: Str(version)
     -> command.status.code: Int(0)
     -> command.stderr.isatty: Bool(false)
     -> command.stdin.isatty: Bool(false)
     -> command.stdout.isatty: Bool(false)
Value: 30.045958
```

- **`OTEL_RESOURCE_ATTRIBUTES`** is a comma-separated list of `key=value` pairs; each one becomes a resource attribute. Use it to tag a machine, a team or a CI job.
- **`OTEL_SERVICE_NAME`** replaces `service.name`.
- **`docker.cli.fake`** arrived. The CLI removes attributes starting with `docker.cli.` from the variable, but only from the copy it passes to plugins, after its own resource is built. The Plugins section below shows why.

Without `OTEL_SERVICE_NAME`, the name is whatever the program was called:

```console runnable
$ ln -s "$(command -v docker)" /usr/local/bin/dk && DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 dk version --format "{{.Client.Version}}"; rm -f /usr/local/bin/dk
29.8.1
$ since | grep "service.name: Str(d"
     -> service.name: Str(dk)
```

A pair without `=` is reported, with `-D` only, and the rest is sent as usual:

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 OTEL_RESOURCE_ATTRIBUTES=bad docker -D version --format "{{.Client.Version}}"
time="2026-09-30T01:39:49Z" level=debug msg="otel error" error="error detecting resource: partial resource: missing value: [bad]"
time="2026-09-30T01:39:49Z" level=debug msg="otel error" error="error detecting resource: partial resource: missing value: [bad]"
time="2026-09-30T01:39:49Z" level=debug msg="otel error" error="partial resource: missing value: [bad]"
time="2026-09-30T01:39:49Z" level=debug msg="otel error" error="partial resource: missing value: [bad]"
29.8.1
```

## Traces: made for every request, rarely sent

The exemplars earlier held trace and span IDs: the CLI makes a span for every API request. The collector's `traces` pipeline had received nothing after all the commands so far. A command that runs longer than five seconds changes that:

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker run --rm busybox:1.37 sleep 7
(took 7.46 s)
$ since | grep -E "info\s+(Metrics|Traces)" | cut -c26-60
info	Traces	{"resource": {"service.
info	Metrics	{"resource": {"service
info	Metrics	{"resource": {"service
(took 2.05 s)
$ since | grep -E "^Span #|    Name|    Start time|    End time" | sed -E "s/[0-9a-f]{64}/<id>/"
Span #0
    Name           : HEAD /_ping
    Start time     : 2026-09-30 01:39:54.156363669 +0000 UTC
    End time       : 2026-09-30 01:39:54.157388752 +0000 UTC
Span #1
    Name           : HEAD /_ping
    Start time     : 2026-09-30 01:39:54.157441586 +0000 UTC
    End time       : 2026-09-30 01:39:54.157788336 +0000 UTC
Span #2
    Name           : POST /v1.56/containers/create
    Start time     : 2026-09-30 01:39:54.158446211 +0000 UTC
    End time       : 2026-09-30 01:39:54.246927377 +0000 UTC
Span #3
    Name           : POST /v1.56/containers/<id>/start
    Start time     : 2026-09-30 01:39:54.251052919 +0000 UTC
    End time       : 2026-09-30 01:39:54.397464086 +0000 UTC
(took 2.06 s)
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker run --rm busybox:1.37 true
(took 0.34 s)
$ since | grep -E "info\s+(Metrics|Traces)" | cut -c26-60
info	Metrics	{"resource": {"service
(took 2.04 s)
```

- **One batch of traces** arrived for the 7-second run, with four spans: two pings, the create and the start, all finished in the first 0.25 s. The requests that ended later, when the container exited, were never sent.
- **The 0.34-second run** sent no traces at all.
- **Two `Metrics` exports** for the long run: the flush after the command and the shutdown, which had data this time.

The reason is in the source. The trace provider sends spans through a **batcher** (`sdktrace.WithBatcher`), which exports on a timer, every five seconds in the Go SDK. `runDocker` in `cmd/docker/docker.go` shuts down the meter provider when the CLI exits, and nothing shuts down the trace provider, so the spans still in the batch are dropped. The docs promise only metrics, and metrics are what you get.

## Plugins

`docker buildx`, `docker compose` and other CLI plugins are separate programs. The CLI starts them with extra variables. A plugin that prints them:

```console runnable
$ cat ~/.docker/cli-plugins/docker-envdump
#!/bin/sh
# docker-envdump: a CLI plugin that prints the variables the docker CLI gives it
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion": "0.1.0", "Vendor": "Switchyard lab", "Version": "0.1.0", "ShortDescription": "Print the OTEL and DOCKER_CLI variables"}'
  exit 0
fi
env | grep -E '^(OTEL_|DOCKER_CLI_)' | sort
$ docker envdump
DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND=docker
DOCKER_CLI_PLUGIN_SOCKET=@docker_cli_7ff7dad4b9c34d5b26e84a442d55f076
OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker%20envdump
$ OTEL_RESOURCE_ATTRIBUTES="team=platform,docker.cli.fake=yes" docker envdump
DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND=docker
DOCKER_CLI_PLUGIN_SOCKET=@docker_cli_75f4d4133eb9e451a33088c3cb91fc28
OTEL_RESOURCE_ATTRIBUTES=team=platform,docker.cli.cobra.command_path=docker%20envdump
```

- **`OTEL_RESOURCE_ATTRIBUTES`** gets `docker.cli.cobra.command_path`, the command that ran the plugin, encoded like OTel baggage (the space is `%20`). Your own attributes are kept in front, except those starting with `docker.cli.`: the CLI reserves that prefix, so `docker.cli.fake` was removed.
- **`DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND`** and **`DOCKER_CLI_PLUGIN_SOCKET`** belong to the plugin protocol, not to telemetry.

The CLI does not time a plugin command itself. The plugin reports on its own, if it knows how:

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker envdump
DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317
DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND=docker
DOCKER_CLI_PLUGIN_SOCKET=@docker_cli_4a0d54f6dfa6d5811355244070e156b6
OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker%20envdump
$ got; since | grep -E "command.name|service.name"
0
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker buildx ls >/dev/null
$ since | grep -E "info\s+(Metrics|Traces)" | cut -c26-45; since | grep -E "service.name|docker.cli|command.name|-> Name:|^    Name|InstrumentationScope" | sort | uniq -c
…
      1      -> Name: command.time
      1      -> Name: http.client.request.body.size
      1      -> Name: http.client.request.duration
      1      -> command.name: Str(buildx ls)
      1      -> docker.cli.cobra.command_path: Str(docker buildx)
      1      -> service.name: Str(docker-buildx)
…
      1 InstrumentationScope github.com/docker/cli unknown-version
      1 InstrumentationScope go.opentelemetry.io/contrib/instrumentation/net/http/otelhttp 0.70.0
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker compose ls
NAME                STATUS              CONFIG FILES
$ since | grep -E "info\s+(Metrics|Traces)" | cut -c26-45; since | grep -E "service.name|docker.cli|command.name|-> Name:|^    Name|InstrumentationScope" | sort | uniq -c
…
      1      -> Name: command.time
      1      -> Name: http.client.request.body.size
      1      -> Name: http.client.request.duration
      1      -> command.name: Str(compose ls)
      1      -> docker.cli.cobra.command_path: Str(docker compose)
      1      -> service.name: Str(docker-compose)
…
      1 InstrumentationScope github.com/docker/cli unknown-version
      1 InstrumentationScope go.opentelemetry.io/contrib/instrumentation/net/http/otelhttp 0.71.0
```

- **`docker envdump`**: the variable reached the plugin, but nothing arrived. A shell script has no OTel SDK, and the CLI sends nothing for plugin commands.
- **buildx and compose** are built on the CLI's own library, so they read the same variable and context, and send the same three metrics with their own resource: `service.name` is the plugin's program name (`docker-buildx`, `docker-compose`), `docker.cli.cobra.command_path` says which `docker` command ran it, and `command.name` includes the plugin's name.
- **`unknown-version`**: the plugins build the CLI's library without the CLI's version, so the scope has none.

## The docs' recipe: a collector and Prometheus

The docs' setup has three files in one folder. Prometheus stores the metrics; the collector receives them from the CLI and offers them to Prometheus. From the docs:

```yaml
name: cli-otel
services:
  prometheus:
    image: prom/prometheus
    command:
      - "--config.file=/etc/prometheus/prom.yml"
    ports:
      # Publish the Prometheus frontend on localhost:9091
      - 9091:9090
    restart: always
    volumes:
      # Store Prometheus data in a volume:
      - prom_data:/prometheus
      # Mount the prom.yml config file
      - ./prom.yml:/etc/prometheus/prom.yml
  otelcol:
    image: otel/opentelemetry-collector
    restart: always
    depends_on:
      - prometheus
    ports:
      - 4317:4317
    volumes:
      # Mount the otelcol.yml config file
      - ./otelcol.yml:/etc/otelcol/config.yaml

volumes:
  prom_data:
```

- **`prometheus`** publishes its web page and API on port **9091** of the host (9090 in the container), keeps its data in the `prom_data` volume, and reads `prom.yml`.
- **`otelcol`** publishes **4317**, the OTLP gRPC port, and nothing else. Port 8889, where it offers the metrics, stays on the Compose network, where Prometheus reaches it by the service name.

```yaml
# Receive signals over gRPC and HTTP
receivers:
  otlp:
    protocols:
      grpc:
      http:

# Establish an endpoint for Prometheus to scrape from
exporters:
  prometheus:
    endpoint: "0.0.0.0:8889"

service:
  pipelines:
    metrics:
      receivers: [otlp]
      exporters: [prometheus]
```

That is `otelcol.yml`, from the docs:

- **`receivers.otlp.protocols`** turns on OTLP over gRPC and over HTTP, each with an empty block, so with the collector's default address.
- **`exporters.prometheus`** is the other direction: it serves the metrics it received as a Prometheus page on port 8889, for Prometheus to fetch ("scrape").
- **`service.pipelines.metrics`** connects the two for metrics. There is no `traces` pipeline, so the collector has nowhere to put spans.

```yaml
# Configure Prometheus to scrape the OpenTelemetry collector endpoint
scrape_configs:
  - job_name: "otel-collector"
    scrape_interval: 1s
    static_configs:
      - targets: ["otelcol:8889"]
```

And `prom.yml`: fetch `otelcol:8889/metrics` every second, and label what is fetched `job="otel-collector"`.

### Following the docs

The docs run `docker compose up` in the foreground; `-d` gives the terminal back:

```console runnable
$ docker compose up -d 2>&1 | tail -5
 Container cli-otel-otelcol-1 Created 
 Container cli-otel-prometheus-1 Starting 
 Container cli-otel-prometheus-1 Started 
 Container cli-otel-otelcol-1 Starting 
 Container cli-otel-otelcol-1 Started 
$ docker image ls prom/prometheus
IMAGE                    ID             DISK USAGE   CONTENT SIZE   EXTRA
prom/prometheus:latest   efd719c99d83        357MB          105MB   U    
$ docker compose ps --format "table {{.Service}}\t{{.Status}}\t{{.Ports}}"
SERVICE      STATUS         PORTS
otelcol      Up 4 seconds   4318/tcp, 0.0.0.0:4317->4317/tcp, [::]:4317->4317/tcp, 55679/tcp
prometheus   Up 4 seconds   0.0.0.0:9091->9090/tcp, [::]:9091->9090/tcp
```

Both services are up, 4317 is published, and Prometheus's image adds 357 MB to the disk. Now steps 2 and 3 of the docs:

```console runnable
$ export DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317; docker version --format "{{.Client.Version}}"
29.8.1
$ curl -s "localhost:9091/api/v1/query?query=command_time_milliseconds_total" | jq -c .
{"status":"success","data":{"resultType":"vector","result":[]}}
```

The `curl` asks Prometheus's HTTP API the query the docs type into the web page, `command_time_milliseconds_total`: an empty `result`. Nothing arrived. The CLI said nothing, as usual; `-D` shows why:

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker -D version --format "{{.Client.Version}}"
29.8.1
time="2026-09-30T01:36:09Z" level=debug msg="otel error" error="failed to upload metrics: context deadline exceeded: rpc error: code = Unavailable desc = write tcp [::1]:60804->[::1]:4317: write: broken pipe"
time="2026-09-30T01:36:09Z" level=debug msg="otel error" error="failed to upload metrics: context deadline exceeded: rpc error: code = Unavailable desc = write tcp [::1]:60804->[::1]:4317: write: broken pipe"
```

The CLI connected to `[::1]:4317`, the published port, and the connection was closed under it: **broken pipe**, once for the flush and once for the shutdown. The collector's own sockets show where it listens:

```console runnable
$ nsenter -t $(docker inspect -f "{{.State.Pid}}" cli-otel-otelcol-1) -n netstat -ltn
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State       
tcp        0      0 127.0.0.1:4317          0.0.0.0:*               LISTEN      
tcp        0      0 127.0.0.1:4318          0.0.0.0:*               LISTEN      
tcp        0      0 127.0.0.11:40867        0.0.0.0:*               LISTEN      
tcp        0      0 127.0.0.1:8888          0.0.0.0:*               LISTEN      
tcp        0      0 :::8889                 :::*                    LISTEN      
```

`nsenter -t PID -n` runs `netstat` in the network namespace of the process `PID`, the collector's; `-ltn` lists listening TCP sockets with numbers.

- **`127.0.0.1:4317` and `127.0.0.1:4318`**: the gRPC and HTTP receivers listen only on the container's loopback. The published port forwards to the container's own address on its network, where nothing listens.
- **`:::8889`**: the Prometheus exporter, with its `0.0.0.0` endpoint, listens on every address. Prometheus reaches it.
- **`127.0.0.1:8888`**: the collector's own metrics. **`127.0.0.11:40867`**: Docker's DNS server for the Compose network.

An empty `grpc:` block means the receiver's default endpoint, `localhost:4317`. The image's own config file sets it explicitly, with a warning about why the default is local:

```console runnable
$ docker create --name cfg otel/opentelemetry-collector >/dev/null && docker cp cfg:/etc/otelcol/config.yaml /root/lab/otel/default.yaml && docker rm cfg >/dev/null && cat /root/lab/otel/default.yaml
# To limit exposure to denial of service attacks, change the host in endpoints below from 0.0.0.0 to a specific network interface.
# See https://github.com/open-telemetry/opentelemetry-collector/blob/main/docs/security-best-practices.md#safeguards-against-denial-of-service-attacks
…
receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:4317
      http:
        endpoint: 0.0.0.0:4318
…
```

The docs' file replaces that one, and loses the two endpoints.

### The fix

Give both receivers an endpoint on every address:

```console runnable
$ cat otelcol.yml
# Receive signals over gRPC and HTTP
receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:4317
      http:
        endpoint: 0.0.0.0:4318

# Establish an endpoint for Prometheus to scrape from
exporters:
  prometheus:
    endpoint: "0.0.0.0:8889"

service:
  pipelines:
    metrics:
      receivers: [otlp]
      exporters: [prometheus]
$ docker compose restart otelcol
 Container cli-otel-otelcol-1 Restarting 
 Container cli-otel-otelcol-1 Started 
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker -D version --format "{{.Client.Version}}"
29.8.1
```

`docker compose restart` is enough here: the file is bind-mounted and was rewritten in place (`cat >` keeps the same inode), so the container already sees the new content, and the collector reads it at start. An editor that saves by writing a new file and renaming it leaves the container with the old one, since a single-file bind mount follows the inode; then recreate the service with `docker compose up -d --force-recreate otelcol`. The debug lines are gone. Three more commands, one of them failing:

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker ps -q
ae0c8e76ed6f
6f2f870a2597
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker container ls -q
ae0c8e76ed6f
6f2f870a2597
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker image inspect nothing-here
[]
Error response from daemon: No such image: nothing-here:latest
```

### What the collector offers Prometheus

Port 8889 is not published, so read it from inside the collector's network namespace, like `netstat` above. `wget` is busybox's, the node's:

```console runnable
$ curl -s localhost:8889/metrics 2>&1 | head -3; nsenter -t $(docker inspect -f "{{.State.Pid}}" cli-otel-otelcol-1) -n wget -qO- localhost:8889/metrics | grep -v "^#" | head -40
command_time_milliseconds_total{command_name="container ls",command_status_code="0",command_stderr_isatty="false",command_stdin_isatty="false",command_stdout_isatty="false",instance="5eac1efd-477c-4449-a06d-d71f6184fd06",job="docker",otel_scope_name="github.com/docker/cli",otel_scope_schema_url="",otel_scope_version="29.8.1"} 20.281625
command_time_milliseconds_total{command_name="ps",command_status_code="0",command_stderr_isatty="false",command_stdin_isatty="false",command_stdout_isatty="false",instance="21a01758-a9de-4b5c-a617-8a9b56594138",job="docker",otel_scope_name="github.com/docker/cli",otel_scope_schema_url="",otel_scope_version="29.8.1"} 12.682958
command_time_milliseconds_total{command_name="version",command_status_code="0",command_stderr_isatty="false",command_stdin_isatty="false",command_stdout_isatty="false",instance="60159815-3b53-4b8a-9d60-1230112fc012",job="docker",otel_scope_name="github.com/docker/cli",otel_scope_schema_url="",otel_scope_version="29.8.1"} 6.385834
command_time_milliseconds_total{command_error_type="generic",command_name="image inspect",command_status_code="1",command_stderr_isatty="false",command_stdin_isatty="false",command_stdout_isatty="false",instance="6026e468-add4-4e61-884c-e6a045a356a9",job="docker",otel_scope_name="github.com/docker/cli",otel_scope_schema_url="",otel_scope_version="29.8.1"} 1.862708
…
```

The `curl` on the node printed nothing: 8889 is closed there. Each line is one series: a name, labels in braces, and the value, in the Prometheus text format. The exporter turned the OTel names into Prometheus names:

| OTel | Prometheus | Why |
| --- | --- | --- |
| `command.time`, unit `ms`, a monotonic Sum | `command_time_milliseconds_total` | Dots become `_`, the unit is spelled out, and a counter gets `_total`. |
| attribute `command.status.code` | label `command_status_code` | Dots become `_`; values become strings. |
| resource `service.name` | label `job` | The two resource attributes that name the sender become Prometheus's usual `job` and `instance`. |
| resource `service.instance.id` | label `instance` | |
| scope name and version | `otel_scope_name`, `otel_scope_version` | The scope has no schema URL, so `otel_scope_schema_url` is empty. |
| `http.client.request.body.size`, a histogram in `By` | `http_client_request_body_size_bytes_bucket`, `_sum`, `_count` | A histogram becomes one series per bucket, plus the sum and the count. |

And `ps` and `container ls` are separate series, as the Terminals section said.

### What Prometheus stores

```console runnable
$ curl -s "localhost:9091/api/v1/label/__name__/values" | jq -c .
{"status":"success","data":["command_time_milliseconds_total","http_client_request_body_size_bytes_bucket","http_client_request_body_size_bytes_count","http_client_request_body_size_bytes_sum","http_client_request_duration_seconds_bucket","http_client_request_duration_seconds_count","http_client_request_duration_seconds_sum","scrape_duration_seconds","scrape_samples_post_metric_relabeling","scrape_samples_scraped","scrape_series_added","target_info","up"]}
```

`/api/v1/label/__name__/values` lists every metric name Prometheus has. The CLI's three metrics, as the exporter named them; `target_info`, which comes up below; and `scrape_*` and `up`, which Prometheus records about each scrape itself.

The same stack again after a clean start, with five commands: `docker version` three times, `docker ps` and a failing `docker image inspect`. `curl --data-urlencode` sends the query encoded, spaces and braces included:

```console runnable
$ export DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317; for i in 1 2 3; do docker version --format '{{.Client.Version}}'; done; docker ps -q | wc -l; docker image inspect nothing-here >/dev/null
29.8.1
29.8.1
29.8.1
2
Error response from daemon: No such image: nothing-here:latest
$ curl -s localhost:9091/api/v1/query --data-urlencode 'query=command_time_milliseconds_total{command_name="ps"}' | jq '.data.result[0].metric'
{
  "__name__": "command_time_milliseconds_total",
  "command_name": "ps",
  "command_status_code": "0",
  "command_stderr_isatty": "false",
  "command_stdin_isatty": "false",
  "command_stdout_isatty": "false",
  "exported_instance": "83cc7887-fac3-4d1f-a4c1-48e5ca111c1e",
  "exported_job": "docker",
  "instance": "otelcol:8889",
  "job": "otel-collector",
  "otel_scope_name": "github.com/docker/cli",
  "otel_scope_version": "29.8.1"
}
```

- **`job` and `instance`** are Prometheus's own labels for the target it scraped: `job_name` from `prom.yml` and the target's address.
- **`exported_job` and `exported_instance`** are the collector's `job` and `instance`. They clashed with Prometheus's own, so Prometheus kept both and renamed the scraped ones with `exported_`. `exported_instance` is the run's `service.instance.id`.
- **`otel_scope_schema_url`** is missing: Prometheus drops empty labels.

```console runnable
$ curl -s localhost:9091/api/v1/query --data-urlencode 'query=count by (command_name) (command_time_milliseconds_total)' | jq -c '.data.result[] | [.metric.command_name, .value[1]]'
["ps","1"]
["version","3"]
["image inspect","1"]
$ curl -s localhost:9091/api/v1/query --data-urlencode 'query=sum by (command_name, command_status_code) (command_time_milliseconds_total)' | jq -c '.data.result[] | [.metric.command_name, .metric.command_status_code, .value[1]]'
["ps","0","27.318709"]
["version","0","30.610668"]
["image inspect","1","3.595084"]
```

- **`count by (command_name)`** counts the series for each command name. Every run has its own `exported_instance`, so it is its own series, and the count is the **number of runs**: three `version`s.
- **`sum by (command_name, command_status_code)`** adds their values: the total milliseconds spent in each command, split into worked (`0`) and failed (`1`).

A series never grows after its run, so `rate()` and `increase()`, the usual counter functions, have nothing to work with. Count and sum the series instead. The price is **one new series per command run**: a busy machine makes thousands, all different `exported_instance`s.

The exporter does not keep them forever. From its README (`exporter/prometheusexporter` in opentelemetry-collector-contrib):

```text
- `metric_expiration` (default = `5m`): defines how long metrics are exposed without updates
```

A run's series disappears from port 8889 five minutes after it arrived, so `count` without a time range counts about the last five minutes. With `metric_expiration: 10s`:

```console runnable
$ grep -n expiration otelcol.yml
9:    metric_expiration: 10s
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker version --format "{{.Client.Version}}"
29.8.1
$ curl -s localhost:8889/metrics | grep -c "^command_time_milliseconds_total"
1
$ sleep 11; curl -s localhost:8889/metrics | grep -c "^command_time_milliseconds_total"
0
```

For longer windows, ask Prometheus about its history, `count_over_time` for example; what it scraped stays in `prom_data`.

### Your own attributes, on target_info

`OTEL_RESOURCE_ATTRIBUTES` added resource attributes, like `team`. They are not labels of `command_time_milliseconds_total`:

```console runnable
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 OTEL_RESOURCE_ATTRIBUTES=team=platform docker version --format '{{.Client.Version}}'
29.8.1
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 OTEL_RESOURCE_ATTRIBUTES=team=platform docker ps -q | wc -l
2
$ DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 OTEL_RESOURCE_ATTRIBUTES=team=data docker version --format '{{.Client.Version}}'
29.8.1
$ curl -s localhost:9091/api/v1/query --data-urlencode 'query=command_time_milliseconds_total' | jq -c '.data.result[].metric | keys'
["__name__","command_name","command_status_code","command_stderr_isatty","command_stdin_isatty","command_stdout_isatty","exported_instance","exported_job","instance","job","otel_scope_name","otel_scope_version"]
["__name__","command_name","command_status_code","command_stderr_isatty","command_stdin_isatty","command_stdout_isatty","exported_instance","exported_job","instance","job","otel_scope_name","otel_scope_version"]
["__name__","command_name","command_status_code","command_stderr_isatty","command_stdin_isatty","command_stdout_isatty","exported_instance","exported_job","instance","job","otel_scope_name","otel_scope_version"]
$ curl -s localhost:9091/api/v1/query --data-urlencode 'query=target_info' | jq '.data.result[0].metric'
{
  "__name__": "target_info",
  "exported_instance": "10f17deb-61dd-4e03-b6db-0cc16f9ee499",
  "exported_job": "docker",
  "instance": "otelcol:8889",
  "job": "otel-collector",
  "team": "platform",
  "telemetry_sdk_language": "go",
  "telemetry_sdk_name": "opentelemetry",
  "telemetry_sdk_version": "1.46.0"
}
```

The exporter puts the rest of a run's resource on a separate series, **`target_info`**, one per run, with value 1 and the same `exported_instance`. From the README: "By default, resource attributes are added to a special metric called `target_info`. To select and group by metrics by resource attributes, you need to do join on `target_info`." Joined on `exported_instance`:

```console runnable
$ curl -s localhost:9091/api/v1/query --data-urlencode 'query=sum by (team) (command_time_milliseconds_total * on (exported_instance) group_left(team) target_info)' | jq -c '.data.result[] | [.metric.team, .value[1]]'
["platform","136.192709"]
["data","6.5255"]
$ curl -s localhost:9091/api/v1/query --data-urlencode 'query=count by (team, command_name) (command_time_milliseconds_total * on (exported_instance) group_left(team) target_info)' | jq -c '.data.result[] | [.metric.team, .metric.command_name, .value[1]]'
["platform","ps","1"]
["platform","version","1"]
["data","version","1"]
```

- **`A * on (exported_instance) group_left(team) B`** pairs each series of `A` with the series of `B` that has the same `exported_instance`, multiplies their values (`target_info` is 1, so the value is unchanged) and copies `team` from `B`.
- Then `sum by (team)` and `count by (team, command_name)` work as before: 136 ms of commands for `platform`, and which commands each team ran.

### Checking a collector config

`otelcol validate` reads a config and checks it without starting anything:

```console runnable
$ docker run --rm -v /root/lab/m09/otel/otelcol.yml:/etc/otelcol/config.yaml otel/opentelemetry-collector:0.162.0 validate --config /etc/otelcol/config.yaml 2>&1 && echo valid
valid
$ grep -n exporters bad.yml; docker run --rm -v ./bad.yml:/etc/otelcol/config.yaml otel/opentelemetry-collector:0.162.0 validate --config /etc/otelcol/config.yaml; echo "exit status $?"
11:exporters:
19:      exporters: [prometheus, debug]
Error: service::pipelines::metrics: references exporter "debug" which is not configured
exit status 1
$ grep -n bogus bad2.yml; docker run --rm -v ./bad2.yml:/etc/otelcol/config.yaml otel/opentelemetry-collector:0.162.0 validate --config /etc/otelcol/config.yaml; echo "exit status $?"
9:    bogus: 1
exit status 0
$ docker run -d --name b2 -v ./bad2.yml:/etc/otelcol/config.yaml otel/opentelemetry-collector:0.162.0 >/dev/null; sleep 3; docker ps -a --filter name=b2 --format "{{.Status}}"; docker logs b2 2>&1 | tail -4 | cut -c1-400
Up 3 seconds
…
2026-09-30T01:55:25.596Z	info	service@v0.162.0/service.go:256	Everything is ready. Begin running and processing data.	{"resource": {"service.instance.id": "f724ad76-6888-43bf-bdf9-56846f69be1d", "service.name": "otelcol", "service.version": "0.162.0"}}
```

- **The docs' `otelcol.yml`**, unchanged in `/root/lab/m09/otel/otelcol.yml`, passes. `validate` checks that the file is well formed and that the pipelines are wired; it cannot know that `localhost` is the wrong address for a published port.
- **`bad.yml`**, the fixed file (in the current folder, like the next two) with `debug` added to the pipeline but not under `exporters:`, fails with the pipeline and the missing name, exit status 1.
- **`bad2.yml`**, with a key the Prometheus exporter does not have, `bogus: 1`, passes and starts. A misspelled key is ignored, not reported.

When you are done, `docker compose down -v` removes the two containers, the network and the `prom_data` volume:

```console runnable
$ docker compose down -v 2>&1 | tail -3
 Network cli-otel_default Removing 
 Volume cli-otel_prom_data Removed 
 Network cli-otel_default Removed 
```

```quiz
id: otel-standard-var
question: "A shell exports `OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317`, a collector listens there, and the current context is `default`. What does `docker ps` send?"
options:
  - text: "Nothing"
    correct: true
  - text: "`command.time` with `command.name: ps`"
    why: "The CLI takes its endpoint only from `DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT` or the context's `otel` metadata. The standard variable alone is ignored."
  - text: "Its HTTP spans, but no metrics"
    why: "No endpoint means no exporter of either kind."
explain: "Set `DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT`, or put `OTEL_EXPORTER_OTLP_ENDPOINT` under the context's `otel` metadata."
```

```quiz
id: docs-recipe-localhost
question: "With the docs' `compose.yaml` and `otelcol.yml`, Prometheus shows no `command_time_milliseconds_total`, and `docker -D version` prints `write: broken pipe`. Why?"
options:
  - text: "The receivers have no endpoint, so they listen on 127.0.0.1 inside the container, where the published port does not arrive"
    correct: true
  - text: "Port 4317 is not published"
    why: "It is: `0.0.0.0:4317->4317/tcp`. The CLI connected, and the connection was closed under it."
  - text: "The CLI needs `https://` for gRPC"
    why: "`http://` is plain gRPC, which is what the receiver speaks."
  - text: "Prometheus cannot reach port 8889"
    why: "The exporter listens on `:::8889`, and nothing reached the exporter in the first place."
explain: "Add `endpoint: 0.0.0.0:4317` under `grpc:` (and `0.0.0.0:4318` under `http:`), as the image's own config does."
```

```quiz
id: otel-exit-code
question: "With metrics on, `docker run --rm busybox sh -c 'exit 3'` exits with status 3. What does its `command.time` point say?"
options:
  - text: "`command.status.code: 1` and `command.error.type: generic`"
    correct: true
  - text: "`command.status.code: 3`"
    why: "The CLI's check looks for its own `statusError` type, and the command returns a `cli.StatusError`, so every failure is recorded as 1."
  - text: "Nothing is sent for a failed command"
    why: "Failures are sent. Only flag errors and `--help` send no point."
explain: "`command.status.code` only says worked (0) or failed (1)."
```

```quiz
id: otel-dead-collector
question: "`DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT` points at a collector that is down. What does someone running `docker ps` notice?"
options:
  - text: "Nothing: the output is normal, about 100 ms later, and the error appears only with `docker -D`"
    correct: true
  - text: "An error on stderr after the output"
    why: "Export errors are logged at debug level, so only `-D` shows them."
  - text: "`docker ps` fails with status 1"
    why: "Telemetry never changes the command's result."
explain: "Each export has 50 ms, and there are two: the flush after the command and the shutdown."
```

```quiz
id: otel-traces
question: "`docker image ls` takes 0.2 seconds with an endpoint set, and the collector has a traces pipeline. What arrives there?"
options:
  - text: "No spans: they wait in a batch that is sent every 5 seconds, and the CLI exits first without flushing it"
    correct: true
  - text: "One span per API request"
    why: "The spans are made, but the trace provider is never shut down, so a short command loses them."
  - text: "Traces go only to Docker Desktop"
    why: "Traces use the same endpoint as metrics; they just rarely leave the CLI."
explain: "Only a command longer than about 5 seconds sends a batch, with the spans that ended in the first seconds."
```

```quiz
id: otel-team-label
question: "Every developer sets `OTEL_RESOURCE_ATTRIBUTES=team=<name>`. In the docs' Prometheus, where is `team`?"
options:
  - text: "On `target_info`; join it to `command_time_milliseconds_total` on `exported_instance`"
    correct: true
  - text: "As a label on `command_time_milliseconds_total`"
    why: "The exporter keeps resource attributes off the metric's series, except `service.name` and `service.instance.id`, which become `job` and `instance`."
  - text: "Nowhere: the CLI drops attributes from `OTEL_RESOURCE_ATTRIBUTES`"
    why: "It drops only `docker.cli.*` ones, and only from what it passes to plugins."
explain: "`sum by (team) (command_time_milliseconds_total * on (exported_instance) group_left(team) target_info)`."
```

```quiz
id: otel-count-runs
question: "`count by (command_name) (command_time_milliseconds_total)` returns `version` with `3`. What is 3?"
options:
  - text: "Three runs of `docker version` in the exporter's last 5 minutes"
    correct: true
  - text: "3 milliseconds"
    why: "`count` counts series; `sum` would add the milliseconds."
  - text: "Three different CLI versions"
    why: "Every run is its own series, with its own `exported_instance`, so the series are the runs."
explain: "A run's series expires from the exporter after `metric_expiration`, 5 minutes by default."
```

```command
id: otel-env
question: "Run `docker container ls` once, sending its metrics to a collector on `localhost:4317` over plain gRPC, without exporting anything."
accept:
  - DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker container ls
  - DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=localhost:4317 docker container ls
pattern: '^DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=(http://)?localhost:4317 docker container ls$'
placeholder: DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=…
```

## Practice

```task
id: cli-metrics-context
title: Send one context's commands to a collector
goal: |
  A collector named `otel` listens on `localhost:4317` and prints what it receives (`docker logs otel`).

  Create a Docker context named **`metered`** that talks to the local daemon (`unix:///var/run/docker.sock`) and makes every command run with it send its metrics to `http://localhost:4317`, with no variable set. Then run `docker image ls` with that context.
setup: |
  docker rm -f -v otel ex-otel >/dev/null 2>&1
  docker context use default >/dev/null 2>&1
  docker context rm -f metered >/dev/null 2>&1
  rm -rf /root/lab/m09/otel && mkdir -p /root/lab/m09/otel
  printf 'receivers:\n  otlp:\n    protocols:\n      grpc:\n        endpoint: 0.0.0.0:4317\nexporters:\n  debug:\n    verbosity: detailed\nservice:\n  pipelines:\n    metrics:\n      receivers: [otlp]\n      exporters: [debug]\n' > /root/lab/m09/otel/otelcol.yaml
  docker run -d --name otel -p 4317:4317 -v /root/lab/m09/otel/otelcol.yaml:/etc/otelcol/config.yaml otel/opentelemetry-collector:0.162.0 >/dev/null 2>&1
  for i in $(seq 40); do docker logs otel 2>&1 | grep -q 'Everything is ready' && break; sleep 0.5; done
hints:
  - "`docker context create metered --docker host=unix:///var/run/docker.sock` makes the context."
  - "The CLI reads `OTEL_EXPORTER_OTLP_ENDPOINT` under the context's `otel` metadata. `docker context` cannot set metadata; edit `meta.json` in `~/.docker/contexts/meta/<sha256 of the name>/`."
  - "`printf metered | sha256sum` gives the folder name, and `jq '.Metadata.otel = {…}'` adds the key."
checks:
  - name: metered uses the local socket and has the otel endpoint
    run: docker context inspect metered | jq -r '.[0].Endpoints.docker.Host, .[0].Metadata.otel.OTEL_EXPORTER_OTLP_ENDPOINT'
    expect: |
      unix:///var/run/docker.sock
      http://localhost:4317
  - name: The collector received image ls
    run: 'docker logs otel 2>&1 | grep -q ''command.name: Str(image ls)'' && echo "image ls received"'
    expect: image ls received
solution: |
  docker context create metered --docker host=unix:///var/run/docker.sock
  M=~/.docker/contexts/meta/$(printf metered | sha256sum | cut -d' ' -f1)/meta.json
  jq '.Metadata.otel = {"OTEL_EXPORTER_OTLP_ENDPOINT": "http://localhost:4317"}' $M > $M.new && mv $M.new $M
  docker --context metered image ls
```

```exercise
id: fix-docs-collector
title: Make the docs' collector reachable
prompt: |
  This is the docs' `otelcol.yml`. The checks run it with ports 4317 and 8889 published, send `docker version`'s metrics to `localhost:4317`, and look for them on `localhost:8889/metrics`. Nothing arrives. Fix the file, keeping gRPC and HTTP on their usual ports.
file: /root/lab/m09/otel/otelcol.yml
lang: yaml
starter: |
  # Receive signals over gRPC and HTTP
  receivers:
    otlp:
      protocols:
        grpc:
        http:

  # Establish an endpoint for Prometheus to scrape from
  exporters:
    prometheus:
      endpoint: "0.0.0.0:8889"

  service:
    pipelines:
      metrics:
        receivers: [otlp]
        exporters: [prometheus]
before: |
  docker rm -f -v otel ex-otel >/dev/null 2>&1; docker pull -q otel/opentelemetry-collector:0.162.0 >/dev/null
checks:
  - name: The config is valid
    run: docker run --rm -v /root/lab/m09/otel/otelcol.yml:/etc/otelcol/config.yaml otel/opentelemetry-collector:0.162.0 validate --config /etc/otelcol/config.yaml 2>&1 && echo valid
    expect: valid
  - name: A command's metrics reach the Prometheus exporter
    run: |
      docker rm -f -v ex-otel >/dev/null 2>&1
      docker run -d --name ex-otel -p 4317:4317 -p 8889:8889 -v /root/lab/m09/otel/otelcol.yml:/etc/otelcol/config.yaml otel/opentelemetry-collector:0.162.0 >/dev/null 2>&1 ||
        { echo "the collector did not start"; docker logs ex-otel 2>&1 | tail -3; exit 0; }
      # wait for the exporter to answer: a fixed sleep is a bet on how loaded the node is
      for i in $(seq 1 16); do curl -s -o /dev/null -m 1 localhost:8889/metrics && break; sleep 0.5; done
      DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4317 docker version --format '{{.Client.Version}}' >/dev/null
      # the CLI flushes its metrics as it exits, and the exporter publishes them a moment later
      for i in $(seq 1 16); do
        m=$(curl -s -m 2 localhost:8889/metrics | grep -o '^command_time_milliseconds_total{command_name="version"' | head -1)
        [ -n "$m" ] && { echo "$m"; exit 0; }
        sleep 0.5
      done
      # say what was seen, so a failure in a full run does not need a second run to explain it
      echo "no version metric after 8s: collector $(docker inspect -f '{{.State.Status}}' ex-otel 2>/dev/null), 8889 answered $(curl -s -o /dev/null -w '%{http_code}' -m 2 localhost:8889/metrics), command_ series $(curl -s -m 2 localhost:8889/metrics | grep -c '^command_')"
    expect: command_time_milliseconds_total{command_name="version"
solution: |
  # Receive signals over gRPC and HTTP
  receivers:
    otlp:
      protocols:
        grpc:
          endpoint: 0.0.0.0:4317
        http:
          endpoint: 0.0.0.0:4318

  # Establish an endpoint for Prometheus to scrape from
  exporters:
    prometheus:
      endpoint: "0.0.0.0:8889"

  service:
    pipelines:
      metrics:
        receivers: [otlp]
        exporters: [prometheus]
```

```mistakes Common mistakes
- **Setting `OTEL_EXPORTER_OTLP_ENDPOINT` and expecting the CLI to use it.** The CLI reads `DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT`, or the standard name only inside a context's `otel` metadata.
- **Using the docs' `otelcol.yml` behind a published port.** Its receivers listen on 127.0.0.1 in the container; give them `0.0.0.0` endpoints.
- **Deciding that "nothing arrived" means the CLI is broken.** Export errors appear only with `docker -D`.
- **Pointing the CLI at the HTTP port, 4318.** The CLI speaks only gRPC.
- **Reading `command.status.code` as the exit status.** Every failure is 1, and flag errors send nothing.
- **Counting `ps` without `container ls`.** Aliases are recorded under the name typed.
- **Expecting traces.** Short commands lose their spans; the docs promise metrics only.
- **Using `rate()` on `command_time_milliseconds_total`.** Each run is its own series; count and sum them, and join `target_info` for your own attributes.
- **Exporting the variable in a script that also reads the collector's logs with `docker logs`.** Those commands report themselves too. Set it on the one command.
- **Restarting an `otlp` receiver on a Unix socket without deleting the old socket.** The collector exits with `bind: address already in use`.
```
