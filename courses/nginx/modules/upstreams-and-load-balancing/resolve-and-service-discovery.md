---
id: resolve-and-service-discovery
title: "Following DNS: resolve, resolver and service"
summary: "A name in a server line is resolved once, when nginx starts. With the resolve parameter, open source since 1.27.3, nginx keeps resolving it while it runs and adds and removes servers as the answer changes, keeping the group's method, zone and connection pool. Meet its two requirements as nginx -t states them, grow a group from one server to three and shrink it again through the lab DNS without a reload, see a failed lookup keep the last addresses, know what service= does with SRV records, and compare how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the cloud load balancers balance."
minutes: 45
objectives:
  - "Keep a server line's name resolving while nginx runs with `resolve`, open source since 1.27.3"
  - "Meet its requirements, a `zone` and a `resolver` in `http` or in the upstream block, and read the `nginx -t` errors without them"
  - "Configure `resolver` and `resolver_timeout` in the upstream block (1.27.3), with `valid=` and `ipv6=off`"
  - "Grow and shrink a group from DNS without a reload, and see a failed lookup keep the last addresses"
  - "Explain `service=`: how the SRV name is built, priorities as primary and backup, and its rules"
  - "Compare the load balancing methods of Apache httpd, HAProxy, Caddy, Traefik, Envoy and the cloud load balancers with nginx's"
sources:
  - title: "nginx: server, the resolve and service parameters"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#resolve
  - title: "nginx: resolver in upstream"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#resolver
  - title: "nginx: resolver_timeout in upstream"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#resolver_timeout
  - title: "nginx: resolver in the core module"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#resolver
  - title: "nginx: resolver_timeout in the core module"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#resolver_timeout
  - title: "nginx: CHANGES (1.27.3: resolve, resolver and resolver_timeout in upstream)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_http_upstream_zone_module.c (resolving at run time)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_zone_module.c
  - title: "pebble-challtestsrv: the lab DNS and its management API"
    url: https://github.com/letsencrypt/pebble/blob/main/cmd/pebble-challtestsrv/README.md
  - title: "Apache httpd: mod_proxy_balancer"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_balancer.html
  - title: "Apache httpd: mod_proxy (BalancerMember loadfactor, lbset, status, lbmethod)"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy.html
  - title: "Apache httpd: mod_lbmethod_bybusyness"
    url: https://httpd.apache.org/docs/2.4/mod/mod_lbmethod_bybusyness.html
  - title: "HAProxy 3.2 configuration manual (balance, hash-type)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy 3.4 configuration manual (random as the default)"
    url: https://docs.haproxy.org/3.4/configuration.html
  - title: "Caddy: reverse_proxy, load balancing"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Traefik: HTTP services, load balancing strategies"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/
  - title: "Envoy: supported load balancers"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/intro/arch_overview/upstream/load_balancing/load_balancers.rst
  - title: "Envoy: the cluster's LbPolicy (cluster.proto)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/config/cluster/v3/cluster.proto
  - title: "AWS: Application Load Balancer target group attributes (routing algorithm)"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-target-group-attributes.html
  - title: "Google Cloud Load Balancing: backend services (localityLbPolicy, balancing modes)"
    url: https://docs.cloud.google.com/load-balancing/docs/backend-service
---

## Names that move

[[reverse-proxy-basics]] showed the two ways nginx turns a name into addresses. A name in a plain `proxy_pass` or `server` line is resolved once, by the system, when nginx reads its configuration, and kept until the next reload. A name in a `proxy_pass` with variables is resolved per request by nginx's own resolver, which needs a `resolver` line and never reads `/etc/hosts`, but loses the group: no method, no zone, no shared pool. Addresses change all the time: containers restart with new IPs, a cloud load balancer moves, a Kubernetes headless service or a Consul DNS name lists whichever instances run now.

The `resolve` parameter of `server` joins the two: the group stays a group, and nginx keeps its servers in step with DNS. It "monitors changes of the IP addresses that correspond to a domain name of the server, and automatically modifies the upstream configuration without the need of restarting nginx (1.5.12). The server group must reside in the shared memory." And: "In order for this parameter to work, the `resolver` directive must be specified in the http block or in the corresponding upstream block." It was NGINX Plus only until 1.27.3, whose changelog reads "Feature: the "server" directive in the "upstream" block supports the "resolve" parameter." and "Feature: the "resolver" and "resolver_timeout" directives in the "upstream" block."

| Syntax | Default | Context |
| --- | --- | --- |
| `resolver address ... [valid=time] [ipv4=on\|off] [ipv6=on\|off] [status_zone=zone];` | none | `upstream` (1.27.3), and `http`, `server`, `location` |
| `resolver_timeout time;` | `resolver_timeout 30s;` | `upstream` (1.27.3), and `http`, `server`, `location` |

The upstream [`resolver`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#resolver) "Configures name servers used to resolve names of upstream servers into addresses", with the same parameters as the core module's [`resolver`](https://nginx.org/en/docs/http/ngx_http_core_module.html#resolver) of [[reverse-proxy-basics]]: several servers are queried in turn, port 53 unless given, answers are cached for their TTL unless **`valid=`** overrides it, **`ipv4=off`** or **`ipv6=off`** skips a family, and **`status_zone=`** is NGINX Plus only. [`resolver_timeout`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#resolver_timeout) "Sets a timeout for name resolution." In the upstream block they apply to that group alone; in `http` they apply to every group that has none of its own.

## Two more machines on one node

`resolve` needs a DNS server, and nginx's resolver never reads `/etc/hosts`. `nlab dns` runs the lab's: it answers 127.0.0.1 for every name until told otherwise, has an API on port 8055 that changes the answers, and has no IPv6 answers. A name with three addresses also needs three machines with the application on the same port. 127.0.0.2 and 127.0.0.3 are the node's own, and nginx can stand in for two more machines there, passing to app2 and app3:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083

$ nlab dns
challtestsrv: DNS on 127.0.0.1:8053 answers 127.0.0.1 for every name, its API on http://127.0.0.1:8055
```

```sh runnable
sudo tee /etc/nginx/conf.d/standins.conf > /dev/null <<'EOF'
# 127.0.0.2 and 127.0.0.3 play two more machines, each with the application on port 8081
server {
    listen 127.0.0.2:8081;

    location / {
        proxy_pass http://127.0.0.1:8082;
    }
}
server {
    listen 127.0.0.3:8081;

    location / {
        proxy_pass http://127.0.0.1:8083;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null http://127.0.0.3:8081/ 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for a in 127.0.0.1 127.0.0.2 127.0.0.3; do printf '%s:8081 is %s\n' "$a" "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' "http://$a:8081/")"; done
127.0.0.1:8081 is app1
127.0.0.2:8081 is app2
127.0.0.3:8081 is app3
```
<!-- capture: the three addresses on port 8081 answer as app1, app2 and app3 -->

labapp's app1 listens on 127.0.0.1:8081 only, so nginx can take the same port on the other two addresses. To nginx's balancer, these are three machines on port 8081.

## The requirements, as nginx -t states them

Leave either requirement out, and the test says which:

```console runnable
$ printf 'upstream nozone {\n    resolver 127.0.0.1:8053;\n    server pool.example.test:8081 resolve;\n}\n' | sudo tee /etc/nginx/conf.d/try.conf > /dev/null; sudo nginx -t; printf 'upstream noresolver {\n    zone noresolver 64k;\n    server pool.example.test:8081 resolve;\n}\n' | sudo tee /etc/nginx/conf.d/try.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/try.conf
nginx: [emerg] resolving names at run time requires upstream "nozone" in /etc/nginx/conf.d/try.conf:1 to be in shared memory
nginx: configuration file /etc/nginx/nginx.conf test failed
nginx: [emerg] no resolver defined to resolve names at run time in upstream "noresolver" in /etc/nginx/conf.d/try.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: the two messages, each naming its group and line 1 -->

Both name the group and the line of its `upstream`. Neither complains that `pool.example.test` is in neither `/etc/hosts` nor any DNS nginx asked: with `resolve`, nginx does not look the name up while reading the configuration at all, which also means a DNS outage cannot stop it from starting.

## A group that follows DNS

```sh runnable
sudo tee /etc/nginx/conf.d/pool.conf > /dev/null <<'EOF'
upstream pool {
    zone pool 64k;
    resolver 127.0.0.1:8053 valid=2s ipv6=off;
    resolver_timeout 5s;
    server pool.example.test:8081 resolve;
}

server {
    listen 80;
    server_name example.test;

    location /pool/ {
        proxy_pass http://pool/;
        add_header X-Upstream $upstream_addr always;
    }
}
EOF
```

- **`zone pool 64k;`**: the group's servers live in shared memory, where nginx can add and remove them while it runs.
- **`resolver 127.0.0.1:8053 valid=2s ipv6=off;`** in the group: the lab DNS, asked again every two seconds whatever the TTL said, IPv4 only. Production values are longer; a few seconds suits the demonstration.
- **`resolver_timeout 5s;`**: give up on a query after five seconds, rather than the default thirty.
- **`server pool.example.test:8081 resolve;`**: one line, as many servers as the name has addresses, each on port 8081 and with this line's parameters, `weight=` and the others.

The lab DNS starts by answering 127.0.0.1:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://example.test/pool/ 2>/dev/null | grep -q app || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%header{x-app} %header{x-upstream}\n' 'http://example.test/pool/[1-3]'
app1 127.0.0.1:8081
app1 127.0.0.1:8081
app1 127.0.0.1:8081
```
<!-- capture: app1 three times, from 127.0.0.1:8081 -->

Now give the name three addresses, as a platform does when it starts two more instances. **`/clear-a`** removes the records the API added for a name, and **`/add-a`** adds some; `-d` makes curl POST the JSON:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -d '{"host":"pool.example.test"}' http://127.0.0.1:8055/clear-a; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -d '{"host":"pool.example.test","addresses":["127.0.0.1","127.0.0.2","127.0.0.3"]}' http://127.0.0.1:8055/add-a
200
200

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' 'http://example.test/pool/[1-6]' 2>/dev/null | sort -u | wc -l)" -ge 3 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%header{x-app} %header{x-upstream}\n' 'http://example.test/pool/[1-6]'
app2 127.0.0.2:8081
app3 127.0.0.3:8081
app1 127.0.0.1:8081
app2 127.0.0.2:8081
app3 127.0.0.3:8081
app1 127.0.0.1:8081
```
<!-- capture: a rotation over the three addresses within a few seconds, without a reload -->

The loop waited until six requests reached three apps, a few seconds at most. No reload: nginx asked the DNS again when the answer was two seconds old, found three addresses where there had been one, added two servers to the group in its zone, and round robin turned over all three. Take two away again:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -d '{"host":"pool.example.test"}' http://127.0.0.1:8055/clear-a; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -d '{"host":"pool.example.test","addresses":["127.0.0.3"]}' http://127.0.0.1:8055/add-a
200
200

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' 'http://example.test/pool/[1-6]' 2>/dev/null | sort -u)" = app3 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%header{x-app} %header{x-upstream}\n' 'http://example.test/pool/[1-3]'
app3 127.0.0.3:8081
app3 127.0.0.3:8081
app3 127.0.0.3:8081
```
<!-- capture: only app3 within a few seconds -->

The servers whose addresses left the answer were removed from the group; requests already on them finished. In [the source](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_zone_module.c), nginx resolves each such name on a timer, set from the answer's validity, and compares the addresses with the servers it has, adding the new and removing the missing. A server added this way is allocated in the zone; a zone too small for the new servers logs `cannot add new server to upstream "NAME", memory exhausted`.

## When DNS fails

A DNS server that fails is not a DNS server that says the name is gone. The lab DNS can answer `SERVFAIL` for a name:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -d '{"host":"pool.example.test"}' http://127.0.0.1:8055/set-servfail; i=0; until grep -q 'pool.example.test could not be resolved' /var/log/nginx/error.log || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done; grep 'could not be resolved' /var/log/nginx/error.log | tail -n 1; curl -sS -m 10 -o /dev/null -w '%header{x-app} %header{x-upstream}\n' 'http://example.test/pool/[1-2]'
200
2026/11/16 12:20:31 [error] 3101#3101: pool.example.test could not be resolved (2: Server failure)
app3 127.0.0.3:8081
app3 127.0.0.3:8081
```
<!-- capture: the could not be resolved line (its level may differ), and app3 still answering from 127.0.0.3 -->

nginx logged the failure, `(2: Server failure)` being the DNS response code, and kept the servers it had: a broken DNS server does not empty the group. It keeps asking, every few seconds, and picks up the next good answer. Only an answer that the name does not exist, `NXDOMAIN`, removes the servers it had given; the lab DNS answers every name, so that case is not shown here. Put the name back:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -d '{"host":"pool.example.test"}' http://127.0.0.1:8055/clear-servfail; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -d '{"host":"pool.example.test"}' http://127.0.0.1:8055/clear-a
200
200
```

A group whose name has not resolved yet, right after a start with the DNS down, has no servers, and its requests get `502` with `no live upstreams` until the first answer comes.

## service= and SRV records

An A record gives addresses; an **SRV record** gives a port, a priority and a weight for each target, which lets DNS describe a whole pool. `service=name` (1.9.13, open source since 1.27.3) "enables resolving of DNS SRV records and sets the service name". "In order for this parameter to work, it is necessary to specify the resolve parameter for the server and specify a hostname without a port number." How the SRV name is built:

- **No dot in the name**: "the RFC-compliant name is constructed and the TCP protocol is added to the service prefix". `server backend.example.com service=http resolve;` looks up `_http._tcp.backend.example.com`.
- **A dot in the name**: "the name is constructed by joining the service prefix and the server name". `server backend.example.com service=_http._tcp resolve;` looks up the same record, and `server example.com service=server1.backend resolve;` looks up `server1.backend.example.com`.
- **Priorities**: "Highest-priority SRV records (records with the same lowest-number priority value) are resolved as primary servers, the rest of SRV records are resolved as backup servers. If the backup parameter is specified for the server, high-priority SRV records are resolved as backup servers, the rest of SRV records are ignored."

Consul's DNS interface and Kubernetes' DNS records for the named ports of a Service publish SRV records of this shape. The lab DNS has no SRV records, so the lab cannot run it, but nginx checks the rules when it reads the configuration:

```console runnable
$ printf 'upstream srv {\n    zone srv 64k;\n    resolver 127.0.0.1:8053;\n    server pool.example.test:8081 service=http resolve;\n}\n' | sudo tee /etc/nginx/conf.d/try.conf > /dev/null; sudo nginx -t; printf 'upstream srv {\n    zone srv 64k;\n    resolver 127.0.0.1:8053;\n    server pool.example.test service=http;\n}\n' | sudo tee /etc/nginx/conf.d/try.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/try.conf
nginx: [emerg] service upstream "srv" may not have port in /etc/nginx/conf.d/try.conf:4
nginx: configuration file /etc/nginx/nginx.conf test failed
nginx: [emerg] service upstream "srv" requires "resolve" parameter in /etc/nginx/conf.d/try.conf:4
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: may not have port, then requires "resolve" parameter, both on line 4 -->

The port comes from the SRV records, so a port in the line is refused, and SRV records are only ever read at run time.

## What is left for NGINX Plus

With `resolve` open, open-source nginx follows any membership that DNS can express. What it cannot do without a reload is take a server that DNS does not list: a new name, different parameters, a server marked `down` from a script. NGINX Plus's API does that, the second lesson's table, and Plus's `status_zone=` on `resolver` collects DNS statistics for that API. The open-source answer is to let DNS be the source of truth, or to template the configuration and reload ([[config-management-and-testing]]).

```console runnable
$ sudo rm /etc/nginx/conf.d/pool.conf /etc/nginx/conf.d/standins.conf; sudo nginx -s reload
```

```mistakes
- **`resolve` without a `zone`.** `resolving names at run time requires upstream ... to be in shared memory`.
- **`resolve` without a `resolver` in `http` or the group.** `no resolver defined to resolve names at run time`; a `resolver` in a `server` block does not count.
- **Expecting `resolve` to read `/etc/hosts`.** It asks DNS only.
- **A long `valid=` or TTL for names that change by the minute.** nginx follows only as often as it asks.
- **A zone sized for today's three servers when DNS may list thirty tomorrow.** `memory exhausted` when the answer grows.
- **`service=` with a port, or without `resolve`.** Both refused: the port comes from the SRV records.
```

## Practice

```quiz
id: rs-version
question: "Since which version can open-source nginx resolve an upstream server's name while it runs, with `server name resolve;`?"
options:
  - "1.5.12"
  - text: "1.27.3"
    correct: true
  - "1.29.7"
  - "1.31.0"
explain: "The parameter appeared in 1.5.12 for NGINX Plus and was opened in 1.27.3, with resolver and resolver_timeout in the upstream block."
```

```quiz
id: rs-needs
question: "Which does `server pool.example.test:8081 resolve;` need? Choose all that apply."
options:
  - text: "A `zone` in the group"
    correct: true
  - text: "A `resolver` in the `http` block or in the group"
    correct: true
  - "The name in /etc/hosts"
  - "A `resolver` in the `server` block that proxies to the group"
explain: "The group must reside in shared memory, and the resolver must be in http or in the upstream block."
```

```quiz
id: rs-servfail
question: "A group resolves a name with `resolve`, and the DNS server starts answering SERVFAIL. What does nginx do?"
options:
  - "Empties the group, and requests get 502"
  - text: "Logs that the name could not be resolved and keeps the addresses it had"
    correct: true
  - "Falls back to /etc/hosts"
  - "Stops the workers"
explain: "Only an answer that the name does not exist removes its servers."
```

```quiz
id: rs-srv
question: "Which SRV record does `server backend.example.com service=http resolve;` look up?"
options:
  - "`http.backend.example.com`"
  - text: "`_http._tcp.backend.example.com`"
    correct: true
  - "`_tcp._http.backend.example.com`"
  - "`backend.example.com` with type HTTP"
explain: "With no dot in the service name, nginx builds the RFC name and adds the TCP protocol."
```

```quiz
id: rs-start
question: "nginx starts while the DNS server for a `resolve` group is down. What happens?"
options:
  - "nginx refuses to start: host not found in upstream"
  - text: "nginx starts; the group has no servers and answers 502 until the name resolves"
    correct: true
  - "nginx uses the addresses from the last run"
  - "nginx waits for the DNS server"
explain: "With resolve, names are not looked up while the configuration is read."
```

```task
id: rs-follow
title: A pool that follows DNS
goal: |
  `app1`, `app2` and `app3` run, the lab DNS runs on 127.0.0.1:8053, and the setup writes `/etc/nginx/conf.d/standins.conf`, which makes 127.0.0.2:8081 and 127.0.0.3:8081 answer as app2 and app3, and points `api-pool.example.test` at 127.0.0.1, 127.0.0.2 and 127.0.0.3 in the lab DNS. Write `/etc/nginx/conf.d/pool.conf`: a group named `pool` with the single server line `api-pool.example.test:8081`, which nginx resolves through the lab DNS while it runs, asking again at least every 5 seconds, and a server for `api.example.test` on port 80 passing to it. Reload once. The checks change the DNS answer and expect nginx to follow without another reload.
setup: |
  nlab backends 3 > /dev/null
  nlab dns > /dev/null
  sudo tee /etc/nginx/conf.d/standins.conf > /dev/null <<'EOF'
  server {
      listen 127.0.0.2:8081;

      location / {
          proxy_pass http://127.0.0.1:8082;
      }
  }
  server {
      listen 127.0.0.3:8081;

      location / {
          proxy_pass http://127.0.0.1:8083;
      }
  }
  EOF
  sudo rm -f /etc/nginx/conf.d/pool.conf /etc/nginx/conf.d/lb.conf
  curl -sS -m 10 -o /dev/null -d '{"host":"api-pool.example.test"}' http://127.0.0.1:8055/clear-a
  curl -sS -m 10 -o /dev/null -d '{"host":"api-pool.example.test","addresses":["127.0.0.1","127.0.0.2","127.0.0.3"]}' http://127.0.0.1:8055/add-a
  sudo nginx -s reload
hints:
  - "`resolve` on the server line, and a `zone` in the group."
  - "`resolver 127.0.0.1:8053 valid=5s ipv6=off;` inside the upstream block."
checks:
  - name: with three addresses in DNS, all three apps answer
    run: |
      nlab dns > /dev/null 2>&1; curl -sS -m 10 -o /dev/null -d '{"host":"api-pool.example.test"}' http://127.0.0.1:8055/clear-a 2>&1; curl -sS -m 10 -o /dev/null -d '{"host":"api-pool.example.test","addresses":["127.0.0.1","127.0.0.2","127.0.0.3"]}' http://127.0.0.1:8055/add-a 2>&1; curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' 'http://api.example.test/r/[1-12]' 2>&1 | sort -u | paste -sd' ' -
    expect: app1 app2 app3
    within: 45
  - name: with one address left, nginx follows it without a reload
    run: |
      nlab dns > /dev/null 2>&1; curl -sS -m 10 -o /dev/null -d '{"host":"api-pool.example.test"}' http://127.0.0.1:8055/clear-a 2>&1; curl -sS -m 10 -o /dev/null -d '{"host":"api-pool.example.test","addresses":["127.0.0.3"]}' http://127.0.0.1:8055/add-a 2>&1; curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' 'http://api.example.test/r/[1-6]' 2>&1 | sort -u | paste -sd' ' -
    expect: app3
    within: 45
  - name: the group resolves its name at run time
    run: |
      sudo nginx -T 2>/dev/null | grep -qE '^[[:space:]]*server[[:space:]]+api-pool\.example\.test:8081[^;]*[[:space:]]resolve([[:space:]][^;]*)?;' && echo "resolve is on" || echo "no server api-pool.example.test:8081 ... resolve; line"
    expect: resolve is on
solution: |
  sudo tee /etc/nginx/conf.d/pool.conf > /dev/null <<'EOF'
  upstream pool {
      zone pool 64k;
      resolver 127.0.0.1:8053 valid=5s ipv6=off;
      server api-pool.example.test:8081 resolve;
  }

  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://pool;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

## How others do it

Every load balancer in this course spreads requests over a pool. They differ in which methods they offer, which they use when nothing is said, and how the pool can change while they run.

| | The pool | Default | Fewest busy | Fastest | Key hashing | Two random choices | Changes without a reload |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **nginx** | `upstream` and `server` | weighted round robin | `least_conn` | `least_time` (1.31.0) | `ip_hash`, `hash`, `hash ... consistent` (ketama) | `random two` | `resolve` (1.27.3); the API in NGINX Plus |
| **Apache httpd** | `<Proxy "balancer://name">` and `BalancerMember` | `lbmethod=byrequests` | `bybusyness` | none | none; routes for stickiness | none | balancer-manager |
| **HAProxy** | `backend` and `server` | `roundrobin` in 3.2, `random` since 3.3 | `leastconn` | none | `source`, `uri`, `url_param`, `hdr`, `hash`; `hash-type consistent` | `random(2)` | runtime API |
| **Caddy** | `reverse_proxy` upstreams | `random` | `least_conn` | none | `ip_hash`, `client_ip_hash`, `uri_hash`, `query`, `header`, `cookie`, all rendezvous | `random_choose 2` | admin API; `dynamic a` and `dynamic srv` |
| **Traefik** | a service's `loadBalancer.servers` | `wrr` | `p2c` | `leasttime` | `hrw`, on the client IP | `p2c` | providers: Docker, Kubernetes |
| **Envoy** | a cluster's endpoints | `ROUND_ROBIN` | `LEAST_REQUEST` | none | `RING_HASH`, `MAGLEV` | `LEAST_REQUEST` | xDS (EDS) |
| **AWS ALB** | a target group | round robin | least outstanding requests | none | none; stickiness cookies | none | the API, Auto Scaling |
| **Google Cloud Load Balancing** | a backend service | `ROUND_ROBIN` | `LEAST_REQUEST` | none | `RING_HASH`, `MAGLEV` | `LEAST_REQUEST` | the API |

**Apache httpd.** [mod_proxy_balancer](https://httpd.apache.org/docs/2.4/mod/mod_proxy_balancer.html) defines a pool as `<Proxy "balancer://mycluster">` with `BalancerMember "http://192.0.2.50:80"` lines, used by `ProxyPass "/test" "balancer://mycluster"`, and "The Load balancing scheduler algorithm is not provided by this module but from other ones": `mod_lbmethod_byrequests` (request counting, the default), `bytraffic` (bytes), `bybusyness` and `heartbeat`. [`bybusyness`](https://httpd.apache.org/docs/2.4/mod/mod_lbmethod_bybusyness.html) "keeps track of how many requests each worker is currently assigned at present. A new request is automatically assigned to the worker with the lowest number of active requests", nginx's `least_conn`. In [mod_proxy](https://httpd.apache.org/docs/2.4/mod/mod_proxy.html), `loadfactor` is the weight, "a decimal number between 1.0 (default) and 100.0"; `status=+H` is a hot standby "only used if no other viable workers or spares are available", nginx's `backup`; and `lbset` makes tiers: "The load balancer will try all members of a lower numbered lbset before trying higher numbered ones." There is no hashing scheduler: stickiness comes from routes in a cookie ([[health-failover-and-affinity]]). Its edge over open-source nginx is the balancer-manager page, which "enables dynamic update of balancer members": change a member's factor or take it offline while Apache runs.

**HAProxy.** A `backend`'s `balance` keyword ([3.2 manual](https://docs.haproxy.org/3.2/configuration.html)) has the longest list: `roundrobin` ("limited by design to 4095 active servers per backend"), `static-rr`, `leastconn`, `first` (fill servers in order, to let idle ones power down), `source`, `uri`, `url_param`, `hdr(<name>)`, `hash <expression>`, `random(<draws>)`, the power of two random choices with 2 draws by default, `rdp-cookie` and `sticky`. Roundrobin is the default in 3.2, the lab's version, while the [3.4 manual](https://docs.haproxy.org/3.4/configuration.html) says the algorithm "is set to "random" when no other algorithm, mode nor option have been set". `hash-type` picks how a hash becomes a server: `map-based`, the default, where "the hash table is a static array containing all alive servers" and most keys move when one changes, or `consistent`, where "the hash table is a tree filled with many occurrences of each server", nginx's ketama by another name. The runtime API changes weights and server states without a reload.

**Caddy.** [`reverse_proxy`](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy) balances by default, "with the `random` policy", across its upstreams, and `lb_policy` chooses another: `round_robin`, `weighted_round_robin`, `least_conn` (the fewest current requests, ties broken at random), `first` (failover in order), `random_choose <n>` (the best of n random choices), and keyed policies `ip_hash`, `client_ip_hash`, `uri_hash`, `query`, `header` and `cookie`. The keyed ones use highest random weight, or rendezvous, hashing, so a key keeps its upstream when others come and go, as consistent hashing does. `dynamic a` and `dynamic srv` upstreams look the pool up in DNS A and SRV records, Caddy's `resolve` and `service=`.

**Traefik.** A [service](https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/)'s `loadBalancer` has servers with a `weight` and a `strategy`: `wrr` (the default) "distributes requests evenly across all servers in rotation", `p2c` "Selects two servers at random and routes the request to the one with the fewest active connections", `hrw` "Uses consistent hashing (Rendezvous Hashing) based on the client's IP address", and `leasttime` "Selects the server with the lowest average response time (Time To First Byte - TTFB)", nginx's `least_time header`. A `weighted` service balances between whole services. The servers themselves usually come from a provider, Docker labels or Kubernetes, and change without a reload.

**Envoy.** A cluster's `lb_policy` ([cluster.proto](https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/config/cluster/v3/cluster.proto)) is `ROUND_ROBIN`, the enum's zero value and so the default, `LEAST_REQUEST`, `RING_HASH`, `RANDOM` or `MAGLEV`. Its [load balancers](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/intro/arch_overview/upstream/load_balancing/load_balancers.rst): least request with equal weights is power of two choices ("performs nearly as well as a full scan at O(1) cost"), and with weights it divides each host's weight by its active requests plus one; ring hash is consistent hashing, where adding or removing one host of N moves about 1/N of requests; Maglev uses a fixed table of 65537 entries, builds and looks up faster than a ring, and moves more keys when hosts change. The key comes from the route's hash policy, a header, a cookie or the source address. Endpoints come from a control plane over xDS.

**The cloud load balancers.** An AWS Application Load Balancer's [target group](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-target-group-attributes.html) uses "The **round robin** routing algorithm ... by default", or `least_outstanding_requests` ("the targets with the lowest number of in progress requests") or `weighted_random`, the only one with Automatic Target Weights' anomaly mitigation, which shifts traffic away from targets returning more errors than their peers; slow start works only with round robin. A Network Load Balancer hashes each flow instead. In [Google Cloud Load Balancing](https://docs.cloud.google.com/load-balancing/docs/backend-service), a backend service's `localityLbPolicy` is `ROUND_ROBIN` (the default for proxy load balancers without session affinity), `LEAST_REQUEST` ("the less-busy of two randomly chosen healthy hosts"), `RING_HASH`, `RANDOM`, `MAGLEV` (the default for passthrough Network Load Balancers and with session affinity), `WEIGHTED_MAGLEV` or `WEIGHTED_ROUND_ROBIN` on custom metrics the backends report; its regional and internal proxies are Envoy. Neither offers nginx's `hash` on any key you build, so a cloud balancer in front of nginx, with nginx doing the hashing, is common.

When you would pick each for this job:

- **nginx**, when the balancer is also the web server, cache and TLS front, and its methods do the job: since 1.31.0 least time and since 1.27.3 DNS-driven pools are open source; other changes take a reload.
- **Apache httpd**, when Apache already serves the site and request counting or busyness, with the balancer-manager for live changes, is enough.
- **HAProxy**, when balancing is the main job and you want every key and hash option, consistent hashing on any expression, and live changes through the runtime API.
- **Caddy**, when good defaults with no tuning matter most: random by default, choices of n, rendezvous hashing and DNS upstreams in a few lines.
- **Traefik**, when the servers come from Docker or Kubernetes and change all the time.
- **Envoy**, when a control plane feeds endpoints to many proxies and you want least request, ring hash or Maglev at that scale.
- **A cloud load balancer**, when someone else should run the front door; keep nginx behind it for key hashing, least time and everything else it does.

```quiz
id: rs-others-default
question: "Which of these use a random method when no method is configured? Choose all that apply."
options:
  - text: "Caddy's reverse_proxy"
    correct: true
  - text: "HAProxy 3.3 and later"
    correct: true
  - "nginx"
  - "Envoy"
explain: "nginx defaults to weighted round robin, Envoy to ROUND_ROBIN; HAProxy 3.2 still defaults to roundrobin."
```

```quiz
id: rs-others-p2c
question: "Which settings pick the less busy of two randomly chosen servers, like nginx's `random two`? Choose all that apply."
options:
  - text: "Traefik's `p2c` strategy"
    correct: true
  - text: "Envoy's `LEAST_REQUEST` with equal weights"
    correct: true
  - text: "HAProxy's `balance random` with its default 2 draws"
    correct: true
  - "Apache's `lbmethod=byrequests`"
explain: "byrequests counts requests per member; the other three are the power of two choices."
```

```quiz
id: rs-others-hash
question: "Which of these is HAProxy's counterpart of nginx's `hash $request_uri consistent;`?"
options:
  - "`balance roundrobin`"
  - text: "`balance uri` with `hash-type consistent`"
    correct: true
  - "`balance first`"
  - "`option forwardfor`"
explain: "balance uri hashes the URI, and hash-type consistent keeps most keys in place when servers change."
```
