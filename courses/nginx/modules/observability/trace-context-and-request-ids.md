---
id: trace-context-and-request-ids
title: "Trace context and request IDs"
summary: "A request leaves a line in every log it passes through, and only a shared key joins them. Give each request an ID that nginx, the back end and the client all see, keeping a valid one that arrives; read a W3C traceparent field by field; load the OpenTelemetry module once; compare its four ways of handling trace context by what the back end receives; and log the trace and span IDs so a log line leads to its trace."
minutes: 35
objectives:
  - "Send `$request_id` to the back end and the client, and keep a valid incoming ID with `map`"
  - "Read the four fields of a W3C `traceparent` header, and say what `tracestate` carries"
  - "Load `ngx_otel_module` once at the top of `nginx.conf`, and say why the grep comes first"
  - "Compare `otel_trace_context` `ignore`, `extract`, `inject` and `propagate` by what the back end receives and what nginx logs"
  - "Log `$otel_trace_id`, `$otel_span_id`, `$otel_parent_id` and `$otel_parent_sampled`, and say which mode belongs at the edge and which inside"
sources:
  - title: "W3C Trace Context (Recommendation, 23 November 2021)"
    url: https://www.w3.org/TR/trace-context/
  - title: "nginx: Module ngx_otel_module"
    url: https://nginx.org/en/docs/ngx_otel_module.html
  - title: "nginx: $request_id"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#var_request_id
  - title: "nginx-otel (README)"
    url: https://github.com/nginx/nginx-otel
resources:
  - title: "nginx-otel source: http_module.cpp"
    url: https://github.com/nginx/nginx-otel/blob/main/src/http_module.cpp
    kind: reference
    note: "Where the module reads and writes traceparent, makes its variables, and decides what a request's span looks like."
---

## One request, many logs

A request from a browser may pass a CDN, a load balancer, nginx, an application and a database before it is answered, and each writes its own log, on its own machine, in its own format. When that request fails, finding its line in each log means sharing a key between them. Two kinds of key are common:

- A **request ID**: one random value per request, made by the first hop and passed on in a header, usually `X-Request-ID`. Simple, and enough to join logs.
- **Trace context**: a standard header, `traceparent`, that carries the ID of the whole **trace** and the ID of the step that sent it. Each step is a **span**, with its own ID, its parent's ID, a start, an end and attributes; a trace is the tree of spans that share a trace ID. Tracing systems draw it as a timeline of who called whom and how long each took.

This lesson passes both through nginx; the next one makes nginx report its own spans.

## Request IDs

`$request_id` is a "unique request identifier generated from 16 random bytes, in hexadecimal" (1.11.0): 32 characters, made when something first reads it and the same for the rest of the request. [[logging]] sent it to the back end. Two more steps make it useful: send it back to the client, so a user's bug report can quote it, and keep one that arrives from a trusted hop in front instead of making a new one, so every log carries the same value. Keeping an incoming value means trusting what a client sends, so the `map` below keeps it only if it looks like an ID, 32 lowercase hex characters, and makes a new one otherwise:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/reqid.conf > /dev/null <<'EOF'
map $http_x_request_id $req_id {
    "~^[0-9a-f]{32}$"  $http_x_request_id;
    default            $request_id;
}

log_format  rid  '$req_id $status $request_uri';

server {
    listen       80;
    server_name  api.example.test;
    access_log   /var/log/nginx/rid.log  rid;

    location / {
        proxy_set_header  X-Request-ID  $req_id;
        add_header        X-Request-ID  $req_id  always;
        proxy_pass        http://127.0.0.1:8081;
    }
}
EOF
```

- **The `map`** reads the incoming header. The regex is quoted because it contains braces, which nginx's configuration syntax would otherwise read as a block. A match keeps the header's value; anything else, a missing header included, falls to `default`, a fresh `$request_id` ([[variables-and-maps]]).
- **`proxy_set_header X-Request-ID $req_id`** sends the chosen ID to the back end, replacing whatever the client sent under that name.
- **`add_header ... always`** returns it to the client, on error responses too. Without `always`, `add_header` acts only on success and redirect codes, so the 4xx and 5xx responses, whose IDs are most wanted, would go without it ([[headers-and-cors]]).

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 -D - -o /dev/null http://api.example.test/ 2>/dev/null | grep -qi '^x-request-id' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o ~/lab/body.json http://api.example.test/ | grep -i '^x-request-id'; jq -r '.headers["X-Request-ID"]' ~/lab/body.json; tail -n 1 /var/log/nginx/rid.log
X-Request-ID: 3f9c1e7a5b2d4c6e8f0a1b3c5d7e9f02
3f9c1e7a5b2d4c6e8f0a1b3c5d7e9f02
3f9c1e7a5b2d4c6e8f0a1b3c5d7e9f02 200 /
```
<!-- capture: the same ID three times -->

The client's response header, the back end's view of the request, and nginx's log: one value. Now with an ID from a hop in front, and with one that is not an ID:

```console runnable
$ curl -sS -m 10 -o /dev/null -H 'X-Request-ID: 0123456789abcdef0123456789abcdef' http://api.example.test/kept; curl -sS -m 10 -o /dev/null -H 'X-Request-ID: hello "world"' http://api.example.test/replaced; tail -n 2 /var/log/nginx/rid.log
0123456789abcdef0123456789abcdef 200 /kept
8d2e4f6a0c1b3d5e7f9a2c4e6b8d0f13 200 /replaced
```
<!-- capture: the first ID kept, the second replaced by a fresh one -->

A valid ID passes through; the junk one, which could have been ten kilobytes or a value repeated on every request to muddle the logs, is replaced. Where the hop in front is known, a stricter rule keeps the incoming ID only from its addresses (`geo`, or the real client address of [[reverse-proxy-basics]]).

## W3C Trace Context

Request IDs are a convention; trace context is a standard, [W3C Trace Context](https://www.w3.org/TR/trace-context/), a Recommendation since November 2021, which every tracing system and OpenTelemetry speaks. Its main header, from the spec's own example:

```text
traceparent: 00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01
```

| Field | Here | Meaning |
| --- | --- | --- |
| version | `00` | The format version, two hex digits; `00` is the only one defined. |
| trace-id | `4bf92f3577b34da6a3ce929d0e0e4736` | 16 bytes in 32 lowercase hex digits: "the ID of the whole trace forest", the same in every service the request reaches. All zeros is invalid. |
| parent-id | `00f067aa0ba902b7` | 8 bytes in 16 hex digits: "the ID of this request as known by the caller", the span ID of the step that sent it. All zeros is invalid. |
| trace-flags | `01` | 8 bits. `01`, **sampled**, says the caller may have recorded this trace; `00` that it did not. |

Every hop keeps the trace-id and writes its own span ID as the new parent-id, so each service sees its direct caller. The second header, **`tracestate`**, carries vendor-specific data alongside, as up to 32 `key=value` pairs (`congo=t61rcWkgMzE`), and is passed on with `traceparent`.

## The OpenTelemetry module

nginx's support is [ngx_otel_module](https://nginx.org/en/docs/ngx_otel_module.html): "OpenTelemetry distributed tracing support. The module supports W3C context propagation and OTLP/gRPC export protocol." NGINX develops it as [nginx-otel](https://github.com/nginx/nginx-otel), and nginx.org packages it for open-source nginx as `nginx-module-otel` (since 1.25.3; the lab has version 0.1.2 of the module). The lab has the package installed and the module not loaded. A dynamic module is loaded with `load_module`, which belongs in the main context, before the `events` and `http` blocks, so it goes at the very top of `nginx.conf` ([[modules-and-building-from-source]]):

```console runnable
$ grep -q 'ngx_otel_module.so' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_otel_module.so;' /etc/nginx/nginx.conf; head -n 2 /etc/nginx/nginx.conf; sudo nginx -t
load_module modules/ngx_otel_module.so;

nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the first two lines of nginx.conf and nginx -t -->

- **`grep -q ... ||`** adds the line only if it is not there yet. Run `sed -i '1i ...'` twice and nginx refuses to start with the module loaded twice; the check makes the command safe to repeat.
- **`1i`** inserts before line 1.
- **`modules/ngx_otel_module.so`** is relative to nginx's prefix, `/etc/nginx`, where `modules` links to `/usr/lib/nginx/modules`.

Loading the module changes nothing by itself. Its directives decide what it does: `otel_trace` turns span recording on (the next lesson), and `otel_trace_context` decides what happens to the trace context headers.

## Four ways to handle trace context

`otel_trace_context` takes one of four values, in `http`, `server` or `location`; the default is `ignore`. From the docs:

- **`ignore`** "skips context headers processing".
- **`extract`** "uses an existing trace context from the request, so that the identifiers of a trace and the parent span are inherited from the incoming request".
- **`inject`** "adds a new context to the request, overwriting existing headers, if any".
- **`propagate`** "updates the existing context (combines extract and inject)".

The module also gives four variables: `$otel_trace_id`, the trace's ID; `$otel_span_id`, the ID of nginx's span for this request; `$otel_parent_id`, the parent span's ID from the incoming context; `$otel_parent_sampled`, the incoming sampled flag as `1` or `0`. A location per mode, each logging the four:

```sh runnable
sudo tee /etc/nginx/conf.d/otel.conf > /dev/null <<'EOF'
log_format  trace  '$request_uri trace=$otel_trace_id span=$otel_span_id '
                   'parent=$otel_parent_id sampled=$otel_parent_sampled';

server {
    listen       80;
    server_name  www.example.test;
    access_log   /var/log/nginx/trace.log  trace;

    location /ignore/ {
        otel_trace_context  ignore;
        proxy_pass          http://127.0.0.1:8081/;
    }
    location /extract/ {
        otel_trace_context  extract;
        proxy_pass          http://127.0.0.1:8081/;
    }
    location /inject/ {
        otel_trace_context  inject;
        proxy_pass          http://127.0.0.1:8081/;
    }
    location /propagate/ {
        otel_trace_context  propagate;
        proxy_pass          http://127.0.0.1:8081/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until { curl -sS -m 2 -o /dev/null http://www.example.test/ignore/; [ -s /var/log/nginx/trace.log ]; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo ready
ready
```

This reload also loaded the module: nginx reads `load_module` again on every reload, so no restart is needed. The same request to each, carrying the spec's `traceparent`, and what labapp received:

```console runnable
$ TP=00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01; for m in ignore extract inject propagate; do printf '%-10s ' "$m"; curl -sS -m 10 -H "traceparent: $TP" "http://www.example.test/$m/" | jq -r '.headers.traceparent'; done
ignore     00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01
extract    00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01
inject     00-9a0c2e4f6b8d1a3c5e7f9b2d4a6c8e0f-5e7a9c1b3d2f4a6e-00
propagate  00-4bf92f3577b34da6a3ce929d0e0e4736-c4e6a8b0d2f1e3a5-00
```
<!-- capture: ignore and extract pass the header unchanged; inject has a new trace ID; propagate keeps the trace ID with a new parent; the flags of inject and propagate (00 while otel_trace is off) -->

```console runnable
$ tail -n 4 /var/log/nginx/trace.log
/ignore/ trace=1b3d5f7a9c0e2b4d6f8a1c3e5b7d9f0a span=2c4e6a8b0d1f3e5a parent=- sampled=0
/extract/ trace=4bf92f3577b34da6a3ce929d0e0e4736 span=7d9f1b3c5e0a2c4e parent=00f067aa0ba902b7 sampled=1
/inject/ trace=9a0c2e4f6b8d1a3c5e7f9b2d4a6c8e0f span=5e7a9c1b3d2f4a6e parent=- sampled=0
/propagate/ trace=4bf92f3577b34da6a3ce929d0e0e4736 span=c4e6a8b0d2f1e3a5 parent=00f067aa0ba902b7 sampled=1
```
<!-- capture: the four lines; ignore's random trace ID, extract's and propagate's inherited trace and parent, inject's new trace with no parent, and the span IDs matching the back end's parent-id for inject and propagate -->

Mode by mode:

- **`ignore`**: nginx does nothing with the headers, and like any request header, `traceparent` reaches the back end unchanged. The log's trace ID is unrelated: reading `$otel_trace_id` made a fresh context just for the log line, with no parent.
- **`extract`**: nginx takes the incoming context as its parent (the log's `trace` is the client's, `parent` is the client's span), but leaves the header alone. The back end sees the client as its caller, as if nginx were not there.
- **`inject`**: nginx starts a new trace, ignoring the incoming one, and overwrites the header. The back end's parent-id is nginx's span ID, the same as `span=` in the log.
- **`propagate`**: the client's trace ID goes on, with nginx's span as the new parent. The back end, nginx and the client are one trace, in the right order.

The flags in what nginx sent end in `00`. That byte reports nginx's own decision to record the request, and nothing is recording yet: span recording is `otel_trace`, off by default, which the next lesson turns on. So with only context handling configured, a `01` from the caller leaves nginx as `00`, and a back end that follows its parent's decision would stop recording. The cure, in the next lesson, is to record when the caller did: `otel_trace $otel_parent_sampled;`.

## Which mode where

- **At the edge**, where requests come from the internet, `inject`. A client can send any trace ID; a public one that kept a caller's ID would let anyone attach requests to someone else's trace, or pin every request to one. Start each trace at nginx.
- **Inside**, behind a load balancer or gateway you run that already starts traces, `propagate`, so nginx joins the trace as one more span.
- **`extract`** fits when nginx should report its span but leave the header for the back end exactly as the caller sent it, which is rare.
- **`ignore`**, the default, when nginx takes no part: headers pass through as they came.

The modes go in `location` as well as `server`, so one server can `inject` on its public paths and `propagate` on an internal one.

## Joining logs and traces

Logging `$otel_trace_id` in the access log, as above, is what joins the two worlds: from a slow line in the log, the trace ID finds the trace in the tracing system, and from a trace, the trace ID finds the log lines of every service that logged it. In a JSON log:

```nginx
log_format  json  escape=json
    '{"time":"$time_iso8601","uri":"$uri","status":$status,"request_time":$request_time,'
    '"request_id":"$request_id","trace_id":"$otel_trace_id","span_id":"$otel_span_id"}';
```

A request ID and a trace ID can be one value: `proxy_set_header X-Request-ID $otel_trace_id;` gives back ends that only know request IDs the trace ID under that name. And `add_header X-Trace-Id $otel_trace_id always;` returns it to the client, for the same bug reports.

```console runnable
$ nlab stop
stopped: app1
```
<!-- capture: nlab stop's line -->

```mistakes
- **Trusting any incoming request ID.** Keep one only if it is well formed, or only from hops you run.
- **Adding the response header without `always`.** Error responses, the ones users report, would lack it.
- **Running `sed -i '1i load_module ...'` without checking first.** A second run loads the module twice and nginx refuses the configuration.
- **Using `propagate` at a public edge.** Clients choose the trace ID; `inject` starts a new one.
- **Expecting `extract` to change what the back end sees.** It only reads the context; `inject` and `propagate` write it.
- **Propagating without recording.** nginx's `00` flag tells the services behind it the trace was not sampled.
```

## Practice

```quiz
id: tc-fields
question: "In `traceparent: 00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01`, what is `00f067aa0ba902b7`?"
options:
  - text: "The parent-id: the span ID of the caller that sent the request"
    correct: true
  - text: "The trace ID"
    why: "That is the 32-digit field."
  - text: "nginx's span ID"
    why: "nginx's span ID appears there only in what nginx sends on."
  - text: "The sampling flags"
explain: "Version, trace-id, parent-id, flags; each hop replaces the parent-id with its own span ID."
```

```quiz
id: tc-modes
question: "A client sends a traceparent with trace ID T. With which modes does the back end receive a traceparent whose trace ID is still T?"
options:
  - text: "`ignore`: the header passes through untouched"
    correct: true
  - text: "`extract`: nginx reads it and leaves the header untouched"
    correct: true
  - text: "`propagate`: nginx keeps T and writes its own span as the parent"
    correct: true
  - text: "`inject`"
    why: "It starts a new trace and overwrites the header."
explain: "Only `propagate` keeps T and makes nginx the parent."
```

```quiz
id: tc-edge
question: "Which `otel_trace_context` belongs on a server that faces the internet?"
options:
  - text: "`inject`, so every trace starts at nginx and no client chooses a trace ID"
    correct: true
  - text: "`propagate`"
    why: "It keeps whatever trace ID a client sends."
  - text: "`extract`"
  - text: "`ignore`"
    why: "The client's header would reach the back ends unchanged."
explain: "`propagate` belongs behind a hop you run that starts the trace."
```

```quiz
id: tc-map
question: "Why does the `map` keep `$http_x_request_id` only when it matches `^[0-9a-f]{32}$`?"
options:
  - text: "A client can send anything; a malformed, huge or repeated value would muddle every log it is copied into"
    correct: true
  - text: "nginx rejects requests with other values"
  - text: "`$request_id` cannot be longer than 32 characters"
  - text: "Back ends only accept hex"
explain: "Anything else is replaced with a fresh `$request_id`."
```

```command
id: tc-cmd-load
question: "Add `load_module modules/ngx_otel_module.so;` as the first line of `/etc/nginx/nginx.conf`, only if `nginx.conf` does not already mention `ngx_otel_module.so`."
accept:
  - grep -q 'ngx_otel_module.so' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_otel_module.so;' /etc/nginx/nginx.conf
pattern: '^grep -q[s]? [''"]?ngx_otel_module(\\?\.so)?[''"]? /etc/nginx/nginx\.conf \|\| sudo sed -i [''"]1i load_module modules/ngx_otel_module\.so;[''"] /etc/nginx/nginx\.conf$'
placeholder: grep … || sudo sed …
explain: "`||` runs the `sed` only when `grep -q` found nothing, so the command is safe to repeat."
```

```task
id: tc-propagate
title: Join the caller's trace
goal: |
  The setup starts app1 on 127.0.0.1:8081. Load the OpenTelemetry module (once, at the top of `nginx.conf`), and write `/etc/nginx/conf.d/shop.conf`: a server on port 80 for `shop.example.test` that proxies every request to app1 and **propagates** trace context, so app1 sees the caller's trace ID with nginx as its parent. Log each request to `/var/log/nginx/shop-trace.log` in a format named `shoptrace`, one line per request, exactly:

  `TRACE_ID PARENT_ID STATUS`

  from `$otel_trace_id`, `$otel_parent_id` and `$status`. Test and reload.
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/otel.conf /etc/nginx/conf.d/reqid.conf /etc/nginx/conf.d/shop.conf
  sudo nginx -s reload
hints:
  - "`grep -q 'ngx_otel_module.so' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_otel_module.so;' /etc/nginx/nginx.conf`"
  - "`otel_trace_context propagate;` in the server, and `log_format shoptrace '$otel_trace_id $otel_parent_id $status';`"
checks:
  - name: The module is loaded once
    run: grep -c 'ngx_otel_module.so' /etc/nginx/nginx.conf 2>&1
    expect: "1"
  - name: app1 sees the caller's trace ID with a new parent
    run: |
      curl -sS -m 5 -H 'traceparent: 00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01' http://shop.example.test/trace-check 2>&1 | jq -r '.headers.traceparent // "no traceparent"' 2>&1 | awk -F- '{ if (NF != 4) print $0; else print $1, $2, ((length($3) == 16 && $3 != "00f067aa0ba902b7") ? "new-parent" : "parent " $3) }'
    expect: 00 4bf92f3577b34da6a3ce929d0e0e4736 new-parent
    within: 30
  - name: The log has the caller's trace and parent
    run: |
      curl -sS -m 5 -o /dev/null -H 'traceparent: 00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01' http://shop.example.test/log-check 2>&1
      tail -n 1 /var/log/nginx/shop-trace.log 2>&1
    expect: 0af7651916cd43dd8448eb211c80319c b7ad6b7169203331 200
solution: |
  grep -q 'ngx_otel_module.so' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_otel_module.so;' /etc/nginx/nginx.conf
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  log_format  shoptrace  '$otel_trace_id $otel_parent_id $status';

  server {
      listen       80;
      server_name  shop.example.test;
      access_log   /var/log/nginx/shop-trace.log  shoptrace;
      otel_trace_context  propagate;

      location / {
          proxy_pass  http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: tc-request-id
title: One request ID everywhere
goal: |
  The setup starts app1 on 127.0.0.1:8081. Write `/etc/nginx/conf.d/www.conf`: a server on port 80 for `www.example.test` that proxies every request to app1, and

  - keeps an incoming `X-Request-ID` when it is exactly 32 lowercase hex characters, and otherwise uses a fresh `$request_id`;
  - sends that ID to app1 as `X-Request-ID`;
  - returns it to the client in an `X-Request-ID` response header, on every response, errors included.

  Test and reload.
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/www.conf /etc/nginx/conf.d/otel.conf
  sudo nginx -s reload
hints:
  - "`map $http_x_request_id $www_rid { \"~^[0-9a-f]{32}$\" $http_x_request_id; default $request_id; }`"
  - "`proxy_set_header X-Request-ID $www_rid;` and `add_header X-Request-ID $www_rid always;`"
checks:
  - name: A valid incoming ID is kept and returned
    run: |
      curl -sS -m 5 -D - -o /dev/null -H 'X-Request-ID: 0123456789abcdef0123456789abcdef' http://www.example.test/ 2>&1 | tr -d '\r' | awk -F': ' 'tolower($1) == "x-request-id" { print $2 }'
    expect: 0123456789abcdef0123456789abcdef
    within: 30
  - name: An invalid one is replaced by a fresh 32-character ID, the same at app1
    run: |
      curl -sS -m 5 -D ~/lab/.rid-headers -o ~/lab/.rid-body -H 'X-Request-ID: not-an-id' http://www.example.test/ 2>&1
      h=$(tr -d '\r' < ~/lab/.rid-headers | awk -F': ' 'tolower($1) == "x-request-id" { print $2 }')
      b=$(jq -r '.headers["X-Request-ID"] // empty' ~/lab/.rid-body 2>/dev/null)
      rm -f ~/lab/.rid-headers ~/lab/.rid-body
      if echo "$h" | grep -Eqx '[0-9a-f]{32}' && [ "$h" = "$b" ]; then echo "replaced, same at app1"; else echo "client got '$h', app1 got '$b'"; fi
    expect: replaced, same at app1
  - name: An error response carries the header too
    run: |
      curl -sS -m 5 -D - -o /dev/null http://www.example.test/status/503 2>&1 | tr -d '\r' | awk -F': ' 'NR == 1 { split($0, f, " "); print f[2] } tolower($1) == "x-request-id" { print ((length($2) == 32) ? "has x-request-id" : "x-request-id: " $2) }'
    expect: |
      503
      has x-request-id
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  map $http_x_request_id $www_rid {
      "~^[0-9a-f]{32}$"  $http_x_request_id;
      default            $request_id;
  }

  server {
      listen       80;
      server_name  www.example.test;

      location / {
          proxy_set_header  X-Request-ID  $www_rid;
          add_header        X-Request-ID  $www_rid  always;
          proxy_pass        http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
