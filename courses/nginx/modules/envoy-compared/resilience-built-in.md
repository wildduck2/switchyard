---
id: resilience-built-in
title: "Health checks, outlier detection, circuit breakers and retries"
summary: "The features nginx splits between open source and NGINX Plus are all in Envoy's open-source build. Take a sick back end out with active health checks and watch the panic threshold put it back when too few are healthy; eject a dead one with outlier detection and see why its default ejection limit never fires on a small cluster; overflow a circuit breaker and read x-envoy-overloaded; retry on another host with a per-try timeout and count the attempts. Each against nginx's max_fails, the Plus-only health_check, max_conns and proxy_next_upstream, with the counters in /stats and the flags in /clusters that prove what happened."
minutes: 45
objectives:
  - Configure active HTTP health checks and read a host's health flags in /clusters
  - Explain the panic threshold and see it send traffic to unhealthy hosts
  - Eject a failing host with outlier detection, and size max_ejection_percent for a small cluster
  - Set circuit breaker thresholds and recognise an overflow by its status, header and counters
  - "Retry on another host with `retry_on`, `num_retries`, `per_try_timeout` and the previous hosts predicate, and count attempts"
  - Compare each feature and each timeout with nginx's open-source and NGINX Plus equivalents
sources:
  - title: "Envoy API: health_check.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/core/v3/health_check.proto
  - title: "Envoy API: outlier_detection.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/cluster/v3/outlier_detection.proto
  - title: "Envoy: outlier detection (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/upstream/outlier.rst
  - title: "Envoy: circuit breaking (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/upstream/circuit_breaking.rst
  - title: "Envoy: cluster statistics (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/upstream/cluster_manager/cluster_stats.rst
  - title: "Envoy: router filter (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_filters/router_filter.rst
  - title: "Envoy API: route_components.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route_components.proto
  - title: "Envoy API: cluster.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/cluster/v3/cluster.proto
  - title: "Envoy: initialization (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/operations/init.rst
  - title: "Envoy: administration interface (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/operations/admin.rst
  - title: "nginx: ngx_http_upstream_hc_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html
  - title: "nginx: ngx_http_proxy_module (proxy_next_upstream)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream
---

## Two files, joined

Every demo in this lesson keeps the same front, an admin interface and a listener that sends every request to the cluster `apps`, and changes only the cluster. So the bootstrap is two files: `front.yaml`, written by the lesson's helper script, and `clusters.yaml`, which you write, joined with `cat` into `envoy.yaml`. `clusters.yaml` starts with `  clusters:`, indented two spaces, so it lands under `static_resources` where `front.yaml` stops.

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

## Active health checks

```sh runnable
@include shared/envoy-front.sh
cat > ~/lab/envoy/clusters.yaml <<'EOF'
  clusters:
  - name: apps
    type: STATIC
    connect_timeout: 1s
    load_assignment:
      cluster_name: apps
      endpoints:
      - lb_endpoints:
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8083 } } }
    health_checks:
    - timeout: 1s
      interval: 2s
      no_traffic_interval: 2s
      unhealthy_threshold: 2
      healthy_threshold: 2
      http_health_check:
        path: /health
EOF
cat ~/lab/envoy/front.yaml ~/lab/envoy/clusters.yaml > ~/lab/envoy/envoy.yaml && ~/lab/envoy/apply
```

`health_checks` is a list on the cluster; each entry checks every endpoint on its own timer:

- **`timeout: 1s`**: how long one check may take before it counts as failed.
- **`interval: 2s`**: the time between checks of one host.
- **`no_traffic_interval: 2s`**: the interval while the cluster has carried no traffic. "The default value for "no traffic interval" is 60 seconds", and a cluster that just started has carried none, so without this line a sick host could keep its old state for a minute.
- **`unhealthy_threshold: 2`** and **`healthy_threshold: 2`**: failures before a host is marked unhealthy, and passes before it is healthy again. Both are required. Two exceptions from the reference: an HTTP answer whose status is not expected makes the host unhealthy at once ("this threshold is ignored and the host is considered immediately unhealthy"), so the threshold matters for timeouts and refused connections; and "during startup, only a single successful health check is required to mark a host healthy".
- **`http_health_check.path: /health`**: a GET for this path; 200 passes unless `expected_statuses` lists others. The Host header is the cluster's name unless `host` sets one. `tcp_health_check` and `grpc_health_check` are the other kinds.

At start-up Envoy runs "a single active health check round" before its listeners accept connections, so the first request already knows which hosts pass; `/ready` says `LIVE` after that. Make one back end fail its checks and watch its flags:

```console runnable
$ nlab sick app2
app2: /health answers 503
$ i=0; until curl -sS -m 10 http://127.0.0.1:8588/clusters | grep -q '^apps::127.0.0.1:8082::health_flags::/failed_active_hc' || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done; curl -sS -m 10 http://127.0.0.1:8588/clusters | grep '::health_flags::'
apps::127.0.0.1:8081::health_flags::healthy
apps::127.0.0.1:8082::health_flags::/failed_active_hc
apps::127.0.0.1:8083::health_flags::healthy
$ for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://api.example.test:8580/; done | sort | uniq -c
      3 app1
      3 app3
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.(health_check.failure|membership_)'
cluster.apps.health_check.failure: 3
cluster.apps.membership_degraded: 0
cluster.apps.membership_excluded: 0
cluster.apps.membership_healthy: 2
cluster.apps.membership_total: 3
```
<!-- capture: 8082 is /failed_active_hc and the others healthy; six requests split over app1 and app3 (the split may be 4 and 2); the failure count grows by one every two seconds while app2 is sick; membership_healthy 2 of 3 -->

- **`/clusters`** prints one line per host and property, `cluster::host::property::value`. `health_flags` is `healthy`, or one or more reasons: `/failed_active_hc` (an active check failed), `/failed_outlier_check` (outlier detection, next), `/failed_eds_health` (the control plane said so, the xDS lesson). `?format=json` gives the same as JSON.
- **`%header{x-app}`** in curl's `-w` prints a response header (curl 7.84 and later), here the back end's name.
- **`health_check.failure`** counts failed checks, **`membership_healthy`** and **`membership_total`** are gauges: hosts healthy now, and hosts in the cluster. `membership_degraded` and `membership_excluded` count hosts in two states this lab does not use.

In nginx, active health checks are **NGINX Plus only**: the `health_check` directive in a `location` (`uri=`, `interval=`, `fails=`, `passes=`, a `match` block for the expected answer), on an `upstream` with a `zone`. Its docs: "Client requests are not passed to unhealthy servers and servers in the “checking” state." Open-source nginx learns only from real requests, with `max_fails` and `fail_timeout`, so a sick server keeps getting its share of traffic until requests to it fail; [[health-failover-and-affinity]] shows both. Envoy's checks are open source, with HTTP, TCP, gRPC, Redis and Thrift checkers.

Two notes on cost. Every Envoy checks every host it knows, so a thousand sidecars checking one service send it a thousand checks per interval; meshes lean on the control plane's view of health and on outlier detection instead. And a health check is one more thing to watch: when the check path breaks but the service works, healthy hosts drop out.

### The panic threshold

Make a second back end sick, so only one of three passes:

```console runnable
$ nlab sick app1
app1: /health answers 503
$ i=0; until curl -sS -m 10 http://127.0.0.1:8588/clusters | grep -q '^apps::127.0.0.1:8081::health_flags::/failed_active_hc' || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
$ for i in 1 2 3 4 5 6 7 8 9; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://api.example.test:8580/; done | sort | uniq -c
      3 app1
      3 app2
      3 app3
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.lb_healthy_panic'
cluster.apps.lb_healthy_panic: 9
```
<!-- capture: all three back ends answer again although two are unhealthy, and lb_healthy_panic counts the nine requests (the split may be uneven) -->

All three answered, the two unhealthy ones too. When the share of healthy hosts falls below the cluster's **`healthy_panic_threshold`**, 50% by default, Envoy assumes the health checks are what is broken and balances over every host, healthy or not; `lb_healthy_panic` counts the requests balanced that way. Sending some traffic to sick hosts beats sending all of it to one survivor that would fall over too. `healthy_panic_threshold: { value: 0 }` turns panic mode off. nginx has nothing like it: when every server of a group is unavailable, the request fails with 502 and the error log says `no live upstreams`.

```console runnable
$ nlab well app1; nlab well app2
app1: /health answers 200
app2: /health answers 200
```

## Outlier detection

Active checks ask a special path. **Outlier detection** watches real answers instead, as nginx's `max_fails` does. Replace the cluster with one that has no health checks and an outlier detector, then stop a back end:

```sh runnable
cat > ~/lab/envoy/clusters.yaml <<'EOF'
  clusters:
  - name: apps
    type: STATIC
    connect_timeout: 1s
    load_assignment:
      cluster_name: apps
      endpoints:
      - lb_endpoints:
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8083 } } }
    outlier_detection:
      consecutive_5xx: 3
      base_ejection_time: 30s
      max_ejection_percent: 50
EOF
cat ~/lab/envoy/front.yaml ~/lab/envoy/clusters.yaml > ~/lab/envoy/envoy.yaml && ~/lab/envoy/apply
```

```console runnable
$ nlab kill app3
app3 stopped
$ for i in $(seq 12); do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' http://api.example.test:8580/; done | sort | uniq -c
      5 200 app1
      4 200 app2
      3 503
$ curl -sS -m 10 http://127.0.0.1:8588/clusters | grep '8083::health_flags'
apps::127.0.0.1:8083::health_flags::/failed_outlier_check
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.(outlier_detection.ejections_(active|enforced_consecutive_5xx)|upstream_cx_connect_fail)'
cluster.apps.outlier_detection.ejections_active: 1
cluster.apps.outlier_detection.ejections_enforced_consecutive_5xx: 1
cluster.apps.upstream_cx_connect_fail: 3
$ for i in $(seq 6); do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test:8580/; done | sort | uniq -c
      6 200
```
<!-- capture: about three requests fail with 503 before app3 is ejected (a race between workers can let one more through), then 8083 is /failed_outlier_check, one consecutive 5xx ejection is enforced and the next six requests all succeed -->

- **`consecutive_5xx: 3`**: eject a host after three failures in a row (default 5). With the default `split_external_local_origin_errors: false`, failures Envoy sees itself, a refused or reset connection, count with 5xx answers; a refused connection is what app3 gave.
- **`base_ejection_time: 30s`**: how long an ejection lasts the first time (the default). "The real time is equal to the base time multiplied by the number of times the host has been ejected", capped by `max_ejection_time` (300 s), so a host that keeps failing stays out longer each time. Hosts come back at the detector's sweeps, every `interval` (10 s by default), and are ejected again at the next three failures if they are still dead.
- **`max_ejection_percent: 50`**: the largest share of the cluster outlier detection may eject. The default is **10%**, and an ejection that would take the cluster above it does not happen, so in a cluster of fewer than ten hosts the default ejects **nothing**. With three hosts, one ejection is 33%; with two, it is 50%. `always_eject_one_host: true` is the other way out.
- Other detectors work on rates rather than streaks: `success_rate` ejects hosts whose success rate is far below the cluster's mean, `failure_percentage` those above a fixed failure share; both need a minimum request volume.

The three 503s went to the clients. Envoy has **no retries until you configure them**, so the requests that hit app3 before its ejection failed. nginx's passive check behaves differently by default: `max_fails=1 fail_timeout=10s` marks a server unavailable after one failure in ten seconds, and `proxy_next_upstream error timeout` is on by default, so the request that found the dead server is passed to the next one and the client never sees the failure ([[health-failover-and-affinity]]). The next section gives Envoy the same.

| | nginx | Envoy |
| --- | --- | --- |
| What counts | `error`, `timeout`, `invalid_header` always; `http_500` and the like if listed in `proxy_next_upstream` | 5xx and local errors; gateway errors, local-origin errors or rates with other detectors |
| When it acts | `max_fails` failures within `fail_timeout` | `consecutive_5xx` in a row, or rates at each sweep |
| Out for | `fail_timeout`, then one trial request | `base_ejection_time` × times ejected, up to `max_ejection_time` |
| Limit on how many | none; every server can be marked down | `max_ejection_percent`, 10% by default |
| Shared by | all workers, with a `zone`; otherwise each worker on its own | the whole process |

## Circuit breakers

A **circuit breaker** caps what Envoy sends to a cluster, so a slow back end makes requests fail fast instead of piling up. Envoy has one on every cluster, with modest defaults: 1,024 connections, 1,024 pending requests, 1,024 active requests and 3 active retries. Set two of them to 1 and send ten slow requests at once:

```sh runnable
cat > ~/lab/envoy/clusters.yaml <<'EOF'
  clusters:
  - name: apps
    type: STATIC
    connect_timeout: 1s
    load_assignment:
      cluster_name: apps
      endpoints:
      - lb_endpoints:
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
    circuit_breakers:
      thresholds:
      - max_connections: 1
        max_pending_requests: 1
EOF
cat ~/lab/envoy/front.yaml ~/lab/envoy/clusters.yaml > ~/lab/envoy/envoy.yaml && ~/lab/envoy/apply
```

```console runnable
$ ( for i in $(seq 10); do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-envoy-overloaded}\n' 'http://api.example.test:8580/slow?s=2' & done; wait ) | sort | uniq -c
      3 200
      7 503 true
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.upstream_(cx_overflow|rq_pending_overflow)'
cluster.apps.upstream_cx_overflow: 4
cluster.apps.upstream_rq_pending_overflow: 7
```
<!-- capture: most of the ten get 503 with x-envoy-overloaded: true and a few get 200; how many depends on the number of worker threads (each may still open one connection per host), so the numbers vary; the pending overflow counter equals the number of 503s -->

- **`thresholds`**: a list, one entry per routing priority; an entry without `priority` is for `DEFAULT`.
- **`max_connections: 1`**: connections to all hosts of the cluster together. When it is full, `upstream_cx_overflow` counts, but the docs add that "Envoy will ensure that a host selected by cluster load balancing has at least one connection allocated", so each worker thread can still open one connection per host; that is why a few requests more than one got through.
- **`max_pending_requests: 1`**: requests waiting for a free connection. One more is refused at once with **503**, the header **`x-envoy-overloaded: true`**, the response flag `UO` in the access log, and the counter `upstream_rq_pending_overflow`.
- `max_requests` (requests in flight, mostly for HTTP/2) and `max_retries` (retries in flight; a `retry_budget` as a share of active requests is the recommended form) complete the set.

"Workers threads share circuit breaker limits", the docs say, and the count is "eventually consistent", so races may let a limit be exceeded by a little. In the command, the parentheses open a subshell, `&` starts each curl in the background so all ten run at once, and `wait` waits for them before `sort` and `uniq -c` count the lines.

nginx's nearest is `max_conns=N` on a `server` in an `upstream` (open source since 1.11.5; with a `zone` it holds across workers). When every server is at its limit, the request fails with 502 and `no live upstreams`; waiting in line for a free connection is NGINX Plus's `queue` directive ([[upstreams-and-load-balancing]]). Limits on clients, `limit_conn` and `limit_req`, are a different job ([[rate-and-connection-limits]]).

## Retries and timeouts

Retries and timeouts belong to the **route** in Envoy, not the cluster: the same back ends can be retried for one path and not for another. Write a new front with a retry policy, and a cluster with all three back ends, app3 still stopped:

```sh runnable
cat > ~/lab/envoy/front.yaml <<'EOF'
admin:
  address:
    socket_address: { address: 127.0.0.1, port_value: 8588 }
static_resources:
  listeners:
  - name: web
    address:
      socket_address: { address: 0.0.0.0, port_value: 8580 }
    filter_chains:
    - filters:
      - name: envoy.filters.network.http_connection_manager
        typed_config:
          "@type": type.googleapis.com/envoy.extensions.filters.network.http_connection_manager.v3.HttpConnectionManager
          stat_prefix: web
          route_config:
            name: local
            virtual_hosts:
            - name: all
              domains: ["*"]
              include_attempt_count_in_response: true
              routes:
              - match: { prefix: "/" }
                route:
                  cluster: apps
                  timeout: 3s
                  retry_policy:
                    retry_on: 5xx
                    num_retries: 2
                    per_try_timeout: 1s
                    retry_host_predicate:
                    - name: envoy.retry_host_predicates.previous_hosts
                      typed_config:
                        "@type": type.googleapis.com/envoy.extensions.retry.host.previous_hosts.v3.PreviousHostsPredicate
                    host_selection_retry_max_attempts: 3
          http_filters:
          - name: envoy.filters.http.router
            typed_config:
              "@type": type.googleapis.com/envoy.extensions.filters.http.router.v3.Router
EOF
cat > ~/lab/envoy/clusters.yaml <<'EOF'
  clusters:
  - name: apps
    type: STATIC
    connect_timeout: 1s
    load_assignment:
      cluster_name: apps
      endpoints:
      - lb_endpoints:
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8083 } } }
EOF
cat ~/lab/envoy/front.yaml ~/lab/envoy/clusters.yaml > ~/lab/envoy/envoy.yaml && ~/lab/envoy/apply
```

- **`include_attempt_count_in_response: true`** (on the virtual host): add `x-envoy-attempt-count` to responses, "how many upstream requests took place". `include_request_attempt_count` sends it to the back end too.
- **`timeout: 3s`**: the route's whole budget, from the end of the client's request to the end of the response, **retries included**. The default is 15 s; `0s` turns it off, which streaming routes need.
- **`retry_on: 5xx`**: retry when the back end answers any 5xx "or does not respond at all (disconnect/reset/read timeout)", which "Includes *connect-failure* and *refused-stream*". Narrower values: `gateway-error` (502, 503, 504 and no answer), `connect-failure`, `reset`, `retriable-status-codes` with a list; join several with commas.
- **`num_retries: 2`**: up to two retries, three attempts in all. The default is 1 once a policy exists; with no policy, Envoy does not retry.
- **`per_try_timeout: 1s`**: the limit for one attempt; an attempt that runs out is retried. Without it, each attempt may use the whole route timeout, and "Envoy will not retry when a request exceeds" that.
- **`retry_host_predicate`** with **`previous_hosts`**: skip hosts already tried, and **`host_selection_retry_max_attempts: 3`**: how many picks to make while looking for one that was not. Without it a retry may go back to the host that just failed.

Between attempts Envoy waits a short back-off with jitter (25 ms base by default). Now the same twelve requests as before, a status every back end returns, and a request slower than the per-try limit:

```console runnable
$ for i in $(seq 12); do curl -sS -m 10 -o /dev/null -w '%{http_code} attempts=%header{x-envoy-attempt-count}\n' http://api.example.test:8580/; done | sort | uniq -c
      8 200 attempts=1
      4 200 attempts=2
$ curl -sS -m 10 -o /dev/null -w '%{http_code} attempts=%header{x-envoy-attempt-count}\n' http://api.example.test:8580/status/503
503 attempts=3
$ curl -sS -m 10 -w ' %{http_code} attempts=%header{x-envoy-attempt-count}\n' 'http://api.example.test:8580/slow?s=2'
upstream request timeout 504 attempts=3
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.upstream_rq_(retry|retry_success|per_try_timeout|timeout)$'
cluster.apps.upstream_rq_per_try_timeout: 2
cluster.apps.upstream_rq_retry: 10
cluster.apps.upstream_rq_retry_success: 4
cluster.apps.upstream_rq_timeout: 1
```
<!-- capture: every one of the twelve succeeds, about a third after a second attempt (those that tried app3 first); /status/503 is tried three times and its 503 passed on; /slow?s=2 times out per try and then on the route's 3 s budget, 504 with "upstream request timeout" (its attempt count may be 2 or 3); the counters' exact values vary -->

- The twelve requests all succeeded: those that picked app3 first failed to connect and were retried on another host. The client never knew; `attempts=2` is the only trace.
- `/status/503` was tried on three hosts; every one answered 503, so after the last retry Envoy passed the back end's 503 on.
- `/slow?s=2` never answered within a second. Each attempt hit `per_try_timeout`, was retried, and the third ran into the route's 3 s budget: **504** with the body `upstream request timeout` and the flag `UT`.
- **`upstream_rq_retry`** counts retries, **`upstream_rq_retry_success`** retries that succeeded, **`upstream_rq_per_try_timeout`** and **`upstream_rq_timeout`** the two kinds of timeout.

The nginx of [[buffering-timeouts-and-errors]] does the same with `proxy_next_upstream` (on by default for `error` and `timeout`; `http_503` and the others only if listed), `proxy_next_upstream_tries` (0, unlimited, by default) and `proxy_next_upstream_timeout` (0, unlimited). Two differences matter. nginx never retries a non-idempotent request (POST, LOCK, PATCH) once it was sent, unless `non_idempotent` is listed; Envoy retries whatever matches `retry_on`, whatever the method, unless `retriable_request_headers` restricts it, for example to `:method` GET. And nginx's retries are on unless turned off, Envoy's are off unless configured.

The timeouts side by side:

| Envoy | Default | nginx | Default |
| --- | --- | --- | --- |
| cluster `connect_timeout` | 5 s | `proxy_connect_timeout` | 60 s |
| route `timeout`: the whole response, retries included | 15 s | none for the whole response; `proxy_read_timeout` is between two reads | 60 s |
| route `retry_policy.per_try_timeout` | the route timeout | `proxy_read_timeout` limits each try | 60 s |
| route `idle_timeout`, or the connection manager's `stream_idle_timeout`: no activity on a request | 5 min | `proxy_read_timeout`, `proxy_send_timeout` | 60 s |
| connection manager `request_timeout`: receiving the whole request | off | `client_header_timeout`, `client_body_timeout` | 60 s |
| retries' total time: the route timeout | 15 s | `proxy_next_upstream_timeout` | unlimited |

The deepest difference is the second row. Envoy limits a response's total time by default, and a back end that streams for a minute gets cut at 15 s unless the route says otherwise. nginx limits only the gap between two reads, so a slow but steady response runs as long as it keeps sending.

```mistakes
- **Leaving `no_traffic_interval` at its default in a quiet cluster.** Checks then run once a minute, and a sick host stays in rotation that long.
- **Outlier detection on a small cluster with the default `max_ejection_percent`.** 10% of three hosts is less than one host, so nothing is ever ejected; raise it or set `always_eject_one_host`.
- **Expecting Envoy to retry like nginx.** Without a `retry_policy` on the route, a failed connection is a 503 for the client.
- **Retries without `previous_hosts`.** The retry can pick the host that just failed.
- **Retrying POST blindly.** Envoy does not check idempotency; restrict retries with `retriable_request_headers` or a narrow `retry_on`.
- **Forgetting the 15 s route timeout.** Long downloads, server-sent events and long polls need `timeout: 0s` on their route.
- **Reading a circuit breaker's 503 as a back end failure.** Look for `x-envoy-overloaded` and the `UO` flag.
```

## Practice

```quiz
id: rb-panic
question: "A cluster has four hosts; active health checks mark three of them unhealthy. With default settings, where do requests go?"
options:
  - "Only to the healthy host"
  - text: "To all four: with 25% healthy, below the 50% panic threshold, Envoy ignores health"
    correct: true
  - "Nowhere: Envoy answers 503 no healthy upstream"
  - "To the three unhealthy ones, to test them"
explain: "Below healthy_panic_threshold (50% by default), Envoy balances over every host and counts lb_healthy_panic, assuming the checks are what failed."
```

```quiz
id: rb-percent
question: "A cluster of three hosts has `outlier_detection: { consecutive_5xx: 3 }` and nothing else. One host refuses every connection. What happens?"
options:
  - "It is ejected after three failures"
  - text: "It is never ejected: one host is 33% of the cluster, above the default max_ejection_percent of 10%"
    correct: true
  - "It is ejected after five failures, the default"
  - "Envoy refuses the configuration"
explain: "Raise max_ejection_percent (50 allows one of two or one of three) or set always_eject_one_host."
```

```quiz
id: rb-overloaded
question: "A client gets 503 with `x-envoy-overloaded: true`. What happened?"
options:
  - "The back end answered 503"
  - "No host was healthy"
  - text: "A circuit breaker on the cluster overflowed, so Envoy refused the request without sending it"
    correct: true
  - "The route timeout ran out"
explain: "Overflowing max_pending_requests (or the other thresholds) answers 503 with that header and the UO flag, and counts upstream_rq_pending_overflow."
```

```quiz
id: rb-timeout
question: "A route has `timeout: 3s` and `retry_policy: { retry_on: 5xx, num_retries: 2 }` with no `per_try_timeout`. The back end answers after 5 seconds. What does the client get?"
options:
  - "The answer, after 5 seconds"
  - "504 after 9 seconds, three tries of 3 seconds"
  - text: "504 after 3 seconds, with no retry"
    correct: true
  - "503 at once"
explain: "The route timeout covers the request and all its retries, and Envoy does not retry once it is reached. per_try_timeout makes slow attempts retryable."
```

```quiz
id: rb-nginx
question: "Which of these needs NGINX Plus in nginx but is in Envoy's open-source build?"
options:
  - "Passive failure counting"
  - "Retrying on the next server"
  - text: "Active health checks, and a queue for requests when every server is at its connection limit"
    correct: true
  - "A limit on connections per server"
explain: "max_fails, proxy_next_upstream and max_conns are open source; health_check and queue are NGINX Plus. Envoy has health checks and pending request queues (with their circuit breaker) built in."
```

```task
id: rb-active
title: Take a sick back end out with health checks
goal: |
  Three back ends run, and `app3`'s `/health` answers 503. The setup wrote `~/lab/envoy/front.yaml` and `~/lab/envoy/clusters.yaml` (the cluster `apps` with all three, no health checks), joined them into `~/lab/envoy/envoy.yaml` and started Envoy; `app3` still gets traffic.

  Add **active HTTP health checks** on `/health` to the cluster so that Envoy marks `app3` as failing its checks and sends requests only to `app1` and `app2`. Join the files again and apply with `~/lab/envoy/apply`.
hints:
  - "`health_checks` is a list on the cluster: `timeout`, `interval`, `unhealthy_threshold`, `healthy_threshold` and `http_health_check: { path: /health }`."
  - "`cat ~/lab/envoy/front.yaml ~/lab/envoy/clusters.yaml > ~/lab/envoy/envoy.yaml && ~/lab/envoy/apply`"
  - "`curl -sS -m 10 http://127.0.0.1:8588/clusters | grep health_flags` shows what Envoy thinks."
setup: |
  nlab backends 3 > /dev/null
  nlab sick app3 > /dev/null
  @include shared/envoy-front.sh
  cat > /home/learner/lab/envoy/clusters.yaml <<'EOF'
    clusters:
    - name: apps
      type: STATIC
      connect_timeout: 1s
      load_assignment:
        cluster_name: apps
        endpoints:
        - lb_endpoints:
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8083 } } }
  EOF
  cat /home/learner/lab/envoy/front.yaml /home/learner/lab/envoy/clusters.yaml > /home/learner/lab/envoy/envoy.yaml
  /home/learner/lab/envoy/apply > /dev/null
checks:
  - name: Envoy marks app3 as failing its active health check
    run: |
      curl -sS -m 10 http://127.0.0.1:8588/clusters 2>&1 | grep '^apps::127.0.0.1:8083::health_flags::' || echo "no health_flags line for 8083"
    match: 'apps::127\.0\.0\.1:8083::health_flags::.*/failed_active_hc.*'
    within: 30
  - name: Nine requests reach only app1 and app2
    run: |
      for i in 1 2 3 4 5 6 7 8 9; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://api.example.test:8580/ 2>&1; done | sort -u | tr '\n' ' '
    expect: app1 app2
    within: 30
solution: |
  cat >> ~/lab/envoy/clusters.yaml <<'EOF'
      health_checks:
      - timeout: 1s
        interval: 2s
        no_traffic_interval: 2s
        unhealthy_threshold: 2
        healthy_threshold: 2
        http_health_check:
          path: /health
  EOF
  cat ~/lab/envoy/front.yaml ~/lab/envoy/clusters.yaml > ~/lab/envoy/envoy.yaml && ~/lab/envoy/apply
```

```task
id: rb-retry
title: No errors while a back end is down
goal: |
  Two back ends were started and `app2` has been stopped. The setup wrote `~/lab/envoy/front.yaml` (every request to the cluster `apps`) and `~/lab/envoy/clusters.yaml` (`apps` with app1 and app2), joined them and started Envoy; about half of the requests now fail with 503.

  Change the configuration so that:

  - every GET gets **200**, by retrying a failed attempt on **another** host;
  - outlier detection **ejects** `app2` after three failures in a row.

  You may edit both files; join them and apply with `~/lab/envoy/apply`.
hints:
  - "Retries go on the route in `front.yaml`: `retry_policy` with `retry_on: connect-failure` (or `5xx`), `num_retries`, and the `previous_hosts` retry host predicate."
  - "Outlier detection goes on the cluster: `outlier_detection` with `consecutive_5xx: 3`. With two hosts, ejecting one is 50% of the cluster, above the default `max_ejection_percent` of 10."
  - "The route line in `front.yaml` is `route: { cluster: apps }`; a flow mapping can hold the whole policy, or rewrite the file in block style."
setup: |
  nlab backends 2 > /dev/null
  @include shared/envoy-front.sh
  cat > /home/learner/lab/envoy/clusters.yaml <<'EOF'
    clusters:
    - name: apps
      type: STATIC
      connect_timeout: 1s
      load_assignment:
        cluster_name: apps
        endpoints:
        - lb_endpoints:
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
  EOF
  cat /home/learner/lab/envoy/front.yaml /home/learner/lab/envoy/clusters.yaml > /home/learner/lab/envoy/envoy.yaml
  /home/learner/lab/envoy/apply > /dev/null
  nlab kill app2 > /dev/null
checks:
  - name: Ten GETs all get 200 from app1
    run: |
      for i in 1 2 3 4 5 6 7 8 9 10; do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' http://api.example.test:8580/ 2>&1; done | sort -u | tr '\n' ' '
    expect: 200 app1
    within: 30
  - name: Outlier detection has ejected app2
    run: |
      for i in 1 2 3 4 5 6 7 8 9 10 11 12; do curl -sS -m 10 -o /dev/null http://api.example.test:8580/ 2>/dev/null; done
      curl -sS -m 10 http://127.0.0.1:8588/clusters 2>&1 | grep '^apps::127.0.0.1:8082::health_flags::' || echo "no health_flags line for 8082"
    match: 'apps::127\.0\.0\.1:8082::health_flags::.*/failed_outlier_check.*'
    within: 60
  - name: Envoy counted retries
    run: |
      n=$(curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=upstream_rq_retry' 2>/dev/null | awk -F': ' '$1 == "cluster.apps.upstream_rq_retry" {print $2}')
      if [ "${n:-0}" -gt 0 ]; then echo "retries counted"; else echo "cluster.apps.upstream_rq_retry is ${n:-missing}"; fi
    expect: retries counted
    within: 30
solution: |
  sed -i 's|route: { cluster: apps }|route: { cluster: apps, retry_policy: { retry_on: connect-failure, num_retries: 2, retry_host_predicate: [{ name: envoy.retry_host_predicates.previous_hosts, typed_config: { "@type": type.googleapis.com/envoy.extensions.retry.host.previous_hosts.v3.PreviousHostsPredicate } }], host_selection_retry_max_attempts: 3 } }|' ~/lab/envoy/front.yaml
  cat >> ~/lab/envoy/clusters.yaml <<'EOF'
      outlier_detection:
        consecutive_5xx: 3
        max_ejection_percent: 50
  EOF
  cat ~/lab/envoy/front.yaml ~/lab/envoy/clusters.yaml > ~/lab/envoy/envoy.yaml && ~/lab/envoy/apply
```
