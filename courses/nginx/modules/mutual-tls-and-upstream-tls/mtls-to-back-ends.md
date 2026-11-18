---
id: mtls-to-back-ends
title: "Mutual TLS to back ends"
summary: "Verifying the back end is half of it; the back end can ask nginx who it is. Run a private nginx that demands client certificates, give the system nginx its own with proxy_ssl_certificate and proxy_ssl_certificate_key, keep the key encrypted with proxy_ssl_password_file, choose a certificate per request with variables and proxy_ssl_certificate_cache, and make the back end authorise its caller, not only verify it. Then the traps: saved sessions and kept-alive connections that carry the wrong identity, files the workers cannot read, certificates that expire, and the NGINX Plus-only proxy_ssl_key_log."
minutes: 40
objectives:
  - "Run a private nginx as a back end that requires client certificates, and test it with curl"
  - "Present nginx's own certificate to a back end with `proxy_ssl_certificate` and `proxy_ssl_certificate_key`"
  - "Load an encrypted key with `proxy_ssl_password_file`"
  - "Choose the certificate per request with variables, cache the files with `proxy_ssl_certificate_cache`, and keep sessions and pooled connections from mixing identities"
  - "Make the back end authorise its caller by subject"
  - "Know `proxy_ssl_key_log` (NGINX Plus) and an open-source way to get TLS keys"
sources:
  - title: "nginx: proxy_ssl_certificate"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_certificate
  - title: "nginx: proxy_ssl_certificate_cache"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_certificate_cache
  - title: "nginx: proxy_ssl_password_file"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_password_file
  - title: "nginx: proxy_ssl_key_log"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_key_log
  - title: "nginx: the keepalive directive of the upstream module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive
  - title: "nginx: CHANGES (1.21.0 variables in proxy_ssl_certificate, 1.27.4 the certificate caches, 1.29.7 keepalive by default)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_http_upstream_keepalive_module.c (how a cached connection is matched)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_keepalive_module.c
  - title: "nginx source: ngx_http_upstream.c (loading the certificate per request, saving sessions)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
---

## A back end that asks who is calling

In [TLS to back ends](tls-to-back-ends), nginx checked the back end. Mutual TLS adds the other direction: the back end checks nginx. Anything that can reach the back end's port, another process on the machine, another tenant's container, an attacker inside the network, must then hold a certificate the back end trusts. This is the usual way services authenticate each other inside a network, and what a service mesh sets up between every pair of them.

The back end here is a private nginx, as in [[installing-and-running]], run by the learner on 127.0.0.1:8094. It needs a server certificate, and nginx needs a client certificate to show it:

```console runnable
$ nlab cert backend.test; nlab client-cert edge; nlab client-cert ada
/home/learner/lab/certs/backend.test.crt and backend.test.key for backend.test, signed by the lab CA /etc/nlab/ca/ca.crt
/home/learner/lab/certs/client-edge.crt and client-edge.key for CN=edge, signed by the lab CA /etc/nlab/ca/ca.crt
/home/learner/lab/certs/client-ada.crt and client-ada.key for CN=ada, signed by the lab CA /etc/nlab/ca/ca.crt
```

- **`edge`** is the name of nginx's own identity: the edge proxy, as the services behind it see it.

```sh runnable
mkdir -p ~/lab/inner/logs ~/lab/inner/temp
tee ~/lab/inner/nginx.conf > /dev/null <<'EOF'
# the inner service: a private nginx that wants client certificates
worker_processes  1;
pid        logs/nginx.pid;
error_log  logs/error.log info;

events {
    worker_connections  64;
}

http {
    access_log    logs/access.log;

    client_body_temp_path  temp/client_body;
    proxy_temp_path        temp/proxy;
    fastcgi_temp_path      temp/fastcgi;
    uwsgi_temp_path        temp/uwsgi;
    scgi_temp_path         temp/scgi;

    server {
        listen 127.0.0.1:8094 ssl;
        server_name backend.test;
        ssl_certificate     /home/learner/lab/certs/backend.test.crt;
        ssl_certificate_key /home/learner/lab/certs/backend.test.key;

        ssl_trusted_certificate /etc/nlab/ca/ca.crt;
        ssl_verify_client       on;

        default_type text/plain;
        return 200 "inner: $ssl_client_verify $ssl_client_s_dn\n";
    }
}
EOF
```

- **The first part** is the private-nginx skeleton from [[installing-and-running]]: a pid file, logs and temporary folders under the prefix, `~/lab/inner`. The error log is at `info`, so the client certificate failures show.
- **The server** is [the first lesson's](client-certificates): the lab CA, certificates required, and an answer that says who called.

```console runnable
$ nginx -p ~/lab/inner -c nginx.conf -e logs/error.log; i=0; until ss -Hltn '( sport = :8094 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn '( sport = :8094 )' | wc -l
1

$ curl -sS -m 10 --resolve backend.test:8094:127.0.0.1 https://backend.test:8094/ | grep title
<head><title>400 No required SSL certificate was sent</title></head>

$ curl -sS -m 10 --resolve backend.test:8094:127.0.0.1 --cert ~/lab/certs/client-edge.crt --key ~/lab/certs/client-edge.key https://backend.test:8094/
inner: SUCCESS CN=edge
```

- **`nginx -p ~/lab/inner -c nginx.conf -e logs/error.log`** starts it in the background, as the learner; the loop waits for the port.
- **`--resolve backend.test:8094:127.0.0.1`**: curl connects to 127.0.0.1 but uses the name `backend.test` for SNI and for checking the certificate, so no hosts entry is needed.
- Without a certificate, the 400 page; with `edge`'s, the answer.

## nginx as the client

First the system nginx verifies the back end, as in the last lesson, and presents nothing:

```sh runnable
sudo tee /etc/nginx/conf.d/edge.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;

    location / {
        proxy_pass https://127.0.0.1:8094;
        proxy_ssl_verify on;
        proxy_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
        proxy_ssl_name backend.test;
        proxy_ssl_server_name on;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q 'No required' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test/; curl -sS -m 10 http://api.example.test/ | grep title
400
<head><title>400 No required SSL certificate was sent</title></head>

$ grep 'no required' ~/lab/inner/logs/error.log | tail -n 1 | cut -d' ' -f3,6- | cut -d, -f1
[info] client sent no required SSL certificate while reading client request headers
```

- **400 with the inner's page**: nginx passed the back end's answer on, status and body, as it does any response. For nginx the request worked; it was the back end that said no.
- **The inner's log** has the reason, the same line as in the first lesson, with nginx as the client this time.

Two directives give nginx a certificate:

| Directive | Default | Since | Does |
| --- | --- | --- | --- |
| `proxy_ssl_certificate file;` | none | 1.7.8 | "Specifies a file with the certificate in the PEM format used for authentication to a proxied HTTPS server." Variables are allowed in the name since 1.21.0 |
| `proxy_ssl_certificate_key file;` | none | 1.7.8 | the key, in PEM; or `engine:name:id` from an OpenSSL engine (1.7.9), or `store:scheme:id` from an OpenSSL provider (1.29.0), such as a `pkcs11` URI for a key in a hardware module. Variables since 1.21.0 |

Both work in `http`, `server` and `location`.

```console runnable
$ sudo sed -i 's|proxy_ssl_server_name on;|proxy_ssl_server_name on;\n        proxy_ssl_certificate     /home/learner/lab/certs/client-edge.crt;\n        proxy_ssl_certificate_key /home/learner/lab/certs/client-edge.key;|' /etc/nginx/conf.d/edge.conf; grep proxy_ssl_certificate /etc/nginx/conf.d/edge.conf
        proxy_ssl_certificate     /home/learner/lab/certs/client-edge.crt;
        proxy_ssl_certificate_key /home/learner/lab/certs/client-edge.key;
```

- **`sed 's|A|A\nB\nC|'`**: GNU sed turns each `\n` in the replacement into a new line, so two lines go in after `proxy_ssl_server_name on;`.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q SUCCESS || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://api.example.test/
inner: SUCCESS CN=edge

$ tail -n 1 ~/lab/inner/logs/access.log | cut -d'"' -f2
GET / HTTP/1.1
```

- **`inner: SUCCESS CN=edge`**: the inner verified nginx's certificate.
- **`GET / HTTP/1.1`**: since 1.29.7 nginx speaks HTTP/1.1 to back ends by default ([[reverse-proxy-basics]]).

Who read the key? `client-edge.key` is the learner's, mode 600, and nginx's workers run as `nginx`. A file name without variables is read once, when the configuration is loaded, by the master process, which runs as root; the workers inherit what it loaded. Keep that in mind for the variables below.

The inner nginx has one server on its port. With several, there is a catch from [Who the client is](client-identity): nginx sends `Host: 127.0.0.1:8094`, the host of `proxy_pass`, while its SNI says `backend.test`, and a server that checks client certificates answers 421 when the two differ. `proxy_set_header Host backend.test;` makes them agree.

## An encrypted key

[[tls-in-nginx]] encrypted a server key and gave nginx `ssl_password_file`. The client key has the same twin, [`proxy_ssl_password_file`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_password_file) `file;` (1.7.8): "Specifies a file with passphrases for secret keys where each passphrase is specified on a separate line. Passphrases are tried in turn when loading the key."

```console runnable
$ printf 'edge-secret\n' > ~/lab/certs/edge.pass; chmod 600 ~/lab/certs/edge.pass; openssl pkey -in ~/lab/certs/client-edge.key -aes256 -passout file:/home/learner/lab/certs/edge.pass -out ~/lab/certs/client-edge.enc.key; head -n 1 ~/lab/certs/client-edge.enc.key
-----BEGIN ENCRYPTED PRIVATE KEY-----

$ sudo sed -i 's|client-edge.key;|client-edge.enc.key;\n        proxy_ssl_password_file /home/learner/lab/certs/edge.pass;|' /etc/nginx/conf.d/edge.conf; grep -E 'key|password' /etc/nginx/conf.d/edge.conf
        proxy_ssl_certificate_key /home/learner/lab/certs/client-edge.enc.key;
        proxy_ssl_password_file /home/learner/lab/certs/edge.pass;

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q SUCCESS || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://api.example.test/
inner: SUCCESS CN=edge
```

- **`-passout file:PATH`** takes the passphrase from the first line of the file, so it never appears on a command line.
- **The `sed`** points the key line at the encrypted file and adds the password file after it.

Without `proxy_ssl_password_file`, OpenSSL would ask for the passphrase at the terminal, `Enter PEM pass phrase:`, at every test and reload, so do not try it. What the encryption buys is limited: the passphrase sits on the same machine, and anyone who can read both files has the key. It helps when keys are copied around, in backups or images, without the passphrase file.

## A certificate per request

One nginx can speak for several callers: a different identity per site, per tenant, per route. With variables in the file names, nginx loads the certificate per request. A second identity:

```console runnable
$ nlab client-cert edge-admin
/home/learner/lab/certs/client-edge-admin.crt and client-edge-admin.key for CN=edge-admin, signed by the lab CA /etc/nlab/ca/ca.crt

$ sudo install -d -m 750 -g nginx /etc/nginx/edge; sudo install -m 640 -g nginx ~/lab/certs/client-edge.crt ~/lab/certs/client-edge.key ~/lab/certs/client-edge-admin.crt ~/lab/certs/client-edge-admin.key /etc/nginx/edge/; sudo find /etc/nginx/edge -type f -printf '%M %u %g %f\n' | LC_ALL=C sort -k4
-rw-r----- root nginx client-edge-admin.crt
-rw-r----- root nginx client-edge-admin.key
-rw-r----- root nginx client-edge.crt
-rw-r----- root nginx client-edge.key
```

- **Why copy them**: a file name with variables is resolved per request, and the worker that handles the request opens the file, as the user `nginx`. It cannot read the learner's 600 keys. The copies belong to root and the group `nginx`.
- **`install -d -m 750 -g nginx DIR`** makes the directory with that mode and group; **`install -m 640 -g nginx FILES... DIR/`** copies the files into it, readable by the group, writable only by root.
- **`find DIR -type f -printf '%M %u %g %f\n'`** prints each file's mode, owner, group and name; **`LC_ALL=C sort -k4`** sorts by name, byte by byte.

```sh runnable
sudo tee /etc/nginx/conf.d/edge.conf > /dev/null <<'EOF'
map $host $edge_id {
    admin.example.test  edge-admin;
    default             edge;
}

server {
    listen 80;
    server_name api.example.test admin.example.test;

    location / {
        proxy_pass https://127.0.0.1:8094;
        proxy_ssl_verify on;
        proxy_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
        proxy_ssl_name backend.test;
        proxy_ssl_server_name on;

        proxy_ssl_certificate       /etc/nginx/edge/client-$edge_id.crt;
        proxy_ssl_certificate_key   /etc/nginx/edge/client-$edge_id.key;
        proxy_ssl_certificate_cache max=16 inactive=60s valid=10m;
        proxy_ssl_session_reuse     off;
    }
}
EOF
```

- **`map $host $edge_id`**: `edge-admin` for `admin.example.test`, `edge` for anything else.
- **`client-$edge_id.crt`**: the file name built per request.
- **`proxy_ssl_certificate_cache max=16 inactive=60s valid=10m;`**: explained below.
- **`proxy_ssl_session_reuse off;`**: explained below too, and needed.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://admin.example.test/ 2>/dev/null | grep -q edge-admin || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for h in api admin api admin; do curl -sS -m 10 http://$h.example.test/; done
inner: SUCCESS CN=edge
inner: SUCCESS CN=edge-admin
inner: SUCCESS CN=edge
inner: SUCCESS CN=edge-admin
```

Each site presented its own identity. `nginx -t` said nothing about the files, because with variables there is nothing to check until a request names one: a missing or unreadable file shows up as a 500 for that request and a `cannot load certificate` line in the error log.

[`proxy_ssl_certificate_cache`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_certificate_cache) (1.27.4), in `http`, `server` and `location`, "Defines a cache that stores SSL certificates and secret keys specified with variables." Without it, the default `off`, every connection reads and parses the files again.

| Parameter | Default | Meaning |
| --- | --- | --- |
| `max=N` | required | "the maximum number of elements in the cache; on cache overflow the least recently used (LRU) elements are removed" |
| `inactive=time` | 10s | an entry not used for this long is removed |
| `valid=time` | 60s | how long an entry is used before the file is checked again: "Certificates that exceed this time will be reloaded or revalidated" |

So a renewed certificate dropped over the old file is picked up within `valid`, with no reload. A certificate named without variables is read only at start and reload.

### Sessions and pooled connections keep the old identity

Two things outlive a connection, and neither knows which certificate made it.

- **Saved sessions.** With `proxy_ssl_session_reuse on`, the default, nginx keeps a session per back end server and resumes it on the next connection. A resumed session skips the certificates: the back end sees the identity of the handshake that created the session. nginx's source chooses the session by server, not by certificate, so a request for `admin.example.test` could resume a session `edge` made. With per-request certificates, turn reuse off, as above.
- **Kept-alive connections.** This `proxy_pass` names an address, which gets no keepalive pool. An `upstream` group has one by default since 1.29.7, `keepalive 32 local`, and the source picks an idle connection by the server's address, and with `local` by location, never by certificate. A connection opened as `edge-admin` can carry the next request for `api`. With per-request certificates through a group, set `keepalive 0;` in it, or give each identity its own group and location.

## Verified is not authorised, again

The inner trusts the lab CA, and the lab CA signs for everyone:

```console runnable
$ curl -sS -m 10 --resolve backend.test:8094:127.0.0.1 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://backend.test:8094/
inner: SUCCESS CN=ada
```

ada, a person, reached the service directly, bypassing nginx and everything nginx checks for her. The back end must decide which callers it accepts, with a `map` like the one in [Who the client is](client-identity):

```sh runnable
tee ~/lab/inner/nginx.conf > /dev/null <<'EOF'
# the inner service: a private nginx that wants client certificates
worker_processes  1;
pid        logs/nginx.pid;
error_log  logs/error.log info;

events {
    worker_connections  64;
}

http {
    access_log    logs/access.log;

    client_body_temp_path  temp/client_body;
    proxy_temp_path        temp/proxy;
    fastcgi_temp_path      temp/fastcgi;
    uwsgi_temp_path        temp/uwsgi;
    scgi_temp_path         temp/scgi;

    map "$ssl_client_verify $ssl_client_s_dn" $caller {
        "SUCCESS CN=edge"        edge;
        "SUCCESS CN=edge-admin"  edge-admin;
        default                  "";
    }

    server {
        listen 127.0.0.1:8094 ssl;
        server_name backend.test;
        ssl_certificate     /home/learner/lab/certs/backend.test.crt;
        ssl_certificate_key /home/learner/lab/certs/backend.test.key;

        ssl_trusted_certificate /etc/nlab/ca/ca.crt;
        ssl_verify_client       on;

        default_type text/plain;

        if ($caller = "") {
            return 403 "inner: $ssl_client_s_dn may not call this service\n";
        }
        return 200 "inner: $ssl_client_verify $ssl_client_s_dn\n";
    }
}
EOF
```

```console runnable
$ nginx -p ~/lab/inner -c nginx.conf -e logs/error.log -t && nginx -p ~/lab/inner -c nginx.conf -e logs/error.log -s reload
nginx: the configuration file /home/learner/lab/inner/nginx.conf syntax is ok
nginx: configuration file /home/learner/lab/inner/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --resolve backend.test:8094:127.0.0.1 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://backend.test:8094/ 2>/dev/null | grep -q 'may not' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --resolve backend.test:8094:127.0.0.1 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://backend.test:8094/; curl -sS -m 10 http://api.example.test/
inner: CN=ada may not call this service
inner: SUCCESS CN=edge
```

- **`-t` and `-s reload` with the same `-p`, `-c` and `-e`**: test and reload the private nginx; without `-c`, nginx would read and signal the system's.
- **ada** is verified and refused; **nginx** is let in.

A cleaner design keeps the identities apart at the source: a separate CA for machines, trusted by the services, while people's certificates come from another. Large setups name services in the certificate's subject alternative names, `spiffe://example.test/edge` in the SPIFFE scheme service meshes use, and check those; nginx has no variable for a client certificate's SANs, so its back ends match the subject.

## Seeing inside: proxy_ssl_key_log

To read TLS traffic in Wireshark, the capture tool needs the session keys. [`proxy_ssl_key_log`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_key_log) `path;` (1.27.2) "Enables logging of proxied HTTPS server connection SSL keys and specifies the path to the key log file. Keys are logged in the SSLKEYLOGFILE format compatible with Wireshark." It is part of NGINX Plus only, like its twins `grpc_ssl_key_log`, `uwsgi_ssl_key_log` and the stream `proxy_ssl_key_log`; the open-source nginx on the node rejects it as an unknown directive.

Open-source tools can write the same file. To see what the inner service is sent, talk to it with `openssl s_client` and its `-keylogfile`:

```console runnable
$ timeout 10 openssl s_client -connect 127.0.0.1:8094 -servername backend.test -keylogfile ~/lab/inner/keys.log < /dev/null > /dev/null 2>&1; cut -d' ' -f1 ~/lab/inner/keys.log | sort -u
CLIENT_HANDSHAKE_TRAFFIC_SECRET
CLIENT_TRAFFIC_SECRET_0
EXPORTER_SECRET
SERVER_HANDSHAKE_TRAFFIC_SECRET
SERVER_TRAFFIC_SECRET_0
```
<!-- capture: the labels OpenSSL 3.5 writes for a TLS 1.3 handshake -->

- **`-keylogfile FILE`** appends a line per secret: a label, the handshake's random value and the secret, the five TLS 1.3 secrets here. With the file, Wireshark decrypts a capture of that connection. Treat it like a key: anyone with it reads the traffic.

## Keeping it running

nginx's own client certificate expires like any other, and the back ends start refusing nginx the moment it does, with 400s that look like the back end's fault. Watch it:

```console runnable
$ openssl x509 -in ~/lab/certs/client-edge.crt -noout -checkend $((30*86400))
Certificate will not expire
```

- **`-checkend SECONDS`**: does the certificate expire within that many seconds, 30 days here? It prints the answer and exits 1 if it does, so a monitoring check or a cron job can act on it.

Renew, put the new files in place, and reload; with variables and a cache, wait out `valid`.

The stream proxy has the same directives for TCP back ends, `proxy_ssl_certificate`, `proxy_ssl_certificate_key`, `proxy_ssl_password_file` and `proxy_ssl_certificate_cache` with `proxy_ssl on;`, and the gRPC and uwsgi modules have theirs, `grpc_ssl_certificate` and `uwsgi_ssl_certificate` and the rest ([TLS to back ends](tls-to-back-ends)).

The lab's changes can go; the inner service stays for the practice:

```console runnable
$ sudo rm /etc/nginx/conf.d/edge.conf; sudo rm -r /etc/nginx/edge; sudo nginx -s reload
```

```mistakes
- **Trusting the back end's network instead of its certificates.** Mutual TLS makes every caller prove who it is.
- **Reading a 400 from the back end as nginx's.** nginx passes the back end's answer on; the back end's log says why.
- **Variables in the certificate name, files only root can read.** The worker opens them, as `nginx`; every request is a 500.
- **Trusting `nginx -t` with variables.** The files are opened per request, not at the test.
- **Per-request certificates with session reuse on, or through a keepalive pool.** A resumed session or a pooled connection keeps the identity it was made with.
- **A back end that verifies but does not authorise.** Every certificate the CA signed gets in, people's too.
- **Forgetting nginx's own certificate expires.** Check it with `openssl x509 -checkend`.
```

## Practice

```quiz
id: mb-cert
question: "Which pair of directives makes nginx present a client certificate to an HTTPS back end?"
options:
  - "ssl_certificate and ssl_certificate_key in the location"
  - text: "proxy_ssl_certificate and proxy_ssl_certificate_key"
    correct: true
  - "proxy_ssl_trusted_certificate and proxy_ssl_verify"
  - "ssl_client_certificate and ssl_verify_client"
explain: "ssl_ directives are nginx's side as a server; proxy_ssl_ ones are its side as a client."
```

```quiz
id: mb-400
question: "Through nginx, a request gets `400 No required SSL certificate was sent`, and nginx's own error log has nothing. What happened?"
options:
  - "nginx refused the client's certificate"
  - text: "The back end asked nginx for a certificate, nginx had none, and nginx passed the back end's 400 on"
    correct: true
  - "The back end's certificate failed verification"
  - "proxy_ssl_server_name is off"
explain: "A failed back end verification would be a 502 with an upstream SSL line in nginx's log."
```

```quiz
id: mb-who-reads
question: "`proxy_ssl_certificate_key /home/learner/lab/certs/client-$id.key;` with the key at mode 600, owned by the learner. What happens?"
options:
  - "nginx -t fails"
  - text: "nginx -t passes, and requests get 500: the worker, running as nginx, cannot open the file"
    correct: true
  - "It works: the master reads it as root"
  - "nginx sends no certificate"
explain: "With variables the file is opened per request by the worker; without them the master reads it at load time."
```

```quiz
id: mb-cache
question: "`proxy_ssl_certificate_cache max=16 inactive=60s valid=10m;`. A renewed certificate is copied over the old file. When does nginx use it?"
options:
  - "Only after a reload"
  - text: "Within ten minutes, when the cached entry stops being valid and the file is checked again"
    correct: true
  - "Immediately"
  - "After 60 seconds without requests, and never otherwise"
explain: "A name without variables is read only at start and reload."
```

```quiz
id: mb-reuse
question: "Why turn off `proxy_ssl_session_reuse` when the client certificate comes from a variable?"
options:
  - "Variables do not work with session reuse; nginx -t refuses"
  - text: "nginx keeps sessions per back end server, and a resumed session carries the identity of the handshake that made it"
    correct: true
  - "Session reuse is slower with client certificates"
  - "The back end would see no certificate at all"
explain: "Kept-alive connections in an upstream group have the same problem: keepalive 0, or a group per identity."
```

```quiz
id: mb-keylog
question: "Which is true of `proxy_ssl_key_log`?"
options:
  - "It is on by default in debug builds"
  - text: "It writes the session keys of connections to back ends in SSLKEYLOGFILE format, and is NGINX Plus only"
    correct: true
  - "It logs client certificates to the error log"
  - "It works in open-source nginx since 1.27.2"
explain: "Open-source tools such as openssl s_client -keylogfile write the same format."
```

```task
id: mb-present-cert
title: Present nginx's certificate to the payments service
goal: |
  The setup runs a payments service: a private nginx on 127.0.0.1:8094, from `~/lab/inner`, with the certificate for `backend.test`. It answers `inner: SUCCESS CN=...` to callers with a lab-CA certificate whose subject is `CN=edge`, and 400 to callers without one.

  `/etc/nginx/conf.d/shop.conf` serves `http://shop.example.test/` and passes it to the service, verifying the service's certificate, but presents no certificate of its own, so every request gets 400.

  Make nginx present the client certificate `~/lab/certs/client-edge.crt` with its key, and reload.
setup: |
  nlab cert backend.test > /dev/null
  nlab client-cert edge > /dev/null
  mkdir -p /home/learner/lab/inner/logs /home/learner/lab/inner/temp
  tee /home/learner/lab/inner/nginx.conf > /dev/null <<'EOF'
  worker_processes  1;
  pid        logs/nginx.pid;
  error_log  logs/error.log info;
  events {
      worker_connections  64;
  }
  http {
      access_log    logs/access.log;
      client_body_temp_path  temp/client_body;
      proxy_temp_path        temp/proxy;
      fastcgi_temp_path      temp/fastcgi;
      uwsgi_temp_path        temp/uwsgi;
      scgi_temp_path         temp/scgi;
      map "$ssl_client_verify $ssl_client_s_dn" $caller {
          "SUCCESS CN=edge"  edge;
          default            "";
      }
      server {
          listen 127.0.0.1:8094 ssl;
          server_name backend.test;
          ssl_certificate     /home/learner/lab/certs/backend.test.crt;
          ssl_certificate_key /home/learner/lab/certs/backend.test.key;
          ssl_trusted_certificate /etc/nlab/ca/ca.crt;
          ssl_verify_client       on;
          default_type text/plain;
          if ($caller = "") {
              return 403 "inner: $ssl_client_s_dn may not call this service\n";
          }
          return 200 "inner: $ssl_client_verify $ssl_client_s_dn\n";
      }
  }
  EOF
  p=/home/learner/lab/inner/logs/nginx.pid
  if [ -s $p ] && kill -0 "$(cat $p)" 2>/dev/null; then nginx -p /home/learner/lab/inner -c nginx.conf -e logs/error.log -s reload; else nginx -p /home/learner/lab/inner -c nginx.conf -e logs/error.log; fi
  i=0; until ss -Hltn '( sport = :8094 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  sudo rm -f /etc/nginx/conf.d/payments.conf /etc/nginx/conf.d/edge.conf
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass https://127.0.0.1:8094;
          proxy_ssl_verify on;
          proxy_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
          proxy_ssl_name backend.test;
          proxy_ssl_server_name on;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`grep 'no required' ~/lab/inner/logs/error.log | tail -n 1` shows what the service saw."
  - "`proxy_ssl_certificate /home/learner/lab/certs/client-edge.crt;` and `proxy_ssl_certificate_key /home/learner/lab/certs/client-edge.key;` in the location."
  - "Without variables, the master reads the files as root when the configuration loads, so the learner's key is fine where it is."
checks:
  - name: the service accepts nginx as CN=edge
    run: curl -sS -m 10 http://shop.example.test/ 2>&1
    expect: "inner: SUCCESS CN=edge"
    within: 30
  - name: nginx still verifies the service
    run: |
      sudo nginx -T 2>/dev/null | grep -E '^[[:space:]]*proxy_ssl_(verify|trusted_certificate)[[:space:]]' | sed 's/^[[:space:]]*//; s/[[:space:]]\{1,\}/ /g' | sort -u
    expect: |
      proxy_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
      proxy_ssl_verify on;
  - name: the client certificate is edge's
    run: |
      f=$(sudo nginx -T 2>/dev/null | grep -E '^[[:space:]]*proxy_ssl_certificate[[:space:]]' | awk '{print $2}' | tr -d ';' | sort -u); if [ -n "$f" ]; then sudo openssl x509 -in "$f" -noout -subject 2>&1; else echo "no proxy_ssl_certificate"; fi
    expect: "subject=CN=edge"
solution: |
  sudo sed -i 's|proxy_ssl_server_name on;|proxy_ssl_server_name on;\n        proxy_ssl_certificate     /home/learner/lab/certs/client-edge.crt;\n        proxy_ssl_certificate_key /home/learner/lab/certs/client-edge.key;|' /etc/nginx/conf.d/shop.conf
  sudo nginx -t && sudo nginx -s reload
```
