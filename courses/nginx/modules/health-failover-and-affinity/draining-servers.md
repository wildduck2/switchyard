---
id: draining-servers
title: "Draining a server for maintenance"
summary: "Taking a server out with down cuts its clients off mid-session. The drain parameter, open source since 1.29.6, sends a server only the clients already bound to it by sticky, so new sessions start elsewhere while old ones finish. Drain a server, see new clients avoid it and bound ones still reach it, find out why an active client's cookie never runs out on its own, move the rest with down, and bring the server back."
minutes: 30
objectives:
  - "Put a server in drain mode and say which requests still reach it"
  - "Explain why drain without sticky is the same as down"
  - "See that nginx refreshes the sticky cookie's expiry on every answer, so draining needs a deadline"
  - "Move the remaining bound clients with `down`, and bring the server back"
  - "Compare `drain`, `down`, `backup` and a failure mark, and say what a reload does and what NGINX Plus's API adds"
sources:
  - title: "nginx: the drain parameter of server"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#drain
  - title: "nginx: down and backup"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#down
  - title: "nginx: sticky"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#sticky
  - title: "nginx: Controlling nginx (reconfiguration)"
    url: https://nginx.org/en/docs/control.html
  - title: "nginx: the API module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_api_module.html
  - title: "nginx source: ngx_http_upstream.c, where drain is parsed"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
---

## down cuts sessions off

[[upstreams-and-load-balancing]] took a server out with `down`, which "marks the server as permanently unavailable": from the next reload on, nginx sends it nothing. For a stateless application that is all you need. With sticky sessions it is abrupt: every client bound to that server is moved at its next request, and if the session lived in the server's memory, it is gone, the cart empty, the half-filled form lost.

The gentler way is to stop giving the server **new** clients and let its **current** ones finish. That is draining:

| Parameter of `server` | Effect | Open source since |
| --- | --- | --- |
| `drain` | "puts the server into the "draining" mode (1.13.6). In this mode, only requests bound to the server will be proxied to it." | 1.29.6 |

The docs keep its history: "Prior to version 1.13.6, the parameter could be changed only with the API module. Prior to version 1.29.6, the parameter was available only as part of our commercial subscription." In the source, `drain` is a kind of `down` that a sticky binding can see through: the balancer skips the server for every request except one whose cookie, route or learned session names it, and even then only if the server is not marked failed and not at `max_conns`. So **without a `sticky` directive, nothing is bound and `drain` is the same as `down`.**

## Draining app2

Three servers with route names and a sticky cookie, app2 drained:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
upstream app {
    zone app 64k;
    server 127.0.0.1:8081 route=a;
    server 127.0.0.1:8082 route=b drain;
    server 127.0.0.1:8083 route=c;
    sticky cookie srv_id expires=1h path=/;
}

server {
    listen 80;
    server_name example.test;

    location / {
        proxy_pass http://app;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -b 'srv_id=b' http://example.test/ 2>/dev/null | grep -q '"app2"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; b=$(curl -sS -m 10 http://127.0.0.1:8082/count | jq .count); for i in 1 2 3 4 5 6 7 8 9; do curl -sS -m 10 http://example.test/ | jq -r .app; done | sort | uniq -c; echo "app2 served $(( $(curl -sS -m 10 http://127.0.0.1:8082/count | jq .count) - b )) new clients"
      5 app1
      4 app3
app2 served 0 new clients
```
<!-- capture: nine new clients split between app1 and app3, none on app2 -->

The wait loop asks as a client bound to app2 (`srv_id=b`, the cookie app2's clients hold); until the reload is done, `example.test` reaches the stock default page instead. Then nine requests with no cookie, nine new clients: `sort | uniq -c` counts how many went where. None went to app2.

A client that was already on app2 keeps going there, and keeps its cookie:

```console runnable
$ for i in 1 2 3; do curl -sS -m 10 -b 'srv_id=b' -D - -o /dev/null http://example.test/ | tr -d '\r' | grep -i -e '^x-app' -e '^set-cookie' | paste -sd ' ' -; done; tail -n 3 /var/lib/nlab/log/app2.log | cut -d'"' -f2
X-App: app2 Set-Cookie: srv_id=b; expires=Mon, 16-Nov-26 11:20:01 GMT; max-age=3600; path=/
X-App: app2 Set-Cookie: srv_id=b; expires=Mon, 16-Nov-26 11:20:01 GMT; max-age=3600; path=/
X-App: app2 Set-Cookie: srv_id=b; expires=Mon, 16-Nov-26 11:20:01 GMT; max-age=3600; path=/
GET / HTTP/1.1
GET / HTTP/1.1
GET / HTTP/1.1
```
<!-- capture: the bound client reaches app2 and is given srv_id=b again; app2's log shows its requests; the header order may differ -->

- **`paste -sd ' ' -`** joins each answer's two header lines into one.
- **`/var/lib/nlab/log/app2.log`** is labapp's own log, one line per request; `cut -d'"' -f2` keeps the request line between the first two quotes.

So while app2 drains, its traffic is only its old clients, and it falls as they leave. To watch it fall, read app2's log or `$upstream_addr` in nginx's access log ([[logging]]), or log `$cookie_srv_id` to see how many clients still hold `b`.

## The cookie never runs out

How long until the last client leaves? nginx sets the sticky cookie on every response, and `expires=1h` means an hour from **that** response. Two requests two seconds apart:

```console runnable
$ for i in 1 2; do curl -sS -m 10 -b 'srv_id=b' -D - -o /dev/null http://example.test/ | tr -d '\r' | grep -i '^set-cookie' | grep -o 'expires=[^;]*'; sleep 2; done
expires=Mon, 16-Nov-26 11:20:04 GMT
expires=Mon, 16-Nov-26 11:20:06 GMT
```
<!-- capture: the expiry moves on with each answer -->

The expiry moved two seconds. A client that keeps clicking keeps its cookie for ever, and a drain never finishes on its own. So a drain needs a **deadline**: the application's own session lifetime, or a time you choose, such as fifteen minutes. After it, the clients still bound are moved with `down`. A cookie with no `expires` lasts until the browser closes, which can be days for a browser that is never closed. `sticky learn` sessions end after `timeout` without requests, but an active one is refreshed the same way.

## Then down

At the deadline, make app2 `down`:

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
upstream app {
    zone app 64k;
    server 127.0.0.1:8081 route=a;
    server 127.0.0.1:8082 route=b down;
    server 127.0.0.1:8083 route=c;
    sticky cookie srv_id expires=1h path=/;
}

server {
    listen 80;
    server_name example.test;

    location / {
        proxy_pass http://app;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -b 'srv_id=b' http://example.test/ 2>/dev/null | grep -q '"app[13]"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; b=$(curl -sS -m 10 http://127.0.0.1:8082/count | jq .count); curl -sS -m 10 -b 'srv_id=b' -D - -o /dev/null http://example.test/ | tr -d '\r' | grep -i -e '^x-app' -e '^set-cookie'; echo "app2 served $(( $(curl -sS -m 10 http://127.0.0.1:8082/count | jq .count) - b )); connect() failures: $(grep -c 'connect() failed' /var/log/nginx/error.log)"
X-App: app3
Set-Cookie: srv_id=c; expires=Mon, 16-Nov-26 11:21:00 GMT; max-age=3600; path=/
app2 served 0; connect() failures: 0
```
<!-- capture: the client bound to b is answered by app1 or app3 with a new cookie; app2 got nothing and nothing failed -->

The client bound to app2 was moved at once, with a cookie for its new server, without a failed try: `down` is configuration, so nginx does not even attempt app2, which still runs. Now app2 can be stopped, patched and restarted.

To bring it back, remove `down` (and `drain`) and reload. New clients reach app2 again; the clients that moved stay where they are now, so app2 fills up again only as new sessions start. NGINX Plus would ramp its share up gradually with `slow_start`, the next lesson's subject.

## What a reload does to all this

Open-source nginx changes `drain` and `down` with a reload ([Controlling nginx](https://nginx.org/en/docs/control.html), [[reloads-and-upgrades]]). The master starts new workers with the new configuration; the old workers stop accepting connections and finish the requests they have, so nothing in flight is cut off. The new workers build the group from the configuration: failure marks start at zero, and round robin starts again. The sticky cookie is unaffected, since it lives in the client, and so are `route` bindings; `sticky learn` sessions live in a shared zone.

NGINX Plus changes a running server's `drain`, `down` and weight through its API ([`ngx_http_api_module`](https://nginx.org/en/docs/http/ngx_http_api_module.html)), with no reload, and its `state` file keeps the changes across reloads; [[upstreams-and-load-balancing]] covers `state`. Open source has neither; a script that rewrites the group and reloads, the next lesson's tool, is the usual substitute.

## Four ways out of rotation

| | New clients | Clients bound by sticky | Tried by nginx | Set by |
| --- | --- | --- | --- | --- |
| no parameter | yes | yes | yes | |
| `drain` | no | yes | only for bound clients | configuration and a reload (or NGINX Plus's API) |
| `down` | no | no, moved at their next request | never | configuration and a reload (or the API) |
| marked failed by `max_fails` | no, for `fail_timeout` | no, moved | one live request after `fail_timeout` | nginx, from failed requests |
| `backup` | only while every primary is unavailable | | when the primaries are unavailable | configuration |

`drain` is for planned work on a server that is still healthy; `down` for one that must get nothing; the failure mark is nginx's own reaction to trouble; `backup` is a spare. Apache httpd's balancer has the same idea as a worker status, "N: Worker is in drain mode and will only accept existing sticky sessions destined for itself and ignore all other requests"; the next lesson compares the rest.

```console runnable
$ sudo rm /etc/nginx/conf.d/app.conf; sudo nginx -s reload
```

```mistakes
- **`drain` in a group without `sticky`.** Nothing is bound, so the server gets nothing at all, the same as `down`.
- **Waiting for a drain to finish by itself.** Active clients refresh the cookie with every answer; set a deadline and then use `down`.
- **Stopping the server while it drains.** Its bound clients' next requests fail over to another server, and their sessions are lost anyway.
- **Removing the server line instead of `down`.** Fine for good, but the route names of the others must stay as they are, or their clients move too.
- **Expecting a returned server to fill up at once.** Moved clients stay where they are; it gets new sessions only.
```

## Practice

```quiz
id: dr-what
question: "`server 127.0.0.1:8082 route=b drain;` in a group with `sticky cookie srv_id;`. Which requests reach app2? Choose all that apply."
options:
  - text: "Requests carrying `srv_id=b`, while app2 answers"
    correct: true
  - "Requests from new clients when app1 and app3 are busy"
  - "Every third request"
  - "None at all"
explain: "In draining mode only requests bound to the server are proxied to it."
```

```quiz
id: dr-nosticky
question: "A group has no `sticky` directive, and one server is marked `drain`. What does that server get?"
options:
  - "Its share of requests until a deadline"
  - text: "Nothing: no request is bound to it, so drain acts like down"
    correct: true
  - "Only retries from the other servers"
  - "Only requests with a cookie"
explain: "drain lets through bound requests only, and without sticky there are none."
```

```quiz
id: dr-forever
question: "Why may a drain with `sticky cookie srv expires=1h;` never finish on its own?"
options:
  - "Because drain ignores the cookie's expiry"
  - text: "Because nginx sets the cookie on every answer, so each request moves its expiry an hour on"
    correct: true
  - "Because cookies with expires cannot be removed"
  - "Because a reload resets the drain"
explain: "Set a deadline, then mark the server down."
```

```quiz
id: dr-down
question: "After `drain` you change the server to `down` and reload. What happens to a client still bound to it?"
options:
  - "It gets 502"
  - text: "Its next request goes to another server, without a try on the old one, and gets a new cookie"
    correct: true
  - "It keeps going to the old server until its cookie expires"
  - "It is queued"
explain: "down is configuration: nginx never tries the server."
```

```quiz
id: dr-runtime
question: "What does open-source nginx need to put a server into drain, which NGINX Plus does not?"
options:
  - "A restart"
  - text: "A configuration change and a reload; NGINX Plus can change it through its API with no reload"
    correct: true
  - "Nothing: both change it at run time"
  - "The state directive"
explain: "The API module and state are NGINX Plus only."
```

```task
id: dr-drain
title: Drain app3
goal: |
  `app1`, `app2` and `app3` run on 127.0.0.1:8081 to 8083. app3 is due for maintenance. Write `/etc/nginx/conf.d/shop.conf`, a server for `shop.example.test` on port 80 that proxies to a group of the three with a sticky cookie named `srv`, valued `a`, `b` and `c` for app1, app2 and app3, and app3 draining: clients that hold `srv=c` still reach it, and new clients never do. Reload. Do not stop app3.
setup: |
  nlab backends 3 > /dev/null
  nlab well app1 > /dev/null; nlab well app2 > /dev/null; nlab well app3 > /dev/null
  sudo rm -f /etc/nginx/conf.d/shop.conf
  sudo nginx -s reload
hints:
  - "`route=c drain` on app3's line."
  - "`sticky cookie srv path=/;` in the group."
checks:
  - name: a client holding srv=c reaches app3
    run: curl -sS -m 10 -b 'srv=c' http://shop.example.test/ 2>&1 | jq -r .app 2>&1
    expect: app3
    within: 30
  - name: fifteen new clients never reach app3
    run: |
      b=$(curl -sS -m 5 http://127.0.0.1:8083/count | jq .count)
      for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do curl -sS -m 10 -o /dev/null http://shop.example.test/ 2>/dev/null; done
      a=$(curl -sS -m 5 http://127.0.0.1:8083/count | jq .count)
      echo "app3 served $((a - b)) new clients"
    expect: app3 served 0 new clients
  - name: new clients reach both app1 and app2
    run: |
      for i in 1 2 3 4 5 6; do curl -sS -m 10 http://shop.example.test/ 2>&1 | jq -r .app 2>&1; done | sort -u | paste -sd ' ' -
    expect: app1 app2
  - name: a client holding srv=a stays on app1
    run: |
      for i in 1 2 3; do curl -sS -m 10 -b 'srv=a' http://shop.example.test/ 2>&1 | jq -r .app 2>&1; done | sort -u | paste -sd ' ' -
    expect: app1
  - name: app3 is still running
    run: curl -sS -m 5 -o /dev/null -w '%{http_code}' http://127.0.0.1:8083/health 2>&1
    expect: "200"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  upstream shop {
      zone shop 64k;
      server 127.0.0.1:8081 route=a;
      server 127.0.0.1:8082 route=b;
      server 127.0.0.1:8083 route=c drain;
      sticky cookie srv path=/;
  }

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass http://shop;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
