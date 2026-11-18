---
id: timeouts-draining-and-where-nginx-fits
title: "Timeouts, draining and where nginx fits"
summary: "A load balancer keeps idle connections to nginx and reuses them; if nginx closes one first, the next request on it fails, and ALB turns that into a 502. Reproduce the race with a small load balancer in Python, fix it by making nginx's keepalive_timeout outlast the load balancer's idle timeout (60 s on ALB, 600 s fixed on Google Cloud, where Google recommends 620 s), and see why keepalive_requests and keepalive_time never cause it. Then line up the response timeouts, take an instance out without dropping requests, choose where nginx sits among CDNs and cloud load balancers, weigh costs and lock-in, and compare how Apache httpd, HAProxy, Caddy, Traefik and Envoy get the real client address behind them."
minutes: 40
objectives:
  - "Explain why a back end whose keepalive timeout is shorter than the load balancer's idle timeout causes 502s, and reproduce it"
  - "Set keepalive_timeout for ALB, Google Cloud Load Balancing and Azure, and the upstream keepalive_timeout for a Node.js back end"
  - "Tell a close announced with Connection: close (keepalive_requests, keepalive_time) from a silent idle close"
  - "Order nginx's response timeouts inside the load balancer's, and drain an instance before nginx -s quit"
  - "Choose an architecture of CDN, cloud load balancer and nginx for a case, with costs and lock-in in view"
  - "Compare how nginx, Apache httpd, HAProxy, Caddy, Traefik and Envoy take the client address from a header and from the PROXY protocol"
sources:
  - title: "AWS: Edit attributes for your Application Load Balancer (connection idle timeout)"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-load-balancer-attributes.html
  - title: "AWS: Troubleshoot your Application Load Balancers (502, 504)"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-troubleshooting.html
  - title: "AWS: Edit target group attributes for your Application Load Balancer (deregistration delay)"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-target-group-attributes.html
  - title: "AWS: Network Load Balancers (connection idle timeout)"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/network/network-load-balancers.html
  - title: "Google Cloud: Request distribution and timeouts for external Application Load Balancers"
    url: https://cloud.google.com/load-balancing/docs/https/request-distribution
  - title: "Google Cloud: Backend services overview"
    url: https://cloud.google.com/load-balancing/docs/backend-service
  - title: "Microsoft: Application Gateway FAQ (keep-alive and idle timeouts)"
    url: https://learn.microsoft.com/en-us/azure/application-gateway/application-gateway-faq
  - title: "Microsoft: Load Balancer TCP Reset and idle timeout"
    url: https://learn.microsoft.com/en-us/azure/load-balancer/load-balancer-tcp-reset
  - title: "Node.js: server.keepAliveTimeout"
    url: https://nodejs.org/api/http.html#serverkeepalivetimeout
  - title: "nginx: keepalive_timeout, keepalive_requests, keepalive_time"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_timeout
  - title: "nginx: upstream keepalive_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive_timeout
  - title: "nginx: worker_shutdown_timeout"
    url: https://nginx.org/en/docs/ngx_core_module.html#worker_shutdown_timeout
  - title: "Apache httpd: mod_remoteip"
    url: https://httpd.apache.org/docs/2.4/mod/mod_remoteip.html
  - title: "HAProxy 3.2: Configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "Caddy: Global options (trusted_proxies, client_ip_headers)"
    url: https://caddyserver.com/docs/caddyfile/options
  - title: "Traefik: EntryPoints (forwardedHeaders, proxyProtocol)"
    url: https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/
  - title: "Envoy: HTTP header manipulation (X-Forwarded-For, xff_num_trusted_hops)"
    url: https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_conn_man/headers
  - title: "Envoy: Proxy Protocol listener filter"
    url: https://www.envoyproxy.io/docs/envoy/latest/configuration/listeners/listener_filters/proxy_protocol
resources:
  - title: "Envoy API: custom_header original IP detection"
    url: https://github.com/envoyproxy/envoy/blob/main/api/envoy/extensions/http/original_ip_detection/custom_header/v3/custom_header.proto
    kind: reference
    note: "The CustomHeaderConfig message: header_name, and rejecting a request when detection fails."
---

## Who closes the idle connection

A layer 7 load balancer does what nginx does with an `upstream` and `keepalive` ([[upstreams-and-load-balancing]]): it keeps idle connections to each target open and sends the next request down one of them, saving a TCP and maybe a TLS handshake. Two timers then watch the same idle connection: the load balancer's idle timeout and nginx's [`keepalive_timeout`](https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_timeout). Whichever fires first closes it.

If the load balancer closes first, nothing goes wrong: no request was on the way. If nginx closes first, its close and the load balancer's next request can cross on the wire. The request arrives at a socket nginx has closed, the kernel answers with a reset, and the load balancer has a request it cannot send back. AWS says what the ALB does then: "the load balancer sends an HTTP 502 Bad Gateway error to the client", and lists among the causes of a 502 that "The target closed the connection with a TCP RST or a TCP FIN while the load balancer had an outstanding request to the target. Check whether the keep-alive duration of the target is shorter than the idle timeout value of the load balancer." Its advice: "configure the idle timeout of your application to be larger than the idle timeout configured for the load balancer".

The race needs the two events to meet within a few milliseconds, so it shows as a trickle of 502s that no single request reproduces. To see it at once, the lab uses a deliberately naive load balancer, `~/lab/lb.py`: it keeps one connection to nginx, reuses it while it has been idle for less than its own idle timeout, and never checks whether nginx has closed it in the meantime. A real load balancer notices most closes before reusing a connection; this one notices none, so it loses every race a real one loses only sometimes.

```sh runnable
mkdir -p ~/lab
cat > ~/lab/lb.py <<'EOF'
import socket
import sys
import time

IDLE = float(sys.argv[1])
GAPS = [float(g) for g in sys.argv[2:]]
REQUEST = b"GET / HTTP/1.1\r\nHost: api.example.test\r\n\r\n"


def send(conn):
    conn.sendall(REQUEST)
    data = b""
    while b"\r\n\r\n" not in data:
        chunk = conn.recv(4096)
        if not chunk:
            raise ConnectionError
        data += chunk
    head, _, body = data.partition(b"\r\n\r\n")
    lines = head.decode().split("\r\n")
    status = lines[0].split(" ")[1]
    fields = {}
    for line in lines[1:]:
        name, _, value = line.partition(":")
        fields[name.strip().lower()] = value.strip()
    length = int(fields.get("content-length", "0"))
    while len(body) < length:
        chunk = conn.recv(4096)
        if not chunk:
            break
        body += chunk
    return status, fields.get("connection", "").lower() == "close"


conn = None
last = 0.0
for n, gap in enumerate([0.0] + GAPS, 1):
    time.sleep(gap)
    how = "reused"
    if conn is None or time.monotonic() - last > IDLE:
        if conn:
            conn.close()
        conn = socket.create_connection(("127.0.0.1", 80), timeout=5)
        how = "new"
    try:
        status, close = send(conn)
        note = ", Connection: close" if close else ""
        print(f"request {n}: {how}, {status}{note}")
        if close:
            conn.close()
            conn = None
    except OSError:
        print(f"request {n}: {how}, 502 (the back end had closed it)")
        conn.close()
        conn = None
    last = time.monotonic()
EOF
```

- **`python3 ~/lab/lb.py IDLE GAP...`**: the first argument is the load balancer's idle timeout in seconds; each further one is a pause before the next request. The first request goes at once.
- **`how`** is `new` when it opened a connection for the request and `reused` when it sent it on the pooled one.
- **`send`** writes the request, reads the headers up to the blank line and the body by `Content-Length`, and returns the status and whether the response said `Connection: close`. A response that says so makes it drop the connection, as real load balancers do.
- **`except OSError`**: an end of file or a reset where a response should be is what an ALB turns into a 502, so the script prints `502`.

nginx's side is a server whose idle keepalive connections close after 3 seconds:

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;
    keepalive_timeout 3s;
    default_type text/plain;

    location / {
        return 200 "ok\n";
    }
}
EOF
```

`keepalive_timeout 3s;` in the server overrides the stock `keepalive_timeout 65;` from `nginx.conf` for this server only; the directive works in `http`, `server` and `location`. The load balancer's idle timeout is 6 seconds, so between 3 and 6 seconds of quiet, the load balancer believes in a connection that nginx has closed:

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -qx ok || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; python3 ~/lab/lb.py 6 1 4
request 1: new, 200
request 2: reused, 200
request 3: reused, 502 (the back end had closed it)
```
<!-- capture: new 200, reused 200, then reused 502 -->

- **Request 2**, one second later: the connection was idle for 1 second, below both timeouts, and is reused.
- **Request 3**, four seconds later: nginx closed the connection at 3 seconds; the load balancer, at 4 of its 6, sent the request down it and got nothing back.

Now make nginx's timeout the longer one:

```console runnable
$ sudo sed -i 's/keepalive_timeout 3s;/keepalive_timeout 10s;/' /etc/nginx/conf.d/api.conf; sudo nginx -t -q && sudo nginx -s reload; i=0; until python3 ~/lab/lb.py 6 4 | grep -q 'request 2: reused, 200' || [ $i -ge 10 ]; do i=$((i+1)); done; python3 ~/lab/lb.py 6 1 4
request 1: new, 200
request 2: reused, 200
request 3: reused, 200
```
<!-- capture: all three 200, the last two reused -->

The loop retries the 4-second test until the new workers answer, at most ten times; a test right after a reload may still reach an old worker. With nginx at 10 seconds, every connection the load balancer considers alive is alive.

### Closes that announce themselves

nginx also closes keepalive connections for two other reasons, and neither causes the race:

| Directive | Default | Closes the connection |
| --- | --- | --- |
| `keepalive_requests number;` | `1000` | after this many requests on it |
| `keepalive_time time;` (1.19.10) | `1h` | once it has existed this long, at the end of the next request |
| `keepalive_timeout timeout [header_timeout];` | `75s` built in; `65` in the stock `nginx.conf` | after this long idle |

For the first two, nginx decides before it answers, and the response carries `Connection: close`. The load balancer reads it and never reuses that connection. Only the idle close happens between requests, with nothing to announce it:

```console runnable
$ sudo sed -i 's/keepalive_timeout 10s;/keepalive_timeout 10s;\n    keepalive_requests 2;/' /etc/nginx/conf.d/api.conf; sudo nginx -t -q && sudo nginx -s reload; i=0; until python3 ~/lab/lb.py 6 0 | grep -q 'Connection: close' || [ $i -ge 10 ]; do i=$((i+1)); done; python3 ~/lab/lb.py 6 1 1
request 1: new, 200
request 2: reused, 200, Connection: close
request 3: new, 200
```
<!-- capture: the second response says Connection: close and the third request opens a new connection -->

### The numbers per provider

| In front of nginx | Its idle timeout on connections to nginx | What nginx needs |
| --- | --- | --- |
| **AWS ALB** | 60 seconds by default, settable from 1 to 4000 | `keepalive_timeout` above it. The stock 65 seconds is just above the default; raise both together. |
| **Google Cloud Load Balancing** (external Application Load Balancer) | "fixed at 10 minutes (600 seconds) and cannot be changed" | Above 600 seconds: Google's table recommends `keepalive_timeout 620s;` for nginx (and `KeepAliveTimeout 620` for Apache). |
| **Azure Application Gateway** | Not given for the back end: its FAQ answers that it "reuses the existing TCP connections with a backend server" and, elsewhere, that it "doesn't use Keepalive for backend connections". Its 120-second keep-alive and 4-minute TCP idle timeout are on the client side. | Keep nginx's long; if it does reuse connections, a longer nginx timeout is what prevents the race. |
| **AWS NLB** | 350 seconds for TCP flows (60 to 6000); after that, "the client receives a TCP RST packet" | Layer 4: no pool of its own; the client's connection passes through. nginx closing idle clients first, at 65 seconds, is clean. |
| **Azure Load Balancer** | 4 minutes by default (4 to 100); "Load Balancer's default behavior is to silently drop flows" | Turn on its TCP reset so both ends learn about the drop, or keep long-lived connections busy with keepalives. |

The same rule holds one hop further in, where nginx is the load balancer. Node.js closes idle connections after `server.keepAliveTimeout`, "Default: 5000 (5 seconds)", plus a one-second `keepAliveTimeoutBuffer` in recent versions, while nginx's upstream [`keepalive_timeout`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive_timeout) (1.15.3, in `upstream`) keeps them for 60 seconds. Set the upstream one below the application's, `keepalive_timeout 4s;` in the `upstream` block, or raise the application's.

### The response timeouts

The idle timeout also limits how long a request may wait for its answer. An ALB answers 504 when "the target did not respond before the idle timeout period elapsed". Google's backend service timeout, 30 seconds by default, is "the maximum amount of time that the load balancer waits for your backend to process an HTTP request and return the corresponding HTTP response", the body included. nginx waits for the application with `proxy_read_timeout`, 60 seconds by default ([[buffering-timeouts-and-errors]]).

Order them from the inside out: the application's own limits, then nginx's `proxy_read_timeout`, then the load balancer's. When nginx gives up first, it answers its own 504 and logs which upstream was slow. When the load balancer gives up first, it answers the visitor itself and closes its connection to nginx; nginx then logs a 499 (client closed the request) with no upstream error, which is far harder to read. Behind Google's default, 60 seconds in nginx is already twice the load balancer's limit.

## Taking an instance out

Replacing or scaling in an instance behind a load balancer is two separate goodbyes: the load balancer must stop sending new requests, and nginx must finish the ones it has. In that order:

1. **Deregister the instance**, or make its health check fail so the load balancer takes it out (the drain file of [[reloads-and-upgrades]] makes `/healthz` answer 503). An ALB then puts the target in the `draining` state and "waits 300 seconds before completing the deregistration process", the deregistration delay, so that in-flight requests can finish; it completes early when the target has "no in-flight requests and no active connections".
2. **Wait** for the drain: the deregistration delay, or until the access log goes quiet. AWS warns about stopping early: "If a deregistering target terminates the connection before the deregistration delay elapses, the client receives a 500-level error response."
3. **`nginx -s quit`**: workers stop accepting, finish the requests they hold, and close idle keepalive connections. [`worker_shutdown_timeout`](https://nginx.org/en/docs/ngx_core_module.html#worker_shutdown_timeout) (1.11.11, in the main context) bounds how long a worker may take, for long downloads and WebSockets.

Stopping nginx first, as an orchestrator does when it signals everything at once, is a common cause of "502 during deploy" reports. On Kubernetes ([[nginx-and-kubernetes]]), a `preStop` hook that sleeps a few seconds before nginx gets its stop signal gives the load balancer time to stop sending first. Azure Application Gateway and Google's backend services have the same concept, connection draining, with their own timeouts.

## Where nginx fits

With managed services at the edge and in front of the instances, nginx can sit in several places, or none. Common shapes:

| Shape | nginx does | Pick it when |
| --- | --- | --- |
| CDN, then nginx, then the application | Origin: TLS to the CDN, caching for the CDN's misses, routing, compression, static files, the origin lock | One or a few servers, global visitors; the classic setup this module used. |
| CDN or none, then a cloud layer 7 load balancer, then nginx on each instance, then the application | Per instance: static files, `auth_request`, per-key rate limits, buffering, the application's timeouts | Several instances in one cloud; the load balancer handles TLS certificates, zones and scaling. |
| A cloud layer 7 load balancer, then the application, no nginx | Nothing | The load balancer's routing is enough and the application serves its own static files; one hop and one configuration fewer. |
| A layer 4 load balancer (NLB, Azure Load Balancer, a passthrough Network Load Balancer), then nginx | Everything, TLS included: client certificates, your own TLS policy, HTTP/2 and HTTP/3, non-HTTP protocols in `stream` | You need control of TLS, fixed addresses per zone, or protocols a layer 7 balancer does not carry. |
| A cloud load balancer, then an ingress controller, then pods | nginx or another proxy as the ingress | Kubernetes ([[nginx-and-kubernetes]]). |
| A tunnel (`cloudflared`), then nginx on 127.0.0.1 | Origin with no inbound port | A small site, a home lab, or an origin that must not be reachable at all. |

**Costs and lock-in.** Managed load balancers and CDNs are billed by the hour and by the traffic and requests they handle, and a CDN usually also changes what you pay for traffic leaving your servers, so the cheaper shape depends on your volumes, not on a list price; work it out with the provider's calculator before choosing. The configuration is where lock-in hides: ALB listener rules, CloudFront cache behaviors, Front Door rule sets and Cloudflare rules do the same jobs in incompatible forms, and edge code (Cloudflare Workers, Fastly Compute, CloudFront Functions) runs only where it was written. Infrastructure-as-code tools record the configuration but do not translate it. What stays in nginx stays portable; what moves to the provider is faster to start with and costs a rewrite to leave. [[choosing-a-web-server-or-proxy]] weighs these choices across the whole course.

```mistakes
- **nginx's `keepalive_timeout` below the load balancer's idle timeout.** Steady 502s that no single request reproduces. Keep nginx's longer: above 60 s for an ALB at its default, above 600 s for Google Cloud.
- **Raising the ALB's idle timeout for long uploads and forgetting nginx's.** The order flips and the 502s start.
- **nginx's upstream `keepalive_timeout` above the application's.** The same race one hop in; Node.js closes after 5 seconds.
- **`proxy_read_timeout` longer than the load balancer's limit.** The load balancer answers 504 and nginx logs 499; Google's default limit is 30 seconds.
- **Stopping nginx before the load balancer has drained the instance.** In-flight requests get 5xx. Deregister, wait, then `nginx -s quit`.
```

## How others do it

How each server takes the visitor's address behind a CDN or a load balancer, from a header and from the PROXY protocol:

| Server | From a header, trusted by address | From the PROXY protocol | Pick it when |
| --- | --- | --- | --- |
| **nginx** | realip: `set_real_ip_from`, `real_ip_header CF-Connecting-IP` (any header), `real_ip_recursive on` | `listen ... proxy_protocol` (v1 and v2) with `real_ip_header proxy_protocol`; `proxy_protocol v2` to send it from `stream` (1.31.4) | You want one server for TLS, caching, static files and proxying, configured in files. |
| **Apache httpd** | [mod_remoteip](https://httpd.apache.org/docs/2.4/mod/mod_remoteip.html): `RemoteIPHeader CF-Connecting-IP` with `RemoteIPTrustedProxy` or `RemoteIPInternalProxy` (and their `List` forms for a range file) | `RemoteIPProxyProtocol On` (2.4.31 and later) | The application needs `.htaccess` or an Apache module ([[apache-httpd-compared]]). |
| **HAProxy** | `http-request set-src hdr(CF-Connecting-IP)` under an ACL on the source, and `option forwardfor` to pass it on | `accept-proxy` on a `bind` line (v1 and v2), or `tcp-request connection expect-proxy layer4` under an ACL | Load balancing with a runtime API, stick tables and detailed health checks ([[haproxy-compared]]). |
| **Caddy** | Global `servers` option `trusted_proxies static RANGES` with `client_ip_headers CF-Connecting-IP`, and `trusted_proxies_strict` (2.8), which Caddy recommends behind Cloudflare, ALB or CloudFront | The `proxy_protocol` listener wrapper, standard since 2.7.0, with `allow` ranges | Automatic HTTPS with little configuration ([[caddy-compared]]). |
| **Traefik** | `entryPoints.NAME.forwardedHeaders.trustedIPs` for `X-Forwarded-For` (or `insecure`) | `entryPoints.NAME.proxyProtocol.trustedIPs` (v1 and v2) | Routes discovered from Docker or Kubernetes labels ([[traefik-compared]]). |
| **Envoy** | `use_remote_address` with `xff_num_trusted_hops`, or an original IP detection extension: `custom_header` with `header_name` for a CDN's header, or `xff` with trusted CIDRs | The `envoy.filters.listener.proxy_protocol` listener filter | A service mesh or an xDS control plane ([[envoy-compared]]). |

And the managed services of this module, with what they send and when they earn their place:

| Service | Sends the visitor as | Pick it when |
| --- | --- | --- |
| **Cloudflare**, on Pingora and FL2 | `CF-Connecting-IP`, `X-Forwarded-For` | A global CDN with security in front of any origin, with a free tier and Tunnel for origins without a public address. |
| **Fastly** (VCL, Compute) | `Fastly-Client-IP` (overwrite it in VCL); `X-Forwarded-For` only on HTTPS requests | Programmable caching at the edge with instant purges. |
| **Akamai** | `True-Client-IP` when enabled, `X-Forwarded-For` | Large enterprises that want Site Shield and a long-established network. |
| **AWS CloudFront** | `X-Forwarded-For`, `CloudFront-Viewer-Address` on request | Origins in AWS: S3, ALB, VPC origins, the managed prefix list. |
| **ALB** | `X-Forwarded-For` (append, preserve or remove) | Layer 7 routing to instances, containers or Lambda in AWS, with ACM certificates and AWS WAF. |
| **NLB** | The client's own address, or PROXY protocol v2 | TCP, UDP or TLS in AWS, fixed addresses, or TLS that nginx must terminate itself. |
| **Google Cloud Load Balancing** | `X-Forwarded-For` ending in the client and the load balancer's address; `PROXY_V1` on the proxy Network Load Balancer | Global layer 7 load balancing on Google Front Ends and Envoy, with Cloud CDN as a switch on it. |
| **Azure Front Door** | `X-Azure-SocketIP`, `X-Azure-ClientIP`, `X-Forwarded-For`; `X-Azure-FDID` to check | A global CDN and layer 7 entry point for Azure, with Private Link to origins on Premium. |
| **Azure Application Gateway** | `X-Forwarded-For` as `IP:port` | Regional layer 7 load balancing with the Azure WAF inside a virtual network. |

## Practice

```quiz
id: tw-race
question: "Why does an ALB answer 502 when nginx's keepalive_timeout is shorter than the ALB's idle timeout?"
options:
  - "Because nginx refuses requests from load balancers"
  - text: "Because nginx can close an idle connection just as the ALB sends a request down it, and the ALB gets a reset or end of file instead of a response"
    correct: true
  - "Because the ALB never reuses connections"
  - "Because nginx sends Connection: close on every response"
explain: "AWS: check whether the keep-alive duration of the target is shorter than the idle timeout of the load balancer."
```

```quiz
id: tw-google
question: "What keepalive_timeout does Google recommend for nginx behind its external Application Load Balancer?"
options:
  - "65s, the stock value"
  - "75s, nginx's default"
  - text: "620s, above the load balancer's fixed 600-second backend keepalive"
    correct: true
  - "30s, the backend service timeout"
explain: "The load balancer's backend keepalive is fixed at 600 seconds, so the back end must keep connections longer."
```

```quiz
id: tw-announce
question: "Why do keepalive_requests and keepalive_time not cause the 502 race?"
options:
  - "Because they only apply to HTTP/2"
  - text: "Because nginx decides before answering and sends Connection: close, so the load balancer does not reuse the connection"
    correct: true
  - "Because they are disabled by default"
  - "Because the load balancer resets them"
explain: "Only the idle close happens between requests with nothing to announce it."
```

```quiz
id: tw-node
question: "nginx proxies to a Node.js application with an upstream keepalive pool. Which setting avoids the same race one hop in?"
options:
  - "`keepalive_timeout 620s;` in the server"
  - text: "`keepalive_timeout 4s;` in the upstream block, below Node's 5-second keepAliveTimeout"
    correct: true
  - "`proxy_read_timeout 4s;`"
  - "`keepalive_requests 1;` in the server"
explain: "Here nginx is the load balancer, so its idle timeout must be the shorter one."
```

```quiz
id: tw-read
question: "Behind Google's external Application Load Balancer with its default 30-second backend service timeout, a request takes 45 seconds in the application. nginx has the default proxy_read_timeout. What happens?"
options:
  - "nginx answers 504 at 60 seconds"
  - text: "The load balancer gives up at 30 seconds and answers the visitor itself; nginx logs a 499"
    correct: true
  - "The request succeeds at 45 seconds"
  - "nginx retries the request"
explain: "Keep nginx's timeouts inside the load balancer's, or raise the backend service timeout."
```

```quiz
id: tw-drain
question: "In which order do you take an instance out from behind an ALB?"
options:
  - "nginx -s quit, then deregister"
  - text: "Deregister (or fail readiness), wait for the drain, then nginx -s quit"
    correct: true
  - "nginx -s stop, then wait 300 seconds"
  - "Deregister and stop nginx at the same moment"
explain: "A target that closes before the deregistration delay ends gives clients 500-level errors."
```

```quiz
id: tw-header
question: "Which server reads the client address from the PROXY protocol with `RemoteIPProxyProtocol On`?"
options:
  - "HAProxy"
  - text: "Apache httpd with mod_remoteip, 2.4.31 and later"
    correct: true
  - "Caddy"
  - "Envoy"
explain: "HAProxy uses accept-proxy, Caddy a listener wrapper, Envoy a listener filter."
```

```task
id: lb-keepalive
title: Outlast the load balancer's idle timeout
goal: |
  The setup writes `~/lab/lb.py`, the naive load balancer of this lesson, and `/etc/nginx/conf.d/api.conf`, a server for `api.example.test` on port 80 with `keepalive_timeout 3s;`. The load balancer keeps idle connections for 6 seconds, so `python3 ~/lab/lb.py 6 4` gets a 502 on its second request. Change nginx so that this second request reuses the connection and gets 200, without turning keepalive off. Reload.
setup: |
  mkdir -p /home/learner/lab
  cat > /home/learner/lab/lb.py <<'EOF'
  import socket
  import sys
  import time

  IDLE = float(sys.argv[1])
  GAPS = [float(g) for g in sys.argv[2:]]
  REQUEST = b"GET / HTTP/1.1\r\nHost: api.example.test\r\n\r\n"


  def send(conn):
      conn.sendall(REQUEST)
      data = b""
      while b"\r\n\r\n" not in data:
          chunk = conn.recv(4096)
          if not chunk:
              raise ConnectionError
          data += chunk
      head, _, body = data.partition(b"\r\n\r\n")
      lines = head.decode().split("\r\n")
      status = lines[0].split(" ")[1]
      fields = {}
      for line in lines[1:]:
          name, _, value = line.partition(":")
          fields[name.strip().lower()] = value.strip()
      length = int(fields.get("content-length", "0"))
      while len(body) < length:
          chunk = conn.recv(4096)
          if not chunk:
              break
          body += chunk
      return status, fields.get("connection", "").lower() == "close"


  conn = None
  last = 0.0
  for n, gap in enumerate([0.0] + GAPS, 1):
      time.sleep(gap)
      how = "reused"
      if conn is None or time.monotonic() - last > IDLE:
          if conn:
              conn.close()
          conn = socket.create_connection(("127.0.0.1", 80), timeout=5)
          how = "new"
      try:
          status, close = send(conn)
          note = ", Connection: close" if close else ""
          print(f"request {n}: {how}, {status}{note}")
          if close:
              conn.close()
              conn = None
      except OSError:
          print(f"request {n}: {how}, 502 (the back end had closed it)")
          conn.close()
          conn = None
      last = time.monotonic()
  EOF
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      keepalive_timeout 3s;
      default_type text/plain;

      location / {
          return 200 "ok\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "nginx's idle timeout must be longer than the load balancer's 6 seconds."
  - "`keepalive_timeout 0;` turns keepalive off: every response then says `Connection: close` and the second request is `new`."
checks:
  - name: the second request reuses the connection and gets 200
    run: |
      python3 /home/learner/lab/lb.py 6 4 2>&1 | tail -n 1
    expect: "request 2: reused, 200"
    within: 60
  - name: the server still answers
    run: |
      curl -sS -m 10 http://api.example.test/ 2>&1
    expect: "ok"
solution: |
  sudo sed -i 's/keepalive_timeout 3s;/keepalive_timeout 10s;/' /etc/nginx/conf.d/api.conf
  sudo nginx -t && sudo nginx -s reload
```
