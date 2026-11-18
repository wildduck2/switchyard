---
id: measuring-them-here
title: "Measuring them here"
summary: "One small job, measured the same way on several products: a 1 KB file from disk, and a 1 KB answer from labapp through a proxy. nginx, Caddy, HAProxy and Traefik each get one CPU's worth of threads, the same load generator with the same flags, a warm-up, and three rounds taken in turn so that a noisy moment hits all of them. A small script records the rate, the failures and the CPU time each server used. Then read what the numbers can and cannot say, look at memory, and read published benchmarks for who ran them and on what."
minutes: 45
objectives:
  - "Apply the measuring rules of the performance module to a comparison of products: one CPU's worth each, the same tool and flags, warm-up, interleaved rounds, the CPU quota in view"
  - "Give nginx, Caddy, HAProxy and Traefik one thread of execution each, and say why Envoy and Apache httpd are left out"
  - "Record each run's rate, failures, bytes and the server's CPU time from /proc, and read CPU seconds as the cost of the proxy"
  - "Explain why every proxy in front of labapp shows about labapp's own rate, and what that says about benchmarks"
  - "Read a published benchmark for its versions, hardware, load model and who ran it"
sources:
  - title: "h2load(1)"
    url: https://nghttp2.org/documentation/h2load.1.html
  - title: "proc_pid_stat(5): utime and stime"
    url: https://man7.org/linux/man-pages/man5/proc_pid_stat.5.html
  - title: "Linux kernel: Control Group v2 (cpu.max, cpu.stat)"
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html
  - title: "Go 1.25 release notes (GOMAXPROCS and cgroup CPU limits)"
    url: https://go.dev/doc/go1.25
  - title: "Open Versus Closed: A Cautionary Tale (NSDI 2006)"
    url: https://www.usenix.org/conference/nsdi-06/open-versus-closed-cautionary-tale
  - title: "Tako vs Envoy, Caddy, HAProxy, nginx: HTTPS proxy benchmarks (tako.sh, June 2026, by the makers of a competing proxy)"
    url: https://tako.sh/blog/tako-vs-envoy-caddy-haproxy-nginx-https-proxy-benchmarks/
  - title: "nginx: worker_processes"
    url: https://nginx.org/en/docs/ngx_core_module.html#worker_processes
resources:
  - title: "Reverse Proxy Hot Dog Eating Contest: Caddy vs Nginx (tjll.net, 2022, an independent blog)"
    url: https://blog.tjll.net/reverse-proxy-hot-dog-eating-contest-caddy-vs-nginx/
    kind: article
    note: "A careful comparison with its method written down, and results that turn on worker_processes and the number of clients."
---

Every comparison module had a section on performance, and each said the same thing: the node is small and shared, and the numbers are examples. This lesson does it once, properly, for several products at the same time, using the rules from [[performance-tuning]]. The result is not a ranking. It is a measurement you can repeat and defend, and a feel for how little a single number says.

## The rules, for a comparison

- **The same work for each.** The same file, the same back end, no access logs, no TLS, one connection pool to the back end.
- **The same share of CPU for each.** A server allowed four threads against one allowed one measures the setting, not the server. Each gets one thread of execution here.
- **The same tool and flags.** h2load, `--h1`, 20 connections. wrk, hey and ab would each give other numbers ([[performance-tuning]]).
- **Warm up, then repeat.** The first requests fill caches and connection pools. Three runs of each show the spread, which is the noise floor.
- **Take turns.** The node shares a machine with other work. Running all of one product's rounds, then all of the next, lets a noisy minute land on one of them. Rounds that go through every product in turn spread it over all.
- **Know the load model.** h2load's 20 connections each wait for an answer before sending the next request: a **closed** load. It measures the most each server does at that concurrency, not how long users wait when they keep arriving whatever happens, an **open** load. The open-load tools (wrk2, oha, k6) are not on the node, so this lesson compares throughput and CPU cost, not latency.
- **Watch the quota.** The node's CPU limit is a quota ([[performance-tuning]]): when the node and h2load use it up, everything pauses until the next period. `nr_throttled` in `cpu.stat` counts those pauses.

## The job

A 1,024-byte file, and a 1,024-byte answer from one labapp back end:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ mkdir -p ~/lab/bench/site; printf '%01023d\n' 0 > ~/lab/bench/site/1k.txt; wc -c ~/lab/bench/site/1k.txt
1024 /home/learner/lab/bench/site/1k.txt

$ cat /sys/fs/cgroup/cpu.max
200000 100000
```
<!-- capture: cpu.max on this node; a quota and a period, or "max 100000" when there is no quota; the text below must say which -->

`printf '%01023d\n' 0` prints 0 padded with zeros to 1,023 characters and a newline. labapp's `/bytes/1024` answers 1,024 bytes of text. `cpu.max` here allows 200,000 microseconds of CPU in every 100,000, two CPUs' worth for everything on the node, h2load included.

## One thread each

**nginx:** one worker, and the file and the proxy in one server. The `upstream` group matters: since 1.29.7 a group keeps idle connections to its servers by default, while a bare `proxy_pass http://127.0.0.1:8081` would open a new connection for every request ([[upstreams-and-load-balancing]]):

```console runnable
$ sudo sed -i 's/^worker_processes .*/worker_processes 1;/' /etc/nginx/nginx.conf
```

```sh runnable
sudo tee /etc/nginx/conf.d/bench.conf > /dev/null <<'EOF'
upstream bench_app {
    server 127.0.0.1:8081;
}

server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/bench/site;
    access_log off;

    location /bytes/ {
        proxy_pass http://bench_app;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/1k.txt)" = 200 ] && [ "$(ps --ppid "$(cat /run/nginx.pid)" -o args= | grep -c 'worker process')" -eq 1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ps --ppid "$(cat /run/nginx.pid)" -o args=
nginx: worker process
```

The loop waits until the file answers and the old workers are gone.

**Caddy:** a Go program runs Go code on at most `GOMAXPROCS` threads at a time. Since Go 1.25 the default follows the cgroup's CPU limit ([Go 1.25](https://go.dev/doc/go1.25)), so on this node it would be 2, the quota above rounded up.
<!-- capture: the value follows cpu.max; rewrite "2" if the quota differs -->

nlab starts the server with your environment, so a variable in front of the command sets it:

```sh runnable
tee ~/lab/bench/Caddyfile > /dev/null <<'EOF'
:8380 {
    root * /home/learner/lab/bench/site
    reverse_proxy /bytes/* 127.0.0.1:8081
    file_server
}
EOF
```

```console runnable
$ GOMAXPROCS=1 nlab start caddy ~/lab/bench/Caddyfile
caddy runs /home/learner/lab/bench/Caddyfile, listening on 2019 8380
```

- **`root * /home/learner/lab/bench/site`** and **`file_server`**: serve files from that folder, for every path (`*`).
- **`reverse_proxy /bytes/* 127.0.0.1:8081`**: paths under `/bytes/` go to labapp instead. Caddy's own order of directives puts `reverse_proxy` before `file_server`, whatever the order in the file. Caddy keeps connections to back ends open by default and writes no access log unless a `log` directive asks for one.

**HAProxy:** `nbthread 1`, and no `log` line, so no logging:

```sh runnable
mkdir -p ~/lab/hap
tee ~/lab/hap/bench.cfg > /dev/null <<'EOF'
global
    nbthread 1

defaults
    mode http
    timeout connect 5s
    timeout client 30s
    timeout server 30s

frontend web
    bind :8280
    default_backend be_app

backend be_app
    server app1 127.0.0.1:8081
EOF
```

```console runnable
$ nlab start haproxy ~/lab/hap/bench.cfg
haproxy runs /home/learner/lab/hap/bench.cfg, listening on 8280
```

HAProxy serves no files, so it takes part in the proxied half only. It reuses idle server connections between requests by default (`http-reuse safe`).

**Traefik:** `GOMAXPROCS=1` as for Caddy; one entry point, and one route from the file provider. Traefik writes no access log unless `accessLog` is configured:

```sh runnable
mkdir -p ~/lab/traefik
tee ~/lab/traefik/bench.yml > /dev/null <<'EOF'
global:
  checkNewVersion: false
  sendAnonymousUsage: false
entryPoints:
  web:
    address: ":8480"
providers:
  file:
    filename: /home/learner/lab/traefik/bench-routes.yml
EOF
tee ~/lab/traefik/bench-routes.yml > /dev/null <<'EOF'
http:
  routers:
    bytes:
      rule: "PathPrefix(`/bytes/`)"
      entryPoints: [web]
      service: app1
  services:
    app1:
      loadBalancer:
        servers:
          - url: "http://127.0.0.1:8081"
EOF
```

```console runnable
$ GOMAXPROCS=1 nlab start traefik ~/lab/traefik/bench.yml
traefik runs /home/learner/lab/traefik/bench.yml, listening on 8480

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8480/bytes/1)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo ready
ready
```

Traefik listens before its file provider has loaded the route, and answers 404 until then; the loop waits for the route.

**Left out, and why.** Envoy's number of worker threads is a command-line option, `--concurrency`, which `nlab start` does not pass, and its default is the smallest of the hardware threads, the cpuset and the cgroup limit ([[envoy-compared]]), so it cannot be held to one thread here. Apache httpd's event MPM runs threads in several processes, and holding it to one CPU fairly would take `taskset` or a cgroup of its own. Both could be measured on a machine of your own with those controls. Angie is the task.

## The same answers

A comparison is only fair if every server does the same work. Check status, size and who answered:

```console runnable
$ for u in http://static.example.test/1k.txt http://static.example.test:8380/1k.txt; do curl -sS -m 10 -o /dev/null -w "%{http_code} %{size_download} %header{server}\n" "$u"; done
200 1024 nginx/1.31.8
200 1024 Caddy

$ for p in 80 8380 8280 8480; do curl -sS -m 10 -o /dev/null -w "$p %{http_code} %{size_download} %header{x-app} %header{server}\n" "http://static.example.test:$p/bytes/1024"; done
80 200 1024 app1 nginx/1.31.8
8380 200 1024 app1 labapp
8280 200 1024 app1 labapp
8480 200 1024 app1 labapp
```
<!-- capture: the Server header each proxy sends for the proxied answer; nginx replaces labapp's, the others are expected to pass it (Caddy's may differ by version) -->

Same status, same size, the same back end. Note the `Server` header in passing; the next lesson needs it.

## A script for one run

Each run should leave one line you can compare later. The script runs h2load once and also reads how much CPU the server's processes used during the run, from `/proc/PID/stat`: fields 14 and 15, `utime` and `stime`, the time "scheduled in user mode" and "in kernel mode", "measured in clock ticks". For a process's main thread the kernel counts all its threads, so the Go servers' and HAProxy's threads are included; the script adds the children for nginx's worker and HAProxy's.

```sh runnable
cat > ~/lab/bench/run <<'EOF'
# sh ~/lab/bench/run NAME URL REQUESTS PID: one h2load run, one line in ~/lab/bench/results.txt
name=$1 url=$2 n=$3 pid=$4
ticks() {
    t=0
    for p in $pid $(pgrep -P "$pid"); do
        t=$((t + $(awk '{print $14 + $15}' "/proc/$p/stat" 2>/dev/null || echo 0)))
    done
    echo "$t"
}
before=$(ticks)
out=$(h2load --h1 -n "$n" -c 20 "$url")
after=$(ticks)
printf '%s\n' "$out" | awk -v name="$name" -v used=$((after - before)) -v hz="$(getconf CLK_TCK)" '
    /^finished in/ { rate = $4 }
    /^requests:/   { ok = $8; failed = $10 }
    /^traffic:/    { data = $(NF - 1) }
    END { printf "%-13s %10s req/s  %s succeeded  %s failed  %s data  cpu %.2f s\n", name, rate, ok, failed, data, used / hz }
' | tee -a /home/learner/lab/bench/results.txt
EOF
```

- **`ticks`** adds `utime` and `stime` of the process and of its children (`pgrep -P`), in clock ticks; `getconf CLK_TCK` says how many make a second, usually 100.
- **`h2load --h1 -n "$n" -c 20`**: `--h1` "effectively force[s] http/1.1", `-n` is the "Number of requests across all clients" and `-c` the "Number of concurrent clients".
- **The `awk`** picks four values out of h2load's report: the rate from `finished in 1.31s, 15267.18 req/s, ...` (the fourth word); from the `requests:` line the succeeded count, "Requests resulting in an HTTP 2xx or 3xx status code", and the failed count; and from the `traffic:` line the "Total bytes received in response bodies", in brackets before the word `data`. A run of 20,000 requests for a 1,024-byte body must show `(20480000) data`; anything else means some answers were not the file, even if they all "succeeded".

## Warm up, then three rounds

A warm-up for each URL fills nginx's and HAProxy's connection pools, the page cache and the Go runtimes' heaps:

```console runnable
$ for u in http://static.example.test/1k.txt http://static.example.test:8380/1k.txt http://static.example.test/bytes/1024 http://static.example.test:8380/bytes/1024 http://static.example.test:8280/bytes/1024 http://static.example.test:8480/bytes/1024; do h2load --h1 -n 2000 -c 20 "$u" | grep '^requests:'; done
requests: 2000 total, 2000 started, 2000 done, 2000 succeeded, 0 failed, 0 errored, 0 timeout
requests: 2000 total, 2000 started, 2000 done, 2000 succeeded, 0 failed, 0 errored, 0 timeout
requests: 2000 total, 2000 started, 2000 done, 2000 succeeded, 0 failed, 0 errored, 0 timeout
requests: 2000 total, 2000 started, 2000 done, 2000 succeeded, 0 failed, 0 errored, 0 timeout
requests: 2000 total, 2000 started, 2000 done, 2000 succeeded, 0 failed, 0 errored, 0 timeout
requests: 2000 total, 2000 started, 2000 done, 2000 succeeded, 0 failed, 0 errored, 0 timeout
```

Then three rounds, each going through every server in turn. The static runs send 20,000 requests; the proxied runs 4,000, since labapp is much slower than a file. `labapp-alone` sends the same requests to labapp directly, with no proxy at all:

```sh runnable
for round in 1 2 3; do
    echo "round $round: $(grep nr_throttled /sys/fs/cgroup/cpu.stat)"
    sh ~/lab/bench/run nginx-static http://static.example.test/1k.txt 20000 "$(cat /run/nginx.pid)"
    sh ~/lab/bench/run caddy-static http://static.example.test:8380/1k.txt 20000 "$(cat /var/lib/nlab/run/caddy.pid)"
    sh ~/lab/bench/run labapp-alone http://127.0.0.1:8081/bytes/1024 4000 "$(cat /var/lib/nlab/run/app1.pid)"
    sh ~/lab/bench/run nginx-proxy http://static.example.test/bytes/1024 4000 "$(cat /run/nginx.pid)"
    sh ~/lab/bench/run caddy-proxy http://static.example.test:8380/bytes/1024 4000 "$(cat /var/lib/nlab/run/caddy.pid)"
    sh ~/lab/bench/run haproxy-proxy http://static.example.test:8280/bytes/1024 4000 "$(cat /var/lib/nlab/run/haproxy.pid)"
    sh ~/lab/bench/run traefik-proxy http://static.example.test:8480/bytes/1024 4000 "$(cat /var/lib/nlab/run/traefik.pid)"
done; echo "after: $(grep nr_throttled /sys/fs/cgroup/cpu.stat)"
```

It prints each line as it goes. Sorted by name, so each product's three runs sit together:

```console runnable
$ sort -s -k1,1 ~/lab/bench/results.txt
caddy-proxy      2083.51 req/s  4000 succeeded  0 failed  (4096000) data  cpu 0.47 s
caddy-proxy      2140.02 req/s  4000 succeeded  0 failed  (4096000) data  cpu 0.45 s
caddy-proxy      2017.88 req/s  4000 succeeded  0 failed  (4096000) data  cpu 0.49 s
caddy-static     8215.63 req/s  20000 succeeded  0 failed  (20480000) data  cpu 2.21 s
caddy-static     8690.40 req/s  20000 succeeded  0 failed  (20480000) data  cpu 2.12 s
caddy-static     7944.71 req/s  20000 succeeded  0 failed  (20480000) data  cpu 2.30 s
haproxy-proxy    2201.37 req/s  4000 succeeded  0 failed  (4096000) data  cpu 0.12 s
haproxy-proxy    2175.90 req/s  4000 succeeded  0 failed  (4096000) data  cpu 0.13 s
haproxy-proxy    2236.12 req/s  4000 succeeded  0 failed  (4096000) data  cpu 0.12 s
labapp-alone     2158.64 req/s  4000 succeeded  0 failed  (4096000) data  cpu 1.69 s
labapp-alone     2097.25 req/s  4000 succeeded  0 failed  (4096000) data  cpu 1.73 s
labapp-alone     2201.80 req/s  4000 succeeded  0 failed  (4096000) data  cpu 1.66 s
nginx-proxy      2190.44 req/s  4000 succeeded  0 failed  (4096000) data  cpu 0.14 s
nginx-proxy      2229.06 req/s  4000 succeeded  0 failed  (4096000) data  cpu 0.13 s
nginx-proxy      2154.37 req/s  4000 succeeded  0 failed  (4096000) data  cpu 0.14 s
nginx-static    15102.33 req/s  20000 succeeded  0 failed  (20480000) data  cpu 0.71 s
nginx-static    14388.17 req/s  20000 succeeded  0 failed  (20480000) data  cpu 0.75 s
nginx-static    15560.92 req/s  20000 succeeded  0 failed  (20480000) data  cpu 0.69 s
traefik-proxy    1980.11 req/s  4000 succeeded  0 failed  (4096000) data  cpu 0.58 s
traefik-proxy    2032.46 req/s  4000 succeeded  0 failed  (4096000) data  cpu 0.55 s
traefik-proxy    1955.73 req/s  4000 succeeded  0 failed  (4096000) data  cpu 0.60 s
```
<!-- capture: every rate and cpu value comes from the node; the text below depends on (1) every run with 0 failed and the full data count, (2) the proxied rates all near labapp-alone's, (3) the static rates well above the proxied ones, (4) the proxies' cpu per run differing far more than their rates; check each and rewrite any sentence the capture contradicts -->

`sort -s -k1,1` sorts by the first field only and keeps each name's runs in the order they ran.

## Reading the results

**First, the counts.** Every run succeeded in full, with the exact byte count. A run with failures or the wrong `data` is not a slower result; it is a different job, and it is thrown out.

**The static half.** Both servers send a small file from the page cache. Read the spread of each product's three runs before reading the gap between products: a difference smaller than the spread has not been shown. Here the gap is larger than the spread, and the `cpu` column says why: the CPU time per run is the cost of the work, and it differs more than the rate. Caddy's Go runtime does more per request, and with one thread of Go code it runs out of CPU first. That is this job at this concurrency on this node; [[caddy-compared]] showed Caddy's own measurements and the published ones.
<!-- capture: nginx-static's rate above caddy-static's by more than either's spread, and its cpu per run lower; if the capture says otherwise, rewrite this paragraph -->

**The proxied half.** Every proxy delivers about the rate of `labapp-alone`. labapp is a small Python server with a thread per connection, and it, not the proxy, is the limit: each proxy spends most of the run waiting for it. Measured this way, the four proxies are equal, and a benchmark that stopped at the rate would say so. The `cpu` column is what tells them apart: the CPU each proxy burned to move the same 4,000 requests. That is the number that matters for capacity planning, because it says how many such back ends one CPU of proxy can front.
<!-- capture: proxied rates within roughly the spread of labapp-alone; cpu per proxied run ordered differently from the rates; quote the order the capture shows if the text names one -->

**Throttling.** If `nr_throttled` grew between the first and the last line, the node ran into its quota during the rounds, and every run that was going at that moment paused. That is one reason to take turns: the pauses fall on every product, not on one.
<!-- capture: whether nr_throttled grew during the rounds; say so either way -->

**What it does not say.** Nothing about latency under open load, TLS, HTTP/2, many back ends, large files, thousands of connections, or a machine where the load generator is elsewhere. Each of those changes the picture; the published benchmarks below tested some of them.

## Memory

A snapshot of what each server holds after the runs:

```console runnable
$ ps -C nginx,caddy,haproxy,traefik -o rss=,nlwp=,args= | cut -c1-90
  6140     1 nginx: master process /usr/sbin/nginx -c /etc/nginx/nginx.conf
  5372     1 nginx: worker process
 48212     7 caddy run --config /home/learner/lab/bench/Caddyfile --adapter caddyfile
 14836     1 haproxy -W -f /home/learner/lab/hap/bench.cfg
 21104     1 haproxy -W -f /home/learner/lab/hap/bench.cfg
 71564     8 traefik --configFile=/home/learner/lab/traefik/bench.yml
```
<!-- capture: rss and thread counts per process, and the nginx master's arguments, come from the node; the text depends only on nginx's processes being the smallest and each process of the Go servers having several threads -->

- **`rss`**: resident memory in kilobytes, the pages the process holds in RAM.
- **`nlwp`**: the number of threads. The Go servers have several although `GOMAXPROCS` is 1: it limits how many threads run Go code at once, while the runtime keeps others for system calls and garbage collection. HAProxy shows two processes, the master and its worker; `nbthread 1` holds the worker to one thread.

Idle memory says little about memory under load. [[caddy-compared]] showed the published numbers: at tens of thousands of connections, the gap between servers grows far beyond what an idle snapshot suggests.

## Published benchmarks

Read a published benchmark for its method before its numbers: the versions, the hardware, where the load generator ran, the load model, the concurrency, TLS or not, and who ran it.

- **tako.sh, June 2026,** [by the makers of a competing proxy](https://tako.sh/blog/tako-vs-envoy-caddy-haproxy-nginx-https-proxy-benchmarks/). HTTP/1.1 over TLS on a 2-vCPU virtual machine, with the load generator and a small Go application on the same machine; nginx 1.24.0, HAProxy 2.8.16, Envoy 1.38.0 and Caddy 2.11.3; a 10-second warm-up and 30 seconds measured. At 5,000 connections nginx delivered 17,698 responses with status 200 a second, HAProxy 17,050, Caddy 5,174 and Envoy 4,735; at 20,000 connections 40.70% of Envoy's answers had another status, and Caddy had 7.51% client errors. The author's own caveats: the machine was saturated in the heavy rows, and the setup is "closer to a practical VPS question" than a pure proxy test. Old versions of nginx and HAProxy, and a vendor with a stake.
- **tjll.net, 2022,** an independent blog that compared Caddy 2.5.2 and nginx on two cloud machines, read in [[caddy-compared]]: its results turned on nginx's `worker_processes` and on the number of clients.

Vendors' own benchmarks, such as those F5, HAProxy Technologies or the makers of a new proxy publish, are vendor sources: useful for the method, to be repeated before they are believed. And the best benchmark is still the one you run on your own traffic, on your own machines, with the configuration you will run.

```mistakes
- **Comparing servers with different thread counts.** `worker_processes auto`, `GOMAXPROCS` from the quota and HAProxy's default threads give each a different share of the CPU. Set them.
- **Measuring the back end and calling it the proxy.** When every proxy matches the back end's own rate, the proxy is not being measured; read its CPU time.
- **Counting runs that failed.** Check the succeeded and failed counts and the byte total before the rate.
- **One run per product, in a block.** A noisy minute lands on one product. Warm up, repeat, and take turns.
- **Reading a closed-load tool's numbers as user latency.** h2load's connections wait for each answer; real users keep arriving.
- **Quoting a published benchmark without its versions, hardware and author.**
```

## Practice

```quiz
id: mh-equal
question: "Every proxy in front of labapp showed about labapp's own rate. What does that tell you?"
options:
  - "The four proxies are equally fast"
  - text: "labapp is the limit, so the rate measures labapp; the proxies' CPU time per run is what tells them apart"
    correct: true
  - "h2load is broken"
  - "The proxies were not keeping connections open"
explain: "A proxy cannot deliver more than its back end serves. Its cost is the CPU it spends doing so."
```

```quiz
id: mh-turns
question: "Why does the lesson run the products in turn, round after round, instead of all of nginx's runs, then all of Caddy's?"
options:
  - "h2load cannot run the same URL twice in a row"
  - text: "The node shares a machine; taking turns spreads a noisy moment, or throttling, over every product instead of one"
    correct: true
  - "Caddy needs nginx's runs to warm up"
  - "It makes the runs shorter"
explain: "Interleaving does not remove noise; it keeps the noise from favouring one product."
```

```quiz
id: mh-gomaxprocs
question: "Caddy is started with `GOMAXPROCS=1`, yet `ps` shows it with seven threads. Why?"
options:
  - "GOMAXPROCS is ignored by Caddy"
  - text: "GOMAXPROCS limits how many threads run Go code at the same time; the runtime keeps other threads for system calls and garbage collection"
    correct: true
  - "Each connection gets a thread"
  - "nlab adds threads for logging"
explain: "One thread of Go code at a time is the counterpart of one nginx worker; the extra threads are mostly idle."
```

```quiz
id: mh-data
question: "A static run of 20,000 requests for the 1,024-byte file reports `20000 succeeded  0 failed  (12300000) data`. What do you do with it?"
options:
  - "Keep it: no request failed"
  - text: "Throw it out and find out why: the bytes should be 20,480,000, so the answers were some other page, such as a default server's"
    correct: true
  - "Average it with the other runs"
  - "Keep it but mark it as slower"
explain: "h2load counts every answer with a 2xx or 3xx status as succeeded, whatever its body. The byte count is the check that the job was the job."
```

```quiz
id: mh-published
question: "Which facts must you know before believing a published benchmark of web servers? Choose all that apply."
options:
  - text: "The versions and the configuration of each server"
    correct: true
  - text: "The hardware, and where the load generator ran"
    correct: true
  - text: "The load model and the concurrency"
    correct: true
  - text: "Who ran it, and what they sell"
    correct: true
  - "Only the requests per second"
explain: "The tako.sh test, for example, used nginx 1.24.0 on a saturated 2-vCPU machine and was published by a competing vendor."
```

```task
id: mh-angie
title: Measure Angie the same way
goal: |
  app1 runs, `~/lab/bench/site/1k.txt` and `~/lab/bench/run` are in place, and `~/lab/angie/angie.conf` includes `~/lab/angie/http.d/*.conf` (the setup prepared them all). Add Angie to the measurements:

  - Angie runs with **one worker process**, on port 8680, from `~/lab/angie/angie.conf` (`nlab start angie ~/lab/angie/angie.conf`).
  - In `~/lab/angie/http.d/bench.conf`, a server for `static.example.test` on 8680 serves `/1k.txt` from `/home/learner/lab/bench/site` and proxies `/bytes/` to app1 through an `upstream` group that keeps idle connections, with no access log.
  - After a warm-up, `~/lab/bench/results.txt` has at least **three clean runs** named `angie-static` (20,000 requests for `http://static.example.test:8680/1k.txt`) and three named `angie-proxy` (4,000 requests for `http://static.example.test:8680/bytes/1024`), recorded with `sh ~/lab/bench/run`.
hints:
  - "One worker: `sed -i 's/^worker_processes .*/worker_processes 1;/' ~/lab/angie/angie.conf`."
  - "Angie is a fork: do not count on nginx 1.29.7's defaults. Write `keepalive 16;` in the group and `proxy_http_version 1.1;` and `proxy_set_header Connection \"\";` in the location."
  - "Angie's PID for the script: `$(cat /var/lib/nlab/run/angie.pid)`."
  - "Check with `curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download} %header{x-app}\\n' http://static.example.test:8680/bytes/1024`."
setup: |
  nlab backends 1 > /dev/null
  @include shared/bench-files.sh
  @include shared/angie-main.sh
  rm -f /home/learner/lab/angie/http.d/*.conf
checks:
  - name: Angie runs one worker process
    run: |
      p=$(cat /var/lib/nlab/run/angie.pid 2>/dev/null)
      if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then echo "workers: $(ps --ppid "$p" -o args= | grep -c 'worker process')"; else echo "angie is not running"; fi
    expect: "workers: 1"
    within: 30
  - name: The file and the proxied answer are the same as on the other servers
    run: |
      a=$(curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download}' http://static.example.test:8680/1k.txt 2>&1)
      b=$(curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download} %header{x-app}' http://static.example.test:8680/bytes/1024 2>&1)
      echo "file: $a; proxied: $b"
    expect: "file: 200 1024; proxied: 200 1024 app1"
    within: 30
  - name: The bench server writes no access log
    run: |
      f=/var/log/angie/access.log
      before=$(wc -l < $f 2>/dev/null || echo 0)
      for n in 1 2 3; do curl -sS -m 10 -o /dev/null http://static.example.test:8680/1k.txt 2>/dev/null; done
      after=$(wc -l < $f 2>/dev/null || echo 0)
      if [ "$before" = "$after" ]; then echo "no new access log lines"; else echo "$((after - before)) new access log lines"; fi
    expect: no new access log lines
  - name: Three clean runs of each are recorded
    run: |
      f=/home/learner/lab/bench/results.txt
      s=$(awk '$1 == "angie-static" && $6 == 0 && $8 == "(20480000)"' $f 2>/dev/null | wc -l)
      p=$(awk '$1 == "angie-proxy" && $6 == 0 && $8 == "(4096000)"' $f 2>/dev/null | wc -l)
      if [ "$s" -ge 3 ] && [ "$p" -ge 3 ]; then echo "three clean runs of each"; else echo "clean runs: angie-static $s, angie-proxy $p"; fi
    expect: three clean runs of each
solution: |
  sed -i 's/^worker_processes .*/worker_processes 1;/' ~/lab/angie/angie.conf
  tee ~/lab/angie/http.d/bench.conf > /dev/null <<'EOF'
  upstream bench_app {
      server 127.0.0.1:8081;
      keepalive 16;
  }

  server {
      listen 8680;
      server_name static.example.test;
      root /home/learner/lab/bench/site;
      access_log off;

      location /bytes/ {
          proxy_pass http://bench_app;
          proxy_http_version 1.1;
          proxy_set_header Connection "";
      }
  }
  EOF
  angie -t -c ~/lab/angie/angie.conf && nlab start angie ~/lab/angie/angie.conf
  i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test:8680/1k.txt)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  h2load --h1 -n 2000 -c 20 http://static.example.test:8680/1k.txt > /dev/null
  h2load --h1 -n 2000 -c 20 http://static.example.test:8680/bytes/1024 > /dev/null
  for round in 1 2 3; do sh ~/lab/bench/run angie-static http://static.example.test:8680/1k.txt 20000 "$(cat /var/lib/nlab/run/angie.pid)"; sh ~/lab/bench/run angie-proxy http://static.example.test:8680/bytes/1024 4000 "$(cat /var/lib/nlab/run/angie.pid)"; done
```
