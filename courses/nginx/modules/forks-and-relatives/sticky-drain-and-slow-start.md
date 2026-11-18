---
id: sticky-drain-and-slow-start
title: "Sticky sessions, drain and slow start"
summary: "Session affinity was an NGINX Plus feature for a decade; Angie had it in open source first, and nginx 1.29.6 followed. Bind clients on both and see that the default cookie is the same MD5 on both, so a client can move between them; then give the servers names, where the two spell it differently, sid= against route=. Drain a server on both: bound clients keep reaching it and new ones never do, visible in Angie's API. Bring a returning server back gradually with Angie's slow_start, still NGINX Plus only in nginx, and see what changes upstreams without a reload on each side."
minutes: 35
objectives:
  - "Bind clients with `sticky cookie` on Angie and on nginx 1.29.6 and later, and read the cookie each sets"
  - "Show that both use the MD5 of the server's address by default, and name servers with Angie's `sid=` and nginx's `route=`"
  - "Drain a server on both with `drain`, and prove bound clients stay while new ones go elsewhere"
  - "Choose what happens when a bound server is gone, with Angie's `sticky_strict`"
  - "Bring a returning server up gradually with `slow_start` on Angie, see the `recovering` state, and say that nginx needs NGINX Plus for it"
  - "Say what `resolve`, Docker upstreams and the PRO and Plus APIs change without a reload"
sources:
  - title: "Angie: http_upstream (sticky, sid, drain, slow_start, resolve)"
    url: https://en.angie.software/angie/docs/configuration/modules/http/http_upstream/
  - title: "Angie: http_api"
    url: https://en.angie.software/angie/docs/configuration/modules/http/http_api/
  - title: "nginx: sticky"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#sticky
  - title: "nginx: the route and drain parameters"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server
  - title: "nginx: slow_start (commercial)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#slow_start
  - title: "nginx: CHANGES (1.29.6)"
    url: https://nginx.org/en/CHANGES
---

## Affinity on both

[[health-failover-and-affinity]] taught nginx's [`sticky`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#sticky): since 1.29.6, open-source nginx can send all of a client's requests to the server that served the first one, with a cookie it sets itself. Angie has had the same in open source for longer, with the same three methods (`cookie`, `route`, `learn`). This lesson runs the cookie method on both, side by side.

Three back ends, the same group on both servers, and Angie's status API:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

```sh runnable
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
upstream shop_app {
    zone shop_app 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
    sticky cookie srv_id expires=1h path=/;
}

server {
    listen 80;
    server_name shop.example.test;

    location / {
        proxy_pass http://shop_app;
        proxy_set_header Host $host;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
mkdir -p ~/lab/angie/http.d
cat > ~/lab/angie/angie.conf <<'EOF'
worker_processes 2;
error_log /var/log/angie/error.log notice;

events {
    worker_connections 1024;
}

http {
    include /etc/angie/mime.types;
    default_type application/octet-stream;
    access_log /var/log/angie/access.log;
    sendfile on;
    keepalive_timeout 65;

    include /home/learner/lab/angie/http.d/*.conf;
}
EOF
cat > ~/lab/angie/http.d/status.conf <<'EOF'
server {
    listen 8680 default_server;

    location /status/ {
        api /status/;
        allow 127.0.0.1;
        deny all;
    }

    location / {
        return 404;
    }
}
EOF
cat > ~/lab/angie/http.d/shop.conf <<'EOF'
upstream shop_app {
    zone shop_app 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
    sticky cookie srv_id max-age=3600;
}

server {
    listen 8680;
    server_name shop.example.test;

    location / {
        proxy_pass http://shop_app;
        proxy_set_header Host $host;
    }
}
EOF
angie -t -q -c ~/lab/angie/angie.conf && nlab start angie ~/lab/angie/angie.conf
```

The two `sticky` lines say the same thing in two dialects:

- **nginx: `sticky cookie srv_id expires=1h path=/;`** names the cookie, then takes its attributes as nginx's own parameters: `expires=` (a time, or `max`), `domain=`, `path=`, `httponly`, `secure`, `samesite=`. "If any parameters are omitted, the corresponding cookie fields are not set", so nginx sets no path unless told.
- **Angie: `sticky cookie srv_id max-age=3600;`** takes any cookie attributes as `attr=value` pairs, written as they appear in the cookie; "by default, only `path=/` is set", and `attr=` with an empty value removes one.

Both groups are in a `zone`, which Angie's API needs to show them, and both leave the choice for a new client to the balancing method, round robin here.

```console runnable
$ i=0; until curl -sS -m 10 -D - -o /dev/null http://shop.example.test/ 2>/dev/null | grep -qi '^set-cookie: srv_id' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for port in 80 8680; do curl -sS -m 10 -D - -o /dev/null "http://shop.example.test:$port/" | tr -d '\r' | grep -i -e '^set-cookie' -e '^x-app'; done
Set-Cookie: srv_id=c5a2a5f5c2d4d6a6a2bb2c0d9b0f7e11; expires=Wed, 18-Nov-26 11:00:00 GMT; max-age=3600; path=/
X-App: app1
X-App: app1
Set-Cookie: srv_id=c5a2a5f5c2d4d6a6a2bb2c0d9b0f7e11; max-age=3600; path=/

$ printf '127.0.0.1:8081' | md5sum
c5a2a5f5c2d4d6a6a2bb2c0d9b0f7e11  -
```
<!-- capture: each server sets srv_id for the app that answered, nginx with expires, max-age and path, Angie with max-age and path; when both pick the same app the values are equal, and md5sum of that address gives the same hex (which app each picks, and the header order, vary) -->

- **`-D -`** prints the response headers; `tr -d '\r'` removes the carriage returns so `grep` sees the line starts.
- **The value**: nginx's is "a hexadecimal representation of the MD5 hash of the IP address and port"; Angie's is the server's ID, and "if the parameter is not specified, the ID is set as a hexadecimal MD5 hash of the IP address and port or UNIX socket path". Same rule, same value.
- **The attributes** differ as configured: nginx writes `expires` and `max-age` from `expires=1h`; Angie writes what it was given and its default path.

Because the values match, a cookie from one is good on the other. Send app2's MD5 to both:

```console runnable
$ c=$(printf '127.0.0.1:8082' | md5sum | cut -d' ' -f1); for port in 80 8680; do for i in 1 2 3; do curl -sS -m 10 -b "srv_id=$c" -o /dev/null -w '%header{x-app} ' "http://shop.example.test:$port/"; done; echo; done
app2 app2 app2
app2 app2 app2
```
<!-- capture: three times app2 on each server -->

`-b "srv_id=..."` sends the cookie. A client bound by nginx stays on its server if Angie takes over the same group, which makes a migration less visible to logged-in users.

### Readable names, spelled two ways

An MD5 tells a person reading a log nothing. Both let you name a server, but not with the same word:

| | nginx 1.29.6 and later | Angie |
| --- | --- | --- |
| Name a server | `route=a` on `server` | `sid=a` on `server` |
| Cookie value with a name | the route | the ID |
| A different secret in the hash | none | `sticky_secret` hashes the ID with a string, so cookie values cannot be guessed from addresses |
| Bound server gone | picks another server, sets a new cookie | the same by default; `sticky_strict on;` answers 502 instead |

So a sticky configuration is one of the places where "unchanged" stops: an nginx `route=` line is not an Angie line, and the other way round. Name the servers on both:

```console runnable
$ sudo sed -i -e 's/8081;/8081 route=a;/' -e 's/8082;/8082 route=b;/' -e 's/8083;/8083 route=c;/' /etc/nginx/conf.d/shop.conf
$ sed -i -e 's/8081;/8081 sid=a;/' -e 's/8082;/8082 sid=b;/' -e 's/8083;/8083 sid=c;/' ~/lab/angie/http.d/shop.conf
$ grep 8082 /etc/nginx/conf.d/shop.conf ~/lab/angie/http.d/shop.conf
/etc/nginx/conf.d/shop.conf:    server 127.0.0.1:8082 route=b;
/home/learner/lab/angie/http.d/shop.conf:    server 127.0.0.1:8082 sid=b;

$ sudo nginx -t -q && sudo nginx -s reload; angie -t -q -c ~/lab/angie/angie.conf && angie -s reload -c ~/lab/angie/angie.conf
$ for port in 80 8680; do i=0; until curl -sS -m 10 -D - -o /dev/null "http://shop.example.test:$port/" | grep -qi 'srv_id=[abc];' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for r in a b c; do printf '%s ' "$(curl -sS -m 10 -b "srv_id=$r" -o /dev/null -w '%header{x-app}' "http://shop.example.test:$port/")"; done; echo; done
app1 app2 app3
app1 app2 app3
```
<!-- capture: after polling for the short cookie values, srv_id=a, b and c reach app1, app2 and app3 on both -->

- **`sed -e ... -e ...`** applies three substitutions in one pass, adding the name after each port.
- **The poll** waits on each server until its cookie value is a single letter, the sign that the new workers serve, then sends the three names.

## Drain

**Drain** takes a server out of rotation gently: "it only receives requests from sessions previously bound via sticky. Otherwise, the behavior is the same as in `down` mode" (Angie's wording; nginx's `drain` has the same meaning, open source since 1.29.6 with `sticky`). Clients in the middle of a session finish it on their server; new clients never arrive. When the server's traffic has dried up, you remove it.

A client in the middle of a session on app3 is one that sends `srv_id=c`, the cookie either server gave it. The commands below play that client with `-b srv_id=c`. Now drain app3 on both and reload:

```console runnable
$ sudo sed -i 's/route=c;/route=c drain;/' /etc/nginx/conf.d/shop.conf; sed -i 's/sid=c;/sid=c drain;/' ~/lab/angie/http.d/shop.conf
$ sudo nginx -t -q && sudo nginx -s reload; angie -t -q -c ~/lab/angie/angie.conf && angie -s reload -c ~/lab/angie/angie.conf
$ i=0; until [ "$(for k in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://shop.example.test/; done | grep -c app3)" = 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ i=0; until [ "$(curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/ | jq -r '.peers["127.0.0.1:8083"].state')" = draining ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/ | jq -c '.peers | to_entries[] | {peer: .key, state: .value.state, sid: .value.sid}'
{"peer":"127.0.0.1:8081","state":"up","sid":"a"}
{"peer":"127.0.0.1:8082","state":"up","sid":"b"}
{"peer":"127.0.0.1:8083","state":"draining","sid":"c"}
```
<!-- capture: app3's peer draining in Angie's API, with sid c; the others up -->

The two loops wait for the reloads: nginx's until six new clients in a row miss app3, Angie's until its API says `draining`. Angie's API shows the state and the `sid` of each peer. Then the test, on both servers: the bound client, and nine new clients with no cookie:

```console runnable
$ for port in 80 8680; do printf '%s bound: ' $port; for i in 1 2 3; do curl -sS -m 10 -b srv_id=c -o /dev/null -w '%header{x-app} ' "http://shop.example.test:$port/"; done; printf '  new: '; for i in 1 2 3 4 5 6 7 8 9; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' "http://shop.example.test:$port/"; done | sort | uniq -c | xargs; done
80 bound: app3 app3 app3   new: 5 app1 4 app2
8680 bound: app3 app3 app3   new: 4 app1 5 app2
```
<!-- capture: the bound client stays on app3 on both; new clients reach only app1 and app2 (the split between them varies) -->

- **`-b srv_id=c`** is the bound client.
- **`sort | uniq -c | xargs`** counts the answers per back end and puts them on one line.

The same behaviour on both. What open-source nginx cannot show is the state: there is no API, so you see the drain only in the traffic. NGINX Plus would show the server as `draining` in its API, and both NGINX Plus and Angie PRO can set `drain` through the API without a reload; open-source nginx and Angie need the configuration change and a reload, as here.

### When the bound server is gone

Stop app3 altogether. By default both servers pick another server for the bound client, and set a new cookie:

```console runnable
$ nlab kill app3
app3 stopped

$ for port in 80 8680; do curl -sS -m 10 -b srv_id=c -D - -o /dev/null "http://shop.example.test:$port/" | tr -d '\r' | grep -i -e '^x-app' -e '^set-cookie' | sort | xargs; done
Set-Cookie: srv_id=a; expires=Wed, 18-Nov-26 11:05:00 GMT; max-age=3600; path=/ X-App: app1
Set-Cookie: srv_id=a; max-age=3600; path=/ X-App: app1
```
<!-- capture: each moved the client to a live server and set a new cookie for it (which one varies) -->

The session on app3 is lost, but the client gets an answer. Angie's [`sticky_strict on;`](https://en.angie.software/angie/docs/configuration/modules/http/http_upstream/) chooses the other way: "When enabled, Angie returns an HTTP 502 error to the client" when the bound server is unavailable, "instead of falling back to load balancing". That suits an application where a request in the wrong place does damage, such as a half-finished form in server memory. nginx has no such switch.

## Slow start

A server that has just come back, or just started, may need time: a cold cache, a JIT compiler, connection pools to fill. Sending it a full share at once can knock it over again. **`slow_start=time`** "sets the time for gradual recovery of a returning server's weight when load balancing with the round-robin or least_conn method": its weight climbs from almost nothing to the configured value over that time.

In nginx, [`slow_start`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#slow_start) is still NGINX Plus only ("This parameter is available as part of our commercial subscription"). In Angie it is open source. Give app3 a slow start on Angie, take it out of drain, and make failures quick to see:

```console runnable
$ g=$(curl -sS -m 10 http://127.0.0.1:8680/status/angie | jq .generation); sed -i 's/sid=c drain;/sid=c max_fails=1 fail_timeout=3s slow_start=20s;/' ~/lab/angie/http.d/shop.conf; angie -t -q -c ~/lab/angie/angie.conf && angie -s reload -c ~/lab/angie/angie.conf; i=0; until [ "$(curl -sS -m 10 http://127.0.0.1:8680/status/angie | jq .generation)" -gt "$g" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null http://shop.example.test:8680/; done; curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/ | jq -r '.peers["127.0.0.1:8083"].state'
unavailable

$ nlab revive app3
app3 on http://127.0.0.1:8083

$ i=0; until [ "$(curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/ | jq -r '.peers["127.0.0.1:8083"].state')" != unavailable ] || [ $i -ge 40 ]; do curl -sS -m 10 -o /dev/null http://shop.example.test:8680/; i=$((i+1)); sleep 0.5; done; curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/ | jq -r '.peers["127.0.0.1:8083"].state'
recovering
```
<!-- capture: app3 (still killed) becomes unavailable after the requests; once revived and tried, its state is recovering, not up -->

- **`g=$(...)` and the loop** wait for the reload by the API's `generation`, as in the status lesson.
- **`max_fails=1 fail_timeout=3s`** make the dead app3 unavailable after one failed request, and give it a trial three seconds later.
- **`recovering`**: in the docs' words, "recovering after a failure according to slow_start, more and more requests are sent over time". After 20 seconds the state is `up` and the weight full.

Angie's docs list two limits that nginx's Plus documentation shares: "The `backup` and `slow_start` parameters cannot be used together with the hash, ip_hash, and random load balancing methods", and a combination it cannot do stops start-up with `balancing method does not support parameter`.

## Changing upstreams without a reload

Every change in this lesson needed a reload. What each side offers instead:

- **`resolve`** on a `server` line, in both: "Allows monitoring changes to the list of IP addresses corresponding to a domain name and updating it without reloading the configuration". The group needs a zone and a resolver ([[upstreams-and-load-balancing]]). In nginx it is open source since 1.27.3; in the lab, nginx's resolver would be `resolver 127.0.0.1:8053;` with `nlab dns`, as for any name resolved at run time.
- **Containers**, Angie only: Angie can fill an upstream from Docker or Podman, adding and removing servers as containers with the right labels start and stop.
- **An API that writes**: NGINX Plus's `api` and Angie PRO's configuration API add, change and remove servers, set `drain`, `down` and weights at run time. Open-source nginx and open-source Angie have neither; Angie's open-source API answers only `GET` and `HEAD`.
- **`least_time`**, balancing by response time, exists on both: open source in nginx since 1.31.0, and in Angie as `least_time header` or `last_byte`.

```mistakes
- **Copying `route=` into Angie or `sid=` into nginx.** The two named the same idea differently.
- **Expecting nginx to set `path=/` by itself.** nginx sets only the attributes you give; Angie sets `path=/` by default.
- **Draining a server that has no sticky clients and waiting forever.** Drain is for bound sessions; without `sticky`, it behaves like `down`.
- **Turning on `sticky_strict` for an application that can rebuild a session.** Clients then get 502 where they could have been served.
- **Writing `slow_start` in open-source nginx.** It is NGINX Plus only there; open-source Angie has it.
- **Using `slow_start` or `backup` with `hash`, `ip_hash` or `random`.** Neither server allows it.
```

## Practice

```quiz
id: sd-same-cookie
question: "Without `route=` or `sid=`, what value do nginx's and Angie's `sticky cookie` give a client bound to 127.0.0.1:8082?"
options:
  - "A random session ID, different on each"
  - text: "The same on both: the hexadecimal MD5 of 127.0.0.1:8082"
    correct: true
  - "The server's position in the group, 2"
  - "The name of the upstream"
explain: "Both hash the address and port by default, so a bound client can move from one to the other."
```

```quiz
id: sd-names
question: "Which line names a server for sticky cookies in Angie?"
options:
  - "`server 127.0.0.1:8082 route=b;`"
  - text: "`server 127.0.0.1:8082 sid=b;`"
    correct: true
  - "`server 127.0.0.1:8082 name=b;`"
  - "`sticky cookie srv_id route=b;`"
explain: "nginx 1.29.6 and later use route=; Angie uses sid=."
```

```quiz
id: sd-drain
question: "A server is marked `drain` in a group with `sticky cookie`. Which requests reach it?"
options:
  - "None"
  - "All of them, until the next reload"
  - text: "Only requests from clients whose cookie binds them to it"
    correct: true
  - "Only health checks"
explain: "That is the meaning on both servers. Without sticky, drain behaves like down."
```

```quiz
id: sd-slow-start
question: "How do you get slow start for a returning server?"
options:
  - text: "`slow_start=` on the server line: open source in Angie, NGINX Plus only in nginx"
    correct: true
  - "`slow_start` works in open-source nginx since 1.29.6"
  - "Only with Angie PRO"
  - "With `max_fails=0`"
explain: "While it ramps up, Angie's API shows the peer as recovering."
```

```task
id: sd-drain-both
title: Drain a server on nginx and on Angie
goal: |
  `shop.example.test` is served by nginx on port 80 and by Angie on 8680, each from an upstream `shop_app` of `app1`, `app2` and `app3` with `sticky cookie srv_id`. nginx names the servers with `route=a`, `b` and `c` in `/etc/nginx/conf.d/shop.conf`; Angie with `sid=a`, `b` and `c` in `~/lab/angie/http.d/shop.conf`. Angie's status API is at `http://127.0.0.1:8680/status/`.

  Drain `app3` (port 8083) on both and reload both. Clients that send `srv_id=c` must keep reaching `app3`; clients with no cookie must never reach it; Angie's API must show the peer draining.
hints:
  - "Add `drain` to the 8083 `server` line in each file."
  - "`sudo nginx -t && sudo nginx -s reload`, and `angie -t -c ~/lab/angie/angie.conf && angie -s reload -c ~/lab/angie/angie.conf`."
setup: |
  nlab backends 3 > /dev/null
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  upstream shop_app {
      zone shop_app 64k;
      server 127.0.0.1:8081 route=a;
      server 127.0.0.1:8082 route=b;
      server 127.0.0.1:8083 route=c;
      sticky cookie srv_id expires=1h path=/;
  }

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass http://shop_app;
          proxy_set_header Host $host;
      }
  }
  EOF
  sudo nginx -s reload
  @include shared/angie-main.sh
  rm -f /home/learner/lab/angie/http.d/*.conf
  @include shared/angie-status.sh
  cat > /home/learner/lab/angie/http.d/shop.conf <<'EOF'
  upstream shop_app {
      zone shop_app 64k;
      server 127.0.0.1:8081 sid=a;
      server 127.0.0.1:8082 sid=b;
      server 127.0.0.1:8083 sid=c;
      sticky cookie srv_id max-age=3600;
  }

  server {
      listen 8680;
      server_name shop.example.test;

      location / {
          proxy_pass http://shop_app;
          proxy_set_header Host $host;
      }
  }
  EOF
  nlab start angie /home/learner/lab/angie/angie.conf > /dev/null
checks:
  - name: Both configurations are valid
    run: |
      sudo nginx -t -q > /dev/null 2>&1 && echo nginx-valid || sudo nginx -t 2>&1 | tail -n 2
      c=/home/learner/lab/angie/angie.conf
      angie -t -q -c $c > /dev/null 2>&1 && echo angie-valid || angie -t -c $c 2>&1 | tail -n 2
    expect: |
      nginx-valid
      angie-valid
  - name: Angie's API shows app3 draining and the others up
    run: |
      curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/peers 2>&1 | jq -r 'to_entries[] | "\(.key) \(.value.state)"' 2>&1 | sort
    expect: |
      127.0.0.1:8081 up
      127.0.0.1:8082 up
      127.0.0.1:8083 draining
    within: 30
  - name: Clients bound to c still reach app3 on both
    run: |
      for port in 80 8680; do
        for i in 1 2 3; do curl -sS -m 10 -b srv_id=c -o /dev/null -w '%header{x-app} ' "http://shop.example.test:$port/" 2>&1; done
      done; echo
    expect: app3 app3 app3 app3 app3 app3
    within: 30
  - name: nginx sends new clients only to app1 and app2
    run: |
      for i in 1 2 3 4 5 6 7 8 9; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://shop.example.test/ 2>&1; done | sort -u | xargs
    expect: app1 app2
    within: 30
  - name: Angie sends new clients only to app1 and app2
    run: |
      for i in 1 2 3 4 5 6 7 8 9; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://shop.example.test:8680/ 2>&1; done | sort -u | xargs
    expect: app1 app2
    within: 30
solution: |
  sudo sed -i 's/route=c;/route=c drain;/' /etc/nginx/conf.d/shop.conf
  sed -i 's/sid=c;/sid=c drain;/' ~/lab/angie/http.d/shop.conf
  sudo nginx -t && sudo nginx -s reload
  angie -t -c ~/lab/angie/angie.conf && angie -s reload -c ~/lab/angie/angie.conf
```
