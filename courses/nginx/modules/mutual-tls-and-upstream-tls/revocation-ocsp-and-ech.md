---
id: revocation-ocsp-and-ech
title: "Revocation, OCSP and Encrypted ClientHello"
summary: "A client certificate is good for a year, and a laptop can be stolen tomorrow. Keep a CA database with openssl ca, revoke a certificate, publish a CRL and load it with ssl_crl; run an OCSP responder and check certificates live with ssl_ocsp, ssl_ocsp_responder and ssl_ocsp_cache, and know that public CAs are leaving OCSP. Then Encrypted ClientHello: what it hides, nginx's ssl_ech_file, and why the node cannot try it. Last, how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs do mutual and upstream TLS."
minutes: 40
objectives:
  - "Record, revoke and publish with `openssl ca`, and read `index.txt` and a CRL"
  - "Refuse revoked client certificates with `ssl_crl`, and know what an intermediate CA or an expired CRL does"
  - "Check client certificates live with `ssl_ocsp`, `ssl_ocsp_responder` and `ssl_ocsp_cache` against an `openssl ocsp` responder"
  - "Explain what Encrypted ClientHello hides and what `ssl_ech_file` (1.29.4) needs, and see that the node's OpenSSL 3.5 cannot do it"
  - "Compare client certificates and TLS to back ends in Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs"
sources:
  - title: "nginx: ssl_crl"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_crl
  - title: "nginx: ssl_ocsp"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_ocsp
  - title: "nginx: ssl_ech_file"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_ech_file
  - title: "nginx source: ngx_event_openssl_stapling.c (OCSP for client certificates)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_openssl_stapling.c
  - title: "nginx source: ngx_event_openssl.c (ssl_ech_file without ECH support)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_openssl.c
  - title: "nginx: CHANGES (1.29.7 CVE-2026-28755, 1.31.0 CVE-2026-40701, 1.29.4 ECH)"
    url: https://nginx.org/en/CHANGES
  - title: "ISRG: Ending OCSP Support in 2025"
    url: https://isrg.org/post/ending-ocsp/
  - title: "Apache httpd: mod_ssl"
    url: https://httpd.apache.org/docs/2.4/mod/mod_ssl.html
  - title: "HAProxy: client certificate authentication"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/security/authentication/client-certificate-authentication/
  - title: "HAProxy: enable TLS (TLS to servers)"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/security/ssl-tls/basics-enable-tls/
  - title: "Caddy: the tls directive (client_auth)"
    url: https://caddyserver.com/docs/caddyfile/directives/tls
  - title: "Caddy: reverse_proxy (the http transport's TLS options)"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Traefik: TLS options (clientAuth)"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/tls/tls-options/
  - title: "Traefik: ServersTransport"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/serverstransport/
  - title: "Envoy API: tls.proto (DownstreamTlsContext, UpstreamTlsContext)"
    url: https://github.com/envoyproxy/envoy/blob/main/api/envoy/extensions/transport_sockets/tls/v3/tls.proto
  - title: "Envoy API: common.proto (CertificateValidationContext)"
    url: https://github.com/envoyproxy/envoy/blob/main/api/envoy/extensions/transport_sockets/tls/v3/common.proto
  - title: "Cloudflare: client certificates (mTLS)"
    url: https://developers.cloudflare.com/ssl/client-certificates/
  - title: "Cloudflare: Authenticated Origin Pulls"
    url: https://developers.cloudflare.com/ssl/origin-configuration/authenticated-origin-pull/
  - title: "AWS: mutual TLS for Application Load Balancers"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/mutual-authentication.html
---

## Taking a certificate back

lin's laptop was stolen this morning, with `client-lin.key` on it. The certificate is valid for another year, and nginx will accept it all year: it checks the signature and the dates, and nothing in a certificate can say "no longer". The CA has to publish that separately, in one of two ways:

- a **certificate revocation list (CRL)**: a file, signed by the CA, listing the serial numbers it has revoked, with a date by which a new list will appear;
- **OCSP**, the Online Certificate Status Protocol: a server, the responder, that answers "good", "revoked" or "unknown" for one certificate at a time.

Both need the CA to remember what it issued. `nlab` keeps no records, so `openssl ca` will: it keeps a small database, `index.txt`, and signs lists from it. Fresh certificates first:

```console runnable
$ nlab cert admin.example.test; nlab client-cert ada; nlab client-cert lin
/home/learner/lab/certs/admin.example.test.crt and admin.example.test.key for admin.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
/home/learner/lab/certs/client-ada.crt and client-ada.key for CN=ada, signed by the lab CA /etc/nlab/ca/ca.crt
/home/learner/lab/certs/client-lin.crt and client-lin.key for CN=lin, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
mkdir -p ~/lab/ca
touch ~/lab/ca/index.txt
tee ~/lab/ca/ca.cnf > /dev/null <<'EOF'
# just enough for openssl ca to record, revoke and publish
[ ca ]
default_ca = lab

[ lab ]
database         = /home/learner/lab/ca/index.txt
default_md       = sha256
default_crl_days = 30
EOF
```

- **`[ ca ] default_ca = lab`**: `openssl ca` reads its settings from the section that `default_ca` names.
- **`database`**: the index file, empty to start with.
- **`default_md = sha256`**: the digest for signing the CRL.
- **`default_crl_days = 30`**: each CRL says the next one will come within 30 days.

Issuing certificates with `openssl ca` would need more settings; recording and revoking the ones `nlab` made needs only these.

```console runnable
$ openssl ca -config /home/learner/lab/ca/ca.cnf -cert /etc/nlab/ca/ca.crt -keyfile /etc/nlab/ca/ca.key -valid ~/lab/certs/client-ada.crt
Using configuration from /home/learner/lab/ca/ca.cnf
Adding Entry with serial number 5C0F6A0D2B6E9A1F44C1D0E5B7A3C2F1 to DB for /CN=ada
Database updated

$ openssl ca -config /home/learner/lab/ca/ca.cnf -cert /etc/nlab/ca/ca.crt -keyfile /etc/nlab/ca/ca.key -revoke ~/lab/certs/client-lin.crt
Using configuration from /home/learner/lab/ca/ca.cnf
Adding Entry with serial number 3A9B27C4E80D5F16B2A4C9D07E1F8853 to DB for /CN=lin
Revoking Certificate 3A9B27C4E80D5F16B2A4C9D07E1F8853.
Database updated

$ cat ~/lab/ca/index.txt
V	271116100000Z		5C0F6A0D2B6E9A1F44C1D0E5B7A3C2F1	unknown	/CN=ada
R	271116100000Z	261116101500Z	3A9B27C4E80D5F16B2A4C9D07E1F8853	unknown	/CN=lin
```
<!-- capture: the serials and dates vary -->

- **`-cert` and `-keyfile`**: the CA's certificate and key; the lab's key is readable by the learner for exactly this.
- **`-valid FILE`** adds a certificate to the database as valid; **`-revoke FILE`** marks it revoked, adding it first if needed.
- **`index.txt`**, one line per certificate, tab-separated: the status, `V` valid or `R` revoked; the expiry date; the revocation date, empty while valid; the serial number; the certificate's file name, `unknown` here; and the subject.

### A CRL, and ssl_crl

```console runnable
$ openssl ca -config /home/learner/lab/ca/ca.cnf -cert /etc/nlab/ca/ca.crt -keyfile /etc/nlab/ca/ca.key -gencrl -out ~/lab/ca/lab.crl
Using configuration from /home/learner/lab/ca/ca.cnf

$ openssl crl -in ~/lab/ca/lab.crl -noout -issuer -lastupdate -nextupdate; openssl crl -in ~/lab/ca/lab.crl -noout -text | grep -A1 'Serial Number'
issuer=O=nlab, CN=nlab lab CA
lastUpdate=Nov 16 10:20:00 2026 GMT
nextUpdate=Dec 16 10:20:00 2026 GMT
    Serial Number: 3A9B27C4E80D5F16B2A4C9D07E1F8853
        Revocation Date: Nov 16 10:15:00 2026 GMT
```
<!-- capture: the dates and the serial vary -->

- **`-gencrl -out FILE`**: sign a CRL of every `R` line, in PEM.
- **`lastUpdate`** and **`nextUpdate`**: when it was made, and the date by which a newer one is due. After `nextUpdate`, OpenSSL treats the list as expired.
- **`Serial Number`**: lin's, with the time it was revoked.

[`ssl_crl`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_crl) `file;` (0.8.7), in `http` and `server`, "Specifies a file with revoked certificates (CRL) in the PEM format used to verify client certificates. When using intermediate certificates, their CRLs should be specified in the same file."

```sh runnable
sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name admin.example.test;
    ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;

    ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    ssl_verify_client       on;
    ssl_crl                 /home/learner/lab/ca/lab.crl;

    error_page 495 496 =403 @refused;
    default_type text/plain;

    location / {
        return 200 "hello $ssl_client_s_dn\n";
    }

    location @refused {
        return 403 "refused: $ssl_client_verify\n";
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --cert ~/lab/certs/client-lin.crt --key ~/lab/certs/client-lin.key https://admin.example.test/ 2>/dev/null | grep -q refused || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in ada lin; do printf '%-4s ' $u; curl -sS -m 10 --cert ~/lab/certs/client-$u.crt --key ~/lab/certs/client-$u.key https://admin.example.test/; done
ada  hello CN=ada
lin  refused: FAILED:certificate revoked
```

lin's certificate verified in every other way, and is refused. Three things to know before relying on it:

- **nginx reads the file at start and reload.** A new CRL means a reload; until then the old list is in force.
- **A CRL expires.** Once `nextUpdate` has passed, verification fails with `CRL has expired`, for every client, not only the revoked ones. Make a new list well before then, on a timer, and reload.
- **Every CA in the chain needs its CRL in the same file.** With `ssl_crl` set, nginx asks OpenSSL to check the whole chain, so a client certificate issued through the team CA of [the first lesson](client-certificates) would fail with `unable to get certificate CRL` until the team CA's own list is added to the file. One CRL from the lab CA covers this lesson's certificates, which the lab CA signed itself.

The same directive checks the other direction: [`proxy_ssl_crl`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_crl) `file;` (1.7.0) is a CRL for the back ends' certificates when `proxy_ssl_verify` is on, and `uwsgi_ssl_crl`, `grpc_ssl_crl` and the stream proxy's `proxy_ssl_crl` are its twins.

## Live answers: OCSP

A CRL is as fresh as its last reload. OCSP asks at the moment of the connection. `openssl ocsp` can be the lab's responder, answering from the same `index.txt`. A small script starts it, and starts it again when the index changes:

```sh runnable
tee ~/lab/ca/responder.sh > /dev/null <<'EOF'
# run with sh: (re)start the lab's OCSP responder on port 8888, answering from index.txt
pkill -x -u learner openssl
i=0; while ss -Hltn '( sport = :8888 )' | grep -q . && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
cd /home/learner/lab/ca || exit 1
setsid openssl ocsp -index index.txt -port 8888 -rsigner /etc/nlab/ca/ca.crt -rkey /etc/nlab/ca/ca.key -CA /etc/nlab/ca/ca.crt -nmin 5 -ignore_err > ocsp.log 2>&1 < /dev/null &
i=0; until ss -Hltn '( sport = :8888 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
echo "OCSP responder on http://127.0.0.1:8888/"
EOF
```

- **`pkill -x -u learner openssl`**: stop any responder already running, every process of the learner's named exactly `openssl`; the loop waits until the port is free.
- **`openssl ocsp -index index.txt -port 8888`**: answer OCSP requests on port 8888, on every address, from the database.
- **`-rsigner` and `-rkey`**: the certificate and key that sign the answers, the CA's own here; **`-CA`**: the CA whose certificates it answers for. A question about another CA's certificate gets `unknown`.
- **`-nmin 5`**: each answer is valid for five minutes, its `nextUpdate`; **`-ignore_err`**: keep running after a malformed request.
- **`setsid ... &`**: in the background, in its own session, so it outlives the terminal.

The responder reads the index again when the file changes, but only notices between requests, so the first answer after a change can still be the old one. Restarting it after every change is simpler. A certificate the CA never recorded, kim's, will be `unknown`:

```console runnable
$ nlab client-cert kim; sh ~/lab/ca/responder.sh
/home/learner/lab/certs/client-kim.crt and client-kim.key for CN=kim, signed by the lab CA /etc/nlab/ca/ca.crt
OCSP responder on http://127.0.0.1:8888/

$ for u in ada lin kim; do openssl ocsp -issuer /etc/nlab/ca/ca.crt -cert ~/lab/certs/client-$u.crt -url http://127.0.0.1:8888/ -CAfile /etc/nlab/ca/ca.crt 2>/dev/null | head -n 1; done
/home/learner/lab/certs/client-ada.crt: good
/home/learner/lab/certs/client-lin.crt: revoked
/home/learner/lab/certs/client-kim.crt: unknown
```

- **`openssl ocsp -issuer CA -cert CERT -url URL`**: the client side, asking about one certificate; **`-CAfile`** checks the answer's signature. Its first line is the status; `head -n 1` drops the dates after it.

### ssl_ocsp

| Directive | Default | Since | Does |
| --- | --- | --- | --- |
| `ssl_ocsp on \| off \| leaf;` | `off` | 1.19.0 | "Enables OCSP validation of the client certificate chain. The `leaf` parameter enables validation of the client certificate only." It needs `ssl_verify_client` `on` or `optional` |
| `ssl_ocsp_responder url;` | the URL in the certificate | 1.19.0 | "Overrides the URL of the OCSP responder specified in the “Authority Information Access” certificate extension"; "Only “http://” OCSP responders are supported" |
| `ssl_ocsp_cache off \| shared:name:size;` | `off` | 1.19.0 | a cache of answers "shared between all worker processes"; several servers may share one by name |

All three work in `http` and `server`. A certificate says where its CA's responder is in its Authority Information Access extension; the lab's certificates have none, so nginx must be told with `ssl_ocsp_responder`, or it fails every certificate with `no OCSP responder URL in certificate` in the error log.

```console runnable
$ sudo sed -i 's|    ssl_crl                 /home/learner/lab/ca/lab.crl;|    ssl_ocsp                on;\n    ssl_ocsp_responder      http://127.0.0.1:8888/;\n    ssl_ocsp_cache          shared:ocsp:1m;|' /etc/nginx/conf.d/admin.conf; grep ocsp /etc/nginx/conf.d/admin.conf
    ssl_ocsp                on;
    ssl_ocsp_responder      http://127.0.0.1:8888/;
    ssl_ocsp_cache          shared:ocsp:1m;

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --cert ~/lab/certs/client-kim.crt --key ~/lab/certs/client-kim.key https://admin.example.test/ 2>/dev/null | grep -q unknown || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in ada lin kim; do printf '%-4s ' $u; curl -sS -m 10 --cert ~/lab/certs/client-$u.crt --key ~/lab/certs/client-$u.key https://admin.example.test/; done
ada  hello CN=ada
lin  refused: FAILED:certificate revoked
kim  refused: FAILED:certificate status unknown
```

- **The `sed`** swaps the `ssl_crl` line for three OCSP lines.
- **kim** is refused although the lab CA signed the certificate: OCSP says only `good` is good.

What OCSP changes:

- **Revocation is live.** Revoke, restart the responder, and the next new answer refuses the certificate, with no reload. The cache delays that: a cached `good` stays until the answer's `nextUpdate`, five minutes here, or an hour when the responder sets none. Without a cache, every handshake with a client certificate waits for the responder.
- **The responder is now in the path.** If it is down or slow, nginx cannot learn the status, and refuses with `FAILED:certificate status request failed`: no responder, no logins. Run it like any other critical service.
- **A responder by host name needs a `resolver`**, as the module's example shows: `ssl_verify_client on; ssl_ocsp on; resolver 192.0.2.1;`. An address, as here, needs none.
- **`leaf`** asks only about the client's own certificate; **`on`** asks about every CA in its chain too, each at its own responder.
- **It does not mix with `optional_no_ca`**: `nginx -t` refuses `"ssl_ocsp" is incompatible with "ssl_verify_client optional_no_ca"`.

Two security fixes touched this code recently: CVE-2026-40701, fixed in 1.31.0, "use-after-free might occur during DNS server response processing if the "ssl_ocsp" directive was used", and CVE-2026-28755, fixed in 1.29.7, "SSL handshake might succeed despite OCSP rejecting a client certificate in the stream module". 1.31.8 has both fixes.

The same protocol works the other way round for the server's own certificate: nginx fetches its CA's answer and staples it to the handshake, which [[certificates-and-acme]] covers.

### Public CAs are leaving OCSP

Let's Encrypt, the largest public CA, announced in December 2024 that it would end OCSP "primarily because it represents a considerable risk to privacy on the Internet": a responder learns which certificates, and so which sites, people use. Its responders went off on August 6, 2025. It publishes revocation only in CRLs now. For client certificates this changes little, since they come from a private CA like the lab's, and whether that CA runs a responder is up to whoever runs the CA.

### Stream and mail

The stream module checks client certificates with the same directives, in `stream` and `server`: `ssl_verify_client`, `ssl_client_certificate`, `ssl_trusted_certificate`, `ssl_verify_depth`, `ssl_crl`, and since 1.27.2 `ssl_ocsp`, `ssl_ocsp_responder` and `ssl_ocsp_cache`. The mail module has `ssl_verify_client`, `ssl_client_certificate`, `ssl_trusted_certificate`, `ssl_verify_depth` and `ssl_crl`, and passes the result to the authentication server, as [the first lesson](client-certificates) showed.

## Encrypted ClientHello

TLS 1.3 encrypts the certificates and everything after the first message. The first message, the ClientHello, still goes in the clear, and in it the SNI: anyone on the path, a coffee shop's Wi-Fi, an ISP, a national firewall, can read which site a connection is for, even though they cannot read the traffic.

**Encrypted ClientHello**, ECH (RFC 9849), closes that gap. The server publishes a public key in an `ECHConfig`, usually in its DNS `HTTPS` record. The client encrypts its real ClientHello, the inner one with the real SNI and ALPN, under that key, and wraps it in an outer ClientHello whose SNI is a public name the server chose, often one shared by every site at the same provider. An observer sees only the public name. The server decrypts the inner hello and goes on with it. If it cannot, a stale key say, it completes the handshake as the public name and sends the client current keys to retry with.

What it does not hide: the server's IP address, the public name, and the sizes and timing of the traffic. A site alone on its own address gains little, since the address gives it away; ECH helps most where many sites share addresses, at a CDN or a large host. The DNS lookup must be private too, over DNS over HTTPS or TLS, or the question gives the name away.

nginx 1.29.4 added [`ssl_ech_file`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_ech_file) `file;`, in `http` and `server` (and in the stream module): it "Specifies a file with encrypted ClientHello configuration (ECHConfig) in the PEM format used to enable TLS 1.3 ECH in shared mode." Shared mode means nginx is both ends: it decrypts the inner hello and serves the site itself. Two variables report on it, both since 1.29.4:

- **`$ssl_ech_status`**: "the result of TLS 1.3 ECH processing: “FAILED”, “BACKEND”, “GREASE”, “SUCCESS”, or “NOT_TRIED”";
- **`$ssl_ech_outer_server_name`**: "the public server name requested through SNI if TLS 1.3 ECH was accepted, otherwise """.

The catch is on the page: "The directive is supported when using OpenSSL 4.0 or higher", and the variable is empty with older ones. The node has:

```console runnable
$ openssl version
OpenSSL 3.5.5 27 Jan 2026

$ curl -V | grep -q ECH && echo "this curl has ECH" || echo "no ECH in this curl"
no ECH in this curl
```
<!-- capture: the exact OpenSSL version string -->

- **`curl -V`** lists curl's features; `ECH` is one of them when curl is built for it.

Neither nginx nor curl here can do ECH, and nginx says so when the directive appears:

```sh runnable
nlab cert static.example.test > /dev/null
sudo tee /etc/nginx/conf.d/ech.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name static.example.test;
    ssl_certificate     /home/learner/lab/certs/static.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/static.example.test.key;
    ssl_ech_file        /etc/nginx/ech/example.test.pem;
}
EOF
```

```console runnable
$ sudo nginx -t; sudo rm /etc/nginx/conf.d/ech.conf
nginx: [warn] "ssl_ech_file" is not supported on this platform, ignored
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

The file does not even exist: built against OpenSSL 3.5, nginx has no ECH code to open it with, warns, and goes on. Trying ECH end to end needs nginx built against OpenSSL 4.0, an ECHConfig and key made with it, a DNS `HTTPS` record or a client that takes the config directly, and a client with ECH turned on; none of that is on the node. 1.29.5 lowered the log level of the `ech_required` error, the alert a client sends when the server turns its ECH down, so it no longer fills logs.

## How others do it

| Product | Clients must show a certificate | Back ends verified | Certificate to back ends |
| --- | --- | --- | --- |
| nginx | `ssl_verify_client on;` with `ssl_trusted_certificate`; `ssl_crl`, `ssl_ocsp` | off by default; `proxy_ssl_verify on;`, `proxy_ssl_trusted_certificate`, `proxy_ssl_name` | `proxy_ssl_certificate` and `_key`, variables allowed |
| Apache httpd | `SSLVerifyClient require` with `SSLCACertificateFile`; `SSLCARevocationFile`, `SSLOCSPEnable` | `SSLProxyEngine on`; `SSLProxyVerify require` (default `none`) with `SSLProxyCACertificateFile`; `SSLProxyCheckPeerName` | `SSLProxyMachineCertificateFile` |
| HAProxy | `bind :443 ssl crt site.pem verify required ca-file ca.crt crl-file revoked.crl` | `server web1 10.0.0.5:443 ssl verify required ca-file /myca.pem`, with `sni` | `crt client.pem` on the `server` line |
| Caddy | `tls { client_auth { mode require_and_verify; trust_pool file ca.crt } }` | `https://` upstreams are verified, by default against the system's CAs; `tls_trust_pool`, `tls_server_name` | `tls_client_auth cert key` in `transport http` |
| Traefik | a TLS option with `clientAuth`: `caFiles` and `clientAuthType: RequireAndVerifyClientCert` | verified by default (`insecureSkipVerify: false`); `rootCAs`, `serverName`, `spiffe` in a `serversTransport` | `certificates` in the `serversTransport` |
| Envoy | `require_client_certificate: true` with a validation context's `trusted_ca` | an `UpstreamTlsContext`; not verified until `trusted_ca` is set; `sni`, `auto_sni_san_validation`, SAN matchers | `tls_certificates` in the upstream context |
| CDNs | mTLS at the edge (Cloudflare, AWS ALB) | the CDN connects to your origin | Authenticated Origin Pulls |

When you would pick it:

- **Apache httpd** when a part of a site needs certificates and the rest must not ask: `SSLVerifyClient` works per directory, where it "forces a SSL renegotiation with the reconfigured client verification level after the HTTP request was read", something nginx cannot do. Its `SSL_CLIENT_*` environment variables hand the identity to CGI and PHP directly. Mind its `SSLVerifyDepth`: "the default depth of 1 means the client certificate can be self-signed or has to be signed by a CA which is directly known to the server", the old way of counting, not OpenSSL 3's.
- **HAProxy** when everything should be on two lines: `verify`, `ca-file` and `crl-file` on the `bind` line, the same words on `server` lines, `ssl_c_verify` and the other `ssl_c_*` fetches in ACLs, and `crt-ignore-err` to answer certificate errors with a rule of your own instead of a failed handshake. It treats TCP and HTTP alike.
- **Caddy** for safe defaults: an `https://` upstream is verified unless `tls_insecure_skip_verify` is written, the opposite of nginx, and `client_auth` has four clear modes, `request`, `require`, `verify_if_given` and `require_and_verify`.
- **Traefik** in container platforms, where routes come from labels; its `serversTransport` verifies by default and can check SPIFFE IDs (`spiffe` with `ids` or `trustDomain`) instead of host names.
- **Envoy**, and the service meshes built on proxies like it, when every service talks to every other over mutual TLS: identities are URIs in the certificates' SANs, SPIFFE-style, matched with `match_typed_subject_alt_names`, and a control plane issues and rotates short-lived certificates automatically. That is this module's hop-by-hop setup, automated. Note its default too: "If not specified and a peer certificate is presented it will not be verified."
- **A CDN** to check device or API client certificates at the edge: Cloudflare with a CA it manages, or your own on Enterprise plans, the result in `cf.tls_client_auth.cert_verified` for rules; an AWS Application Load Balancer either passes the certificate on in `X-Amzn-Mtls-Clientcert` or verifies it against a trust store and sends the subject, issuer and serial in `X-Amzn-Mtls-Clientcert-*` headers. Toward your origin, **Authenticated Origin Pulls** is the CDN presenting a client certificate, which your nginx checks with `ssl_verify_client`. Cloudflare's global certificate is shared by all its customers, so it proves only that the request came through Cloudflare, anyone's Cloudflare; use a zone-level or per-hostname certificate of your own to know it came through yours.

```mistakes
- **Thinking a certificate can be withdrawn without a CRL or OCSP.** Until nginx is told, a stolen certificate works until it expires.
- **Updating the CRL file and not reloading.** nginx reads it at start and reload.
- **Letting the CRL expire.** After `nextUpdate`, every client is refused, not only the revoked ones.
- **An intermediate CA without its CRL in the same file.** Its certificates fail with `unable to get certificate CRL`.
- **`ssl_ocsp` with lab-style certificates and no `ssl_ocsp_responder`.** Without an AIA URL, every certificate fails.
- **Treating the OCSP responder as optional.** If it is down, clients are refused.
- **Expecting ECH from OpenSSL 3.5.** `ssl_ech_file` needs OpenSSL 4.0; with older ones nginx warns and ignores it.
```

## Practice

```quiz
id: ro-crl-reload
question: "You revoke a certificate and write a new CRL over the file `ssl_crl` names. When does nginx refuse the certificate?"
options:
  - "Immediately"
  - text: "After the next reload, when nginx reads the file again"
    correct: true
  - "At the CRL's nextUpdate"
  - "Never: ssl_crl is read only at the first start"
explain: "OCSP is the way to take effect without a reload."
```

```quiz
id: ro-crl-expired
question: "The CRL in `ssl_crl` passed its nextUpdate an hour ago. What happens to clients with valid, unrevoked certificates?"
options:
  - "Nothing; only revoked certificates are affected"
  - text: "They are refused too: verification fails with CRL has expired"
    correct: true
  - "nginx stops checking the CRL"
  - "nginx fetches a new CRL"
explain: "Generate CRLs on a schedule well inside their lifetime, and reload."
```

```quiz
id: ro-unknown
question: "With `ssl_ocsp on;`, a client presents a certificate the CA signed but never recorded, so the responder answers unknown. What does `$ssl_client_verify` say?"
options:
  - "SUCCESS"
  - "NONE"
  - text: "FAILED:certificate status unknown"
    correct: true
  - "FAILED:certificate revoked"
explain: "Only good passes; unknown and revoked fail, and so does a responder that cannot be reached."
```

```quiz
id: ro-responder
question: "The lab's certificates have no Authority Information Access extension. What must the configuration add for `ssl_ocsp on;` to work?"
options:
  - "ssl_ocsp leaf;"
  - text: "ssl_ocsp_responder with the responder's http:// URL"
    correct: true
  - "ssl_ocsp_cache"
  - "ssl_crl"
explain: "Only http:// responders are supported, and a host name also needs a resolver."
```

```quiz
id: ro-leaf
question: "What is the difference between `ssl_ocsp on;` and `ssl_ocsp leaf;`?"
options:
  - text: "on asks about the client's certificate and every CA in its chain; leaf asks about the client's certificate only"
    correct: true
  - "leaf answers from the cache only"
  - "leaf works without ssl_verify_client"
  - "There is none; leaf is an old name for on"
explain: "Each CA's certificate is asked about at its own responder, so on needs every responder in the chain up."
```

```quiz
id: ro-cache
question: "`ssl_ocsp_cache shared:ocsp:1m;` holds a good answer for ada's certificate, valid for five minutes, cached a minute ago. You revoke it and restart the responder. When is ada refused?"
options:
  - "At once"
  - text: "When the cached answer's nextUpdate passes, up to four minutes from now"
    correct: true
  - "After the next reload"
  - "Never, until the cache is full"
explain: "The cache trades freshness for fewer trips to the responder; the responder's answer lifetime sets the delay."
```

```quiz
id: ro-ech
question: "What does Encrypted ClientHello hide from someone watching the network?"
options:
  - "The server's IP address"
  - text: "The real server name and the rest of the inner ClientHello; they see only the public name"
    correct: true
  - "The amount of data sent"
  - "Nothing that TLS 1.3 did not already hide"
explain: "The address, the public name and the traffic's sizes and timing stay visible."
```

```quiz
id: ro-ech-node
question: "On the node, nginx 1.31.8 with OpenSSL 3.5, a server has `ssl_ech_file` pointing at a file that does not exist. What does `nginx -t` do?"
options:
  - "Fails: the file cannot be opened"
  - text: "Warns that \"ssl_ech_file\" is not supported on this platform, ignores it, and passes"
    correct: true
  - "Enables ECH with a generated key"
  - "Fails: unknown directive"
explain: "The directive needs OpenSSL 4.0; without ECH support nginx never opens the file."
```

```task
id: ro-revoke-lin
title: Revoke lin with a CRL
goal: |
  `https://shop.example.test/` requires a client certificate from the lab CA and answers `shop for CN=...`; a refused certificate gets `refused: ...` with the reason. The setup made client certificates for ada and lin in `~/lab/certs`, and a CA database for the lab CA in `~/lab/task-ca`, with the configuration `~/lab/task-ca/ca.cnf`. Use it with `-cert /etc/nlab/ca/ca.crt -keyfile /etc/nlab/ca/ca.key`.

  lin's key has leaked. Revoke `~/lab/certs/client-lin.crt` in that database, write a CRL to `~/lab/task-ca/lab.crl`, and make nginx refuse lin's certificate with it, in `/etc/nginx/conf.d/shop.conf`. ada must still get in. Reload.
setup: |
  nlab cert shop.example.test > /dev/null
  nlab client-cert ada > /dev/null
  nlab client-cert lin > /dev/null
  rm -rf /home/learner/lab/task-ca
  mkdir -p /home/learner/lab/task-ca
  touch /home/learner/lab/task-ca/index.txt
  tee /home/learner/lab/task-ca/ca.cnf > /dev/null <<'EOF'
  [ ca ]
  default_ca = lab

  [ lab ]
  database         = /home/learner/lab/task-ca/index.txt
  default_md       = sha256
  default_crl_days = 30
  EOF
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;

      ssl_trusted_certificate /etc/nlab/ca/ca.crt;
      ssl_verify_client       on;

      error_page 495 496 =403 @refused;
      default_type text/plain;

      location / {
          return 200 "shop for $ssl_client_s_dn\n";
      }

      location @refused {
          return 403 "refused: $ssl_client_verify\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`openssl ca -config /home/learner/lab/task-ca/ca.cnf -cert /etc/nlab/ca/ca.crt -keyfile /etc/nlab/ca/ca.key -revoke /home/learner/lab/certs/client-lin.crt`"
  - "The same with `-gencrl -out /home/learner/lab/task-ca/lab.crl` writes the list."
  - "`ssl_crl /home/learner/lab/task-ca/lab.crl;` in the server, then test and reload."
checks:
  - name: lin is refused as revoked
    run: curl -sS -m 10 --cert /home/learner/lab/certs/client-lin.crt --key /home/learner/lab/certs/client-lin.key https://shop.example.test/ 2>&1
    expect: "refused: FAILED:certificate revoked"
    within: 30
  - name: ada still gets in
    run: curl -sS -m 10 --cert /home/learner/lab/certs/client-ada.crt --key /home/learner/lab/certs/client-ada.key https://shop.example.test/ 2>&1
    expect: "shop for CN=ada"
  - name: the CRL lists lin's serial and nginx uses it
    run: |
      s=$(openssl x509 -in /home/learner/lab/certs/client-lin.crt -noout -serial | cut -d= -f2); n=$(openssl crl -in /home/learner/lab/task-ca/lab.crl -noout -text 2>/dev/null | grep -c "Serial Number: $s"); f=$(sudo nginx -T 2>/dev/null | grep -E '^[[:space:]]*ssl_crl[[:space:]]' | sed 's/^[[:space:]]*//; s/[[:space:]]\{1,\}/ /g' | sort -u); echo "lin in the CRL: $n; ${f:-no ssl_crl}"
    expect: "lin in the CRL: 1; ssl_crl /home/learner/lab/task-ca/lab.crl;"
solution: |
  openssl ca -config /home/learner/lab/task-ca/ca.cnf -cert /etc/nlab/ca/ca.crt -keyfile /etc/nlab/ca/ca.key -revoke /home/learner/lab/certs/client-lin.crt
  openssl ca -config /home/learner/lab/task-ca/ca.cnf -cert /etc/nlab/ca/ca.crt -keyfile /etc/nlab/ca/ca.key -gencrl -out /home/learner/lab/task-ca/lab.crl
  sudo sed -i 's|    ssl_verify_client       on;|    ssl_verify_client       on;\n    ssl_crl                 /home/learner/lab/task-ca/lab.crl;|' /etc/nginx/conf.d/shop.conf
  sudo nginx -t && sudo nginx -s reload
```
