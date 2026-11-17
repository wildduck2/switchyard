---
id: prometheus-exporter
title: "Prometheus metrics from stub_status"
summary: "Prometheus pulls numbers from an HTTP endpoint on a schedule, and nginx does not speak its format, so an exporter translates. Run prometheus-nginx-exporter against a stub_status page, read the exposition format and each nginx_ metric, watch the counters move under load, see nginx_up drop to 0 when a scrape fails, label the series, and know what a Prometheus server, PromQL's rate() and alerts add on top."
minutes: 35
objectives:
  - "Explain Prometheus's pull model, and why nginx needs an exporter"
  - "Find what the prometheus-nginx-exporter package installs, and its main flags"
  - "Run the exporter as yourself on 127.0.0.1:9113 against a stub_status page, and wait for it with a bound"
  - "Read the exposition format: `# HELP`, `# TYPE`, names, labels and values"
  - "Name every `nginx_` metric, its type and the stub_status field it comes from"
  - "Read `nginx_up 0` and the exporter's error when a scrape fails"
  - "Add a constant label, and say what `rate()`, `irate()`, `increase()` and an alert add in a Prometheus server"
sources:
  - title: "NGINX Prometheus Exporter (README)"
    url: https://github.com/nginx/nginx-prometheus-exporter
  - title: "Prometheus: Exposition formats"
    url: https://prometheus.io/docs/instrumenting/exposition_formats/
  - title: "Prometheus: Query functions"
    url: https://prometheus.io/docs/prometheus/latest/querying/functions/
  - title: "Ubuntu resolute: files in prometheus-nginx-exporter"
    url: https://packages.ubuntu.com/resolute/amd64/prometheus-nginx-exporter/filelist
  - title: "nginx: Module ngx_http_stub_status_module"
    url: https://nginx.org/en/docs/http/ngx_http_stub_status_module.html
resources:
  - title: "nginx-prometheus-exporter: the stub_status collector (collector/nginx.go)"
    url: https://github.com/nginx/nginx-prometheus-exporter/blob/main/collector/nginx.go
    kind: reference
    note: "Fifty lines that turn the seven stub_status numbers into metrics, and set nginx_up."
---

## Pull, not push

**Prometheus** is the usual home for numbers like these. A Prometheus server keeps a list of **targets**, HTTP endpoints, and every scrape interval (15 or 30 seconds is common) it sends each one a `GET` and stores what comes back, a list of named numbers, each with the time it was read. A stored sequence of readings is a **time series**; PromQL, its query language, turns them into rates and averages, Grafana draws them, and Alertmanager sends the alerts rules raise. Prometheus pulls; nothing is pushed to it.

nginx does not answer in Prometheus's format, so something has to read `stub_status` and translate. That is an **exporter**: a small server that, each time it is scraped, fetches the page, converts each field into a metric and answers. NGINX's own is `nginx-prometheus-exporter` ([README](https://github.com/nginx/nginx-prometheus-exporter)), and Ubuntu packages it as `prometheus-nginx-exporter`, which the lab has installed. Nothing starts it: you run it in this lesson.

```console runnable
$ dpkg -L prometheus-nginx-exporter | grep -E '^/(etc|usr/bin)/'
/etc/default/prometheus-nginx-exporter
/etc/init.d/prometheus-nginx-exporter
/etc/logrotate.d/prometheus-nginx-exporter
/usr/bin/prometheus-nginx-exporter
```

`dpkg -L` lists the files a package installed. The program is `/usr/bin/prometheus-nginx-exporter`; on a real server, Ubuntu's systemd unit (also in the package, `/usr/lib/systemd/system/prometheus-nginx-exporter.service`) runs it in the background with the flags written in `/etc/default/prometheus-nginx-exporter`, and the logrotate file rotates its log. The lab has no systemd, so you start it by hand.

```console runnable
$ prometheus-nginx-exporter --version 2>&1 | head -n 1
nginx-prometheus-exporter, version 1.5.1 (branch: , revision: )
```
<!-- capture: the version line of Ubuntu's build -->

The flags this lesson uses, from the README:

| Flag | Default | What it sets |
| --- | --- | --- |
| `--nginx.scrape-uri` | `http://127.0.0.1:8080/stub_status` | Where the page is; an `http://` or `https://` URL, or `unix:/path/to.sock:/stub_status`. Repeatable |
| `--web.listen-address` | `:9113` | Where the exporter itself listens; `:9113` means every address |
| `--web.telemetry-path` | `/metrics` | The path Prometheus scrapes |
| `--nginx.timeout` | `5s` | How long one fetch of the page may take |
| `--prometheus.const-label` | none | `label=value`, added to every metric. Repeatable |
| `--web.config.file` | none | A file that turns on TLS or basic authentication for the exporter's own endpoint |
| `--nginx.plus` | off | Read NGINX Plus's API instead of `stub_status` |
| `--log.level`, `--log.format` | `info`, `logfmt` | Its own log, on standard error |

```console runnable
$ prometheus-nginx-exporter --help 2>&1 | grep -E -- '--(nginx\.scrape-uri|web\.listen-address|prometheus\.const-label)'
      --nginx.scrape-uri=http://127.0.0.1:8080/stub_status ...
      --web.listen-address=:9113 ...
      --prometheus.const-label=PROMETHEUS.CONST-LABEL ...
```
<!-- capture: the three help lines of Ubuntu's build; check that the flags match the README -->

## A page to read

The exporter needs a `stub_status` page, at the address it expects by default:

```sh runnable
sudo tee /etc/nginx/conf.d/status.conf > /dev/null <<'EOF'
server {
    listen      127.0.0.1:8080;
    access_log  off;

    location = /stub_status {
        stub_status;
        allow  127.0.0.1;
        deny   all;
    }
    location / {
        return  404;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 -o /dev/null http://127.0.0.1:8080/stub_status 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8080/stub_status
Active connections: 1
server accepts handled requests
 4 4 4
Reading: 0 Writing: 1 Waiting: 0
```
<!-- capture: the page; the counters vary -->

## Running the exporter

```console runnable
$ setsid -f prometheus-nginx-exporter --nginx.scrape-uri=http://127.0.0.1:8080/stub_status --web.listen-address=127.0.0.1:9113 > ~/lab/exporter.log 2>&1; i=0; until curl -sS -m 2 -o /dev/null http://127.0.0.1:9113/metrics 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; cat ~/lab/exporter.log
time=2026-11-17T10:00:00.000Z level=INFO source=exporter.go:123 msg=nginx-prometheus-exporter version="(version=1.5.1, branch=, revision=)"
time=2026-11-17T10:00:00.000Z level=INFO source=exporter.go:124 msg="build context" build_context="(go=go1.24.4, platform=linux/amd64, user=, date=, tags=unknown)"
time=2026-11-17T10:00:00.001Z level=INFO source=tls_config.go:347 msg="Listening on" address=127.0.0.1:9113
time=2026-11-17T10:00:00.001Z level=INFO source=tls_config.go:350 msg="TLS is disabled." http2=false address=127.0.0.1:9113
```
<!-- capture: the exporter's start-up lines; their exact text, sources and versions -->

- **`setsid -f`** starts the program in a new session, in the background, so it keeps running when this command returns and is not tied to the terminal. Its output goes to `~/lab/exporter.log`.
- **`--web.listen-address=127.0.0.1:9113`**: the default, `:9113`, would let any machine that can reach this one read the metrics.
- **The loop** waits, ten seconds at most, until `/metrics` answers.
- **The log** says what started and where it listens. It does not say whether nginx is reachable: the exporter does not contact nginx at start, only when it is scraped.

## The exposition format

`/metrics` answers in Prometheus's **text exposition format**: for each metric a `# HELP` line with its description, a `# TYPE` line with its type, then one line per series, the name, optional labels in braces, and the value ([exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/)). The answer also holds the exporter's own Go runtime metrics, so filter for `nginx_`:

```console runnable
$ curl -sS -m 10 http://127.0.0.1:9113/metrics | grep -E '^(# (HELP|TYPE) )?nginx_'
# HELP nginx_connections_accepted Accepted client connections
# TYPE nginx_connections_accepted counter
nginx_connections_accepted 6
# HELP nginx_connections_active Active client connections
# TYPE nginx_connections_active gauge
nginx_connections_active 1
# HELP nginx_connections_handled Handled client connections
# TYPE nginx_connections_handled counter
nginx_connections_handled 6
# HELP nginx_connections_reading Connections where NGINX is reading the request header
# TYPE nginx_connections_reading gauge
nginx_connections_reading 0
# HELP nginx_connections_waiting Idle client connections
# TYPE nginx_connections_waiting gauge
nginx_connections_waiting 0
# HELP nginx_connections_writing Connections where NGINX is writing the response back to the client
# TYPE nginx_connections_writing gauge
nginx_connections_writing 1
# HELP nginx_exporter_build_info A metric with a constant '1' value labeled by version, revision, branch, goversion from which nginx_exporter was built, and the goos and goarch for the build.
# TYPE nginx_exporter_build_info gauge
nginx_exporter_build_info{branch="",goarch="amd64",goos="linux",goversion="go1.24.4",revision="",tags="unknown",version="1.5.1"} 1
# HELP nginx_http_requests_total Total http requests
# TYPE nginx_http_requests_total counter
nginx_http_requests_total 6
# HELP nginx_up Status of the last metric scrape
# TYPE nginx_up gauge
nginx_up 1
```
<!-- capture: the nginx_ lines; HELP texts, build_info labels; the values vary -->

Each `stub_status` field became one metric:

| Metric | Type | From |
| --- | --- | --- |
| `nginx_connections_accepted` | counter | accepts |
| `nginx_connections_handled` | counter | handled |
| `nginx_http_requests_total` | counter | requests |
| `nginx_connections_active` | gauge | Active connections |
| `nginx_connections_reading` | gauge | Reading |
| `nginx_connections_writing` | gauge | Writing |
| `nginx_connections_waiting` | gauge | Waiting |
| `nginx_up` | gauge | 1 when the last fetch of the page worked, 0 when it failed |
| `nginx_exporter_build_info` | gauge | always 1; its labels say which exporter build this is |

A **counter** only rises (and restarts at zero when the process behind it does); a **gauge** goes up and down. Prometheus's naming convention ends counters in `_total`, which `nginx_http_requests_total` follows and the two connection counters, older names, do not. `nginx_connections_writing 1` is the exporter's own request: it reads the page over HTTP, and that request is in Writing while nginx answers it.

The rest of the answer, `go_*`, `process_*` and `promhttp_*`, describes the exporter itself: its memory, its threads, how many times it was scraped.

## Every scrape is a request

The exporter fetches the page once per scrape, so it moves the counters it reports:

```console runnable
$ for n in 1 2 3; do curl -sS -m 10 http://127.0.0.1:9113/metrics | grep -E '^nginx_(http_requests_total|connections_accepted) '; done
nginx_connections_accepted 7
nginx_http_requests_total 7
nginx_connections_accepted 7
nginx_http_requests_total 8
nginx_connections_accepted 7
nginx_http_requests_total 9
```
<!-- capture: requests rises by one per scrape; whether accepted stays still (the exporter keeping its connection open) -->

`nginx_http_requests_total` rises by one per scrape. `nginx_connections_accepted` may stand still: the exporter keeps its connection to nginx open between scrapes (HTTP keepalive), and nginx keeps an idle connection for `keepalive_timeout`, 65 seconds in the stock configuration, longer than any normal scrape interval. A Prometheus server scraping every 15 seconds adds four requests a minute, which disappears in any real traffic but shows on an idle lab.

Real traffic: `hey` sends 2,000 requests, 20 at a time, to the default site.

```console runnable
$ curl -sS -m 10 http://127.0.0.1:9113/metrics | grep '^nginx_http_requests_total'; hey -n 2000 -c 20 http://127.0.0.1/ | grep -E '^\s+\['; curl -sS -m 10 http://127.0.0.1:9113/metrics | grep -E '^nginx_(http_requests_total|connections_(accepted|handled)) '
nginx_http_requests_total 10
  [200]	2000 responses
nginx_connections_accepted 28
nginx_connections_handled 28
nginx_http_requests_total 2011
```
<!-- capture: requests rose by 2001 (hey's 2000 and the scrape); accepted rose by about 20 (hey keeps its 20 connections open) -->

Requests rose by 2,001: `hey`'s 2,000 and the second scrape. Connections rose by about 20, because `hey` keeps each of its 20 connections open for all its requests: about 100 requests per connection. `accepted` and `handled` are still equal.

## From counters to rates

A Prometheus server stores each reading with its time, and PromQL does the arithmetic ([functions](https://prometheus.io/docs/prometheus/latest/querying/functions/)). These are queries you type into Prometheus or Grafana, not commands for the lab:

```text
rate(nginx_http_requests_total[5m])
irate(nginx_http_requests_total[5m])
increase(nginx_http_requests_total[1h])
rate(nginx_http_requests_total[5m]) / rate(nginx_connections_accepted[5m])
increase(nginx_connections_accepted[5m]) - increase(nginx_connections_handled[5m]) > 0
nginx_up == 0
```

- **`rate(c[5m])`**: the average increase per second over the last five minutes. "Breaks in monotonicity (such as counter resets due to target restarts) are automatically adjusted for", so a restarted nginx, whose counters fall to zero, does not show as a huge negative rate. This is the request rate graph of every nginx dashboard.
- **`irate(c[5m])`**: from the last two samples only; jumpy, for fast-moving graphs.
- **`increase(c[1h])`**: how much the counter rose in the window, requests per hour.
- **The ratio**: requests per connection, how much keepalive is doing.
- **The difference**: connections accepted and dropped for lack of room in the last five minutes, an alert rule.
- **`nginx_up == 0`**: the exporter is running but cannot read nginx. Prometheus adds its own `up` metric for every target, 0 when it cannot scrape the exporter at all; an alert on each covers both failures.

A gauge needs no `rate()`: `nginx_connections_active` is read as it is, or averaged with `avg_over_time()`.

The Prometheus side, in the server's `prometheus.yml`, is a target per exporter. On a real network the exporter listens on the machine's private address, here a documentation address:

```yaml
scrape_configs:
  - job_name: nginx
    scrape_interval: 15s
    static_configs:
      - targets: ['192.0.2.10:9113']
```

Prometheus adds a `job` and an `instance` label to every series it scrapes, so the same metric from ten nginx servers stays ten series.

What the exporter cannot give you is anything per request: no status codes, no latency, no per-site or per-back-end numbers, because `stub_status` has none. Those come from the access log, in the next two lessons, or from NGINX Plus's API, which the exporter reads with `--nginx.plus` and turns into `nginxplus_` metrics. HAProxy, by comparison, has a Prometheus exporter built in, with per-back-end metrics ([[haproxy-compared]]).

## When a scrape fails

A second exporter on port 9114, pointed at a path that answers 404:

```console runnable
$ setsid -f prometheus-nginx-exporter --nginx.scrape-uri=http://127.0.0.1:8080/nope --web.listen-address=127.0.0.1:9114 > ~/lab/exporter-bad.log 2>&1; i=0; until curl -sS -m 2 -o /dev/null http://127.0.0.1:9114/metrics 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:9114/metrics | grep '^nginx_'; tail -n 1 ~/lab/exporter-bad.log
nginx_exporter_build_info{branch="",goarch="amd64",goos="linux",goversion="go1.24.4",revision="",tags="unknown",version="1.5.1"} 1
nginx_up 0
time=2026-11-17T10:03:00.000Z level=ERROR source=nginx.go:65 msg="error getting stats" uri=http://127.0.0.1:8080/nope error="failed to get http://127.0.0.1:8080/nope: expected 200 response, got 404"
```
<!-- capture: only build_info and nginx_up 0; the error line's exact text -->

The scrape still answered 200, so Prometheus's own `up` for this target is 1, but the nginx metrics are missing and `nginx_up` is 0. The exporter's log says why, once per scrape. A wrong port, nginx stopped, or the `deny all` from another address look the same, with a different error. That is why an alert watches `nginx_up`, not only `up`.

```console runnable
$ pkill -f 'listen-address=127.0.0.1:9114'; i=0; while ss -Hltn '( sport = :9114 )' | grep -q . && [ $i -lt 20 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn '( sport = :9114 )' | wc -l
0
```

`pkill -f` matches the whole command line, so it stops the second exporter and leaves the first.

## A constant label

`--prometheus.const-label` adds a label to every metric the exporter makes: something the exporter knows and Prometheus cannot see, such as which site or role this nginx serves.

```console runnable
$ pkill -x prometheus-ngin; i=0; while ss -Hltn '( sport = :9113 )' | grep -q . && [ $i -lt 20 ]; do i=$((i+1)); sleep 0.25; done; setsid -f prometheus-nginx-exporter --nginx.scrape-uri=http://127.0.0.1:8080/stub_status --web.listen-address=127.0.0.1:9113 --prometheus.const-label role=edge > ~/lab/exporter.log 2>&1; i=0; until curl -sS -m 2 -o /dev/null http://127.0.0.1:9113/metrics 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:9113/metrics | grep -E '^nginx_(up|http_requests_total)'
nginx_http_requests_total{role="edge"} 2013
nginx_up{role="edge"} 1
```
<!-- capture: both lines carry role="edge" -->

- **`pkill -x prometheus-ngin`**: `-x` matches the process name exactly, and Linux keeps only the first 15 characters of a process name, so `prometheus-nginx-exporter` is `prometheus-ngin` to `pkill` and `ps`. The full name would match nothing.
- **The `while` loop** waits until port 9113 is free before starting the new one.

With several `--nginx.scrape-uri` flags, one exporter reads several nginx servers and adds an `addr` label with each one's address. One exporter beside each nginx is the usual layout, so a failed machine takes only its own exporter with it.

## Running it for real

- **Where**: on the nginx machine, scraping `stub_status` on 127.0.0.1 or a UNIX socket, and listening where the Prometheus server can reach it, on a private address, never a public one.
- **Securing it**: `--web.config.file` names a YAML file in the Prometheus exporter-toolkit format that turns on TLS and basic authentication for `/metrics`; or a firewall that lets only the Prometheus server in.
- **As a service**: Ubuntu's unit and `/etc/default/prometheus-nginx-exporter` on a server with systemd; NGINX's container image, `nginx/nginx-prometheus-exporter`, as a sidecar beside an nginx container ([[nginx-in-containers]]).
- **Its own health**: `promhttp_metric_handler_requests_total` counts its scrapes, and Prometheus's `up` says whether it answers.

Stop the exporter now. The lab's reset between lessons stops what `nlab` started, not this program, so a forgotten exporter keeps running into the next lesson:

```console runnable
$ pkill -x prometheus-ngin; i=0; while ss -Hltn '( sport = :9113 )' | grep -q . && [ $i -lt 20 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn '( sport = :9113 )' | wc -l
0
```

```mistakes
- **Leaving the exporter on `:9113`.** The default listens on every address; give it 127.0.0.1 or the private address Prometheus uses.
- **Alerting on `up` alone.** The exporter can answer while nginx is down; `nginx_up` says whether it read nginx.
- **Graphing a counter as it is.** `nginx_http_requests_total` only rises; graph `rate()` of it.
- **Expecting status codes or latency from the exporter.** `stub_status` has neither; they come from the logs or traces.
- **Stopping it with `pkill -x prometheus-nginx-exporter`.** Process names are cut at 15 characters; that matches nothing.
- **Counting the exporter's scrapes as traffic.** Each scrape is a request to nginx; on an idle server they are all the requests there are.
```

## Practice

```quiz
id: pe-pull
question: "How do the numbers get from nginx into a Prometheus server?"
options:
  - text: "Prometheus sends a GET to the exporter's /metrics on a schedule; the exporter fetches stub_status at that moment and converts it"
    correct: true
  - text: "nginx pushes them to Prometheus every few seconds"
    why: "Prometheus pulls; nginx does not know it exists."
  - text: "The exporter reads nginx's shared memory directly"
    why: "It reads the stub_status page over HTTP."
  - text: "Prometheus reads the access log"
explain: "No scrape, no fetch: the exporter keeps no history of its own."
```

```quiz
id: pe-up
question: "Prometheus shows `up` = 1 for the exporter's target and `nginx_up` = 0. What is wrong?"
options:
  - text: "The exporter is running and answering, but its last fetch of the stub_status page failed"
    correct: true
  - text: "The exporter is down"
    why: "Then Prometheus could not scrape it, and `up` would be 0."
  - text: "Nothing: 0 means no errors"
  - text: "nginx is overloaded"
    why: "A busy nginx still answers the page; the exporter's log says why the fetch failed."
explain: "A wrong URI, nginx stopped, or a `deny` look the same here."
```

```quiz
id: pe-types
question: "Which of these exporter metrics are counters?"
options:
  - text: "`nginx_http_requests_total`"
    correct: true
  - text: "`nginx_connections_accepted`"
    correct: true
  - text: "`nginx_connections_active`"
    why: "A gauge."
  - text: "`nginx_connections_waiting`"
    why: "A gauge."
explain: "`nginx_connections_handled` is the third counter."
```

```quiz
id: pe-rate
question: "nginx restarts and `nginx_http_requests_total` falls from 900,000 to 12. What does `rate(nginx_http_requests_total[5m])` show?"
options:
  - text: "A normal rate: rate() treats a drop in a counter as a reset and adjusts for it"
    correct: true
  - text: "A large negative rate for five minutes"
  - text: "Nothing until the counter passes 900,000 again"
explain: "That is why counters are graphed through rate() or increase(), never as they are."
```

```quiz
id: pe-pkill
question: "Why does `pkill -x prometheus-nginx-exporter` stop nothing?"
options:
  - text: "Linux keeps 15 characters of a process name, so the process is named `prometheus-ngin`"
    correct: true
  - text: "The exporter ignores SIGTERM"
  - text: "`-x` needs a full path"
  - text: "Only root can signal it"
    why: "It runs as you."
explain: "`pkill -x prometheus-ngin`, or `pkill -f` with a pattern from its command line."
```

```command
id: pe-cmd-up
question: "With the exporter on 127.0.0.1:9113, print only the lines of its answer that start with `nginx_up`."
accept:
  - curl -sS -m 10 http://127.0.0.1:9113/metrics | grep ^nginx_up
pattern: '^curl( -[a-zA-Z]+| -m [0-9]+)* (http://)?127\.0\.0\.1:9113/metrics \| grep (-E )?[''"]?\^nginx_up[''"]?$'
placeholder: curl … | grep …
explain: "`^` anchors at the start of the line, so the `# HELP` and `# TYPE` lines do not match."
```

```task
id: pe-run
title: An exporter with a site label
goal: |
  The setup publishes `stub_status` at `http://127.0.0.1:8080/stub_status` and stops any exporter that is running. Run `prometheus-nginx-exporter` as yourself, in the background, so that:

  - it reads that page;
  - it listens on 127.0.0.1 port 9113 only;
  - every metric it makes carries the label `site="lab"`.
setup: |
  pkill -x prometheus-ngin 2>/dev/null || true
  sudo tee /etc/nginx/conf.d/status.conf > /dev/null <<'EOF'
  server {
      listen      127.0.0.1:8080;
      access_log  off;

      location = /stub_status {
          stub_status;
          allow  127.0.0.1;
          deny   all;
      }
      location / {
          return  404;
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
  i=0; while ss -Hltn '( sport = :9113 )' | grep -q . && [ $i -lt 20 ]; do i=$((i+1)); sleep 0.25; done
hints:
  - "`setsid -f prometheus-nginx-exporter --nginx.scrape-uri=... --web.listen-address=... > ~/lab/exporter.log 2>&1`"
  - "`--prometheus.const-label site=lab`"
checks:
  - name: The exporter reads nginx and labels the metrics
    run: curl -sS -m 5 http://127.0.0.1:9113/metrics 2>&1 | grep -E '^nginx_up' || echo "no nginx_up on 127.0.0.1:9113"
    expect: 'nginx_up{site="lab"} 1'
    within: 30
  - name: The request counter rises between two scrapes
    run: |
      a=$(curl -sS -m 5 http://127.0.0.1:9113/metrics | awk '/^nginx_http_requests_total/ { print $2 }')
      b=$(curl -sS -m 5 http://127.0.0.1:9113/metrics | awk '/^nginx_http_requests_total/ { print $2 }')
      awk -v a="$a" -v b="$b" 'BEGIN { if (a != "" && b + 0 > a + 0) print "rising"; else print "first " a ", then " b }'
    expect: rising
  - name: Port 9113 listens on 127.0.0.1 only
    run: ss -Hltn '( sport = :9113 )' | awk '{print $4}' | sort -u
    expect: 127.0.0.1:9113
solution: |
  setsid -f prometheus-nginx-exporter --nginx.scrape-uri=http://127.0.0.1:8080/stub_status --web.listen-address=127.0.0.1:9113 --prometheus.const-label site=lab > ~/lab/exporter.log 2>&1
```
