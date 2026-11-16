---
id: where-nginx-fits
title: Where nginx fits
summary: "The first map of the servers this course compares with nginx: Apache httpd, HAProxy, Caddy, Traefik and Envoy, each by its process model, how its configuration changes while it runs, and the job it is known for; then the CDNs and cloud load balancers that sit in front, and what the usage numbers do and do not say. Finish with nginx's first job, still one of its commonest: in front of an application, serving the files itself and passing the rest on."
minutes: 35
objectives:
  - Place Apache httpd, HAProxy, Caddy, Traefik and Envoy beside nginx by process model, configuration model and best-known job
  - Say how each one applies a new configuration without dropping connections
  - Say what a CDN or a cloud load balancer replaces and what it leaves to nginx
  - Read web-server usage figures with their main caveat
  - Put nginx in front of an application, serving static files itself and proxying the rest
sources:
  - title: "Apache httpd: event MPM"
    url: https://httpd.apache.org/docs/2.4/mod/event.html
  - title: "HAProxy 3.2: Management Guide"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "Caddy: Architecture"
    url: https://caddyserver.com/docs/architecture
  - title: "Traefik: documentation overview"
    url: https://doc.traefik.io/traefik/
  - title: "Envoy: threading model"
    url: https://github.com/envoyproxy/envoy/blob/main/docs/root/intro/arch_overview/intro/threading_model.rst
  - title: "W3Techs: usage statistics of web servers"
    url: https://w3techs.com/technologies/overview/web_server
  - title: "The Architecture of Open Source Applications: nginx"
    url: https://aosabook.org/en/v2/nginx.html
  - title: "nginx: proxy_pass"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass
  - title: "nginx: location and root"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
resources:
  - title: "Apache httpd: Multi-Processing Modules"
    url: https://httpd.apache.org/docs/2.4/mpm.html
    kind: reference
    note: "How httpd picks prefork, worker or event, and how to switch."
  - title: "Netcraft web server survey"
    url: https://www.netcraft.com/blog/july-2026-web-server-survey
    kind: article
    note: "A second count of the same market, by hostname rather than by top sites, with different numbers."
---

## Six servers, one job each

Every server in this course answers HTTP, terminates TLS and proxies to back ends. They differ in how they are built and what they were built for, and that decides where each fits:

| | Built as | A new configuration | Known for | In this course |
| --- | --- | --- | --- | --- |
| **nginx** | C; a master and a few single-threaded workers, each an event loop | Reload: new workers, the old ones finish | Static files, reverse proxy, cache, TLS, at little memory per connection | Everywhere |
| **Apache httpd** | C; a parent and children: processes (`prefork`), threads (`worker`), or threads with a listener for idle connections (`event`) | Graceful restart: a new generation of children | Modules for everything, per-directory `.htaccess` files, languages embedded in the server | [[apache-httpd-compared]] |
| **HAProxy** | C; "a multi-threaded, event-driven, non-blocking daemon", one process with "one worker thread per processor" | Reload starts a new process, the old one finishes; a runtime API changes much without one | Load balancing, health checks, stick tables, TCP proxying | [[haproxy-compared]] |
| **Caddy** | Go; one process; "a command, core library, and modules" | A new JSON configuration, posted to its admin API or loaded from a file: "provisioning the new modules, and if all succeed, the old ones are cleaned up" | Automatic HTTPS | [[caddy-compared]] |
| **Traefik** | Go; one process | "It automatically discovers the right configuration for your services by inspecting your infrastructure", "no restarts, no connection interruptions" | Routes that follow containers and Kubernetes services | [[traefik-compared]] |
| **Envoy** | C++; one process, a main thread for configuration, stats and admin, and worker threads that each run a loop; an accepted connection stays on one worker for its whole life | xDS: listeners, routes and clusters pushed by a control plane while it runs | Service meshes, retries, circuit breaking, telemetry | [[envoy-compared]] |

Sources: [Apache's event MPM](https://httpd.apache.org/docs/2.4/mod/event.html), [HAProxy's management guide](https://docs.haproxy.org/3.2/management.html), [Caddy's architecture](https://caddyserver.com/docs/architecture), [Traefik's overview](https://doc.traefik.io/traefik/), [Envoy's threading model](https://github.com/envoyproxy/envoy/blob/main/docs/root/intro/arch_overview/intro/threading_model.rst).

Three things to read off the table:

- **Everyone left the thread-per-connection model** except Apache's `prefork` and `worker`. HAProxy and Envoy run a loop per thread where nginx runs one per process; the difference is how the loops share state. nginx's workers share only what lives in shared memory zones (the cache keys, rate-limit counters, an upstream's `zone`), which is why each worker keeps its own connections to back ends. [[haproxy-compared]] and [[envoy-compared]] come back to what threads buy.
- **Changing configuration while running** is where they differ most. nginx and Apache reread a file and replace their workers; HAProxy adds a runtime API; Caddy, Traefik and Envoy take configuration as data, from an API, from the infrastructure, or from a control plane, without a new process. For a fleet whose back ends change by the minute, that is the reason to pick them, or Plus's API, or a reload from a script.
- **Only nginx and Apache are web servers first.** HAProxy, Traefik and Envoy are proxies: none is the tool for serving a directory of files.

### In front of all of them

A **CDN** (Cloudflare, Amazon CloudFront, Azure Front Door) runs servers in hundreds of places and caches your responses near the clients; a **cloud load balancer** (AWS's ALB and NLB, Google Cloud Load Balancing, Azure Application Gateway) takes the client connections for a region and spreads them over your machines. Both replace the outermost layer of what nginx does, TLS for the public, the first cache, the spreading of load, as a service you configure and do not run. Neither serves your files from your disk, runs your rewrite rules or your njs, so nginx usually stays behind them. [[cdns-and-cloud-load-balancers]] goes through each.

### What the numbers say

[W3Techs](https://w3techs.com/technologies/overview/web_server), for 16 November 2026, counts the server "of all the websites whose web server we know":

| Server | Share |
| --- | --- |
| Cloudflare Server | 34.5% |
| nginx | 29.8% |
| Apache | 20.5% |
| LiteSpeed | 13.2% |
| Node.js | 7.8% |
| Caddy | 1.3% |
| Envoy | 0.5% |

"A website may use more than one web server", so the column adds up to more than 100%. The count comes from the `Server` header a site sends, which is the caveat: a site behind Cloudflare reports Cloudflare, whatever runs behind it, and HAProxy and Traefik rarely send a header that names them, so they do not appear. Usage tells you what is common, not what fits your job; [[choosing-a-web-server-or-proxy]] makes that choice by job, with the course's own measurements.

## nginx's first job

The AOSA chapter says nginx "was meant to be deployed alongside Apache such that static content", the HTML, CSS, JavaScript and images, was served by nginx, and the application requests went on to Apache: nginx holds the thousands of slow client connections, and the application server sees only a few fast ones from nginx. It is still the shape of most nginx installations, with any application server in Apache's place.

The lab's application is `labapp`, started with `nlab backends`. One copy, then a file for nginx to serve:

```console runnable
$ nlab backends 1
app1 on 127.0.0.1:8081

$ sudo mkdir -p /usr/share/nginx/html/static; echo 'hello from nginx' | sudo tee /usr/share/nginx/html/static/hello.txt
hello from nginx
```
<!-- capture: nlab's one-line answer -->

A server for `shop.example.test`: `/static/` from disk, everything else to the application:

```console runnable
$ sudo tee /etc/nginx/conf.d/front.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.example.test;
>
>     location /static/ {
>         root /usr/share/nginx/html;
>     }
>
>     location / {
>         proxy_pass http://127.0.0.1:8081;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

| Directive | What it does here |
| --- | --- |
| `server { ... }` | One virtual server; nginx picks it for requests whose `Host` is a `server_name` of its ([[servers-and-locations]]) |
| `listen 80` | The port it answers on |
| `server_name shop.example.test` | The name it answers to; the lab maps it to 127.0.0.1 |
| `location /static/ { ... }` | Requests whose path starts with `/static/`; nginx picks the location with the longest matching prefix |
| `root /usr/share/nginx/html` | Serve the file at root plus the path: `/static/hello.txt` is `/usr/share/nginx/html/static/hello.txt` ([[serving-static-content]]) |
| `location / { ... }` | Every other path: `/` is a prefix of all of them, and the shortest, so it is the fallback |
| `proxy_pass http://127.0.0.1:8081` | Send the request to the application and pass its answer back ([[reverse-proxy-basics]]) |

The file comes from nginx:

```console runnable
$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/static/hello.txt 2>/dev/null)" = 200 ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i http://shop.example.test/static/hello.txt
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 11:00:00 GMT
Content-Type: text/plain
Content-Length: 17
Last-Modified: Mon, 16 Nov 2026 10:59:58 GMT
Connection: keep-alive
ETag: "67387d8e-11"
Accept-Ranges: bytes

hello from nginx
```
<!-- capture: the header lines and their order; the ETag and dates vary -->

- The loop waits, five seconds at most, until the new workers answer for the new server. **`-i`** prints the response headers before the body.
- **`Server: nginx/1.31.8`**: nginx names itself and its version (`server_tokens`, [[headers-and-cors]]). **`Date`**: when it answered.
- **`Content-Type: text/plain`**: from the file's extension, by the `mime.types` table the stock `nginx.conf` includes. **`Content-Length: 17`**: the 16 characters of `hello from nginx` and the newline `echo` added.
- **`Last-Modified`** and **`ETag`**: the file's modification time, and a tag nginx builds from that time and the size (`-11` is 17 in hex); a client sends them back to ask "has it changed?" ([[serving-static-content]]).
- **`Connection: keep-alive`**: the connection stays open for the next request. **`Accept-Ranges: bytes`**: the client may ask for part of the file.

Everything else comes from the application:

```console runnable
$ mkdir -p ~/lab; curl -sS -m 10 -D - -o ~/lab/order.json 'http://shop.example.test/orders?id=7'; jq -c '{app, path, query}' ~/lab/order.json
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 11:00:01 GMT
Content-Type: application/json
Content-Length: 389
Connection: keep-alive
X-App: app1

{"app":"app1","path":"/orders","query":"id=7"}
```
<!-- capture: the headers labapp sends and nginx passes, and the Content-Length; the shape of labapp's query field (a string here) -->

- **`mkdir -p ~/lab`** makes the lab folder if it is not there yet.

- **`-D -`** writes the headers to standard output and **`-o`** the body to a file, so `jq` can read it. The quotes around the URL keep the shell from reading `?` as a wildcard.
- **`X-App: app1`** is the application's own header, passed on. **`Server`** and **`Date`** are nginx's: by default nginx does not pass the back end's `Date` and `Server` to the client.
- **`jq -c '{app, path, query}'`** keeps three fields of labapp's answer on one line: the copy that answered, and the path and query it received, unchanged.

The client spoke to nginx only. Here that saves nothing, one client on a fast loopback; with ten thousand clients on slow phones, nginx holds the ten thousand connections in its workers' loops, and the application sees only the requests, each sent quickly over a local connection. That was the C10K answer in 2004, and it is why so many of the other servers in the table above are used the same way.

```mistakes
- **Comparing servers by their usage share.** It counts `Server` headers, not fitness for your job.
- **Using a proxy-first server as a file server.** HAProxy, Traefik and Envoy are not built to serve a directory.
- **Assuming a CDN removes nginx.** It takes the edge; your rewrites, caching rules and application routing still need a server of yours.
- **Expecting the back end's `Server` header to reach the client.** nginx replaces it with its own by default.
```

## Practice

```quiz
id: wf-reload
question: Which of these takes new routing configuration from its infrastructure, such as containers or Kubernetes, with no restart and no reload?
options:
  - Apache httpd
  - nginx
  - text: Traefik
    correct: true
  - HAProxy without its runtime API
explain: Traefik's providers discover services; Envoy does the same through xDS from a control plane.
```

```quiz
id: wf-envoy
question: How is Envoy's process built?
options:
  - A master and single-threaded worker processes, as nginx
  - text: One process with a main thread and worker threads; each connection stays on one worker thread
    correct: true
  - One thread per connection
  - A Go process with goroutines
explain: The main thread handles xDS, stats and admin; the workers carry the traffic.
```

```quiz
id: wf-share
question: W3Techs counts Cloudflare Server above nginx. What does that figure miss?
options:
  - text: The servers behind Cloudflare, since a proxied site reports Cloudflare's Server header
    correct: true
  - Nothing; it counts every server a site uses
  - Sites on HTTP/3
  - Sites on IPv6
explain: The count comes from the Server header, so whatever runs behind a CDN is hidden.
```

```task
id: wf-front
title: nginx in front of an application
goal: |
  Two copies of the application run on 127.0.0.1:8081 and 127.0.0.1:8082. Give `www.example.test` a server on port 80, in `/etc/nginx/conf.d/www.conf`, that serves everything under `/assets/` from files under `/usr/share/nginx/html` and passes every other request to the copy on port **8082**. Put a file at `/usr/share/nginx/html/assets/logo.txt` that contains the line `the logo`.
setup: |
  mkdir -p /home/learner/lab
  nlab backends 2
hints:
  - "`location /assets/ { root /usr/share/nginx/html; }`: root plus the path is the file."
  - "`location / { proxy_pass http://127.0.0.1:8082; }`"
  - "`sudo mkdir -p /usr/share/nginx/html/assets; echo 'the logo' | sudo tee /usr/share/nginx/html/assets/logo.txt`"
checks:
  - name: /assets/logo.txt comes from the file
    run: curl -sS -m 10 http://www.example.test/assets/logo.txt 2>&1
    expect: the logo
    within: 30
  - name: nginx serves it, not the application
    run: |
      h=$(curl -sS -m 10 -D - -o /dev/null http://www.example.test/assets/logo.txt | tr -d '\r')
      echo "$h" | grep -qi '^x-app:' && echo "an application answered /assets/logo.txt" || echo "$h" | head -n 1
    expect: HTTP/1.1 200 OK
    within: 30
  - name: Other paths go to the copy on port 8082
    run: curl -sS -m 10 -D - -o /dev/null http://www.example.test/cart | tr -d '\r' | grep -i '^x-app:' | cut -d' ' -f2
    expect: app2
    within: 30
solution: |
  sudo mkdir -p /usr/share/nginx/html/assets
  echo 'the logo' | sudo tee /usr/share/nginx/html/assets/logo.txt
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;

      location /assets/ {
          root /usr/share/nginx/html;
      }

      location / {
          proxy_pass http://127.0.0.1:8082;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
