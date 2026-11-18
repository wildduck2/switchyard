---
id: certificates-by-variable
title: "Certificates by variable, the cache and compression"
summary: "nginx normally loads every certificate once, as root, at start and at each reload. Name the files with variables instead and the workers load them per handshake: one server for any number of names, and a new certificate without a reload. See what that changes about file permissions, filter the names with a map, put ssl_certificate_cache (1.27.4) in front and watch its valid time at work, then make the certificate itself smaller in TLS 1.3 with ssl_certificate_compression (1.29.1)."
minutes: 40
objectives:
  - "Load certificates per handshake with variables in `ssl_certificate` and `ssl_certificate_key`, filtered through a map on `$ssl_server_name`"
  - "Explain why the workers, not the master, read such files, and give them keys they can read without making the keys public"
  - "Replace a certificate without a reload, and cache loaded certificates with `ssl_certificate_cache` (since 1.27.4), knowing what max, inactive and valid do"
  - "Know the `data:` form, what it is for and its risk"
  - "Turn on TLS 1.3 certificate compression with `ssl_certificate_compression` (since 1.29.1) and see it in `openssl s_client -msg`"
sources:
  - title: "nginx: ngx_http_ssl_module (ssl_certificate variables, ssl_certificate_cache, ssl_certificate_compression)"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "nginx: ngx_stream_ssl_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_ssl_module.html
  - title: "nginx: ngx_http_map_module"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html
  - title: "nginx: CHANGES (1.15.9, 1.27.4, 1.29.1, 1.29.3)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/event/ngx_event_openssl_cache.c (the connection cache)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_openssl_cache.c
  - title: "nginx source: src/event/ngx_event_openssl.c (loading per connection, compression)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_openssl.c
  - title: "openssl-s_client(1), OpenSSL 3.5 (-msg, -no_rx_cert_comp)"
    url: https://docs.openssl.org/3.5/man1/openssl-s_client/
resources:
  - title: "RFC 8879: TLS Certificate Compression"
    url: https://datatracker.ietf.org/doc/html/rfc8879
    kind: spec
    note: "The compress_certificate extension, the CompressedCertificate message and the zlib, brotli and zstd code points."
  - title: "RFC 9000, section 8.1: QUIC address validation"
    url: https://www.rfc-editor.org/rfc/rfc9000.html#section-8.1
    kind: spec
    note: "The three-times limit on what a server may send before the client's address is validated, where a smaller certificate saves a round trip."
---

## Why load certificates per handshake

Everything so far named files: the master process read them, as root, when nginx started or reloaded, and every handshake used the copy in memory. That is fast, and it is the right default. It gets awkward in two cases:

- **Many names.** A host serving thousands of customer domains would need thousands of `server` blocks, each holding its certificate in memory, and a reload for every new one.
- **Certificates that change on their own schedule.** Renewing means writing the files, then reloading.

Since 1.15.9, "variables can be used in the `file` name when using OpenSSL 1.0.2 or higher", in both `ssl_certificate` and `ssl_certificate_key`. The page is direct about the price: "using variables implies that a certificate will be loaded for each SSL handshake, and this may have a negative impact on performance."

During the handshake there is no request yet, so only what is known about the connection is available: `$ssl_server_name` above all, and `$server_addr` or `$server_port`. The page warns: "Since `$ssl_server_name` is chosen by the client, loading certificates with such a file name should be filtered", and filters it with a map ([[variables-and-maps]]):

```nginx
map $ssl_server_name $name {
    hostnames;
    default        www.example.org;
    .example.org   www.example.org;
    .example.com   www.example.com;
}
```

## A certificate per name, by variable

```console runnable
$ nlab cert www.example.test; nlab cert api.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
/home/learner/lab/certs/api.example.test.crt and api.example.test.key for api.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/vcert.conf > /dev/null <<'EOF'
map $ssl_server_name $vcert {
    hostnames;
    default            www.example.test;
    www.example.test   www.example.test;
    api.example.test   api.example.test;
}
server {
    listen 443 ssl;
    server_name www.example.test api.example.test;
    ssl_certificate     /home/learner/lab/certs/$vcert.crt;
    ssl_certificate_key /home/learner/lab/certs/$vcert.key;
    default_type text/plain;
    return 200 "v1 sni=$ssl_server_name cert=$vcert\n";
}
EOF
```

- **The map** turns whatever name the client sent into one of two known file names; any other name, or none, gets `www.example.test`. **`hostnames`** lets the keys be host name masks such as `.example.test`.
- **One server** for both names, with no file named outright.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ > /dev/null 2>&1 || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/
curl: (35) TLS connect error: error:0A000438:SSL routines::tlsv1 alert internal error

$ grep 'cannot load' /var/log/nginx/error.log | tail -n 1
2026/11/16 10:00:00 [error] 2412#2412: *5 cannot load certificate key "/home/learner/lab/certs/www.example.test.key": BIO_new_file() failed (SSL: error:8000000D:system library::Permission denied:calling fopen(/home/learner/lab/certs/www.example.test.key, r) error:10080002:BIO routines::system lib) while SSL handshaking, client: 127.0.0.1, server: 0.0.0.0:443
```
<!-- capture: curl's error 35 line in curl 8.18, and the error log line's exact text after "failed" -->

- **`nginx -t` passed**, and so did the reload: with variables there is nothing to read until a client arrives, so a wrong path or an unreadable file shows up only at the first handshake.
- **The loop waits at most five seconds** for a success that never comes, so the reload has surely taken effect before the last command.
- **`tlsv1 alert internal error`**: nginx could not load the certificate and aborted the handshake with OpenSSL's `internal_error` alert.
- **The error log** says why. The learner is in group `adm`, so it is readable without sudo. The workers run as `nginx`, and the key `nlab cert` made is mode 600 and the learner's. The certificate, mode 644, loaded; the key did not.

This is the difference that matters: static files are read by the master as root; variable files are read by the workers, as the `user` in `nginx.conf`, at every handshake.

## Keys the workers can read

Give the workers read access to the key, and nobody else. A copy owned by root, in group `nginx`, mode 640, does that; a short script copies a certificate and its key into `~/lab/vcerts` that way:

```sh runnable
cat > ~/lab/publish.sh <<'EOF'
# sh ~/lab/publish.sh NAME: NAME's certificate and key from ~/lab/certs into ~/lab/vcerts, the key readable by group nginx
mkdir -p ~/lab/vcerts
cp ~/lab/certs/$1.crt ~/lab/vcerts/.$1.crt && mv -f ~/lab/vcerts/.$1.crt ~/lab/vcerts/$1.crt
sudo install -m 640 -o root -g nginx ~/lab/certs/$1.key ~/lab/vcerts/.$1.key && sudo mv -f ~/lab/vcerts/.$1.key ~/lab/vcerts/$1.key
EOF
```

- **`install -m 640 -o root -g nginx SRC DST`** copies a file and sets its mode, owner and group in one step, so the key is never readable by others, not even for a moment.
- **A temporary name, then `mv -f`**: a rename replaces the file in one step. A worker opening it at that moment gets the old file or the new one, never half of one.

```console runnable
$ sh ~/lab/publish.sh www.example.test; sh ~/lab/publish.sh api.example.test; ls -l ~/lab/vcerts
total 16
-rw-r--r-- 1 learner learner 790 Nov 16 10:01 api.example.test.crt
-rw-r----- 1 root    nginx   241 Nov 16 10:01 api.example.test.key
-rw-r--r-- 1 learner learner 790 Nov 16 10:01 www.example.test.crt
-rw-r----- 1 root    nginx   241 Nov 16 10:01 www.example.test.key
```
<!-- capture: the sizes and dates vary; the modes, owners and groups are what the text uses -->

```console runnable
$ sudo sed -i 's|/lab/certs/|/lab/vcerts/|; s|"v1 |"v2 |' /etc/nginx/conf.d/vcert.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v2' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/; curl -sS -m 10 https://api.example.test/; curl -sS -m 10 -k https://127.0.0.1/
v2 sni=www.example.test cert=www.example.test
v2 sni=api.example.test cert=api.example.test
v2 sni= cert=www.example.test
```

- **`sed 's|/lab/certs/|/lab/vcerts/|'`** changes the first match on each line, which is the only one: both file lines now point at the copies.
- **Each name got its own certificate**, and the client without SNI got the map's default.

The cost of this design is worth saying plainly: a worker handles traffic from anyone, and now it can read private keys. With static files only the master, which never touches a client, can. Keep the keys readable by the worker's group and nobody else, and keep the per-handshake setup for the cases that need it.

## A new certificate without a reload

Without a cache, each handshake opens and parses both files. So replacing them is enough:

```sh runnable
cat > ~/lab/serial.sh <<'EOF'
# sh ~/lab/serial.sh NAME: the serial number of the certificate nginx sends for NAME on port 443
timeout 10 openssl s_client -connect "$1:443" < /dev/null 2>/dev/null | openssl x509 -noout -serial
EOF
```

```console runnable
$ sh ~/lab/serial.sh api.example.test
serial=6E0B1F4C2A9D3E57B8C1D0F2A4E6B813

$ nlab cert api.example.test > /dev/null; sh ~/lab/publish.sh api.example.test; sh ~/lab/serial.sh api.example.test
serial=1C93A7E05D4B6F2817E9C3A0B5D2F46E
```
<!-- capture: the serials are random; the two must differ -->

- **`openssl x509 -noout -serial`**: the certificate's serial number, random for each certificate `nlab cert` makes, so a new one shows at once.
- **No reload**: the next handshake read the new files.

This is how certificate tools can work with nginx without signalling it: write the new files, done. It is also why the rename in `publish.sh` matters: a handshake that read the new certificate with the old key would fail.

## ssl_certificate_cache

[`ssl_certificate_cache`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_certificate_cache) "Defines a cache that stores SSL certificates and secret keys specified with variables":

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_certificate_cache off;` or `ssl_certificate_cache max=N [inactive=time] [valid=time];` | `ssl_certificate_cache off;` | `http`, `server` | 1.27.4 |

- **`max`**: the most elements it holds; "on cache overflow the least recently used (LRU) elements are removed". A certificate and its key are two elements.
- **`inactive`**: an element not used for this long is removed; "by default, it is 10 seconds". nginx's source removes such elements when it adds new ones, not when it looks one up.
- **`valid`**: how long an element "is considered valid and can be reused; by default, it is 60 seconds. Certificates that exceed this time will be reloaded or revalidated". Revalidated means nginx looks at the file: its source compares the file's identity (its inode) and its modification time with those it loaded, and reloads only if either changed.

The page's example is `ssl_certificate_cache max=1000 inactive=20s valid=1m;`. The same directive exists in the stream module, and 1.27.4 added the matching `proxy_ssl_certificate_cache`, `grpc_ssl_certificate_cache` and `uwsgi_ssl_certificate_cache` for client certificates nginx presents to back ends ([[mutual-tls-and-upstream-tls]]). It has nothing to do with static files, which are loaded once anyway.

Each worker keeps its own cache in its own memory, so with several workers a handshake may land on one that has not cached the file yet. To make the timing visible, the lab sets one worker, a choice made only for this demonstration:

```console runnable
$ sudo sed -i 's/^worker_processes .*/worker_processes 1;/' /etc/nginx/nginx.conf; grep '^worker_processes' /etc/nginx/nginx.conf
worker_processes 1;

$ sudo sed -i 's|^    ssl_certificate_key .*|&\n    ssl_certificate_cache max=100 inactive=5m valid=30s;|; s|"v2 |"v3 |' /etc/nginx/conf.d/vcert.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

- **`inactive=5m`**: longer than the demonstration, so nothing is removed for being idle; **`valid=30s`**: short enough to watch.

```console runnable
$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v3' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/serial.sh api.example.test | tee ~/lab/old.serial
serial=1C93A7E05D4B6F2817E9C3A0B5D2F46E

$ nlab cert api.example.test > /dev/null; sh ~/lab/publish.sh api.example.test; sh ~/lab/serial.sh api.example.test
serial=1C93A7E05D4B6F2817E9C3A0B5D2F46E

$ i=0; until [ "$(sh ~/lab/serial.sh api.example.test)" != "$(cat ~/lab/old.serial)" ] || [ $i -ge 45 ]; do i=$((i+1)); sleep 1; done; echo "new after about $i s"; sh ~/lab/serial.sh api.example.test
new after about 27 s
serial=4A7D2C91E6B05F38D1A9C7E2B4F06D15
```
<!-- capture: the first two serials are equal, the third differs; the seconds vary but stay at or under 30 -->

- **`tee ~/lab/old.serial`** prints the serial and keeps it in a file for the comparison.
- **The second serial is the old one**: the files changed, but the cached copy was still valid.
- **The loop** asks once a second until the serial changes, 45 tries at most. It changed within the 30 seconds of `valid`, counted from when the worker loaded the old certificate. The next handshake after that looked at the files, saw new ones, and loaded them.

So `valid` is the longest a replaced certificate keeps being served. The cache turns "every handshake reads two files" into "every handshake checks memory, and once per `valid` checks two files' metadata". Size `max` for the certificates in use, two elements each, so the busy ones stay.

## Certificates in a variable: data:

Instead of a file name, "The value `data:$variable` can be specified instead of the `file` (1.15.10), which loads a certificate from a variable without using intermediate files", for both directives. The PEM text comes from wherever a variable can get it: an njs function that fetches it from a store, or a module. [[certificates-and-acme]] shows nginx's ACME module handing certificates it obtained to these directives through its own variables, with `ssl_certificate_cache` in front.

The page's warning: "inappropriate use of this syntax may have its security implications, such as writing secret key data to error log". A variable holding a private key is printed wherever variables are printed: a `log_format` that names it, a debug log, an error message that quotes it.

## Certificate compression

The certificate chain is most of what a server sends in a TLS 1.3 handshake. [RFC 8879](https://datatracker.ietf.org/doc/html/rfc8879) lets a client list compression algorithms it accepts (zlib, brotli, zstd) in a `compress_certificate` extension; the server can then send a `CompressedCertificate` message in place of `Certificate`. It matters most for QUIC: until the client's address is validated, a server may send only three times what it received, and a chain that does not fit costs a round trip ([[http2-and-http3]]).

[`ssl_certificate_compression`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_certificate_compression) "Enables TLS 1.3 compression of server certificates":

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_certificate_compression on \| off;` | `ssl_certificate_compression off;` | `http`, `server` | 1.29.1 |

CHANGES for 1.29.1: "now TLSv1.3 certificate compression is disabled by default", and the directive turns it on. It needs OpenSSL 3.2 or later, and "the list of supported compression algorithms is provided by the library", which depends on how the library was built; with BoringSSL, zlib since 1.29.3. CHANGES for 1.29.3 also says "now certificate compression is disabled with OCSP stapling" ([[certificates-and-acme]]). The stream and mail modules have the same directive.

A server on its own port to watch it, first without:

```sh runnable
sudo tee /etc/nginx/conf.d/compress.conf > /dev/null <<'EOF'
server {
    listen 8095 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    default_type text/plain;
    return 200 "compress\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test:8095/ 2>/dev/null | grep -q '^compress' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; timeout 10 openssl s_client -connect www.example.test:8095 -msg < /dev/null 2>/dev/null | grep -E 'Handshake \[length [0-9a-f]+\], (Compressed)?Certificate$'
<<< TLS 1.3, Handshake [length 01f1], Certificate
```
<!-- capture: the -msg line format and the length in OpenSSL 3.5 -->

- **`-msg`** prints every protocol message s_client sends (`>>>`) or receives (`<<<`), with its length in hexadecimal, followed by a hex dump. The grep keeps the line for the server's certificate message.
- **`Certificate`**: sent as is, 0x1f1 bytes here.

```console runnable
$ sudo sed -i 's|^    ssl_certificate_key .*|&\n    ssl_certificate_compression on;|' /etc/nginx/conf.d/compress.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until timeout 10 openssl s_client -connect www.example.test:8095 -msg < /dev/null 2>/dev/null | grep -q 'CompressedCertificate$' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; timeout 10 openssl s_client -connect www.example.test:8095 -msg < /dev/null 2>/dev/null | grep -E 'Handshake \[length [0-9a-f]+\], (Compressed)?Certificate$'
<<< TLS 1.3, Handshake [length 017c], CompressedCertificate

$ timeout 10 openssl s_client -connect www.example.test:8095 -msg -no_rx_cert_comp < /dev/null 2>/dev/null | grep -E 'Handshake \[length [0-9a-f]+\], (Compressed)?Certificate$'
<<< TLS 1.3, Handshake [length 01f1], Certificate
```
<!-- capture: whether the node's OpenSSL has a compression algorithm at all, and the compressed length -->

- **`CompressedCertificate`**: s_client, built on the same OpenSSL, offered the algorithms its library has; nginx compressed. A single lab certificate saves little; a chain with intermediates saves more.
- **`-no_rx_cert_comp`**: the client does not offer compression, so it gets the plain message. Compression happens only when both sides want it, and TLS 1.2 clients never see it.

nginx compresses the certificates when it loads the configuration, through OpenSSL's `SSL_CTX_compress_certs()`, and if the library has no algorithm it logs `SSL_CTX_compress_certs() failed, ignored` and sends certificates uncompressed.

```mistakes
- **Variable file names without a map.** `$ssl_server_name` comes from the client; filter it to known names.
- **Keys only root can read.** The workers load variable files; they fail with `Permission denied` and the client sees an internal error.
- **Making keys world-readable to fix that.** Use the workers' group and mode 640.
- **Trusting `nginx -t`.** It cannot check files named by variables.
- **Overwriting the certificate, then the key, in place.** A handshake in between gets a pair that does not match; write new files and rename them.
- **Expecting a replaced file to show at once with a cache.** It shows within `valid`, per worker.
- **Logging a variable that holds a key** used with `data:`.
```

## Practice

```quiz
id: cv-who-reads
question: "`ssl_certificate_key /etc/keys/$name.key;`: which process reads the key file, and when?"
options:
  - "The master, at start and reload"
  - text: "A worker, during the handshake"
    correct: true
  - "nginx -t, once"
  - "A cache manager process"
explain: "Static files are loaded by the master as root; variable files by the workers, as the `user` in nginx.conf."
```

```quiz
id: cv-nginx-t
question: "A variable file name points at a directory that does not exist. What does `nginx -t` say?"
options:
  - "That the file is missing"
  - text: "syntax is ok: nothing is loaded until a client connects"
    correct: true
  - "That variables are not allowed there"
  - "That the key does not match"
explain: "The handshake fails instead, and the error log says why."
```

```quiz
id: cv-map-why
question: "Why does the page filter `$ssl_server_name` through a map before using it in a file name?"
options:
  - "Because `$ssl_server_name` is empty during the handshake"
  - text: "Because the client chooses it"
    correct: true
  - "Because a map makes the lookup faster than a file"
  - "Because variables are allowed only through maps"
explain: "A map turns any name into one of a fixed set of files."
```

```quiz
id: cv-no-cache
question: "No `ssl_certificate_cache`. A certificate file named by a variable is replaced. When do clients get the new certificate?"
options:
  - "After the next reload"
  - text: "On the next handshake"
    correct: true
  - "After 60 seconds"
  - "After `inactive`"
explain: "Without a cache, each handshake loads the files."
```

```quiz
id: cv-valid
question: "`ssl_certificate_cache max=100 valid=30s;` The file is replaced 5 seconds after a worker loaded it. At most how long does that worker keep sending the old certificate?"
options:
  - "5 seconds"
  - text: "About 25 more seconds: until the cached copy is 30 seconds old"
    correct: true
  - "Until the next reload"
  - "10 seconds, the default inactive"
explain: "After `valid`, nginx compares the file's inode and modification time and reloads it if either changed."
```

```quiz
id: cv-inactive
question: "What is the default `inactive` time of `ssl_certificate_cache`?"
options:
  - "60 seconds"
  - text: "10 seconds"
    correct: true
  - "5 minutes"
  - "None"
explain: "`valid` defaults to 60 seconds; `inactive` to 10."
```

```quiz
id: cv-compress
question: "Which statement about `ssl_certificate_compression` is true on nginx 1.31.8?"
options:
  - "It is on by default"
  - "It compresses certificates for TLS 1.2 and 1.3"
  - text: "It is off by default and applies to TLS 1.3 when the client offers an algorithm the library has"
    correct: true
  - "It needs a reload for every handshake"
explain: "Default off since 1.29.1; RFC 8879 is TLS 1.3 only."
```

```quiz
id: cv-data
question: "What risk does the page name for `data:$variable`?"
options:
  - "Slower handshakes"
  - text: "Secret key data written to the error log"
    correct: true
  - "Certificates not being cached"
  - "nginx refusing to start"
explain: "Whatever prints the variable prints the key."
```

```task
id: cv-map-task
title: Two names, certificates by variable, cached
goal: |
  The setup made certificates for `api.example.test` and `shop.example.test` in `/home/learner/lab/certs`. Copy both certificates and both keys into `/home/learner/lab/task-vcerts`, keeping their names (`api.example.test.crt`, `api.example.test.key` and so on), each key owned by root, in group `nginx`, mode 640.

  In `/etc/nginx/conf.d/vcert-task.conf`, serve both names from one server on port 8096 with TLS, answering `vcert`. Load the certificate per handshake: `ssl_certificate` and `ssl_certificate_key` name the files through a map on `$ssl_server_name` (any other name gets api's), with a certificate cache of at most 10 elements. Reload.
hints:
  - "`sudo install -m 640 -o root -g nginx SRC... DIR` copies files and sets mode, owner and group."
  - "Use a map variable of your own, such as `$task_vcert`, so it cannot clash with another map."
  - "`ssl_certificate_cache max=10;`"
setup: |
  nlab cert api.example.test > /dev/null && nlab cert shop.example.test > /dev/null
checks:
  - name: The server answers on 8096
    run: curl -sS -m 10 https://shop.example.test:8096/ 2>&1
    expect: "vcert"
    within: 30
  - name: api gets api's certificate
    run: |
      timeout 10 openssl s_client -connect api.example.test:8096 < /dev/null 2>/dev/null | openssl x509 -noout -ext subjectAltName 2>&1 | grep -o 'DNS:[a-z.]*'
    expect: "DNS:api.example.test"
  - name: shop gets shop's certificate
    run: |
      timeout 10 openssl s_client -connect shop.example.test:8096 < /dev/null 2>/dev/null | openssl x509 -noout -ext subjectAltName 2>&1 | grep -o 'DNS:[a-z.]*'
    expect: "DNS:shop.example.test"
  - name: The keys are root's, group nginx, mode 640
    run: stat -c '%a %U %G' /home/learner/lab/task-vcerts/api.example.test.key /home/learner/lab/task-vcerts/shop.example.test.key 2>&1
    expect: "640 root nginx\n640 root nginx"
  - name: Both file lines use a variable, and a cache is set
    run: |
      grep -c -E '^\s*ssl_certificate(_key)?\s+[^;]*\$' /etc/nginx/conf.d/vcert-task.conf; grep -c -E '^\s*ssl_certificate_cache\s+max=' /etc/nginx/conf.d/vcert-task.conf
    expect: "2\n1"
solution: |
  mkdir -p ~/lab/task-vcerts
  cp ~/lab/certs/api.example.test.crt ~/lab/certs/shop.example.test.crt ~/lab/task-vcerts/
  sudo install -m 640 -o root -g nginx ~/lab/certs/api.example.test.key ~/lab/certs/shop.example.test.key ~/lab/task-vcerts/
  sudo tee /etc/nginx/conf.d/vcert-task.conf > /dev/null <<'EOF'
  map $ssl_server_name $task_vcert {
      hostnames;
      default             api.example.test;
      api.example.test    api.example.test;
      shop.example.test   shop.example.test;
  }
  server {
      listen 8096 ssl;
      server_name api.example.test shop.example.test;
      ssl_certificate     /home/learner/lab/task-vcerts/$task_vcert.crt;
      ssl_certificate_key /home/learner/lab/task-vcerts/$task_vcert.key;
      ssl_certificate_cache max=10;
      default_type text/plain;
      return 200 "vcert\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: cv-compress-task
title: Compressed certificates on port 8097
optional: true
goal: |
  The setup made a certificate for `static.example.test` in `/home/learner/lab/certs`. In `/etc/nginx/conf.d/static-compress.conf`, serve `static.example.test` on port 8097 with TLS, answering `static compressed`, with TLS 1.3 certificate compression on. Reload. (This task needs an OpenSSL built with at least one compression algorithm.)
hints:
  - "`ssl_certificate_compression on;`"
  - "Check with `openssl s_client -connect static.example.test:8097 -msg` and look for the certificate message."
setup: |
  nlab cert static.example.test > /dev/null
checks:
  - name: The server answers on 8097
    run: curl -sS -m 10 https://static.example.test:8097/ 2>&1
    expect: "static compressed"
    within: 30
  - name: A client that offers compression gets a CompressedCertificate
    run: |
      timeout 10 openssl s_client -connect static.example.test:8097 -msg < /dev/null 2>/dev/null | grep -o -E 'Handshake \[length [0-9a-f]+\], (Compressed)?Certificate$' | grep -o -E '(Compressed)?Certificate$'
    expect: "CompressedCertificate"
  - name: A client that does not still gets a plain Certificate
    run: |
      timeout 10 openssl s_client -connect static.example.test:8097 -msg -no_rx_cert_comp < /dev/null 2>/dev/null | grep -o -E 'Handshake \[length [0-9a-f]+\], (Compressed)?Certificate$' | grep -o -E '(Compressed)?Certificate$'
    expect: "Certificate"
solution: |
  sudo tee /etc/nginx/conf.d/static-compress.conf > /dev/null <<'EOF'
  server {
      listen 8097 ssl;
      server_name static.example.test;
      ssl_certificate     /home/learner/lab/certs/static.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/static.example.test.key;
      ssl_certificate_compression on;
      default_type text/plain;
      return 200 "static compressed\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
