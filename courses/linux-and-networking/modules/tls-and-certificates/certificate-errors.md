---
id: certificate-errors
title: "Certificate errors"
summary: "The errors a client gives when it will not accept a server's certificate, made one site at a time in nginx: a chain without its intermediate, a name the certificate does not hold, a certificate expired or not yet valid, and one that signed itself; how curl, `openssl s_client` and `openssl verify` report each, with OpenSSL's numbers and the depth they happened at; a renewed file a server has not yet loaded; how to trust one self-signed certificate rather than turn checking off; and the failures that are not about certificates at all, protocols and cipher suites."
minutes: 45
objectives:
  - Name the cause of a certificate error from curl's message or OpenSSL's number and depth
  - Find a missing intermediate, a wrong name and wrong dates with `openssl s_client` and `openssl x509`
  - Fix each on the server, and see a server serve a renewed certificate only after a reload
  - Trust one self-signed certificate on a client without turning verification off
  - Tell a certificate error from a protocol or cipher suite failure
sources:
  - title: "openssl-verify(1ssl): Diagnostics"
    url: https://docs.openssl.org/3.5/man1/openssl-verify/
  - title: "openssl-s_client(1ssl)"
    url: https://docs.openssl.org/3.5/man1/openssl-s_client/
  - title: "curl: SSL CA certificates"
    url: https://curl.se/docs/sslcerts.html
  - title: "RFC 6125: Representation and Verification of Domain-Based Application Service Identity"
    url: https://www.rfc-editor.org/rfc/rfc6125
resources:
  - title: "badssl.com"
    url: https://badssl.com/
    kind: tool
    note: "Public test sites, each with one fault: expired, wrong host, self-signed, untrusted root, missing intermediate and more, to see how a browser shows each."
  - title: "SSL Labs: SSL Server Test"
    url: https://www.ssllabs.com/ssltest/
    kind: tool
    note: "Checks a public server's chain, dates, names, protocols and cipher suites from outside, and grades them."
  - title: "X509_verify_cert_error_string(3ssl)"
    url: https://docs.openssl.org/3.5/man3/X509_STORE_CTX_get_error/
    kind: reference
    note: "Every `X509_V_ERR_` code OpenSSL can give, the numbers `verify error:num=` prints, with what each means."
  - title: "Mozilla: Preloading intermediate CA certificates into Firefox"
    url: https://blog.mozilla.org/security/2020/11/13/preloading-intermediate-ca-certificates-into-firefox/
    kind: article
    note: "Why Firefox accepts a server that forgets its intermediate, and so why a browser is a poor test of the chain."
---

## Sites with faults

One nginx, one site per fault, each answering with its name. The lab's CA is trusted first, as in *TLS on web servers*, and `tls-lab issue` makes certificates with dates of your choice:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ sudo /usr/local/lib/lab/tls-lab

$ sudo cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; sudo update-ca-certificates 2>/dev/null | grep added
1 added, 0 removed; done.

$ sudo START=20250101000000Z END=20250401000000Z /usr/local/lib/lab/tls-lab issue old.test; sudo START=20300101000000Z END=20300401000000Z /usr/local/lib/lab/tls-lab issue new.test

$ sudo openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc -keyout /etc/ssl/lab/self.test.key -out /etc/ssl/lab/self.test.crt -days 30 -subj /CN=self.test -addext subjectAltName=DNS:self.test 2>/dev/null

$ echo '192.168.10.1 old.test new.test self.test wiki.test' | sudo tee -a /etc/hosts >/dev/null

$ sudo tee /etc/nginx/sites-available/faults >/dev/null <<'EOF'
> server { listen 443 ssl; server_name shop.test; ssl_certificate /etc/ssl/lab/shop.test.chain.crt; ssl_certificate_key /etc/ssl/lab/shop.test.key; return 200 "shop\n"; }
> server { listen 443 ssl; server_name blog.test; ssl_certificate /etc/ssl/lab/blog.test.crt; ssl_certificate_key /etc/ssl/lab/blog.test.key; return 200 "blog\n"; }
> server { listen 443 ssl; server_name wiki.test; ssl_certificate /etc/ssl/lab/blog.test.chain.crt; ssl_certificate_key /etc/ssl/lab/blog.test.key; return 200 "wiki\n"; }
> server { listen 443 ssl; server_name old.test; ssl_certificate /etc/ssl/lab/old.test.chain.crt; ssl_certificate_key /etc/ssl/lab/old.test.key; return 200 "old\n"; }
> server { listen 443 ssl; server_name new.test; ssl_certificate /etc/ssl/lab/new.test.chain.crt; ssl_certificate_key /etc/ssl/lab/new.test.key; return 200 "new\n"; }
> server { listen 443 ssl; server_name self.test; ssl_certificate /etc/ssl/lab/self.test.crt; ssl_certificate_key /etc/ssl/lab/self.test.key; return 200 "self\n"; }
> server { listen 8443 ssl; server_name shop.test; ssl_certificate /etc/ssl/lab/shop.test.chain.crt; ssl_certificate_key /etc/ssl/lab/shop.test.key; ssl_protocols TLSv1.3; return 200 "shop, TLS 1.3 only\n"; }
> EOF

$ sudo ln -s /etc/nginx/sites-available/faults /etc/nginx/sites-enabled/; sudo nginx -t -q && sudo systemctl start nginx; curl -s https://shop.test/
shop
```

- **`START`** and **`END`**: `old.test`'s certificate ended in April 2025; `new.test`'s starts in 2030.
- **`blog.test`** sends its certificate without the issuing CA's; **`wiki.test`** sends `blog.test`'s chain; **`self.test`** has a certificate that signed itself.
- **`shop.test`**, the one site with nothing wrong, works.

## A missing intermediate

```console runnable
$ curl -sS https://blog.test/ 2>&1 | head -1
curl: (60) SSL certificate OpenSSL verify result: unable to get local issuer certificate (20)

$ openssl s_client -connect blog.test:443 -servername blog.test </dev/null 2>&1 | grep -E '^(depth|verify error)'
depth=0 CN=blog.test
verify error:num=20:unable to get local issuer certificate
depth=0 CN=blog.test
verify error:num=21:unable to verify the first certificate
depth=0 CN=blog.test

$ openssl s_client -connect blog.test:443 -servername blog.test -showcerts </dev/null 2>/dev/null | grep -E '^ [0-9] s:|^   i:'
 0 s:CN=blog.test
   i:O=Lab, CN=Lab Issuing CA
```

- **curl `(60)`**: every certificate error is 60; the text in brackets says which, with OpenSSL's number, **20**.
- **`depth=0`**: the error is at the server's own certificate, the leaf: its issuer is neither in what the server sent nor in the store. `s_client` prints the depth again after each error, as it goes on.
- **`num=21`**: and so there was nothing to check the leaf's signature with.
- **`-showcerts`**: one certificate, **`0`**. A server that sends its chain shows `1` as well, the issuing CA.

*Trust stores* had the same 20 for a CA nobody trusted, but at **depth 1**: the chain came, and its top was unknown. The depth tells the two apart: 0 is the server's fault, missing its intermediate, and 1 or more is the store's, missing a root. A browser may show this site as fine, having met the intermediate elsewhere, or Firefox, which ships every public intermediate; curl, scripts and phones do not. The fix is on the server: the chain in `ssl_certificate`.

## The wrong name

```console runnable
$ curl -sS https://wiki.test/ 2>&1 | head -1
curl: (60) SSL: no alternative certificate subject name matches target hostname 'wiki.test'

$ openssl s_client -connect wiki.test:443 -servername wiki.test -brief </dev/null 2>&1 | grep -E '^(Peer cert|Verif)'
Peer certificate: CN=blog.test
Verification: OK

$ openssl s_client -connect wiki.test:443 -servername wiki.test -verify_hostname wiki.test -brief </dev/null 2>&1 | grep -E '^(Peer cert|Verif)'
Peer certificate: CN=blog.test
Verification error: hostname mismatch

$ curl -sS https://192.168.10.1/ 2>&1 | head -1
curl: (60) SSL: no alternative certificate subject name matches target ipv4 address '192.168.10.1'
```

- **`no alternative certificate subject name matches`**: the chain is good, and is for another name. The SANs are what count; a CN alone is ignored.
- **`Verification: OK`**: `s_client` checks the chain, not the name, unless given **`-verify_hostname`**; then **`hostname mismatch`**, OpenSSL's 62. `openssl verify` takes **`-verify_hostname`** too.
- **`192.168.10.1`**: the default site's certificate, `shop.test`'s, has names and no address. A certificate for an address needs it as an `IP:` SAN.

`openssl x509 -noout -ext subjectAltName` on the certificate, as *Certificates* did, shows which names it holds; the fix is a certificate with this name, or the site's own.

## Dates

```console runnable
$ curl -sS https://old.test/ 2>&1 | head -1; curl -sS https://new.test/ 2>&1 | head -1
curl: (60) SSL certificate OpenSSL verify result: certificate has expired (10)
curl: (60) SSL certificate OpenSSL verify result: certificate is not yet valid (9)

$ openssl s_client -connect old.test:443 -servername old.test </dev/null 2>/dev/null | openssl x509 -noout -subject -dates
subject=CN=old.test
notBefore=Jan  1 00:00:00 2025 GMT
notAfter=Apr  1 00:00:00 2025 GMT

$ date -u
Sat Oct 31 23:43:05 UTC 2026
```

- **`(10)`** expired, **`(9)`** not yet valid: both against the client's clock. A client whose clock is wrong, a machine with a dead clock battery or a VM restored from a snapshot, gets these for every site; `timedatectl` says whether it is synchronised.
- **`s_client | x509`**: `x509` reads the first certificate in `s_client`'s output, the server's.

A renewal writes new files, and the server goes on sending the certificate it loaded at start:

```console runnable
$ sudo /usr/local/lib/lab/tls-lab issue old.test; openssl x509 -in /etc/ssl/lab/old.test.crt -noout -enddate; curl -sS https://old.test/ 2>&1 | head -1
notAfter=Jan 29 23:43:06 2027 GMT
curl: (60) SSL certificate OpenSSL verify result: certificate has expired (10)

$ sudo systemctl reload nginx

$ curl -sS https://old.test/
old
```

Every renewal ends with a reload of whatever uses the certificate; *ACME* has certbot do it.

## A certificate that signed itself

```console runnable
$ curl -sS https://self.test/ 2>&1 | head -1
curl: (60) SSL certificate OpenSSL verify result: self-signed certificate (18)

$ curl -sS --cacert /etc/ssl/lab/self.test.crt https://self.test/
self
```

- **`(18)`**: the leaf is its own issuer, and not in the store. **`19`**, *self-signed certificate in certificate chain*, is a chain whose root is unknown, the same as error 20 at depth 1.
- **`--cacert`** with the certificate itself: this one certificate is trusted, for this command, and nothing else changes. The name and dates are still checked.

**`curl -k`**, **`wget --no-check-certificate`** and **`verify=False`** turn the check off, for every fault at once, and a man in the middle passes too. They belong to a first look, never in a script.

## Not about the certificate

A connection can also fail before any certificate is sent. Port 8443 allows only TLS 1.3:

```console runnable
$ curl -sS --tls-max 1.2 https://shop.test:8443/ 2>&1 | head -1; echo "curl ${PIPESTATUS[0]}"
curl: (35) TLS connect error: error:0A00042E:SSL routines::tlsv1 alert protocol version
curl 35

$ openssl s_client -connect shop.test:8443 -servername shop.test -tls1_2 -brief </dev/null 2>&1 | grep -o -E 'alert [a-z ]+version|alert number [0-9]+'
alert protocol version
alert number 70

$ openssl s_client -connect shop.test:443 -tls1_1 -brief </dev/null 2>&1 | grep -o 'no protocols available'
no protocols available
```

- **curl `(35)`**: the handshake failed, not the check; no certificate was looked at.
- **`alert protocol version`**, alert 70: the server refused the version the client offered. **`handshake failure`**, 40, as in *TLS on web servers*, is no cipher suite in common.
- **`no protocols available`**: the client refused before sending anything, as OpenSSL's default security level does not allow TLS 1.1.

## Reading an error

| curl says | OpenSSL | Cause | Fixed by |
|---|---|---|---|
| `unable to get local issuer certificate (20)`, depth 0 | 20, 21 | the server sends no intermediate | the chain in the server's certificate file |
| `unable to get local issuer certificate (20)`, depth 1 or more | 20 | the root is not trusted | the root in the client's store |
| `self-signed certificate (18)` | 18 | a self-signed leaf | a CA's certificate, or trusting that one |
| `self-signed certificate in certificate chain (19)` | 19 | a chain ending in an unknown root | the root in the client's store |
| `no alternative certificate subject name matches` | 62 | a name not in the SANs | a certificate with the name |
| `certificate has expired (10)` | 10 | past `notAfter` | renewing, and a reload; or the client's clock |
| `certificate is not yet valid (9)` | 9 | before `notBefore` | the client's clock, mostly |
| `certificate revoked (23)` | 23 | in the CA's CRL | a new certificate, and a new key |
| `(35)` with an alert | none | protocol or cipher suite | the server's or client's TLS settings |

The order to look in: **`s_client -showcerts`** for what the server sends, its `verify error:num=` and `depth=`; then **`x509 -noout -subject -dates -ext subjectAltName`** on the leaf; then the client's clock and store.

## Cleaning up

```console runnable
$ sudo systemctl stop nginx; sudo rm /etc/nginx/sites-enabled/faults /usr/local/share/ca-certificates/lab-root.crt; sudo update-ca-certificates 2>/dev/null | grep added
0 added, 0 removed; done.
```

```mistakes
- **Testing the chain with a browser.** Browsers fill in intermediates they have met before, or ship them; curl and `s_client` show what the server really sends.
- **Adding the intermediate to the client's store to fix error 20 at depth 0.** That client works and every other still fails. The server must send it.
- **Reading `Verification: OK` from `s_client` as "the name is right".** It checks the name only with `-verify_hostname`.
- **Trusting the CN.** Clients match only the SANs; a certificate with the right CN and no SAN for it fails.
- **Renewing the files and not reloading the server.** It keeps sending the old certificate until it loads them again.
- **Blaming the certificate for errors 9 and 10 on one client only.** If other clients are fine, the clock on that one is wrong.
- **Using `curl -k` or `verify=False` in a script.** It accepts any certificate from anyone; trust the one certificate, or its CA, instead.
- **Looking for a certificate fault in a curl `(35)`.** The handshake failed before the certificate mattered: protocols or cipher suites.
```

```quiz
id: errors-depth
question: "`s_client` shows `depth=0 CN=blog.test` and `verify error:num=20:unable to get local issuer certificate`. Where is the fault?"
options:
  - text: "On the server: it does not send its intermediate CA's certificate"
    correct: true
  - "On the client: its store lacks the root"
  - "The certificate has expired"
  - "The name does not match"
explain: "At depth 0 the leaf's own issuer was found nowhere. At depth 1 or more, the chain came and its root is unknown, which is the client's store."
```

```quiz
id: errors-curl-60
question: "curl exits with 60. What does that say?"
options:
  - text: "The server's certificate was not accepted; the message names why"
    correct: true
  - "The server did not answer"
  - "No protocol version in common"
  - "The server's key was wrong"
explain: "60 is every certificate failure. The reason follows, often with OpenSSL's number in brackets."
```

```quiz
id: errors-verify-hostname
question: "`openssl s_client -connect wiki.test:443 -servername wiki.test` says `Verification: OK`, but curl says the name does not match. Why?"
options:
  - text: "`s_client` checks the name only when given `-verify_hostname`"
    correct: true
  - "`s_client` ignores SNI"
  - "curl uses a different store"
  - "The certificate changed between the two"
explain: "With `-verify_hostname wiki.test` it says `hostname mismatch`, OpenSSL's error 62, as curl does."
```

```quiz
id: errors-clock
question: "One laptop gets `certificate is not yet valid` for every HTTPS site; others are fine. What is most likely wrong?"
options:
  - text: "The laptop's clock is behind"
    correct: true
  - "Every site renewed at once"
  - "The laptop's store is missing roots"
  - "The sites send no intermediates"
explain: "Dates are checked against the client's clock. `timedatectl` shows whether it is synchronised."
```

```quiz
id: errors-reload
question: "A site's certificate files were renewed with good dates, and clients still get `certificate has expired`. What is missing?"
options:
  - text: "A reload of the server, which still sends the certificate it loaded at start"
    correct: true
  - "Clearing the clients' caches"
  - "A new CRL"
  - "Restarting the clients"
explain: "Servers read certificates when they start or reload. certbot's deploy hooks exist for this."
```

```quiz
id: errors-cacert-self
question: "How can one script trust one self-signed certificate without turning off verification?"
options:
  - text: "Give it that certificate as its CA, such as `curl --cacert self.crt`"
    correct: true
  - "Use `curl -k`"
  - "Add `--insecure` only for that host"
  - "Delete the system's store"
explain: "The certificate is then a trust anchor for that command; its name and dates are still checked, and no other server gets through."
```

```quiz
id: errors-35
question: "`curl --tls-max 1.2 https://shop.test:8443/` fails with `(35)` and `alert protocol version`. What is wrong?"
options:
  - text: "The server allows no version the client offered; no certificate was checked"
    correct: true
  - "The certificate has expired"
  - "The certificate is for another name"
  - "The CA is not trusted"
explain: "35 is the handshake failing. Alert 70 is the version; alert 40, handshake failure, is no cipher suite in common."
```

```quiz
id: errors-19-vs-18
question: "What is the difference between OpenSSL's errors 18 and 19?"
options:
  - text: "18: the server's own certificate signed itself; 19: the chain ends in a self-signed root that is not trusted"
    correct: true
  - "18 is expired, 19 not yet valid"
  - "18 is for clients, 19 for servers"
  - "There is none"
explain: "18 is a self-signed leaf. 19 is a whole chain whose top is unknown, which trusting the root fixes."
```

```task
id: errors-send-the-chain
title: The missing intermediate
goal: |
  In the lab machine, nginx serves `https://blog.test/`, from `/etc/nginx/sites-available/blog`, and the lab's root is trusted, yet curl fails with `unable to get local issuer certificate`. Fix the server so that curl accepts it with no options.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; update-ca-certificates >/dev/null 2>&1; printf "%s\n" "server {" "    listen 443 ssl;" "    server_name blog.test;" "    ssl_certificate /etc/ssl/lab/blog.test.crt;" "    ssl_certificate_key /etc/ssl/lab/blog.test.key;" "    return 200 \"blog\\n\";" "}" > /etc/nginx/sites-available/blog; ln -sf /etc/nginx/sites-available/blog /etc/nginx/sites-enabled/blog; systemctl start nginx'
hints:
  - '`openssl s_client -connect blog.test:443 -servername blog.test -showcerts </dev/null` shows what the server sends; the error is at depth 0.'
  - 'The server should send its certificate and the issuing CA''s; `/etc/ssl/lab/blog.test.chain.crt` holds both, in that order.'
  - 'Point `ssl_certificate` at the chain file, then `sudo nginx -t && sudo systemctl reload nginx`.'
checks:
  - name: curl accepts https://blog.test/
    run: |
      lab run 'for i in $(seq 20); do r=$(curl -s https://blog.test/); [ "$r" = "blog" ] && break; sleep 0.5; done; echo "$r"'
    expect: blog
  - name: the server sends the certificate and the issuing CA's
    run: |
      lab run 'openssl s_client -connect blog.test:443 -servername blog.test -showcerts </dev/null 2>/dev/null | grep -E "^ [0-9] s:" | sed "s/^ //"'
    expect: |
      0 s:CN=blog.test
      1 s:O=Lab, CN=Lab Issuing CA
solution: |
  lab run 'sed -i "s|/etc/ssl/lab/blog.test.crt|/etc/ssl/lab/blog.test.chain.crt|" /etc/nginx/sites-available/blog; nginx -t && systemctl reload nginx'
```

```task
id: errors-name-the-faults
title: Four faults
goal: |
  In the lab machine, nginx serves `https://one.test/`, `https://two.test/`, `https://three.test/` and `https://four.test/`, and the lab's root is trusted. curl refuses each, for a different reason. Find each reason, and write `~/lab/faults.txt` with one line per name: the name, a space, and one of `issuer` (the server sends no intermediate), `name` (the certificate is for another name), `expired` or `self-signed`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; update-ca-certificates >/dev/null 2>&1; rm -f /home/learner/lab/faults.txt; /usr/local/lib/lab/tls-lab issue one.test; START=20250101000000Z END=20250401000000Z /usr/local/lib/lab/tls-lab issue three.test; openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc -keyout /etc/ssl/lab/four.test.key -out /etc/ssl/lab/four.test.crt -days 30 -subj /CN=four.test -addext subjectAltName=DNS:four.test 2>/dev/null; grep -q " one.test " /etc/hosts || echo "192.168.10.1 one.test two.test three.test four.test" >> /etc/hosts; s() { echo "server { listen 443 ssl; server_name $1; ssl_certificate $2; ssl_certificate_key $3; return 200 \"$1\\n\"; }"; }; { s one.test /etc/ssl/lab/one.test.crt /etc/ssl/lab/one.test.key; s two.test /etc/ssl/lab/shop.test.chain.crt /etc/ssl/lab/shop.test.key; s three.test /etc/ssl/lab/three.test.chain.crt /etc/ssl/lab/three.test.key; s four.test /etc/ssl/lab/four.test.crt /etc/ssl/lab/four.test.key; } > /etc/nginx/sites-available/four; ln -sf /etc/nginx/sites-available/four /etc/nginx/sites-enabled/four; systemctl start nginx'
hints:
  - '`curl -sS https://one.test/ 2>&1 | head -1` gives each one''s reason in a line.'
  - '`unable to get local issuer certificate` is `issuer`; `no alternative certificate subject name matches` is `name`; the others say `expired` and `self-signed` in their own words.'
  - 'One line each, such as `printf "%s\n" "one.test REASON" "two.test REASON" ... > ~/lab/faults.txt`.'
checks:
  - name: ~/lab/faults.txt names each fault
    run: |
      lab run 'tr -s " " < /home/learner/lab/faults.txt | sed "s/ *$//" | grep . | sort'
    expect: |
      four.test self-signed
      one.test issuer
      three.test expired
      two.test name
solution: |
  lab run 'printf "%s\n" "one.test issuer" "two.test name" "three.test expired" "four.test self-signed" > /home/learner/lab/faults.txt; chown learner:learner /home/learner/lab/faults.txt'
```

```task
id: errors-renewed-not-served
title: Renewed, and still expired
goal: |
  In the lab machine, nginx serves `https://old.test/`, and the lab's root is trusted. Its certificate expired, and was renewed this morning: the files in `/etc/ssl/lab` are new and good. Yet curl still says `certificate has expired`. Make the server send the renewed certificate.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; update-ca-certificates >/dev/null 2>&1; START=20250101000000Z END=20250401000000Z /usr/local/lib/lab/tls-lab issue old.test; touch -d "1 hour ago" /etc/ssl/lab/old.test.chain.crt /etc/ssl/lab/old.test.key; grep -q " old.test" /etc/hosts || echo "192.168.10.1 old.test" >> /etc/hosts; printf "%s\n" "server {" "    listen 443 ssl;" "    server_name old.test;" "    ssl_certificate /etc/ssl/lab/old.test.chain.crt;" "    ssl_certificate_key /etc/ssl/lab/old.test.key;" "    return 200 \"old\\n\";" "}" > /etc/nginx/sites-available/old; ln -sf /etc/nginx/sites-available/old /etc/nginx/sites-enabled/old; systemctl start nginx; for i in $(seq 20); do ss -Hltn "sport = :443" | grep -q . && break; sleep 0.5; done; /usr/local/lib/lab/tls-lab issue old.test'
hints:
  - '`openssl x509 -in /etc/ssl/lab/old.test.crt -noout -dates` shows the file''s dates; `openssl s_client -connect old.test:443 -servername old.test </dev/null 2>/dev/null | openssl x509 -noout -dates` shows what the server sends.'
  - 'nginx read the certificate when it started, and keeps it.'
  - '`sudo systemctl reload nginx`.'
checks:
  - name: curl accepts https://old.test/
    run: |
      lab run 'for i in $(seq 20); do r=$(curl -s https://old.test/); [ "$r" = "old" ] && break; sleep 0.5; done; echo "$r"'
    expect: old
  - name: the server sends the certificate in /etc/ssl/lab/old.test.crt
    run: |
      lab run 'a=$(openssl s_client -connect old.test:443 -servername old.test </dev/null 2>/dev/null | openssl x509 -noout -serial 2>/dev/null); b=$(openssl x509 -in /etc/ssl/lab/old.test.crt -noout -serial); if [ -n "$a" ] && [ "$a" = "$b" ]; then echo same; fi'
    expect: same
solution: |
  lab run 'systemctl reload nginx'
```
