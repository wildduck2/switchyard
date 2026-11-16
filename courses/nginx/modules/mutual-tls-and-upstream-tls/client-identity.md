---
id: client-identity
title: "Who the client is: variables, headers and optional checks"
summary: "A verified certificate is an identity, and nginx puts every part of it in a variable: subject, issuer, serial, fingerprint, dates, the certificate itself. Read them all and match them to openssl's view, pass them to a back end in headers a client cannot forge, make certificates optional and enforce them per location, authorise by name with a map, let something else do the verifying with optional_no_ca, and know when nginx answers 421 and why CVE-2025-23419 mattered."
minutes: 40
objectives:
  - "Read `$ssl_client_verify`, `$ssl_client_s_dn`, `$ssl_client_i_dn`, `$ssl_client_serial`, `$ssl_client_fingerprint`, `$ssl_client_v_start`, `$ssl_client_v_end` and `$ssl_client_v_remain`, and match them to `openssl x509`"
  - "Choose between `$ssl_client_escaped_cert`, `$ssl_client_raw_cert` and the deprecated `$ssl_client_cert` to pass the certificate on"
  - "Pass the identity to a back end with `proxy_set_header`, and explain why a client cannot forge a header nginx sets"
  - "Make certificates optional with `ssl_verify_client optional` and require them in one location"
  - "Authorise verified clients by subject with a `map`"
  - "Explain what `optional_no_ca` checks and what it leaves to someone else"
  - "Explain the 421 answer when SNI and Host differ on a server that checks client certificates, and CVE-2025-23419"
sources:
  - title: "nginx: ngx_http_ssl_module embedded variables"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#variables
  - title: "nginx: ssl_verify_client"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_verify_client
  - title: "nginx: proxy_set_header"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_header
  - title: "nginx: Module ngx_http_map_module"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html
  - title: "nginx: CHANGES (1.27.4, CVE-2025-23419)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_http_request.c (421 for a server name that differs from SNI)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c
  - title: "Apache httpd: mod_ssl, SSLVerifyClient optional_no_ca"
    url: https://httpd.apache.org/docs/2.4/mod/mod_ssl.html
---

## Every $ssl_client_ variable

One certificate covering three names this time, two client certificates, and a page that prints every variable:

```console runnable
$ nlab cert admin.example.test api.example.test www.example.test
/home/learner/lab/certs/admin.example.test.crt and admin.example.test.key for admin.example.test api.example.test www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt

$ nlab client-cert ada; nlab client-cert lin
/home/learner/lab/certs/client-ada.crt and client-ada.key for CN=ada, signed by the lab CA /etc/nlab/ca/ca.crt
/home/learner/lab/certs/client-lin.crt and client-lin.key for CN=lin, signed by the lab CA /etc/nlab/ca/ca.crt
```

`nlab cert` with several names makes one certificate with all of them in its subject alternative names, in files named after the first.

```sh runnable
sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name admin.example.test;
    ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;

    ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    ssl_verify_client       on;

    default_type text/plain;

    location = /whoami {
        return 200 "verify       $ssl_client_verify
s_dn         $ssl_client_s_dn
i_dn         $ssl_client_i_dn
s_dn_legacy  $ssl_client_s_dn_legacy
i_dn_legacy  $ssl_client_i_dn_legacy
serial       $ssl_client_serial
fingerprint  $ssl_client_fingerprint
v_start      $ssl_client_v_start
v_end        $ssl_client_v_end
v_remain     $ssl_client_v_remain
sigalg       $ssl_client_sigalg
";
    }

    location = /cert {
        return 200 "$ssl_client_escaped_cert\n";
    }
}
EOF
```

A quoted string in nginx's configuration may run over several lines, and the newlines are part of it: the page comes out one variable per line.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://admin.example.test/whoami 2>/dev/null | grep -q '^verify' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://admin.example.test/whoami
verify       SUCCESS
s_dn         CN=ada
i_dn         CN=nlab lab CA,O=nlab
s_dn_legacy  /CN=ada
i_dn_legacy  /O=nlab/CN=nlab lab CA
serial       5C0F6A0D2B6E9A1F44C1D0E5B7A3C2F1
fingerprint  2f3cb0b1a4c86e0d5c2b9a17e3f40d6c88a1b5e2
v_start      Nov 16 10:00:00 2026 GMT
v_end        Nov 16 10:00:00 2027 GMT
v_remain     364
sigalg       ecdsa_secp256r1_sha256
```
<!-- capture: the serial, fingerprint and dates vary per certificate; v_remain is 364 for a 365-day certificate made minutes ago; the sigalg name for an EC P-256 client key in TLS 1.3 -->

The variables, from the module page:

| Variable | Holds | Since |
| --- | --- | --- |
| `$ssl_client_verify` | "the result of client certificate verification: “SUCCESS”, “FAILED:reason”, and “NONE” if a certificate was not present" | the reason 1.11.7 |
| `$ssl_client_s_dn` | the subject's distinguished name, "according to RFC 2253" | 1.11.6 |
| `$ssl_client_i_dn` | the issuer's distinguished name, RFC 2253 | 1.11.6 |
| `$ssl_client_s_dn_legacy`, `$ssl_client_i_dn_legacy` | the same in the older slash format; "Prior to version 1.11.6, the variable name was $ssl_client_s_dn" | 1.11.6 |
| `$ssl_client_serial` | "the serial number of the client certificate", in hexadecimal | |
| `$ssl_client_fingerprint` | "the SHA1 fingerprint of the client certificate" | 1.7.1 |
| `$ssl_client_v_start`, `$ssl_client_v_end` | the start and end dates | 1.11.7 |
| `$ssl_client_v_remain` | "the number of days until the client certificate expires" | 1.11.7 |
| `$ssl_client_sigalg` | the signature algorithm of the client's certificate, by its IANA TLS name; needs OpenSSL 3.5, which the node has, and "is available only for new sessions" | 1.29.3 |
| `$ssl_client_raw_cert` | the certificate in PEM, as it is | |
| `$ssl_client_escaped_cert` | the certificate in PEM, URL-encoded | 1.13.5 |
| `$ssl_client_cert` | the PEM with a tab before every line but the first, for a header; "deprecated" in favour of `$ssl_client_escaped_cert` | |

Line by line:

- **`s_dn CN=ada`** and **`i_dn CN=nlab lab CA,O=nlab`**: RFC 2253 writes the most specific part first, joined by commas without spaces. The legacy form, **`/O=nlab/CN=nlab lab CA`**, goes the other way with slashes; old back ends that parse it want the `_legacy` variables.
- **`v_remain 364`**: whole days left, rounded down, so a 365-day certificate made a few minutes ago has 364. Under a day left reads 0. A back end or a log line can warn about certificates that are about to expire.
- **`sigalg ecdsa_secp256r1_sha256`**: how the client signed the handshake. Empty on a resumed session, as the page says.

The serial, fingerprint and dates are the certificate's, and openssl prints the same values its own way:

```console runnable
$ openssl x509 -in ~/lab/certs/client-ada.crt -noout -serial -fingerprint -sha1 -startdate -enddate
serial=5C0F6A0D2B6E9A1F44C1D0E5B7A3C2F1
sha1 Fingerprint=2F:3C:B0:B1:A4:C8:6E:0D:5C:2B:9A:17:E3:F4:0D:6C:88:A1:B5:E2
notBefore=Nov 16 10:00:00 2026 GMT
notAfter=Nov 16 10:00:00 2027 GMT

$ a=$(curl -sS -m 10 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://admin.example.test/whoami | awk '$1 == "fingerprint" {print $2}'); b=$(openssl x509 -in ~/lab/certs/client-ada.crt -noout -fingerprint -sha1 | cut -d= -f2 | tr -d : | tr A-F a-f); [ "$a" = "$b" ] && echo "the same fingerprint"
the same fingerprint
```
<!-- capture: the values match the /whoami page above -->

- **`-serial`**, **`-fingerprint -sha1`**, **`-startdate`**, **`-enddate`**: the serial in the same hexadecimal, the SHA-1 digest of the whole certificate, and the validity dates.
- **`awk '$1 == "fingerprint" {print $2}'`** picks the value from the page; **`cut -d= -f2 | tr -d : | tr A-F a-f`** turns openssl's `AA:BB:...` into nginx's lowercase hexadecimal without colons.

And the certificate itself, ready for a header:

```console runnable
$ curl -sS -m 10 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://admin.example.test/cert | head -c 64; echo
-----BEGIN%20CERTIFICATE-----%0AMIIBtzCCAV6gAwIBAgIQXA9qDStumh9EwdDlt6
```
<!-- capture: the base64 after %0A varies -->

`$ssl_client_raw_cert` is the PEM with its newlines, which cannot go in a header line. `$ssl_client_escaped_cert` percent-encodes the space and the newlines (`%20`, `%0A`) and the base64's `+`, `/` and `=`, so it fits in one header value and any URL decoder gives the PEM back. `$ssl_client_cert` was the old way, with tabs as header continuation lines, which HTTP no longer allows.

## Passing the identity to a back end

A back end behind nginx never sees the TLS handshake, only what nginx sends it. So nginx passes the identity in request headers:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name admin.example.test;
    ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;

    ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    ssl_verify_client       on;

    location / {
        proxy_pass http://127.0.0.1:8081;
        proxy_set_header X-Client-Verify $ssl_client_verify;
        proxy_set_header X-Client-DN     $ssl_client_s_dn;
        proxy_set_header X-Client-Cert   $ssl_client_escaped_cert;
    }
}
EOF
```

- **`proxy_set_header NAME VALUE;`** adds a header to the request nginx sends to app1. The names are yours to choose; `X-Client-` is a common prefix, and the back end must agree on them.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://admin.example.test/orders 2>/dev/null | grep -q X-Client || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://admin.example.test/orders | jq -r '.headers | to_entries[] | select(.key | startswith("X-Client")) | "\(.key): \(.value[0:40])"'
X-Client-Verify: SUCCESS
X-Client-DN: CN=ada
X-Client-Cert: -----BEGIN%20CERTIFICATE-----%0AMIIBtzCCA
```

- **`jq -r '.headers | to_entries[] | select(...) | ...'`**: labapp's JSON lists the headers it received; this keeps those whose name starts with `X-Client` and prints each as `name: value`, the value cut to 40 characters with `.value[0:40]`.

The back end can turn the header back into a certificate and read anything in it:

```console runnable
$ curl -sS -m 10 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://admin.example.test/orders | jq -r '.headers["X-Client-Cert"]' | python3 -c 'import sys, urllib.parse; print(urllib.parse.unquote(sys.stdin.read().strip()))' | openssl x509 -noout -subject -issuer
subject=CN=ada
issuer=O=nlab, CN=nlab lab CA
```

- **`urllib.parse.unquote`** undoes the percent-encoding, as any back end's URL decoder would, and **`openssl x509`** reads the PEM that comes out.

### A client cannot forge a header nginx sets

The back end now believes `X-Client-DN`. What if a client sends one?

```console runnable
$ curl -sS -m 10 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key -H 'X-Client-DN: CN=root' -H 'X-Client-Role: admin' https://admin.example.test/orders | jq -r '.headers["X-Client-DN"], .headers["X-Client-Role"]'
CN=ada
admin
```

- **`X-Client-DN: CN=ada`**: nginx dropped the client's header and sent its own. Every header named in a `proxy_set_header` is left out of the client's headers, whatever value nginx gives it, even an empty one.
- **`X-Client-Role: admin`**: nginx sets no such header, so the client's went through untouched, like every other header.

So the rule for identity headers: nginx sets every one the back end trusts, on every request. A header with an empty value is not sent at all, which is how `proxy_set_header X-Client-Role "";` removes one, and how a request without a certificate reaches the back end without `X-Client-DN`. The back end in turn must accept requests only from nginx: listening on 127.0.0.1 as here, on a private network, or, better, demanding nginx's own client certificate, which [Mutual TLS to back ends](mtls-to-back-ends) sets up.

## Optional certificates, required per location

`ssl_verify_client` has no `location` context. To keep a site open and ask for certificates in one part of it, make them optional and decide in the location:

```sh runnable
sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name admin.example.test;
    ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;

    ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    ssl_verify_client       optional;

    proxy_set_header X-Client-DN $ssl_client_s_dn;

    location /admin/ {
        if ($ssl_client_verify = NONE) {
            return 403 "the admin area needs a client certificate\n";
        }
        proxy_pass http://127.0.0.1:8081;
    }

    location / {
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

- **`ssl_verify_client optional;`** "requests the client certificate and verifies it if the certificate is present" (0.8.7). No certificate is fine; `$ssl_client_verify` is then `NONE`.
- **`if ($ssl_client_verify = NONE) { return 403 ...; }`**: in `/admin/`, a request without a certificate gets 403. The test does not need to look for failures: with `optional`, a certificate that fails verification never reaches a location, as the next commands show. An `if` that only returns is one of the safe uses of `if` in a location.
- **`proxy_set_header` at server level**: both locations inherit it, since neither has a `proxy_set_header` of its own. One in a location would replace the whole inherited list there.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' https://admin.example.test/admin/ 2>/dev/null | grep -q 403 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in / /admin/; do printf '%-8s ' $p; curl -sS -m 10 -H 'X-Client-DN: CN=ada' https://admin.example.test$p | jq -R -r 'fromjson? // . | if type == "object" then "\(.app) got X-Client-DN: \(.headers["X-Client-DN"] // "none")" else . end'; done
/        app1 got X-Client-DN: none
/admin/  the admin area needs a client certificate

$ curl -sS -m 10 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://admin.example.test/admin/ | jq -r '.headers["X-Client-DN"]'
CN=ada

$ curl -sS -m 10 --cert ~/lab/certs/client-lin.crt --key ~/lab/certs/client-lin.key https://admin.example.test/admin/ | jq -r '.headers["X-Client-DN"]'
CN=lin
```

- **No certificate, `/`**: app1 answered, and the `X-Client-DN: CN=ada` the client sent never arrived: nginx's own value was empty, so it sent none, and dropped the client's.
- **No certificate, `/admin/`**: the 403 from the `if`.
- **`jq -R -r 'fromjson? // . | ...'`**: reads each line as text, `-R`, tries to parse it as JSON, and prints labapp's answers as the app and the header it got, anything else as it is.
- **ada and lin on `/admin/`**: both verified, both let in. That is the next problem.

`optional` relaxes only the absence of a certificate. A certificate that fails verification still gets 495 on every path, the public ones too. A self-signed one, the kind a device makes for itself on first boot:

```console runnable
$ openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ~/lab/certs/device.key

$ openssl req -x509 -new -key ~/lab/certs/device.key -subj /CN=sensor-17 -days 30 -addext extendedKeyUsage=clientAuth -out ~/lab/certs/device.crt

$ curl -sS -m 10 -w '%{http_code}\n' --cert ~/lab/certs/device.crt --key ~/lab/certs/device.key https://admin.example.test/ | grep -E 'title|^[0-9]'
<head><title>400 The SSL certificate error</title></head>
400
```

The public page `/`, and still the 400 for a failed certificate. In a location, then, `$ssl_client_verify` is only ever `SUCCESS` or `NONE`.

A word on browsers: with `optional`, a browser that holds client certificates may ask the person to choose one on every visit, even to the public pages. When people use the site, give the part that needs certificates its own name, `admin.example.test`, with `on`, and leave the rest without.

## Verified is not authorised

Verification says the lab CA signed the certificate. The CA signs for everyone who works here; which of them may use `/admin/` is a second question. Answer it with a [map](https://nginx.org/en/docs/http/ngx_http_map_module.html) on the verified identity:

```sh runnable
sudo tee /etc/nginx/conf.d/admins.conf > /dev/null <<'EOF'
map "$ssl_client_verify $ssl_client_s_dn" $admin_user {
    "SUCCESS CN=ada"  ada;
    default           "";
}
EOF
sudo sed -i 's/if (\$ssl_client_verify = NONE)/if ($admin_user = "")/' /etc/nginx/conf.d/admin.conf
```

- **`map "$ssl_client_verify $ssl_client_s_dn" $admin_user`**: the key is the result and the subject joined by a space, so it can only be `SUCCESS CN=ada` for a verified ada. A subject alone would be weaker: with `optional_no_ca`, below, a subject can come from a certificate nobody verified.
- **`default "";`**: everyone else gets an empty value.
- **`sed`** changes the `if` to test the map instead. A `map` is at `http` level, so it gets a file of its own in `conf.d`.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --cert ~/lab/certs/client-lin.crt --key ~/lab/certs/client-lin.key https://admin.example.test/admin/ 2>/dev/null | grep -q 'needs' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in ada lin; do printf '%-4s ' $u; curl -sS -m 10 --cert ~/lab/certs/client-$u.crt --key ~/lab/certs/client-$u.key -w ' %{http_code}\n' -o /dev/null https://admin.example.test/admin/; done
ada   200
lin   403
```

Which part of the certificate to match:

- **The subject** survives renewal: next year's certificate for ada says `CN=ada` too. It is only as unique as your CA keeps it, and with several trusted CAs, two could issue the same name; match the issuer as well then (`$ssl_client_i_dn`).
- **The fingerprint** (`$ssl_client_fingerprint`) or **the serial with the issuer** pins one certificate exactly, and changes at every renewal.

## optional_no_ca: someone else verifies

`optional_no_ca` (1.3.8) "requests the client certificate but does not require it to be signed by a trusted CA certificate. This is intended for the use in cases when a service that is external to nginx performs the actual certificate verification." Try it on `api.example.test`, with a `www` server beside it for the next section:

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name api.example.test;
    ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;

    ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    ssl_verify_client       optional_no_ca;

    default_type text/plain;
    return 200 "verify: $ssl_client_verify, subject: $ssl_client_s_dn\n";
}

server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;

    default_type text/plain;
    return 200 "www, no client certificates here\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://api.example.test/ 2>/dev/null | grep -q '^verify' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --cert ~/lab/certs/device.crt --key ~/lab/certs/device.key https://api.example.test/; curl -sS -m 10 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://api.example.test/
verify: FAILED:self-signed certificate, subject: CN=sensor-17
verify: SUCCESS, subject: CN=ada
```

- **The device**, with the self-signed certificate from before: `FAILED:self-signed certificate`, and still a 200. nginx recorded the failure and let the request through, with the certificate in the variables for whoever decides.
- **ada**: verified as usual.

Only failures about the issuer are let through: a self-signed certificate, or one from a CA nginx does not know. Other failures, such as an expired certificate, still get 495. What `optional_no_ca` does not give up is the handshake's proof: the device signed it with the key that belongs to that certificate. So pinning works: register each device's fingerprint, and let a `map` on `$ssl_client_fingerprint`, or the back end with `$ssl_client_escaped_cert`, decide. Apache's manual is blunt about the mode: "This option cannot be relied upon for client authentication." On its own it authenticates nobody; it hands the decision on.

## SNI, Host and 421

One address and port can carry several servers, here `admin`, `api` and `www` on 443. The client names one in the handshake, SNI, and one in the request, `Host`, and usually they agree. When they do not, and the server `Host` picks checks client certificates, nginx refuses:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key -H 'Host: admin.example.test' https://www.example.test/admin/
421

$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key -H 'Host: www.example.test' https://admin.example.test/
200
```

- **SNI `www.example.test`** (from the URL) chose the `www` server for the handshake, which asks for no certificate. **`Host: admin.example.test`** chose the `admin` server for the request, which does. nginx answers **421 Misdirected Request**: the client should open a new connection for that name, where the handshake will ask for its certificate. The reason goes to the error log at `info`, which this lesson's servers do not keep: `client attempted to request the server name different from the one that was negotiated`.
- **The other way round** is allowed: the handshake was `admin`'s, and the `www` server checks no certificates.

In nginx's source the test is the `Host` server's `ssl_verify_client`, any mode but `off`. Browsers reuse an HTTP/2 connection for another name when the certificate covers both, and 421 is how a server says no.

The same worry had a real bug. CHANGES for 1.27.4: "Security: insufficient check in virtual servers handling with TLSv1.3 SNI allowed to reuse SSL sessions in a different virtual server, to bypass client SSL certificates verification (CVE-2025-23419)." A session resumed into a server that checks certificates had been verified, if at all, by another one. Run a fixed version, and when a server needs client certificates, consider giving it an address or port of its own, so no other server's handshakes share its sessions.

```mistakes
- **Trusting a header nginx does not set.** A client's `X-Client-Role` goes straight through; set or clear every header the back end believes.
- **Setting `proxy_set_header` in one location only.** It replaces the inherited list there; the other headers vanish from that location.
- **Thinking `optional` lets bad certificates through.** It allows none; a failed one is still 495.
- **Authorising on the subject alone with `optional_no_ca`.** The subject may be unverified; match `$ssl_client_verify` too.
- **Calling `optional_no_ca` authentication.** Someone else must verify or pin the certificate.
- **A back end anyone can reach.** Headers prove nothing if clients can bypass nginx.
```

## Practice

```quiz
id: ci-dn
question: "Which value does `$ssl_client_i_dn` hold for a certificate the lab CA (`O=nlab, CN=nlab lab CA` in openssl's output) issued?"
options:
  - "/O=nlab/CN=nlab lab CA"
  - text: "CN=nlab lab CA,O=nlab"
    correct: true
  - "O=nlab, CN=nlab lab CA"
  - "nlab lab CA"
explain: "RFC 2253 order, most specific first; the slash form is $ssl_client_i_dn_legacy."
```

```quiz
id: ci-forge
question: "nginx has `proxy_set_header X-Client-DN $ssl_client_s_dn;`. A client without a certificate sends `X-Client-DN: CN=ada`. What does the back end receive?"
options:
  - "X-Client-DN: CN=ada"
  - "X-Client-DN with an empty value"
  - text: "No X-Client-DN header at all"
    correct: true
  - "Two X-Client-DN headers"
explain: "A header nginx sets is never copied from the client, and an empty value is not sent."
```

```quiz
id: ci-optional
question: "`ssl_verify_client optional;`. A client presents a certificate from a CA nginx does not trust. What happens on a public page?"
options:
  - "200, with $ssl_client_verify FAILED:..."
  - text: "400, the 495 case: optional allows a missing certificate, not a failed one"
    correct: true
  - "200, with $ssl_client_verify NONE"
  - "421"
explain: "Only optional_no_ca lets issuer failures through."
```

```quiz
id: ci-values
question: "With `ssl_verify_client optional;`, which values can `$ssl_client_verify` have when a location runs?"
options:
  - "Only SUCCESS"
  - text: "SUCCESS or NONE"
    correct: true
  - "SUCCESS, NONE or FAILED:reason"
  - "Any string the client sends"
explain: "A failed certificate is answered with 495 before any location."
```

```quiz
id: ci-escaped
question: "Which variable passes the client certificate to a back end in one header?"
options:
  - "$ssl_client_raw_cert"
  - text: "$ssl_client_escaped_cert"
    correct: true
  - "$ssl_client_fingerprint"
  - "$ssl_client_s_dn"
explain: "It is the PEM, URL-encoded (1.13.5); $ssl_client_cert, with tabs, is deprecated."
```

```quiz
id: ci-noca
question: "What does `ssl_verify_client optional_no_ca;` still guarantee about a certificate it lets through?"
options:
  - "That a trusted CA signed it"
  - "That it has not expired and is from a known CA"
  - text: "That the client holds its private key, since the handshake was signed with it"
    correct: true
  - "Nothing; the certificate is not even requested"
explain: "That is why pinning fingerprints works with it, and why someone must still decide."
```

```quiz
id: ci-421
question: "A client's handshake used SNI `www.example.test`; its request says `Host: admin.example.test`, a server on the same port with `ssl_verify_client on`. What does nginx answer?"
options:
  - "400, no required certificate"
  - "The admin server's page"
  - text: "421 Misdirected Request"
    correct: true
  - "The www server's page"
explain: "The handshake was not the admin server's, so its certificate check never happened."
```

```task
id: ci-admin-area
title: An admin area for ada
goal: |
  The setup serves `https://shop.example.test/` from `/etc/nginx/conf.d/shop.conf`, passing every request to app1 on 127.0.0.1:8081, and makes client certificates for ada and lin in `~/lab/certs`, both from the lab CA.

  Change it so that:
  - every path stays open to everyone, with or without a certificate;
  - `/admin/` is only for ada: a certificate verified against the lab CA, `/etc/nlab/ca/ca.crt`, with the subject `CN=ada`. Anyone else on `/admin/` gets 403;
  - app1 receives the header `X-Client-DN` with the subject of a verified certificate, and never an `X-Client-DN` a client sent.

  Reload.
setup: |
  nlab cert shop.example.test > /dev/null
  nlab client-cert ada > /dev/null
  nlab client-cert lin > /dev/null
  nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`ssl_verify_client optional;` with `ssl_trusted_certificate /etc/nlab/ca/ca.crt;` keeps the site open."
  - "A `map \"$ssl_client_verify $ssl_client_s_dn\" $shop_admin` with `\"SUCCESS CN=ada\" 1;` and `default 0;`, and in `location /admin/` an `if ($shop_admin = 0) { return 403; }`."
  - "`proxy_set_header X-Client-DN $ssl_client_s_dn;` at server level reaches both locations."
checks:
  - name: /admin/ without a certificate gets 403
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}\n' https://shop.example.test/admin/ 2>&1
    expect: "403"
    within: 30
  - name: the rest of the site is open without a certificate
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}\n' https://shop.example.test/products 2>&1
    expect: "200"
  - name: lin gets 403 on /admin/
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --cert /home/learner/lab/certs/client-lin.crt --key /home/learner/lab/certs/client-lin.key https://shop.example.test/admin/ 2>&1
    expect: "403"
  - name: ada reaches /admin/ and app1 sees her subject
    run: |
      curl -sS -m 10 --cert /home/learner/lab/certs/client-ada.crt --key /home/learner/lab/certs/client-ada.key https://shop.example.test/admin/ 2>&1 | jq -r '"\(.app) \(.headers["X-Client-DN"] // "no X-Client-DN")"' 2>&1
    expect: "app1 CN=ada"
  - name: a forged X-Client-DN never reaches app1
    run: |
      a=$(curl -sS -m 10 -H 'X-Client-DN: CN=ada' https://shop.example.test/products 2>&1 | jq -r '.headers["X-Client-DN"] // "absent"' 2>&1); b=$(curl -sS -m 10 -H 'X-Client-DN: CN=ada' --cert /home/learner/lab/certs/client-lin.crt --key /home/learner/lab/certs/client-lin.key https://shop.example.test/products 2>&1 | jq -r '.headers["X-Client-DN"] // "absent"' 2>&1); echo "no certificate: $a, lin: $b"
    expect: "no certificate: absent, lin: CN=lin"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  map "$ssl_client_verify $ssl_client_s_dn" $shop_admin {
      "SUCCESS CN=ada"  1;
      default           0;
  }

  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;

      ssl_trusted_certificate /etc/nlab/ca/ca.crt;
      ssl_verify_client       optional;

      proxy_set_header X-Client-DN $ssl_client_s_dn;

      location /admin/ {
          if ($shop_admin = 0) {
              return 403 "admin is for ada\n";
          }
          proxy_pass http://127.0.0.1:8081;
      }

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
