---
id: tracing-with-opentelemetry
title: "Tracing with the OpenTelemetry module"
summary: "Make nginx record a span for every request and send it over OTLP/gRPC: turn tracing on, give it an exporter, name the service, the spans and their attributes, watch exports fail with nothing listening and then arrive at a stand-in collector built from nginx itself, find the span inside the export, and sample by ratio or by the caller's decision. Then see how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs expose their numbers and traces."
minutes: 45
objectives:
  - "Turn span recording on with `otel_trace`, and say why it needs an `otel_exporter` block"
  - "Set the exporter's endpoint, interval and batches, and name the service and resource with `otel_service_name` and `otel_resource_attr`"
  - "Name spans with `otel_span_name` and add attributes with `otel_span_attr`, and say when their values are taken"
  - "Read the module's export failures, and see an export arrive at a stand-in OTLP receiver"
  - "Find a span's strings and its trace ID inside an export body"
  - "Sample by ratio with `split_clients` and by the caller's decision with `$otel_parent_sampled`"
  - "Say what an OpenTelemetry Collector adds, and what tracing costs"
  - "Compare nginx's status, metrics and tracing with Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs"
sources:
  - title: "nginx: Module ngx_otel_module"
    url: https://nginx.org/en/docs/ngx_otel_module.html
  - title: "nginx-otel (README)"
    url: https://github.com/nginx/nginx-otel
  - title: "OpenTelemetry Protocol (OTLP) specification"
    url: https://opentelemetry.io/docs/specs/otlp/
  - title: "opentelemetry-proto: trace_service.proto"
    url: https://github.com/open-telemetry/opentelemetry-proto/blob/main/opentelemetry/proto/collector/trace/v1/trace_service.proto
  - title: "nginx: Module ngx_http_v2_module"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html
  - title: "Apache httpd: mod_status"
    url: https://httpd.apache.org/docs/2.4/mod/mod_status.html
  - title: "HAProxy: Prometheus exporter"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/alerts-and-monitoring/prometheus/
  - title: "HAProxy: OpenTelemetry overview"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/alerts-and-monitoring/opentelemetry/overview/
  - title: "Announcing HAProxy 3.4"
    url: https://www.haproxy.com/blog/announcing-haproxy-3-4
  - title: "HAProxy 3.2 management guide"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "Caddy: Monitoring Caddy with Prometheus metrics"
    url: https://caddyserver.com/docs/metrics
  - title: "Caddy: tracing directive"
    url: https://caddyserver.com/docs/caddyfile/directives/tracing
  - title: "Traefik: Metrics"
    url: https://doc.traefik.io/traefik/reference/install-configuration/observability/metrics/
  - title: "Traefik: Tracing"
    url: https://doc.traefik.io/traefik/reference/install-configuration/observability/tracing/
  - title: "Envoy: Statistics"
    url: https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/observability/statistics
  - title: "Envoy: Tracing"
    url: https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/observability/tracing
  - title: "Envoy: Administration interface"
    url: https://www.envoyproxy.io/docs/envoy/latest/operations/admin
  - title: "Cloudflare Logs"
    url: https://developers.cloudflare.com/logs/
  - title: "Amazon CloudFront: Logging"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/logging.html
resources:
  - title: "nginx-otel source: batch_exporter.hpp"
    url: https://github.com/nginx/nginx-otel/blob/main/src/batch_exporter.hpp
    kind: reference
    note: "How each worker batches spans, exports them, and what it logs when an export fails."
---

## From context to spans

The previous lesson passed trace context through nginx without nginx recording anything. Recording is `otel_trace`: with it on, nginx makes a **span** for each request, a record with the trace ID, its own span ID, its parent's, a name, a start and an end, and attributes such as the method, path and status, and sends it to a collector. The module's [directives](https://nginx.org/en/docs/ngx_otel_module.html):

| Directive | Context | Default | What it sets |
| --- | --- | --- | --- |
| `otel_trace on \| off \| $variable` | http, server, location | `off` | Whether to record a span; a variable counts as on when it is `on` or `1` |
| `otel_trace_context extract \| inject \| propagate \| ignore` | http, server, location | `ignore` | What happens to `traceparent` and `tracestate` (previous lesson) |
| `otel_exporter { ... }` | http | none | Where and how spans are sent |
| `otel_service_name name` | http | `unknown_service:nginx` | The `service.name` resource attribute |
| `otel_resource_attr name value` | http | none | Another resource attribute (module 0.1.2) |
| `otel_span_name name` | http, server, location | the location's name | The span's name; may contain variables |
| `otel_span_attr name value` | http, server, location | none | An attribute on each span; the value may contain variables |

A back end for the requests, and the module loaded once, as in the previous lesson:

```console runnable
$ nlab backends 1; grep -q 'ngx_otel_module.so' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_otel_module.so;' /etc/nginx/nginx.conf; head -n 1 /etc/nginx/nginx.conf
app1 on http://127.0.0.1:8081
load_module modules/ngx_otel_module.so;
```

## Tracing needs an exporter

Recording spans with nowhere to send them is refused:

```sh runnable
sudo tee /etc/nginx/conf.d/tracing.conf > /dev/null <<'EOF'
server {
    listen       80;
    server_name  shop.example.test;
    otel_trace          on;
    otel_trace_context  inject;

    location / {
        proxy_pass  http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t
nginx: [emerg] "otel_exporter" block is missing in /etc/nginx/nginx.conf:35
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: the emerg line and the file and line it names -->

The check runs once the whole `http` block has been read, so the file and line it names are where that block ends in `nginx.conf`, not the `otel_trace` line. `otel_trace_context` alone, as in the previous lesson, needs no exporter; only recording does.

## The exporter

```sh runnable
sudo tee /etc/nginx/conf.d/tracing.conf > /dev/null <<'EOF'
otel_exporter {
    endpoint  127.0.0.1:4317;
    interval  1s;
}
otel_service_name   shop-edge;
otel_resource_attr  deployment.environment  lab;

server {
    listen       80;
    server_name  shop.example.test;
    otel_trace          on;
    otel_trace_context  inject;
    add_header          X-Trace-Id  $otel_trace_id  always;

    location / {
        proxy_pass  http://127.0.0.1:8081;
    }
}
EOF
```

`otel_exporter` takes these, from the docs:

- **`endpoint`**: the "OTLP/gRPC endpoint that will accept telemetry data", as `host:port`, optionally with `http://` or `https://` in front; `https://` turns on TLS (module 0.1.2).
- **`interval`**: "the maximum interval between two exports", 5 seconds by default; 1 second here, so the lab does not wait.
- **`batch_size`**: "the maximum number of spans to be sent in one batch per worker", 512 by default.
- **`batch_count`**: "the number of pending batches per worker, spans exceeding the limit are dropped", 4 by default.
- **`trusted_certificate`** and **`header`** (both 0.1.2): the CA file, in PEM, that verifies a TLS endpoint (the system's CA bundle by default), and a header added to every export, such as a vendor's API key.

**OTLP**, the OpenTelemetry Protocol, has two transports: gRPC, by default on port 4317, and HTTP, on 4318 at `/v1/traces` ([OTLP](https://opentelemetry.io/docs/specs/otlp/)). The module speaks gRPC only. Every worker keeps its own batches and sends them from the background: a request never waits for an export.

`otel_service_name` names this nginx in every tracing system: `shop-edge` is how its spans will be found, and leaving the default, `unknown_service:nginx`, makes every nginx in a company the same service. `otel_resource_attr` adds more facts about the service as a whole, here the environment. `add_header X-Trace-Id $otel_trace_id always` hands the trace ID back to the client, which this lesson uses to find the span later.

Nothing listens on 4317 yet:

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 -D - -o /dev/null http://shop.example.test/ 2>/dev/null | grep -qi '^x-trace-id' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for n in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://shop.example.test/; done; i=0; until grep -q 'OTel export failure' /var/log/nginx/error.log || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep 'OTel export failure' /var/log/nginx/error.log | tail -n 1
200
200
200
2026/11/17 10:20:02 [error] 2301#2301: OTel export failure: failed to connect to all addresses; last error: UNKNOWN: ipv4:127.0.0.1:4317: Failed to connect to remote host: connect: Connection refused (111)
```
<!-- capture: three 200s, and the export failure line's exact gRPC message -->

The requests succeed, and a worker logs an `error` each time a batch cannot be sent; the batch is not retried, and its spans are lost. If spans arrive faster than exports finish, for example while a collector is slow to answer, every batch fills, and new spans are dropped with a `notice`, `OTel dropped records: N`. Tracing loses spans, never requests. An alert on `OTel export failure` lines in the error log, counted as in this module's fourth lesson, tells you a collector is gone.

## A stand-in collector

The lab has no OpenTelemetry Collector, so nginx plays one well enough to see what arrives. OTLP/gRPC without TLS is plain HTTP/2 (h2c): a `POST` to `/opentelemetry.proto.collector.trace.v1.TraceService/Export` whose body is a protobuf message, an `ExportTraceServiceRequest` ([trace_service.proto](https://github.com/open-telemetry/opentelemetry-proto/blob/main/opentelemetry/proto/collector/trace/v1/trace_service.proto)). An nginx server can accept that and keep each body in a file:

```sh runnable
sudo tee /etc/nginx/conf.d/otlp.conf > /dev/null <<'EOF'
log_format  otlp  '$time_iso8601 $request_method $uri $content_type $status $request_body_file';

server {
    listen      127.0.0.1:4317;
    http2       on;
    access_log  /var/log/nginx/otlp.log  otlp;

    location / {
        client_body_in_file_only  on;
        client_body_temp_path     /var/cache/nginx/otlp;
        proxy_pass                http://127.0.0.1:8081;
    }
}
EOF
```

- **`listen 127.0.0.1:4317` with `http2 on`**: on a port without TLS, `http2 on` (since 1.25.1) accepts HTTP/2 from clients that start with the HTTP/2 preface, which is how gRPC connects ([HTTP/2 module](https://nginx.org/en/docs/http/ngx_http_v2_module.html)).
- **`client_body_in_file_only on`** writes every request body to a file and keeps it after the request; **`client_body_temp_path`** puts those files in a directory of their own, which nginx creates. `$request_body_file` logs each file's name.
- **`proxy_pass`** to app1 is only there to make nginx read the body: a location that answered with `return` would discard it unread. labapp answers JSON, which is not a gRPC reply.
- **This server has no `otel_trace`**: tracing the collector's own requests would make spans about sending spans.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -ltn | grep -q '127.0.0.1:4317 ' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; T=$(curl -sS -m 10 -D - -o /dev/null http://shop.example.test/checkout | tr -d '\r' | awk -F': ' 'tolower($1) == "x-trace-id" { print $2 }'); echo "trace $T"; i=0; until sudo sh -c 'cat /var/cache/nginx/otlp/* 2>/dev/null' | od -An -v -tx1 | tr -d ' \n' | grep -q "$T" || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done; i=0; until grep -q 'TraceService/Export' /var/log/nginx/otlp.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; tail -n 1 /var/log/nginx/otlp.log
trace 6d1f3a5c7e9b0d2f4a6c8e1b3d5f7a9c
2026-11-17T10:21:04+00:00 POST /opentelemetry.proto.collector.trace.v1.TraceService/Export application/grpc 200 /var/cache/nginx/otlp/0000000004
```
<!-- capture: the trace ID, and the Export line with application/grpc and a body file -->

The first loop waits for the receiver's port. The second waits, fifteen seconds at most, until a kept body contains the trace ID, using the hex dump explained below. The third waits for the receiver's log line. Then the last export in that log: a gRPC `POST` from nginx's exporter, `application/grpc`, its body kept in a file. The status 200 is labapp's; the exporter, which expected a gRPC reply, still logs a failure for every batch, with a different message:

```console runnable
$ grep 'OTel export failure' /var/log/nginx/error.log | tail -n 1
2026/11/17 10:21:05 [error] 2318#2318: OTel export failure: Stream removed
```
<!-- capture: the export failure message when the receiver answers 200 with a JSON body -->

A real collector answers with an `ExportTraceServiceResponse`, and these lines stop. For this lesson the request is all that matters.

## Inside an export

The body is binary: five bytes of gRPC framing, then the protobuf message. Protobuf stores strings as they are, each after a byte or two that give its length, so they can be read out of the binary. `grep -a` reads a binary file as text, and `-o` prints only the part that matched. A pattern for attribute names lists the ones in the newest body:

```console runnable
$ f=/var/cache/nginx/otlp/$(sudo ls /var/cache/nginx/otlp | tail -n 1); echo "$f"; sudo grep -aoE '(service|deployment|http|net)\.[a-z_.]+' "$f" | sort -u
/var/cache/nginx/otlp/0000000004
deployment.environment
http.flavor
http.method
http.request_content_length
http.response_content_length
http.route
http.scheme
http.status_code
http.target
http.user_agent
net.host.name
net.host.port
net.sock.peer.addr
net.sock.peer.port
service.name
```
<!-- capture: the newest body file, and the attribute names in it; whether a GET without a body carries the content-length attributes -->

`sudo ls` is needed because the directory belongs to nginx's worker user and is closed to everyone else. The file names are zero-padded numbers, so the last one is the newest. Two kinds of attribute are there:

- **Resource attributes** describe the service and come once per export: `service.name` from `otel_service_name`, and `deployment.environment` from `otel_resource_attr`. The module also names itself, `nginx`, as the instrumentation scope.
- **Span attributes** come once per request. These are the module's defaults: `http.method`, `http.target`, `http.route` (the location), `http.scheme`, `http.flavor` (the HTTP version), `http.user_agent`, the request and response content lengths, `http.status_code`, `net.host.name` and `net.host.port` for the server side, and the client's address and port as `net.sock.peer.addr` and `net.sock.peer.port`. A status of 500 or more also marks the span as an error. These names are OpenTelemetry's older HTTP conventions; the current ones call the method `http.request.method`, for example, and a collector can rename attributes on the way through.

The values are in there too:

```console runnable
$ sudo grep -aoE 'shop-edge|shop\.example\.test|/checkout' "$f" | sort | uniq -c
      1 /checkout
      1 shop-edge
      1 shop.example.test
```
<!-- capture: one of each, from the one span in the newest export -->

The span's name is the one thing neither list shows. By default it is the location's name, here `/`, and a one-character name is not something a pattern can pick out of binary. The next section gives it a name of its own.

The IDs are not text: the trace ID is 16 raw bytes. `od -An -v -tx1` prints every byte as two hex digits, `tr -d ' \n'` joins them, and the trace ID from the response header, still in `$T`, appears in the run:

```console runnable
$ sudo sh -c 'cat /var/cache/nginx/otlp/*' | od -An -v -tx1 | tr -d ' \n' | grep -o "$T"
6d1f3a5c7e9b0d2f4a6c8e1b3d5f7a9c
```
<!-- capture: the trace ID found -->

The span the client's request made, with the trace ID the client was handed, left nginx within a second. In a tracing UI, that ID is the search box.

## Names and attributes

The location's name is a poor span name for a regex location or `location /`. `otel_span_name` sets it, and `otel_span_attr` adds attributes of your own:

```sh runnable
sudo tee /etc/nginx/conf.d/tracing.conf > /dev/null <<'EOF'
otel_exporter {
    endpoint  127.0.0.1:4317;
    interval  1s;
}
otel_service_name   shop-edge;
otel_resource_attr  deployment.environment  lab;

server {
    listen       80;
    server_name  shop.example.test;
    otel_trace          on;
    otel_trace_context  inject;
    add_header          X-Trace-Id  $otel_trace_id  always;

    location / {
        proxy_pass  http://127.0.0.1:8081;
    }
    location /checkout {
        otel_span_name  "$request_method /checkout";
        otel_span_attr  app.request_id     $request_id;
        otel_span_attr  app.upstream       $upstream_addr;
        otel_span_attr  app.upstream_time  $upstream_response_time;
        add_header      X-Request-ID       $request_id  always;
        proxy_pass      http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; R=; until [ -n "$R" ] || [ $i -ge 40 ]; do i=$((i+1)); R=$(curl -sS -m 2 -D - -o /dev/null http://shop.example.test/checkout | tr -d '\r' | awk -F': ' 'tolower($1) == "x-request-id" { print $2 }'); [ -n "$R" ] || sleep 0.25; done; echo "request $R"; i=0; until sudo sh -c "grep -qa $R /var/cache/nginx/otlp/*" || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done; f=$(sudo sh -c "grep -la $R /var/cache/nginx/otlp/*"); sudo grep -aoE 'GET /checkout|app\.[a-z_]+|[0-9a-f]{32}|127\.0\.0\.1:[0-9]+|[0-9]+\.[0-9]{3}' "$f"
request 9e2c4a6b8d0f1e3c5a7b9d2f4e6c8a0b
GET /checkout
app.request_id
9e2c4a6b8d0f1e3c5a7b9d2f4e6c8a0b
app.upstream
127.0.0.1:8081
app.upstream_time
0.001
```
<!-- capture: the span name and the three attributes with their values, in the order the module writes them -->

The first loop repeats the request until the new configuration answers it, which is when the response carries `X-Request-ID`. The second waits until a kept body holds that request ID, and `grep -la` names the file. The span is named `GET /checkout`, which follows OpenTelemetry's convention for HTTP server spans: the method, then the route. It carries the request ID the client received, which also joins it to the access log, plus the back end's address and its response time.

Both directives take variables, and the module evaluates them when the span ends, in the log phase, so upstream variables already have their values. The span itself still starts when the request did. A name with a value that changes per request, such as `$request_uri`, gives every request its own name, and tracing systems group those badly. Keep names to a small fixed set (`$request_method` is fine) and put the details in attributes.

## Sampling

Recording every request costs CPU in each worker and storage in the tracing system, so busy servers record a share. `otel_trace` takes a variable for that, on when it is `on` or `1`.

**By ratio**, with `split_clients` ([[variables-and-maps]]) on the trace ID, as the docs show:

```sh runnable
sudo tee /etc/nginx/conf.d/tracing.conf > /dev/null <<'EOF'
otel_exporter {
    endpoint  127.0.0.1:4317;
    interval  1s;
}
otel_service_name  shop-edge;

split_clients "$otel_trace_id" $ratio_sampler {
    10%  on;
    *    off;
}

log_format  sampled  '$otel_trace_id $ratio_sampler';

server {
    listen       80;
    server_name  shop.example.test;
    access_log   /var/log/nginx/sampled.log  sampled;
    otel_trace          $ratio_sampler;
    otel_trace_context  inject;

    location / {
        proxy_pass  http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until { curl -sS -m 2 -o /dev/null http://shop.example.test/; [ -s /var/log/nginx/sampled.log ]; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; hey -n 1000 -c 10 http://shop.example.test/ | grep -E '^\s+\['; tail -n 1000 /var/log/nginx/sampled.log | awk '{print $2}' | sort | uniq -c
  [200]	1000 responses
     98 on
    902 off
```
<!-- capture: on near 100, off near 900 -->

About one request in ten is recorded. The split hashes the trace ID, so the decision depends only on the trace: every nginx that uses the same rule on the same trace makes the same choice. `inject` makes sure nginx starts each trace and its flags carry the decision to the back ends.

**By the caller's decision**, inside, where a front hop already decided:

```sh runnable
sudo tee /etc/nginx/conf.d/tracing.conf > /dev/null <<'EOF'
otel_exporter {
    endpoint  127.0.0.1:4317;
    interval  1s;
}
otel_service_name  shop-edge;

server {
    listen       80;
    server_name  shop.example.test;
    otel_trace          $otel_parent_sampled;
    otel_trace_context  propagate;

    location / {
        proxy_pass  http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 -H 'traceparent: 00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01' http://shop.example.test/ | jq -r '.headers.traceparent' | grep -q '^00-4bf92f3577b34da6a3ce929d0e0e4736-' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for flags in 01 00; do curl -sS -m 10 -H "traceparent: 00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-$flags" http://shop.example.test/ | jq -r '.headers.traceparent'; done
00-4bf92f3577b34da6a3ce929d0e0e4736-1a3c5e7f9b2d4f6a-01
00-4bf92f3577b34da6a3ce929d0e0e4736-8b0d2f4a6c1e3a5c-00
```
<!-- capture: flags 01 for the sampled caller and 00 for the other -->

`$otel_parent_sampled` is the incoming flag, `1` or `0`, so nginx records when the caller recorded and passes the same decision on: `01` stays `01`, `00` stays `00`, and the trace is either whole or absent, never full of holes. This is **parent-based sampling**, the usual rule for every hop but the first. A request with no `traceparent` has no sampled parent and is not recorded, so this rule belongs behind a hop that starts the traces.

## Where spans go

The stand-in only proves what is sent. In production the endpoint is an **OpenTelemetry Collector**, usually on the same machine or close to it: it receives OTLP from nginx and the applications, batches and retries, drops or samples (including **tail sampling**, which keeps whole traces that turned out slow or failed, something nginx alone cannot know when it decides), and exports to a tracing back end: **Jaeger**, **Grafana Tempo**, **Zipkin**, or a commercial service. Then:

- **TLS** to a remote collector: `endpoint https://collector.example.test:4317;` with `trusted_certificate /etc/nlab/ca/ca.crt;` when its certificate comes from a private CA.
- **A vendor's API key**: `header x-api-key "...";` inside `otel_exporter`, sent with every export.

The cost: the module's README puts it at roughly 10 to 15 % of request-processing performance with tracing on, against as much as 50 % for third-party OpenTelemetry modules. Those are NGINX's own figures, a vendor source, and the cost falls on the requests that are recorded, so sampling at 10 % cuts it accordingly. Context propagation alone, without recording, costs little.

```console runnable
$ nlab stop
stopped: app1
```
<!-- capture: nlab stop's line -->

```mistakes
- **`otel_trace on` without `otel_exporter`.** nginx refuses the configuration; the error names the end of `http`, not the line at fault.
- **Leaving `otel_service_name` at its default.** Every nginx becomes `unknown_service:nginx`.
- **Tracing the collector's own location.** Exports make spans that make exports; keep `otel_trace` off there.
- **Span names with request-specific values.** Group spans by a fixed name, and put the URI in attributes.
- **Deciding again at every hop.** Unless every hop applies the same rule to the trace ID, traces lose spans in the middle; inside, follow the parent's decision.
- **Reading export failures as request failures.** Tracing drops spans and never delays requests; alert on the failure lines all the same.
```

## Practice

```quiz
id: to-exporter
question: "Which configuration makes `nginx -t` fail with `\"otel_exporter\" block is missing`?"
options:
  - text: "`otel_trace on;` in a server, with no `otel_exporter` block in `http`"
    correct: true
  - text: "`otel_trace_context propagate;` with no `otel_exporter` block"
    why: "Context handling alone needs no exporter."
  - text: "`load_module modules/ngx_otel_module.so;` alone"
  - text: "`otel_service_name shop-edge;` alone"
explain: "Only recording spans needs somewhere to send them."
```

```quiz
id: to-down
question: "The collector at the exporter's endpoint is down. What happens to requests through nginx?"
options:
  - text: "They are served as usual; workers log `OTel export failure`, and spans are dropped once the batches are full"
    correct: true
  - text: "They wait until the export times out"
  - text: "They fail with 502"
  - text: "nginx stops recording and logs nothing"
explain: "Exports run in the background of each worker, never in a request's path."
```

```quiz
id: to-attr
question: "`otel_span_attr app.upstream $upstream_addr;` What does the attribute hold?"
options:
  - text: "The back end's address: span attributes are evaluated when the span ends, after the response"
    correct: true
  - text: "Always empty: the span starts before the request is proxied"
    why: "The span's start time is the request's, but its attributes are taken at the end."
  - text: "The literal text `$upstream_addr`"
  - text: "The client's address"
explain: "So every variable a log line could hold can go into a span."
```

```quiz
id: to-parent
question: "Behind a gateway that already decides which traces to record, which `otel_trace` keeps traces whole?"
options:
  - text: "`otel_trace $otel_parent_sampled;` with `otel_trace_context propagate;`"
    correct: true
  - text: "`otel_trace $ratio_sampler;` from `split_clients`"
    why: "nginx would make its own decision, which need not match the gateway's, so some recorded traces would miss nginx's span."
  - text: "`otel_trace on;` with `otel_trace_context inject;`"
    why: "`inject` starts a new trace, cutting nginx off from the gateway's."
  - text: "`otel_trace off;`"
explain: "Each hop records when its caller did, so a trace is whole or absent."
```

```quiz
id: to-otlp
question: "Which of these does nginx's OpenTelemetry module export?"
options:
  - text: "Spans over OTLP/gRPC, to port 4317 by convention"
    correct: true
  - text: "Spans over OTLP/HTTP to `/v1/traces` on port 4318"
    why: "The module speaks gRPC only."
  - text: "Metrics in Prometheus format"
  - text: "Access log lines"
explain: "Metrics come from stub_status and the logs; the module sends traces."
```

```task
id: to-trace-parent
title: Record when the caller does
goal: |
  The setup starts app1 on 127.0.0.1:8081 and a stand-in OTLP receiver on 127.0.0.1:4317, which keeps every request body in `/var/cache/nginx/otlp` and logs each request to `/var/log/nginx/otlp.log`. Load the OpenTelemetry module (once), and write `/etc/nginx/conf.d/shop.conf` with

  - an exporter that sends to 127.0.0.1:4317 at least every second;
  - the service name `shop-edge`;
  - a server on port 80 for `shop.example.test` that proxies every request to app1, records a span exactly when the caller's `traceparent` is sampled, and propagates trace context.

  Test and reload.
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/tracing.conf /etc/nginx/conf.d/shop.conf
  sudo tee /etc/nginx/conf.d/otlp.conf > /dev/null <<'EOF'
  log_format  otlp  '$time_iso8601 $request_method $uri $content_type $status $request_body_file';

  server {
      listen      127.0.0.1:4317;
      http2       on;
      access_log  /var/log/nginx/otlp.log  otlp;

      location / {
          client_body_in_file_only  on;
          client_body_temp_path     /var/cache/nginx/otlp;
          proxy_pass                http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
  sudo find /var/cache/nginx/otlp -type f -delete 2>/dev/null || true
  sudo truncate -s 0 /var/log/nginx/otlp.log 2>/dev/null || true
hints:
  - "`otel_exporter { endpoint 127.0.0.1:4317; interval 1s; }` and `otel_service_name shop-edge;` go at the top of the file, in `http`."
  - "`otel_trace $otel_parent_sampled;` and `otel_trace_context propagate;` in the server."
checks:
  - name: A sampled caller's trace goes on, sampled, with nginx as the parent
    run: |
      curl -sS -m 5 -H 'traceparent: 00-7c2e9a4b1d3f5e8a0b6c4d2e1f3a5b7c-00f067aa0ba902b7-01' http://shop.example.test/sampled-check 2>&1 | jq -r '.headers.traceparent // "no traceparent"' 2>&1 | awk -F- '{ if (NF != 4) print $0; else print $1, $2, (($3 != "00f067aa0ba902b7") ? "new-parent" : "same-parent"), $4 }'
    expect: 00 7c2e9a4b1d3f5e8a0b6c4d2e1f3a5b7c new-parent 01
    within: 30
  - name: An unsampled caller's trace goes on unsampled
    run: |
      curl -sS -m 5 -H 'traceparent: 00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-00' http://shop.example.test/unsampled-check 2>&1 | jq -r '.headers.traceparent // "no traceparent"' 2>&1 | awk -F- '{ if (NF != 4) print $0; else print $1, $2, $4 }'
    expect: 00 0af7651916cd43dd8448eb211c80319c 00
  - name: An export reached the receiver
    run: |
      n=$(grep -c 'POST /opentelemetry.proto.collector.trace.v1.TraceService/Export application/grpc' /var/log/nginx/otlp.log 2>/dev/null)
      if [ "${n:-0}" -ge 1 ]; then echo "export arrived"; else echo "no export in otlp.log yet"; tail -n 3 /var/log/nginx/error.log; fi
    expect: export arrived
    within: 60
  - name: The export holds the sampled trace and the service name
    run: |
      t=$(sudo sh -c 'cat /var/cache/nginx/otlp/* 2>/dev/null' | od -An -v -tx1 | tr -d ' \n' | grep -c 7c2e9a4b1d3f5e8a0b6c4d2e1f3a5b7c)
      s=$(sudo sh -c 'cat /var/cache/nginx/otlp/* 2>/dev/null' | grep -ac 'shop-edge')
      echo "trace $([ "$t" -ge 1 ] && echo found || echo missing), service $([ "$s" -ge 1 ] && echo found || echo missing)"
    expect: trace found, service found
    within: 60
  - name: The unsampled trace was not exported
    run: sudo sh -c 'cat /var/cache/nginx/otlp/* 2>/dev/null' | od -An -v -tx1 | tr -d ' \n' | grep -c 0af7651916cd43dd8448eb211c80319c
    expect: "0"
solution: |
  grep -q 'ngx_otel_module.so' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_otel_module.so;' /etc/nginx/nginx.conf
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  otel_exporter {
      endpoint  127.0.0.1:4317;
      interval  1s;
  }
  otel_service_name  shop-edge;

  server {
      listen       80;
      server_name  shop.example.test;
      otel_trace          $otel_parent_sampled;
      otel_trace_context  propagate;

      location / {
          proxy_pass  http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

## How others do it

Every server in the comparison counts what it does and most can send traces; they differ in how much they count without help, and where the numbers go.

| | Built-in numbers | Prometheus | Tracing |
| --- | --- | --- | --- |
| **nginx** | `stub_status`: seven numbers for the whole server; per-zone JSON in NGINX Plus's `api` | through an exporter that reads `stub_status`; per-request numbers from the logs | `ngx_otel_module`, OTLP/gRPC, W3C context, a separate package |
| **Apache httpd** | mod_status: `/server-status`, a scoreboard per worker, `?auto` for machines | through an exporter that reads `?auto` | not in the httpd distribution |
| **HAProxy** | the stats page and the stats socket, per frontend, backend and server, with CSV | built in since 2.0 | an OpenTelemetry filter in 3.4, experimental, as a separate add-on |
| **Caddy** | the admin API | built in: the `metrics` option, at `localhost:2019/metrics` | the `tracing` directive, OTLP/gRPC |
| **Traefik** | per entry point, router and service | built in, along with OTLP, Datadog, InfluxDB2 and StatsD | OTLP over HTTP or gRPC, parent-based sampling |
| **Envoy** | thousands of counters, gauges and histograms, from the admin interface | `/stats/prometheus` on the admin interface | built in, with many tracers and `x-request-id` |

**Apache httpd** ([mod_status](https://httpd.apache.org/docs/2.4/mod/mod_status.html)) is where `stub_status` comes from. `SetHandler server-status` in a `<Location "/server-status">`, with `Require` lines to restrict it, publishes a page with the number of busy and idle workers, total accesses and bytes, requests per second, CPU use, and with `ExtendedStatus On` (on by default whenever mod_status is loaded, since 2.3.6) the request each worker is serving. Its **scoreboard** draws every worker slot as a letter: `_` waiting, `R` reading, `W` sending, `K` keepalive, `L` logging, `G` finishing gracefully, `.` an open slot, nginx's Reading, Writing and Waiting per worker. `?auto` gives a machine-readable version, which Prometheus exporters for Apache read, and `?refresh=N` reloads the page. Tracing is left to third-party modules. [[apache-httpd-compared]] runs it.

**HAProxy** counts the most without help. Its **stats page**, an HTML table of every frontend, backend and server with sessions, rates, queue, errors, health and response times, also comes as CSV for monitoring tools, and the same CSV is available on the stats socket (`show stat`) ([management guide](https://docs.haproxy.org/3.2/management.html)). Its **Prometheus exporter** has come with HAProxy's source since 2.0, as a build option (`USE_PROMEX=1`) that is off by default and that Ubuntu's package turns on: a frontend with `bind :8405`, `mode http`, `http-request use-service prometheus-exporter` and `no log` serves it ([Prometheus](https://www.haproxy.com/documentation/haproxy-configuration-tutorials/alerts-and-monitoring/prometheus/)), per backend and server, which nginx gets only from logs or NGINX Plus. Tracing arrived late: HAProxy 3.4 (announced June 3rd, 2026) adds an OpenTelemetry filter, `filter opentelemetry`, for traces, metrics and logs over OTLP, which is experimental and ships as a separate add-on that must be compiled in ([HAProxy 3.4](https://www.haproxy.com/blog/announcing-haproxy-3-4), [OpenTelemetry](https://www.haproxy.com/documentation/haproxy-configuration-tutorials/alerts-and-monitoring/opentelemetry/overview/)); it replaces the OpenTracing filter, deprecated and due to go in 3.5. The lab's HAProxy is 3.2. [[haproxy-compared]] runs it.

**Caddy** builds both in ([metrics](https://caddyserver.com/docs/metrics), [tracing](https://caddyserver.com/docs/caddyfile/directives/tracing)). `metrics` in the global options turns on per-server metrics such as `caddy_http_requests_total` and the histogram `caddy_http_request_duration_seconds`, served by the admin API at `http://localhost:2019/metrics`, or elsewhere with the `metrics` handler, or pushed over OTLP; `per_host` adds a host label, and the docs warn about cardinality. The `tracing` directive records spans, continuing an incoming W3C context or starting one, with `span` for the name and `span_attributes`; the exporter is set with the standard `OTEL_EXPORTER_OTLP_*` environment variables, and `{http.vars.trace_id}` and `{http.vars.span_id}` put the IDs in headers and logs, as `$otel_trace_id` does. [[caddy-compared]] runs it.

**Traefik** ([metrics](https://doc.traefik.io/traefik/reference/install-configuration/observability/metrics/), [tracing](https://doc.traefik.io/traefik/reference/install-configuration/observability/tracing/)) exports metrics to OpenTelemetry over OTLP and to Datadog, InfluxDB2, Prometheus and StatsD; `metrics.prometheus` serves them on the `traefik` entry point by default, with names per entry point, router and service such as `traefik_entrypoint_requests_total` and `traefik_service_request_duration_seconds`. Tracing sends OTLP over HTTP (`https://localhost:4318` by default) or gRPC (`localhost:4317`), with a `sampleRate` from 0 to 1 applied parent-based, so a request whose caller sampled it is sampled too, which is what `$otel_parent_sampled` does by hand in nginx. Its access logs are a third, separate setting. [[traefik-compared]] runs it.

**Envoy** was built to be observed ([statistics](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/observability/statistics), [tracing](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/observability/tracing), [admin](https://www.envoyproxy.io/docs/envoy/latest/operations/admin)). It keeps downstream, upstream and server statistics as counters, gauges and histograms, sent to pluggable sinks. Its **admin interface** serves `/stats`, `/stats/prometheus` for Prometheus, `/clusters` with every upstream host and its numbers, `/ready`, and `/config_dump`, and the docs warn that it allows destructive operations, such as shutting the server down, and can expose private information, so it must stay on a protected address, as `stub_status` should. Tracing is built in: Envoy generates `x-request-id` UUIDs, reads and writes W3C `traceparent` and `tracestate` for OpenTelemetry and B3 headers for Zipkin, and reports to Zipkin, Jaeger, Datadog, SkyWalking, AWS X-Ray, Fluentd and OpenTelemetry. [[envoy-compared]] runs it.

**CDNs** count for you and deliver the results. Cloudflare's logs arrive through **Logpush** to your storage or analytics, **Instant Logs** live in the dashboard, and **Log Explorer** in Cloudflare itself ([Cloudflare Logs](https://developers.cloudflare.com/logs/)); CloudFront writes standard access logs to a destination you choose, and **real-time logs** within seconds to Amazon Kinesis Data Streams, at a sampling rate you set ([CloudFront logging](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/logging.html)). Analytics dashboards come with both. You choose the fields, not the counting, and pay per log line. [[cdns-and-cloud-load-balancers]] compares them.

When you would pick it, for observability:

- **nginx** when logs are your main source and you will build the pipeline: any field in JSON, `stub_status` for connections, and native tracing with sampling under your control; NGINX Plus when you want per-zone and per-upstream numbers without that work.
- **Apache httpd** when a per-worker view of what each process is doing right now matters.
- **HAProxy** when per-backend and per-server metrics in Prometheus, with no exporter and no log parsing, are the priority.
- **Caddy** when metrics and tracing should be one line each in the configuration.
- **Traefik** on container platforms where metrics and traces go to OpenTelemetry or a vendor without extra parts.
- **Envoy** in a service mesh, where detailed upstream statistics and tracing across every hop are the point.
- **A CDN** when the edge is theirs: its logs and analytics are the only view of traffic that never reached you.

```quiz
id: to-haproxy
question: "What does HAProxy have that open-source nginx needs an exporter or log parsing for?"
options:
  - text: "A built-in Prometheus exporter with per-backend and per-server metrics"
    correct: true
  - text: "W3C trace context"
    why: "nginx has it in its OpenTelemetry module."
  - text: "A JSON access log"
    why: "nginx writes one with `escape=json`."
  - text: "A status page"
    why: "nginx has `stub_status`, if a small one."
explain: "`http-request use-service prometheus-exporter` on a frontend; enabled by default since 2.0."
```

```quiz
id: to-apache
question: "Apache httpd's mod_status scoreboard shows `_` and `W` for worker slots. What are their nearest stub_status fields?"
options:
  - text: "`_` is like Waiting, `W` like Writing"
    correct: true
  - text: "`_` is like Reading, `W` like Waiting"
  - text: "`_` is accepts, `W` is handled"
    why: "Those are counters, not states."
  - text: "There are none"
explain: "`_` waits for a connection, `W` sends a reply; Apache shows it per worker, nginx as totals."
```
