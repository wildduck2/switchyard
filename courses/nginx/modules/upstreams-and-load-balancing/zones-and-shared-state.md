---
id: zones-and-shared-state
title: "Workers, zones and shared state"
summary: "nginx balances in each worker process, and without a zone each worker keeps its own copy of the group: its own rotation, its own connection counts, its own failures. Watch four workers rotate separately, give the group a zone and watch one rotation for all, size a zone and share one between groups, cap a server with max_conns and see the cap hold across workers, read the no live upstreams error when every server is full, and know what NGINX Plus's API, the state directive and the old upstream_conf module add."
minutes: 35
objectives:
  - "Say what run-time state a group has, and why each worker keeps its own copy without a `zone`"
  - "See each worker's own rotation with `$pid` and `reuseport`, and one shared rotation with `zone`"
  - "Write `zone name size;`, know the minimum size, and share one zone between groups"
  - "Cap a server with `max_conns`, per worker without a zone and in total with one, and read `no live upstreams`"
  - "Name what NGINX Plus adds on top of a zone: the API, `state`, and the discontinued `upstream_conf`"
sources:
  - title: "nginx: zone in upstream"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#zone
  - title: "nginx: state (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#state
  - title: "nginx: the max_conns parameter of server"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server
  - title: "nginx: Module ngx_http_upstream_conf_module (NGINX Plus, until 1.13.10)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_conf_module.html
  - title: "nginx: Module ngx_http_api_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_api_module.html
  - title: "nginx: worker_processes"
    url: https://nginx.org/en/docs/ngx_core_module.html#worker_processes
  - title: "nginx: listen, the reuseport parameter"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#listen
  - title: "nginx source: ngx_http_upstream_zone_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_zone_module.c
---

## Each worker balances alone

nginx's workers are separate processes, each with its own memory ([[what-nginx-is]]). A group is more than its list of servers: while nginx runs, each server also has a **current weight** (where the rotation stands), a count of **active connections** (for `max_conns` and `least_conn`), its **failures** (for `max_fails`) and, with `least_time`, its **average response times**. Without a `zone`, every worker keeps its own copy of all of that, and balances as if it were alone.

The node's worker count is the host's CPU count, so to see it the same everywhere, set four:

```console runnable
$ sudo sed -i 's/^worker_processes .*;/worker_processes 4;/' /etc/nginx/nginx.conf; grep -n '^worker_processes' /etc/nginx/nginx.conf
3:worker_processes 4;

$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```
<!-- capture: line 3 now reads worker_processes 4 -->

Two groups of the same three servers, one with a `zone`:

```sh runnable
sudo tee /etc/nginx/conf.d/zone.conf > /dev/null <<'EOF'
upstream alone {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}

upstream shared {
    zone shared 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}

server {
    listen 80 reuseport;
    server_name example.test;
    add_header X-Worker $pid;

    location /alone/ {
        proxy_pass http://alone/;
    }
    location /shared/ {
        proxy_pass http://shared/;
    }
}
EOF
```

- **`zone shared 64k;`** puts the `shared` group's state in 64 KB of shared memory that every worker maps.
- **`listen 80 reuseport`** gives each worker a listening socket of its own on port 80, and the kernel spreads new connections over them by a hash of the client's address and port ([[performance-tuning]]). Without it the workers share one socket and the kernel may hand most connections to the same worker, which would hide what follows. The stock `default.conf` listens on port 80 too; the option, written once, applies to the port's sockets for both servers.
- **`add_header X-Worker $pid;`**: `$pid` is the process ID of the worker that handled the request.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-worker}' http://example.test/shared/ 2>/dev/null | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ps --ppid "$(cat /run/nginx.pid)" -o pid,args
    PID COMMAND
   2301 nginx: worker process
   2302 nginx: worker process
   2303 nginx: worker process
   2304 nginx: worker process
```
<!-- capture: four worker processes; the PIDs vary -->

Twelve requests to the group without a zone, each on a connection of its own, sorted by the worker that answered:

```console runnable
$ for i in $(seq 12); do curl -sS -m 10 -o /dev/null -w '%header{x-worker} %header{x-app}\n' http://example.test/alone/; done | sort -s -k1,1
2301 app1
2301 app2
2302 app1
2302 app2
2302 app3
2303 app1
2303 app2
2303 app3
2303 app1
2304 app1
2304 app2
2304 app3
```
<!-- capture: each worker's own lines run app1, app2, app3 from wherever that worker's rotation stood; the PIDs and how many each worker got vary -->

**`sort -s -k1,1`** sorts by the first field, the worker, and `-s` keeps the order of lines with the same worker, so each worker's requests read in the order they came. Each worker turned its own rotation, and each started at app1, so app1 got more than its third. Now the group with a zone, unsorted:

```console runnable
$ for i in $(seq 12); do curl -sS -m 10 -o /dev/null -w '%header{x-worker} %header{x-app}\n' http://example.test/shared/; done
2303 app2
2301 app3
2303 app1
2304 app2
2302 app3
2302 app1
2304 app2
2301 app3
2303 app1
2301 app2
2302 app3
2304 app1
```
<!-- capture: the apps in one strict rotation whatever worker answered -->

Whichever worker answered, the next app in one rotation answered with it. Over more requests the difference is the spread:

```console runnable
$ for p in alone shared; do printf '%-9s %s\n' "/$p/" "$(for i in $(seq 40); do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' "http://example.test/$p/"; done | sort | uniq -c | awk '{ printf "%s %s  ", $2, $1 }')"; done
/alone/   app1 16  app2 13  app3 11
/shared/  app1 14  app2 13  app3 13
```
<!-- capture: /shared/ within one of 13 or 14 each; /alone/ uneven, by how much depends on the workers -->

What a missing zone costs grows with the method: round robin is a little uneven, as here; `least_conn` counts only its own worker's connections and sends work to a server another worker has buried; `max_conns` allows that many per worker; a dead server is found dead once by every worker, which [[health-failover-and-affinity]] shows; `least_time` learns each server's speed four times over. A zone fixes all of them at once.

## zone

| Syntax | Default | Context |
| --- | --- | --- |
| `zone name [size];` | none | `upstream` |

[`zone`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#zone) (1.9.0) "Defines the name and size of the shared memory zone that keeps the group's configuration and run-time state that are shared between worker processes." It is open source, and with it every worker sees the same current weights, connection counts, failures and timings. Each worker still has its own **connections**: an open socket belongs to a process, so the keepalive pools of the fifth lesson stay per worker.

**The size** must be at least eight memory pages, 32 KB with the usual 4 KB pages:

```console runnable
$ printf 'upstream tiny {\n    zone tiny 16k;\n    server 127.0.0.1:8081;\n}\n' | sudo tee /etc/nginx/conf.d/tiny.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/tiny.conf
nginx: [emerg] zone "tiny" is too small in /etc/nginx/conf.d/tiny.conf:2
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: zone "tiny" is too small, line 2 (the node's page size is 4 KB) -->

The docs' examples use 64k for groups of a few servers, and that holds them with room to spare. A zone is filled when nginx reads the configuration, and again while it runs when `resolve` adds servers (the last lesson); a zone that runs out then logs `cannot add new server to upstream "NAME", memory exhausted`, so give groups that resolve names room to grow.

**Sharing** one zone between groups: "Several groups may share the same zone. In this case, it is enough to specify the size only once."

```nginx
upstream api {
    zone groups 256k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}
upstream admin {
    zone groups;
    server 127.0.0.1:8083;
}
```

One allocation for many small groups, each still with its own servers and state inside it.

What a zone holds does not survive a reload: the new workers build the group's state again from the configuration, with every count and failure at zero ([[health-failover-and-affinity]]).

## max_conns

`max_conns=number` (1.11.5, NGINX Plus only from 1.5.9 until then) "limits the maximum number of simultaneous active connections to the proxied server", and "If the server group does not reside in the shared memory, the limitation works per each worker process." A server at its limit is skipped like an unavailable one: the next server, then the backups, then nothing. Two groups to see both:

```sh runnable
sudo tee /etc/nginx/conf.d/zone.conf > /dev/null <<'EOF'
upstream capped {
    zone capped 64k;
    server 127.0.0.1:8081 max_conns=1;
    server 127.0.0.1:8082 backup;
}

upstream single {
    zone single 64k;
    server 127.0.0.1:8081 max_conns=1;
}

server {
    listen 80 reuseport;
    server_name example.test;

    location /capped/ {
        proxy_pass http://capped/;
    }
    location /single/ {
        proxy_pass http://single/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://example.test/capped/ 2>/dev/null | grep -q app || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; (for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' 'http://example.test/capped/slow?s=2' & done; wait) | sort
200 app1
200 app2
200 app2
```
<!-- capture: one app1 and two app2 -->

- **`( ... & ... ; wait)`** starts the three curls at once in a subshell, which prints no job numbers, and waits for all three. **`/capped/slow?s=2`** reaches labapp as `/slow?s=2`, an answer that takes two seconds, so all three are in progress together.
- **app1** took one, its limit; nginx sent the other two to the backup. The three connections arrived on whatever workers the kernel chose, and the zone counted them together. Without the zone, each worker would have allowed app1 one of its own.

With no server left to take it, the request fails:

```console runnable
$ (for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' 'http://example.test/single/slow?s=2' & done; wait) | sort; tail -n 1 /var/log/nginx/error.log
200 app1
502
2026/11/16 11:02:11 [error] 2303#2303: *58 no live upstreams while connecting to upstream, client: 127.0.0.1, server: example.test, request: "GET /single/slow?s=2 HTTP/1.1", upstream: "http://single/slow?s=2", host: "example.test"
```
<!-- capture: one 200 from app1 and one 502 with no X-App; the error log's no live upstreams -->

**`no live upstreams`** means nginx found no server it could use: all at `max_conns`, failed, or `down`. The client got a 502 from nginx itself, without asking anyone. NGINX Plus has a `queue` directive that holds such requests for a while instead ([[health-failover-and-affinity]]); open-source nginx answers at once, so give `max_conns` a backup or a second server.

`max_conns` counts **active** connections, the ones carrying a request. The idle ones in the keepalive pool are not counted, and the docs warn: "If idle keepalive connections, multiple workers, and the shared memory are enabled, the total number of active and idle connections to the proxied server may exceed the max_conns value." A back end that cannot hold more than N open connections in total needs `max_conns` and a pool sized with the fifth lesson in mind.

## Changing a group while nginx runs

In open-source nginx a group changes when the configuration does: edit the file, `nginx -t`, reload. A reload is graceful, but it starts new workers, rebuilds every zone and drops every worker's connection pool. The other open-source way is DNS: with `resolve` (1.27.3), nginx adds and removes the addresses a name resolves to without a reload, the last lesson. Beyond that, the zone docs go on: "Additionally, as part of our commercial subscription, such groups allow changing the group membership or modifying the settings of a particular server without the need of restarting nginx."

| NGINX Plus | What it does | The open-source way |
| --- | --- | --- |
| [ngx_http_api_module](https://nginx.org/en/docs/http/ngx_http_api_module.html), version 10 | A REST API over a group in a zone: `GET` and `POST` on `/api/10/http/upstreams/NAME/servers/` list and add servers; `PATCH` and `DELETE` on `.../servers/ID` change one, for example to `down`, or remove it | Edit the configuration and reload; `resolve` for membership that DNS can express |
| `state file;` (1.9.7) | "Specifies a file that keeps the state of the dynamically configurable group", so servers added through the API survive a restart. "The directive cannot be used along with the server directive." | The configuration file is the state |
| [ngx_http_upstream_conf_module](https://nginx.org/en/docs/http/ngx_http_upstream_conf_module.html) and its `upstream_conf;` directive | The API's predecessor: "This module was available as part of our commercial subscription until 1.13.10. It was superseded by the ngx_http_api_module module in 1.13.3." It took commands in the query string: `http://127.0.0.1/upstream_conf?add=&upstream=backend&server=127.0.0.1:8080` | Nothing to port: configurations that still have it fail `nginx -t` everywhere |

The `state` example in the docs is `state /var/lib/nginx/state/servers.conf;`, with the warning that "Changes made during configuration reload or binary upgrade can be lost". Angie, the fork of [[forks-and-relatives]], offers runtime upstream changes through its own API in its commercial edition, and dynamic upstreams from Docker labels in the free one.

```console runnable
$ sudo rm /etc/nginx/conf.d/zone.conf; sudo sed -i 's/^worker_processes .*;/worker_processes auto;/' /etc/nginx/nginx.conf; sudo nginx -s reload
```

```mistakes
- **Leaving out `zone` and trusting the counts.** Each worker balances, counts connections and learns failures alone.
- **Expecting `max_conns` to hold across workers without a zone.** It is per worker then.
- **A zone smaller than eight pages.** `zone "NAME" is too small`.
- **Giving every group of many small ones its own zone and size.** Share one zone, size it once.
- **`max_conns` on every server and no backup.** When all are full, clients get 502 at once: `no live upstreams`.
- **Reading `max_conns` as a cap on open connections.** It counts active ones; idle pooled connections come on top.
```

## Practice

```quiz
id: zs-state
question: "Which of these does each worker keep for itself when a group has no `zone`? Choose all that apply."
options:
  - text: "Where the round-robin rotation stands"
    correct: true
  - text: "Each server's count of active connections"
    correct: true
  - text: "Each server's failures"
    correct: true
  - "The list of servers in the configuration file"
explain: "The configuration is the same everywhere; the run-time state is per worker unless it lives in a zone."
```

```quiz
id: zs-maxconns
question: "nginx runs 4 workers, and a group without a zone has `server 127.0.0.1:8081 max_conns=10;`. How many active connections can app1 get?"
options:
  - "10"
  - text: "Up to 40, 10 per worker"
    correct: true
  - "Unlimited: max_conns needs NGINX Plus"
  - "4"
explain: "Without shared memory, the limit works per worker process; with a zone it is 10 in total."
```

```quiz
id: zs-nolive
question: "Every server of a group is at its `max_conns`, and there is no backup. What does a new request get?"
options:
  - "It waits until a connection frees up"
  - text: "A 502 from nginx, with `no live upstreams` in the error log"
    correct: true
  - "It goes to the first server anyway"
  - "A 503"
explain: "Open-source nginx has no queue; NGINX Plus's queue directive would hold the request."
```

```quiz
id: zs-share
question: "Two groups should share one zone of 128k. What do they write?"
options:
  - "`zone shared 64k;` in each"
  - text: "`zone shared 128k;` in one and `zone shared;` in the other"
    correct: true
  - "`zone shared 128k;` in the http block"
  - "Groups cannot share a zone"
explain: "Several groups may share the same zone; the size is given once."
```

```quiz
id: zs-plus
question: "Which of these need NGINX Plus? Choose all that apply."
options:
  - "`zone` in an upstream group"
  - text: "Adding a server to a running group through an API, without a reload"
    correct: true
  - text: "`state /var/lib/nginx/state/servers.conf;`"
    correct: true
  - "`max_conns` on a server"
explain: "zone is open source since 1.9.0 and max_conns since 1.11.5; the API and state are commercial, and upstream_conf was until it was discontinued in 1.13.10."
```

```task
id: zs-capped
title: One report at a time
goal: |
  `app1` and `app2` run on 127.0.0.1:8081 and 8082. app1 runs reports, and can only run one at a time; app2 is there for the overflow. The setup writes `/etc/nginx/conf.d/report.conf`: a group `report` with app1, and app2 as a backup, for `www.example.test`. Change the group so that app1 never has more than one request in progress, counted across all of nginx's workers, and requests beyond it go to app2. Reload. labapp's `/slow?s=3` takes three seconds.
setup: |
  nlab backends 2 > /dev/null
  sudo tee /etc/nginx/conf.d/report.conf > /dev/null <<'EOF'
  upstream report {
      server 127.0.0.1:8081;
      server 127.0.0.1:8082 backup;
  }

  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_pass http://report;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`max_conns=1` on app1's line."
  - "Across workers takes shared memory: `zone report 64k;`."
checks:
  - name: three reports at once, app1 takes one and app2 the other two
    run: |
      t=$(mktemp); for i in 1 2 3; do curl -sS -m 15 -o /dev/null -w '%{http_code} %header{x-app}\n' 'http://www.example.test/slow?s=3' >> "$t" 2>&1 & done; wait; sort "$t" | uniq -c | awk '{ print $1, $2, $3 }'; rm -f "$t"
    expect: |
      1 200 app1
      2 200 app2
    within: 45
  - name: the group keeps its state in a zone
    run: |
      sudo nginx -T 2>/dev/null | awk '/^[[:space:]]*upstream[[:space:]]+report[[:space:]]*[{]/ { u = 1 } u && /^[[:space:]]*zone[[:space:]]/ { z = 1 } u && /^[[:space:]]*[}]/ { u = 0 } END { print z ? "zone found" : "no zone in upstream report" }'
    expect: zone found
solution: |
  sudo tee /etc/nginx/conf.d/report.conf > /dev/null <<'EOF'
  upstream report {
      zone report 64k;
      server 127.0.0.1:8081 max_conns=1;
      server 127.0.0.1:8082 backup;
  }

  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_pass http://report;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
