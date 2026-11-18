---
id: limits-logs-and-mail
title: "Limits, logs and the mail proxy"
summary: "Cap the connections each client may hold on a TCP service with the stream limit_conn, watch the extra one closed with status 503, and log only the sessions that failed with access_log if=. Place map, geo, split_clients, set and njs in stream. Then run nginx's mail proxy for real: a POP3 front on nginx, a small POP3 back end, and an nginx http server as the auth_http server that decides who may log in and where their mailbox lives. Read the auth_http request and response headers, carry the client's address in with the PROXY protocol, and see IMAP, SMTP, STARTTLS and XCLIENT as configuration. The lesson ends with how HAProxy, Envoy, Traefik, Caddy, Apache httpd and the cloud load balancers do layer 4."
minutes: 45
objectives:
  - "Limit the connections each client address may hold on a stream server with `limit_conn_zone` and `limit_conn`, and read the refused session in both logs"
  - "Write stream session logs with `log_format` and `access_log`, and keep only failed sessions with `if=`"
  - "Say which variable, scripting and routing tools stream has, and that it has no `if`, `rewrite` or `location`"
  - "Run nginx's mail proxy for POP3 with an `auth_http` server, and read the request it sends and the response headers it obeys"
  - "Configure IMAP and SMTP proxying, STARTTLS, XCLIENT and the PROXY protocol in the mail proxy"
  - "Compare nginx's stream and mail proxies with HAProxy, Envoy, Traefik, Caddy, Apache httpd and cloud layer 4 load balancers"
sources:
  - title: "nginx: Module ngx_stream_limit_conn_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_limit_conn_module.html
  - title: "nginx: Module ngx_stream_log_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_log_module.html
  - title: "nginx: Module ngx_stream_upstream_module (embedded variables)"
    url: https://nginx.org/en/docs/stream/ngx_stream_upstream_module.html
  - title: "nginx: Module ngx_stream_js_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_js_module.html
  - title: "nginx: Module ngx_stream_upstream_hc_module (NGINX Plus)"
    url: https://nginx.org/en/docs/stream/ngx_stream_upstream_hc_module.html
  - title: "nginx: Module ngx_mail_core_module"
    url: https://nginx.org/en/docs/mail/ngx_mail_core_module.html
  - title: "nginx: Module ngx_mail_auth_http_module"
    url: https://nginx.org/en/docs/mail/ngx_mail_auth_http_module.html
  - title: "nginx: Module ngx_mail_proxy_module"
    url: https://nginx.org/en/docs/mail/ngx_mail_proxy_module.html
  - title: "nginx: Module ngx_mail_realip_module"
    url: https://nginx.org/en/docs/mail/ngx_mail_realip_module.html
  - title: "nginx: Module ngx_mail_ssl_module"
    url: https://nginx.org/en/docs/mail/ngx_mail_ssl_module.html
  - title: "nginx: Module ngx_mail_imap_module"
    url: https://nginx.org/en/docs/mail/ngx_mail_imap_module.html
  - title: "nginx: Module ngx_mail_pop3_module"
    url: https://nginx.org/en/docs/mail/ngx_mail_pop3_module.html
  - title: "nginx: Module ngx_mail_smtp_module"
    url: https://nginx.org/en/docs/mail/ngx_mail_smtp_module.html
  - title: "nginx source: ngx_mail_auth_http_module.c (the request nginx builds, the headers it reads)"
    url: https://github.com/nginx/nginx/blob/master/src/mail/ngx_mail_auth_http_module.c
  - title: "nginx source: ngx_mail_proxy_module.c (how nginx logs in to the back end)"
    url: https://github.com/nginx/nginx/blob/master/src/mail/ngx_mail_proxy_module.c
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "HAProxy 3.2 Configuration Manual (mode, req.ssl_sni, send-proxy, accept-proxy)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy: TCP load balancing tutorial"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/protocol-support/tcp/
  - title: "Envoy docs source: TCP proxy filter"
    url: https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/listeners/network_filters/tcp_proxy_filter.rst
  - title: "Envoy docs source: UDP proxy filter"
    url: https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/listeners/udp_filters/udp_proxy.rst
  - title: "Envoy docs source: TLS Inspector listener filter"
    url: https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/listeners/listener_filters/tls_inspector.rst
  - title: "Envoy docs source: Proxy Protocol listener filter"
    url: https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/listeners/listener_filters/proxy_protocol.rst
  - title: "Traefik: TCP rules and priority (HostSNI)"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/tcp/routing/rules-and-priority/
  - title: "Traefik: TCP TLS (passthrough)"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/tcp/tls/
  - title: "Traefik: UDP routers"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/udp/routing/router/
  - title: "Traefik: TCP ServersTransport (proxyProtocol)"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/tcp/serverstransport/
  - title: "Traefik: EntryPoints (proxyProtocol, udp.timeout)"
    url: https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/
  - title: "caddy-l4 (Project Conncept), a layer 4 app for Caddy"
    url: https://github.com/mholt/caddy-l4
  - title: "caddy-l4: matchers"
    url: https://github.com/mholt/caddy-l4/blob/master/docs/matchers.md
  - title: "Apache httpd: mod_proxy"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy.html
  - title: "Apache httpd: mod_proxy_connect"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_connect.html
  - title: "Apache httpd: mod_remoteip (RemoteIPProxyProtocol)"
    url: https://httpd.apache.org/docs/2.4/mod/mod_remoteip.html
  - title: "AWS: What is a Network Load Balancer?"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/network/introduction.html
  - title: "Google Cloud: External passthrough Network Load Balancer overview"
    url: https://cloud.google.com/load-balancing/docs/network
  - title: "Google Cloud: External proxy Network Load Balancer overview"
    url: https://cloud.google.com/load-balancing/docs/tcp
  - title: "Cloudflare Spectrum"
    url: https://developers.cloudflare.com/spectrum/
  - title: "Cloudflare Spectrum: Enable Proxy protocol"
    url: https://developers.cloudflare.com/spectrum/how-to/enable-proxy-protocol/
---

## A connection limit for a TCP service

[[rate-and-connection-limits]] put `limit_conn` on HTTP requests and named the stream version. In stream there are no requests, so the [ngx_stream_limit_conn_module](https://nginx.org/en/docs/stream/ngx_stream_limit_conn_module.html) (1.9.3) counts sessions: a TCP connection from its accept to its close, or a UDP session. It is the per-address connection cap a database or game server behind nginx usually wants: one client that opens five hundred connections cannot take every slot.

Sessions need a log to be seen, so this lesson sets up both at once. Start one echo server and add the stream include:

```console runnable
$ nlab tcp 1
tcp1 on tcp://127.0.0.1:9101

$ grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
```

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    limit_conn_zone $binary_remote_addr zone=perclient:1m;

    map $status $stream_failed {
        ~^2     0;
        default 1;
    }

    log_format limits '$remote_addr $status $limit_conn_status $session_time "$upstream_addr"';
    access_log /var/log/nginx/stream-limits.log limits;
    access_log /var/log/nginx/stream-failed.log limits if=$stream_failed;

    server {
        listen     127.0.0.1:8092;
        limit_conn perclient 1;
        proxy_pass 127.0.0.1:9101;
    }
}
EOF
```

- **`limit_conn_zone $binary_remote_addr zone=perclient:1m;`** (in `stream` only) makes a shared memory zone of 1 megabyte named `perclient`, keyed by the client's address in binary form (4 bytes for IPv4). Every worker counts in the same zone. A session whose key is empty is not counted.
- **`limit_conn perclient 1;`** (in `stream` or `server`) allows one session per key at a time. "When this limit is exceeded, the server will close the connection." Several `limit_conn` lines may apply at once, for example a per-client one and a per-server one keyed by `$server_addr`.
- **`map $status $stream_failed`** is the stream module's own `map` ([[variables-and-maps]]): 0 for a status starting with 2, 1 for anything else.
- **`log_format limits '...'`** (in `stream` only) names a format. `$status` is the session's status, `$limit_conn_status` (1.17.6) is `PASSED`, `REJECTED` or `REJECTED_DRY_RUN`, `$session_time` is the session's length in seconds with milliseconds, and `$upstream_addr` is the back end, quoted so an empty one stays visible.
- **`access_log path format`** (in `stream` or `server`) writes one line per session when it ends. There can be several. **`if=$stream_failed`**: "A session will not be logged if the condition evaluates to "0" or an empty string", so the second file gets only the sessions that did not end with a 2xx status.

Stream had no access log at all before 1.11.4, when the [ngx_stream_log_module](https://nginx.org/en/docs/stream/ngx_stream_log_module.html) arrived; until then sessions were visible only in the error log. Its `access_log` also takes `buffer=`, `gzip` and `flush=` like http's, `log_format` takes `escape=default|json|none` (`json` since 1.11.8, `none` since 1.13.10), and `open_log_file_cache` keeps the descriptors of log paths that contain variables.

Reload and hold one connection open in the background:

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn 'sport = :8092' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done

$ (sleep 20 | nc -q 0 127.0.0.1 8092 > /dev/null &)

$ ss -Htn state established '( dport = :8092 )' | wc -l
1
```
<!-- capture: one established connection to 8092 -->

- **`(sleep 20 | nc -q 0 ... &)`** runs `nc` in the background, in a subshell so the shell prints no job number. Its input is `sleep 20`, which writes nothing and ends after 20 seconds; `-q 0` makes `nc` quit as soon as its input ends. So the connection stays open for 20 seconds.
- **`ss -Htn state established '( dport = :8092 )'`** lists established TCP connections to port 8092, one line each: the background `nc`'s.

Now a second connection from the same address, and one from another address:

```console runnable
$ printf 'second\n' | nc -q 1 -w 5 127.0.0.1 8092 2>/dev/null | wc -c
0

$ printf 'other address\n' | nc -s 127.0.0.2 -q 1 -w 5 127.0.0.1 8092
tcp1: other address

$ grep -o 'limiting connections.*' /var/log/nginx/error.log | tail -n 1
limiting connections by zone "perclient" while initializing session, client: 127.0.0.1, server: 127.0.0.1:8092
```
<!-- capture: 0 bytes for the second connection, the echo from 127.0.0.2, and the error line's wording -->

- The second connection from 127.0.0.1 got **0** bytes back. If nginx had proxied it, the echo server would have answered `tcp1: second`. The pre-access phase found the key's count at its limit and closed the connection; as with `deny`, a stream client gets no error message, only a closed connection.
- **`-s 127.0.0.2`** is a different key, with its own count of zero, so it went through.
- The error line is logged at `limit_conn_log_level`, `error` by default (`info`, `notice` and `warn` are the others). `while initializing session` is nginx's name for what it was doing: the phases before preread all run under it.

Wait for the background connection to end, then read both logs:

```console runnable
$ i=0; while ss -Htn state established '( dport = :8092 )' | grep -q . && [ $i -lt 50 ]; do i=$((i+1)); sleep 0.5; done; cat /var/log/nginx/stream-limits.log; echo ---; cat /var/log/nginx/stream-failed.log
127.0.0.1 503 REJECTED 0.000 "-"
127.0.0.2 200 PASSED 1.003 "127.0.0.1:9101"
127.0.0.1 200 PASSED 20.004 "127.0.0.1:9101"
---
127.0.0.1 503 REJECTED 0.000 "-"
```
<!-- capture: the three sessions in the order they ended, the session times near 1 and 20 seconds, and the failed log with the 503 line only -->

- Lines appear in the order sessions **end**, not start. The rejected session ended at once; the background one, which started first, ended last, after about 20 seconds.
- **`503 REJECTED`**: the stream status for a session refused by a limit is 503, borrowed from HTTP as in [the first lesson](how-stream-works), but nothing was sent to the client. `"-"` is how the log writes a variable with no value: no back end was chosen.
- The other two are `PASSED` with status 200. The one from 127.0.0.2 lasted about a second, the time `nc -q 1` waits after its input ends.
- The failed log holds only the 503 line: `$stream_failed` was 0 for the 200s.

Before enforcing a limit on a live service, set **`limit_conn_dry_run on;`** (1.17.6): nothing is refused, `$limit_conn_status` says `REJECTED_DRY_RUN` and the error line gains `, dry run,`, so the log shows who would have been closed. A limit counts sessions, not bandwidth or a rate: `proxy_upload_rate` and `proxy_download_rate` ([lesson 2](tcp-proxying-and-balancing)) cap bytes per second for each connection, and the two together give one client a bounded share.

What else is worth logging in stream:

| Variable | Value |
| --- | --- |
| `$protocol` | `TCP` or `UDP` |
| `$bytes_received`, `$bytes_sent` | Bytes from and to the client |
| `$upstream_addr` | The back end, or several separated by commas when nginx tried more than one |
| `$upstream_bytes_sent`, `$upstream_bytes_received` | Bytes to and from the back end |
| `$upstream_connect_time` | Time to connect to the back end, with TLS if `proxy_ssl` is on |
| `$upstream_first_byte_time` | Time to the back end's first byte |
| `$upstream_session_time` | Length of the back-end connection |
| `$ssl_preread_server_name`, `$ssl_protocol`, `$proxy_protocol_addr` | From the earlier lessons: the SNI, the TLS version, the PROXY header's client |

The upstream timing variables have been there since 1.11.4. `$upstream_last_addr` (1.29.3) is NGINX Plus only.

## Variables and scripts in stream

Stream has no `location`, `if`, `rewrite` or `error_page`: there is no request to match. Decisions are made with variables instead, and the directives that take one, `proxy_pass $var`, `pass $var` and `access_log ... if=$var`, act on them:

| Tool | Where it was taught | What it does in stream |
| --- | --- | --- |
| `map`, `geo`, `split_clients` | [[variables-and-maps]] | Values from the client address, the SNI, `$status` or any variable: a back end per name, a flag per network, a percentage split |
| `set` | [[variables-and-maps]] | A variable built per session, in `server` only (1.19.3) |
| `allow`, `deny` | [first lesson](how-stream-works) | The access phase |
| `js_access`, `js_preread`, `js_filter`, `js_set` | [[njs-scripting]] | JavaScript run in the access phase, in the preread phase, on the data as it flows, or to compute a variable |

The [ngx_stream_js_module](https://nginx.org/en/docs/stream/ngx_stream_js_module.html) is njs for stream, the lab's `ngx_stream_js_module.so`; `js_preread` is how open-source nginx reads a protocol it has no module for. NGINX Plus adds active health checks for stream (`health_check` with a `match` block that sends a string and expects one, [ngx_stream_upstream_hc_module](https://nginx.org/en/docs/stream/ngx_stream_upstream_hc_module.html)), the MQTT modules of [lesson 4](ssl-preread-and-sni-routing), and the key-value store and zone synchronisation across machines.

## The mail proxy

The mail proxy is the one part of nginx's layer 4 side that speaks the protocols it carries. A mail client connects to nginx with IMAP, POP3 or SMTP; nginx answers as a mail server and handles everything until the client logs in; then it asks an HTTP server, the **auth_http** server, whether the login is good and which back end holds this user's mailbox; then it connects to that back end, logs in there for the client, and from then on copies bytes both ways like a stream proxy. That lets one public address serve users whose mailboxes sit on many servers, and terminates TLS in one place.

What runs here, and what does not: the lab has no mail server, so this lesson writes a small POP3 back end in Python and runs a real POP3 session through nginx, with an nginx http server as the auth_http server. POP3 shows the whole flow. IMAP and SMTP work the same way but need real servers to talk to after the login; they appear below as configuration only, and nothing in this lesson sends mail.

### A POP3 back end

```sh runnable
mkdir -p ~/lab
tee ~/lab/pop3.py > /dev/null <<'EOF'
import socketserver

MSG = (b"From: lab@example.test\r\n"
       b"Subject: hello\r\n"
       b"\r\n"
       b"This came through nginx.\r\n")


class POP3(socketserver.StreamRequestHandler):
    def say(self, line):
        self.wfile.write(line.encode() + b"\r\n")

    def handle(self):
        print("connection from %s" % self.client_address[0], flush=True)
        self.say("+OK lab pop3 ready")
        user = "nobody"
        for raw in self.rfile:
            line = raw.decode(errors="replace").rstrip("\r\n")
            print("C: " + line, flush=True)
            cmd, _, arg = line.partition(" ")
            cmd = cmd.upper()
            if cmd == "USER":
                user = arg
                self.say("+OK")
            elif cmd == "PASS":
                self.say("+OK %s has 1 message" % user)
            elif cmd == "STAT":
                self.say("+OK 1 %d" % len(MSG))
            elif cmd == "LIST":
                self.say("+OK 1 message")
                self.say("1 %d" % len(MSG))
                self.say(".")
            elif cmd == "RETR":
                self.say("+OK %d octets" % len(MSG))
                self.wfile.write(MSG + b".\r\n")
            elif cmd == "QUIT":
                self.say("+OK bye")
                break
            else:
                self.say("-ERR unknown command")


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


Server(("127.0.0.1", 8099), POP3).serve_forever()
EOF
```

It greets, accepts any user and password, holds one message of 68 bytes, and prints every line it receives, so its log shows what nginx sent it. Start it in the background, its output in `~/lab/pop3.log`:

```console runnable
$ (setsid python3 ~/lab/pop3.py > ~/lab/pop3.log 2>&1 < /dev/null &); i=0; until ss -Hltn 'sport = :8099' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn 'sport = :8099' | wc -l
1
```

`setsid` starts it in a session of its own, so it keeps running when the terminal's shell moves on, and `< /dev/null` keeps it off the terminal.

### The auth_http server

nginx's mail proxy decides nothing itself about who may log in. It sends an HTTP request to the [auth_http](https://nginx.org/en/docs/mail/ngx_mail_auth_http_module.html) server and does what the response headers say. In production that server is a small application that checks a user database; here an nginx `server` in the http block plays it, with a `map` holding the one valid login:

```sh runnable
sudo tee /etc/nginx/conf.d/mailauth.conf > /dev/null <<'EOF'
map "$http_auth_user:$http_auth_pass" $mail_auth_status {
    "alice:lab-pass" OK;
    default          "Invalid login or password";
}

log_format mailauth '$remote_addr "$http_auth_method" "$http_auth_user" "$http_auth_protocol" '
                    'attempt=$http_auth_login_attempt client=$http_client_ip pp=$http_proxy_protocol_addr '
                    '-> "$mail_auth_status"';

server {
    listen     127.0.0.1:8098;
    access_log /var/log/nginx/mailauth.log mailauth;

    location = /auth {
        add_header Auth-Status $mail_auth_status;
        add_header Auth-Server 127.0.0.1;
        add_header Auth-Port   8099;
        return 204;
    }
}
EOF
```

- The request's headers arrive as `$http_auth_user`, `$http_auth_pass` and so on: nginx's mail proxy sends `Auth-User`, `Auth-Pass`, `Auth-Method`, `Auth-Protocol`, `Auth-Login-Attempt` and `Client-IP`.
- The **map** joins user and password and answers `OK` for `alice:lab-pass` only; anything else gets an error text.
- **`log_format mailauth`** records what the mail proxy asked, without the password.
- The **response** carries everything in headers: `Auth-Status` (`OK`, or the error text the client will see), and `Auth-Server` and `Auth-Port`, the back end to connect to. "The data in the response body is ignored", and nginx does not even look at the status code, so `return 204` (no body) is enough; `add_header` adds headers to a 204.

### The mail block

`mail`, like `stream`, belongs in the main context, so it gets a file of its own, included the same way:

```sh runnable
sudo tee /etc/nginx/mail.conf > /dev/null <<'EOF'
mail {
    server_name mail.example.test;
    auth_http   127.0.0.1:8098/auth;

    server {
        listen    127.0.0.1:8097;
        protocol  pop3;
        pop3_auth plain;
    }
}
EOF
grep -q '^include /etc/nginx/mail.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/mail.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
```

- [`mail { }`](https://nginx.org/en/docs/mail/ngx_mail_core_module.html#mail) holds mail `server` blocks, as `stream` holds stream servers. There can be one.
- **`server_name mail.example.test;`** (default: the machine's hostname) is used "in the initial POP3/SMTP server greeting; in the salt during the SASL CRAM-MD5 authentication; in the EHLO command when connecting to the SMTP backend, if the passing of the XCLIENT command is enabled". POP3's plain greeting has no name in it; with `apop` or `cram-md5` on, the greeting ends with a salt such as `<3519.1763372061@mail.example.test>`.
- **`auth_http 127.0.0.1:8098/auth;`** is the auth server's URL. It is plain HTTP: an `http://` prefix may be written and is dropped, and there is no HTTPS.
- **`listen 127.0.0.1:8097;`** works as in stream; the mail `listen` takes `ssl`, `proxy_protocol`, `backlog`, `rcvbuf`, `sndbuf`, `bind`, `ipv6only`, `multipath` and `so_keepalive`.
- **`protocol pop3;`** is needed on an unusual port. Without it, nginx picks the protocol from well-known ports: 143 and 993 for IMAP, 110 and 995 for POP3, 25, 587 and 465 for SMTP.
- **`pop3_auth plain;`** (the default) names the plain-text methods: USER/PASS, AUTH PLAIN and AUTH LOGIN. Those three always work; listing `plain` makes nginx also advertise AUTH PLAIN and AUTH LOGIN. `apop`, `cram-md5` and `external` are the others. APOP and CRAM-MD5 need the password stored unencrypted, because the auth server must compute the same digest. **`pop3_capabilities`** (default `TOP USER UIDL`) is the list nginx answers CAPA with before login; the SASL methods from `pop3_auth` and, depending on `starttls`, STLS are added to it, and it should name what the back ends support.

Reload, then log in as alice with `nc`, sending the whole conversation at once:

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn 'sport = :8097' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; printf 'USER alice\r\nPASS lab-pass\r\nLIST\r\nQUIT\r\n' | nc -q 5 -w 5 127.0.0.1 8097 | tr -d '\r'
+OK POP3 ready
+OK
+OK alice has 1 message
+OK 1 message
1 68
.
+OK bye
```
<!-- capture: the whole POP3 transcript; that nginx relays the pipelined LIST and QUIT after the login -->

- **`printf '...\r\n...'`**: POP3 lines end with CRLF. The client sends all four commands without waiting; nginx's mail proxy has supported pipelining in POP3 and IMAP since 1.21.0, and keeps what arrives after `PASS` until the back end is ready.
- **`+OK POP3 ready`** and the first **`+OK`** are **nginx's**: its greeting and its reply to `USER`. No back end is involved yet.
- At `PASS`, nginx asked the auth server, got `OK` with 127.0.0.1:8099, connected there, read that server's greeting, sent `USER alice` and `PASS lab-pass` itself, and passed the back end's answer to `PASS` on to the client: **`+OK alice has 1 message`** is the first line from the back end.
- From then on the session is proxied: **`LIST`** and **`QUIT`** reach the back end and its answers come back unchanged. `tr -d '\r'` removes the carriage returns for the screen.

Both sides kept a record:

```console runnable
$ cat ~/lab/pop3.log; tail -n 1 /var/log/nginx/mailauth.log
connection from 127.0.0.1
C: USER alice
C: PASS lab-pass
C: LIST
C: QUIT
127.0.0.1 "plain" "alice" "pop3" attempt=1 client=127.0.0.1 pp=- -> "OK"
```
<!-- capture: the back end's view, and the auth log line -->

- The back end never saw the client's greeting or the first `+OK` exchange; it saw nginx's own `USER` and `PASS`, then the client's commands. Its client is 127.0.0.1, nginx.
- The auth server saw `Auth-Method: plain` (POP3 USER/PASS counts as plain, as do AUTH PLAIN and AUTH LOGIN), the user, `Auth-Protocol: pop3`, the first attempt, and `Client-IP`. `pp=-`: no PROXY protocol header this time.

A wrong password:

```console runnable
$ printf 'USER alice\r\nPASS wrong\r\n' | nc -q 5 -w 5 127.0.0.1 8097 | tr -d '\r'; tail -n 1 /var/log/nginx/mailauth.log
+OK POP3 ready
+OK
-ERR Invalid login or password
127.0.0.1 "plain" "alice" "pop3" attempt=1 client=127.0.0.1 pp=- -> "Invalid login or password"
```
<!-- capture: the -ERR line with the auth server's text, and the connection closed after it -->

The auth server's `Auth-Status` text went to the client after `-ERR `, and nginx closed the connection because the response had no `Auth-Wait` header. No back end was contacted. The error log stays quiet: nginx logs `client login failed` at `info`, below the lab's `notice`.

### The auth_http contract

The request is always `GET` with HTTP/1.0, to the path in `auth_http`. Its headers:

| Header | Value |
| --- | --- |
| `Auth-Method` | `plain`, `apop`, `cram-md5`, `external` or `none` (SMTP without authentication) |
| `Auth-User`, `Auth-Pass` | The login and password, URL-escaped; for APOP and CRAM-MD5, `Auth-Pass` is the client's digest and `Auth-Salt` the challenge |
| `Auth-Protocol` | `imap`, `pop3` or `smtp` |
| `Auth-Login-Attempt` | 1, 2, 3 ... within one session |
| `Client-IP`, `Client-Host` | The client's address, and its name when `resolver` is set |
| `Auth-SMTP-Helo`, `Auth-SMTP-From`, `Auth-SMTP-To` | SMTP only: what the client said before authenticating |
| `Auth-SSL`, `Auth-SSL-Protocol`, `Auth-SSL-Cipher`, `Auth-SSL-Verify`, `Auth-SSL-Subject`, `Auth-SSL-Issuer`, `Auth-SSL-Serial`, `Auth-SSL-Fingerprint` | TLS clients: the connection and, with `ssl_verify_client`, the client certificate (`Auth-SSL-Protocol` and `-Cipher` since 1.21.2) |
| `Proxy-Protocol-Addr`, `Proxy-Protocol-Port`, `Proxy-Protocol-Server-Addr`, `Proxy-Protocol-Server-Port` | When the connection came with a PROXY header (1.19.8) |
| Any `auth_http_header` | Your own fixed headers |

The response headers nginx acts on:

| Header | Effect |
| --- | --- |
| `Auth-Status: OK` | Log in; anything else is an error text for the client |
| `Auth-Server`, `Auth-Port` | The back end, required with `OK`; the server must be an IP address, as nginx does not resolve it here |
| `Auth-User`, `Auth-Pass` | Replace the login and password nginx sends to the back end: a different internal name, or the plain password after an APOP or CRAM-MD5 login |
| `Auth-Wait: N` | With an error: wait N seconds and let the client try again on the same connection; without it the connection is closed |
| `Auth-Error-Code` | SMTP only: the reply code for the error, `535 5.7.0` if absent |

Because `Auth-Server` is chosen per user, the auth server can shard mailboxes: users a to m on one back end, n to z on another, one user moved without the client noticing. The docs add a limit to `Auth-Wait`: nginx keeps memory for every attempt until the session ends, so "the server must respond without the "Auth-Wait" header after 10-20 attempts", which it can tell from `Auth-Login-Attempt`. If an `OK` comes without a server or port, nginx logs `auth http server ... did not send server or port` and the client gets `-ERR internal server error`.

The other auth directives, in `mail` or `server`:

- **`auth_http_header X-Auth-Key "secret";`** adds a fixed header to every request, so the auth server can refuse requests that do not come from nginx. Anyone who can reach the auth server can otherwise ask it to check passwords.
- **`auth_http_timeout 60s;`** (the default) bounds the wait for the auth server.
- **`auth_http_pass_client_cert on;`** (1.7.11) sends a TLS client's whole certificate, URL-encoded, in `Auth-SSL-Cert`.

### The client's address through a PROXY header

A mail front behind a TCP load balancer sees the balancer's address, and so would the `Client-IP` it sends to the auth server, which often rate-limits failed logins by address. The mail proxy reads the PROXY protocol like stream does (both since 1.19.8): `listen ... proxy_protocol`, and [`set_real_ip_from`](https://nginx.org/en/docs/mail/ngx_mail_realip_module.html) to trust the senders. Put a stream server in front that sends a header from 127.0.0.2, and a second mail server that reads it:

```sh runnable
sudo sed -i '$d' /etc/nginx/stream.conf
sudo tee -a /etc/nginx/stream.conf > /dev/null <<'EOF'

    server {
        listen         127.0.0.1:8093;
        proxy_protocol on;
        proxy_bind     127.0.0.2;
        proxy_pass     127.0.0.1:8096;
    }
}
EOF
sudo tee /etc/nginx/mail.conf > /dev/null <<'EOF'
mail {
    server_name mail.example.test;
    auth_http   127.0.0.1:8098/auth;

    server {
        listen    127.0.0.1:8097;
        protocol  pop3;
        pop3_auth plain;
    }

    server {
        listen           127.0.0.1:8096 proxy_protocol;
        protocol         pop3;
        set_real_ip_from 127.0.0.2;
    }
}
EOF
```

`sed -i '$d'` removes the stream file's closing `}` so the new server lands inside the one `stream` block, as in [lesson 5](proxy-protocol-tls-and-pass). A client from 127.0.0.5 logs in through the stream front:

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn 'sport = :8096' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; printf 'USER alice\r\nPASS lab-pass\r\nQUIT\r\n' | nc -s 127.0.0.5 -q 5 -w 5 127.0.0.1 8093 | tr -d '\r'; tail -n 1 /var/log/nginx/mailauth.log
+OK POP3 ready
+OK
+OK alice has 1 message
+OK bye
127.0.0.1 "plain" "alice" "pop3" attempt=1 client=127.0.0.5 pp=127.0.0.5 -> "OK"
```
<!-- capture: client= and pp= both 127.0.0.5 in the auth log -->

- **`client=127.0.0.5`**: the mail proxy's client address became the one in the header, because the header came from 127.0.0.2, a trusted address. Without `set_real_ip_from`, `Client-IP` would say 127.0.0.2 and only `Proxy-Protocol-Addr` would carry 127.0.0.5.
- **`pp=127.0.0.5`**: the `Proxy-Protocol-Addr` header, sent whenever a PROXY header was read.

Toward the back end, the mail [`proxy_protocol`](https://nginx.org/en/docs/mail/ngx_mail_proxy_module.html#proxy_protocol) directive sends a header itself: `on` for version 1 (1.19.8), `v2` for version 2 (1.31.4). Turn it on only for back ends that read it; `pop3.py` does not, which is why its log still says 127.0.0.1.

### IMAP, SMTP and TLS (configuration only)

Nothing below is run: the lab has no IMAP server or mail transfer agent for nginx to hand logins to. This is what a front for both looks like, on the standard ports:

```nginx
mail {
    server_name      mail.example.test;
    auth_http        127.0.0.1:8098/auth;
    auth_http_header X-Auth-Key "change-me";

    ssl_certificate     /etc/nginx/certs/mail.example.test.crt;
    ssl_certificate_key /etc/nginx/certs/mail.example.test.key;

    imap_capabilities IMAP4rev1 UIDPLUS IDLE LITERAL+;
    smtp_capabilities "SIZE 10485760" ENHANCEDSTATUSCODES 8BITMIME;

    server {
        listen    993 ssl;
        protocol  imap;
        imap_auth plain login;
    }

    server {
        listen    587;
        protocol  smtp;
        starttls  only;
        smtp_auth plain login;
        xclient   on;
    }
}
```

- **`listen 993 ssl;`** is implicit TLS, IMAPS: the handshake comes first. The certificate directives are the [mail ssl module](https://nginx.org/en/docs/mail/ngx_mail_ssl_module.html)'s copies of http's, including `ssl_protocols`, `ssl_session_cache` and `ssl_verify_client`. The old `ssl on;` directive was made obsolete in 1.15.0 and removed in 1.25.1.
- **`starttls only;`** on 587: the session starts in plain text and the client must upgrade with STARTTLS (STLS in POP3) before it may log in. `on` allows the upgrade without requiring it, `off` (the default) does not offer it.
- **[`imap_auth`](https://nginx.org/en/docs/mail/ngx_mail_imap_module.html#imap_auth)** `plain` (LOGIN and AUTH=PLAIN), `login` (AUTH=LOGIN), `cram-md5`, `external`; default `plain`. As in POP3, the plain-text methods always work, and the list decides what is advertised.
- **`imap_capabilities`** (default `IMAP4 IMAP4rev1 UIDPLUS`) is the list nginx answers CAPABILITY with before login; the AUTH= methods and STARTTLS are added to it automatically. List what the back ends support, since the client keeps using these after nginx steps aside. `imap_client_buffer` (one memory page, 4k or 8k) sizes the buffer for IMAP commands.
- **[`smtp_auth`](https://nginx.org/en/docs/mail/ngx_mail_smtp_module.html#smtp_auth)** `plain login` by default, plus `cram-md5`, `external` and `none`. **`smtp_capabilities`** is the EHLO list, with the same automatic additions. `smtp_client_buffer` sizes the command buffer. **`smtp_greeting_delay 3s;`** (default 0) holds the greeting back and drops clients that talk before it, a cheap filter for spam software.
- **`xclient on;`** (the default) makes nginx open the back-end SMTP session with `EHLO` using `server_name`, then send `XCLIENT` with the client's address (`ADDR=`), its login (`LOGIN=`) and its name (`NAME=`, found with `resolver`, otherwise `[UNAVAILABLE]`), then the client's own EHLO or HELO, so the mail transfer agent logs and limits by the real client. The back end must support XCLIENT (Postfix does). **`proxy_smtp_auth on;`** (1.19.4) also logs in to the back end with AUTH; XCLIENT then leaves out its LOGIN parameter.
- `smtp_auth none` lets an SMTP client send without logging in, the inbound port 25 case: the auth server gets `Auth-Method: none` with the client's HELO, MAIL FROM and RCPT TO in `Auth-SMTP-*` headers and picks the relay.

The mail [core](https://nginx.org/en/docs/mail/ngx_mail_core_module.html) and [proxy](https://nginx.org/en/docs/mail/ngx_mail_proxy_module.html) modules' other settings, in `mail` or `server`:

| Directive | Default | Meaning |
| --- | --- | --- |
| `timeout` | `60s` | "used before proxying to the backend starts": the login conversation |
| `proxy_timeout` | `24h` | Between two reads or writes once proxied; long, for IMAP IDLE (stream's is `10m`) |
| `max_errors` | `5` | Protocol errors before nginx closes the connection (1.21.0) |
| `proxy_buffer` | `4k\|8k` | The proxying buffer, one memory page |
| `proxy_pass_error_message` | `off` | Pass on the back end's error after a good login; on for servers that report mailbox events that way |
| `resolver`, `resolver_timeout` | `off`, `30s` | Find the client's name for `Client-Host` and XCLIENT |

Leave `resolver` off unless the name is needed: in 1.29.7 nginx fixed CVE-2026-28753, where "an attacker might use PTR DNS records to inject data in auth_http requests, as well as in the XCLIENT command". The same release fixed CVE-2026-27651, a crash "if the CRAM-MD5 or APOP authentication methods were used and authentication retry was enabled", and 1.29.1 fixed CVE-2025-53859, worker memory disclosed to the auth server with `smtp_auth none`. The mail proxy is small and rarely used, so it gets less scrutiny than http; keep nginx current if you run it.

## How others do it

| Product | TCP | UDP | Route TLS by name without decrypting | PROXY protocol | Mail |
| --- | --- | --- | --- | --- | --- |
| nginx | `stream`, `proxy_pass` | `listen ... udp` | `ssl_preread` and a `map`, or `server_name` (1.25.5) | sends `proxy_protocol on\|v2`; reads `listen ... proxy_protocol`, TCP only | IMAP, POP3, SMTP with `auth_http` |
| HAProxy | `mode tcp` | no UDP proxy mode; `mode` is `tcp`, `http`, `log` or `spop` | `req.ssl_sni` after `tcp-request inspect-delay` | `send-proxy`, `send-proxy-v2` on servers; `accept-proxy` on binds | as plain TCP only |
| Envoy | `tcp_proxy` network filter | `udp_proxy` listener filter | `tls_inspector` and `server_names` in a filter chain match | `proxy_protocol` listener filter; an upstream transport socket sends it | no |
| Traefik | TCP routers | UDP routers | `HostSNI` with `tls.passthrough` | `proxyProtocol` on entry points and servers transports | no |
| Caddy | caddy-l4, a third-party app | caddy-l4 | caddy-l4's `tls` matcher | caddy-l4's `proxy_protocol` handler | no |
| Apache httpd | no; `mod_proxy_connect` tunnels CONNECT | no | no | `RemoteIPProxyProtocol` reads it (2.4.31) | no |
| Cloud | AWS NLB, Google's Network Load Balancers, Cloudflare Spectrum | the same | NLB TLS listeners and Google's proxy balancers terminate TLS; passthrough balancers never look inside | NLB can send v2; Google's proxy balancers send it; Spectrum v1, v2 and its own for UDP | as TCP |

**HAProxy** is where the PROXY protocol came from: HAProxy Technologies wrote and published it, and HAProxy sends it with `send-proxy` or `send-proxy-v2` (and `send-proxy-v2-ssl`, `send-proxy-v2-ssl-cn` to add TLS facts) on a `server` line and reads it with `accept-proxy` on a `bind` line, where, says the [configuration manual](https://docs.haproxy.org/3.2/configuration.html), "Versions 1 and 2 of the PROXY protocol are supported and correctly detected". `mode tcp` "will work in pure TCP mode ... It should be used for SSL, SSH, SMTP, ...". SNI routing waits for the ClientHello and reads it (HAProxy's [TCP tutorial](https://www.haproxy.com/documentation/haproxy-configuration-tutorials/protocol-support/tcp/) walks through `mode tcp` balancing):

```haproxy
frontend tls_in
    mode tcp
    bind :443
    tcp-request inspect-delay 5s
    tcp-request content accept if { req.ssl_hello_type 1 }
    use_backend bk_api if { req.ssl_sni -i api.example.test }
    default_backend bk_web
```

Its manual warns that `req.ssl_sni` "is not reliable enough to be used alone for allowing or denying access to certain hosts": it sees only the first ClientHello, and with Encrypted Client Hello only the outer, decoy name. The same is true of nginx's `$ssl_preread_server_name`. When you would pick it: a TCP balancer with health checks that speak the protocol (`option mysql-check`, `option redis-check`, `tcp-check` sequences) in open source, stick tables to count connections and rates per client, and the Runtime API (`set server` commands) to drain or disable servers without a reload.

**Envoy** builds a listener from filters. The [`tls_inspector`](https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/listeners/listener_filters/tls_inspector.rst) listener filter "allows detecting whether the transport appears to be TLS or plaintext, and if it is TLS, it detects the Server Name Indication and/or Application-Layer Protocol Negotiation", which select a filter chain by `server_names` and `application_protocols`; the chain's [`tcp_proxy`](https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/listeners/network_filters/tcp_proxy_filter.rst) network filter then proxies to a cluster. Its [`udp_proxy`](https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/listeners/udp_filters/udp_proxy.rst) indexes each session "by the 4-tuple consisting of source IP/port and local IP/port" until an idle timeout, like nginx's UDP sessions, and `use_per_packet_load_balancing` turns the stickiness off, like nginx's `proxy_requests 1`. Its [PROXY protocol listener filter](https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/listeners/listener_filters/proxy_protocol.rst) reads both versions; unlike nginx it can be told to accept connections without a header, "against the standard". When you would pick it: in a service mesh, or wherever a control plane pushes configuration over an API and you want the same metrics and tracing for TCP as for HTTP.

**Traefik** has TCP routers with [rules](https://doc.traefik.io/traefik/reference/routing-configuration/tcp/routing/rules-and-priority/): ``HostSNI(`api.example.test`)``, `HostSNIRegexp`, `ClientIP` and `ALPN`, and ``HostSNI(`*`)`` for routers that take non-TLS TCP. With [`tls.passthrough: true`](https://doc.traefik.io/traefik/reference/routing-configuration/tcp/tls/) the bytes are forwarded "as is, keeping all data encrypted". [UDP routers](https://doc.traefik.io/traefik/reference/routing-configuration/udp/routing/router/) have no rules at all, "there is no concept of a request URL path or Host SNI to match against"; sessions end after the entry point's `udp.timeout` (3 seconds by default). On an [entry point](https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/), `proxyProtocol.trustedIPs` reads PROXY headers, and such an entry point "can accept connections with or without PROXY protocol headers"; a [servers transport](https://doc.traefik.io/traefik/reference/routing-configuration/tcp/serverstransport/)'s `proxyProtocol` sends version 2 unless told 1. When you would pick it: containers, where routes come from labels on the services and change as they start and stop.

**Caddy** has no layer 4 proxy of its own. [caddy-l4](https://github.com/mholt/caddy-l4) ("Project Conncept", "an experimental layer 4 app for Caddy", "not an official repository" of the Caddy organisation, built into Caddy with `xcaddy`) adds one, with [matchers](https://github.com/mholt/caddy-l4/blob/master/docs/matchers.md) that recognise TLS (and its SNI and ALPN), HTTP, SSH, Postgres, OpenVPN, WireGuard, QUIC, DNS and more by the first bytes, so several protocols can share one port, and a `proxy_protocol` handler and `proxy` option for PROXY headers. When you would pick it: you already run Caddy, want its automatic certificates for TLS termination in front of a TCP service, and accept an add-on that "is still in development".

**Apache httpd**'s [`mod_proxy`](https://httpd.apache.org/docs/2.4/mod/mod_proxy.html) is built around HTTP: its protocol modules are AJP13, CONNECT, FastCGI, FTP, HTTP/0.9 to 1.1, HTTP/2, SCGI, uwsgi and WebSockets, with no generic TCP or UDP proxy and no mail proxy. [`mod_proxy_connect`](https://httpd.apache.org/docs/2.4/mod/mod_proxy_connect.html) tunnels any TCP after an HTTP `CONNECT` request, which is a forward proxy for clients that ask, not a front for a database. It reads PROXY headers with [`RemoteIPProxyProtocol On`](https://httpd.apache.org/docs/2.4/mod/mod_remoteip.html) (2.4.31). When you would pick it: for HTTP applications that need its modules; put HAProxy, nginx or a cloud balancer in front for raw TCP.

**Cloud load balancers.** An [AWS Network Load Balancer](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/introduction.html) "functions at the fourth layer of the Open Systems Interconnection (OSI) model", with target groups for TCP, UDP, TCP_UDP, TLS, QUIC and TCP_QUIC; it keeps the client's address for some target types, and can send PROXY protocol version 2 when the target group turns it on ([lesson 5](proxy-protocol-tls-and-pass)). Google Cloud has two kinds: [external passthrough Network Load Balancers](https://cloud.google.com/load-balancing/docs/network) "are not proxies", and backends see packets "with their source and destination IP addresses, protocol, and, if applicable, ports, unchanged", answering the client directly; [external proxy Network Load Balancers](https://cloud.google.com/load-balancing/docs/tcp) terminate TCP or SSL, and "You can preserve this information by enabling the PROXY protocol on the target proxy". [Cloudflare Spectrum](https://developers.cloudflare.com/spectrum/) carries "any TCP or UDP based application" through Cloudflare's network (custom TCP and UDP applications need an Enterprise plan) and [can send](https://developers.cloudflare.com/spectrum/how-to/enable-proxy-protocol/) PROXY protocol v1 for TCP, v2 for TCP and UDP, or its own Simple Proxy Protocol for UDP. nginx cannot read a PROXY header on UDP at all: `listen ... udp proxy_protocol` fails `nginx -t` with `"proxy_protocol" parameter is incompatible with "udp"`, so a UDP service behind them must read the header itself. When you would pick them: in front of everything, for an address that survives a lost machine and for DDoS absorption, with nginx's stream behind them doing what they do not: SNI routing, TLS termination with your own certificates, `limit_conn`, logs per session and the mail protocols.

```mistakes
- **Expecting a refused stream client to get an error message.** `limit_conn` and `deny` only close the connection; the reason is in the error log and the session log's status (503, 403).
- **Counting by address behind a balancer or a NAT.** Every client behind it shares one address and one count. Behind a balancer, take the real address from the PROXY protocol with `set_real_ip_from` first; behind a NAT, set the limit for the whole network.
- **A second `stream` or `mail` block.** Each may appear once; add servers inside the existing block.
- **Putting `mail` or `stream` in `conf.d`.** Those files are inside `http`; both blocks belong in the main context.
- **An auth_http server anyone can reach.** It checks passwords for whoever asks; bind it to a private address and require an `auth_http_header` secret.
- **`Auth-Server` as a host name.** nginx expects an IP address there; resolve names in the auth server.
- **`Auth-Wait` on every failure.** nginx keeps memory per attempt for the whole session; stop sending it after 10 to 20 attempts.
- **`listen ... proxy_protocol` on a mail port that clients reach directly.** Clients without a header are refused, as in stream.
```

## Practice

```quiz
id: ml-closed
question: "A stream server has `limit_conn perclient 1;`. A client already holds one session and opens a second. What does the second connection get?"
options:
  - text: "It is closed without any data, and the session is logged with status 503"
    correct: true
  - text: "A 503 response"
    why: "There is no HTTP in stream; 503 appears only in the log."
  - text: "It waits until the first session ends"
    why: "limit_conn never queues."
  - text: "It is proxied, and the limit applies only to new clients"
explain: "\"When this limit is exceeded, the server will close the connection.\" The error log says limiting connections by zone."
```

```quiz
id: ml-if
question: "`access_log /var/log/nginx/failed.log main if=$failed;` When is a session NOT written to it?"
options:
  - text: "When `$failed` is \"0\" or empty"
    correct: true
  - text: "When `$failed` is \"1\""
  - text: "When the session ended with status 200, always"
    why: "Only the condition decides; the map in the lesson made 2xx statuses 0."
  - text: "Stream access_log has no if= parameter"
explain: "\"A session will not be logged if the condition evaluates to \"0\" or an empty string.\""
```

```quiz
id: ml-order
question: "Three sessions start in the order A, B, C; A lasts 20 seconds, B and C one second each. In what order do their lines appear in the stream access log?"
options:
  - text: "B, C, A"
    correct: true
  - text: "A, B, C"
    why: "A line is written when a session ends."
  - text: "Only A appears until it ends"
  - text: "C, B, A"
explain: "Long sessions are logged at their end, with their whole $session_time."
```

```quiz
id: ml-auth-status
question: "The auth_http server answers `HTTP/1.1 500 Internal Server Error` with the header `Auth-Status: OK`, `Auth-Server: 192.0.2.30` and `Auth-Port: 110`. What does nginx do?"
options:
  - text: "Logs the user in to 192.0.2.30:110: nginx reads only the headers, not the status code"
    correct: true
  - text: "Sends the client -ERR internal server error"
  - text: "Retries the auth request"
  - text: "Closes the connection because the status is not 200"
explain: "The status line is only checked to start with HTTP/; everything else is in headers, and the body is ignored."
```

```quiz
id: ml-who-speaks
question: "In the POP3 transcript, which lines came from the back end?"
options:
  - text: "`+OK alice has 1 message` and everything after it"
    correct: true
  - text: "`+OK POP3 ready`"
    why: "That is nginx's own greeting; the back end's greeting goes to nginx only."
  - text: "The `+OK` after USER"
    why: "nginx answers USER itself; it sends USER to the back end later."
  - text: "None: nginx answers everything"
explain: "nginx logs in to the back end itself and passes on the back end's reply to PASS; then it proxies."
```

```quiz
id: ml-wait
question: "The auth server rejects a login and wants the client to be able to try again on the same connection. What must it add?"
options:
  - text: "`Auth-Wait: 3`, and stop sending it after 10 to 20 attempts"
    correct: true
  - text: "`Auth-Error-Code: 535`"
    why: "That is the SMTP reply code."
  - text: "`Auth-Status: RETRY`"
  - text: "Nothing; clients may always retry"
    why: "Without Auth-Wait nginx closes the connection after the error."
explain: "Auth-Login-Attempt tells the server how many attempts this session has made."
```

```quiz
id: ml-realip
question: "A mail server has `listen 143 proxy_protocol;` but no `set_real_ip_from`. A load balancer at 192.0.2.10 sends a header for client 198.51.100.7. What does the auth server see?"
options:
  - text: "`Client-IP: 192.0.2.10` and `Proxy-Protocol-Addr: 198.51.100.7`"
    correct: true
  - text: "`Client-IP: 198.51.100.7` only"
    why: "Only set_real_ip_from makes the header's address the client address."
  - text: "The connection is refused"
  - text: "`Client-IP: 198.51.100.7` and `Proxy-Protocol-Addr: 192.0.2.10`"
explain: "The Proxy-Protocol-* headers are sent whenever a header was read (1.19.8); trusting it is a separate decision."
```

```quiz
id: ml-starttls
question: "What does `starttls only;` do on a mail server?"
options:
  - text: "Clients must upgrade to TLS with STARTTLS (STLS in POP3) before they can log in"
    correct: true
  - text: "The port speaks TLS from the first byte"
    why: "That is listen ... ssl, implicit TLS."
  - text: "STARTTLS is offered but optional"
    why: "That is starttls on."
  - text: "Only the back-end connection uses TLS"
explain: "The mail proxy does not encrypt toward back ends."
```

```quiz
id: ml-others-udp
question: "Which of these can read a PROXY protocol header that arrives over UDP?"
options:
  - text: "nginx with `listen 53 udp proxy_protocol;`"
    why: "nginx -t: \"proxy_protocol\" parameter is incompatible with \"udp\"."
  - text: "Traefik's UDP routers by their rules"
    why: "UDP routers have no rules."
  - text: "The UDP service itself, written to parse it"
    correct: true
  - text: "Apache httpd's RemoteIPProxyProtocol"
    why: "httpd does not proxy UDP."
explain: "Cloudflare Spectrum can send v2 or its Simple Proxy Protocol over UDP; the receiver has to understand it."
```

```task
id: ml-limit
title: Two connections per client, and a log of the refusals
goal: |
  The setup starts the echo server tcp1 on 127.0.0.1:9101 and makes sure `nginx.conf` includes `/etc/nginx/stream.conf`. Write `/etc/nginx/stream.conf` with a stream server on 127.0.0.1:8094 that proxies to tcp1 and lets each client address hold at most **2** connections at once. Log the sessions the limit refused, and only those, to `/var/log/nginx/stream-rejected.log`, in a format that contains `$remote_addr` and `$limit_conn_status`. Reload.
setup: |
  nlab tcp 1 > /dev/null
  grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
  [ -f /etc/nginx/stream.conf ] || printf 'stream {\n}\n' | sudo tee /etc/nginx/stream.conf > /dev/null
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "`limit_conn_zone $binary_remote_addr zone=NAME:1m;` in `stream`, and `limit_conn NAME 2;` in the server."
  - "A `map $limit_conn_status $limit_rejected { REJECTED 1; default 0; }` and `access_log /var/log/nginx/stream-rejected.log FORMAT if=$limit_rejected;`."
  - "Test with `(sleep 10 | nc -q 0 127.0.0.1 8094 > /dev/null &)` twice, then `printf 'x\\n' | nc -q 1 -w 5 127.0.0.1 8094`."
checks:
  - name: one connection reaches tcp1 through 8094
    run: printf 'one\n' | nc -q 1 -w 5 127.0.0.1 8094 2>&1 | head -n 1
    expect: "tcp1: one"
    within: 30
  - name: with two connections held, a third from the same address is closed
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      d=$(mktemp -d)
      for n in 1 2; do ( (printf 'hold\n'; sleep 6) | nc -q 0 -s $ip -w 8 127.0.0.1 8094 > $d/$n 2>&1 & ) > /dev/null 2>&1; done
      i=0; until [ "$(cat $d/1 $d/2 | grep -c '^tcp1: hold')" -ge 2 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      r=$(printf 'third\n' | nc -q 1 -s $ip -w 5 127.0.0.1 8094 2>/dev/null)
      echo "held: $(cat $d/1 $d/2 | grep -c '^tcp1: hold'), third: ${r:-closed}"
      rm -rf $d
    expect: "held: 2, third: closed"
  - name: the rejected log holds refused sessions only
    run: |
      f=/var/log/nginx/stream-rejected.log
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      printf 'plain\n' | nc -q 1 -s $ip -w 5 127.0.0.1 8094 > /dev/null 2>&1
      d=$(mktemp -d)
      for n in 1 2; do ( (printf 'hold\n'; sleep 6) | nc -q 0 -s $ip -w 8 127.0.0.1 8094 > $d/$n 2>&1 & ) > /dev/null 2>&1; done
      i=0; until [ "$(cat $d/1 $d/2 | grep -c '^tcp1: hold')" -ge 2 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      printf 'third\n' | nc -q 1 -s $ip -w 5 127.0.0.1 8094 > /dev/null 2>&1
      i=0; until grep -wF "$ip" $f 2>/dev/null | grep -q REJECTED || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      rm -rf $d
      if [ -r $f ]; then a=$(grep -wF "$ip" $f | grep -c REJECTED); b=$(grep -wF "$ip" $f | grep -vc REJECTED); [ "$a" -ge 1 ] && a=yes; echo "rejected: $a, other lines: $b"; else echo "cannot read $f"; fi
    expect: "rejected: yes, other lines: 0"
solution: |
  sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
  stream {
      limit_conn_zone $binary_remote_addr zone=perclient:1m;

      map $limit_conn_status $limit_rejected {
          REJECTED 1;
          default  0;
      }

      log_format rejected '$remote_addr $limit_conn_status $session_time';

      server {
          listen     127.0.0.1:8094;
          limit_conn perclient 2;
          access_log /var/log/nginx/stream-rejected.log rejected if=$limit_rejected;
          proxy_pass 127.0.0.1:9101;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ml-pop3
title: A POP3 front with a shared secret
goal: |
  The setup writes the lesson's POP3 back end to `/home/learner/lab/pop3.py` and starts it on 127.0.0.1:8099, and puts an auth_http server on 127.0.0.1:8098 (`/etc/nginx/conf.d/mailauth.conf`). That server answers `OK` with 127.0.0.1:8099 for the user `alice` with the password `lab-pass`, but only when the request carries the header `X-Auth-Key: lab-shared-secret`; every other request gets `Invalid login or password`.

  Write `/etc/nginx/mail.conf` with a `mail` block whose one server is a POP3 server on 127.0.0.1:8097 that asks `127.0.0.1:8098/auth` and sends that header with every request. Make sure `nginx.conf` includes `/etc/nginx/mail.conf` outside the `http` block, and reload.
setup: |
  mkdir -p /home/learner/lab
  cat > /home/learner/lab/pop3.py <<'EOF'
  import socketserver

  MSG = (b"From: lab@example.test\r\n"
         b"Subject: hello\r\n"
         b"\r\n"
         b"This came through nginx.\r\n")


  class POP3(socketserver.StreamRequestHandler):
      def say(self, line):
          self.wfile.write(line.encode() + b"\r\n")

      def handle(self):
          print("connection from %s" % self.client_address[0], flush=True)
          self.say("+OK lab pop3 ready")
          user = "nobody"
          for raw in self.rfile:
              line = raw.decode(errors="replace").rstrip("\r\n")
              print("C: " + line, flush=True)
              cmd, _, arg = line.partition(" ")
              cmd = cmd.upper()
              if cmd == "USER":
                  user = arg
                  self.say("+OK")
              elif cmd == "PASS":
                  self.say("+OK %s has 1 message" % user)
              elif cmd == "STAT":
                  self.say("+OK 1 %d" % len(MSG))
              elif cmd == "LIST":
                  self.say("+OK 1 message")
                  self.say("1 %d" % len(MSG))
                  self.say(".")
              elif cmd == "RETR":
                  self.say("+OK %d octets" % len(MSG))
                  self.wfile.write(MSG + b".\r\n")
              elif cmd == "QUIT":
                  self.say("+OK bye")
                  break
              else:
                  self.say("-ERR unknown command")


  class Server(socketserver.ThreadingTCPServer):
      allow_reuse_address = True
      daemon_threads = True


  Server(("127.0.0.1", 8099), POP3).serve_forever()
  EOF
  ss -Hltn '( sport = :8099 )' | grep -q . || (setsid python3 /home/learner/lab/pop3.py > /home/learner/lab/pop3.log 2>&1 < /dev/null &)
  sudo tee /etc/nginx/conf.d/mailauth.conf > /dev/null <<'EOF'
  map "$http_x_auth_key:$http_auth_user:$http_auth_pass" $mail_auth_status {
      "lab-shared-secret:alice:lab-pass" OK;
      default "Invalid login or password";
  }

  log_format mailauth '$remote_addr "$http_auth_method" "$http_auth_user" "$http_auth_protocol" '
                      'attempt=$http_auth_login_attempt client=$http_client_ip pp=$http_proxy_protocol_addr '
                      '-> "$mail_auth_status"';

  server {
      listen     127.0.0.1:8098;
      access_log /var/log/nginx/mailauth.log mailauth;

      location = /auth {
          add_header Auth-Status $mail_auth_status;
          add_header Auth-Server 127.0.0.1;
          add_header Auth-Port   8099;
          return 204;
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
  i=0; until ss -Hltn '( sport = :8099 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
hints:
  - "`mail { auth_http 127.0.0.1:8098/auth; auth_http_header X-Auth-Key \"lab-shared-secret\"; server { listen 127.0.0.1:8097; protocol pop3; } }`"
  - "The include: `grep -q '^include /etc/nginx/mail.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/mail.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null`."
  - "Test with `printf 'USER alice\\r\\nPASS lab-pass\\r\\nLIST\\r\\nQUIT\\r\\n' | nc -q 5 -w 5 127.0.0.1 8097`."
checks:
  - name: alice logs in on 8097 and lists her mailbox
    run: printf 'USER alice\r\nPASS lab-pass\r\nLIST\r\nQUIT\r\n' | nc -q 5 -w 5 127.0.0.1 8097 2>&1 | tr -d '\r' | grep -m 1 -e '^1 ' -e '^-ERR' -e 'refused' || echo "no answer on 127.0.0.1:8097"
    expect: "1 68"
    within: 30
  - name: a wrong password is refused with the auth server's text
    run: printf 'USER alice\r\nPASS wrong\r\n' | nc -q 5 -w 5 127.0.0.1 8097 2>&1 | tr -d '\r' | tail -n 1
    expect: "-ERR Invalid login or password"
  - name: the greeting and the answer to QUIT come from nginx's mail proxy
    run: printf 'QUIT\r\n' | nc -q 5 -w 5 127.0.0.1 8097 2>&1 | tr -d '\r' | paste -sd ' ' -
    expect: "+OK POP3 ready +OK"
solution: |
  sudo tee /etc/nginx/mail.conf > /dev/null <<'EOF'
  mail {
      server_name      mail.example.test;
      auth_http        127.0.0.1:8098/auth;
      auth_http_header X-Auth-Key "lab-shared-secret";

      server {
          listen    127.0.0.1:8097;
          protocol  pop3;
          pop3_auth plain;
      }
  }
  EOF
  grep -q '^include /etc/nginx/mail.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/mail.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
  sudo nginx -t && sudo nginx -s reload
```
