---
id: metrics-from-logs
title: "Metrics from the logs"
summary: "stub_status has no status codes, no latency and no per-site numbers; the access log has all three for every request. Compute request rate, error ratio, latency percentiles, per-back-end counts and the cache hit ratio from a JSON log with jq, count the error log by level and message, name the tools that do the same continuously, and know where syslog, rotation with USR1, sampling and the debug log fit and what each costs."
minutes: 35
objectives:
  - "Explain why open-source nginx's request metrics come from its access log"
  - "Compute request rate, status classes, the 5xx ratio, nearest-rank percentiles, per-back-end counts and the cache hit ratio with jq"
  - "Count the error log by level and by message, and find hidden retries in the access log"
  - "Name mtail, Grafana Loki, Vector, Fluent Bit, the OpenTelemetry Collector's filelog receiver and GoAccess, and what each does with a log"
  - "Say where buffering, sampling with `if=`, syslog and rotation with USR1 fit"
  - "Name the `error_log` levels, and say what the debug log, `nginx-debug` and `debug_connection` cost"
sources:
  - title: "nginx: Module ngx_http_log_module"
    url: https://nginx.org/en/docs/http/ngx_http_log_module.html
  - title: "nginx: error_log"
    url: https://nginx.org/en/docs/ngx_core_module.html#error_log
  - title: "nginx: A debugging log"
    url: https://nginx.org/en/docs/debugging_log.html
  - title: "nginx: Logging to syslog"
    url: https://nginx.org/en/docs/syslog.html
  - title: "nginx: Controlling nginx (log rotation)"
    url: https://nginx.org/en/docs/control.html
  - title: "jq 1.8 manual"
    url: https://jqlang.org/manual/
---

## The log is the richest source

`stub_status` counts connections and requests for the whole server. It cannot say how many requests failed, how long they took, which site they were for or which back end answered. The access log can, for every request: [[logging]] made it JSON, and the previous lesson put every clock into it. Turned into numbers over time, it gives the three that matter most for a service, often called **RED**:

- **Rate**: requests per second, overall and per route.
- **Errors**: the share of requests that failed, usually 5xx.
- **Duration**: how long requests took, as percentiles, not averages.

NGINX Plus counts much of this in shared memory and serves it from its `api` module. Open-source nginx writes the facts and leaves the counting to whatever reads the log. This lesson does that counting by hand with jq, to see what the tools that do it continuously compute.

## A log with traffic in it

Two back ends behind one group, a cached location, and a JSON format with the fields the counting needs:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
log_format  metrics  escape=json
    '{"msec":$msec,"host":"$host","method":"$request_method","uri":"$uri",'
    '"status":$status,"bytes":$body_bytes_sent,"request_time":$request_time,'
    '"upstream_addr":"$upstream_addr","upstream_status":"$upstream_status",'
    '"upstream_response_time":"$upstream_response_time",'
    '"upstream_cache_status":"$upstream_cache_status"}';

upstream apps {
    server  127.0.0.1:8081;
    server  127.0.0.1:8082;
}

proxy_cache_path  /var/cache/nginx/metrics  levels=1:2  keys_zone=metrics:1m  max_size=10m;

server {
    listen       80;
    server_name  api.example.test;
    access_log   /var/log/nginx/api.json  metrics;

    location /app/ {
        proxy_pass  http://apps/;
    }
    location /cached/ {
        proxy_cache  metrics;
        proxy_pass   http://apps/;
    }
}
EOF
```

The format logs `$uri`, the path without the query string, so `/app/slow?s=1` and `/app/slow?s=2` count as one route. A metric needs a small set of values to group by; a field with a new value on every request (the full URI with its query, a client address, a request ID) belongs in the log but never in a metric label.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until { curl -sS -m 2 -o /dev/null http://api.example.test/app/; [ -s /var/log/nginx/api.json ]; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo ready
ready
```

Traffic of five kinds: plain requests, two kinds of error, slow requests and cacheable ones. `hey -n N -c C` sends N requests, C at a time, and prints a count per status:

```console runnable
$ hey -n 300 -c 10 http://api.example.test/app/ | grep -E '^\s+\['; hey -n 30 -c 3 http://api.example.test/app/status/503 | grep -E '^\s+\['; hey -n 20 -c 2 http://api.example.test/app/status/404 | grep -E '^\s+\['
  [200]	300 responses
  [503]	30 responses
  [404]	20 responses

$ hey -n 20 -c 5 'http://api.example.test/app/slow?s=1' | grep -E '^\s+\['; hey -n 100 -c 5 'http://api.example.test/cached/cache?max_age=60' | grep -E '^\s+\['; wc -l < /var/log/nginx/api.json
  [200]	20 responses
  [200]	100 responses
471
```
<!-- capture: hey's counts (exact), and the line count (470 plus the wait loop's requests) -->

## Rate

Requests per second is a count of lines per second of `$msec`. `floor` drops the milliseconds, and `uniq -c` counts the lines of each second:

```console runnable
$ jq -r '.msec | floor' /var/log/nginx/api.json | uniq -c | sort -rn | head -n 3
    330 1794910800
     70 1794910801
     51 1794910802
```
<!-- capture: the busiest seconds; counts and times vary -->

The busiest second and how many requests it had. A Prometheus counter built from the log would be the same thing as `rate()` over a window: requests counted, divided by seconds.

## Errors

Status classes, and the share of 5xx:

```console runnable
$ jq -r '"\(.status / 100 | floor)xx"' /var/log/nginx/api.json | sort | uniq -c
    421 2xx
     20 4xx
     30 5xx

$ jq -s '(map(select(.status >= 500)) | length) / length * 10000 | round / 100' /var/log/nginx/api.json
6.37
```
<!-- capture: the class counts (4xx and 5xx exact) and the percentage -->

- **`.status / 100 | floor`** turns 503 into 5, and the string template adds `xx`.
- **`-s`** reads every line into one array, so `length` is the number of requests; `map(select(...))` keeps the 5xx ones. `* 10000 | round / 100` makes a percentage with two decimals.

The error rate usually alerted on is 5xx only: a 404 is often the client's mistake, a 503 is yours. Here labapp answered the 503 itself and nginx passed it on, which `upstream_status` confirms; a 502 or 504 with an empty or failed `upstream_status` would be nginx's own.

## Duration: percentiles

An average hides what matters: 20 one-second requests among 450 fast ones average 50 ms, which describes no request at all. **Percentiles** do better. The p95 is the time within which 95 % of requests finished; the p99, 99 %. The **nearest-rank** way: sort the times, take the value at position ⌈p/100 × N⌉, counting from 1.

```console runnable
$ jq -s 'map(.request_time) | sort | . as $t | [50, 95, 99] | map({"p\(.)": $t[((. / 100 * ($t | length)) | ceil) - 1]}) | add' /var/log/nginx/api.json
{
  "p50": 0.001,
  "p95": 1.001,
  "p99": 1.003
}
```
<!-- capture: p50 a few ms, p95 and p99 near 1 s (the slow requests are about 4 % of the lines) -->

- **`. as $t`** keeps the sorted array in `$t`, then `[50, 95, 99] | map(...)` runs once per percentile, with `.` the percentile.
- **`$t[(... | ceil) - 1]`** is the nearest rank; jq arrays count from 0, hence the `- 1`.
- **`add`** merges the three small objects into one.

The median is a millisecond, the p95 a second: one request in 25 was slow, and only the high percentiles show it. Two rules when percentiles become metrics: a p95 per server cannot be averaged into a p95 for all servers, so metric systems store **histograms** (counts per range of durations, which can be added up) and compute percentiles from them; and as the previous lesson showed, a percentile of `request_time` includes cache hits and slow clients, while one of `upstream_response_time` covers only the back end.

## Per back end, and the cache

```console runnable
$ jq -r 'select(.upstream_addr != "") | .upstream_addr' /var/log/nginx/api.json | sort | uniq -c
    227 127.0.0.1:8081
    226 127.0.0.1:8082

$ jq -s 'map(select(.upstream_cache_status != "")) | (map(select(.upstream_cache_status == "HIT")) | length) / length' /var/log/nginx/api.json
0.95
```
<!-- capture: the two back ends near half each; the hit ratio (about 0.95: the first few requests at -c 5 can all miss) -->

Round robin split the proxied requests between the two back ends. The hit ratio is counted over the requests that went through the cache, those with a cache status at all. The first five `hey` requests may all miss at once, since nothing stops several misses for the same key going to the back end together (`proxy_cache_lock` does, [[caching-in-depth]]).

## Retries and the error log

A back end goes away during traffic:

```console runnable
$ nlab kill app2; hey -n 50 -c 5 http://api.example.test/app/ | grep -E '^\s+\['; nlab revive app2
app2 stopped
  [200]	50 responses
app2 on http://127.0.0.1:8082
```

Clients saw 50 successes. The access log saw the retries:

```console runnable
$ jq -r 'select(.upstream_status | contains(",")) | "\(.upstream_status) \(.upstream_addr)"' /var/log/nginx/api.json | sort | uniq -c
      2 502, 200 127.0.0.1:8082, 127.0.0.1:8081
```
<!-- capture: a few lines (one per worker that tried app2 before marking it down) -->

Few, because after its first failure a server is marked unavailable for `fail_timeout`, 10 seconds by default, and skipped ([[health-failover-and-affinity]]). The error log says the rest. Its third field is the level, so counting by level is one `awk`:

```console runnable
$ awk '{print $3}' /var/log/nginx/error.log | sort | uniq -c
      2 [error]
     14 [notice]
      2 [warn]

$ grep -oE 'connect\(\) failed \([0-9]+: [^)]+\)|upstream server temporarily disabled|no live upstreams|upstream timed out' /var/log/nginx/error.log | sort | uniq -c
      2 connect() failed (111: Connection refused)
      2 upstream server temporarily disabled
```
<!-- capture: the level counts (notice lines from reloads vary) and the two messages -->

- **`[notice]`** lines are the reloads; the stock `error_log` level is `notice`.
- **`[error] connect() failed (111: Connection refused)`**: the attempts at app2.
- **`[warn] upstream server temporarily disabled`**: nginx marking it unavailable.

Counting messages by kind is how the error log becomes a metric: a rate of `upstream timed out` or `no live upstreams` lines is worth an alert of its own. [[troubleshooting]] reads these messages one by one.

## Doing it continuously

jq over a file answers a question once. In production, a program follows the log as it grows and keeps the numbers, and a few kinds are common. Each is named here, not installed:

- **mtail** (from Google) follows log files and runs small programs that turn matching lines into counters, gauges and histograms, which it serves to Prometheus.
- **Grafana Loki** stores the log lines themselves, indexed only by a few labels, and its query language, LogQL, computes rates and percentiles from them at query time.
- **Vector** and **Fluent Bit** are collectors: they follow files (or receive syslog), parse JSON, derive metrics, and ship the lines and the numbers to wherever they are stored.
- **The OpenTelemetry Collector's filelog receiver** reads log files into OpenTelemetry log records, which can then travel with the traces of the next two lessons.
- **GoAccess** reads an access log and draws a live report in the terminal or as an HTML page: no pipeline, for one server.

Whatever reads the log, JSON with fixed keys makes its job easy, and the cardinality rule above keeps its metrics small.

## Logs at volume

A busy server writes a log line per request, and each costs a little. The knobs, all from [[logging]]:

- **Buffering**: `access_log /var/log/nginx/api.json metrics buffer=64k flush=5s;` collects lines in memory and writes them in batches, or after five seconds at most. Fewer writes, and a reader sees lines up to five seconds late.
- **Sampling**: `if=` writes a line only when a variable is neither empty nor `0`. Keep every error and one success in ten:

  ```nginx
  split_clients  $request_id  $sampled  { 10% 1;  * 0; }
  map  $status:$sampled  $log_it {
      ~^[45]   1;
      ~:1$     1;
      default  0;
  }
  access_log  /var/log/nginx/api.json  metrics  if=$log_it;
  ```

  Rates computed from a sampled log are multiplied back by ten for successes, and percentiles come from the sample; errors stay exact.
- **syslog**: `access_log syslog:server=192.0.2.20:514,tag=nginx metrics;` sends each line over UDP to a collector instead of a file ([syslog](https://nginx.org/en/docs/syslog.html)), and a collector such as Vector or Fluent Bit can listen there. UDP drops lines under load and says nothing.
- **Rotation**: a file grows until something cuts it. The `nginx` package ships `/etc/logrotate.d/nginx`, which renames the files and then sends the master `USR1`, the signal that makes nginx reopen its logs ([control](https://nginx.org/en/docs/control.html)): the same as `nginx -s reopen`. [[installing-and-running]] sent it by hand and [[logging]] ran the rotation; logrotate itself is not installed in the lab. A program that follows the log must follow it by name, not by open file, or it keeps reading the renamed file after a rotation.

## The debug log, and what it costs

`error_log` takes a level, and each level includes those more severe: `debug`, `info`, `notice`, `warn`, `error`, `crit`, `alert`, `emerg` ([error_log](https://nginx.org/en/docs/ngx_core_module.html#error_log)). The stock configuration logs `notice` and up. `debug` is different from the rest: it needs a binary built with `--with-debug`, which the package installs as `nginx-debug`:

```console runnable
$ nginx-debug -V 2>&1 | tr ' ' '\n' | grep -x -- --with-debug; nginx -V 2>&1 | tr ' ' '\n' | grep -cx -- --with-debug
--with-debug
0
```

With it, every phase, header, buffer, timer and upstream step of a request is a line: dozens to hundreds per request. On a busy server that is far more disk and CPU than the requests themselves, which is why nobody leaves it on. Two ways to keep it narrow, both from [A debugging log](https://nginx.org/en/docs/debugging_log.html):

- **`debug_connection 192.0.2.7;`** in `events {}` logs at `debug` only for connections from that address or network, while everyone else is logged at the configured level.
- **`error_log memory:32m debug;`** writes into a ring buffer in memory, read from a core dump, for problems that disappear when they are logged to disk.

The debug log is for one hard problem at a time, not a source of metrics: [[logging]] ran `nginx-debug` with `debug_connection`, and [[troubleshooting]] reads its output. The metrics come from the access log at the normal level.

```console runnable
$ nlab stop
stopped: app1 app2
```
<!-- capture: nlab stop's line -->

```mistakes
- **Averaging latencies.** A few slow requests vanish into an average; use percentiles.
- **Averaging percentiles across servers.** A p95 of p95s means nothing; keep histograms and compute the percentile from them.
- **Labelling metrics with the full URI or the client address.** Every value is a new series; group by route and status class.
- **Counting 404s as server errors.** Alert on 5xx; watch 4xx separately.
- **Trusting the client's view of success.** Retries hide behind 200s; count `, ` in `upstream_status`.
- **Leaving the debug log on.** Hundreds of lines per request; narrow it with `debug_connection` and turn it off when done.
- **Following a log by its open file.** After a rotation the reader stays on the old file; follow it by name.
```

## Practice

```quiz
id: ml-why
question: "Why does open-source nginx get its error rate and latency from the access log?"
options:
  - text: "stub_status has no status codes and no timings; the access log has both for every request"
    correct: true
  - text: "The access log is faster to read than stub_status"
  - text: "stub_status is NGINX Plus only"
    why: "It is open source; it just has seven numbers."
  - text: "nginx keeps those numbers only in the error log"
explain: "NGINX Plus's `api` module counts them in memory; open-source nginx writes the facts and lets a reader count."
```

```quiz
id: ml-rank
question: "Twenty request times, sorted, are 0.1, 0.2, ..., 2.0. What is the p95 by nearest rank?"
options:
  - text: "1.9: position ⌈0.95 × 20⌉ = 19"
    correct: true
  - text: "2.0"
    why: "That is position 20, the p100."
  - text: "1.95"
    why: "Nearest rank takes a value from the list, never one between two."
  - text: "1.05, the average"
explain: "Sort, take position ⌈p/100 × N⌉ counting from 1."
```

```quiz
id: ml-label
question: "Which of these are safe to use as labels of a metric built from the access log?"
options:
  - text: "The status class (2xx, 4xx, 5xx)"
    correct: true
  - text: "The route, such as `$uri` without the query string, for a site with a few dozen routes"
    correct: true
  - text: "The client address"
    why: "A new series for every client."
  - text: "`$request_id`"
    why: "A new series for every request."
explain: "Few values, known in advance; the rest stays in the log."
```

```quiz
id: ml-sample
question: "A log is written with `if=$log_it`, where every 4xx and 5xx is kept and one success in ten. The log has 1,000 lines with status 200 and 50 with 503. About how many requests were there?"
options:
  - text: "About 10,050: the 200s were sampled one in ten, the errors kept"
    correct: true
  - text: "1,050"
  - text: "10,500"
  - text: "It cannot be estimated"
explain: "Sampled lines are multiplied back by the sampling factor; the error rate is then about 50 / 10,050."
```

```quiz
id: ml-debug
question: "What does `debug_connection 192.0.2.7;` do?"
options:
  - text: "Logs at the debug level for connections from 192.0.2.7 only, when nginx was built with `--with-debug`"
    correct: true
  - text: "Logs every request from 192.0.2.7 in the access log"
  - text: "Turns on the debug log for everyone, starting with 192.0.2.7"
  - text: "Works with any nginx binary"
    why: "It needs the debug build, `nginx-debug` in the packages."
explain: "It goes in `events {}`; everyone else is logged at the configured level."
```

```task
id: ml-report
title: A report from a log
goal: |
  The setup writes `~/lab/access.json`: forty JSON lines from a cache in front of two back ends, with the keys `msec`, `uri`, `status`, `request_time`, `upstream_addr` and `upstream_cache_status`. Compute from it, with jq or anything else, and write `~/lab/report.txt` with these seven lines, in this order, each a name, a space and a number:

  - `requests`: the number of requests;
  - `5xx`: the number of responses with a status from 500 to 599;
  - `4xx`: the same, 400 to 499;
  - `p50`, `p95`, `p99`: the nearest-rank percentiles of `request_time`;
  - `hit_ratio`: the share of all requests whose `upstream_cache_status` is `HIT`, between 0 and 1.
setup: |
  awk 'BEGIN {
    for (i = 1; i <= 40; i++) {
      status = 200
      if (i % 10 == 0) status = 500
      else if (i % 7 == 0) status = 404
      cache = (i % 4 == 0 && status == 200) ? "HIT" : "MISS"
      up = (cache == "HIT") ? "" : ((i % 2) ? "127.0.0.1:8081" : "127.0.0.1:8082")
      printf "{\"msec\":%.3f,\"uri\":\"/item/%d\",\"status\":%d,\"request_time\":%.3f,\"upstream_addr\":\"%s\",\"upstream_cache_status\":\"%s\"}\n", 1794909600 + (i - 1) * 0.25, i, status, i / 40, up, cache
    }
  }' > ~/lab/access.json
  rm -f ~/lab/report.txt
hints:
  - "`jq -s 'map(select(.status >= 500)) | length' ~/lab/access.json`"
  - "Nearest rank: `jq -s 'map(.request_time) | sort | .[((95 / 100 * length) | ceil) - 1]' ~/lab/access.json`"
  - "Write the first line with `>` and the others with `>>`."
checks:
  - name: The counts
    run: awk '$1 ~ /^(requests|5xx|4xx)$/ { print $1, $2 + 0 }' ~/lab/report.txt 2>&1
    expect: |
      requests 40
      5xx 4
      4xx 5
  - name: The percentiles
    run: awk '$1 ~ /^p(50|95|99)$/ { printf "%s %.3f\n", $1, $2 }' ~/lab/report.txt 2>&1
    expect: |
      p50 0.500
      p95 0.950
      p99 1.000
  - name: The hit ratio
    run: awk '$1 == "hit_ratio" { printf "%s %.3f\n", $1, $2 }' ~/lab/report.txt 2>&1
    expect: hit_ratio 0.175
solution: |
  f=$HOME/lab/access.json
  echo "requests $(jq -s 'length' "$f")" > ~/lab/report.txt
  echo "5xx $(jq -s 'map(select(.status >= 500 and .status < 600)) | length' "$f")" >> ~/lab/report.txt
  echo "4xx $(jq -s 'map(select(.status >= 400 and .status < 500)) | length' "$f")" >> ~/lab/report.txt
  for p in 50 95 99; do echo "p$p $(jq -s --argjson p "$p" 'map(.request_time) | sort | .[(($p / 100 * length) | ceil) - 1]' "$f")" >> ~/lab/report.txt; done
  echo "hit_ratio $(jq -s '(map(select(.upstream_cache_status == "HIT")) | length) / length' "$f")" >> ~/lab/report.txt
  cat ~/lab/report.txt
```
