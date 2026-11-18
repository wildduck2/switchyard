---
id: errors-deadlines-and-health
title: "gRPC errors, deadlines and health"
summary: "A gRPC call can fail two ways through nginx: the back end answers HTTP 200 with a gRPC error in its trailer, or nginx answers an HTTP error itself and the client guesses a gRPC code from it. Tell them apart in logs and retries, make nginx's errors proper gRPC with error_page and named locations and the back end's HTTP errors with grpc_intercept_errors, see which calls grpc_next_upstream can retry, read the client's deadline and set nginx's timeouts around it, and check health with the standard gRPC protocol: by script in open source, with health_check type=grpc in NGINX Plus. Then compare Apache httpd, HAProxy, Caddy, Traefik, Envoy and AWS's ALB."
minutes: 45
objectives:
  - "Tell a back end's gRPC error (HTTP 200, `grpc-status` in the trailers) from nginx's own HTTP error, in the client and in the log"
  - "Read how gRPC clients map an HTTP status to a gRPC code when there is no `grpc-status`"
  - "Answer nginx's errors in gRPC with `error_page` and named locations that add `grpc-status` and `grpc-message`"
  - "Turn a back end's HTTP errors into gRPC with `grpc_intercept_errors`"
  - "Say which calls `grpc_next_upstream` can retry, and why `non_idempotent` concerns every gRPC call; know `grpc_next_upstream_tries` and `grpc_next_upstream_timeout`"
  - "Read a client's deadline in `grpc-timeout`, and set `grpc_read_timeout`, `grpc_send_timeout` and `grpc_connect_timeout` around deadlines and streams"
  - "Check health with `grpc.health.v1.Health/Check`, mark servers down by script in open source, and read NGINX Plus's `health_check type=grpc`"
  - "Compare gRPC proxying in Apache httpd, HAProxy, Caddy, Traefik, Envoy and AWS's Application Load Balancer"
sources:
  - title: "nginx: Module ngx_http_grpc_module"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html
  - title: "nginx: grpc_intercept_errors"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_intercept_errors
  - title: "nginx: grpc_next_upstream"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_next_upstream
  - title: "nginx: grpc_read_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_read_timeout
  - title: "nginx: health_check type=grpc (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html#health_check
  - title: "gRPC: HTTP to gRPC status code mapping"
    url: https://github.com/grpc/grpc/blob/master/doc/http-grpc-status-mapping.md
  - title: "gRPC over HTTP2 (Timeout, Trailers-Only, RST_STREAM codes)"
    url: https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md
  - title: "gRPC: deadlines"
    url: https://grpc.io/docs/guides/deadlines/
  - title: "gRPC: health checking"
    url: https://grpc.io/docs/guides/health-checking/
  - title: "gRPC Health Checking Protocol"
    url: https://github.com/grpc/grpc/blob/master/doc/health-checking.md
  - title: "NGINX blog: Introducing gRPC Support with NGINX 1.13.10 (the error_page pattern)"
    url: https://blog.nginx.org/blog/nginx-1-13-10-grpc
  - title: "NGINX gists: errors.grpc_conf and the gRPC gateway files"
    url: https://gist.github.com/nginx-gists/87ed942d4ee9f7e7ebb2ccf757ed90be
  - title: "Apache httpd: mod_proxy_http2"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_http2.html
  - title: "HAProxy: gRPC"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/protocol-support/grpc/
  - title: "Caddy: reverse_proxy (transport http versions, h2c://)"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Traefik: exposing gRPC services"
    url: https://doc.traefik.io/traefik/expose/overview/
  - title: "Traefik: HTTP services (healthCheck mode grpc)"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/
  - title: "Envoy: gRPC"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/intro/arch_overview/other_protocols/grpc.rst
  - title: "Envoy: router filter (x-envoy-retry-grpc-on)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/router_filter.rst
  - title: "Envoy: health check API (GrpcHealthCheck)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/config/core/v3/health_check.proto
  - title: "AWS: target groups for Application Load Balancers (protocol version gRPC)"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-target-groups.html
---

## Two kinds of failure

Two Greeters in a group, as in the second lesson, and a second server whose group points at a port where nothing listens:

```console runnable
$ nlab grpc 2
grpc1..grpc2 on grpc://127.0.0.1:50051-50052 (helloworld.Greeter, plaintext)
```

```sh runnable
sudo rm /etc/nginx/conf.d/default.conf
sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
map $upstream_trailer_grpc_status $grpc_status {
    default $upstream_trailer_grpc_status;
    ''      $sent_http_grpc_status;
}
log_format grpc '$host "$request" $status gs=$grpc_status up=$upstream_addr dl=$http_grpc_timeout t=$request_time';

upstream greeters {
    zone greeters 64k;
    server 127.0.0.1:50051;
    server 127.0.0.1:50052;
}
upstream nobody {
    server 127.0.0.1:50059;
}

server {
    listen 80 default_server;
    http2 on;
    server_name api.example.test;
    access_log /var/log/nginx/grpc.log grpc;
    location /helloworld.Greeter/ {
        grpc_pass grpc://greeters;
    }
}

server {
    listen 80;
    server_name shop.example.test;
    access_log /var/log/nginx/grpc.log grpc;
    location /helloworld.Greeter/ {
        grpc_pass grpc://nobody;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until lab-grpc-client --timeout 2 api.example.test:80 x 2>/dev/null | grep -q Hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; lab-grpc-client api.example.test:80 fail:14; lab-grpc-client shop.example.test:80 Ada; tail -n 2 /var/log/nginx/grpc.log
status UNAVAILABLE (14): grpc2 fails as asked
status UNAVAILABLE (14): Received http2 header with status: 502
api.example.test "POST /helloworld.Greeter/SayHello HTTP/2.0" 200 gs=14 up=127.0.0.1:50052 dl=10S t=0.004
shop.example.test "POST /helloworld.Greeter/SayHello HTTP/2.0" 502 gs= up=127.0.0.1:50059 dl=10S t=0.001
```
<!-- capture: the Greeter that failed; the grpc-timeout values (the time left of the 10 s default deadline, in the unit and precision the client library picks); the times -->

The client says `UNAVAILABLE` both times. The two are not the same thing at all:

| | The back end failed the call | nginx could not reach a back end |
| --- | --- | --- |
| Who decided | the Greeter, in its code | nginx: `connect() failed (111: Connection refused)` |
| HTTP status | 200 | 502 |
| `grpc-status` | 14, in the trailers, with the Greeter's `grpc-message` | none |
| What the client did | read the status | made one up from the HTTP status |
| What nginx's retries and passive checks see | a success | a failure |

What the client made up in the second column comes from gRPC's [HTTP to gRPC status code mapping](https://github.com/grpc/grpc/blob/master/doc/http-grpc-status-mapping.md), which a client uses for an answer with no `grpc-status`, and only then: "This table is to be used only for clients that received a response that did not include grpc-status."

| HTTP status | gRPC status |
| --- | --- |
| 400 Bad Request | `INTERNAL` (13) |
| 401 Unauthorized | `UNAUTHENTICATED` (16) |
| 403 Forbidden | `PERMISSION_DENIED` (7) |
| 404 Not Found | `UNIMPLEMENTED` (12) |
| 429, 502, 503, 504 | `UNAVAILABLE` (14) |
| any other | `UNKNOWN` (2) |

"Implementations must synthesize a Status & Status-Message to propagate to the application layer when this occurs" ([gRPC over HTTP2](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md)), and the message they make up, `Received http2 header with status: 502`, tells the application nothing it can act on. A 413 from nginx, a body over `client_max_body_size`, arrives as `UNKNOWN`.

The log's new fields: `$host` names the server, `dl=` is the client's `grpc-timeout` header, its deadline, and `t=` the request's time; the deadlines section reads them.

## Answering in gRPC: error_page and named locations

nginx can answer its own errors the way a gRPC server would, with `grpc-status` and `grpc-message` in the headers of an answer with no body, a Trailers-Only answer. The 2018 announcement of the gRPC module showed it with `error_page 502 = /error502grpc;` and a location with `add_header grpc-status 14;`, `add_header grpc-message "unavailable";` and `return 204;`. NGINX's own gists have a whole file of them, `errors.grpc_conf`, one named location per gRPC status and an `error_page` line for each HTTP status nginx might send ([NGINX gists](https://gist.github.com/nginx-gists/87ed942d4ee9f7e7ebb2ccf757ed90be)). A shorter one, kept outside `conf.d` so it is only read where a server includes it:

```sh runnable
sudo tee /etc/nginx/grpc_errors.conf > /dev/null <<'EOF'
# nginx's own errors as gRPC answers, after NGINX's errors.grpc_conf
error_page 400 = @grpc_internal;
error_page 401 = @grpc_unauthenticated;
error_page 403 = @grpc_permission_denied;
error_page 404 = @grpc_unimplemented;
error_page 408 = @grpc_deadline_exceeded;
error_page 413 = @grpc_resource_exhausted;
error_page 429 502 503 504 = @grpc_unavailable;
error_page 500 = @grpc_internal;

location @grpc_internal {
    add_header grpc-status 13;
    add_header grpc-message "internal error";
    return 204;
}
location @grpc_unauthenticated {
    add_header grpc-status 16;
    add_header grpc-message unauthenticated;
    return 204;
}
location @grpc_permission_denied {
    add_header grpc-status 7;
    add_header grpc-message "permission denied";
    return 204;
}
location @grpc_unimplemented {
    add_header grpc-status 12;
    add_header grpc-message unimplemented;
    return 204;
}
location @grpc_deadline_exceeded {
    add_header grpc-status 4;
    add_header grpc-message "deadline exceeded";
    return 204;
}
location @grpc_resource_exhausted {
    add_header grpc-status 8;
    add_header grpc-message "resource exhausted";
    return 204;
}
location @grpc_unavailable {
    add_header grpc-status 14;
    add_header grpc-message unavailable;
    return 204;
}
EOF
```

- **`error_page 429 502 503 504 = @grpc_unavailable;`**: for those statuses, nginx makes an internal redirect to the named location, and the `=` with no code means the answer's status is whatever that location answers ([[serving-static-content]], [[buffering-timeouts-and-errors]]). A named location keeps the request's method, the POST, where a URI would change it to GET.
- **`add_header grpc-status 14;`** and **`grpc-message`**: the two headers a gRPC client reads. `add_header` adds headers only to some statuses, 204 among them, without `always` ([[headers-and-cors]]).
- **`return 204;`**: an answer with no body. Over HTTP/2 it is one header block that ends the stream, the shape of a Trailers-Only answer. The client prefers the `grpc-status` it finds to anything it could infer from the 204.
- **408** maps to `DEADLINE_EXCEEDED` and **413** to `RESOURCE_EXHAUSTED`, where the client alone would say `UNKNOWN`.

The file goes into a server with `include`, and so does a second error source: a back end that answers HTTP errors itself, here one more server in the same nginx, listening on 127.0.0.1:8093 with HTTP/2 and answering 500 to everything, as a broken service behind a sidecar might. [`grpc_intercept_errors`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_intercept_errors) `on | off;`, `off` by default, "Determines whether gRPC server responses with codes greater than or equal to 300 should be passed to a client or be intercepted and redirected to nginx for processing with the error_page directive." The whole configuration for the rest of the lesson:

```sh runnable
sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
map $upstream_trailer_grpc_status $grpc_status {
    default $upstream_trailer_grpc_status;
    ''      $sent_http_grpc_status;
}
log_format grpc '$host "$request" $status gs=$grpc_status up=$upstream_addr dl=$http_grpc_timeout t=$request_time';

upstream greeters {
    zone greeters 64k;
    server 127.0.0.1:50051;
    server 127.0.0.1:50052;
}
upstream nobody {
    server 127.0.0.1:50059;
}
upstream broken {
    server 127.0.0.1:8093;
}

# a back end that answers HTTP 500 to everything
server {
    listen 127.0.0.1:8093;
    http2 on;
    return 500;
}

server {
    listen 80 default_server;
    http2 on;
    server_name api.example.test;
    access_log /var/log/nginx/grpc.log grpc;
    include /etc/nginx/grpc_errors.conf;
    location /helloworld.Greeter/ {
        grpc_pass grpc://greeters;
    }
    location = /grpc.health.v1.Health/Check {
        grpc_pass grpc://greeters;
    }
}

# nobody listens, no gRPC errors
server {
    listen 80;
    server_name shop.example.test;
    access_log /var/log/nginx/grpc.log grpc;
    location /helloworld.Greeter/ {
        grpc_pass grpc://nobody;
    }
}

# nobody listens, gRPC errors
server {
    listen 80;
    server_name admin.example.test;
    access_log /var/log/nginx/grpc.log grpc;
    include /etc/nginx/grpc_errors.conf;
    location /helloworld.Greeter/ {
        grpc_pass grpc://nobody;
    }
}

# the back end answers 500, passed as it is
server {
    listen 80;
    server_name www.example.test;
    access_log /var/log/nginx/grpc.log grpc;
    include /etc/nginx/grpc_errors.conf;
    location /helloworld.Greeter/ {
        grpc_pass grpc://broken;
    }
}

# the back end answers 500, intercepted
server {
    listen 80;
    server_name static.example.test;
    access_log /var/log/nginx/grpc.log grpc;
    include /etc/nginx/grpc_errors.conf;
    location /helloworld.Greeter/ {
        grpc_intercept_errors on;
        grpc_pass grpc://broken;
    }
}

# reads time out after 2 seconds
server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/grpc.log grpc;
    include /etc/nginx/grpc_errors.conf;
    location /helloworld.Greeter/ {
        grpc_read_timeout 2s;
        grpc_pass grpc://greeters;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until lab-grpc-client --timeout 2 admin.example.test:80 x 2>/dev/null | grep -q ': unavailable$' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for h in shop admin www static; do printf '%-20s ' $h.example.test; lab-grpc-client --timeout 5 $h.example.test:80 Ada; done; tail -n 4 /var/log/nginx/grpc.log | cut -d' ' -f1,5-7
shop.example.test    status UNAVAILABLE (14): Received http2 header with status: 502
admin.example.test   status UNAVAILABLE (14): unavailable
www.example.test     status UNKNOWN (2): Received http2 header with status: 500
static.example.test  status INTERNAL (13): internal error
shop.example.test 502 gs= up=127.0.0.1:50059
admin.example.test 204 gs=14 up=127.0.0.1:50059
www.example.test 500 gs= up=127.0.0.1:8093
static.example.test 204 gs=13 up=127.0.0.1:8093
```
<!-- capture: the client's wording; the last four log lines' host, status, gs and up fields -->

- **`shop`**, no error pages: the client's guess from a 502.
- **`admin`**, the same failure answered in gRPC: `UNAVAILABLE` with the message `unavailable`, and the log has `204 gs=14`, the status from `$sent_http_grpc_status`. Monitoring that reads `gs` now sees nginx's failures and the back ends' alike.
- **`www`**, a back end's 500 with `grpc_intercept_errors` off: the `error_page` lines are there and do nothing, since they apply to nginx's own errors, not to answers that come from a back end. The client fell back to `UNKNOWN`.
- **`static`**, the same 500 intercepted: `error_page 500` sent it to `@grpc_internal`, and the client got `INTERNAL`.

Interception sees HTTP statuses of 300 and above, nothing else. **A gRPC error from a gRPC server is an HTTP 200, and `grpc_intercept_errors` never touches it**: `fail:14` reaches the client as the Greeter sent it, which is what you want, since the server's own status and message are the best information there is.

## Retries: what nginx can send again

`grpc_next_upstream` is `proxy_next_upstream` for gRPC, with the same parameters and the same `grpc_next_upstream_tries` and `grpc_next_upstream_timeout` limits ([[health-failover-and-affinity]], [[buffering-timeouts-and-errors]]). Three of its rules decide what it means for gRPC:

- **"normally, requests with a non-idempotent method (POST, LOCK, PATCH) are not passed to the next server if a request has been sent to an upstream server".** Every gRPC call is a POST. So a call is retried only when it never reached a server: a refused connection, a connect timeout. A call that reached one and then timed out, or saw the connection die, is not, because nginx cannot know whether the method ran. `non_idempotent` "explicitly allows retrying such requests"; set it only in a location whose methods are all safe to run twice, such as a read-only lookup service.
- **The `http_` parameters see HTTP statuses.** `grpc_next_upstream error timeout http_503;` retries a back end's HTTP 503, and never a gRPC `UNAVAILABLE`, which comes in a 200.
- **"passing a request to the next server is only possible if nothing has been sent to a client yet."** gRPC answers are passed as they arrive, and a server that sends its metadata first, as the Greeter does, has sent something.

The defaults, `error timeout`, do the useful part. Stop grpc2 and call four times:

```console runnable
$ nlab stop grpc2
stopped: grpc2

$ for n in 1 2 3 4; do lab-grpc-client api.example.test:80 Ada; done; tail -n 4 /var/log/nginx/grpc.log | cut -d' ' -f5- | sed 's/ dl=.*//'
Hello, Ada, from grpc1
Hello, Ada, from grpc1
Hello, Ada, from grpc1
Hello, Ada, from grpc1
200 gs=0 up=127.0.0.1:50052, 127.0.0.1:50051
200 gs=0 up=127.0.0.1:50051
200 gs=0 up=127.0.0.1:50051
200 gs=0 up=127.0.0.1:50051
```
<!-- capture: the first call that met grpc2 shows both addresses; which call it was depends on the rotation -->

The call that went to grpc2 found its port closed, nothing was sent, and nginx passed it to grpc1: two addresses in `$upstream_addr`. The failure also counted against grpc2's `max_fails=1` within `fail_timeout=10s`, the defaults, so the next calls skipped it ([[health-failover-and-affinity]]). The client never saw a thing.

```console runnable
$ nlab grpc 2
grpc1..grpc2 on grpc://127.0.0.1:50051-50052 (helloworld.Greeter, plaintext)

$ i=0; until lab-grpc-client --timeout 2 api.example.test:80 x 2>/dev/null | grep -q grpc2 || [ $i -ge 80 ]; do i=$((i+1)); sleep 0.25; done; echo "grpc2 is back in the rotation"
grpc2 is back in the rotation
```

`nlab grpc 2` started grpc2 again, and nginx sent it calls again once its `fail_timeout` of 10 seconds had passed; the loop waits for that.

## Deadlines and nginx's timeouts

A gRPC client gives each call a **deadline**, "a point in time past which a client is unwilling to wait for a response from a server" ([deadlines](https://grpc.io/docs/guides/deadlines/)), and sends the time left in the `grpc-timeout` header: "gRPC sends the remaining time as a timeout", so clocks need not agree. When it passes, the client gives up with `DEADLINE_EXCEEDED`, and the server is told to stop. Without one, "a call can wait indefinitely". `lab-grpc-client` sets 10 seconds unless `--timeout` says otherwise; the log's `dl=` field above showed it, `10S`. The protocol allows hours, minutes, seconds, milliseconds, microseconds and nanoseconds, "at most 8 digits" of them, and the client library picks the unit.

nginx does not read `grpc-timeout`. It passes it to the server and keeps its own clocks, the `proxy_` timeouts under their gRPC names, each 60 seconds by default:

- **[`grpc_connect_timeout`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_connect_timeout)** "Defines a timeout for establishing a connection with a gRPC server. It should be noted that this timeout cannot usually exceed 75 seconds."
- **[`grpc_send_timeout`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_send_timeout)** "Sets a timeout for transmitting a request to the gRPC server. The timeout is set only between two successive write operations, not for the transmission of the whole request."
- **[`grpc_read_timeout`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_read_timeout)** "Defines a timeout for reading a response from the gRPC server. The timeout is set only between two successive read operations, not for the transmission of the whole response. If the gRPC server does not transmit anything within this time, the connection is closed."

The client's deadline running out first, on `api.example.test`, and nginx's 2-second read timeout running out first, on `example.test`, both with a call that takes four seconds:

```console runnable
$ lab-grpc-client --timeout 2 api.example.test:80 sleep:4; lab-grpc-client --timeout 10 example.test:80 sleep:4; tail -n 2 /var/log/nginx/grpc.log | cut -d' ' -f1,5-; grep '\[error\]' /var/log/nginx/error.log | tail -n 1 | cut -d' ' -f3,6- | cut -d, -f1
status DEADLINE_EXCEEDED (4): Deadline Exceeded
status INTERNAL (13): Received RST_STREAM with error code 2
api.example.test 200 gs= up=127.0.0.1:50051 dl=2S t=2.002
example.test 200 gs= up=127.0.0.1:50052 dl=10S t=2.003
[error] upstream timed out (110: Connection timed out) while reading upstream
```
<!-- capture: the client's wording for both; the access log status of a call cut after its headers went out (200 here; 499, or a 504 mapped to UNAVAILABLE, if no header had reached the client); the error line's context; which Greeter served each -->

- **The client's deadline, first.** At two seconds the client gave up with `DEADLINE_EXCEEDED` and reset its stream; nginx stopped the call and closed the connection to the Greeter, which slept on. `t=2.002`, `gs=` empty: no status ever came back.
- **nginx's read timeout, first.** The Greeter had sent its metadata at once, then nothing for four seconds, and at two nginx gave up: `upstream timed out ... while reading upstream`. The response had begun, so nginx could not send a 504 any more; it reset the client's stream with HTTP/2's `INTERNAL_ERROR`, code 2, which gRPC turns into `INTERNAL`, not `DEADLINE_EXCEEDED` and not `UNAVAILABLE`. The log says 200, the status that had already gone out. And like any timeout it counted against that Greeter's `max_fails`, so it now sits out its `fail_timeout` of 10 seconds.

So: **let the client's deadline decide, and keep nginx's timeouts out of its way.** `grpc_read_timeout` above the longest deadline your clients set for a unary call, and, for streaming calls, above the longest silence between two messages in either direction; `grpc_send_timeout` the same for client streams. A service with hour-long streams sets them per location: `location /chat.Chat/Stream { grpc_read_timeout 1h; grpc_send_timeout 1h; ... }`. The client side has its own: `client_body_timeout`, 60 seconds between two reads of the client's body, ends a client stream that goes quiet for longer ([[connections-and-limits]]). A stream that must survive firewalls and quiet minutes also wants `grpc_socket_keepalive on` from the second lesson.

## Health checks, the gRPC way

gRPC has a standard health service, `grpc.health.v1.Health`, with `Check` for "centralized monitoring or load balancing solutions" and the streaming `Watch` for clients ([health checking](https://grpc.io/docs/guides/health-checking/)). `Check` takes a service name, "an empty string ("") to represent the health of your whole server", and answers `SERVING` or `NOT_SERVING` ([the protocol](https://github.com/grpc/grpc/blob/master/doc/health-checking.md)); "If the service name is not registered, the server returns a NOT_FOUND GRPC status." The answer travels as a message inside a successful call: a server that is `NOT_SERVING` answers with `grpc-status: 0`. `nlab sick grpcK` makes a Greeter say `NOT_SERVING` while it goes on answering `SayHello`, like a server that is shutting down or has lost its database:

```console runnable
$ nlab sick grpc1
grpc1: grpc.health.v1.Health/Check answers NOT_SERVING

$ lab-grpc-client --health 127.0.0.1:50051; lab-grpc-client --health 127.0.0.1:50052
NOT_SERVING
SERVING

$ i=0; until [ "$(for n in 1 2; do lab-grpc-client --timeout 2 api.example.test:80 x 2>&1; done | sort -u | wc -l)" -ge 2 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done; for n in 1 2 3 4; do lab-grpc-client api.example.test:80 Ada; done; for n in 1 2; do lab-grpc-client --health api.example.test:80; done
Hello, Ada, from grpc1
Hello, Ada, from grpc2
Hello, Ada, from grpc1
Hello, Ada, from grpc2
NOT_SERVING
SERVING
```
<!-- capture: the order of the health answers through nginx follows the rotation -->

The loop first waits until two calls in a row reach two different Greeters, since the timed-out one of the last section was sitting out its `fail_timeout`. Then nginx kept sending calls to grpc1, and the health check through nginx said whatever the server it happened to pick said. Open-source nginx has no active health checks: its passive checks see refused connections, timeouts and the HTTP statuses `grpc_next_upstream` lists, and a `NOT_SERVING` is none of those.

**NGINX Plus** has the gRPC check in [`health_check`](https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html#health_check): `type=grpc` "enables periodic health checks of a gRPC server or a particular gRPC service specified with the optional grpc_service parameter (1.19.5). If the server does not support the gRPC Health Checking Protocol, the optional grpc_status parameter can be used to specify non-zero gRPC status (for example, status code "12" / "UNIMPLEMENTED") that will be treated as healthy". It "must be specified after all other directive parameters" and "is not compatible with uri or match parameters", and like every `health_check` it needs the group's `zone`. Not run here:

```nginx
location /helloworld.Greeter/ {
    grpc_pass grpc://greeters;
    health_check mandatory type=grpc grpc_service=helloworld.Greeter;
}
```

`mandatory` keeps a new server out until its first check passes; [[health-failover-and-affinity]] covers the rest of the directive.

**In open source**, the same result comes from outside nginx:

- **A script that asks each server and rewrites the group.** It calls `Check` on every server, writes the group with `down` for each one that is not `SERVING`, tests and reloads; run every few seconds by a timer, it is an active check with a reload as its cost. The heart of it:

```console runnable
$ for p in 50051 50052; do if [ "$(lab-grpc-client --timeout 3 --health 127.0.0.1:$p 2>&1)" = SERVING ]; then echo "    server 127.0.0.1:$p;"; else echo "    server 127.0.0.1:$p down;"; fi; done
    server 127.0.0.1:50051 down;
    server 127.0.0.1:50052;
```

- **Service discovery that leaves unhealthy servers out.** A DNS server such as Consul's answers only with healthy instances, and `server greeters.service.consul resolve;` (1.27.3) follows it without a reload ([[upstreams-and-load-balancing]]).
- **The orchestrator's own probes.** Kubernetes and the cloud load balancers call each back end's health service directly and take sick ones out of the endpoints nginx is given.

A route to `/grpc.health.v1.Health/Check` through nginx, as in the first lesson, tells a monitor that nginx and some back end answer, and nothing about the others.

```console runnable
$ nlab well grpc1
grpc1: grpc.health.v1.Health/Check answers SERVING

$ sudo rm /etc/nginx/conf.d/grpc.conf /etc/nginx/grpc_errors.conf; sudo nginx -s reload
```

```mistakes
- **Alerting on the share of 5xx for a gRPC service.** Back end failures are 200s; alert on `gs`, from `$upstream_trailer_grpc_status` and `$sent_http_grpc_status`.
- **Expecting `grpc_intercept_errors` to catch gRPC errors.** It sees HTTP statuses of 300 and above; a gRPC error is an HTTP 200.
- **Leaving nginx's errors as HTML pages.** Clients make up a code and a useless message; map them with `error_page` to named locations that `return 204` with `grpc-status`.
- **`error_page` to a URI for a gRPC error.** It changes the method to GET; use a named location.
- **Adding `non_idempotent` for a whole gRPC server.** Every call is a POST, and a call that reached a server may have run.
- **`grpc_read_timeout` shorter than the clients' deadlines.** Calls are cut with `INTERNAL`, not a deadline error, once the server has sent its metadata.
- **Trusting a health check routed through nginx.** It answers for one random back end.
- **Expecting open-source nginx to act on `NOT_SERVING`.** It does not check; use a script, service discovery, or NGINX Plus's `health_check type=grpc`.
```

## Practice

```quiz
id: eh-two
question: "The Greeter fails a call with grpc-status 14. What do nginx's access log and its passive health check see?"
options:
  - "502, and a failure"
  - text: "200, and a success"
    correct: true
  - "14, and a failure"
  - "503, and a success"
explain: "gRPC errors come in the trailers of an HTTP 200; nginx's retries and max_fails only see connection errors, timeouts and HTTP statuses."
```

```quiz
id: eh-map
question: "nginx answers a gRPC call with its own 404 page, no grpc-status. What does the client report?"
options:
  - text: "UNIMPLEMENTED (12)"
    correct: true
  - "NOT_FOUND (5)"
  - "UNKNOWN (2)"
  - "UNAVAILABLE (14)"
explain: "The HTTP to gRPC mapping: 400 INTERNAL, 401 UNAUTHENTICATED, 403 PERMISSION_DENIED, 404 UNIMPLEMENTED, 429 and 502 to 504 UNAVAILABLE, anything else UNKNOWN."
```

```quiz
id: eh-204
question: "Why do the gRPC error locations end with `return 204;`? Choose all that apply."
options:
  - text: "A 204 has no body, so over HTTP/2 it is one header block, the shape of a Trailers-Only answer"
    correct: true
  - text: "add_header adds headers to a 204 without always"
    correct: true
  - "gRPC clients require HTTP status 204 for errors"
  - "nginx cannot add grpc-status to a 200"
explain: "The client reads grpc-status and grpc-message from that header block and ignores the 204."
```

```quiz
id: eh-intercept
question: "`grpc_intercept_errors on;` and `error_page 500 = @grpc_internal;`. The gRPC server fails a call with grpc-status 13. What does the client get?"
options:
  - "nginx's @grpc_internal answer"
  - text: "The server's own answer: an HTTP 200 with grpc-status 13 is not intercepted"
    correct: true
  - "A 500"
  - "UNKNOWN"
explain: "Interception sees HTTP statuses of 300 and above, such as a sidecar's or a non-gRPC server's 500."
```

```quiz
id: eh-retry
question: "Which gRPC calls can `grpc_next_upstream error timeout` send to another server? Choose all that apply."
options:
  - text: "One whose connection to the first server was refused"
    correct: true
  - text: "One whose connection to the first server timed out"
    correct: true
  - "One that the first server failed with grpc-status 14"
  - "One whose response had started and then stopped"
explain: "gRPC calls are POSTs: once sent they are not retried without non_idempotent, gRPC errors are 200s, and nothing is retried once the client has had part of an answer."
```

```quiz
id: eh-deadline
question: "A client's deadline is 30 s, the call takes 70 s, and the location has the default grpc_read_timeout. What decides the outcome?"
options:
  - text: "The client's deadline: it gives up at 30 s with DEADLINE_EXCEEDED"
    correct: true
  - "nginx's 60 s read timeout"
  - "nginx reads grpc-timeout and cuts the call at 30 s"
  - "Nothing; the call finishes"
explain: "nginx passes grpc-timeout on and keeps its own clocks; keep them above the deadlines."
```

```quiz
id: eh-cut
question: "The Greeter sends its metadata at once and the reply after 4 s; the location has `grpc_read_timeout 2s;`. What does the client get?"
options:
  - "DEADLINE_EXCEEDED"
  - "A 504, mapped to UNAVAILABLE"
  - text: "INTERNAL: nginx resets the stream, since the response had begun"
    correct: true
  - "The reply, late"
explain: "Once the headers have gone out nginx can only reset the stream, which gRPC reports as INTERNAL."
```

```quiz
id: eh-health
question: "`nlab sick grpc1` makes grpc1's health check answer NOT_SERVING. What does open-source nginx do with grpc1?"
options:
  - "Takes it out after max_fails checks"
  - text: "Nothing: it keeps sending calls, since it has no active checks and the calls still succeed"
    correct: true
  - "Marks it down until a reload"
  - "Sends it only health checks"
explain: "A script that marks it down, service discovery or NGINX Plus's health_check type=grpc acts on it."
```

```task
id: eh-errors
title: Answer nginx's errors in gRPC
goal: |
  The setup writes `/etc/nginx/conf.d/grpc.conf`: `api.example.test` on port 80 passes `helloworld.Greeter` calls to the group `greeters`, whose only Greeter is stopped, so every call gets nginx's 502 page, and other paths get its static 404. Change the server so that nginx answers in gRPC: its 502, 503 and 504 as `grpc-status` 14 with the message `unavailable`, and its 404 as 12 with the message `unimplemented`, each from a named location. Reload.
setup: |
  nlab grpc 1 > /dev/null
  nlab stop grpc1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/default.conf
  sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
  upstream greeters {
      server 127.0.0.1:50051;
  }

  server {
      listen 80 default_server;
      http2 on;
      server_name api.example.test;

      location /helloworld.Greeter/ {
          grpc_pass grpc://greeters;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`error_page 502 503 504 = @grpc_unavailable;` and `error_page 404 = @grpc_unimplemented;` in the server."
  - "`location @grpc_unavailable { add_header grpc-status 14; add_header grpc-message unavailable; return 204; }`, and the same for 12."
checks:
  - name: a call with no Greeter up gets UNAVAILABLE from nginx, with its message
    run: lab-grpc-client --timeout 5 api.example.test:80 Ada 2>&1
    expect: "status UNAVAILABLE (14): unavailable"
    within: 30
  - name: a path nginx does not route gets UNIMPLEMENTED, with its message
    run: lab-grpc-client --timeout 5 --health api.example.test:80 2>&1
    expect: "status UNIMPLEMENTED (12): unimplemented"
solution: |
  sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
  upstream greeters {
      server 127.0.0.1:50051;
  }

  server {
      listen 80 default_server;
      http2 on;
      server_name api.example.test;

      error_page 502 503 504 = @grpc_unavailable;
      error_page 404 = @grpc_unimplemented;

      location /helloworld.Greeter/ {
          grpc_pass grpc://greeters;
      }
      location @grpc_unavailable {
          add_header grpc-status 14;
          add_header grpc-message unavailable;
          return 204;
      }
      location @grpc_unimplemented {
          add_header grpc-status 12;
          add_header grpc-message unimplemented;
          return 204;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: eh-script
title: An active gRPC health check in open source
goal: |
  `grpc1`, `grpc2` and `grpc3` run on 127.0.0.1:50051 to 50053. The setup writes `/etc/nginx/conf.d/greeters.conf`, the group `greeters` (with `zone greeters 64k;`) of the three, and `/etc/nginx/conf.d/grpc.conf`, `api.example.test` on port 80 passing `helloworld.Greeter` calls to it. Write `~/lab/health.sh`, a script run as `sh ~/lab/health.sh`, that calls each Greeter's health check, writes `/etc/nginx/conf.d/greeters.conf` again with the same group, each server that does not answer `SERVING` marked `down`, then tests the configuration and reloads. Run it. The checks make grpc2 sick and well, run your script and watch the calls.
setup: |
  nlab grpc 3 > /dev/null
  nlab well grpc1 > /dev/null; nlab well grpc2 > /dev/null; nlab well grpc3 > /dev/null
  rm -f /home/learner/lab/health.sh
  mkdir -p /home/learner/lab
  sudo rm -f /etc/nginx/conf.d/default.conf
  sudo tee /etc/nginx/conf.d/greeters.conf > /dev/null <<'EOF'
  upstream greeters {
      zone greeters 64k;
      server 127.0.0.1:50051;
      server 127.0.0.1:50052;
      server 127.0.0.1:50053;
  }
  EOF
  sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
  server {
      listen 80 default_server;
      http2 on;
      server_name api.example.test;

      location /helloworld.Greeter/ {
          grpc_pass grpc://greeters;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`[ \"$(lab-grpc-client --timeout 3 --health 127.0.0.1:$p)\" = SERVING ]` for each port `p`."
  - "Write the block with `echo` lines into `sudo tee /etc/nginx/conf.d/greeters.conf > /dev/null`, then `sudo nginx -t -q && sudo nginx -s reload`."
  - "A heredoc typed in bash must not contain `!`: leave out a `#!/bin/sh` line, since the script is run with `sh`."
checks:
  - name: the script exists
    run: test -s /home/learner/lab/health.sh && echo present || echo "no ~/lab/health.sh"
    expect: present
  - name: with grpc2 sick, the script takes it out and calls go to grpc1 and grpc3 only
    run: |
      nlab sick grpc2 > /dev/null
      sh /home/learner/lab/health.sh > /dev/null 2>&1
      for j in 1 2 3 4 5 6; do lab-grpc-client --timeout 3 api.example.test:80 x 2>&1; done | sort -u
    expect: |
      Hello, x, from grpc1
      Hello, x, from grpc3
    within: 60
  - name: with grpc2 well again, the script brings it back
    run: |
      nlab well grpc2 > /dev/null
      sh /home/learner/lab/health.sh > /dev/null 2>&1
      for j in 1 2 3 4 5 6; do lab-grpc-client --timeout 3 api.example.test:80 x 2>&1; done | sort -u
    expect: |
      Hello, x, from grpc1
      Hello, x, from grpc2
      Hello, x, from grpc3
    within: 60
solution: |
  cat > ~/lab/health.sh <<'EOF'
  # writes the group greeters from each Greeter's own health check, then reloads nginx
  {
    echo "upstream greeters {"
    echo "    zone greeters 64k;"
    for p in 50051 50052 50053; do
      if [ "$(lab-grpc-client --timeout 3 --health 127.0.0.1:$p 2>&1)" = SERVING ]; then
        echo "    server 127.0.0.1:$p;"
      else
        echo "    server 127.0.0.1:$p down;"
      fi
    done
    echo "}"
  } | sudo tee /etc/nginx/conf.d/greeters.conf > /dev/null
  sudo nginx -t -q && sudo nginx -s reload
  EOF
  sh ~/lab/health.sh
```

## How others do it

Every proxy that carries gRPC needs the same four things: HTTP/2 to the back end, cleartext or TLS; trailers passed through; a balancing choice per call; and some idea of which servers are healthy. They differ most in the last, and in what they do beyond passing calls.

| | Cleartext to the back end | TLS to the back end | gRPC health checks | Beyond passing calls |
| --- | --- | --- | --- | --- |
| **nginx** | `grpc_pass grpc://` (1.13.10); `proxy_http_version 2` for plain HTTP/2 (1.29.4) | `grpcs://` with `grpc_ssl_verify`, `grpc_ssl_name` | NGINX Plus only: `health_check type=grpc`; open source: none built in | routing by method in locations, `error_page` answers in gRPC; no retries on gRPC status, no transcoding |
| **Apache httpd** | `ProxyPass "/app" "h2c://..."` (mod_proxy_http2, 2.4.19) | `h2://` | none | none gRPC-specific; the module is "experimental" |
| **HAProxy** | `server ... proto h2` | `ssl` on the server line, with `alpn h2` | the generic `check` | `ungrpc` converter reads fields of the protobuf messages |
| **Caddy** | `reverse_proxy h2c://...` (`transport http { versions h2c 2 }`) | `https://` upstreams, `tls_trust_pool`, `tls_server_name` | `health_uri` is HTTP only | automatic HTTPS in front |
| **Traefik** | a service server `url: h2c://backend:8080` | `https://` with a ServersTransport | `healthCheck` `mode: grpc` | discovery from Docker and Kubernetes |
| **Envoy** | a cluster that speaks HTTP/2 to its endpoints | a TLS transport socket on the cluster | `health_checks` with `grpc_health_check` | retries on gRPC status, `grpc_json_transcoder`, `grpc_web`, HTTP/1.1 bridges, per-call stats |
| **AWS ALB** | managed: a target group with protocol version gRPC, behind an HTTPS listener | targets over HTTP or HTTPS | a health check method `/package.service/method` with the gRPC codes that count as success | routes by package, service and method; all four kinds of streaming |

**Apache httpd.** [mod_proxy_http2](https://httpd.apache.org/docs/2.4/mod/mod_proxy_http2.html) adds two schemes to `ProxyPass`, `h2://` for HTTP/2 over TLS and `h2c://` for cleartext, as in `ProxyPass "/app" "h2c://app.example.com"`, and like `proxy_http_version 2` it "supports HTTP/2 only, it does not provide any downgrades to HTTP/1.1". It differs from nginx in one welcome way: "requests proxied to the same backend are sent over a single TCP connection whenever possible", where nginx opens one per call in flight. It provides no directives of its own and is marked "experimental. Its behaviors, directives, and defaults are subject to more change from release to release relative to other standard modules." There is no gRPC-aware error handling or health check.

**HAProxy.** The [gRPC tutorial](https://www.haproxy.com/documentation/haproxy-configuration-tutorials/protocol-support/grpc/) needs one word on each side, `proto h2`: `bind :3001 proto h2` in the `frontend` and `server s1 192.168.0.10:3000 check proto h2` in the `backend`, since "The proto parameter announces that the load balancer supports HTTP/2 (h2)", and for TLS to the servers, `ssl` on the server line. It "can act as a Layer 7 proxy for gRPC traffic because gRPC uses HTTP/2 as its transport protocol", so `balance roundrobin` spreads calls as nginx does, and it goes further into the messages: "Use the ungrpc converter function to extract information from a gRPC Protocol Buffers message", for routing or rate limiting on a field. Its health check in the tutorial is the plain `check`, which does not speak the gRPC health protocol.

**Caddy.** [`reverse_proxy`](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy) takes gRPC with a scheme: "Using h2c:// as the scheme will use the http transport with HTTP versions set to allow cleartext HTTP/2 connections", the same as `transport http { versions h2c 2 }`, whose valid values are "1.1, 2, h2c, 3". An `https://` upstream negotiates HTTP/2 by itself, with `tls_server_name` the counterpart of `grpc_ssl_name` and `tls_trust_pool` of `grpc_ssl_trusted_certificate`. Its active checks, `health_uri` with `health_status` (200 by default), are HTTP requests, not the gRPC protocol.

**Traefik.** It "supports gRPC applications without requiring specific configuration" ([exposing gRPC](https://doc.traefik.io/traefik/expose/overview/)): a service's server `url: h2c://backend:8080` "for unencrypted gRPC communication", or a standard `https://` URL, where "Traefik will use HTTP/2 over TLS". It is the only one of the open-source servers here with the gRPC health protocol built in: a [service](https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/)'s `healthCheck` with `mode: grpc` "will use the gRPC health check protocol to probe the server", and "Traefik will consider them healthy as long as they return SERVING to gRPC health check v1 requests."

**Envoy.** gRPC is Envoy's home ground ([gRPC](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/intro/arch_overview/other_protocols/grpc.rst)): it "uses HTTP/2 or above for request/response multiplexing", and since "gRPC makes use of trailers to convey request status", Envoy is built to carry them. It retries on gRPC status, which nginx cannot: `x-envoy-retry-grpc-on` with `cancelled`, `deadline-exceeded`, `internal`, `resource-exhausted` and `unavailable`, though only "for gRPC status codes in response headers", Trailers-Only answers, not trailers ([router filter](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/router_filter.rst)). Its health checks speak the protocol: a `GrpcHealthCheck`, "grpc.health.v1.Health-based", with a `service_name` and an `authority` that defaults to the cluster's name ([health check API](https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/config/core/v3/health_check.proto)). And it changes the protocol: the `grpc_json_transcoder` filter "allows a RESTful JSON API client to send requests to Envoy over HTTP and get proxied to a gRPC service", `grpc_web` lets browsers call gRPC services, and `grpc_http1_bridge` takes gRPC over HTTP/1.1.

**AWS Application Load Balancer (ALB).** A [target group](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-target-groups.html) with the protocol version gRPC, where "The only supported listener protocol is HTTPS". "The load balancer parses gRPC requests and routes the gRPC calls to the appropriate target groups based on the package, service, and method", "supports unary, client-side streaming, server-side streaming, and bi-directional streaming", and checks health by calling a method: "You must provide a custom health check method with the format /package.service/method" and "You must specify the gRPC status codes to use when checking for a successful response from a target." Its TLS to targets is not verified: "The load balancer does not validate these certificates."

When you would pick each for gRPC:

- **nginx**, when gRPC shares a front door with websites and HTTP APIs, and TLS termination, routing by method and balancing per call are the job; NGINX Plus or a script for gRPC health checks.
- **Apache httpd**, when Apache already fronts the site and one h2c service must sit beside it, and an experimental module is acceptable.
- **HAProxy**, when gRPC is one more backend of a load balancer you already run, and decisions on message fields with `ungrpc` are worth having.
- **Caddy**, when automatic HTTPS in front of an h2c service is the whole job.
- **Traefik**, when the services come from Docker or Kubernetes and need the gRPC health protocol without a commercial license.
- **Envoy**, when gRPC is the main traffic: retries on gRPC status, gRPC health checks, JSON transcoding and gRPC-Web, and statistics for every call.
- **AWS ALB**, in AWS, when a managed front door should route by method and check health with gRPC status codes, and verified TLS to the targets is not required.

```quiz
id: eh-others-health
question: "Which of these speak the gRPC health checking protocol to their back ends without a commercial license? Choose all that apply."
options:
  - text: "Traefik, with healthCheck mode grpc"
    correct: true
  - text: "Envoy, with grpc_health_check"
    correct: true
  - "Open-source nginx"
  - "Caddy's health_uri"
explain: "nginx needs NGINX Plus's health_check type=grpc; Caddy's active checks are HTTP; AWS ALB checks a method you name, as a managed service."
```

```quiz
id: eh-others-h2c
question: "Which line passes cleartext HTTP/2 to a back end in Apache httpd?"
options:
  - text: "`ProxyPass \"/app\" \"h2c://app.example.com\"`"
    correct: true
  - "`ProxyPass \"/app\" \"grpc://app.example.com\"`"
  - "`ProxyHTTP2 On`"
  - "`server app proto h2`"
explain: "mod_proxy_http2 adds the h2 and h2c schemes; proto h2 is HAProxy's."
```
