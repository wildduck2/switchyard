---
id: envoy-the-model
title: "Envoy: the model and the admin interface"
summary: "Envoy is a C++ proxy built at Lyft for traffic between services, a CNCF graduated project since 2018: one process with a main thread and worker threads where nginx runs a master and worker processes, configuration as typed data where nginx reads a file of directives, and a hot restart where nginx re-executes its binary. Map its listeners, filters, routes and clusters to nginx's server, location and upstream, write a first bootstrap that answers by itself, check it with envoy --mode validate as nginx -t would, run it on the lab port with the admin interface on loopback, poll /ready, count its worker threads, and read /server_info, /stats, /stats/prometheus, /listeners, /config_dump and /logging beside stub_status and nginx's control API."
minutes: 45
objectives:
  - Say what Envoy was built for, where it came from, and how its release line works
  - Map listeners, filter chains, the HTTP connection manager, routes and clusters to nginx's listen, server, location and upstream
  - Compare Envoy's main thread and worker threads with nginx's master and worker processes, and its hot restart with nginx's binary upgrade
  - Write a bootstrap with an admin interface and a listener that answers by itself, and check it with envoy --mode validate
  - Start Envoy with nlab, poll /ready, and read /server_info, /stats, /stats/prometheus, /listeners and /config_dump
  - Change a logger's level at run time with a POST to /logging, and compare the admin interface with stub_status and the control API
sources:
  - title: "Envoy: what is Envoy (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/what_is_envoy.rst
  - title: "Envoy: threading model (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/intro/threading_model.rst
  - title: "Envoy: hot restart (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/operations/hot_restart.rst
  - title: "Envoy: command line options (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/operations/cli.rst
  - title: "Envoy: initialization (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/operations/init.rst
  - title: "Envoy: administration interface (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/operations/admin.rst
  - title: "Envoy API: bootstrap.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/bootstrap/v3/bootstrap.proto
  - title: "Envoy API: http_connection_manager.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto
  - title: "Envoy source: the worker thread (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/server/worker_impl.cc
  - title: "Envoy source: config validation (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/server/config_validation/server.cc
  - title: "Envoy source: the admin server (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/server/admin/admin.cc
  - title: "Envoy source: the /logging handler (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/server/admin/logs_handler.cc
  - title: "CNCF: Envoy graduation announcement"
    url: https://www.cncf.io/announcement/2018/11/28/cncf-announces-envoy-graduation/
  - title: "nginx: ngx_http_stub_status_module"
    url: https://nginx.org/en/docs/http/ngx_http_stub_status_module.html
---

## What Envoy is for

Envoy describes itself as "an L7 proxy and communication bus designed for large modern service oriented architectures". It was written at Lyft, which ran hundreds of services talking to each other over HTTP and gRPC and wanted every one of those calls to behave the same way: the same retries, the same timeouts, the same statistics and the same tracing, whatever language the service was written in. Its docs put the idea in one line: "The network should be transparent to applications."

The answer was a proxy that runs **beside every service**: "Envoy is a self contained process that is designed to run alongside every application server." A service talks to its local Envoy, and the Envoys talk to each other. That is the **sidecar** pattern, and it is why Envoy became the data plane of service meshes such as Istio (the xDS lesson). The same binary also works as an edge proxy in front of a site, where nginx usually stands.

Lyft released Envoy as open source in 2016 under the Apache 2.0 license. It joined the CNCF, and on 28 November 2018 it graduated, the "third project to graduate, following Kubernetes and Prometheus", described as "a high-performance open source edge, middle, and service proxy". It ships a minor release every quarter, and each is supported for about a year with patch releases. The lab runs **Envoy 1.40.2**, the official release binary.

What it was built for shows in its design, and every lesson of this module comes back to it:

- **Configuration is data, not a language.** A bootstrap file is a protobuf message written as YAML or JSON, and most of it can instead come from a server through an API, xDS, while Envoy runs. nginx reads a file of directives at start and on each reload.
- **The back ends change all the time.** Endpoints, health, retries and limits per cluster are first-class, with active health checks, outlier detection and circuit breakers in the open-source build.
- **Everything is measured.** Each listener, connection manager, cluster and host has its own counters, and the admin interface shows them, with the live configuration, on a port.
- **HTTP/2 and gRPC both ways.** Envoy speaks HTTP/1.1, HTTP/2 and HTTP/3 to clients and HTTP/1.1, HTTP/2 or HTTP/3 to back ends; the docs still call its HTTP/3 support "alpha".

## The nouns, mapped to nginx

| Envoy | What it is | The nearest nginx |
| --- | --- | --- |
| **listener** | an address and port Envoy accepts connections on | `listen` |
| **filter chain** | the list of network filters a connection goes through, chosen per connection (by SNI, port, client address) | the `http` or `stream` module handling the port |
| **network filter** | one step on a connection: the HTTP connection manager, `tcp_proxy`, TLS inspection | the `http` core, `stream`'s `proxy_pass` |
| **HTTP connection manager** (HCM) | the network filter that turns bytes into HTTP requests and runs the HTTP filters | nginx's HTTP core |
| **HTTP filter** | one step on a request and its response, in the order you list them, the router last | a module's phase handler or output filter |
| **route configuration** | virtual hosts, each with its domains and an ordered list of routes | the `server` blocks and their `server_name` |
| **route** | a match (path, prefix, regex, headers) and an action (send to a cluster, answer, redirect) | `location` with `proxy_pass` or `return` |
| **cluster** | a named group of endpoints with a load balancer, health checks and limits | `upstream` |
| **endpoint** | one back end address in a cluster | a `server` line in an `upstream` |
| **admin interface** | an HTTP port with stats, the live configuration and controls | `stub_status` and, since 1.31.5, the control API |

## One process, many threads

nginx runs a **master process** that reads the configuration and starts **worker processes**, each single-threaded with its own event loop; the workers share only what lives in shared memory zones ([[what-nginx-is]]).

Envoy runs **one process** with threads. The docs: "A single primary thread controls various sporadic coordination tasks while some number of worker threads perform listening, filtering, and forwarding."

- The **main thread** fetches and applies configuration (xDS), runs the admin interface, flushes statistics, handles signals and hot restart. It never carries client traffic.
- Each **worker thread** runs its own non-blocking event loop (a libevent "dispatcher") and listens on every listener. "Once a connection is accepted by a listener, the connection spends the rest of its lifetime bound to a single worker thread." That is nginx's rule too: a connection lives in one worker.
- A **file flusher** thread writes access logs to disk, so a worker never blocks on a write.

Workers share configuration through **thread-local storage**: the main thread builds a new routing table or cluster set and posts a copy to each worker, which swaps it in between two events. No worker takes a lock to read it, and no process is replaced to change it. nginx's reload starts new workers with the new configuration instead.

The number of workers comes from `--concurrency`. Its default, in Envoy 1.40's words, is "the minimum of the number of hardware threads, the CPU affinity (cpuset) size, and the cgroup CPU limit on Linux-based systems", so in a container with a CPU limit Envoy runs as many workers as the limit allows (the environment variable `ENVOY_CGROUP_CPU_DETECTION=false` turns the cgroup part off). nginx's `worker_processes auto` counts the CPUs the machine has and ignores a CPU quota. In the lab the two can differ; the lesson reads Envoy's number rather than guessing it.

## Hot restart, and why it is rarer than a reload

nginx changes configuration with a reload (new workers, same master) and changes its binary with `USR2` and `QUIT`: a new master inherits the listening sockets, and the old one drains ([[reloads-and-upgrades]]).

Envoy changes most configuration without any new process: xDS updates apply in the running threads. A **hot restart** is for the rest, a new binary or a new bootstrap file. "Ease of operation is one of the primary goals of Envoy", and the restart works like this:

1. A wrapper starts a new Envoy with `--restart-epoch` one higher than the running one (the docs ship an example wrapper, `hot-restarter.py`).
2. The new process initialises completely, then takes the listening sockets from the old one over a Unix domain socket, and starts accepting.
3. The old process stops accepting and **drains** for `--drain-time-s` (600 s by default), and is shut down after `--parent-shutdown-time-s` (900 s).
4. Counters and gauges move to the new process, so statistics continue. "Existing connections are not transferred": they finish on the old process, as nginx's old workers finish theirs.

The two processes find each other through shared memory named after a **base id** (`/dev/shm/envoy_shared_memory_0` for id 0), so two independent Envoys on one machine need `--base-id` or `--use-dynamic-base-id`. Hot restart is Linux-only, and socket options of an existing listener cannot change across it.

In the lab, `nlab start envoy` stops the running Envoy and starts a new one: a cold restart, which drops open connections. That is fine for lessons, and it is the cost a real deployment avoids with xDS and hot restart.

## A first bootstrap

Envoy reads one file at start, the **bootstrap**. It is the protobuf message `envoy.config.bootstrap.v3.Bootstrap` written as YAML. Write one that answers every request itself, with the lessons' helper first:

```sh runnable
@include shared/envoy-apply.sh
cat > ~/lab/envoy/envoy.yaml <<'EOF'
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
              routes:
              - match: { prefix: "/" }
                direct_response:
                  status: 200
                  body: { inline_string: "hello from envoy\n" }
          http_filters:
          - name: envoy.filters.http.router
            typed_config:
              "@type": type.googleapis.com/envoy.extensions.filters.http.router.v3.Router
EOF
```

The helper, `~/lab/envoy/apply`, checks a file with `envoy --mode validate`, starts it with `nlab start envoy`, and polls `/ready` until the admin interface says `LIVE` (ten seconds at most), all explained below. Every later lesson writes it again, since each lesson starts with an empty `~/lab`.

The bootstrap, field by field:

- **`admin.address.socket_address`**: where the admin interface listens, here `127.0.0.1` port `8588`. `{ address: ..., port_value: ... }` is YAML's flow style, the same as two indented lines. Without an `admin` address, the bootstrap reference says, "Envoy will not start an administration server". The address is loopback on purpose: the admin interface has no authentication, and its docs warn that "It is critical that access to the administration interface is only allowed via a secure network."
- **`static_resources`**: resources written in this file. Its sibling `dynamic_resources` names xDS sources instead, for the xDS lesson.
- **`listeners`**: a list; each item has a **`name`** (`web`, used in the admin interface) and an **`address`**, here every IPv4 address on port 8580, the lab's Envoy port. nginx's `listen 8580;` in one line.
- **`filter_chains`**: the chains a connection can go through. One chain with no `filter_chain_match` takes every connection.
- **`filters`**: the network filters of that chain, in order. Each names an extension by its **`name`**, `envoy.filters.network.http_connection_manager`, and configures it with **`typed_config`**.
- **`"@type"`**: the protobuf type of that `typed_config`, a URL ending in the message name. Every extension's configuration says what it is this way, and Envoy checks the fields against that type. The key is quoted because YAML does not allow `@` at the start of a plain key.
- **`stat_prefix: web`**: the connection manager's statistics are named `http.web.` and then the counter. It is required.
- **`route_config`**: the route table, inline here (an `rds` source would fetch it over xDS). **`name: local`** names it.
- **`virtual_hosts`**: like nginx's `server` blocks, chosen by the request's host. **`domains: ["*"]`** takes every host, as a `default_server` would.
- **`routes`**: an ordered list; the first route whose **`match`** fits wins. **`prefix: "/"`** matches every path.
- **`direct_response`**: Envoy answers itself, here with **`status: 200`** and a **`body`** whose `inline_string` is the text. It is nginx's `return 200 "hello from envoy\n";`.
- **`http_filters`**: the HTTP filters, in order. The **router** (`envoy.filters.http.router`) is the one that forwards a request to a cluster or sends the direct response; the connection manager's reference calls it terminal, and it must be last.

The file is long for what it does. That is Envoy's style: every level is spelled out, because the format is meant to be written by programs (control planes) as often as by people.

## Check it, as nginx -t does

`envoy --version` first, then the check:

```console runnable
$ envoy --version

envoy  version: 2b1f5e9c4a7d0e6f8c3b9a1d5e7f2c4a6b8d0e1f/1.40.2/Clean/RELEASE/BoringSSL

$ envoy --mode validate -l error -c ~/lab/envoy/envoy.yaml
configuration '/home/learner/lab/envoy/envoy.yaml' OK
```
<!-- capture: the version line ends in /1.40.2/Clean/RELEASE/BoringSSL (the commit hash varies; check whether blank lines surround it); validate prints configuration '...' OK -->

The version string has five parts separated by slashes: the source commit, the version, `Clean` (built from an unmodified tree), `RELEASE` (an optimised build, not `DEBUG`) and the TLS library, BoringSSL, Google's fork of OpenSSL. nginx's packages link the system's OpenSSL instead.

- **`--mode validate`**: "Validate the JSON configuration and then exit, printing either an "OK" message (in which case the exit code is 0) or any errors generated by the configuration file (exit code 1). No network traffic is generated, and the hot restart process is not performed". The default mode is `serve`.
- **`-l error`** (`--log-level`): log only errors and worse. At the default `info`, Envoy prints its start-up log first, including a long list of every extension compiled in, which buries the one line that matters.
- **`-c`**: the bootstrap file.

It is `nginx -t` for Envoy, and it checks more than syntax: unknown fields, values out of range, a route that names a cluster nobody defined. Make a mistake to see one:

```console runnable
$ sed 's/port_value: 8580/port_valu: 8580/' ~/lab/envoy/envoy.yaml > ~/lab/envoy/broken.yaml
$ envoy --mode validate -l error -c ~/lab/envoy/broken.yaml; echo "exit $?"
[2026-11-18 10:04:31.218][2311][critical][main] [source/server/config_validation/server.cc:66] error initializing configuration '/home/learner/lab/envoy/broken.yaml': Protobuf message (type envoy.config.bootstrap.v3.Bootstrap reason INVALID_ARGUMENT:(static_resources.listeners[0].address.socket_address) port_valu: Cannot find field.) has unknown fields
exit 1
```
<!-- capture: a critical line that names the file and the unknown field port_valu, then exit 1; the time, thread id, source line and the exact wording vary -->

The log line has Envoy's default format, `[%Y-%m-%d %T.%e][%t][%l][%n] [%g:%#] %v`: the time with milliseconds, the thread id, the level (`critical`), the logger (`main`), the source file and line, and the message. The message names the protobuf type, the path to the bad field and the field. Envoy rejects unknown fields by default; `--allow-unknown-static-fields` would only warn about them, which hides typos.

## Run it

```console runnable
$ ~/lab/envoy/apply
configuration '/home/learner/lab/envoy/envoy.yaml' OK
envoy runs /home/learner/lab/envoy/envoy.yaml, listening on 8580 8588
ready: LIVE
$ curl -sS -m 10 -i http://api.example.test:8580/
HTTP/1.1 200 OK
content-length: 17
content-type: text/plain
date: Wed, 18 Nov 2026 10:05:02 GMT
server: envoy

hello from envoy
```
<!-- capture: nlab lists 8580 and 8588; the answer is 200 with content-type text/plain, server: envoy and the body; the date varies and the header order may differ -->

`nlab start envoy` ran `envoy -c /home/learner/lab/envoy/envoy.yaml` in the background as the learner, with its output in `/var/lib/nlab/log/envoy.log`, and waited until it listened on 8580; it lists every port the process holds, so the admin port shows too. Then the helper polled `/ready`. Envoy initialises its clusters, runs a first round of health checks and waits for what xDS must deliver before its listeners take connections, and `/ready` answers `LIVE` once all that is done; the admin interface is the one place that knows, so the lessons ask it after every start and every change.

The headers are lower case. Envoy keeps header names in lower case internally, as HTTP/2 requires, and writes them that way in HTTP/1.1 too; HTTP header names are case-insensitive, so clients do not care, but a `grep` that expects `Content-Type` would. `server: envoy` is the connection manager's `server_name`, which by default it also writes over a back end's `Server` header.

Envoy's process and its threads:

```console runnable
$ ps -T -o tid=,comm= -p "$(cat /var/lib/nlab/run/envoy.pid)"
   2402 envoy
   2405 envoy
   2406 dog:main
   2407 dog:workers
   2408 wrk:worker_0
   2409 wrk:worker_1
   2410 envoy
$ curl -sS -m 10 http://127.0.0.1:8588/server_info | jq '{version, state, concurrency: .command_line_options.concurrency, uptime_current_epoch}'
{
  "version": "2b1f5e9c4a7d0e6f8c3b9a1d5e7f2c4a6b8d0e1f/1.40.2/Clean/RELEASE/BoringSSL",
  "state": "LIVE",
  "concurrency": 2,
  "uptime_current_epoch": "14s"
}
```
<!-- capture: one wrk:worker_N thread per worker, as many as concurrency in /server_info (2 here; the node's own number may differ); the other threads' names and the uptime vary -->

- **`ps -T`** lists threads; **`-o tid=,comm=`** prints each thread's id and name without a header. `nlab`'s pid file holds Envoy's own pid.
- **`wrk:worker_0`**, **`wrk:worker_1`**: the workers. Envoy names each thread `wrk:` and the worker's name when it starts it. Their number equals `concurrency` below.
- The other threads are the main thread (named `envoy`, like the process) and helpers whose names vary by build: the watchdogs (`dog:`), which notice a thread that stops making progress, and the file flusher.
- **`/server_info`**: a JSON summary. `version` is `--version`'s string; `state` is `LIVE` once Envoy serves (`PRE_INITIALIZING`, `INITIALIZING` and `DRAINING` are the others); `command_line_options` holds every flag with its value, `concurrency` among them; `uptime_current_epoch` counts since this process started, `uptime_all_epochs` since the first of a chain of hot restarts.

nginx shows its own as processes, `ps -o pid,comm -C nginx`: one `nginx` master and its workers, never threads (unless `aio threads` is on, [[performance-tuning]]).

## The admin interface

Everything Envoy knows about itself is on the admin port, as plain text or JSON. The most used paths:

| Path | What it gives | Changes Envoy? |
| --- | --- | --- |
| `/ready` | `LIVE` and 200 when serving, the state and 503 otherwise | no |
| `/server_info` | version, state, flags, uptime | no |
| `/stats` | every counter, gauge and histogram, `name: value` per line; `?filter=REGEX`, `?usedonly`, `?format=json` | no |
| `/stats/prometheus` | the same in Prometheus's text format, to be scraped | no |
| `/clusters` | each cluster's settings and each host's health and counters; `?format=json` | no |
| `/listeners` | each listener and the address it listens on | no |
| `/config_dump` | the whole live configuration as JSON; `?resource=`, `?mask=`, `?name_regex=` narrow it | no |
| `/runtime` | the runtime layers: values that can change while Envoy runs | no |
| `/certs` | the TLS certificates in use, with their expiry | no |
| `/logging` | lists loggers; with parameters, changes their levels | yes (POST) |
| `/healthcheck/fail`, `/healthcheck/ok` | make Envoy's own health check filter fail, or pass again, so a load balancer in front stops sending before maintenance | yes (POST) |
| `/drain_listeners` | stop accepting and drain | yes (POST) |
| `/reset_counters` | set every counter to zero | yes (POST) |
| `/quitquitquit` | exit | yes (POST) |

`curl -sS -m 10 http://127.0.0.1:8588/help` lists them all. Ask the plain ones:

```console runnable
$ for i in 1 2 3; do curl -sS -m 10 -o /dev/null http://api.example.test:8580/; done
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=http.web.downstream_rq_.xx'
http.web.downstream_rq_1xx: 0
http.web.downstream_rq_2xx: 4
http.web.downstream_rq_3xx: 0
http.web.downstream_rq_4xx: 0
http.web.downstream_rq_5xx: 0
$ curl -sS -m 10 http://127.0.0.1:8588/stats/prometheus | grep '^envoy_http_downstream_rq_xx{.*"web"'
envoy_http_downstream_rq_xx{envoy_response_code_class="1",envoy_http_conn_manager_prefix="web"} 0
envoy_http_downstream_rq_xx{envoy_response_code_class="2",envoy_http_conn_manager_prefix="web"} 4
envoy_http_downstream_rq_xx{envoy_response_code_class="3",envoy_http_conn_manager_prefix="web"} 0
envoy_http_downstream_rq_xx{envoy_response_code_class="4",envoy_http_conn_manager_prefix="web"} 0
envoy_http_downstream_rq_xx{envoy_response_code_class="5",envoy_http_conn_manager_prefix="web"} 0
$ curl -sS -m 10 http://127.0.0.1:8588/listeners
web::0.0.0.0:8580
$ curl -sS -m 10 http://127.0.0.1:8588/config_dump | jq -r '.configs[]."@type"'
type.googleapis.com/envoy.admin.v3.BootstrapConfigDump
type.googleapis.com/envoy.admin.v3.ClustersConfigDump
type.googleapis.com/envoy.admin.v3.ListenersConfigDump
type.googleapis.com/envoy.admin.v3.ScopedRoutesConfigDump
type.googleapis.com/envoy.admin.v3.RoutesConfigDump
type.googleapis.com/envoy.admin.v3.SecretsConfigDump
```
<!-- capture: 2xx is 4 (the three requests and the earlier one); the Prometheus labels and their order; the listener line; the list of config dump types and their order -->

- **`/stats?filter=...`**: a regular expression, matched anywhere in each stat name. `downstream_rq_2xx` counts responses with a 2xx status sent to clients ("downstream" is the client side in Envoy's words, "upstream" the back end side). A `.` matches any character, the digit among them; a `[0-9]` there would need `curl -g`, since curl reads square brackets in a URL as a range of its own.
- **`/stats/prometheus`**: the same counters, renamed for Prometheus: parts of the name that vary become labels (`envoy_response_code_class="2"`, the connection manager's prefix), so one metric holds every class. Envoy calls this **tag extraction**. Point a Prometheus scrape job at this path and nothing else is needed; nginx needs an exporter that reads `stub_status`, or NGINX Plus's API ([[observability]]).
- **`/listeners`**: `name::address`.
- **`/config_dump`**: one entry per kind of resource, each with its `@type`. The bootstrap dump is the file as Envoy understood it, with defaults filled in; the others show what is live, including what xDS delivered and when. `?resource=static_listeners` or `?mask=` cut it down.

Compare nginx's built-in view of itself, `stub_status`: seven numbers for the whole server (active connections, accepts, handled, requests, reading, writing, waiting), nothing per `server`, per `upstream` or per back end. Per-upstream numbers are NGINX Plus's API. The control API of nginx 1.31.5 and later (`nginx -l`, [[reloads-and-upgrades]]) lists processes and reloads configuration; it shows no traffic and changes no back ends. Envoy's admin interface does all of that and more on one port, which is also why it must never face the network.

## Log levels while it runs

A path that changes something refuses GET:

```console runnable
$ curl -sS -m 10 -w ' %{http_code}\n' 'http://127.0.0.1:8588/logging?http=debug'
Method GET not allowed, POST required. 405
$ curl -sS -m 10 -X POST 'http://127.0.0.1:8588/logging?http=debug' | grep -E '^  (http|router):'
  http: debug
  router: info
$ curl -sS -m 10 -o /dev/null http://api.example.test:8580/
$ grep -m 2 '\[http\]' /var/lib/nlab/log/envoy.log
[2026-11-18 10:07:12.479][2408][debug][http] [source/common/http/conn_manager_impl.cc:385] [Tags: "ConnectionId":"3"] new stream
[2026-11-18 10:07:12.480][2408][debug][http] [source/common/http/conn_manager_impl.cc:1150] [Tags: "ConnectionId":"3","StreamId":"1186475125123456789"] request headers complete (end_stream=true):
$ curl -sS -m 10 -X POST 'http://127.0.0.1:8588/logging?level=info' > /dev/null
```
<!-- capture: GET gets 405 with that text; after the POST http is at debug and router still at info; the connection manager's debug lines for the request (their text, source lines and ids vary) -->

- **`POST /logging?http=debug`**: set one logger, `http` (the connection manager's), to `debug`. Envoy's log is split into named loggers (`admin`, `config`, `connection`, `http`, `router`, `upstream`, `health_checker` and many more); the answer lists them all, `active loggers:` and then `  name: level` per line. The `grep` keeps two.
- **`?level=info`**: set every logger at once; `?paths=a:debug,b:info` sets several.
- The debug lines came from the worker thread that served the request (the id in the second bracket is a worker's) and are tagged with the connection and stream they belong to. After `request headers complete`, Envoy prints the request's headers on lines of their own.

nginx sets its log level with `error_log` in the configuration, so changing it means a reload, and `debug` needs the `nginx-debug` binary; `debug_connection` narrows debugging to some clients ([[troubleshooting]]). Envoy turns one logger up for a minute and back down, in the running process. Its access log, one line per request, is a different thing: a filter configured per listener, in the next lesson.

```mistakes
- **Putting the admin interface on 0.0.0.0.** It has no authentication, and a POST to `/quitquitquit` stops Envoy. Bind it to loopback or a Unix socket.
- **Trusting `nlab start` alone after a change.** A process that listens is not always one that is ready; poll `/ready` for `LIVE`.
- **Running `envoy` without `--mode validate` to test a file.** In serve mode a good file starts a second Envoy, which fights the first for its ports and its hot restart memory.
- **Reading Envoy's default log level as quiet.** At `info`, a start prints hundreds of lines; use `-l error` for checks and `/logging` for focused debugging.
- **Assuming the worker count.** It follows hardware threads, the cpuset and the cgroup limit; read `concurrency` in `/server_info`.
- **Grepping capitalised header names.** Envoy writes them in lower case; use `grep -i`.
```

## Practice

```quiz
id: em-threads
question: "How does Envoy spread client connections over CPUs, compared with nginx?"
options:
  - text: "One process: worker threads each run an event loop and keep a connection for its whole life; nginx uses worker processes"
    correct: true
  - "A process per connection, like Apache's prefork"
  - "One event loop on the main thread, which hands requests to a thread pool"
  - "The same as nginx: a master process and worker processes"
explain: "The main thread handles configuration, admin and stats; worker threads, as many as --concurrency, carry the traffic. nginx's workers are processes that share only shared memory zones."
```

```quiz
id: em-concurrency
question: "In a container limited to 2 CPUs on a 16-CPU host, with no --concurrency flag, how many workers does Envoy 1.40 start?"
options:
  - "16, one per hardware thread"
  - text: "2, the cgroup CPU limit"
    correct: true
  - "1"
  - "As many as listeners"
explain: "The default is the minimum of hardware threads, the cpuset size and the cgroup CPU limit. nginx's worker_processes auto would count the CPUs it sees."
```

```quiz
id: em-validate
question: "What does `envoy --mode validate -c envoy.yaml` do?"
options:
  - "Starts Envoy and stops it after the first request"
  - text: "Loads and checks the configuration, prints OK and exits 0, or prints the errors and exits 1, without opening any port"
    correct: true
  - "Checks only the YAML syntax"
  - "Asks the running Envoy to load the file and reports whether it took it"
explain: "Validate mode builds the whole configuration (unknown fields, missing clusters, bad values) but generates no network traffic and skips hot restart, so it can run beside a serving Envoy, like nginx -t."
```

```quiz
id: em-post
question: "`curl http://127.0.0.1:8588/logging?level=debug` answers 405. Why?"
options:
  - "The admin interface needs a password"
  - text: "Paths that change Envoy's state accept only POST"
    correct: true
  - "level is not a parameter of /logging"
  - "Log levels can only change with a restart"
explain: "The admin server refuses any method but POST for /logging, /quitquitquit, /drain_listeners and the other mutating paths, so a stray GET from a browser or a crawler cannot change anything."
```

```quiz
id: em-hot
question: "During an Envoy hot restart, what happens to a client's open connection?"
options:
  - "It moves to the new process with its socket"
  - text: "It stays on the old process, which drains and then exits; new connections go to the new process"
    correct: true
  - "It is closed at once"
  - "It is paused until the new process is ready"
explain: "The new process takes the listening sockets and the statistics, not the connections. nginx's binary upgrade works the same way: old workers finish what they have."
```

```task
id: em-pong
title: An Envoy that answers by itself
goal: |
  Write `~/lab/envoy/pong.yaml`, an Envoy bootstrap with:

  - the admin interface on **127.0.0.1** port **8588** only;
  - a listener on port **8580**, for every host, where `/ping` exactly gets **200** with the body `pong` and a newline, and every other path gets **404** with the body `not here` and a newline, both answered by Envoy itself.

  Check it with `envoy --mode validate`, and run it with `~/lab/envoy/apply ~/lab/envoy/pong.yaml` (the setup wrote the helper).
hints:
  - "Start from the lesson's bootstrap. Two routes, in order: `match: { path: \"/ping\" }` with a `direct_response`, then `match: { prefix: \"/\" }` with another."
  - "`path` matches the whole path exactly; `prefix: \"/\"` matches everything, so it must come second."
  - "`ss -Hltn 'sport = :8588'` shows the address the admin interface listens on."
setup: |
  @include shared/envoy-apply.sh
  nlab stop envoy > /dev/null 2>&1 || true
  rm -f /home/learner/lab/envoy/pong.yaml
checks:
  - name: Envoy is live
    run: curl -sS -m 5 http://127.0.0.1:8588/ready 2>&1
    expect: LIVE
    within: 30
  - name: /ping gets 200 pong
    run: |
      printf '%s %s\n' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test:8580/ping 2>&1)" "$(curl -sS -m 10 http://api.example.test:8580/ping 2>&1)"
    expect: 200 pong
    within: 30
  - name: Any other path gets 404 not here
    run: |
      for u in /other /ping/x; do printf '%s %s; ' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "http://api.example.test:8580$u" 2>&1)" "$(curl -sS -m 10 "http://api.example.test:8580$u" 2>&1)"; done; echo
    expect: 404 not here; 404 not here;
    within: 30
  - name: The admin interface listens on 127.0.0.1 only
    run: ss -Hltn 'sport = :8588' | awk '{print $4}' | sort -u | tr '\n' ' '
    expect: 127.0.0.1:8588
    within: 30
solution: |
  cat > ~/lab/envoy/pong.yaml <<'EOF'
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
                routes:
                - match: { path: "/ping" }
                  direct_response:
                    status: 200
                    body: { inline_string: "pong\n" }
                - match: { prefix: "/" }
                  direct_response:
                    status: 404
                    body: { inline_string: "not here\n" }
            http_filters:
            - name: envoy.filters.http.router
              typed_config:
                "@type": type.googleapis.com/envoy.extensions.filters.http.router.v3.Router
  EOF
  ~/lab/envoy/apply ~/lab/envoy/pong.yaml
```

```task
id: em-logger
title: Debug one logger without a restart
goal: |
  The setup started the lesson's Envoy (`~/lab/envoy/envoy.yaml`) and noted its process id.

  Turn the **`router`** logger up to **`debug`** in that running Envoy, leaving every other logger, `http` among them, at `info`. Do not start Envoy again.
hints:
  - "The admin interface on 127.0.0.1:8588 changes log levels at `/logging`, with a parameter named after the logger."
  - "It accepts only POST: `curl -X POST`."
  - "`?level=debug` would change every logger, not just one."
setup: |
  @include shared/envoy-hello.sh
  cat /var/lib/nlab/run/envoy.pid > /home/learner/lab/envoy/setup.pid
checks:
  - name: router is at debug and http at info
    run: |
      curl -sS -m 10 -X POST http://127.0.0.1:8588/logging 2>&1 | grep -E '^  (http|router):' | sort | tr -d ' ' | tr '\n' ' '
    expect: http:info router:debug
    within: 30
  - name: It is the same Envoy the setup started, with router at debug
    run: |
      r=$(curl -sS -m 10 -X POST http://127.0.0.1:8588/logging 2>&1 | grep -E '^  router:' | tr -d ' ')
      if [ "$(cat /var/lib/nlab/run/envoy.pid 2>/dev/null)" = "$(cat /home/learner/lab/envoy/setup.pid 2>/dev/null)" ]; then echo "same process, $r"; else echo "Envoy was started again, $r"; fi
    expect: same process, router:debug
    within: 30
solution: |
  curl -sS -m 10 -X POST 'http://127.0.0.1:8588/logging?router=debug'
```
