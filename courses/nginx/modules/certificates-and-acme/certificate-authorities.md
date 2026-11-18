---
id: certificate-authorities
title: "Certificate authorities and the lab CA"
summary: "Before automating certificates, see what one is made of. A certificate authority checks that the requester controls a name, then signs a statement binding a key to it; a machine trusts whatever roots its store lists. Read the lab's root and the trust store, make a key and a signing request, sign it as a CA would, lay out the cert.pem, chain.pem, fullchain.pem and privkey.pem files every ACME client writes, and read the revocation pointers that Let's Encrypt changed in 2025."
minutes: 35
objectives:
  - "Say what a public CA checks before it signs, what a root program is, and how a private CA such as the lab's differs"
  - "Read the lab's root CA and the machine's trust store, and add or remove a CA with `update-ca-certificates`"
  - "Make a key and a certificate signing request with `openssl`, check it, and sign it as a CA with the extensions a server certificate carries"
  - "Split a full chain into `cert.pem`, `chain.pem`, `fullchain.pem` and `privkey.pem`, and give nginx the right two"
  - "Read a certificate's CRL and OCSP pointers, and know that Let's Encrypt publishes revocation through CRLs only since 2025"
sources:
  - title: "update-ca-certificates(8), Ubuntu 26.04"
    url: https://manpages.ubuntu.com/manpages/resolute/en/man8/update-ca-certificates.8.html
  - title: "openssl-req(1), OpenSSL 3.5"
    url: https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/doc/man1/openssl-req.pod.in
  - title: "openssl-x509(1), OpenSSL 3.5"
    url: https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/doc/man1/openssl-x509.pod.in
  - title: "Certbot User Guide: where certificates are located"
    url: https://eff-certbot.readthedocs.io/en/stable/using.html
  - title: "Let's Encrypt: Ending OCSP Support in 2025"
    url: https://letsencrypt.org/2024/12/05/ending-ocsp/
  - title: "Let's Encrypt: OCSP Service Has Reached End of Life"
    url: https://letsencrypt.org/2025/08/06/ocsp-service-has-reached-end-of-life/
  - title: "Cloudflare: Universal SSL (domain validation)"
    url: https://developers.cloudflare.com/ssl/edge-certificates/universal-ssl/
  - title: "nginx-acme CHANGELOG (ACME servers it was tested with)"
    url: https://github.com/nginx/nginx-acme/blob/main/CHANGELOG.md
resources:
  - title: "RFC 5280: Internet X.509 Public Key Infrastructure Certificate and CRL Profile"
    url: https://datatracker.ietf.org/doc/html/rfc5280
    kind: spec
    note: "The fields and extensions this lesson prints: basic constraints, key usage, subject alternative names, CRL distribution points and authority information access."
---

## What a certificate authority vouches for

[[tls-in-nginx]] served certificates that `nlab cert` handed you, and showed what a chain is. This module is about where certificates come from and how they keep coming: the authorities that sign them, the ACME protocol that asks for them, the clients that run it (nginx's own module, certbot, acme.sh), and the renewals that never stop.

A certificate is a signed statement: this public key belongs to these names, until this date. The signer is a certificate authority (CA). A client believes the statement only if it can follow the signatures up to a root certificate it already holds. Operating systems and browsers ship those roots, and each vendor runs a *root program* that decides which CAs get in and what they must check first.

What a public CA must check before it signs for a name is that the requester controls it. For an ordinary server certificate that is *domain validation* (DV): the requester puts a file on the site over HTTP, a TXT record in its DNS, or a special certificate on its TLS port, and the CA looks. Cloudflare's [Universal SSL](https://developers.cloudflare.com/ssl/edge-certificates/universal-ssl/) page puts it in one line: DV "means the certificate authority verifies domain ownership but does not validate organization identity". Organisation validation (OV) and extended validation (EV) add paperwork about the company behind the name; the TLS handshake is the same. Public CAs also log every certificate they issue in public Certificate Transparency logs, which is how an owner can see certificates issued for their names that they never asked for.

A *private* CA signs for whatever its owner decides, and only machines that were told to trust its root believe it: a company's internal CA, a service mesh's CA, the lab's CA. Private CAs can speak ACME too; the nginx module you meet in [the third lesson](acme-module-first-certificate) lists, in its [CHANGELOG](https://github.com/nginx/nginx-acme/blob/main/CHANGELOG.md) for 0.2.0, "Compatibility with Dogtag PKI, EJBCA, OpenBao and Vault", all of them CAs you run yourself.

## The lab's root

```console runnable
$ openssl x509 -in /etc/nlab/ca/ca.crt -noout -subject -issuer -dates -ext basicConstraints,keyUsage
subject=O = nlab, CN = nlab lab CA
issuer=O = nlab, CN = nlab lab CA
notBefore=Nov 10 09:12:44 2026 GMT
notAfter=Nov  7 09:12:44 2036 GMT
X509v3 Basic Constraints: critical
    CA:TRUE
X509v3 Key Usage: critical
    Certificate Sign, CRL Sign
```
<!-- capture: the dates are when the add-on made the CA (ten years apart); the subject spacing and the extension lines in OpenSSL 3.5 -->

- **`subject` equals `issuer`**: the certificate signed itself. That is what a root is; nothing vouches for it except its presence in a trust store.
- **`notBefore` / `notAfter`**: ten years. Roots live long because replacing one means updating every client.
- **`Basic Constraints: critical, CA:TRUE`**: this key may sign other certificates. `critical` tells a client that does not understand the extension to reject the certificate rather than ignore it.
- **`Key Usage: Certificate Sign, CRL Sign`**: the key signs certificates and revocation lists, and nothing else.

The add-on made this CA once and keeps its key in `/etc/nlab/ca/ca.key`, mode 600 and owned by the learner, so `nlab cert` (and you, below) can sign with it. A real root's key lives offline, often in a hardware module, and signs only intermediates.

## The trust store

Ubuntu keeps its roots in two places and builds the files programs read from them. The [update-ca-certificates](https://manpages.ubuntu.com/manpages/resolute/en/man8/update-ca-certificates.8.html) manual: it reads `/etc/ca-certificates.conf`, a list of the distribution's certificates under `/usr/share/ca-certificates`, and "Furthermore all certificates with a .crt extension found below /usr/local/share/ca-certificates are also included as implicitly trusted". It writes the hashed links in `/etc/ssl/certs` and one concatenated file, `/etc/ssl/certs/ca-certificates.crt`.

```console runnable
$ ls /usr/local/share/ca-certificates/
nlab-ca.crt

$ readlink /etc/ssl/certs/nlab-ca.pem
/usr/local/share/ca-certificates/nlab-ca.crt

$ grep -c 'BEGIN CERTIFICATE' /etc/ssl/certs/ca-certificates.crt
147
```
<!-- capture: the count is Ubuntu's root list plus the lab CA and changes with the ca-certificates package; only the first two outputs are used in the text -->

- **`/usr/local/share/ca-certificates/nlab-ca.crt`**: the lab's root, put there by the add-on. Your own CAs go here, one PEM certificate per file, and the name must end in `.crt` or the tool skips it.
- **`/etc/ssl/certs/nlab-ca.pem`**: the link `update-ca-certificates` made to it. OpenSSL, and so curl, finds roots in that directory by hash.
- **`ca-certificates.crt`**: every trusted root in one file, the "bundle" that many programs (and Python's `requests`, through certifi or `REQUESTS_CA_BUNDLE`) read instead.

Because the lab's root is in the store, anything that uses the default store trusts what it signs. `openssl verify` without `-CAfile` uses that store:

```console runnable
$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt

$ openssl verify ~/lab/certs/www.example.test.crt
/home/learner/lab/certs/www.example.test.crt: OK
```

Adding and removing a CA is two commands each way. Make a throwaway root and trust it for a moment:

```console runnable
$ mkdir -p ~/lab/pki && openssl req -x509 -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout ~/lab/pki/test-root.key -subj '/O=lab/CN=lab test root' -days 30 -out ~/lab/pki/test-root.crt 2>/dev/null

$ sudo cp ~/lab/pki/test-root.crt /usr/local/share/ca-certificates/lab-test-root.crt && sudo update-ca-certificates
Updating certificates in /etc/ssl/certs...
rehash: warning: skipping ca-certificates.crt,it does not contain exactly one certificate or CRL
1 added, 0 removed; done.
Running hooks in /etc/ca-certificates/update.d...
done.

$ sudo rm /usr/local/share/ca-certificates/lab-test-root.crt && sudo update-ca-certificates --fresh | tail -n 3
1 added, 0 removed; done.
Running hooks in /etc/ca-certificates/update.d...
done.
```
<!-- capture: whether rehash prints its warning on Ubuntu 26.04, and the counts --fresh reports (it rebuilds everything, so its "added" count may be the whole store) -->

- **`openssl req -x509 -new -newkey ec ... -nodes`**: a new key and a self-signed certificate in one step; `-nodes` leaves the key unencrypted. With no extensions named, `-x509` takes them from the `v3_ca` section of Ubuntu's `/etc/ssl/openssl.cnf`, which says `CA:true`, so this is a usable root.
- **`update-ca-certificates`**: `1 added, 0 removed`, and the hooks in `/etc/ca-certificates/update.d` ran (Java's keystore, when installed, is updated by one of them).
- **`--fresh`**: "Fresh updates. Remove symlinks in /etc/ssl/certs directory" first, then build again. After deleting a file, `--fresh` makes sure no stale link to it survives.

Only roots belong here. Trusting an intermediate or a test CA machine-wide hands every program on the box a new authority, which is why the lab keeps Pebble's test root out of the store (next lesson). The lesson's reset also removes any CA you added.

## The requester's side: a key and a request

A certificate starts with the requester, who makes the key pair and a *certificate signing request* (CSR): the public key, the wanted names, signed with the private key to prove possession. The private key never leaves the requester.

```sh runnable
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ~/lab/pki/site.key
openssl req -new -key ~/lab/pki/site.key -subj '/CN=example.test' -addext 'subjectAltName = DNS:example.test, DNS:www.example.test' -out ~/lab/pki/site.csr
```

- **`openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256`**: an ECDSA key on P-256, written with mode 600. ACME clients default to the same kind of key.
- **`openssl req -new -key KEY`**: build a request for that key. **`-subj '/CN=example.test'`** sets the subject; **`-addext 'subjectAltName = ...'`** adds a requested extension, here the two names. Clients check only the subject alternative names, so those are the ones that matter.

Check what you are about to send:

```console runnable
$ openssl req -in ~/lab/pki/site.csr -noout -verify -subject
Certificate request self-signature verify OK
subject=CN = example.test

$ openssl req -in ~/lab/pki/site.csr -noout -text | grep -A1 'Subject Alternative Name'
            X509v3 Subject Alternative Name: 
                DNS:example.test, DNS:www.example.test
```
<!-- capture: the verify line's wording and whether it goes to stderr in OpenSSL 3.5 -->

- **`-verify`** checks the request's own signature: whoever made it holds the key.
- **`-text`** prints the request; the names sit under "Requested Extensions". They are a wish, not a fact: the CA decides what goes into the certificate.

## The CA's side: an intermediate and a signature

Roots sign intermediates, intermediates sign servers ([[tls-in-nginx]] built one). Make an issuing CA under the lab root:

```sh runnable
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ~/lab/pki/int.key
openssl req -new -key ~/lab/pki/int.key -subj '/O=lab/CN=lab issuing CA 1' -out ~/lab/pki/int.csr
printf '%s\n' 'basicConstraints = critical, CA:TRUE, pathlen:0' 'keyUsage = critical, keyCertSign, cRLSign' 'subjectKeyIdentifier = hash' 'authorityKeyIdentifier = keyid' > ~/lab/pki/int.ext
openssl x509 -req -in ~/lab/pki/int.csr -CA /etc/nlab/ca/ca.crt -CAkey /etc/nlab/ca/ca.key -days 365 -extfile ~/lab/pki/int.ext -out ~/lab/pki/int.crt
```

`pathlen:0` lets it sign servers but no further CAs. Now sign the site's request, as a CA would after validating both names:

```sh runnable
printf '%s\n' 'basicConstraints = critical, CA:FALSE' 'keyUsage = critical, digitalSignature' 'extendedKeyUsage = serverAuth' 'subjectKeyIdentifier = hash' 'authorityKeyIdentifier = keyid' 'crlDistributionPoints = URI:http://crl.example.test/int1.crl' 'authorityInfoAccess = OCSP;URI:http://ocsp.example.test/, caIssuers;URI:http://ca.example.test/int1.crt' > ~/lab/pki/site.ext
openssl x509 -req -in ~/lab/pki/site.csr -CA ~/lab/pki/int.crt -CAkey ~/lab/pki/int.key -copy_extensions copy -extfile ~/lab/pki/site.ext -days 45 -out ~/lab/pki/site.crt
```

- **`-copy_extensions copy`**: take the extensions the request asked for (here the subject alternative names) unless the extension file sets the same one. The default is `none`: without this option the request's names are dropped and the certificate has none, a classic mistake when signing by hand.
- **`basicConstraints = critical, CA:FALSE`**, **`keyUsage = critical, digitalSignature`**, **`extendedKeyUsage = serverAuth`**: an end certificate whose key signs TLS handshakes for a server.
- **`subjectKeyIdentifier`** and **`authorityKeyIdentifier = keyid`**: an identifier of this key, and of the issuer's, so clients pick the right issuer when several have the same name. ACME's renewal information ([the last lesson](renewal-and-lets-encrypt-changes)) names certificates by the authority key identifier and the serial.
- **`crlDistributionPoints`**: where the CA publishes its list of revoked certificates (CRL).
- **`authorityInfoAccess`**: `OCSP;URI:` is where a client can ask about this one certificate; `caIssuers;URI:` is where the issuer's certificate can be downloaded.
- **`-days 45`**: the lifetime public certificates are heading to; more on that in the last lesson.

```console runnable
$ openssl x509 -in ~/lab/pki/site.crt -noout -issuer -ext subjectAltName,crlDistributionPoints,authorityInfoAccess
issuer=O = lab, CN = lab issuing CA 1
X509v3 Subject Alternative Name: 
    DNS:example.test, DNS:www.example.test
X509v3 CRL Distribution Points: 
    Full Name:
      URI:http://crl.example.test/int1.crl
Authority Information Access: 
    OCSP - URI:http://ocsp.example.test/
    CA Issuers - URI:http://ca.example.test/int1.crt
```
<!-- capture: the layout of the CRL and AIA extensions in OpenSSL 3.5 -->

## cert.pem, chain.pem, fullchain.pem and privkey.pem

An ACME CA hands back the server's certificate and the intermediates in one download, and every client writes them out as the same four files. Certbot's [User Guide](https://eff-certbot.readthedocs.io/en/stable/using.html) describes them:

- **`privkey.pem`**: the private key, "what Apache needs for SSLCertificateKeyFile, and Nginx for ssl_certificate_key".
- **`fullchain.pem`**: "All certificates, including server certificate (aka leaf certificate or end-entity certificate). The server certificate is the first one in this file, followed by any intermediates." It is "what Nginx needs for ssl_certificate".
- **`cert.pem`** and **`chain.pem`**: the server certificate alone and the intermediates alone; the guide calls using them "less common". They exist for servers that take the two apart and for tools that check one certificate.

Lay them out the same way:

```sh runnable
mkdir -p ~/lab/pki/live/example.test
cd ~/lab/pki/live/example.test
cp ~/lab/pki/site.crt cert.pem
cp ~/lab/pki/int.crt chain.pem
cat cert.pem chain.pem > fullchain.pem
cp ~/lab/pki/site.key privkey.pem
cd
```

`openssl x509` reads only the first certificate of a file. To list every certificate in a bundle, turn it into a PKCS#7 structure and print that:

```console runnable
$ openssl crl2pkcs7 -nocrl -certfile ~/lab/pki/live/example.test/fullchain.pem | openssl pkcs7 -print_certs -noout
subject=CN = example.test
issuer=O = lab, CN = lab issuing CA 1

subject=O = lab, CN = lab issuing CA 1
issuer=O = nlab, CN = nlab lab CA

```
<!-- capture: the blank lines between entries -->

- **`openssl crl2pkcs7 -nocrl -certfile FILE`**: wrap the certificates of `FILE` in a PKCS#7 container, with no CRL.
- **`openssl pkcs7 -print_certs -noout`**: print each one's subject and issuer. Each issuer is the next subject: a sound chain, leaf first.

The other way round, a full chain you were handed splits with `awk`, counting the `BEGIN CERTIFICATE` lines:

```console runnable
$ cd ~/lab/pki/live/example.test; awk '/BEGIN CERTIFICATE/{n++} n==1' fullchain.pem > cert2.pem; awk '/BEGIN CERTIFICATE/{n++} n>1' fullchain.pem > chain2.pem; cmp cert.pem cert2.pem && cmp chain.pem chain2.pem && echo same; cd
same
```

- **`/BEGIN CERTIFICATE/{n++}`** counts certificates as the lines go by; **`n==1`** prints the lines of the first, **`n>1`** those of the rest.
- **`cmp`** prints nothing for identical files, and `echo same` runs only if both are.

Serve both names from the full chain:

```sh runnable
sudo tee /etc/nginx/conf.d/site.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name example.test www.example.test;
    ssl_certificate     /home/learner/lab/pki/live/example.test/fullchain.pem;
    ssl_certificate_key /home/learner/lab/pki/live/example.test/privkey.pem;
    default_type text/plain;
    return 200 "$host over TLS\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q 'over TLS' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/ https://example.test/
www.example.test over TLS
example.test over TLS
```

- **`ssl_certificate .../fullchain.pem`**: leaf and intermediate, so a client with only the lab root can build the path. `cert.pem` here would give curl's error 60 from [[tls-in-nginx]].
- **`privkey.pem`** is the learner's, mode 600: nginx's master reads it as root at the reload.
- **`$host`** is the name the client asked for, so one server answers for both names in the certificate.

## Revocation: CRLs and OCSP

A CA revokes a certificate whose key leaked or that it should not have issued. Clients learn about it two ways, the two pointers you put in `site.ext`:

- **A CRL** (certificate revocation list): one signed file per CA, or per shard of a CA, listing the serial numbers it revoked. Clients, or the browser vendors on their behalf, download it in bulk; nobody learns which site anyone visits.
- **OCSP** (Online Certificate Status Protocol): ask the CA's responder about one serial number and get a signed "good" or "revoked". The CA sees every query, and so which sites a client visits.

That privacy cost is why Let's Encrypt left OCSP. [Its announcement](https://letsencrypt.org/2024/12/05/ending-ocsp/) set the dates: since May 7, 2025 its certificates carry CRL URLs and no OCSP URL, and on August 6, 2025 it [turned the responders off](https://letsencrypt.org/2025/08/06/ocsp-service-has-reached-end-of-life/): "Going forward, we will publish revocation information exclusively via Certificate Revocation Lists (CRLs)." A certificate from it today has a `CRL Distribution Points` extension and an `Authority Information Access` with no `OCSP` line. What that does to nginx's OCSP stapling is in [the last lesson](renewal-and-lets-encrypt-changes); checking client certificates against OCSP is [[mutual-tls-and-upstream-tls]]'s.

```mistakes
- **Signing a request without `-copy_extensions copy`.** `openssl x509 -req` drops the requested extensions by default, and the certificate comes out with no names.
- **Pointing `ssl_certificate` at `cert.pem`.** It has no intermediate. Use `fullchain.pem`; keep `cert.pem` and `chain.pem` for tools that want them apart.
- **Naming a CA file `.pem` in `/usr/local/share/ca-certificates`.** `update-ca-certificates` reads only `.crt` files there, one certificate each.
- **Trusting a test or intermediate CA machine-wide.** Every program on the machine then believes it. Give the one client that needs it a CA file instead (`--cacert`, `ssl_trusted_certificate`).
- **Reading a bundle with `openssl x509`.** It shows the first certificate only; use `crl2pkcs7` and `pkcs7 -print_certs`.
```

## Practice

```quiz
id: ca-dv
question: "What must a public CA check before it signs a DV certificate for `shop.example.com`?"
options:
  - "The requester's company registration"
  - text: "That the requester controls the name: a file served over HTTP, a DNS record or a certificate on its TLS port"
    correct: true
  - "That the requester's server runs a supported TLS version"
  - "Nothing: the CSR's signature proves it"
explain: "The CSR's signature proves the requester holds the key, not that they control the name. Domain validation is the check; OV and EV add organisation checks on top."
```

```quiz
id: ca-store
question: "On Ubuntu, how do you make curl and openssl on a machine trust a private root CA?"
options:
  - "Append it to `/etc/ssl/certs/ca-certificates.crt`"
  - text: "Copy it to `/usr/local/share/ca-certificates/NAME.crt` and run `sudo update-ca-certificates`"
    correct: true
  - "Copy it to `/etc/ssl/private`"
  - "Set `ssl_trusted_certificate` in nginx"
explain: "The bundle file is generated and is rewritten at the next update. `ssl_trusted_certificate` concerns nginx only."
```

```quiz
id: ca-copy-ext
question: "A CSR asks for `DNS:example.test, DNS:www.example.test`. You sign it with `openssl x509 -req -in site.csr -CA int.crt -CAkey int.key -days 45` and no other options. Which names does the certificate carry?"
options:
  - "Both, from the request"
  - "Only the first"
  - text: "No subject alternative names at all: request extensions are not copied unless `-copy_extensions` says so"
    correct: true
  - "The command fails"
explain: "`-copy_extensions` defaults to `none`. A CA decides what goes into a certificate; the request is only a wish."
```

```quiz
id: ca-fullchain
question: "Which two files from an ACME client's directory belong in nginx's `ssl_certificate` and `ssl_certificate_key`?"
options:
  - "`cert.pem` and `privkey.pem`"
  - text: "`fullchain.pem` and `privkey.pem`"
    correct: true
  - "`chain.pem` and `privkey.pem`"
  - "`fullchain.pem` and `chain.pem`"
explain: "The full chain is the leaf followed by the intermediates, which is what nginx must send."
```

```quiz
id: ca-revocation
question: "How does Let's Encrypt publish revocation information for certificates it issues today?"
options:
  - "Through OCSP responders named in each certificate"
  - "Through OCSP Must-Staple only"
  - text: "Through CRLs only: OCSP URLs left its certificates on May 7, 2025, and the responders were turned off on August 6, 2025"
    correct: true
  - "It does not publish revocation information"
explain: "OCSP tells the CA which sites each client visits; CRLs do not."
```

```quiz
id: ca-pathlen
question: "An intermediate has `basicConstraints = critical, CA:TRUE, pathlen:0`. What may it sign?"
options:
  - "Nothing: pathlen 0 disables signing"
  - text: "End certificates, but no further CA certificates"
    correct: true
  - "One more level of intermediates"
  - "Only CRLs"
explain: "pathlen counts the CA certificates that may follow it in a path; 0 means none."
```

```task
id: lc-split
title: Split a full chain and serve it
goal: |
  The setup left a certificate for `static.example.test` with its intermediate in `/home/learner/lab/task-split/fullchain.pem`, and its key in `privkey.pem`. Split the full chain in the same folder into `cert.pem` (the server's certificate alone) and `chain.pem` (the intermediate alone). Then make `https://static.example.test/` answer `static split`, from a server in `/etc/nginx/conf.d/static.conf` that sends the server certificate and the intermediate. Reload.
hints:
  - "`awk '/BEGIN CERTIFICATE/{n++} n==1' fullchain.pem > cert.pem`, and `n>1` for the rest."
  - "`openssl crl2pkcs7 -nocrl -certfile FILE | openssl pkcs7 -print_certs -noout` lists what a file holds."
  - "nginx wants the full chain in `ssl_certificate`."
setup: |
  d=/home/learner/lab/task-split; mkdir -p $d/.ca
  [ -s $d/fullchain.pem ] && [ -s $d/privkey.pem ] || {
    openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out $d/.ca/int.key &&
    openssl req -new -key $d/.ca/int.key -subj '/O=lab/CN=lab task issuing CA' -out $d/.ca/int.csr &&
    printf '%s\n' 'basicConstraints = critical, CA:TRUE, pathlen:0' 'keyUsage = critical, keyCertSign, cRLSign' > $d/.ca/int.ext &&
    openssl x509 -req -in $d/.ca/int.csr -CA /etc/nlab/ca/ca.crt -CAkey /etc/nlab/ca/ca.key -days 30 -extfile $d/.ca/int.ext -out $d/.ca/int.crt &&
    openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out $d/privkey.pem &&
    openssl req -new -key $d/privkey.pem -subj '/CN=static.example.test' -out $d/.ca/leaf.csr &&
    printf '%s\n' 'basicConstraints = CA:FALSE' 'extendedKeyUsage = serverAuth' 'subjectAltName = DNS:static.example.test' > $d/.ca/leaf.ext &&
    openssl x509 -req -in $d/.ca/leaf.csr -CA $d/.ca/int.crt -CAkey $d/.ca/int.key -days 30 -extfile $d/.ca/leaf.ext -out $d/.ca/leaf.crt &&
    cat $d/.ca/leaf.crt $d/.ca/int.crt > $d/fullchain.pem
  } > /dev/null 2>&1
checks:
  - name: cert.pem holds exactly one certificate
    run: grep -c 'BEGIN CERTIFICATE' /home/learner/lab/task-split/cert.pem 2>&1
    expect: "1"
  - name: cert.pem is the server's certificate
    run: openssl x509 -in /home/learner/lab/task-split/cert.pem -noout -checkhost static.example.test 2>&1
    expect: "Hostname static.example.test does match certificate"
  - name: chain.pem holds exactly one certificate, a CA
    run: |
      echo "$(grep -c 'BEGIN CERTIFICATE' /home/learner/lab/task-split/chain.pem 2>&1) $(openssl x509 -in /home/learner/lab/task-split/chain.pem -noout -ext basicConstraints 2>&1 | grep -c 'CA:TRUE')"
    expect: "1 1"
  - name: chain.pem completes the path from cert.pem to the lab root
    run: openssl verify -CAfile /etc/nlab/ca/ca.crt -untrusted /home/learner/lab/task-split/chain.pem /home/learner/lab/task-split/cert.pem 2>&1
    expect: "/home/learner/lab/task-split/cert.pem: OK"
  - name: https://static.example.test/ answers and curl trusts it
    run: curl -sS -m 10 https://static.example.test/ 2>&1
    expect: "static split"
    within: 30
  - name: nginx sends the leaf and the intermediate
    run: timeout 10 openssl s_client -connect static.example.test:443 -servername static.example.test -showcerts < /dev/null 2>/dev/null | grep -c 'BEGIN CERTIFICATE'
    expect: "2"
solution: |
  awk '/BEGIN CERTIFICATE/{n++} n==1' ~/lab/task-split/fullchain.pem > ~/lab/task-split/cert.pem
  awk '/BEGIN CERTIFICATE/{n++} n>1' ~/lab/task-split/fullchain.pem > ~/lab/task-split/chain.pem
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name static.example.test;
      ssl_certificate     /home/learner/lab/task-split/fullchain.pem;
      ssl_certificate_key /home/learner/lab/task-split/privkey.pem;
      default_type text/plain;
      return 200 "static split\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: lc-sign
title: Sign a request as the CA
goal: |
  Play both sides. In `/home/learner/lab/task-csr`, make an ECDSA P-256 key `api.key` and a signing request `api.csr` asking for the names `api.example.test` and `admin.example.test`. Then, as the CA, sign it with the lab's root (`/etc/nlab/ca/ca.crt` and `ca.key`) into `api.crt`: a server certificate (not a CA, for TLS server authentication) valid for 30 days, carrying both requested names.
hints:
  - "`openssl req -new -key api.key -subj '/CN=api.example.test' -addext 'subjectAltName = DNS:..., DNS:...' -out api.csr`"
  - "Put `basicConstraints = critical, CA:FALSE` and `extendedKeyUsage = serverAuth` in an extension file."
  - "`openssl x509 -req ... -copy_extensions copy -extfile FILE -days 30` keeps the requested names."
checks:
  - name: The request carries a valid self-signature
    run: openssl req -in /home/learner/lab/task-csr/api.csr -noout -verify 2>&1 | grep -c -i 'verify ok'
    expect: "1"
  - name: The certificate chains to a root the machine trusts
    run: openssl verify /home/learner/lab/task-csr/api.crt 2>&1
    expect: "/home/learner/lab/task-csr/api.crt: OK"
  - name: Both names are in it
    run: |
      for h in api.example.test admin.example.test; do openssl x509 -in /home/learner/lab/task-csr/api.crt -noout -checkhost $h 2>&1; done | grep -c 'does match'
    expect: "2"
  - name: It is valid for 30 days
    run: |
      f=/home/learner/lab/task-csr/api.crt; python3 -c 'import ssl, sys; print(int((ssl.cert_time_to_seconds(sys.argv[2]) - ssl.cert_time_to_seconds(sys.argv[1])) // 86400))' "$(openssl x509 -in $f -noout -startdate 2>&1 | cut -d= -f2)" "$(openssl x509 -in $f -noout -enddate 2>&1 | cut -d= -f2)" 2>&1
    expect: "30"
  - name: It is not a CA and is for TLS servers
    run: |
      f=/home/learner/lab/task-csr/api.crt; echo "$(openssl x509 -in $f -noout -ext basicConstraints 2>&1 | grep -c 'CA:FALSE') $(openssl x509 -in $f -noout -ext extendedKeyUsage 2>&1 | grep -c 'TLS Web Server Authentication')"
    expect: "1 1"
  - name: api.key is the certificate's key
    run: |
      a=$(openssl x509 -in /home/learner/lab/task-csr/api.crt -noout -pubkey 2>&1 | openssl sha256); b=$(openssl pkey -in /home/learner/lab/task-csr/api.key -pubout 2>&1 | openssl sha256); [ "$a" = "$b" ] && echo match || echo "mismatch: $a / $b"
    expect: "match"
solution: |
  mkdir -p ~/lab/task-csr
  openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ~/lab/task-csr/api.key
  openssl req -new -key ~/lab/task-csr/api.key -subj '/CN=api.example.test' -addext 'subjectAltName = DNS:api.example.test, DNS:admin.example.test' -out ~/lab/task-csr/api.csr
  printf '%s\n' 'basicConstraints = critical, CA:FALSE' 'keyUsage = critical, digitalSignature' 'extendedKeyUsage = serverAuth' 'subjectKeyIdentifier = hash' 'authorityKeyIdentifier = keyid' > ~/lab/task-csr/api.ext
  openssl x509 -req -in ~/lab/task-csr/api.csr -CA /etc/nlab/ca/ca.crt -CAkey /etc/nlab/ca/ca.key -copy_extensions copy -extfile ~/lab/task-csr/api.ext -days 30 -out ~/lab/task-csr/api.crt
```
