---
id: what-a-reverse-proxy-does
title: "What a reverse proxy does"
summary: "A reverse proxy is a server that stands in front of other servers and answers on their behalf. It terminates the client's connection, decides what to do, opens its own connection to a backend, and copies the reply back. Three verbs cover almost everything it does: it terminates, it rewrites, and it forwards. You put nginx in front of a backend, watch the backend see the proxy's address instead of the client's, strip a path prefix on the way through, and prove the backend is reached only via the proxy."
minutes: 28
objectives:
  - "Define a reverse proxy and contrast it with a forward proxy by who it fronts for"
  - "Name the three things a proxy does to a request: terminates the connection, rewrites it, forwards it to an upstream"
  - "Put nginx in front of a backend and show the backend sees the proxy's address, not the client's"
  - "Strip a path prefix with a trailing-slash proxy_pass and confirm the rewritten path at the backend"
  - "Capture what the backend received and assert the invariants on the capture rather than on a live request"
sources:
  - title: "System Design Interview, volume 2 -- the proxy tier"
    url: https://bytebytego.com/
  - title: "NGINX docs -- Reverse proxy and proxy_pass"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
resources:
  - title: "Site Reliability Engineering -- Load Balancing at the Frontend"
    url: https://sre.google/sre-book/load-balancing-frontend/
    kind: reference
  - title: "NGINX docs -- Beginner's guide to serving as a proxy"
    url: https://nginx.org/en/docs/beginners_guide.html
    kind: docs
---

A reverse proxy is a server whose whole job is to stand in front of other servers and answer for
them. A client opens a connection to the proxy, believing it is talking to the application. The proxy
takes the request, decides what to do with it, opens its *own* connection to a backend behind it,
sends the request on, reads the reply, and copies it back to the client. The client never learns
that a second hop happened. The backend never learns who the client was unless the proxy chooses to
tell it.

The word *reverse* is only meaningful against the other kind. A **forward proxy** sits in front of
*clients* and fronts for them when they reach out: your corporate web filter, a VPN egress, anything
that makes many clients look like one address to the wider internet. A **reverse proxy** sits in
front of *servers* and fronts for them: one address that many backends hide behind. Same machinery,
opposite side. Everything in this part of the course is the reverse kind, and from here on "proxy"
means that.

Almost everything a reverse proxy does fits under three verbs, and it is worth fixing them before any
config:

- **Terminates.** The client's TCP connection (and, in the next lesson, its TLS session) *ends* at
  the proxy. The proxy is a full peer of the client, not a wire that passes bytes through. This is
  the fact that makes everything else possible: because the connection ends here, the proxy can read
  the whole request, hold it, change it, and decide where it goes.
- **Rewrites.** Before forwarding, the proxy can change the request: rewrite the path, set or strip
  headers, change the `Host`, drop the client's address and substitute its own. The backend sees the
  request the proxy chose to send, not the one the client sent.
- **Forwards.** The proxy opens a fresh connection to an *upstream* -- nginx's word for a backend --
  and replays the request there, then streams the reply back. The choice of which upstream is where
  load balancing will live, two modules from now.

```mermaid
flowchart LR
  C[Client] -->|"connection 1<br/>ends at the proxy"| P[Reverse proxy]
  P -->|"connection 2<br/>proxy opens its own"| B[Backend / upstream]
  B -->|reply| P
  P -->|reply| C
```

The two connections are the whole idea. There is no single pipe from client to backend; there are
two independent connections joined at the proxy, and the proxy is free to make them look nothing
alike.

## Put a proxy in front of a backend

Two containers on a network of their own: a `backend` that reports what it actually received, and a
`proxy` that fronts for it. The backend is an nginx configured to answer every request with a plain
line naming the path it got, the `Host` header it got, the `X-Forwarded-For` it got, and the address
the connection came from. That last field is the one to watch.

```console runnable
$ docker network create rp
44455014b5a1f34230a996a55b560f8e8eba0655efff97a3773689f406d9f0bb
$ docker run -d --name backend --network rp nginx:1.27-alpine
81586f6f069c9b1a40623b088a7cac5b7a15215e1b91d74df10ab1452ad071e3
$ docker run -d --name proxy   --network rp -p 8080:80 nginx:1.27-alpine
a3ce434389201838254b99fddf9e9aa3068a8519e4a1e9178cee4e6e665362e3
```

The backend's config is this -- every request answered from variables, so the response is a mirror
of the request as the backend saw it:

```nginx
server {
  listen 80;
  server_name _;
  location / {
    default_type text/plain;
    return 200 "path=$request_uri host=$http_host xff=$http_x_forwarded_for remote=$remote_addr";
  }
}
```

Installed from a base64 blob rather than typed through two layers of shell quoting -- the decoded
bytes are exactly the config above -- then nginx re-reads its config with a reload:

```console runnable
$ docker exec backend sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgc2VydmVyX25hbWUgXzsKICBsb2NhdGlvbiAvIHsKICAgIGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOwogICAgcmV0dXJuIDIwMCAicGF0aD0kcmVxdWVzdF91cmkgaG9zdD0kaHR0cF9ob3N0IHhmZj0kaHR0cF94X2ZvcndhcmRlZF9mb3IgcmVtb3RlPSRyZW1vdGVfYWRkciI7CiAgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
$ docker exec backend nginx -s reload
2026/11/14 09:42:16 [notice] 41#41: signal process started
```

The proxy's config has two locations. One forwards `/` straight through; the other, `/app/`, rewrites
the path on the way. Note the trailing slash on the second `proxy_pass` -- that one character is the
rewrite:

```nginx
server {
  listen 80;
  server_name _;

  location / {
    proxy_pass http://backend;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $remote_addr;
  }

  location /app/ {
    proxy_pass http://backend/;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $remote_addr;
  }
}
```

Install it the same way and reload:

```console runnable
$ docker exec proxy sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgc2VydmVyX25hbWUgXzsKCiAgbG9jYXRpb24gLyB7CiAgICBwcm94eV9wYXNzIGh0dHA6Ly9iYWNrZW5kOwogICAgcHJveHlfc2V0X2hlYWRlciBIb3N0ICRob3N0OwogICAgcHJveHlfc2V0X2hlYWRlciBYLUZvcndhcmRlZC1Gb3IgJHJlbW90ZV9hZGRyOwogIH0KCiAgbG9jYXRpb24gL2FwcC8gewogICAgcHJveHlfcGFzcyBodHRwOi8vYmFja2VuZC87CiAgICBwcm94eV9zZXRfaGVhZGVyIEhvc3QgJGhvc3Q7CiAgICBwcm94eV9zZXRfaGVhZGVyIFgtRm9yd2FyZGVkLUZvciAkcmVtb3RlX2FkZHI7CiAgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
$ docker exec proxy nginx -s reload
2026/11/14 09:42:17 [notice] 42#42: signal process started
```

Do not sleep and hope; wait for the proxy to actually serve before asking it anything:

```console runnable
$ wait-for "docker exec proxy wget -q -T 2 -O- http://localhost/" --timeout 30
wait-for: timed out after 30s waiting for: docker exec proxy wget -q -T 2 -O- http://localhost/
--- last attempt ---
wget: can't connect to remote host: Connection refused
```

## What the backend sees

Ask the proxy for `/` and read the line the backend sent back. A client container on the same network
stands in for a browser:

```console runnable
$ docker run -d --name client --network rp alpine:3.21 tail -f /dev/null
b8da6f9a558885f50107fd5b027cdc03340f102e9d6afdef713fb197d303254c
$ docker exec client wget -q -O- http://proxy/; echo
path=/ host=proxy xff=172.18.0.4 remote=172.18.0.3
```

The `remote=` field in that line is not the client's address. It is the proxy's. The backend's
connection came *from the proxy*, because the proxy terminated the client's connection and opened its
own. This is the single most consequential fact about running behind a proxy: every backend log, every
rate limiter keyed on client IP, every "who is calling me" check now sees one address -- the proxy's --
for every client in the world. The client's real address survives only in the `xff=` field, because
the proxy chose to copy it there with `X-Forwarded-For`. The whole of the next lesson is about carrying
the client's identity across that gap correctly.

## The rewrite: stripping a prefix

Now the `/app/` location. Ask for `/app/orders/42` and look at the `path=` the backend reports:

```console runnable
$ docker exec client wget -q -O- http://proxy/app/orders/42; echo
path=/orders/42 host=proxy xff=172.18.0.4 remote=172.18.0.3
```

The backend sees `path=/orders/42`, not `/app/orders/42`. The `/app/` prefix was stripped before the
request left the proxy. That is entirely the trailing slash on `proxy_pass http://backend/`. The rule
is small and catches everyone once: when `proxy_pass` has a URI part (even just `/`), nginx replaces
the matched `location` prefix with it; when it has no URI part (`http://backend`, no trailing slash),
nginx passes the path through untouched. One slash is the difference between the backend being mounted
at the site root and the backend seeing your public URL structure. Compare the plain `/` location,
which has no trailing slash and so forwards the path verbatim:

```console runnable
$ docker exec client wget -q -O- http://proxy/health; echo
path=/health host=proxy xff=172.18.0.4 remote=172.18.0.3
```

That one reports `path=/health` -- forwarded as-is. Rewriting is a choice you make per location, not
something a proxy does or does not do.

## Only through the proxy

The point of fronting a backend is that the backend is reached *through* the proxy and, ideally, not
around it. On this lab network both containers are addressable, but the design intent is that clients
speak only to the proxy. In production you enforce it with the network -- the backend lives on a
private subnet with no public route, and the proxy is the only thing with a foot in both. The proxy
becomes the single front door: one place to terminate TLS, one place to rate-limit, one place to log,
one place to route. That concentration is the reason the pattern exists, and also the reason the proxy
tier is where you spend your reliability budget -- it is in the path of every request.

## Capture what the backend received, then assert

Whether a given request succeeds *right now* depends on timing, and a line of output is awkward to
grade character by character. So the practice task uses the course's evidence contract: make the
requests, capture the fields the backend reported into `/tmp/evidence.jsonl` with `cap`, and then
assert the invariants -- the backend saw the proxy's address, the prefix was stripped -- over the
captured records with `assert-evidence`, which does not race anything.

```task
id: rp-front-a-backend
title: "Front a backend and read what it got"
goal: |
  The setup has built a network `rp`, a `backend` nginx that answers every request with a line
  reporting `path=`, `host=`, `xff=` and `remote=` as it saw them, a `proxy` nginx that forwards `/`
  verbatim and rewrites `/app/` by stripping the prefix, and a `client` container.

  Drive the proxy from the client and capture what the backend reported:

  1. Request `http://proxy/health` and capture the event `plain` with field `path=<the path= value
     the backend returned>`.
  2. Request `http://proxy/app/orders/42` and capture the event `rewritten` with field `path=<the
     path= value the backend returned>`.
  3. From the same `/health` response, capture the event `seenby` with field `isproxy=yes` if the
     backend's `remote=` field is NOT the client's own address on the `rp` network (`isproxy=no`
     otherwise).

  The backend's reply is a single line of `k=v` fields separated by spaces; pull one value out with
  `sed` or `awk`.
hints:
  - "Grab a field with `sed`: `echo \"$line\" | sed -n 's/.*path=\\([^ ]*\\).*/\\1/p'` gives the path= value."
  - "The client's own address is `docker exec client hostname -i`; compare the backend's remote= against it to decide isproxy."
  - "`cap <event> k=v` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence <event> --where k=v` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f backend proxy client >/dev/null 2>&1
  docker network rm rp >/dev/null 2>&1
  docker network create rp >/dev/null
  docker run -d --name backend --network rp nginx:1.27-alpine >/dev/null
  docker run -d --name proxy   --network rp nginx:1.27-alpine >/dev/null
  docker run -d --name client  --network rp alpine:3.21 tail -f /dev/null >/dev/null
  docker exec backend sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgc2VydmVyX25hbWUgXzsKICBsb2NhdGlvbiAvIHsKICAgIGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOwogICAgcmV0dXJuIDIwMCAicGF0aD0kcmVxdWVzdF91cmkgaG9zdD0kaHR0cF9ob3N0IHhmZj0kaHR0cF94X2ZvcndhcmRlZF9mb3IgcmVtb3RlPSRyZW1vdGVfYWRkciI7CiAgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec backend nginx -s reload
  docker exec proxy sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgc2VydmVyX25hbWUgXzsKCiAgbG9jYXRpb24gLyB7CiAgICBwcm94eV9wYXNzIGh0dHA6Ly9iYWNrZW5kOwogICAgcHJveHlfc2V0X2hlYWRlciBIb3N0ICRob3N0OwogICAgcHJveHlfc2V0X2hlYWRlciBYLUZvcndhcmRlZC1Gb3IgJHJlbW90ZV9hZGRyOwogIH0KCiAgbG9jYXRpb24gL2FwcC8gewogICAgcHJveHlfcGFzcyBodHRwOi8vYmFja2VuZC87CiAgICBwcm94eV9zZXRfaGVhZGVyIEhvc3QgJGhvc3Q7CiAgICBwcm94eV9zZXRfaGVhZGVyIFgtRm9yd2FyZGVkLUZvciAkcmVtb3RlX2FkZHI7CiAgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec proxy nginx -s reload
  wait-for "docker exec proxy wget -q -T 2 -O- http://localhost/" --timeout 30
checks:
  - name: "the plain path was forwarded verbatim"
    run: assert-evidence plain --where path=/health >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the /app/ prefix was stripped before the backend saw it"
    run: assert-evidence rewritten --where path=/orders/42 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the backend saw the proxy's address, not the client's"
    run: assert-evidence seenby --where isproxy=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  plain=$(docker exec client wget -q -O- http://proxy/health)
  pp=$(echo "$plain" | sed -n 's/.*path=\([^ ]*\).*/\1/p')
  cap plain path="$pp"
  rw=$(docker exec client wget -q -O- http://proxy/app/orders/42)
  rp=$(echo "$rw" | sed -n 's/.*path=\([^ ]*\).*/\1/p')
  cap rewritten path="$rp"
  rem=$(echo "$plain" | sed -n 's/.*remote=\([^ ]*\).*/\1/p')
  myip=$(docker exec client hostname -i | awk '{print $1}')
  if [ "$rem" != "$myip" ]; then cap seenby isproxy=yes; else cap seenby isproxy=no; fi
```

```console runnable
$ docker rm -f backend proxy client
backend
proxy
client
$ docker network rm rp
rp
```

A reverse proxy terminates the client's connection, optionally rewrites the request, and forwards it
to an upstream on a connection of its own. The cost is that the backend now sees one address for every
client -- the proxy's -- so the client's identity has to be carried across the gap on purpose. That is
the next lesson, together with the other thing a proxy is usually made to terminate: TLS.

```quiz
id: rp-forward-vs-reverse
question: "What distinguishes a reverse proxy from a forward proxy?"
options:
  - text: "A reverse proxy fronts for servers -- one address many backends hide behind -- while a forward proxy fronts for clients, making many clients reach out through one egress"
    correct: true
  - text: "A reverse proxy encrypts traffic and a forward proxy does not"
    correct: false
  - text: "A reverse proxy works at layer 4 and a forward proxy at layer 7"
    correct: false
  - text: "A reverse proxy caches responses and a forward proxy never caches"
    correct: false
explain: "The two are the same machinery pointed at opposite sides. A forward proxy sits in front of clients and represents them to the wider network -- a corporate web filter or VPN egress. A reverse proxy sits in front of servers and represents them to clients -- one public front door for many backends. Either can do TLS, caching, or layer-4 or layer-7 work; those are not what the names mean."
```

```quiz
id: rp-two-connections
question: "A client requests a page through a reverse proxy. How many TCP connections are involved, and what does the backend see as the source address?"
options:
  - text: "Two connections joined at the proxy -- client-to-proxy and proxy-to-backend -- and the backend sees the proxy's address, because its connection came from the proxy"
    correct: true
  - text: "One connection passed straight through, so the backend sees the client's real address"
    correct: false
  - text: "Two connections, but the backend still sees the client's address because the proxy copies the TCP source"
    correct: false
  - text: "One connection, and the backend sees the proxy's address"
    correct: false
explain: "The proxy terminates the client's connection and opens its own to the backend -- two independent connections joined at the proxy. Because the backend's connection originates at the proxy, its view of the peer address is the proxy's, for every client alike. The client's real address survives only if the proxy copies it into a header such as X-Forwarded-For; the TCP source cannot carry it across a terminated connection."
```

```quiz
id: rp-trailing-slash
question: "`location /app/ { proxy_pass http://backend/; }` is hit by a request for `/app/orders/42`. What path does the backend receive, and why?"
options:
  - text: "/orders/42, because a proxy_pass with a URI part (the trailing slash) replaces the matched location prefix /app/ with that URI"
    correct: true
  - text: "/app/orders/42, because proxy_pass always forwards the full original path"
    correct: false
  - text: "/42, because nginx strips every path segment that matches a location"
    correct: false
  - text: "/orders/42 only if you also add a rewrite directive; proxy_pass alone never changes the path"
    correct: false
explain: "When proxy_pass carries a URI part -- even a bare slash -- nginx replaces the part of the request path that matched the location prefix with that URI, so /app/orders/42 becomes /orders/42. Drop the trailing slash (proxy_pass http://backend) and nginx forwards the path unchanged. That single character decides whether the backend is mounted at the site root or sees your public URL layout, and getting it wrong is one of the most common proxy misconfigurations."
```
