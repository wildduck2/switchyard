---
id: tls-acme-and-observability
title: "TLS, ACME and observability"
summary: "Traefik loads certificates from the routing configuration and picks one by SNI, falls back to a self-signed default, refuses unknown names with sniStrict, and sets protocol versions per host with TLS options, where nginx has ssl_certificate per server, the default server and ssl_reject_handshake. Then get a certificate from the lab's Pebble through an ACME resolver, with caCertificates for Pebble's private CA and nginx passing the HTTP challenge on port 80, and read what Traefik tells you: a JSON access log with the router and service of every request, Prometheus metrics per service, and OpenTelemetry tracing, beside nginx's log_format, stub_status and otel module."
minutes: 45
objectives:
  - "Serve HTTPS from certificate files in the routing configuration, and explain how Traefik picks a certificate by SNI"
  - "Recognise Traefik's default certificate, refuse unknown names with sniStrict, and compare nginx's default server and ssl_reject_handshake"
  - "Set TLS options such as minVersion per host name, and know what happens when two routers disagree"
  - "Configure an ACME resolver for a private CA with caCertificates and an HTTP challenge that nginx passes on from port 80"
  - "Read Traefik's JSON access log, its Prometheus metrics and its tracing settings, and map them to nginx's logs, stub_status and otel module"
sources:
  - title: "Traefik: TLS certificates"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/tls/tls-certificates/
  - title: "Traefik: TLS options"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/tls/tls-options/
  - title: "Traefik: ACME certificate resolver"
    url: https://doc.traefik.io/traefik/reference/install-configuration/tls/certificate-resolvers/acme/
  - title: "Traefik: logs and access logs"
    url: https://doc.traefik.io/traefik/reference/install-configuration/observability/logs-and-accesslogs/
  - title: "Traefik: metrics"
    url: https://doc.traefik.io/traefik/reference/install-configuration/observability/metrics/
  - title: "Traefik: tracing"
    url: https://doc.traefik.io/traefik/reference/install-configuration/observability/tracing/
  - title: "nginx: ngx_http_ssl_module"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "nginx: ngx_http_stub_status_module"
    url: https://nginx.org/en/docs/http/ngx_http_stub_status_module.html
---

## Traefik, two back ends and a certificate

Traefik as before (its `websecure` entry point listens on 8443), two back ends, and a lab-CA certificate for `api.example.test`:

```sh runnable
@include shared/traefik-on-8480.sh
nlab backends 2
nlab cert api.example.test
```

`nlab cert` wrote `~/lab/certs/api.example.test.crt` and `.key`, signed by the lab CA the node trusts. The key is mode 600 and the learner's, and Traefik runs as the learner, so it can read it.

## Certificates from files

```sh runnable
cat > ~/lab/traefik/dynamic/tls.yml <<'EOF'
tls:
  certificates:
    - certFile: /home/learner/lab/certs/api.example.test.crt
      keyFile: /home/learner/lab/certs/api.example.test.key
  options:
    default:
      minVersion: VersionTLS12
    modern:
      minVersion: VersionTLS13
http:
  routers:
    api-tls:
      entryPoints: [websecure]
      rule: "Host(`api.example.test`)"
      service: pair
      tls:
        options: modern
    www-tls:
      entryPoints: [websecure]
      rule: "Host(`www.example.test`)"
      service: pair
      tls: {}
  services:
    pair:
      loadBalancer:
        servers:
          - url: "http://127.0.0.1:8081"
          - url: "http://127.0.0.1:8082"
EOF
```

- **`tls.certificates`**: a list of `certFile` and `keyFile` pairs, at the top of the routing configuration and not under a router. They can be changed while Traefik runs; only the file provider declares them this way (Kubernetes reads them from Secrets). There is no link from a certificate to a router: Traefik holds one pool and, at each handshake, picks the certificate whose names match the **SNI**, the server name the client sent. Router rules run after the handshake, so they never choose the certificate.
- **`tls.options`**: named sets of handshake settings. **`default`** is used by every router that names no other; **`minVersion: VersionTLS12`** refuses TLS 1.0 and 1.1. **`modern`** with **`VersionTLS13`** allows TLS 1.3 only. Other settings: `maxVersion`, `cipherSuites` (TLS 1.2 only; 1.3 suites are fixed), `curvePreferences`, `alpnProtocols` (`h2, http/1.1, acme-tls/1` by default), `disableSessionTickets`, `clientAuth` for client certificates, and `sniStrict` below.
- **`tls: {}`** on a router: this router "will only handle HTTPS requests" on its entry points, with the `default` options. **`tls.options: modern`** names another set.

nginx ties a certificate to a `server` block with `ssl_certificate` and `ssl_certificate_key`, and the SNI picks the server ([[tls-in-nginx]]). The outcome is the same; the shape differs: in nginx the certificate lives with the virtual host, in Traefik in a pool beside the routes.

```console runnable
$ i=0; until curl -sS -m 10 https://api.example.test:8443/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 https://api.example.test:8443/ | jq -c '{app, proto: .headers["X-Forwarded-Proto"], port: .headers["X-Forwarded-Port"]}'
{"app":"app1","proto":"https","port":"8443"}
$ timeout 10 openssl s_client -connect 127.0.0.1:8443 -servername api.example.test < /dev/null 2>/dev/null | openssl x509 -noout -subject -issuer
subject=CN=api.example.test
issuer=O=nlab, CN=nlab lab CA
$ curl -sS -m 10 --tls-max 1.2 https://api.example.test:8443/ 2>&1 | head -n 1
curl: (35) TLS connect error: error:0A00042E:SSL routines::tlsv1 alert protocol version
```
<!-- capture: HTTPS works, the back end sees X-Forwarded-Proto https and port 8443; the certificate is the lab CA's for api.example.test; TLS 1.2 is refused with a protocol version alert -->

- `openssl s_client -connect ... -servername api.example.test` makes a handshake with that SNI and prints the server's certificate; `< /dev/null` ends the session at once, `timeout 10` bounds it, and `openssl x509 -noout -subject -issuer` reads the names from the certificate.
- `--tls-max 1.2` forbids curl anything above TLS 1.2; the `modern` options answered with the alert `protocol version`, and curl's exit status 35 means the handshake failed.

nginx sets the versions with `ssl_protocols`, `TLSv1.2 TLSv1.3` by default since 1.23.4. A server block with `ssl_protocols TLSv1.3;` of its own works for that host with OpenSSL 1.1.1 and later, a case 1.29.2 fixed ([[tls-in-nginx]]). TLS options in Traefik are tied to host names the same way: an option name on a router is "always mapped to the host names found in the `Host` part of the router rule". If two routers give the same host on the same entry point different options, "both mappings are discarded" and the host falls back to `default`, a quiet downgrade the log reports.

### No certificate for the name

`www-tls` has a route but no certificate for `www.example.test`:

```console runnable
$ curl -sS -m 10 https://www.example.test:8443/ 2>&1 | head -n 1
curl: (60) SSL certificate problem: self-signed certificate
$ timeout 10 openssl s_client -connect 127.0.0.1:8443 -servername www.example.test < /dev/null 2>/dev/null | openssl x509 -noout -subject -issuer
subject=CN=TRAEFIK DEFAULT CERT
issuer=CN=TRAEFIK DEFAULT CERT
```
<!-- capture: curl refuses a self-signed certificate; the certificate is TRAEFIK DEFAULT CERT, issued by itself -->

With no match, Traefik answers with its **default certificate**: "If no `defaultCertificate` is provided, Traefik will use the generated one", a self-signed certificate named `TRAEFIK DEFAULT CERT` that no client trusts. `tls.stores.default.defaultCertificate` sets a certificate of your own instead. nginx does the same with whatever certificate its default server for the port has. Better than a warning in a browser is no handshake at all: Traefik's **`sniStrict: true`** refuses clients whose name has no certificate and clients that send no SNI, nginx's `ssl_reject_handshake on;` (since 1.19.4) in the default server. It belongs on `default`, since those are the options a connection gets when no certificate and no router claim its name:

```console runnable
$ sed -i 's/      minVersion: VersionTLS12/&\n      sniStrict: true/' ~/lab/traefik/dynamic/tls.yml
$ i=0; until curl -sS -m 10 -o /dev/null https://www.example.test:8443/ 2>&1 | grep -q '(35)' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 https://www.example.test:8443/ 2>&1 | head -n 1
curl: (35) TLS connect error: error:0A000438:SSL routines::tlsv1 alert internal error
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' https://api.example.test:8443/
200
```
<!-- capture: www.example.test now fails in the handshake (curl exit 35, an alert); api.example.test still answers 200 -->

`www` now fails in the handshake instead of presenting a certificate; `api`, which has one, is unaffected.

## Certificates from an ACME CA

An ACME **certificate resolver** gets and renews certificates for the routers that name it. Traefik has had one built in from its early days; nginx gained its own `ngx_http_acme_module` recently, as a module you load ([[certificates-and-acme]]), and before that used certbot beside it.

The lab's CA is Pebble, a small ACME server for tests. Pebble checks a domain with the **HTTP-01** challenge: it asks `http://NAME/.well-known/acme-challenge/TOKEN` on **port 80**, and the right answer proves control of the name. Port 80 here is nginx's, so nginx passes that path on to Traefik's `web` entry point:

```sh runnable
nlab acme
sudo tee /etc/nginx/conf.d/acme.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;

    location /.well-known/acme-challenge/ {
        proxy_pass http://127.0.0.1:8480;
        proxy_set_header Host $host;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

`nlab acme` starts Pebble with its directory at `https://localhost:14000/dir` and its DNS server, which answers 127.0.0.1 for every name, so Pebble's check of `shop.example.test` lands on this node's port 80.

A resolver is part of the **install** configuration, so this block writes a new `traefik.yml`, keeping the routes, and starts Traefik again. It also turns on a JSON access log and metrics for the last part of the lesson:

```sh runnable
@include shared/traefik-acme.sh
```

- **`certificatesResolvers.pebble.acme`**: a resolver named `pebble`; routers refer to it by that name.
- **`email`**: the contact for the ACME account Traefik creates.
- **`caServer`**: the CA's directory URL. The default is Let's Encrypt's production directory; its staging directory, `https://acme-staging-v02.api.letsencrypt.org/directory`, is the place for experiments.
- **`caCertificates`**: PEM files to trust for the CA's own HTTPS: "Specify the paths to PEM encoded CA Certificates that can be used to authenticate an ACME server". Pebble's API certificate is signed by its test root `pebble.minica.pem`, which the node does not trust. Older guides do this with `LEGO_CA_CERTIFICATES`, an environment variable read by lego, the ACME library inside Traefik; the option keeps it in the configuration.
- **`storage`**: the JSON file for the account key and the certificates with their private keys. Keep it private and keep it: without it Traefik registers again and asks for every certificate again, and a real CA's rate limits count those requests.
- **`keyType: EC256`**: the certificates' key, an ECDSA P-256 key; `RSA4096` by default.
- **`httpChallenge.entryPoint: web`**: answer HTTP-01 challenges on the `web` entry point. Traefik adds a router for `/.well-known/acme-challenge/` there, above every other router. The docs warn it "Must be reachable by Let's Encrypt through port 80", which nginx arranges here. `tlsChallenge: {}` uses TLS-ALPN-01 on port 443 instead, and `dnsChallenge` with a DNS provider proves the name in DNS, the only way to a wildcard certificate.

Now a router that asks the resolver:

```sh runnable
cat > ~/lab/traefik/dynamic/shop.yml <<'EOF'
http:
  routers:
    shop:
      entryPoints: [websecure]
      rule: "Host(`shop.example.test`)"
      service: pair
      tls:
        certResolver: pebble
EOF
```

- **`tls.certResolver: pebble`**: get the certificate for this router's names from `pebble`. The names come from the `Host` matchers of the rule; `tls.domains` lists others, such as a wildcard. Until the certificate arrives, Traefik serves its default one.

```console runnable
$ i=0; until jq -e '.pebble.Certificates | length > 0' ~/lab/traefik/acme.json > /dev/null 2>&1 || [ $i -ge 120 ]; do i=$((i+1)); sleep 0.5; done
$ jq -r '.pebble.Certificates[].domain.main' ~/lab/traefik/acme.json
shop.example.test
$ stat -c '%a %U' ~/lab/traefik/acme.json
600 learner
$ grep acme-challenge /var/log/nginx/access.log | tail -n 1
127.0.0.1 - - [18/Nov/2026:10:02:11 +0000] "GET /.well-known/acme-challenge/kx3VDoRp0Gq7wB1aYQ5cTn9mUsLfZjH2eA8iO4bN6vE HTTP/1.1" 200 87 "-" "Go-http-client/1.1" "-"
$ timeout 10 openssl s_client -connect 127.0.0.1:8443 -servername shop.example.test < /dev/null 2>/dev/null | openssl x509 -noout -issuer -ext subjectAltName
issuer=CN=Pebble Intermediate CA 2a91c4
X509v3 Subject Alternative Name: critical
    DNS:shop.example.test
```
<!-- capture: acme.json lists shop.example.test and is mode 600; nginx's log shows Pebble's challenge request answered 200 (the token, size, time and user agent vary); the certificate is issued by a Pebble intermediate (its suffix varies) for DNS:shop.example.test -->

`jq -e` sets its exit status from the result, so the loop ends as soon as the list has an entry. The certificate came by way of nginx: Pebble asked port 80, nginx passed the request to Traefik's challenge router, and Traefik answered with the token. If the challenge fails (the forward was missing, say), the docs say the default certificate "will be used until Traefik is restarted": fix the cause and run `nlab start traefik ~/lab/traefik/traefik.yml` again.

Pebble's certificates chain to a root Pebble makes at every start, which nothing trusts. It hands that root out on its management port:

```console runnable
$ curl -sS -m 10 https://shop.example.test:8443/ 2>&1 | head -n 1
curl: (60) SSL certificate problem: unable to get local issuer certificate
$ curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:15000/roots/0 > ~/lab/pebble-root.pem
$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://shop.example.test:8443/ | jq -r .app
app1
```
<!-- capture: without the root curl cannot verify; with the root fetched from Pebble it can, and a back end answers -->

`--cacert` replaces the trusted roots for one command: Pebble's management API is itself signed by `pebble.minica.pem`, and the downloaded root then verifies the chain Traefik serves (the certificate and Pebble's intermediate). Traefik renews by itself: `certificatesDuration` (2160 hours, 90 days, by default) tells it how long the CA's certificates last, so it knows when to renew.

## What Traefik tells you

### Access logs

The new install configuration writes the access log as JSON. One request to look at:

```console runnable
$ curl -sS -m 10 -o /dev/null --cacert ~/lab/pebble-root.pem https://shop.example.test:8443/status/404
$ i=0; until jq -e 'select(.RequestPath == "/status/404")' ~/lab/traefik/access.json > /dev/null 2>&1 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ jq -c 'select(.RequestPath == "/status/404")' ~/lab/traefik/access.json | tail -n 1 | jq '{ClientHost, RequestHost, RequestMethod, RequestPath, entryPointName, RouterName, ServiceName, ServiceAddr, OriginStatus, DownstreamStatus, Duration, RetryAttempts}'
{
  "ClientHost": "127.0.0.1",
  "RequestHost": "shop.example.test",
  "RequestMethod": "GET",
  "RequestPath": "/status/404",
  "entryPointName": "websecure",
  "RouterName": "shop@file",
  "ServiceName": "pair@file",
  "ServiceAddr": "127.0.0.1:8082",
  "OriginStatus": 404,
  "DownstreamStatus": 404,
  "Duration": 1532208,
  "RetryAttempts": 0
}
```
<!-- capture: the line names websecure, shop@file and pair@file, the server address, 404 from the origin and to the client; the address, duration and order of fields vary -->

Every request is one JSON object per line, with the fields picked out here by `jq`:

- **`ClientHost`**, **`RequestHost`**, **`RequestMethod`**, **`RequestPath`**: who asked for what.
- **`entryPointName`**, **`RouterName`**, **`ServiceName`**: how Traefik routed it, by the names of the configuration. nginx's log has no such names; the closest are `$server_name` and `$upstream_addr`.
- **`ServiceAddr`**: the server that answered, nginx's `$upstream_addr`.
- **`OriginStatus`** and **`DownstreamStatus`**: what the back end answered and what the client got. They differ when a middleware answered or changed the answer, as a rate limit or circuit breaker does; nginx's pair is `$upstream_status` and `$status`.
- **`Duration`**: the whole time in **nanoseconds**, 1.5 ms here, where nginx's `$request_time` is seconds with millisecond resolution. `OriginDuration` is the back end's share.
- **`RetryAttempts`**: how many times the Retry middleware tried again.

The settings: `accessLog.format` is `common` (the default, the line of the first lesson), `genericCLF` or `json`; `filters.statusCodes` (`["400-599"]`), `filters.retryAttempts` and `filters.minDuration` keep only the lines that matter, what nginx does with `access_log ... if=$var` and a `map`; `fields.defaultMode` keeps or drops fields, and `fields.headers.defaultMode` is **drop**, so no request header reaches the log unless named, a safe default for `Authorization` and cookies. `bufferingSize` batches lines in memory. nginx writes JSON with `log_format NAME escape=json '{...}'` and the variables you choose ([[logging]]). Traefik's own log, separate from the access log, has `log.level` (ERROR by default; the lab's is INFO) and `log.format: json`.

### Metrics

`metrics.prometheus: {}` serves Prometheus metrics at `/metrics` on the `traefik` entry point, the loopback-only port of the API:

```console runnable
$ curl -sS -m 10 http://127.0.0.1:8488/metrics | grep -E '^traefik_(service_requests_total|config_reloads_total)'
traefik_config_reloads_total 2
traefik_service_requests_total{code="200",method="GET",protocol="http",service="pair@file"} 1
traefik_service_requests_total{code="404",method="GET",protocol="http",service="pair@file"} 1
```
<!-- capture: request counters per service, code and method, and the number of configuration reloads; the numbers vary -->

- **`traefik_service_requests_total`**: requests per service, by status code, method and protocol (`http`, `sse` or `websocket`). Beside it, `traefik_service_request_duration_seconds`, a histogram with the buckets 0.1, 0.3, 1.2 and 5 seconds, and `traefik_service_server_up`, 1 or 0 per server of a health-checked service.
- **`traefik_config_reloads_total`**: how often the routing configuration was applied.
- Entry point metrics (`traefik_entrypoint_requests_total`) are on by default, router metrics only with `addRoutersLabels: true`, and `traefik_tls_certs_not_after` gives each certificate's expiry time, the number to alert on when renewal breaks.

Open-source nginx has `stub_status`, seven numbers for the whole server, "Active connections", "accepts", "handled", "requests", "Reading", "Writing" and "Waiting", which the lab's `prometheus-nginx-exporter` turns into Prometheus metrics. Counts per status, per upstream and per server need the access log or NGINX Plus's `api` module ([[observability]]). This is one of Traefik's real advantages out of the box.

### Tracing

```yaml
tracing:
  serviceName: traefik
  sampleRate: 0.1
```

`tracing: {}` alone turns OpenTelemetry tracing on: Traefik starts a span for each request, passes the trace context to the back end in the `traceparent` header, and sends spans by OTLP over HTTP to `https://localhost:4318` unless `otlp.http.endpoint`, or `otlp.grpc.endpoint` (`localhost:4317`), names your collector. `sampleRate` traces a share of requests, 1.0 by default; `capturedRequestHeaders` and `capturedResponseHeaders` add headers to spans; query parameters are redacted except those in `safeQueryParams`. The lab has no collector, so this stays on the page. nginx's `ngx_otel_module`, installed in the lab but not loaded, does the same with `otel_exporter`, `otel_trace on;` and `otel_trace_context propagate;` ([[observability]]).

```mistakes
- **Expecting a router's `Host` rule to choose the certificate.** The SNI chooses it from the pool; a host with no certificate gets the default one.
- **Two routers for one host with different TLS options.** Both mappings are discarded and the host gets `default`.
- **`sniStrict` on an option no connection uses.** Unknown names get the `default` options, so put it there.
- **A Pebble or other private CA without `caCertificates`.** Traefik cannot reach the directory over HTTPS and no certificate is ever asked for.
- **Port 80 not reaching the HTTP challenge.** The CA always validates HTTP-01 on port 80; behind nginx, pass `/.well-known/acme-challenge/` on.
- **Deleting acme.json.** Traefik asks for every certificate again, and a real CA's rate limits may refuse.
- **Grepping the access log for request headers.** `fields.headers.defaultMode` is drop; name the headers to keep.
```

## Practice

```quiz
id: tl-sni
question: "Traefik has certificates for api.example.test and shop.example.test in its pool. A router for shop.example.test has `tls: {}`. How is the certificate for a handshake chosen?"
options:
  - "From the router whose Host rule matches the request"
  - text: "From the pool, by the server name (SNI) the client sends in the handshake"
    correct: true
  - "The first certificate in the file"
  - "The router's tls.options name it"
explain: "Router rules run after TLS is established. The SNI picks a certificate whose names match, else the default certificate."
```

```quiz
id: tl-default-cert
question: "A client connects to Traefik's TLS entry point with an SNI no certificate covers, and the default options have no sniStrict. What happens?"
options:
  - "The handshake is refused"
  - text: "Traefik presents its self-signed TRAEFIK DEFAULT CERT, unless a defaultCertificate is set"
    correct: true
  - "Traefik presents the first certificate in its pool"
  - "Traefik answers over plain HTTP"
explain: "sniStrict: true refuses such handshakes, like nginx's ssl_reject_handshake on in the default server."
```

```quiz
id: tl-options-conflict
question: "Router A has rule ``Host(`api.example.test`)`` with `tls.options: modern`; router B on the same entry point has ``Host(`api.example.test`) && PathPrefix(`/v1/`)`` with `tls: {}`. Which TLS options does api.example.test get?"
options:
  - "modern, because A's rule matched first"
  - "modern for / and default for /v1/"
  - text: "default: the two mappings conflict and both are discarded"
    correct: true
  - "Traefik refuses the configuration and stops"
explain: "Options are chosen in the handshake, before any path is known, so they are per host name. A conflict falls back to default (or, with strictTLSOptions, the routers are not built)."
```

```quiz
id: tl-port-80
question: "Traefik's ACME resolver uses `httpChallenge.entryPoint: web`, and `web` listens on 8480. nginx owns port 80. What is needed for the challenge to pass?"
options:
  - "Nothing: Pebble and Let's Encrypt try the entry point's port"
  - text: "nginx on port 80 must pass /.well-known/acme-challenge/ for the name on to Traefik's web entry point"
    correct: true
  - "caCertificates must list nginx's certificate"
  - "The router must be on the web entry point"
explain: "HTTP-01 is always checked on port 80 of the name; whatever owns that port must answer or forward."
```

```quiz
id: tl-metrics
question: "With `metrics.prometheus: {}` and the lab's install configuration, where are the metrics served?"
options:
  - "On every entry point at /metrics"
  - text: "At /metrics on the traefik entry point, here 127.0.0.1:8488"
    correct: true
  - "On a separate port 9090"
  - "Only in the dashboard"
explain: "prometheus.entryPoint defaults to traefik. manualRouting lets you route prometheus@internal yourself."
```

```task
id: tl-modern
title: A TLS 1.3 only host from a file certificate
goal: |
  The setup started Traefik as in the lesson (`websecure` on 8443), two back ends, and wrote a lab-CA certificate `~/lab/certs/www.example.test.crt` with its key `~/lab/certs/www.example.test.key`.

  Serve `https://www.example.test:8443/` from `app1` and `app2` with that certificate, and accept **TLS 1.3 only** for that host.
hints:
  - "In a file in `~/lab/traefik/dynamic`: `tls.certificates` with `certFile` and `keyFile`, and `tls.options` with a set that has `minVersion: VersionTLS13`."
  - "The router: `entryPoints: [websecure]`, the Host rule, a service, and `tls:` with `options:` naming your set."
  - "`curl -sS -m 10 --tls-max 1.2 https://www.example.test:8443/` must fail in the handshake (exit 35)."
setup: |
  nlab backends 2 > /dev/null
  @include shared/traefik-on-8480.sh
  nlab cert www.example.test > /dev/null
checks:
  - name: www.example.test answers over HTTPS with a trusted certificate
    run: |
      out=$(curl -sS -m 10 https://www.example.test:8443/ 2>&1)
      printf '%s' "$out" | jq -r .app 2>/dev/null | sed 's/^app[12]$/backend/' | grep . || printf '%s\n' "$out" | head -n 1
    expect: backend
    within: 30
  - name: TLS 1.2 is refused in the handshake
    run: |
      curl -sS -m 10 --tls-max 1.2 -o /dev/null https://www.example.test:8443/ 2>/dev/null; echo "exit $?"
    expect: exit 35
    within: 30
  - name: TLS 1.3 reaches the back end as HTTPS
    run: |
      curl -sS -m 10 --tlsv1.3 https://www.example.test:8443/ 2>&1 | jq -r '.headers["X-Forwarded-Proto"]' 2>&1
    expect: https
    within: 30
solution: |
  cat > ~/lab/traefik/dynamic/www.yml <<'EOF'
  tls:
    certificates:
      - certFile: /home/learner/lab/certs/www.example.test.crt
        keyFile: /home/learner/lab/certs/www.example.test.key
    options:
      modern:
        minVersion: VersionTLS13
  http:
    routers:
      www:
        entryPoints: [websecure]
        rule: "Host(`www.example.test`)"
        service: pair
        tls:
          options: modern
    services:
      pair:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8081"
            - url: "http://127.0.0.1:8082"
  EOF
```

```task
id: tl-acme
title: A certificate from Pebble
goal: |
  The setup started two back ends and Pebble (`nlab acme`), and Traefik with the lesson's install configuration: a resolver named `pebble` with Pebble's directory, `caCertificates` and an HTTP challenge on the `web` entry point (8480). Its routing folder is empty. nginx owns port 80, where Pebble validates names.

  Serve `https://shop.example.test:8443/` from `app1` and `app2` with a certificate **issued by Pebble** through that resolver.
hints:
  - "First let nginx pass `/.well-known/acme-challenge/` for `shop.example.test` on port 80 to `http://127.0.0.1:8480`, then add the Traefik router."
  - "The router: `entryPoints: [websecure]`, ``rule: \"Host(`shop.example.test`)\"``, a service, and `tls: {certResolver: pebble}`."
  - "Progress shows in `~/lab/traefik/acme.json` and `/var/lib/nlab/log/traefik.log`. If the challenge failed, fix it and run `nlab start traefik ~/lab/traefik/traefik.yml`."
setup: |
  nlab backends 2 > /dev/null
  nlab acme > /dev/null
  sudo rm -f /etc/nginx/conf.d/acme.conf
  sudo nginx -s reload
  rm -rf /home/learner/lab/traefik/dynamic
  @include shared/traefik-acme.sh
checks:
  - name: acme.json holds a certificate for shop.example.test
    run: |
      jq -r '[.pebble.Certificates[]?.domain.main] | join(" ")' /home/learner/lab/traefik/acme.json 2>&1
    expect: shop.example.test
    within: 120
  - name: The certificate served for shop.example.test is Pebble's
    run: |
      iss=$(timeout 10 openssl s_client -connect 127.0.0.1:8443 -servername shop.example.test < /dev/null 2>/dev/null | openssl x509 -noout -issuer 2>&1)
      case "$iss" in *"Pebble Intermediate"*) echo pebble ;; *) echo "$iss" ;; esac
    expect: pebble
    within: 60
  - name: A back end answers over HTTPS
    run: |
      curl -sS -m 10 -k https://shop.example.test:8443/ 2>&1 | jq -r '.headers["X-Forwarded-Proto"]' 2>&1
    expect: https
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/acme.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location /.well-known/acme-challenge/ {
          proxy_pass http://127.0.0.1:8480;
          proxy_set_header Host $host;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
  cat > ~/lab/traefik/dynamic/shop.yml <<'EOF'
  http:
    routers:
      shop:
        entryPoints: [websecure]
        rule: "Host(`shop.example.test`)"
        service: pair
        tls:
          certResolver: pebble
    services:
      pair:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8081"
            - url: "http://127.0.0.1:8082"
  EOF
```
