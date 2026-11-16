---
id: sessions-and-tickets
title: "Session resumption: cache and tickets"
summary: "A full handshake is the most expensive thing an HTTPS server does, and a client that comes back can skip most of it by resuming its session. Watch nginx's defaults resume TLS 1.3 sessions and lose them at a reload, keep sessions and rotating ticket keys in a shared cache, set their lifetime, turn tickets off, share keys across machines with ssl_session_ticket_key, and learn why all of it belongs in the default server."
minutes: 40
objectives:
  - "Explain session IDs and session tickets, and resume a session with `openssl s_client -sess_out` and `-sess_in`"
  - "Read `$ssl_session_reused` and predict what nginx's defaults do across a reload"
  - "Set `ssl_session_cache` (off, none, builtin, shared), `ssl_session_timeout` and `ssl_session_tickets`, and see the shared cache keep ticket keys across reloads"
  - "Share and rotate ticket keys between machines with `ssl_session_ticket_key`"
  - "Put session settings in the default server, and choose `ssl_buffer_size` for first-byte time or throughput"
sources:
  - title: "nginx: ngx_http_ssl_module"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "nginx: Configuring HTTPS servers (HTTPS server optimization)"
    url: https://nginx.org/en/docs/http/configuring_https_servers.html
  - title: "nginx: Server names (virtual server selection)"
    url: https://nginx.org/en/docs/http/server_names.html
  - title: "nginx: CHANGES (1.23.2 ticket key rotation, 1.27.5 session size, 1.31.7 CVE-2026-97629)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/event/ngx_event_openssl.c (session cache and ticket keys)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_openssl.c
  - title: "openssl-s_client(1), OpenSSL 3.5 (-sess_out, -sess_in, -no_ticket)"
    url: https://docs.openssl.org/3.5/man1/openssl-s_client/
resources:
  - title: "RFC 5077: TLS Session Resumption without Server-Side State"
    url: https://www.rfc-editor.org/rfc/rfc5077.html
    kind: spec
    note: "Session tickets as TLS 1.2 defined them; TLS 1.3 folded them into its pre-shared keys."
---

## Why resume

A full TLS handshake costs the server a signature with the certificate's key and a key exchange, and costs the client a round trip before the first request (two in TLS 1.2). The guide, [Configuring HTTPS servers](https://nginx.org/en/docs/http/configuring_https_servers.html), says "The most CPU-intensive operation is the SSL handshake" and names two ways to do fewer of them: "enabling keepalive connections to send several requests via one connection and ... reuse SSL session parameters to avoid SSL handshakes for parallel and subsequent connections". Keepalive is on in the stock `nginx.conf` (`keepalive_timeout 65;`). This lesson is the second way.

Resumption skips the certificate and the signature: client and server prove they share the secret of an earlier session. There are two ways to remember that secret:

- **A session ID**: the server keeps the session in a cache under an ID and gives the client the ID. Resuming needs the same cache, so several workers, or several machines, need to share it.
- **A session ticket** ([RFC 5077](https://www.rfc-editor.org/rfc/rfc5077.html)): the server encrypts the session with a key only it knows and gives the client the result to keep. The server stores nothing; resuming needs only the ticket key.

TLS 1.2 has both. TLS 1.3 always resumes through a ticket-like pre-shared key, which the server can make either way: stateless (the session inside the ticket) or stateful (an ID inside it).

## Two helper scripts

`openssl s_client` can save a session to a file and offer it again. Two short scripts keep the commands readable:

```sh runnable
cat > ~/lab/save.sh <<'EOF'
# sh ~/lab/save.sh NAME:PORT [s_client options]: a full handshake, one request, the session saved in ~/lab/sess.pem
h=${1%:*}; t=$1; shift
printf 'GET / HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n' "$h" | timeout 10 openssl s_client -connect "$t" -sess_out ~/lab/sess.pem -ign_eof -quiet "$@" 2>/dev/null | tail -n 1
EOF
cat > ~/lab/resume.sh <<'EOF'
# sh ~/lab/resume.sh NAME:PORT [s_client options]: offer the saved session and print whether it was resumed
t=$1; shift
timeout 10 openssl s_client -connect "$t" -sess_in ~/lab/sess.pem "$@" < /dev/null 2>/dev/null | grep -E '^(New|Reused),'
EOF
```

- **`-sess_out FILE`** writes the session to a file. In TLS 1.3 the server sends tickets after the handshake, so `save.sh` sends a request with `Connection: close` and **`-ign_eof`** keeps reading until nginx closes, by which time the tickets have arrived. **`-quiet`** prints only what the server sends, and **`tail -n 1`** keeps the response body's line.
- **`-sess_in FILE`** offers the saved session. The summary line says **`Reused`** if the server took it and **`New`** if it fell back to a full handshake.
- **`${1%:*}`** cuts `:PORT` off the first argument for the `Host` header; **`"$@"`** passes any further options to `s_client`.

A server that reports the resumption itself:

```console runnable
$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/sessions.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    default_type text/plain;
    return 200 "v1 $ssl_protocol reused=$ssl_session_reused\n";
}
EOF
```

`$ssl_session_reused` "returns `r` if an SSL session was reused, or `.` otherwise" (1.5.11).

## nginx's defaults

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v1' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/save.sh www.example.test:443; sh ~/lab/resume.sh www.example.test:443
v1 TLSv1.3 reused=.
Reused, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384

$ printf 'GET / HTTP/1.1\r\nHost: www.example.test\r\nConnection: close\r\n\r\n' | timeout 10 openssl s_client -connect www.example.test:443 -sess_in ~/lab/sess.pem -quiet 2>/dev/null | tail -n 1
v1 TLSv1.3 reused=r
```

- **The first connection** was a full handshake: `reused=.`.
- **The second** offered the saved ticket and was resumed, and nginx's variable says so from its side: `reused=r`.

With no session directive at all, resumption works. The defaults are `ssl_session_cache none;` and `ssl_session_tickets on;`: no cache, but tickets. nginx's source installs no ticket key of its own in this case, so OpenSSL makes a random key when nginx builds the TLS context. The master builds it before it starts the workers, so every worker has the same key and any of them can resume a ticket another issued.

The catch is a reload. A reload builds a new context, with a new random key:

```console runnable
$ sudo sed -i 's|"v1 |"v2 |' /etc/nginx/conf.d/sessions.conf; sudo nginx -s reload; i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v2' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/resume.sh www.example.test:443
New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
```

The ticket was encrypted with the old key, the new workers cannot read it, and the client gets a full handshake. With certificates renewed by reload, or a configuration tool that reloads often, every client pays again each time.

TLS 1.2 without tickets shows what `none` means:

```console runnable
$ sh ~/lab/save.sh www.example.test:443 -tls1_2 -no_ticket; sh ~/lab/resume.sh www.example.test:443 -tls1_2 -no_ticket
v2 TLSv1.2 reused=.
New, TLSv1.2, Cipher is ECDHE-ECDSA-AES256-GCM-SHA384
```

- **`-no_ticket`**: the client does not ask for a ticket, so only a session ID can resume it.
- **`New`**: with `none`, nginx "tells a client that sessions may be reused, but does not actually store session parameters in the cache". The ID points nowhere.

## The session cache: ssl_session_cache

| Syntax | Default | Context |
| --- | --- | --- |
| `ssl_session_cache off \| none \| [builtin[:size]] [shared:name:size];` | `ssl_session_cache none;` | `http`, `server` |

- **`off`**: "the use of a session cache is strictly prohibited: nginx explicitly tells a client that sessions may not be reused".
- **`none`**: the default, "gently disallowed", as above.
- **`builtin`**: OpenSSL's own cache, "used by one worker process only", sized in sessions, 20480 by default. A client that comes back to another worker misses, and the page warns it "can cause memory fragmentation".
- **`shared:name:size`**: "a cache shared between all worker processes", in shared memory, sized in bytes: "one megabyte can store about 4000 sessions". A cache with the same name can serve several servers. Since 1.23.2 it is also used "to automatically generate, store, and periodically rotate TLS session ticket keys" unless `ssl_session_ticket_key` sets them.

The page allows both at once, `builtin:1000 shared:SSL:10m`, but adds that "using only shared cache without the built-in cache should be more efficient". Since 1.27.5 a session of up to 8192 bytes fits in the shared cache (CHANGES).

```sh runnable
sudo tee /etc/nginx/conf.d/sessions.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    ssl_session_cache shared:SSL:10m;
    default_type text/plain;
    return 200 "v3 $ssl_protocol reused=$ssl_session_reused\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v3' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/save.sh www.example.test:443 -tls1_2 -no_ticket; sh ~/lab/resume.sh www.example.test:443 -tls1_2 -no_ticket
v3 TLSv1.2 reused=.
Reused, TLSv1.2, Cipher is ECDHE-ECDSA-AES256-GCM-SHA384
```

The session ID now finds its session in shared memory. Then TLS 1.3 across a reload:

```console runnable
$ sh ~/lab/save.sh www.example.test:443; sudo sed -i 's|"v3 |"v4 |' /etc/nginx/conf.d/sessions.conf; sudo nginx -s reload; i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v4' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/resume.sh www.example.test:443
v3 TLSv1.3 reused=.
Reused, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
```

The ticket survived the reload. nginx keeps a shared memory zone of the same name and size across a reload, and the ticket keys live in it. nginx's source keeps three keys there, the current one, the one before and the next, and moves them along as each expires, at intervals of the session timeout. A ticket made with the previous key still decrypts, and nginx sends the client a new one made with the current key; in TLS 1.3 it always sends a fresh ticket.

CHANGES for 1.31.7 lists a security fix in exactly this machinery, CVE-2026-97629: "when using TLS session ticket key rotation, one of the keys was left uninitialized, which might allow to forge a session". The lab runs 1.31.8; on a server of your own, a version before 1.31.7 is a reason to upgrade.

## How long a session lasts: ssl_session_timeout

| Syntax | Default | Context |
| --- | --- | --- |
| `ssl_session_timeout time;` | `ssl_session_timeout 5m;` | `http`, `server` |

"Specifies a time during which a client may reuse the session parameters." It is the lifetime of cached sessions and the lifetime nginx announces in its tickets:

```console runnable
$ sudo sed -i 's|^    ssl_session_cache .*|&\n    ssl_session_timeout 1h;|; s|"v4 |"v5 |' /etc/nginx/conf.d/sessions.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v5' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/save.sh www.example.test:443; openssl sess_id -in ~/lab/sess.pem -noout -text | grep -E 'Protocol  :|lifetime hint|Timeout'
    Protocol  : TLSv1.3
    Timeout   : 3600 (sec)
    TLS session ticket lifetime hint: 3600 (seconds)
```
<!-- capture: the lines openssl sess_id prints for a TLS 1.3 session in OpenSSL 3.5, and their order -->

- **`openssl sess_id -in FILE -noout -text`** prints a saved session: its protocol, its timeout and the ticket's lifetime hint, 3600 seconds, one hour. With the default it says 300, as [[http2-and-http3]] showed.

The guide's example uses `ssl_session_cache shared:SSL:10m;` with `ssl_session_timeout 10m;`. Longer timeouts mean more resumptions and a bigger cache; they also mean that a stolen ticket key decrypts more past traffic, since a resumed session's secret comes from the ticket.

## Tickets off: ssl_session_tickets

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_session_tickets on \| off;` | `ssl_session_tickets on;` | `http`, `server` | 1.5.9 |

"Enables or disables session resumption through TLS session tickets." With `off`, TLS 1.2 clients resume only by session ID, and TLS 1.3 tickets become stateful: the ticket holds an ID and the session lives in the cache. Without a cache, `off` means no resumption at all:

```console runnable
$ sudo sed -i 's|^    ssl_session_timeout .*|&\n    ssl_session_tickets off;|; s|"v5 |"v6 |' /etc/nginx/conf.d/sessions.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v6' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/save.sh www.example.test:443; sh ~/lab/resume.sh www.example.test:443
v6 TLSv1.3 reused=.
Reused, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
```
<!-- capture: that TLS 1.3 resumes through the shared cache with tickets off -->

Still `Reused`, now from shared memory: the server holds the state, and no ticket key exists to steal. Turning tickets off is the choice of operators who want forward secrecy for resumed sessions bounded by the cache's timeout, at the price of the cache's memory.

## Keys of your own: ssl_session_ticket_key

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_session_ticket_key file;` | none | `http`, `server` | 1.5.7 |

"The directive is necessary if the same key has to be shared between multiple servers": behind a load balancer, a client that resumes on another machine needs that machine to read its ticket. "If several keys are specified, only the first key is used to encrypt TLS session tickets. This allows configuring key rotation", with the page's example:

```nginx
ssl_session_ticket_key current.key;
ssl_session_ticket_key previous.key;
```

The file holds "80 or 48 bytes of random data", made with `openssl rand 80 > ticket.key`; 80 bytes give AES-256 (1.11.8), 48 give AES-128. Make two keys:

```console runnable
$ mkdir -p ~/lab/tickets; openssl rand 80 > ~/lab/tickets/a.key; openssl rand 80 > ~/lab/tickets/b.key; chmod 600 ~/lab/tickets/*.key; ls -l ~/lab/tickets
total 8
-rw------- 1 learner learner 80 Nov 16 10:00 a.key
-rw------- 1 learner learner 80 Nov 16 10:00 b.key
```

- **`openssl rand 80`** writes 80 random bytes. **`chmod 600`**: whoever reads the key can decrypt every ticket made with it, and the master reads it as root anyway.

Use `a.key` alone, with tickets back on:

```sh runnable
sudo tee /etc/nginx/conf.d/sessions.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 1h;
    ssl_session_ticket_key /home/learner/lab/tickets/a.key;
    default_type text/plain;
    return 200 "v7 $ssl_protocol reused=$ssl_session_reused\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v7' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/save.sh www.example.test:443
v7 TLSv1.3 reused=.
```

Rotate: `b.key` encrypts from now on, `a.key` stays to decrypt what is out there.

```console runnable
$ sudo sed -i 's|^    ssl_session_ticket_key .*|    ssl_session_ticket_key /home/learner/lab/tickets/b.key;\n&|; s|"v7 |"v8 |' /etc/nginx/conf.d/sessions.conf; grep ticket_key /etc/nginx/conf.d/sessions.conf; sudo nginx -t && sudo nginx -s reload
    ssl_session_ticket_key /home/learner/lab/tickets/b.key;
    ssl_session_ticket_key /home/learner/lab/tickets/a.key;
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v8' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/resume.sh www.example.test:443
Reused, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
```

The old ticket still works. Then retire `a.key`:

```console runnable
$ sudo sed -i '\|tickets/a.key|d; s|"v8 |"v9 |' /etc/nginx/conf.d/sessions.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v9' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/resume.sh www.example.test:443
New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
```

- **`sed '\|tickets/a.key|d'`** deletes the line that names `a.key`; `\|...|` lets the pattern contain slashes.
- **`New`**: nothing left can read a ticket made with `a.key`.

Key files are never rotated by nginx: with them, the shared cache's automatic rotation is off, and the schedule is yours. The usual one is a new key at the front every few hours, the oldest dropped after the session timeout, the same files on every machine at the same moment, from a secret store or a configuration tool. A key that never changes is a standing risk: whoever copies it can decrypt every recorded session that resumed with it.

## Settings from the default server

The four session directives each carry the same note: "If the directive is specified on the server level, the value from the default server can be used." The [virtual server selection](https://nginx.org/en/docs/http/server_names.html) section explains it: for `ssl_session_cache`, `ssl_session_tickets`, `ssl_session_timeout` "and, consequently, `ssl_early_data`", "SSL sessions are always resumed from the default server context, thus, the directives should be specified only for a default server". The same holds for `ssl_session_ticket_key`. Put them at `http` level, or in the default server of each address and port ([[servers-and-locations]]); a non-default server's own value has no effect.

## Record size: ssl_buffer_size

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_buffer_size size;` | `ssl_buffer_size 16k;` | `http`, `server` | 1.5.9 |

"Sets the size of the buffer used for sending data." nginx fills a buffer before it encrypts it into a TLS record, and a client can decrypt a record only once all of it has arrived. "By default, the buffer size is 16k, which corresponds to minimal overhead when sending big responses. To minimize Time To First Byte it may be beneficial to use smaller values", such as `ssl_buffer_size 4k;`. Big records suit downloads; small ones let a browser start on the first bytes of a page sooner, at a few percent more overhead. nginx's source copies the value to the connection when SNI picks a server, so unlike the session settings it can differ per server.

```mistakes
- **Relying on the defaults across reloads.** Without `ssl_session_cache shared:...`, a reload makes a new ticket key and every client does a full handshake.
- **Session settings in a non-default server.** Sessions are resumed in the default server's context; set them at `http` level or there.
- **A `builtin` cache with several workers.** Each worker has its own; a client that lands on another misses.
- **Ticket key files that never change.** Rotate them: a new first key, the old one second, then gone.
- **Different ticket keys on machines behind one balancer.** A client resuming on the other machine gets a full handshake.
- **Two `shared` caches with the same name and different sizes.** nginx refuses the configuration; one name, one size.
```

## Practice

```quiz
id: st-defaults
question: "With no session directives at all, how does a TLS 1.3 client resume a session with nginx?"
options:
  - "It cannot: the default is `ssl_session_cache none`"
  - text: "Through a ticket, encrypted with a random key OpenSSL made when the master built the TLS context"
    correct: true
  - "Through OpenSSL's built-in cache"
  - "Through a shared cache nginx creates by default"
explain: "Tickets are on by default; the key is shared by all workers because they are forked after it was made."
```

```quiz
id: st-reload
question: "Same defaults. nginx reloads. A client offers a ticket from before the reload. What happens?"
options:
  - "It is resumed"
  - text: "A full handshake: the new context has a new random ticket key"
    correct: true
  - "The handshake fails"
  - "nginx asks the old workers to decrypt it"
explain: "A shared cache keeps nginx's own rotating keys across reloads; ticket key files do too."
```

```quiz
id: st-size
question: "How many sessions does `ssl_session_cache shared:SSL:10m;` hold, about?"
options:
  - "10"
  - "10,000"
  - text: "40,000"
    correct: true
  - "20,480"
explain: "One megabyte holds about 4000 sessions; 20480 is the built-in cache's default count."
```

```quiz
id: st-none-off
question: "What is the difference between `ssl_session_cache none` and `ssl_session_cache off`?"
options:
  - text: "`none` tells clients sessions may be reused but stores nothing; `off` tells them they may not"
    correct: true
  - "`none` turns tickets off; `off` turns the cache off"
  - "There is none"
  - "`off` is the default"
explain: "The default is `none`."
```

```quiz
id: st-first-key
question: "A server has `ssl_session_ticket_key new.key;` then `ssl_session_ticket_key old.key;`. Which statement is true?"
options:
  - "Tickets are encrypted with both keys"
  - text: "New tickets are encrypted with new.key; tickets made with either key are accepted"
    correct: true
  - "Only tickets made with new.key are accepted"
  - "nginx rotates the two keys every ssl_session_timeout"
explain: "Only the first key encrypts. Files are never rotated by nginx."
```

```quiz
id: st-key-bytes
question: "Which file can `ssl_session_ticket_key` use?"
options:
  - "A PEM private key"
  - "Any text of 32 characters"
  - text: "80 random bytes (AES-256) or 48 random bytes (AES-128)"
    correct: true
  - "A passphrase file"
explain: "`openssl rand 80 > ticket.key`."
```

```quiz
id: st-default-server
question: "Port 443 has a default server with `ssl_session_timeout 5m` and a server `api` with `ssl_session_timeout 1h`. Which timeout applies to resuming api's sessions?"
options:
  - "1h"
  - text: "The default server's 5m: sessions are resumed in the default server's context"
    correct: true
  - "The shorter of the two, always"
  - "nginx refuses the configuration"
explain: "Session settings belong at `http` level or in the default server."
```

```quiz
id: st-buffer
question: "Why would a site lower `ssl_buffer_size` from 16k to 4k?"
options:
  - "To raise throughput for big downloads"
  - text: "So the browser can decrypt and use the first bytes of a page sooner"
    correct: true
  - "To make the session cache hold more sessions"
  - "To lower the number of handshakes"
explain: "A record is usable only once all of it arrives; smaller records cost a little overhead."
```

```task
id: st-cache-task
title: A shared cache and a two-hour lifetime
goal: |
  The setup made a certificate for `shop.example.test` in `/home/learner/lab/certs`. In `/etc/nginx/conf.d/shop-sessions.conf`, serve `shop.example.test` on port 8098 with TLS, answering `shop sessions`, with a session cache shared by all workers and a session lifetime of two hours, so that TLS 1.2 clients without tickets resume too and TLS 1.3 tickets announce 7200 seconds. Reload.
hints:
  - "`ssl_session_cache shared:NAME:SIZE;` and `ssl_session_timeout 2h;` in the server; it is the only server on 8098, so it is the default one."
  - "If you reuse the lesson's name `SSL`, use the same size, `10m`: one name, one size."
setup: |
  nlab cert shop.example.test > /dev/null
checks:
  - name: The server answers on 8098
    run: curl -sS -m 10 https://shop.example.test:8098/ 2>&1
    expect: "shop sessions"
    within: 30
  - name: A TLS 1.3 ticket announces two hours
    run: |
      d=$(mktemp -d); printf 'GET / HTTP/1.1\r\nHost: shop.example.test\r\nConnection: close\r\n\r\n' | timeout 10 openssl s_client -connect shop.example.test:8098 -sess_out $d/s.pem -ign_eof -quiet > /dev/null 2>&1; openssl sess_id -in $d/s.pem -noout -text 2>/dev/null | grep -o 'lifetime hint: [0-9]*'; rm -rf $d
    expect: "lifetime hint: 7200"
  - name: A TLS 1.2 client without tickets resumes by session ID
    run: |
      d=$(mktemp -d); timeout 10 openssl s_client -connect shop.example.test:8098 -tls1_2 -no_ticket -sess_out $d/s.pem < /dev/null > /dev/null 2>&1; timeout 10 openssl s_client -connect shop.example.test:8098 -tls1_2 -no_ticket -sess_in $d/s.pem < /dev/null 2>/dev/null | grep -o -E '^(New|Reused)'; rm -rf $d
    expect: "Reused"
  - name: The cache is shared
    run: grep -c -E '^\s*ssl_session_cache\s+shared:' /etc/nginx/conf.d/shop-sessions.conf
    expect: "1"
solution: |
  sudo tee /etc/nginx/conf.d/shop-sessions.conf > /dev/null <<'EOF'
  server {
      listen 8098 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
      ssl_session_cache shared:SHOP:5m;
      ssl_session_timeout 2h;
      default_type text/plain;
      return 200 "shop sessions\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: st-keys-task
title: Ticket keys ready for rotation
goal: |
  The setup made a certificate for `admin.example.test` in `/home/learner/lab/certs`. Make two ticket keys of 80 random bytes each, `/home/learner/lab/tkeys/current.key` and `/home/learner/lab/tkeys/previous.key`, readable only by their owner. In `/etc/nginx/conf.d/admin-tickets.conf`, serve `admin.example.test` on port 8099 with TLS, answering `admin tickets`, with both keys, `current.key` encrypting new tickets. Reload.
hints:
  - "`openssl rand 80 > FILE`, then `chmod 600`."
  - "Two `ssl_session_ticket_key` lines; the first one encrypts."
setup: |
  nlab cert admin.example.test > /dev/null
checks:
  - name: The server answers on 8099
    run: curl -sS -m 10 https://admin.example.test:8099/ 2>&1
    expect: "admin tickets"
    within: 30
  - name: Both keys are 80 bytes, mode 600
    run: stat -c '%s %a' /home/learner/lab/tkeys/current.key /home/learner/lab/tkeys/previous.key 2>&1
    expect: "80 600\n80 600"
  - name: current.key comes first
    run: grep -E '^\s*ssl_session_ticket_key\s' /etc/nginx/conf.d/admin-tickets.conf | grep -o -E '[a-z]+\.key'
    expect: "current.key\nprevious.key"
  - name: A TLS 1.3 session resumes
    run: |
      d=$(mktemp -d); printf 'GET / HTTP/1.1\r\nHost: admin.example.test\r\nConnection: close\r\n\r\n' | timeout 10 openssl s_client -connect admin.example.test:8099 -sess_out $d/s.pem -ign_eof -quiet > /dev/null 2>&1; timeout 10 openssl s_client -connect admin.example.test:8099 -sess_in $d/s.pem < /dev/null 2>/dev/null | grep -o -E '^(New|Reused)'; rm -rf $d
    expect: "Reused"
solution: |
  mkdir -p ~/lab/tkeys
  openssl rand 80 > ~/lab/tkeys/current.key
  openssl rand 80 > ~/lab/tkeys/previous.key
  chmod 600 ~/lab/tkeys/current.key ~/lab/tkeys/previous.key
  sudo tee /etc/nginx/conf.d/admin-tickets.conf > /dev/null <<'EOF'
  server {
      listen 8099 ssl;
      server_name admin.example.test;
      ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;
      ssl_session_ticket_key /home/learner/lab/tkeys/current.key;
      ssl_session_ticket_key /home/learner/lab/tkeys/previous.key;
      default_type text/plain;
      return 200 "admin tickets\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
