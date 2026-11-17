---
id: measuring-honestly
title: "Measuring before tuning"
summary: "Tuning starts with a number you trust. Run wrk, hey, h2load and ab against one small file and read every line they print, see why the four disagree, tell closed load generators from open ones, stop nginx's worker for two seconds in the middle of a run and watch wrk report a 99th percentile under a millisecond while its maximum says two seconds, warm up and repeat, read percentiles rather than averages, and write down what one small node on loopback can and cannot show before changing anything."
minutes: 40
objectives:
  - "Run wrk, hey, h2load and ab, and explain every line of their reports"
  - "Say why four tools give four different request rates for the same server"
  - "Tell a closed load model from an open one, and say which model each tool uses"
  - "Show coordinated omission hiding a stall, and read the maximum and the percentiles instead of the average"
  - "Warm up, repeat a run, and judge a change against the spread between runs"
  - "Say what one shared node on loopback can show (direction, order of magnitude) and what it cannot"
sources:
  - title: "wrk: a HTTP benchmarking tool (README)"
    url: https://github.com/wg/wrk
  - title: "hey: HTTP load generator (README)"
    url: https://github.com/rakyll/hey
  - title: "nghttp2: h2load(1)"
    url: https://nghttp2.org/documentation/h2load.1.html
  - title: "nghttp2 v1.69.0 release notes (h2load median, p95, p99)"
    url: https://nghttp2.org/blog/2026/04/19/nghttp2-v1-69-0/
  - title: "Apache httpd: ab, the Apache HTTP server benchmarking tool"
    url: https://httpd.apache.org/docs/2.4/programs/ab.html
  - title: "wrk2: a constant throughput, correct latency recording variant of wrk"
    url: https://github.com/giltene/wrk2
  - title: "Schroeder, Wierman, Harchol-Balter: Open Versus Closed, a Cautionary Tale (NSDI 2006)"
    url: https://www.usenix.org/conference/nsdi-06/open-versus-closed-cautionary-tale
  - title: "F5 NGINX blog: Tuning NGINX for Performance"
    url: https://www.f5.com/company/blog/nginx/tuning-nginx
resources:
  - title: "Open Versus Closed, a Cautionary Tale: the full paper"
    url: https://www.usenix.org/legacy/events/nsdi06/tech/full_papers/schroeder/schroeder_html/index.html
    kind: article
    note: "Eight principles for choosing between open and closed load, with measurements of how differently the two behave."
---

## Why measure first

Every directive in this module has a page of advice on the internet, and most of it was measured once, on someone else's machine, with someone else's traffic. A setting you change without a measurement before and after is a guess you now have to maintain. The advice from nginx's own tuning post is short: "A good rule to follow when tuning is to change one setting at a time, and set it back to the default value if the change does not improve performance" ([Tuning NGINX for Performance](https://www.f5.com/company/blog/nginx/tuning-nginx)).

So this lesson builds the measuring before anything is tuned: four load generators, what each prints, and the traps that make a benchmark lie.

**The numbers in this module are examples.** The node is one small container on a machine shared with other things, and the load generator runs on the same CPUs as nginx, over loopback, where a packet never touches a network card. Your numbers will be different, sometimes by a factor of ten. The text never depends on a number, only on direction (this run did more than that one) and, where it is reliable, on order of magnitude (microseconds against seconds).

## A target

One worker, so that the results do not depend on how many CPUs the host has ([[what-nginx-is]]), and a 1,024-byte file served without an access log:

```console runnable
$ sudo sed -i 's/^worker_processes .*/worker_processes 1;/' /etc/nginx/nginx.conf; mkdir -p ~/lab/site; printf '%01023d\n' 0 > ~/lab/site/1k.txt; wc -c ~/lab/site/1k.txt
1024 /home/learner/lab/site/1k.txt
```

`printf '%01023d\n' 0` prints the number 0 padded with zeros to 1,023 characters, and a newline: exactly 1,024 bytes.

```sh runnable
sudo tee /etc/nginx/conf.d/bench.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;
    access_log off;
}
EOF
```

**`access_log off`** stops this server writing a log line per request. A run of a few seconds sends tens of thousands of requests, and their lines would fill the disk and cost a write each. Whether to measure with logging is a choice; what matters is that both sides of a comparison make the same one.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/1k.txt)" = 200 ] && [ "$(ps --ppid "$(cat /run/nginx.pid)" -o args= | grep -c 'worker process')" -eq 1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download}\n' http://static.example.test/1k.txt
200 1024
```

The loop waits until the file answers and only one worker is left, since the reload replaced the old workers with one.

## wrk

[wrk](https://github.com/wg/wrk) keeps a fixed number of HTTP/1.1 connections open and sends requests on them for a fixed time:

```console runnable
$ wrk -t2 -c20 -d5s --latency http://static.example.test/1k.txt
Running 5s test @ http://static.example.test/1k.txt
  2 threads and 20 connections
  Thread Stats   Avg      Stdev     Max   +/- Stdev
    Latency     1.21ms    0.62ms  14.80ms   90.12%
    Req/Sec     8.43k   612.20     9.71k    71.00%
  Latency Distribution
     50%    1.10ms
     75%    1.38ms
     90%    1.71ms
     99%    3.62ms
  83902 requests in 5.00s, 101.69MB read
Requests/sec:  16775.43
Transfer/sec:     20.33MB
```
<!-- capture: every value varies; the text depends only on the layout and on Max being well above the 99% line -->

- **`-t2`**: two threads in wrk. **`-c20`**: twenty connections in all, ten per thread ("each thread handling N = connections/threads"). **`-d5s`**: five seconds. **`--latency`**: "print detailed latency statistics", the `Latency Distribution` block.
- **`Thread Stats`**: per-thread statistics. **`Avg`**, **`Stdev`** (standard deviation) and **`Max`**, then **`+/- Stdev`**, the share of samples within one standard deviation of the average.
- **`Latency`**: the time from sending a request to receiving its whole response. **`Req/Sec`**: requests a second, per thread.
- **`Latency Distribution`**: percentiles. **`99%  3.62ms`** means 99 requests in 100 took 3.62 ms or less.
- **`83902 requests in 5.00s, 101.69MB read`**: the totals; **`Requests/sec`** and **`Transfer/sec`** divide them by the time.

Two lines appear only when something went wrong: **`Socket errors: connect N, read N, write N, timeout N`** and **`Non-2xx or 3xx responses: N`**. A report without them means every request got a 2xx or 3xx. A rate without an error count is not a result: an nginx answering every request with a fast 503 sets records.

Each wrk connection sends its next request only when the previous response has arrived. Remember that; it matters later in this lesson.

## hey

[hey](https://github.com/rakyll/hey) is written in Go. It runs a number of workers, each with its own connection, for a count of requests (`-n`, 200 by default) or a time (`-z`):

```console runnable
$ hey -z 5s -c 20 http://static.example.test/1k.txt | grep -E 'Slowest|Average|Requests/sec|99% in|DNS\+dialup|resp wait|^  \['
  Slowest:	0.0412 secs
  Average:	0.0016 secs
  Requests/sec:	12350.4471
  99% in 0.0072 secs
  DNS+dialup:	0.0000 secs, 0.0000 secs, 0.0039 secs
  resp wait:	0.0013 secs, 0.0001 secs, 0.0398 secs
  [200]	61752 responses
```
<!-- capture: every value varies; only [200] appears in the status lines -->

- **`-z 5s`**: run for five seconds; "if duration is specified, n is ignored". **`-c 20`**: twenty workers at once.
- The report has five sections, and the `grep` keeps a line or two from each. **`Summary`**: `Total`, `Slowest`, `Fastest`, `Average`, `Requests/sec`, `Total data` and `Size/request`. **`Response time histogram`**: bars of how many requests took how long. **`Latency distribution`**: percentiles from 10% to 99%, such as **`99% in 0.0072 secs`**.
- **`Details (average, fastest, slowest)`**: the request time split up. **`DNS+dialup`** is looking up the name and opening the connection, near zero here because hey's workers keep their connections; **`req write`** sending the request; **`resp wait`** waiting for the first byte; **`resp read`** reading the rest.
- **`Status code distribution`**: one line per status, **`[200]	61752 responses`**.

Other flags this module uses: **`-q N`**, a rate limit "in queries per second (QPS) per worker"; **`-disable-keepalive`**, a new connection for every request; **`-h2`**, HTTP/2. hey's times are in seconds with four decimals, so anything under 0.1 ms shows as `0.0000`.

## h2load

[h2load](https://nghttp2.org/documentation/h2load.1.html), from nghttp2, speaks HTTP/2 by default, and to an `http://` URL it starts HTTP/2 without TLS. This server does not speak that, so **`--h1`**, "short hand for --alpn-list=http/1.1 --no-tls-proto=http/1.1, which effectively force http/1.1 for both http and https URI":

```console runnable
$ h2load --h1 -n 20000 -c 20 http://static.example.test/1k.txt | grep -E '^(Application|finished|requests:|status codes|traffic)|^ +min|^time for request'
Application protocol: http/1.1
finished in 1.31s, 15267.18 req/s, 18.06MB/s
requests: 20000 total, 20000 started, 20000 done, 20000 succeeded, 0 failed, 0 errored, 0 timeout
status codes: 20000 2xx, 0 3xx, 0 4xx, 0 5xx
traffic: 23.66MB (24810000) total, 4.12MB (4330000) headers (space savings 0.00%), 19.53MB (20480000) data
                     min         max         mean         sd        +/- sd
time for request:      152us     12.41ms      1.29ms       401us    87.10%
```
<!-- capture: the data bytes are exactly 20480000; the header bytes and every time vary; h2load 1.69 or later adds median, p95 and p99 columns -->

- **`-n 20000`**: "Number of requests across all clients". **`-c 20`**: "Number of concurrent clients", one connection each.
- **`Application protocol: http/1.1`**: what was spoken; `h2` over HTTPS with HTTP/2.
- **`finished in 1.31s, 15267.18 req/s`**: the total time, and requests and bytes a second.
- **`requests:`**: **`total`**, what it was told to send; **`started`**, **`done`**; **`succeeded`**, "Requests resulting in an HTTP 2xx or 3xx status code"; **`failed`**, which includes errored requests and "requests that completed with a non-2xx/3xx status code"; **`errored`**, failures at the network level; **`timeout`**, a subset of errored.
- **`status codes:`**: the answers by class.
- **`traffic:`**: bytes received in all, in headers, and in bodies. **`20480000` data** is exactly 20,000 times 1,024, a check that every body arrived whole. **`space savings`** is what HTTP/2's header compression saved: none in HTTP/1.1.
- **`time for request`**: from the first byte of a request to the last byte of its response, as **`min`**, **`max`**, **`mean`**, **`sd`** (standard deviation) and **`+/- sd`**. Further lines, cut by the `grep`, give **`time for connect`** (including TLS) and **`time to 1st byte`**, and **`req/s`** per client. nghttp2 1.69 (April 2026) added `median`, `p95` and `p99` columns; an older h2load shows only these five.

## ab

[ab](https://httpd.apache.org/docs/2.4/programs/ab.html), ApacheBench, ships with Apache httpd's tools. It sends HTTP/1.0 requests from a single thread:

```console runnable
$ ab -k -n 20000 -c 20 http://static.example.test/1k.txt 2>/dev/null | grep -E '^(Complete|Failed|Keep-Alive|Requests per|Time per|Transfer rate)|^ +(50|99|100)%'
Complete requests:      20000
Failed requests:        0
Keep-Alive requests:    20000
Requests per second:    13110.42 [#/sec] (mean)
Time per request:       1.525 [ms] (mean)
Time per request:       0.076 [ms] (mean, across all concurrent requests)
Transfer rate:          16698.71 [Kbytes/sec] received
  50%      1
  99%      3
 100%     11 (longest request)
```
<!-- capture: 20000 complete, 0 failed, 20000 keep-alive; the rates and times vary -->

- **`-n 20000`**: the number of requests; the default "is to just perform a single request". **`-c 20`**: "Number of multiple requests to perform at a time". **`-k`**: keep-alive, which ab does not do by default. **`2>/dev/null`** drops the progress lines ab prints on standard error every 10 per cent.
- **`Complete requests`**: "The number of successful responses received". **`Failed requests`**: requests that failed "due to connecting, reading, incorrect content length, or exceptions"; ab counts a response whose length differs from the first one's as failed, which matters for pages of varying size ([[rate-and-connection-limits]]). **`Keep-Alive requests`**: responses that came back on a kept connection.
- **`Requests per second`**: requests divided by the total time. The first **`Time per request`** is `concurrency * timetaken * 1000 / done`, the average a client waited; the second, `timetaken * 1000 / done`, is the first divided by the concurrency.
- **`Transfer rate`**: kilobytes received per second.
- **`50%      1`**: the percentile table, "Percentage of the requests served within a certain time (ms)", in whole milliseconds; **`100%`** is the longest request.

ab's own manual warns about it: it "does not implement HTTP/1.x fully" and its parsing is heavy enough that "you would measure the `ab` performance rather than the server's". It is useful for counting (requests, failures, keep-alive) and quick comparisons, not for the fastest servers.

## Four tools, four numbers

The same server, the same file, the same 20 concurrent clients, and four different rates. None of them is nginx's speed. Each is nginx plus that tool, on CPUs they share: wrk's two threads, hey's Go runtime, h2load's one thread and ab's one thread each use the CPU differently, and while the tool works, nginx waits for a CPU. On a small node the load generator is often the bottleneck.

So a number only means something next to another number taken the same way: **same tool, same flags, same machine, one change between them**.

## Closed and open load

The Schroeder, Wierman and Harchol-Balter paper ([NSDI 2006](https://www.usenix.org/conference/nsdi-06/open-versus-closed-cautionary-tale)) names the difference that matters most:

- **Closed**: "new job arrivals are only triggered by job completions (followed by think time)". A fixed set of clients, each sending its next request when the last one is answered.
- **Open**: "new jobs arrive independently of job completions". Requests arrive at a rate, whether or not the server keeps up, as visitors to a public site do.

All four tools on this node are closed by default: wrk's and h2load's connections, hey's workers and ab's concurrent requests each wait for an answer before sending the next. When the server slows down, a closed generator slows down with it, and sends less load exactly when the server is struggling. hey's `-q` only throttles a closed worker; it does not make the arrivals independent. h2load's `-r` "specifies the fixed rate at which connections are created", which opens connections at a rate, but each connection still sends its requests closed.

[wrk2](https://github.com/giltene/wrk2), not installed here, is wrk with a constant request rate (`-R`) and latency measured from when each request should have been sent. Its README explains the problem it fixes: with wrk's model, "high latency responses result in the load generator coordinating with the server". That is called **coordinated omission**, and it is easy to show.

## Coordinated omission, on purpose

Stop nginx's worker for two seconds in the middle of a six-second run. `kill -STOP` freezes a process and `kill -CONT` lets it go on, the way Ctrl-Z and `fg` do to a program in a terminal:

```console runnable
$ w=$(pgrep -P "$(cat /run/nginx.pid)"); ( (sleep 2; sudo kill -STOP $w; sleep 2; sudo kill -CONT $w) & wrk -t1 -c4 -d6s --latency http://static.example.test/1k.txt; wait )
Running 6s test @ http://static.example.test/1k.txt
  1 threads and 4 connections
  Thread Stats   Avg      Stdev     Max   +/- Stdev
    Latency   381.50us   21.62ms    2.00s    99.99%
    Req/Sec    13.85k     6.90k   19.20k    66.67%
  Latency Distribution
     50%  190.00us
     75%  231.00us
     90%  302.00us
     99%  712.00us
  55410 requests in 6.00s, 67.86MB read
Requests/sec:   9234.80
Transfer/sec:     11.31MB
```
<!-- capture: Max about 2 s while the 99% line stays below a few milliseconds; the request count is lower than a run without the stall -->

- **`pgrep -P PID`** lists the children of the master: the one worker.
- **`( (sleep 2; ...) & wrk ...; wait )`**: in a subshell, which prints no job messages, a background part waits 2 seconds, stops the worker, waits 2 more and continues it, while wrk runs in front; `wait` waits for the background part.

The worker did nothing for two seconds, and wrk's report says the 99th percentile is under a millisecond. Only **`Max 2.00s`** shows the stall. wrk's four connections each had one request waiting during those two seconds, so the stall produced four slow samples among tens of thousands of fast ones; everything wrk would have sent in those seconds, it simply did not send.

Real users are not four polite connections. Visitors arriving at the same average rate, an open load, would have kept arriving during the stall: about a third of this run's requests would have arrived in those two seconds and waited up to two seconds each. Their 99th percentile would be close to two seconds; wrk's is under a millisecond. wrk2's README shows the same effect on a real test, a corrected 99th percentile 200 times the uncorrected one.

Nothing here makes wrk useless. It measures throughput well, and its `Max` is honest. Read the maximum next to the percentiles, and treat a closed tool's tail latency as a lower bound.

## Percentiles, not averages

The run above has an **average** of a few hundred microseconds, and a two-second stall inside it. An average mixes the many fast requests with the few slow ones and describes neither. Report the median (`50%`), a high percentile (`99%`), the maximum and the error count, together with the load that produced them: "p99 3.6 ms at 20 connections, 0 errors" is a result; "1.2 ms average" is not.

## Warm up and repeat

The first seconds after a reload are not like the rest: the new workers' open file caches, TLS session caches and keep-alive connections to back ends are empty, files may not be in the page cache, and the CPU may be running slower. h2load has an option for it, `--warm-up-time`, which "specifies the time period before starting the actual measurements" and works with `-D`, a run of fixed duration. With other tools, run once and throw the result away.

Then run the same thing more than once:

```console runnable
$ for run in 1 2 3; do h2load --h1 -n 20000 -c 20 http://static.example.test/1k.txt | grep '^finished'; done
finished in 1.29s, 15502.33 req/s, 18.34MB/s
finished in 1.41s, 14183.91 req/s, 16.78MB/s
finished in 1.33s, 15037.60 req/s, 17.79MB/s
```
<!-- capture: three different rates for the same configuration; the spread between them is the point, not the values -->

Three runs of one configuration, three answers. That spread is the noise floor of this node at this moment. A change that moves the rate by less than it has not been shown to do anything; to claim it, run each side several times and see the ranges separate.

## What to write down

A measurement you can repeat is one you wrote down: the nginx version and the configuration change, the tool and every flag, the concurrency and the duration, the warm-up, how many runs, and for each the requests completed, the errors, the median, the 99th percentile and the maximum. Also where the tool ran: on this node it shares the CPUs and the loopback with nginx, so the results say how two configurations compare here, not what a production server will do across a network.

The next lessons tune workers, connections, accepting, sending files, keep-alive and CPU costs. Each one measures with these tools, and each check in this module asserts what can be counted, completed requests, failures and settings, never a speed.

```mistakes
- **Reporting requests a second without errors.** A server that answers 503 quickly sets records; check `Non-2xx`, `failed` and `Failed requests` first.
- **Comparing numbers from different tools.** wrk, hey, h2load and ab each cost the CPU differently; compare runs of one tool with the same flags.
- **Trusting a closed generator's 99th percentile.** When the server stalls, the generator stalls with it; read `Max` too, and treat the tail as a lower bound.
- **Averages.** They hide the slow requests; report the median, the 99th percentile and the maximum.
- **One run.** Repeat, and compare a change with the spread between runs of the same configuration.
- **Changing two things at once.** You learn which combination helped, not which setting.
- **Measuring right after a reload.** Empty caches and fresh workers; warm up first.
- **Reading a laptop or this node as production.** The load generator shares the CPUs and loopback has no network; these runs show direction, not capacity.
```

## Practice

```quiz
id: mh-closed
question: Which of these describes a closed load generator?
options:
  - text: Each client sends its next request only after its previous one is answered
    correct: true
  - Requests arrive at a fixed rate whether or not the server keeps up
  - It closes the connection after every request
  - It sends requests only over closed, encrypted channels
explain: wrk, hey, h2load and ab are all closed by default; wrk2's -R gives a constant rate instead.
```

```quiz
id: mh-omission
question: A worker stalls for two seconds during a wrk run. Where in wrk's report does the stall show for certain?
options:
  - text: In Max, the slowest request
    correct: true
  - In the 99% line of the latency distribution
  - In the average latency, which doubles
  - In Socket errors, as timeouts
explain: Each connection has one request waiting during the stall, so there are only a few slow samples; the percentiles hide them and the maximum does not.
```

```quiz
id: mh-four-numbers
question: wrk, hey, h2load and ab report four different request rates for the same file. What is the right conclusion?
options:
  - text: Each number includes the tool's own cost on shared CPUs; compare runs of one tool, not tools
    correct: true
  - The highest number is nginx's real capacity
  - The lowest number is nginx's real capacity
  - One of the tools is broken
explain: The load generator shares the node with nginx, and each tool spends the CPU differently.
```

```quiz
id: mh-noise
question: Three runs of the same configuration give 15,500, 14,200 and 15,000 requests a second. A change gives 15,300. What has it shown?
options:
  - text: Nothing yet; the result is inside the spread of the unchanged configuration
    correct: true
  - A 2 per cent improvement over the average
  - A regression, since it is lower than the best run
  - That the node is broken
explain: A change has to move the results outside the run-to-run spread, over several runs of its own, before it means anything.
```

```quiz
id: mh-h2load-data
question: "h2load ran `-n 1000` against a 4,096-byte file and printed `traffic: ... 4096000 data` with `1000 succeeded`. What does the data figure confirm?"
options:
  - text: Every response body arrived whole, 1,000 times 4,096 bytes
    correct: true
  - The headers were compressed
  - The run used HTTP/2
  - The run took 4.096 seconds
explain: data counts body bytes received; it should be requests times the body size.
```

```task
id: mh-bench-target
title: A benchmark target and two saved reports
goal: |
  The setup put a 4,096-byte file at `/home/learner/lab/task-bench/site/4k.txt`. Write `/etc/nginx/conf.d/bench.conf` with a server for `static.example.test` on port 80 that serves `/home/learner/lab/task-bench/site` and writes no access log. Reload. Then save two reports:

  - ab with keep-alive, 1,000 requests, 10 at a time, for `http://static.example.test/4k.txt`, its full output in `/home/learner/lab/task-bench/ab.txt`;
  - h2load over HTTP/1.1, 2,000 requests from 10 clients, for the same URL, its full output in `/home/learner/lab/task-bench/h2load.txt`.
hints:
  - "`root /home/learner/lab/task-bench/site;` and `access_log off;` in the server."
  - "`ab -k -n 1000 -c 10 URL > /home/learner/lab/task-bench/ab.txt`"
  - "`h2load --h1 -n 2000 -c 10 URL > /home/learner/lab/task-bench/h2load.txt`"
setup: |
  mkdir -p /home/learner/lab/task-bench/site
  [ "$(wc -c < /home/learner/lab/task-bench/site/4k.txt 2>/dev/null)" = 4096 ] || printf '%04095d\n' 0 > /home/learner/lab/task-bench/site/4k.txt
checks:
  - name: The file is served whole
    run: |
      i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/4k.txt 2>/dev/null)" = 200 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
      curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download}' http://static.example.test/4k.txt 2>&1
    expect: "200 4096"
    within: 40
  - name: The server writes no access log
    run: |
      a=$(wc -l < /var/log/nginx/access.log)
      for i in 1 2 3; do curl -sS -m 10 -o /dev/null http://static.example.test/4k.txt 2>&1; done
      b=$(wc -l < /var/log/nginx/access.log)
      [ "$a" = "$b" ] && echo "no new lines" || echo "access.log grew from $a to $b lines"
    expect: "no new lines"
  - name: ab completed 1000 kept-alive requests with no failures
    run: |
      grep -E '^(Document Length|Complete requests|Failed requests|Keep-Alive requests):' /home/learner/lab/task-bench/ab.txt 2>&1 | tr -s ' ' | tr '\n' ';'
    expect: "Document Length: 4096 bytes;Complete requests: 1000;Failed requests: 0;Keep-Alive requests: 1000;"
  - name: h2load spoke HTTP/1.1 and every request succeeded
    run: |
      f=/home/learner/lab/task-bench/h2load.txt
      { grep '^Application protocol' $f 2>&1; grep '^requests:' $f 2>&1; } | tr '\n' ';'
    expect: "Application protocol: http/1.1;requests: 2000 total, 2000 started, 2000 done, 2000 succeeded, 0 failed, 0 errored, 0 timeout;"
  - name: h2load received every body whole
    run: |
      grep -o '([0-9]*) data' /home/learner/lab/task-bench/h2load.txt 2>&1
    expect: "(8192000) data"
solution: |
  sudo tee /etc/nginx/conf.d/bench.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/task-bench/site;
      access_log off;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
  i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/4k.txt)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  ab -k -n 1000 -c 10 http://static.example.test/4k.txt > /home/learner/lab/task-bench/ab.txt
  h2load --h1 -n 2000 -c 10 http://static.example.test/4k.txt > /home/learner/lab/task-bench/h2load.txt
```
