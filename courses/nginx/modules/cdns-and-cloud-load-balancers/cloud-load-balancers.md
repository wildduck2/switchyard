---
id: cloud-load-balancers
title: "Cloud load balancers"
summary: "AWS, Google Cloud and Azure each sell a layer 7 load balancer that ends TLS and routes HTTP (ALB, the external Application Load Balancer on Google Front Ends, Application Gateway) and a layer 4 one that passes connections through (NLB, the passthrough and proxy Network Load Balancers, Azure Load Balancer). See what each takes off nginx and what stays, give their health checks two endpoints, one that answers from nginx alone and one that asks the application, and accept the PROXY protocol the way an NLB sends it: version 2, trusted only from the load balancer's addresses, a plain request refused, and a health check whose LOCAL header carries no client at all."
minutes: 40
objectives:
  - "Compare ALB, NLB, Google Cloud Load Balancing, Azure Application Gateway and Azure Load Balancer by layer, TLS, client address and health checks"
  - "Say what a cloud load balancer takes off nginx and what stays with it"
  - "Write a /healthz that answers from nginx alone and a /readyz that asks the application with short timeouts, and know the defaults of an ALB health check"
  - "Accept the PROXY protocol on a second listener, trust it only from the load balancer's addresses, and send version 2 from a stream server as an NLB does"
  - "Explain why a plain request on a PROXY listener fails, and why an NLB health check's LOCAL header leaves the address alone"
sources:
  - title: "AWS: What is an Application Load Balancer?"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/introduction.html
  - title: "AWS: Health checks for Application Load Balancer target groups"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/target-group-health-checks.html
  - title: "AWS: What is a Network Load Balancer?"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/network/introduction.html
  - title: "AWS: Edit target group attributes for your Network Load Balancer (proxy protocol)"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/network/edit-target-group-attributes.html
  - title: "AWS: Health checks for Network Load Balancer target groups"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/network/target-group-health-checks.html
  - title: "Google Cloud: Cloud Load Balancing overview"
    url: https://cloud.google.com/load-balancing/docs/load-balancing-overview
  - title: "Google Cloud: External Application Load Balancer overview"
    url: https://cloud.google.com/load-balancing/docs/https
  - title: "Google Cloud: External proxy Network Load Balancer overview (PROXY protocol)"
    url: https://cloud.google.com/load-balancing/docs/tcp
  - title: "Google Cloud: Health checks overview"
    url: https://cloud.google.com/load-balancing/docs/health-check-concepts
  - title: "Microsoft: What is Azure Application Gateway?"
    url: https://learn.microsoft.com/en-us/azure/application-gateway/overview
  - title: "Microsoft: How Application Gateway works"
    url: https://learn.microsoft.com/en-us/azure/application-gateway/how-application-gateway-works
  - title: "Microsoft: What is Azure Load Balancer?"
    url: https://learn.microsoft.com/en-us/azure/load-balancer/load-balancer-overview
  - title: "nginx: listen (proxy_protocol)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#listen
  - title: "nginx: Accepting the PROXY protocol"
    url: https://docs.nginx.com/nginx/admin-guide/load-balancer/using-proxy-protocol/
  - title: "nginx: proxy_protocol in stream"
    url: https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html#proxy_protocol
  - title: "nginx source: ngx_proxy_protocol.c"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_proxy_protocol.c
  - title: "curl: --haproxy-clientip"
    url: https://curl.se/docs/manpage.html#--haproxy-clientip
---

## Two kinds, from three clouds

A cloud load balancer is the provider's managed proxy in front of your instances: you never see its machines, it scales by itself, and it moves traffic away from instances its health checks fail. Every cloud sells two kinds, and the difference decides what nginx behind it still does.

| | Layer 7 (HTTP) | Layer 4 (TCP, UDP) |
| --- | --- | --- |
| **AWS** | **Application Load Balancer (ALB)**: HTTP and HTTPS listeners with certificates from AWS Certificate Manager, routing rules on host, path and other conditions, AWS WAF, authentication of your application's users, Lambda functions as targets. | **Network Load Balancer (NLB)**: TCP, UDP, TLS and QUIC; "millions of requests per second", a static address per zone; the client address kept, or sent in PROXY protocol version 2. |
| **Google Cloud Load Balancing** | **External Application Load Balancer**: the global one is "implemented as a managed service on Google Front Ends (GFEs)" and "uses the open-source Envoy proxy" for advanced traffic management; the regional one runs on Envoy proxies in a proxy-only subnet of your network. Cloud CDN is a switch on it. | **Proxy Network Load Balancer**: ends TCP on GFEs or Envoy; "does not preserve the original client IP address and port" unless you set its PROXY header to `PROXY_V1`. **Passthrough Network Load Balancer**: Maglev forwards packets, so the back end sees the client's own address. |
| **Azure** | **Application Gateway** (v2): TLS termination, routing on host and path, autoscaling, the Azure WAF, connection draining; it adds `X-Forwarded-For` as `IP:port`, `X-Forwarded-Proto`, `X-Forwarded-Port`, `X-Original-Host`. | **Azure Load Balancer**: "operates at layer 4", "pass-through load balancing for ultralow latency"; back ends see the client's address. |

What a layer 7 load balancer takes off nginx, when nginx sits behind it:

- **TLS for visitors**, with certificates the cloud issues and renews ([[certificates-and-acme]] becomes optional). The load balancer may connect to nginx over HTTP or over TLS with a certificate it does not validate strictly.
- **Spreading load across instances and zones**, and taking failed instances out by health check. nginx's own `upstream` balancing ([[upstreams-and-load-balancing]]) is then for what runs behind nginx, not for nginx itself.
- **Host and path routing to separate services**, a WAF, and DDoS absorption at the provider's scale.
- **Scaling**: new instances register in the target group, old ones drain.

What stays with nginx: static files and caching, compression, rewrites and redirects, per-location headers, `auth_request`, rate limits keyed by user or API key, retries and timeouts toward the application, buffering slow clients, and a per-request access log with the application's timings. Behind a layer 4 load balancer, nginx keeps everything, TLS included: the load balancer only spreads connections.

## Health endpoints

Every one of them probes your instances. The ALB's defaults, from its health check page:

| Setting | ALB default |
| --- | --- |
| Path | `/` |
| Interval | 30 seconds |
| Timeout | 5 seconds |
| Healthy threshold | 5 successes in a row |
| Unhealthy threshold | 2 failures in a row |
| Success codes | `200` (a range from 200 to 499 can be set) |

The default path `/` is the first thing to change: it may be a heavy page, a redirect, or behind a login, and it says nothing precise. Give the load balancer endpoints of its own, two of them, because there are two questions:

- **Is nginx up?** A location that answers from nginx alone, `/healthz`. It fails only when nginx is down or unreachable.
- **Can this instance serve?** A location that asks the application, `/readyz`. It fails when the application on this instance is sick, so the load balancer stops sending traffic here.

The lab's application is labapp, whose `/health` answers 200 or 503 (`nlab sick appK` and `nlab well appK` switch it):

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
upstream api_app {
    server 127.0.0.1:8081;
}

server {
    listen 80;
    server_name api.example.test;
    default_type text/plain;

    location = /healthz {
        access_log off;
        return 200 "ok\n";
    }

    location = /readyz {
        access_log off;
        proxy_pass http://api_app/health;
        proxy_connect_timeout 1s;
        proxy_read_timeout    2s;
    }

    location / {
        proxy_pass http://api_app;
        proxy_set_header Host $host;
    }
}
EOF
```

- **`location = /healthz`**: an exact match, checked before any prefix, so no other rule can catch it. `return 200 "ok\n";` involves nothing but nginx.
- **`access_log off;`**: a probe every few seconds from every load balancer node fills the access log with lines nobody reads. Turn it off for these two, and watch the load balancer's own metrics instead.
- **`proxy_pass http://api_app/health;`** sends `/readyz` to the application's `/health`: the URI in `proxy_pass` replaces the whole matched URI of an exact location.
- **`proxy_connect_timeout 1s; proxy_read_timeout 2s;`**: the answer must come well inside the load balancer's timeout (5 seconds on an ALB), or the probe times out before nginx gives up and the failure shows as a timeout rather than a status.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 http://api.example.test/healthz 2>/dev/null | grep -q ok || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /healthz /readyz; do curl -sS -m 10 -w " %{http_code}\n" http://api.example.test$p; done; nlab sick app1; curl -sS -m 10 -w " %{http_code}\n" http://api.example.test/readyz; nlab kill app1; curl -sS -m 10 -o /dev/null -w "readyz with app1 stopped: %{http_code}\n" http://api.example.test/readyz; curl -sS -m 10 -w " %{http_code}\n" http://api.example.test/healthz; nlab revive app1; nlab well app1
ok
 200
{"app": "app1", "health": "ok"} 200
app1: /health answers 503
{"app": "app1", "health": "sick"} 503
app1 stopped
readyz with app1 stopped: 502
ok
 200
app1 on http://127.0.0.1:8081
app1: /health answers 200
```
<!-- capture: the nlab lines (kill and revive wording), the 503 when sick, 502 when stopped, healthz 200 throughout -->

- **Healthy**: both answer 200; `/readyz` passes labapp's body through.
- **`nlab sick app1`**: the application says it cannot serve, `/readyz` passes the 503 on, and a load balancer would take this instance out after its unhealthy threshold. `/healthz` is unaffected.
- **`nlab kill app1`**: nothing listens on 8081, nginx cannot connect and answers 502. Any status outside the success codes is a failure, so this is also out.

Which one should the load balancer use? `/readyz`, for traffic: an instance whose application is down should get no requests. `/healthz` is for something that restarts nginx when it hangs, such as a container orchestrator's liveness probe ([[nginx-and-kubernetes]]). Two warnings about the readiness check:

- **Check this instance, not shared dependencies.** If `/readyz` also checks the database, a database outage fails every instance at once. An ALB then fails open: "If a target group contains only unhealthy registered targets, the load balancer routes requests to all those targets", so the check removed nothing and cost you a bad signal.
- **Let the probes through your own locks.** The load balancer's health checker sends no CDN header and no secret, and comes from the load balancer's addresses, not the CDN's. A server-level origin lock from the previous lesson refuses it, the load balancer marks every instance unhealthy, and the site goes down although every part works. Put the health locations in a server the lock does not cover, or let the load balancer's own addresses pass the `geo`.

## The PROXY protocol behind a Network Load Balancer

A layer 4 load balancer does not read HTTP, so it cannot add `X-Forwarded-For`. Either it keeps the client's address on the packets (the passthrough kinds, and NLB's client IP preservation), or it says who the client is in a PROXY protocol header before the first byte of data ([[stream-tcp-and-udp]] taught the protocol). AWS's NLB sends only version 2: "Network Load Balancers use proxy protocol version 2", switched on by the target group attribute `proxy_protocol_v2.enabled`. Google's proxy Network Load Balancer sends version 1 when its header setting is `PROXY_V1`.

nginx reads either version on a listener marked `proxy_protocol` (1.5.12; version 2 since 1.13.11). Every connection to that listener must start with a header, so it is a second listener beside the ordinary one, and realip takes the address from it. In the lab the NLB's nodes connect from **127.0.0.40**:

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
upstream api_app {
    server 127.0.0.1:8081;
}

server {
    listen 80;
    listen 127.0.0.1:8095 proxy_protocol;
    server_name api.example.test;
    default_type text/plain;

    set_real_ip_from 127.0.0.40;
    real_ip_header   proxy_protocol;

    location = /healthz {
        access_log off;
        return 200 "ok\n";
    }

    location = /readyz {
        access_log off;
        proxy_pass http://api_app/health;
        proxy_connect_timeout 1s;
        proxy_read_timeout    2s;
    }

    location = /whoami {
        return 200 "client $remote_addr, header \"$proxy_protocol_addr\"\n";
    }

    location / {
        proxy_pass http://api_app;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $remote_addr;
    }
}
EOF
```

- **`listen 127.0.0.1:8095 proxy_protocol;`**: connections to this port must begin with a PROXY header, version 1 or 2; the same server also listens on 80 without one. In AWS this would be the port the NLB's target group sends to, and only the NLB should reach it.
- **`set_real_ip_from 127.0.0.40;`** trusts headers only from the NLB's addresses. In AWS that is the NLB's subnets, the source of its connections when client IP preservation is off.
- **`real_ip_header proxy_protocol;`** (1.5.12) takes the client from the header. On port 80 there is no header, and realip leaves those requests alone.
- **`/whoami`** shows the address nginx settled on and `$proxy_protocol_addr`, what the header said.

The NLB itself is played by a stream server on 8096 that sends version 2 (`proxy_protocol v2;`, since 1.31.4) and connects from 127.0.0.40:

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    server {
        listen         127.0.0.1:8096;
        proxy_pass     127.0.0.1:8095;
        proxy_bind     127.0.0.40;
        proxy_protocol v2;
    }
}
EOF
grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
```

The `stream` block lives at the top level of the configuration, outside `http`, so `nginx.conf` includes the file on its own line at the end; the `grep -q ... ||` adds the line only once.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 http://api.example.test:8096/whoami 2>/dev/null | grep -q client || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --interface 127.0.0.7 http://api.example.test:8096/whoami; curl -sS -m 10 --interface 127.0.0.40 --haproxy-clientip 203.0.113.7 http://api.example.test:8095/whoami; curl -sS -m 10 --haproxy-clientip 203.0.113.7 http://api.example.test:8095/whoami; curl -sS -m 10 -o /dev/null -w 'plain request: %{http_code}\n' http://api.example.test:8095/whoami; grep 'broken header' /var/log/nginx/error.log | tail -n 1
client 127.0.0.7, header "127.0.0.7"
client 203.0.113.7, header "203.0.113.7"
client 127.0.0.1, header "203.0.113.7"
curl: (52) Empty reply from server
plain request: 000
2026/11/18 10:44:02 [error] 2290#2290: *57 broken header: "GET /whoami HTTP/1.1" while reading PROXY protocol, client: 127.0.0.1, server: 127.0.0.1:8095
```
<!-- capture: the three whoami lines, curl's error 52 with code 000, and the broken header line -->

- **Through the "NLB" on 8096** from 127.0.0.7: the stream server wrote a version 2 header naming 127.0.0.7 and connected from 127.0.0.40, which is trusted. nginx reports the client.
- **`--haproxy-clientip 203.0.113.7`**: curl (8.2.0 and later) sends a version 1 header naming that address instead of its own; with `--interface 127.0.0.40` it plays an NLB node directly. Trusted, so `$remote_addr` is 203.0.113.7.
- **The same header from 127.0.0.1**: nginx read it (`$proxy_protocol_addr` says 203.0.113.7) but the connection is not from the NLB, so `$remote_addr` stays 127.0.0.1. A port that accepts PROXY headers must be closed to everyone but the load balancer, by firewall, and the trust list is the second line.
- **A plain request**: nginx expected a header, found `GET /whoami HTTP/1.1`, logged it as a broken header and closed the connection. curl got no reply at all, error 52, and `%{http_code}` is `000`.

That last case is what happens when the NLB's PROXY setting and nginx's `listen` disagree: with the NLB sending headers and nginx not expecting them, every request starts with binary bytes and fails with 400; with nginx expecting them and the NLB not sending, every connection is closed as above. Turn both on together.

### The health check's header

AWS: "After you enable proxy protocol, the proxy protocol header is also included in health check connections from the load balancer. However, with health check connections, the client connection information is not sent in the proxy protocol header." A version 2 header can carry the command `LOCAL` instead of `PROXY`, meaning "this connection is the proxy's own, there is no client", and its address block is empty. nginx accepts a `LOCAL` header, skips it, and uses the connection's address, so a health check on the PROXY port works. Plain curl cannot send `LOCAL`; a few lines of Python can:

```sh runnable
mkdir -p ~/lab
cat > ~/lab/nlbcheck.py <<'EOF'
import socket

SIGNATURE = b"\r\n\r\n\x00\r\nQUIT\n"
LOCAL = SIGNATURE + bytes([0x20, 0x00, 0x00, 0x00])
REQUEST = b"GET /healthz HTTP/1.1\r\nHost: api.example.test\r\nConnection: close\r\n\r\n"

s = socket.create_connection(("127.0.0.1", 8095), timeout=5, source_address=("127.0.0.40", 0))
s.sendall(LOCAL + REQUEST)
reply = b""
while True:
    chunk = s.recv(4096)
    if not chunk:
        break
    reply += chunk
s.close()
print(reply.split(b"\r\n")[0].decode())
EOF
```

- **`SIGNATURE`** is the twelve bytes every version 2 header starts with.
- **`0x20`**: the high four bits are the version, 2; the low four are the command, 0 for `LOCAL` (1 would be `PROXY`).
- **`0x00`**: address family and protocol unspecified. **`0x00, 0x00`**: the length of the address block, zero.
- The script connects from 127.0.0.40 like an NLB node, sends the header and a `GET /healthz`, and prints the response's status line.

```console runnable
$ python3 ~/lab/nlbcheck.py
HTTP/1.1 200 OK
```
<!-- capture: the status line -->

If a health check on a PROXY port fails while real traffic works, look at the error log for `broken header`: a checker configured without the header, or with a version the listener does not expect, is the usual cause. AWS's own words: "Targets can fail health checks if they can't parse the proxy protocol header."

Two more NLB details from AWS's docs: the NLB "does not discard or overwrite any existing data, including any incoming proxy protocol headers sent by the client", so "it is possible to receive more than one proxy protocol header"; nginx reads only the first, which is the NLB's as long as nothing else can reach the port. And "TLS listeners do not support incoming connections with proxy protocol headers sent by the client".

```mistakes
- **Health checks on `/`.** A heavy, redirecting or protected page; give the load balancer `/readyz`.
- **A readiness check that tests shared dependencies.** One database outage fails every instance; an ALB then routes to all of them anyway.
- **An origin lock that also locks out the health checker.** Every instance goes unhealthy at once. Exempt the health locations or the load balancer's addresses.
- **`proxy_protocol` on one side only.** nginx closes every plain connection, or every request starts with binary and gets 400. Switch the NLB attribute and the `listen` parameter together.
- **`set_real_ip_from` wider than the load balancer.** Anyone who reaches the port names their own address. Trust the load balancer's subnets only, and firewall the port.
- **Logging `$proxy_protocol_addr` as the client.** It is what the header said, from anyone; log `$remote_addr` after realip.
```

## Practice

```quiz
id: lb-layer
question: "Which of these keep the client's own address on the packets, so nginx sees it without any header?"
options:
  - "AWS Application Load Balancer"
  - text: "Google Cloud's passthrough Network Load Balancer"
    correct: true
  - text: "Azure Load Balancer"
    correct: true
  - "Azure Application Gateway"
explain: "Pass-through layer 4 balancers forward packets; the layer 7 ones open their own connection and use X-Forwarded-For."
```

```quiz
id: lb-google
question: "What does Google's global external Application Load Balancer run on?"
options:
  - "nginx"
  - "HAProxy"
  - text: "Google Front Ends, using the open-source Envoy proxy for advanced traffic management"
    correct: true
  - "Maglev only"
explain: "The regional one runs on Envoy proxies in a proxy-only subnet; Maglev is the passthrough Network Load Balancer."
```

```quiz
id: lb-ready
question: "Which endpoint should an ALB use to decide whether an instance gets traffic?"
options:
  - "`/`, the home page"
  - "`/healthz`, which answers from nginx alone"
  - text: "`/readyz`, which asks this instance's application with short timeouts"
    correct: true
  - "An endpoint that also checks the shared database"
explain: "A sick application should take its instance out; shared dependencies would fail every instance at once."
```

```quiz
id: lb-failopen
question: "What does an ALB do when every target in a target group is unhealthy?"
options:
  - "Answers 503 to every request"
  - text: "Fails open: routes requests to all of them regardless of health"
    correct: true
  - "Routes to another region"
  - "Stops health checks"
explain: "AWS documents this fail-open behaviour."
```

```quiz
id: lb-pp-version
question: "Which PROXY protocol versions does AWS's NLB send, and which does `listen ... proxy_protocol` accept?"
options:
  - "NLB sends version 1; nginx accepts version 1 only"
  - text: "NLB sends version 2; nginx accepts both versions (version 2 since 1.13.11)"
    correct: true
  - "NLB sends both; nginx accepts version 2 only"
  - "NLB sends none; nginx needs X-Forwarded-For"
explain: "The target group attribute is proxy_protocol_v2.enabled."
```

```quiz
id: lb-local
question: "An NLB health check arrives on a PROXY port with a version 2 header whose command is LOCAL. What does nginx do?"
options:
  - "Closes the connection as a broken header"
  - "Sets $remote_addr to 0.0.0.0"
  - text: "Accepts and skips the header, and keeps the connection's own address"
    correct: true
  - "Answers 400"
explain: "LOCAL means the connection is the proxy's own; there is no client address to take."
```

```quiz
id: lb-plain
question: "A plain HTTP request reaches a `listen ... proxy_protocol` port. What does the client see?"
options:
  - "A 400 page"
  - text: "No reply: nginx logs a broken header and closes the connection"
    correct: true
  - "A redirect to the right port"
  - "The normal page"
explain: "curl reports error 52, Empty reply from server, and an http_code of 000."
```

```task
id: nlb-health
title: Health endpoints behind a PROXY protocol listener
goal: |
  The setup starts app1 and marks it sick, writes `~/lab/nlbcheck.py` (the LOCAL health check of this lesson), and makes a stream server on 127.0.0.1:8096 play an NLB: it sends PROXY protocol version 2 to 127.0.0.1:8095, connecting from 127.0.0.40. Write `/etc/nginx/conf.d/api.conf`, a server for `api.example.test` that:
  - listens on `127.0.0.1:8095` and requires the PROXY protocol there;
  - takes the client address from the header, trusted only from 127.0.0.40;
  - answers `/healthz` with 200 from nginx alone;
  - answers `/readyz` with the status of app1's `/health` (127.0.0.1:8081);
  - answers `/whoami` with `client ` and the client address.
  Reload.
setup: |
  ss -Hltn '( sport = :8081 )' | grep -q . || nlab backends 1 > /dev/null
  nlab sick app1 > /dev/null
  mkdir -p /home/learner/lab
  cat > /home/learner/lab/nlbcheck.py <<'EOF'
  import socket

  SIGNATURE = b"\r\n\r\n\x00\r\nQUIT\n"
  LOCAL = SIGNATURE + bytes([0x20, 0x00, 0x00, 0x00])
  REQUEST = b"GET /healthz HTTP/1.1\r\nHost: api.example.test\r\nConnection: close\r\n\r\n"

  s = socket.create_connection(("127.0.0.1", 8095), timeout=5, source_address=("127.0.0.40", 0))
  s.sendall(LOCAL + REQUEST)
  reply = b""
  while True:
      chunk = s.recv(4096)
      if not chunk:
          break
      reply += chunk
  s.close()
  print(reply.split(b"\r\n")[0].decode())
  EOF
  sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
  stream {
      server {
          listen         127.0.0.1:8096;
          proxy_pass     127.0.0.1:8095;
          proxy_bind     127.0.0.40;
          proxy_protocol v2;
      }
  }
  EOF
  grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "`listen 127.0.0.1:8095 proxy_protocol;`, then `set_real_ip_from 127.0.0.40;` and `real_ip_header proxy_protocol;` at server level."
  - "`location = /readyz { proxy_pass http://127.0.0.1:8081/health; }` passes the application's status on."
  - "`location = /whoami { return 200 \"client $remote_addr\\n\"; }`"
checks:
  - name: the client address through the NLB
    run: |
      curl -sS -m 10 --interface 127.0.0.7 http://api.example.test:8096/whoami 2>&1
    expect: "client 127.0.0.7"
    within: 30
  - name: a header from an untrusted address is not believed
    run: |
      curl -sS -m 10 --haproxy-clientip 203.0.113.7 http://api.example.test:8095/whoami 2>&1
    expect: "client 127.0.0.1"
  - name: healthz answers 200 through the NLB
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test:8096/healthz 2>&1
    expect: "200"
  - name: readyz reports the sick application
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test:8096/readyz 2>&1
    expect: "503"
  - name: a LOCAL health check header is accepted
    run: |
      python3 /home/learner/lab/nlbcheck.py 2>&1 | head -n 1
    expect: "HTTP/1.1 200 OK"
  - name: a plain request on the PROXY port gets no reply
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test:8095/healthz 2>/dev/null
    expect: "000"
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 127.0.0.1:8095 proxy_protocol;
      server_name api.example.test;
      default_type text/plain;

      set_real_ip_from 127.0.0.40;
      real_ip_header   proxy_protocol;

      location = /healthz {
          access_log off;
          return 200 "ok\n";
      }

      location = /readyz {
          access_log off;
          proxy_pass http://127.0.0.1:8081/health;
          proxy_connect_timeout 1s;
          proxy_read_timeout    2s;
      }

      location = /whoami {
          return 200 "client $remote_addr\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
