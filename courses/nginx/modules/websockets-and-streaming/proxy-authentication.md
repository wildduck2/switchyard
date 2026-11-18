---
id: proxy-authentication
title: "Authenticating proxy users"
summary: "A forward proxy should know who uses it. Since 1.31.0, auth_basic, satisfy and auth_delay speak the proxy's side of HTTP authentication: for a CONNECT they read Proxy-Authorization and answer 407 with Proxy-Authenticate, where every other request gets Authorization and 401. Require a password for the tunnel, read the 407 and the error log, slow down guessing with auth_delay, let a trusted address in without a password with satisfy any, keep the password off the wire with a proxy on TLS, and end the module with how Apache httpd, HAProxy, Caddy, Traefik and Envoy handle WebSockets, streams, mirrors and tunnels."
minutes: 40
objectives:
  - "Explain 407, `Proxy-Authenticate` and `Proxy-Authorization`, and how they differ from 401 and `WWW-Authenticate`"
  - "Require a password for CONNECT with `auth_basic` and `auth_basic_user_file`, and see nginx answer 407 since 1.31.0"
  - "Read the error log lines for a wrong password and an unknown user, and slow refusals down with `auth_delay`"
  - "Let a trusted address through without a password with `satisfy any`, `allow` and `deny`"
  - "Say why Basic credentials need TLS to the proxy, and use a proxy over HTTPS with `curl -x https://`"
  - "Compare WebSockets, streaming, mirroring and CONNECT in Apache httpd, HAProxy, Caddy, Traefik, Envoy and the cloud load balancers"
sources:
  - title: "nginx: ngx_http_auth_basic_module"
    url: https://nginx.org/en/docs/http/ngx_http_auth_basic_module.html
  - title: "nginx: satisfy"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#satisfy
  - title: "nginx: auth_delay"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#auth_delay
  - title: "nginx: ngx_http_tunnel_module"
    url: https://nginx.org/en/docs/http/ngx_http_tunnel_module.html
  - title: "nginx: CHANGES (proxy authentication, 1.31.0)"
    url: https://nginx.org/en/CHANGES
  - title: "RFC 9110 section 15.5.8: 407 Proxy Authentication Required"
    url: https://www.rfc-editor.org/rfc/rfc9110#section-15.5.8
  - title: "RFC 9110 section 11.7: Proxy-Authenticate and Proxy-Authorization"
    url: https://www.rfc-editor.org/rfc/rfc9110#section-11.7
  - title: "Apache httpd: htpasswd"
    url: https://httpd.apache.org/docs/2.4/programs/htpasswd.html
  - title: "curl man page: -U, --interface and HTTPS proxies"
    url: https://curl.se/docs/manpage.html
  - title: "nginx source: ngx_http_auth_basic_module.c (407 for CONNECT)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_auth_basic_module.c
  - title: "nginx source: ngx_http_core_module.c (satisfy and auth_delay with 407)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
  - title: "Apache httpd: mod_proxy_wstunnel"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_wstunnel.html
  - title: "Apache httpd: mod_proxy (upgrade=websocket, flushpackets, ProxyRemote, forward proxy access)"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy.html
  - title: "Apache httpd: mod_proxy_connect"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_connect.html
  - title: "HAProxy 3.2 configuration manual (timeout tunnel, http-request auth, h2 WebSockets)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy Technologies blog: HAProxy Traffic Mirroring for Real-World Testing (vendor)"
    url: https://www.haproxy.com/blog/haproxy-traffic-mirroring-for-real-world-testing
  - title: "Caddy: reverse_proxy (WebSockets, flush_interval, stream_close_delay)"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Caddy: the forwardproxy plugin"
    url: https://github.com/caddyserver/forwardproxy
  - title: "Traefik: exposing WebSocket services"
    url: https://doc.traefik.io/traefik/expose/overview/
  - title: "Traefik: HTTP services (mirroring, flushInterval)"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/
  - title: "Envoy: HTTP upgrades (WebSocket and CONNECT)"
    url: https://github.com/envoyproxy/envoy/blob/main/docs/root/intro/arch_overview/http/upgrades.rst
  - title: "Envoy: RouteAction.RequestMirrorPolicy"
    url: https://github.com/envoyproxy/envoy/blob/main/api/envoy/config/route/v3/route_components.proto
  - title: "AWS: Application Load Balancer listeners (WebSockets)"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-listeners.html
  - title: "AWS: Application Load Balancer attributes (idle timeout)"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/application-load-balancers.html
  - title: "Cloudflare: WebSockets"
    url: https://developers.cloudflare.com/network/websockets/
---

## 401 for servers, 407 for proxies

HTTP has two sets of authentication headers. A server that wants a password answers **401** with `WWW-Authenticate`, and the client sends `Authorization`. A proxy that wants one answers **407**: [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110#section-15.5.8) says "The 407 (Proxy Authentication Required) status code is similar to 401 (Unauthorized), but it indicates that the client needs to authenticate itself in order to use a proxy for this request. The proxy MUST send a Proxy-Authenticate header field (Section 11.7.1) containing a challenge applicable to that proxy for the request." The client answers with `Proxy-Authorization`, which "applies only to the next inbound proxy that demanded authentication" ([section 11.7](https://www.rfc-editor.org/rfc/rfc9110#section-11.7)). The two never mix, so a client can sign in to a proxy and to the site behind it at once.

nginx's `auth_basic` always did the 401 side ([[access-control-and-auth]] covers it for sites). 1.31.0 gave it the other: "support for authenticating to proxies in the "auth_basic", "satisfy", and "auth_delay" directives" ([CHANGES](https://nginx.org/en/CHANGES)). In the source the switch is one line, `#define ngx_http_proxy_auth(r) ((r)->method == NGX_HTTP_CONNECT)`: for a CONNECT request the credentials are taken from `Proxy-Authorization`, and [`ngx_http_auth_basic_module.c`](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_auth_basic_module.c) refuses with 407 and `Proxy-Authenticate`; for every other method they come from `Authorization`, and the refusal is 401, as before. So proxy authentication goes with the tunnel module, and the [auth_basic page](https://nginx.org/en/docs/http/ngx_http_auth_basic_module.html) itself has not changed:

| Syntax | Default | Context |
| --- | --- | --- |
| `auth_basic string \| off;` | `auth_basic off;` | `http`, `server`, `location`, `limit_except` |
| `auth_basic_user_file file;` | none | `http`, `server`, `location`, `limit_except` |
| `satisfy all \| any;` | `satisfy all;` | `http`, `server`, `location` |
| `auth_delay time;` | `auth_delay 0s;` | `http`, `server`, `location` |

[`auth_basic`](https://nginx.org/en/docs/http/ngx_http_auth_basic_module.html#auth_basic) "Enables validation of user name and password using the “HTTP Basic Authentication” protocol. The specified parameter is used as a realm." [`auth_basic_user_file`](https://nginx.org/en/docs/http/ngx_http_auth_basic_module.html#auth_basic_user_file) names the file of `name:password` lines, the passwords hashed.

## The lab

The lab DNS, a site to reach, a second certificate for the proxy's own TLS port later, and a user:

```console runnable
$ nlab dns
challtestsrv: DNS on 127.0.0.1:8053 answers 127.0.0.1 for every name, its API on http://127.0.0.1:8055

$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt

$ nlab cert admin.example.test
/home/learner/lab/certs/admin.example.test.crt and admin.example.test.key for admin.example.test, signed by the lab CA /etc/nlab/ca/ca.crt

$ htpasswd -nbB traveler trip-2026 | sudo tee /etc/nginx/proxy.htpasswd > /dev/null; head -n 1 /etc/nginx/proxy.htpasswd | cut -d'$' -f1-3
traveler:$2y$05
```

- **[`htpasswd`](https://httpd.apache.org/docs/2.4/programs/htpasswd.html)** comes with Apache's tools. **`-n`**: "Display the results on standard output rather than updating a file." **`-b`**: "get the password from the command line rather than prompting for it", which leaves it in the shell's history: fine in a lab, not on a real machine. **`-B`**: "Use bcrypt hashing for passwords. This is currently considered to be very secure."
- **`sudo tee /etc/nginx/proxy.htpasswd`** writes the line as root with the usual mode 644, so nginx's workers, which run as the `nginx` user, can read it.
- **`head -n 1 ... | cut -d'$' -f1-3`** shows the first line only up to its third `$`, enough to see the kind of hash without printing it. (htpasswd's output ends with an empty line, which nginx skips.)
- **`traveler:$2y$05`**: the user, then the start of the hash: `$2y$` is bcrypt, `05` its cost. nginx checks such hashes with the system's `crypt()`.

```sh runnable
sudo tee /etc/nginx/conf.d/proxy.conf > /dev/null <<'EOF'
map $request_port $tunnel_port_ok {
    443     1;
    default 0;
}

server {
    listen 127.0.0.1:3128;
    resolver 127.0.0.1:8053 ipv6=off;

    if ($tunnel_port_ok = 0) {
        return 403;
    }

    auth_basic "lab proxy";
    auth_basic_user_file /etc/nginx/proxy.htpasswd;

    tunnel_pass;
}

server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;

    location / {
        return 200 "www.example.test over TLS\n";
    }
}
EOF
```

The proxy of the last lesson, with two lines more: **`auth_basic "lab proxy";`**, the realm the client is told, and **`auth_basic_user_file`**. Only the port is checked here to keep it short; a real proxy keeps the host map as well.

## 407

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_connect}' -x http://127.0.0.1:3128 https://www.example.test/ 2>/dev/null)" = 407 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -v -x http://127.0.0.1:3128 https://www.example.test/ 2>&1 | grep -E '^< (HTTP|Proxy-Authenticate)'
< HTTP/1.1 407 Proxy Authentication Required
< Proxy-Authenticate: Basic realm="lab proxy"
```

- **`407 Proxy Authentication Required`**: the CONNECT was refused before any tunnel was opened.
- **`Proxy-Authenticate: Basic realm="lab proxy"`**: the challenge the RFC requires, the scheme and the realm from `auth_basic`.

curl's [`-U`](https://curl.se/docs/manpage.html) (`--proxy-user`) "Specify the username and password to use for proxy authentication", and "Basic is the default authentication method curl uses with proxies":

```console runnable
$ curl -sS -m 10 -U traveler:trip-2026 -x http://127.0.0.1:3128 https://www.example.test/
www.example.test over TLS

$ curl -sS -m 10 -v -U traveler:trip-2026 -x http://127.0.0.1:3128 https://www.example.test/ 2>&1 | grep '^> Proxy-Authorization'; echo dHJhdmVsZXI6dHJpcC0yMDI2 | base64 -d; echo
> Proxy-Authorization: Basic dHJhdmVsZXI6dHJpcC0yMDI2
traveler:trip-2026
```
<!-- capture: curl -v shows the Proxy-Authorization line (if this curl hides it, say so) -->

- **`Proxy-Authorization: Basic dHJhdmVsZXI6dHJpcC0yMDI2`**: on the CONNECT, the name and password joined by a colon, in base64.
- **`base64 -d`** turns it back. Base64 is an encoding, not encryption: anyone who sees this CONNECT on the network has the password. The last section deals with that.

The header stays with nginx. A tunnel forwards no headers at all, so the site behind it never sees the proxy's credentials.

Wrong passwords and unknown users get the same 407, and the error log tells them apart:

```console runnable
$ for u in traveler:wrong stranger:trip-2026; do curl -sS -m 10 -o /dev/null -w "$u connect=%{http_connect}\n" -U "$u" -x http://127.0.0.1:3128 https://www.example.test/ 2>/dev/null; done; grep -E 'password mismatch|was not found' /var/log/nginx/error.log | tail -n 2
traveler:wrong connect=407
stranger:trip-2026 connect=407
2026/11/16 13:01:02 [error] 2510#2510: *90 user "traveler": password mismatch, client: 127.0.0.1, server: , request: "CONNECT www.example.test:443 HTTP/1.1", host: "www.example.test"
2026/11/16 13:01:02 [error] 2510#2510: *91 user "stranger" was not found in "/etc/nginx/proxy.htpasswd", client: 127.0.0.1, server: , request: "CONNECT www.example.test:443 HTTP/1.1", host: "www.example.test"
```
<!-- capture: two 407s; the two error lines -->

- **`user "traveler": password mismatch`**: a known user with the wrong password, at `error`.
- **`user "stranger" was not found in "/etc/nginx/proxy.htpasswd"`**: a user the file does not have.
- A CONNECT with no credentials at all is logged only at `info` ("no user/password was provided for basic authentication"), below the stock `notice`.

## Slower guesses, trusted addresses

Two more lines, both changed in 1.31.0 to know about 407:

- [`auth_delay`](https://nginx.org/en/docs/http/ngx_http_core_module.html#auth_delay) (1.17.10) "Delays processing of unauthorized requests with 401 response code to prevent timing attacks when access is limited by password, by the result of subrequest, or by JWT." In [`ngx_http_core_module.c`](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c) the same delay now applies to 407. It also makes guessing slow.
- [`satisfy`](https://nginx.org/en/docs/http/ngx_http_core_module.html#satisfy) "Allows access if all (all) or at least one (any) of the `ngx_http_access_module`, `ngx_http_auth_basic_module`, `ngx_http_auth_request_module`, `ngx_http_auth_jwt_module` (1.13.10), or `ngx_http_auth_oidc_module` (1.27.4) modules allow access." With `any`, a client from an allowed address needs no password. (The JWT and OIDC modules are NGINX Plus.)

The same proxy, now also on a TLS port, which the last section uses:

```sh runnable
sudo tee /etc/nginx/conf.d/proxy.conf > /dev/null <<'EOF'
map $request_port $tunnel_port_ok {
    443     1;
    default 0;
}

server {
    listen 127.0.0.1:3128;
    listen 127.0.0.1:3129 ssl;
    server_name admin.example.test;
    ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;
    resolver 127.0.0.1:8053 ipv6=off;

    if ($tunnel_port_ok = 0) {
        return 403;
    }

    satisfy any;
    allow 127.0.0.2;
    deny all;

    auth_basic "lab proxy";
    auth_basic_user_file /etc/nginx/proxy.htpasswd;
    auth_delay 2s;

    tunnel_pass;
}

server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;

    location / {
        return 200 "www.example.test over TLS\n";
    }
}
EOF
```

- **`satisfy any;`**, **`allow 127.0.0.2;`**, **`deny all;`**: the machine at 127.0.0.2 is trusted; everyone else must sign in. `allow` and `deny` come from the access module ([[access-control-and-auth]]).
- **`auth_delay 2s;`**: every 407 waits two seconds.
- **`listen 127.0.0.1:3129 ssl;`** with **`server_name admin.example.test`** and its certificate: the same proxy, reached over TLS. The certificate is used only on the `ssl` port.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --interface 127.0.0.2 -x http://127.0.0.1:3128 https://www.example.test/ 2>/dev/null | grep -q 'over TLS' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --interface 127.0.0.2 -x http://127.0.0.1:3128 https://www.example.test/; for u in none traveler:wrong traveler:trip-2026; do if [ $u = none ]; then a=""; else a="-U $u"; fi; curl -sS -m 10 -o /dev/null -w "$u connect=%{http_connect} after %{time_total} s\n" $a -x http://127.0.0.1:3128 https://www.example.test/ 2>/dev/null; done
www.example.test over TLS
none connect=407 after 2.004 s
traveler:wrong connect=407 after 2.003 s
traveler:trip-2026 connect=200 after 0.014 s
```
<!-- capture: the trusted address gets the page; both refusals take about 2 s; the right password is quick -->

- **`--interface 127.0.0.2`**: curl "Perform the operation using a specified interface. You can enter interface name, IP address or hostname": its connection to the proxy comes from 127.0.0.2, which `allow` lets in with no password at all.
- **`none connect=407`** from 127.0.0.1: `deny all` refused the address, `auth_basic` found no credentials, and with `satisfy any` the client gets the auth module's 407, not the access module's 403. In the source, `satisfy any` prefers the challenge, so that a client that could sign in is told how.
- **`after 2.004 s`** for both refusals: `auth_delay`. A correct password is not delayed.
- **`$a`** is left unquoted on purpose, so that it expands to two words, `-U` and the credentials, or to nothing.

## A proxy on TLS

The CONNECT, with its `Proxy-Authorization`, crossed the network in the clear, even though the tunnel then carried TLS. curl's `-x` takes an `https://` proxy: "HTTPS proxy support works with the "https://" protocol prefix for OpenSSL and GnuTLS." curl then speaks TLS to the proxy first, sends the CONNECT inside it, and speaks TLS to the site inside that:

```console runnable
$ curl -sS -m 10 -U traveler:trip-2026 -x https://admin.example.test:3129 https://www.example.test/
www.example.test over TLS
```

- **`https://admin.example.test:3129`**: the proxy's TLS port. curl checked its certificate for `admin.example.test` against the lab CA, as it checks a site's.
- **Two layers of TLS**: one to the proxy, protecting the CONNECT and the password, and one end to end to `www.example.test` inside the tunnel.

Clients that cannot speak TLS to a proxy can still be kept off a password on the wire: the proxy then listens only on a network where nobody can watch, or trusts addresses with `satisfy any`, as above.

```console runnable
$ sudo rm /etc/nginx/conf.d/proxy.conf /etc/nginx/proxy.htpasswd; sudo nginx -s reload
```

## How others do it

The four jobs of this module, in the other servers:

| | WebSockets | Event streams | Mirroring | CONNECT forward proxy |
| --- | --- | --- | --- | --- |
| nginx | `Upgrade` and `Connection` passed by hand; `proxy_read_timeout` | `proxy_buffering off` or `X-Accel-Buffering: no` | `mirror`, all traffic, a background subrequest | tunnel module (1.31.0, mainline), `auth_basic` answers 407 |
| Apache httpd | `upgrade=websocket` on `ProxyPass` (2.4.47), before that `mod_proxy_wstunnel` | `flushpackets=on` on `ProxyPass` | none in `mod_proxy` | `ProxyRequests On` with `mod_proxy_connect`, access in `<Proxy "*">`, `ProxyRemote` to chain proxies |
| HAProxy | by default; `timeout tunnel` takes over once upgraded; WebSockets over HTTP/2 (RFC 8441) | `timeout server` bounds the silences | through the SPOE and an external agent, `spoa-mirror` | passes CONNECT on to proxy servers behind it, under `timeout tunnel`; choosing the target itself takes `http-request do-resolve` and `set-dst` |
| Caddy | by default in `reverse_proxy`; closes them on a config reload unless `stream_close_delay` | flushed at once for `text/event-stream`; `flush_interval -1` for the rest | none in the standard directives | the `forwardproxy` plugin, with `basic_auth` |
| Traefik | "out of the box" | flushes every 100 ms by default, streaming responses at once | `mirroring` service with `percent`, `mirrorBody`, `maxBodySize` | none in its docs |
| Envoy | `upgrade_configs` with `upgrade_type: websocket`; over HTTP/2 with `allow_connect` | not buffered unless a filter buffers it | `request_mirror_policies` on a route, `runtime_fraction` for a share | off by default (403); `upgrade_type: CONNECT`, `connect_config` to terminate it |

- **Apache httpd**: since 2.4.47, "protocol Upgrade (tunneling) can be handled end-to-end by mod_proxy_http using the ProxyPass parameter upgrade" ([mod_proxy](https://httpd.apache.org/docs/2.4/mod/mod_proxy.html)), and [`mod_proxy_wstunnel`](https://httpd.apache.org/docs/2.4/mod/mod_proxy_wstunnel.html), with its `ws://` URLs, is marked deprecated. `flushpackets` "Determines whether the proxy module will auto-flush the output brigade after each "chunk" of data." As a forward proxy it is complete: [`mod_proxy_connect`](https://httpd.apache.org/docs/2.4/mod/mod_proxy_connect.html) with `AllowCONNECT 443 563` by default, and its own warning: "Do not enable proxying until you have secured your server. Open proxy servers are dangerous both to your network and to the Internet at large." `ProxyRemote` sends requests on to another proxy, which the tunnel module has no equivalent for.
- **HAProxy**: [`timeout tunnel`](https://docs.haproxy.org/3.2/configuration.html) "applies when a bidirectional connection is established between a client and a server, and the connection remains inactive in both directions. This timeout supersedes both the client and server timeouts once the connection becomes a tunnel ... when switching to the WebSocket protocol, or forwarding a CONNECT request to a proxy"; the manual's example is `timeout tunnel 1h`. It announces "h2 websockets" (RFC 8441) to clients, which nginx does not. Mirroring is not in the configuration manual; HAProxy Technologies' own blog shows it through the SPOE and the `spoa-mirror` agent, "introduced" with HAProxy 2.0 (a vendor source). `http-request auth` answers "HTTP 401 or 407".
- **Caddy**: [`reverse_proxy`](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy) "also supports WebSocket connections", but "By default, WebSocket connections are forcibly closed (with a Close control message sent to both the client and upstream) when the config is reloaded", the opposite of nginx's old workers; `stream_close_delay` keeps them, and `stream_timeout` ends old ones. Responses are flushed at once for `Content-Type: text/event-stream`. The [`forwardproxy`](https://github.com/caddyserver/forwardproxy) plugin, in the caddyserver organization, adds a forward proxy with `basic_auth` and "probing resistance".
- **Traefik**: "Traefik Proxy supports WebSocket (WS) and WebSocket Secure (WSS) connections out of the box" ([docs](https://doc.traefik.io/traefik/expose/overview/)). Its [`mirroring` service](https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/) does what nginx's `mirror` does not: a `percent` per mirror ("if the percent field is not set, it defaults to 0"), `mirrorBody: false`, and `maxBodySize`, with a cost noted plainly: "by default the whole request is buffered in memory while it is being mirrored". `responseForwarding.flushInterval` defaults to 100 ms and "is ignored when ReverseProxy recognizes a response as a streaming response".
- **Envoy**: [HTTP upgrades](https://github.com/envoyproxy/envoy/blob/main/docs/root/intro/arch_overview/http/upgrades.rst) are "intended mainly for WebSocket and `CONNECT` support"; for each `upgrade_type` in `upgrade_configs`, requests with that `Upgrade` are proxied. "Envoy `CONNECT` support is off by default (Envoy will send an internally generated 403 in response to `CONNECT` requests)". Mirroring is a route's [`request_mirror_policies`](https://github.com/envoyproxy/envoy/blob/main/api/envoy/config/route/v3/route_components.proto): "fire and forget", with `runtime_fraction` for a share and a `-shadow` suffix on the copy's host, and "Shadowing doesn't support HTTP CONNECT and upgrades".
- **Cloud load balancers and CDNs**: "Application Load Balancers provide native support for WebSockets" ([AWS](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-listeners.html)), with an idle timeout whose "default is 60 seconds" ([attributes](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/application-load-balancers.html)); "Cloudflare supports proxied WebSocket connections without additional configuration", "will close a WebSocket connection when no data is transmitted in either direction for a period of time", and when it restarts servers "which terminates WebSockets connections" ([Cloudflare](https://developers.cloudflare.com/network/websockets/)). In front of nginx, their idle timeout is one more that the heartbeat must beat.

When you would pick it:

- **nginx**: one server for the site, its WebSockets and streams, a full-traffic mirror and, on mainline, an authenticated CONNECT proxy, with the explicit control of every header and timer this module used.
- **Apache httpd**: a full forward proxy with chaining to an upstream proxy, or WebSockets on a site httpd already serves.
- **HAProxy**: very many long-lived connections with one tunnel timeout, and WebSockets over HTTP/2 to the browser.
- **Caddy**: WebSockets and event streams with no configuration at all, if WebSockets closing on reload suits you or `stream_close_delay` does.
- **Traefik**: mirroring a percentage of traffic declared next to the services, in Docker or Kubernetes.
- **Envoy**: sampled mirroring and CONNECT tunnels inside a service mesh, WebSockets over HTTP/2 between proxies.

```mistakes
- **Expecting `auth_basic` to answer 407 on stable 1.30.** Proxy authentication is 1.31.0, mainline.
- **Protecting a plain-HTTP forward proxy with `auth_basic`.** Only CONNECT gets 407 and `Proxy-Authorization`; any other method gets 401 and `Authorization`, which proxy clients do not send to a proxy.
- **Basic proxy credentials over a network others can watch.** They are base64; give the proxy a TLS port, or trust addresses instead.
- **`satisfy any` with `allow all`.** Everyone is in, and the password is decoration.
- **A user file nginx's workers cannot read.** They run as `nginx`; every login fails with a 500 and a permission error in the log.
```

## Practice

```quiz
id: pa-407
question: "How does a proxy ask a client for credentials, by RFC 9110?"
options:
  - "401 with WWW-Authenticate"
  - text: "407 with Proxy-Authenticate; the client answers with Proxy-Authorization"
    correct: true
  - "403 with a login page"
  - "200 with a challenge in the body"
explain: "401 and Authorization are for the server behind the proxy, so both can be used at once."
```

```quiz
id: pa-when
question: "nginx 1.31.8 has `auth_basic` and `tunnel_pass` in one server. Which requests get a 407 when they have no credentials?"
options:
  - "Every request"
  - text: "CONNECT requests; any other method would get 401"
    correct: true
  - "Only HTTPS requests"
  - "None: nginx always answers 401"
explain: "In the source the proxy side is chosen by the method: (r)->method == NGX_HTTP_CONNECT."
```

```quiz
id: pa-base64
question: "A client sends `Proxy-Authorization: Basic dHJhdmVsZXI6dHJpcC0yMDI2` to a proxy on plain HTTP. What can someone on the network learn?"
options:
  - "Nothing, it is a hash"
  - text: "The name and password: Basic credentials are only base64"
    correct: true
  - "Only the user name"
  - "Nothing once the tunnel carries TLS"
explain: "The CONNECT goes before the tunnel's TLS; a proxy on TLS (curl -x https://) protects it."
```

```quiz
id: pa-satisfy
question: "With `satisfy any; allow 127.0.0.2; deny all;` and `auth_basic`, a client from 127.0.0.1 sends a CONNECT with no credentials. What does it get?"
options:
  - "403 from deny all"
  - text: "407: with satisfy any, nginx prefers the auth challenge over the access module's 403"
    correct: true
  - "200: one of the modules is enough"
  - "500"
explain: "The client is told how to sign in; from 127.0.0.2 it would need no password."
```

```quiz
id: pa-delay
question: "What does `auth_delay 2s;` do on a proxy since 1.31.0?"
options:
  - "Delays every tunnel by 2 seconds"
  - text: "Delays every 401 and 407 refusal by 2 seconds, against timing attacks and fast guessing"
    correct: true
  - "Closes idle tunnels after 2 seconds"
  - "Caches credentials for 2 seconds"
explain: "Successful requests are not delayed."
```

```quiz
id: pa-others
question: "Which of these mirror a percentage of the traffic with a setting of their own?"
options:
  - text: "Traefik's mirroring service, with `percent`"
    correct: true
  - text: "Envoy's `request_mirror_policies`, with `runtime_fraction`"
    correct: true
  - "nginx's `mirror`"
  - "Apache httpd's mod_proxy"
explain: "nginx mirrors all traffic; a share has to be decided in the mirror location."
```

```task
id: pa-courier
title: "A proxy for one user"
goal: |
  Write `/etc/nginx/conf.d/courier.conf` with a forward proxy on `127.0.0.1:3128` that tunnels CONNECT requests on port 443 only, resolving names with the lab DNS on `127.0.0.1:8053`, and only for the user `courier` with the password `parcel-7` (Basic authentication, any realm; keep the user file at `/etc/nginx/courier.htpasswd`). Reload. The setup started the lab DNS and an HTTPS server for `shop.example.test`.
hints:
  - "`htpasswd -nbB courier parcel-7 | sudo tee /etc/nginx/courier.htpasswd > /dev/null`"
  - "`auth_basic \"courier proxy\";` and `auth_basic_user_file /etc/nginx/courier.htpasswd;` in the server with `tunnel_pass;`."
setup: |
  nlab dns > /dev/null
  nlab cert shop.example.test > /dev/null
  sudo tee /etc/nginx/conf.d/shop-tls.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;

      location / {
          return 200 "the shop over TLS\n";
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: "Without credentials the proxy answers 407"
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_connect}' -x http://127.0.0.1:3128 https://shop.example.test/ 2>/dev/null
    expect: "407"
    within: 30
  - name: "courier gets through"
    run: |
      curl -sS -m 10 -U courier:parcel-7 -x http://127.0.0.1:3128 https://shop.example.test/ 2>&1
    expect: "the shop over TLS"
  - name: "A wrong password gets 407"
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_connect}' -U courier:guess -x http://127.0.0.1:3128 https://shop.example.test/ 2>/dev/null
    expect: "407"
  - name: "Port 8081 is refused even for courier"
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_connect}' -U courier:parcel-7 -x http://127.0.0.1:3128 https://shop.example.test:8081/ 2>/dev/null
    expect: "403"
solution: |
  htpasswd -nbB courier parcel-7 | sudo tee /etc/nginx/courier.htpasswd > /dev/null
  sudo tee /etc/nginx/conf.d/courier.conf > /dev/null <<'EOF'
  map $request_port $courier_port_ok {
      443     1;
      default 0;
  }

  server {
      listen 127.0.0.1:3128;
      resolver 127.0.0.1:8053 ipv6=off;

      if ($courier_port_ok = 0) {
          return 403;
      }

      auth_basic "courier proxy";
      auth_basic_user_file /etc/nginx/courier.htpasswd;

      tunnel_pass;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: pa-office
title: "The office machine needs no password"
goal: |
  The setup wrote the proxy of the last task to `/etc/nginx/conf.d/courier.conf`, with its user file. Rewrite it so that the office machine, `127.0.0.2`, uses the proxy without a password, everyone else still needs `courier`'s, and every refused attempt waits 1 second. Reload. `curl --interface 127.0.0.2` connects from the office machine.
hints:
  - "`satisfy any;` with `allow 127.0.0.2;` and `deny all;` beside the `auth_basic` lines."
  - "`auth_delay 1s;`"
setup: |
  nlab dns > /dev/null
  nlab cert shop.example.test > /dev/null
  sudo tee /etc/nginx/conf.d/shop-tls.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;

      location / {
          return 200 "the shop over TLS\n";
      }
  }
  EOF
  [ -s /etc/nginx/courier.htpasswd ] || htpasswd -nbB courier parcel-7 | sudo tee /etc/nginx/courier.htpasswd > /dev/null
  sudo tee /etc/nginx/conf.d/courier.conf > /dev/null <<'EOF'
  map $request_port $courier_port_ok {
      443     1;
      default 0;
  }

  server {
      listen 127.0.0.1:3128;
      resolver 127.0.0.1:8053 ipv6=off;

      if ($courier_port_ok = 0) {
          return 403;
      }

      auth_basic "courier proxy";
      auth_basic_user_file /etc/nginx/courier.htpasswd;

      tunnel_pass;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: "The office machine gets through without a password"
    run: |
      curl -sS -m 10 --interface 127.0.0.2 -x http://127.0.0.1:3128 https://shop.example.test/ 2>&1
    expect: "the shop over TLS"
    within: 30
  - name: "Anyone else without a password gets 407, after about a second"
    run: |
      t=$(curl -sS -m 10 -o /dev/null -w '%{http_connect} %{time_total}' -x http://127.0.0.1:3128 https://shop.example.test/ 2>/dev/null); echo "$t" | awk '{ print (($1 == 407 && $2 >= 0.9 && $2 < 3) ? "407, delayed" : "got " $0) }'
    expect: "407, delayed"
  - name: "courier still gets through from anywhere"
    run: |
      curl -sS -m 10 -U courier:parcel-7 -x http://127.0.0.1:3128 https://shop.example.test/ 2>&1
    expect: "the shop over TLS"
solution: |
  sudo tee /etc/nginx/conf.d/courier.conf > /dev/null <<'EOF'
  map $request_port $courier_port_ok {
      443     1;
      default 0;
  }

  server {
      listen 127.0.0.1:3128;
      resolver 127.0.0.1:8053 ipv6=off;

      if ($courier_port_ok = 0) {
          return 403;
      }

      satisfy any;
      allow 127.0.0.2;
      deny all;

      auth_basic "courier proxy";
      auth_basic_user_file /etc/nginx/courier.htpasswd;
      auth_delay 1s;

      tunnel_pass;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
