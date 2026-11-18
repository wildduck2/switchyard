---
id: sticky-sessions
title: "Sticky sessions: cookie, route and learn"
summary: "Some applications keep a client's session in the memory of the server that created it, so every later request must reach that server. The sticky directive, NGINX Plus only until 1.29.6 and open source since, does it three ways: a cookie nginx sets, a route the application puts in its own session ID, or a session nginx learns from a cookie the application sets. See each one bind, see a bound client moved when its server fails, read every cookie attribute, and weigh them against ip_hash and hash."
minutes: 40
objectives:
  - "Explain session affinity and when an application needs it"
  - "Bind clients with `sticky cookie`, read the cookie's value and attributes, and give servers readable names with `route=`"
  - "See a bound client moved to another server, with a new cookie, when its server cannot answer"
  - "Route by the application's own session ID with `sticky route` and `map`"
  - "Learn sessions from a cookie the application sets with `sticky learn`, its zone, timeout and `header`, and say that `sync` is NGINX Plus only"
  - "Choose between the three methods, `ip_hash` and `hash`"
sources:
  - title: "nginx: sticky"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#sticky
  - title: "nginx: the route parameter of server"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#route
  - title: "nginx: $upstream_cookie_name"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_cookie_
  - title: "nginx: CHANGES (1.29.6, session affinity; 1.31.0, the configure option)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx news 2026 (1.29.6 and 1.30.0)"
    url: https://nginx.org/2026.html
  - title: "nginx: Using nginx as HTTP load balancer (session persistence)"
    url: https://nginx.org/en/docs/http/load_balancing.html
  - title: "nginx source: the sticky module"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_sticky_module.c
---

## Why a client must come back

Round robin sends a client's next request wherever its turn falls. That is fine for an application that keeps no state between requests, or keeps it somewhere every server can read: a database, Redis, a signed cookie. Many applications do not. A Java servlet container, a PHP application with file sessions, or an old shopping cart keeps the session in the memory or on the disk of the server that created it. Send the second request elsewhere and the cart is empty, or the user is logged out.

**Session affinity**, also called sticky sessions or session persistence, sends all of a client's requests to the same server. The load-balancing guide still offers `ip_hash` for it, the client's address hashed to a server ([[upstreams-and-load-balancing]]). Since 1.29.6 open-source nginx has the real thing, the [`sticky`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#sticky) directive. Its CHANGES line: "Feature: session affinity support; the "sticky" directive in the "upstream" block of the "http" module; the "server" directive supports the "route" and "drain" parameters." The directive dates from 1.5.7 in NGINX Plus, and the docs keep the history: "Prior to version 1.29.6, this directive was available only as part of our commercial subscription." Stable 1.30.0 (April 2026) has it; Ubuntu's own nginx, 1.28.3, does not. It is built by default, and 1.31.0 named its configure switch `--without-http_upstream_sticky_module`.

| Syntax | Default | Context |
| --- | --- | --- |
| `sticky cookie name [expires=time] [domain=domain] [httponly] [samesite=strict\|lax\|none\|$variable] [secure] [path=path];` | none | `upstream` |
| `sticky route $variable ...;` | | |
| `sticky learn create=$variable lookup=$variable zone=name:size [timeout=time] [header] [sync];` | | |

"Enables session affinity, which causes requests from the same client to be passed to the same server in a group of servers. Three methods are available". One of them per group.

## sticky cookie

With **`cookie`**, nginx itself sets a cookie that names the server:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
upstream app {
    zone app 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
    sticky cookie srv_id expires=1h path=/ httponly;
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

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null http://example.test/ | tr -d '\r' | grep -i -e '^set-cookie' -e '^x-app'; printf '127.0.0.1:8082' | md5sum
Set-Cookie: srv_id=91d8c8e93642cca5c0f2be69d199ee22; expires=Mon, 16-Nov-26 11:00:00 GMT; max-age=3600; httponly; path=/
X-App: app2
91d8c8e93642cca5c0f2be69d199ee22  -
```
<!-- capture: Set-Cookie with the MD5 of the chosen server's address, its expires an hour on, and X-App naming that server; the two header lines may come in the other order -->

- **`-D -`** writes the response headers to standard output; `tr -d '\r'` drops the carriage returns so `grep` can match line starts.
- **`srv_id=91d8...`**: "The cookie value is a hexadecimal representation of the MD5 hash of the IP address and port, or of the UNIX-domain socket path". `md5sum` of `127.0.0.1:8082` gives the same 32 hex digits: the request went to app2, and the cookie says so.
- **`expires=Mon, 16-Nov-26 11:00:00 GMT; max-age=3600`**: `expires=1h` writes both attributes, a date an hour on and the same hour in seconds. "The special value `max` will cause the cookie to expire on "31 Dec 2037 23:55:55 GMT". If the parameter is not specified, it will cause the cookie to expire at the end of a browser session."
- **`httponly`** (1.7.11) "Adds the HttpOnly attribute": the page's JavaScript cannot read the cookie.
- **`path=/`** "Defines the path for which the cookie is set": the browser sends it with every URL of the site.
- The other parameters: **`domain=`** for a cookie shared by subdomains, such as `.example.test`, and able to take variables (1.11.5); **`secure`** (1.7.11), sent only over HTTPS; **`samesite=strict|lax|none`** (1.19.4), or a variable (1.23.3) whose empty value leaves the attribute out and whose unknown values mean `Strict`. "If any parameters are omitted, the corresponding cookie fields are not set."

A client that sends the cookie back stays on its server. curl keeps cookies in a jar file with `-c` and sends them from it with `-b`:

```console runnable
$ curl -sS -m 10 -c ~/lab/jar -o /dev/null http://example.test/; tail -n 1 ~/lab/jar; for i in 1 2 3 4 5 6; do curl -sS -m 10 -b ~/lab/jar http://example.test/ | jq -r .app; done | paste -sd ' ' -; for i in 1 2 3 4 5 6; do curl -sS -m 10 http://example.test/ | jq -r .app; done | paste -sd ' ' -
#HttpOnly_example.test	FALSE	/	FALSE	1794826800	srv_id	6a93711a8c3f9c2641dfc71c359a1abe
app3 app3 app3 app3 app3 app3
app1 app2 app3 app1 app2 app3
```
<!-- capture: the jar line, six requests with the cookie on one app, six without in turn; which app, and where the turn starts, vary -->

- **The jar line** is the Netscape cookie format, tab-separated: the domain (with `#HttpOnly_` in front for an HttpOnly cookie), whether subdomains get it, the path, whether only HTTPS, the expiry in Unix seconds, the name and the value. This one is app3's MD5.
- **With the cookie**, all six reached app3. **Without**, each request was a new client: "A request that comes from a client not yet bound to a particular server is passed to the server selected by the configured balancing method."

The balancing method, round robin here, still picks the server for new clients, and it knows about the bound ones: "As a load balancing method always tries to evenly distribute the load considering already bound requests, the server with a higher number of active bound requests has less possibility of getting new unbound requests." `sticky` wraps whatever method the group uses; a method that cannot take a binding makes nginx log `balancer does not support sticky` (a string from the module's source), so check the error log when you combine `sticky` with a method other than round robin.

From the module's source, nginx sets the cookie on **every** response it proxies, not only the first. Each answer moves the expiry an hour on, so an active client's cookie never runs out; the next lesson cares about that.

### Readable names: route=

The MD5 says nothing to a person reading a log or a cookie. The **`route=`** parameter of [`server`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#route) "sets the server route name" ("Prior to version 1.29.6, this parameter was available only as part of our commercial subscription"), and "if the "route" parameter of the server directive is specified, the cookie value will be the value of the "route" parameter":

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
upstream app {
    zone app 64k;
    server 127.0.0.1:8081 route=a;
    server 127.0.0.1:8082 route=b;
    server 127.0.0.1:8083 route=c;
    sticky cookie srv_id expires=1h path=/ httponly;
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

$ i=0; until curl -sS -m 10 -D - -o /dev/null http://example.test/ 2>/dev/null | grep -qi 'srv_id=[abc];' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null http://example.test/ | tr -d '\r' | grep -i '^set-cookie'; for r in a b c; do printf 'srv_id=%s: ' $r; curl -sS -m 10 -b "srv_id=$r" http://example.test/ | jq -r .app; done
Set-Cookie: srv_id=b; expires=Mon, 16-Nov-26 11:02:00 GMT; max-age=3600; httponly; path=/
srv_id=a: app1
srv_id=b: app2
srv_id=c: app3
```
<!-- capture: the cookie is a route name; each route reaches its server -->

The cookie is now `b`, and a client that writes `srv_id=c` itself reaches app3. That is not a hole: a client can only choose among servers nginx would give it anyway. But it is a reminder that the cookie is a hint, not a secret, and that a load test replaying one captured cookie sends everything to one server.

### When the bound server fails

"If the designated server cannot process a request, the new server is selected as if the client has not been bound yet." Stop app2 and come back as a client bound to it:

```console runnable
$ nlab kill app2
app2 stopped

$ curl -sS -m 10 -b 'srv_id=b' -D - -o /dev/null http://example.test/ | tr -d '\r' | grep -i -e '^set-cookie' -e '^x-app'; grep -c 'connect() failed' /var/log/nginx/error.log
Set-Cookie: srv_id=c; expires=Mon, 16-Nov-26 11:02:30 GMT; max-age=3600; httponly; path=/
X-App: app3
1
```
<!-- capture: the bound request tried app2 once and was answered by another server with a new cookie naming it -->

nginx tried app2, as the cookie asked, found it refused, passed the request on as `proxy_next_upstream` allows, and the cookie in the answer names the server that did answer. The client now belongs to app3. For the next ten seconds app2 is marked failed, and clients bound to it go elsewhere without even trying it.

```console runnable
$ nlab revive app2
app2 on http://127.0.0.1:8082
```

Coming back does not undo the move: a client now holding `srv_id=c` stays on app3. For a session that lived only in app2's memory, the move loses it anyway; sticky sessions keep sessions on a server, they do not keep them alive when it fails. Applications that cannot lose sessions replicate them or store them outside the servers, and use affinity only to keep caches warm.

## sticky route

With **`route`**, the application decides. "When the route method is used, proxied server assigns client a route on receipt of the first request. All subsequent requests from this client will carry routing information in a cookie or URI. This information is compared with the "route" parameter of the server directive". Java servlet containers do this: Tomcat with a `jvmRoute` of `b` ends each session ID with `.b`, as in `JSESSIONID=8F2A41.b`, and puts the same ID in URLs as `;jsessionid=...` for clients without cookies. "The parameters of the route method specify variables that may contain routing information. The first non-empty variable is used to find the matching server." The docs' example takes the route from either, with two maps:

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
map $cookie_jsessionid $route_cookie {
    ~.+\.(?P<route>\w+)$ $route;
}

map $request_uri $route_uri {
    ~jsessionid=.+\.(?P<route>\w+)$ $route;
}

upstream app {
    zone app 64k;
    server 127.0.0.1:8081 route=a;
    server 127.0.0.1:8082 route=b;
    server 127.0.0.1:8083 route=c;
    sticky route $route_cookie $route_uri;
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

- **`map $cookie_jsessionid $route_cookie`** reads the `JSESSIONID` cookie; the regex `~.+\.(?P<route>\w+)$` captures, as `$route`, the word after the last dot ([[variables-and-maps]]). No match leaves `$route_cookie` empty.
- **`map $request_uri $route_uri`** does the same for a `jsessionid=` in the URI.
- **`sticky route $route_cookie $route_uri;`**: the cookie's route if there is one, else the URI's.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -b 'JSESSIONID=1.c' http://example.test/ 2>/dev/null | grep -q '"app3"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for c in 'JSESSIONID=8F2A41.a' 'JSESSIONID=77C0DE.c' 'JSESSIONID=19B3E5.b'; do printf '%s: ' "$c"; curl -sS -m 10 -b "$c" http://example.test/ | jq -r .app; done; printf 'URI ;jsessionid=19B3E5.c: '; curl -sS -m 10 'http://example.test/cart;jsessionid=19B3E5.c' | jq -r .app; printf 'route z: '; curl -sS -m 10 -b 'JSESSIONID=19B3E5.z' -D - -o /dev/null http://example.test/ | tr -d '\r' | grep -ci '^set-cookie'
JSESSIONID=8F2A41.a: app1
JSESSIONID=77C0DE.c: app3
JSESSIONID=19B3E5.b: app2
URI ;jsessionid=19B3E5.c: app3
route z: 0
```
<!-- capture: each route reaches its server, the URI route works, and no Set-Cookie is sent -->

Each route found its server; a route nobody has, `z`, falls back to the balancing method; and `route` never sets a cookie of its own, since the application owns the session ID. "If the "route" parameter is not specified, the route name will be a hexadecimal representation of the MD5 hash of the IP address and port", which no application knows, so `route` without `route=` on the servers is of little use.

## sticky learn

With **`learn`** (1.7.1 in NGINX Plus), nginx watches the application create sessions: "nginx analyzes upstream server responses and learns server-initiated sessions usually passed in an HTTP cookie." It needs no change in the application and no cookie of nginx's own. labapp's `/cookie?session=VALUE` stands in for a login that sets `session`:

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
upstream app {
    zone app 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
    sticky learn create=$upstream_cookie_session
                 lookup=$cookie_session
                 zone=app_sessions:1m
                 timeout=30m;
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

- **`create=$upstream_cookie_session`**: a new session is a response whose `Set-Cookie` sets `session`. [`$upstream_cookie_name`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_cookie_) (1.7.1) is the "cookie with the specified name sent by the upstream server in the "Set-Cookie" response header field".
- **`lookup=$cookie_session`**: an existing session is a request with a `session` cookie. Both parameters "may be specified more than once, in which case the first non-empty variable is used."
- **`zone=app_sessions:1m`**: "Sessions are stored in a shared memory zone ... One megabyte zone can store about 4000 sessions on the 64-bit platform." It needs a name of its own, not the group's `zone app`; when it is full, the source drops the least recently used session and logs a warning.
- **`timeout=30m`**: "The sessions that are not accessed during the time specified by the timeout parameter get removed from the zone. By default, timeout is set to 10 minutes."
- **`header`** (1.13.1), not used here, "allows creating a session right after receiving response headers from the upstream server", instead of when the response is complete.
- **`sync`** (1.13.8) "enables synchronization of the shared memory zone. The parameter is available as part of our commercial subscription": NGINX Plus only, and the last lesson explains it.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null 'http://example.test/cookie?session=s-41' | tr -d '\r' | grep -i -e '^set-cookie' -e '^x-app'; for i in 1 2 3 4 5 6; do curl -sS -m 10 -b session=s-41 http://example.test/ | jq -r .app; done | paste -sd ' ' -; for i in 1 2 3 4 5 6; do curl -sS -m 10 -b session=s-99 http://example.test/ | jq -r .app; done | paste -sd ' ' -
X-App: app2
Set-Cookie: session=s-41; Path=/
app2 app2 app2 app2 app2 app2
app3 app1 app2 app3 app1 app2
```
<!-- capture: the app that set session=s-41 gets every request carrying it; an unknown session goes round -->

- **`/cookie?session=s-41`** went to app2 by round robin, and app2 answered with `Set-Cookie: session=s-41; Path=/`. nginx stored `s-41` with app2's ID.
- **Every request with `session=s-41`** went to app2.
- **`session=s-99`** was never created by any server, so it is not in the zone, and those requests are unbound.

`learn` keeps the bindings in this nginx's shared memory. A second nginx behind a TCP load balancer does not know them, and a restart forgets them: that is what `sync` and the zone_sync module are for in NGINX Plus. `cookie` and `route` keep nothing on the server: every nginx with the same configuration reads the same cookie the same way, and nothing is lost when nginx restarts.

## Choosing a method

| Method | Who names the server | State in nginx | Survives a second nginx | Needs from the application |
| --- | --- | --- | --- | --- |
| `sticky cookie` | nginx, in its own cookie | none | yes | nothing; clients must keep cookies |
| `sticky route` | the application, in its session ID or URL | none | yes | a route in the session ID, matching `route=` |
| `sticky learn` | the application's session cookie, learned | a shared zone | no, unless NGINX Plus's `sync` | a session cookie |
| `ip_hash` | the client's address, hashed | none | yes | nothing; but clients behind one NAT share a server, and a client whose address changes moves |
| `hash $cookie_x consistent` | any value, hashed | none | yes | a stable value; adding a server moves some clients |

`ip_hash` and `hash` are balancing methods in their own right, covered in [[upstreams-and-load-balancing]]; `sticky` works on top of a balancing method.

```console runnable
$ sudo rm /etc/nginx/conf.d/app.conf; sudo nginx -s reload; rm -f ~/lab/jar
```

```mistakes
- **Using `ip_hash` for affinity behind a CDN or a corporate NAT.** Thousands of clients share an address and land on one server.
- **One zone name for the group and for `sticky learn`.** The learn zone is a different kind of shared memory and needs its own name.
- **`sticky route` with no `route=` on the servers.** The route names are then MD5 hashes the application cannot know.
- **Expecting a bound client to return to its server after a failure.** It now holds a cookie for the server that answered.
- **Relying on affinity to keep sessions.** A failed server's sessions are lost; keep sessions in shared storage when they matter.
- **Testing with one saved cookie.** Every request goes to one server; a load test needs many clients.
```

## Practice

```quiz
id: st-version
question: "Which nginx builds have the `sticky` directive without NGINX Plus? Choose all that apply."
options:
  - text: "1.31.8 mainline"
    correct: true
  - text: "1.30.x stable"
    correct: true
  - "Ubuntu 26.04's own 1.28.3"
  - "Every nginx since 1.5.7"
explain: "Open source since 1.29.6, so 1.30 stable has it; 1.5.7 is when it appeared in NGINX Plus."
```

```quiz
id: st-value
question: "`sticky cookie srv expires=1h;` with `server 127.0.0.1:8081;` and no route. What is the cookie's value for that server?"
options:
  - "`127.0.0.1:8081`"
  - text: "The MD5 of `127.0.0.1:8081`, in hexadecimal"
    correct: true
  - "A random session ID"
  - "`1`, its position in the group"
explain: "With `route=a` on the server line the value would be `a`."
```

```quiz
id: st-failover
question: "A client holds the cookie of app2, and app2 has stopped. What happens to its next request?"
options:
  - "It gets 502 until app2 is back"
  - text: "It is answered by another server, and the answer sets a cookie naming that server"
    correct: true
  - "It waits for app2"
  - "It is answered by another server, and the cookie still names app2"
explain: "The new server is selected as if the client has not been bound yet, and the cookie follows the server that answered."
```

```quiz
id: st-route
question: "Tomcat on the server with `route=b` issues `JSESSIONID=4C1E.b`. Which configuration sends that client back to it?"
options:
  - "`sticky cookie JSESSIONID;`"
  - text: "A `map` from `$cookie_jsessionid` that captures what follows the last dot, and `sticky route` with that variable"
    correct: true
  - "`sticky learn lookup=$cookie_jsessionid;` alone"
  - "`hash $cookie_jsessionid;`"
explain: "route compares the variable's value with each server's route= name."
```

```quiz
id: st-learn
question: "With `sticky learn create=$upstream_cookie_sid lookup=$cookie_sid zone=s:1m;`, when is a session created?"
options:
  - "When a client first sends a `sid` cookie"
  - text: "When a server's response sets the `sid` cookie"
    correct: true
  - "When nginx sets its own cookie"
  - "Every ten minutes"
explain: "create names the variable for new sessions; lookup the one that finds them."
```

```quiz
id: st-plus
question: "Which part of `sticky` is still NGINX Plus only?"
options:
  - "The `cookie` method"
  - "The `route=` parameter"
  - text: "The `sync` parameter of `learn`, which shares sessions between nginx instances"
    correct: true
  - "The `learn` method"
explain: "It needs the zone_sync module, which is NGINX Plus only."
```

```task
id: st-cookie
title: Keep shoppers on their server
goal: |
  `app1`, `app2` and `app3` run on 127.0.0.1:8081 to 8083. Write `/etc/nginx/conf.d/shop.conf`, a server for `shop.example.test` on port 80 that proxies to a group of the three in which:

  - nginx sets a cookie named `shop_srv` whose value is `a` for app1, `b` for app2 and `c` for app3;
  - the cookie is `HttpOnly` and has the path `/`;
  - a client sending the cookie comes back to its server.

  Reload.
setup: |
  nlab backends 3 > /dev/null
  nlab well app1 > /dev/null; nlab well app2 > /dev/null; nlab well app3 > /dev/null
  sudo rm -f /etc/nginx/conf.d/shop.conf
  sudo nginx -s reload
hints:
  - "`route=a` on the first server line, and so on."
  - "`sticky cookie shop_srv path=/ httponly;`"
checks:
  - name: a new client gets shop_srv set to a, b or c
    run: |
      curl -sS -m 10 -D - -o /dev/null http://shop.example.test/ 2>&1 | tr -d '\r' | grep -i '^set-cookie:' | grep -o 'shop_srv=[^;]*'
    match: 'shop_srv=[abc]'
    within: 30
  - name: the cookie is HttpOnly with the path /
    run: |
      curl -sS -m 10 -D - -o /dev/null http://shop.example.test/ 2>&1 | tr -d '\r' | grep -i '^set-cookie: shop_srv=' | tr 'A-Z' 'a-z' | grep -o -e 'httponly' -e 'path=/' | sort
    expect: |
      httponly
      path=/
  - name: a client sending shop_srv=b always reaches app2
    run: |
      for i in 1 2 3 4 5 6; do curl -sS -m 10 -b 'shop_srv=b' http://shop.example.test/ 2>&1 | jq -r .app 2>&1; done | sort -u | paste -sd ' ' -
    expect: app2
  - name: clients without the cookie are spread over more than one server
    run: |
      for i in 1 2 3 4 5 6; do curl -sS -m 10 http://shop.example.test/ 2>&1 | jq -r .app 2>&1; done | sort -u | wc -l | tr -d ' '
    match: '[23]'
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  upstream shop {
      zone shop 64k;
      server 127.0.0.1:8081 route=a;
      server 127.0.0.1:8082 route=b;
      server 127.0.0.1:8083 route=c;
      sticky cookie shop_srv path=/ httponly;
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

```task
id: st-learnt
title: Follow the application's cart cookie
goal: |
  `app1`, `app2` and `app3` run on 127.0.0.1:8081 to 8083. The application starts a cart by answering with `Set-Cookie: cart=...` (labapp's `/cookie?cart=VALUE` does that), and keeps the cart in the memory of the server that answered. Write `/etc/nginx/conf.d/carts.conf`, a server for `www.example.test` on port 80 that proxies to a group of the three and sends every request carrying a `cart` cookie to the server that created that cart. Carts no server created are not bound. Keep the sessions in a zone of 1 MB. Reload.
setup: |
  nlab backends 3 > /dev/null
  nlab well app1 > /dev/null; nlab well app2 > /dev/null; nlab well app3 > /dev/null
  sudo rm -f /etc/nginx/conf.d/carts.conf
  sudo nginx -s reload
hints:
  - "`sticky learn` with `create=$upstream_cookie_cart` and `lookup=$cookie_cart`."
  - "The learn zone needs a name other than the group's zone, such as `zone=carts:1m`."
checks:
  - name: www.example.test answers
    run: curl -sS -m 10 http://www.example.test/ 2>&1 | jq -r .app 2>&1
    match: 'app[123]'
    within: 30
  - name: requests with a new cart go to the server that created it
    run: |
      v="c-$$"
      app=$(curl -sS -m 10 -D - -o /dev/null "http://www.example.test/cookie?cart=$v" 2>&1 | tr -d '\r' | awk -F': ' 'tolower($1) == "x-app" { print $2 }')
      got=$(for i in 1 2 3 4 5 6; do curl -sS -m 10 -b "cart=$v" http://www.example.test/ 2>&1 | jq -r .app 2>&1; done | sort -u | paste -sd ' ' -)
      if [ -n "$app" ] && [ "$got" = "$app" ]; then echo "every request with the cart went to the server that created it"; else echo "created by '$app', then went to: $got"; fi
    expect: every request with the cart went to the server that created it
  - name: a cart no server created is not bound
    run: |
      for i in 1 2 3 4 5 6; do curl -sS -m 10 -b "cart=never-made-$$" http://www.example.test/ 2>&1 | jq -r .app 2>&1; done | sort -u | wc -l | tr -d ' '
    match: '[23]'
solution: |
  sudo tee /etc/nginx/conf.d/carts.conf > /dev/null <<'EOF'
  upstream carts {
      zone carts_group 64k;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
      server 127.0.0.1:8083;
      sticky learn create=$upstream_cookie_cart
                   lookup=$cookie_cart
                   zone=carts:1m;
  }

  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_pass http://carts;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
