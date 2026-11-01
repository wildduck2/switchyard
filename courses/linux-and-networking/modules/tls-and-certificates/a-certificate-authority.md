---
id: a-certificate-authority
title: "A certificate authority"
summary: "A CA run by hand with `openssl`: its directory, database and config; its key and self-signed certificate; a key and a certificate signing request for a server, and the certificate `openssl ca` issues from it; dates in the past for practice; renewing with a new key; revoking, a certificate revocation list, and a CRL published over HTTP and fetched by `openssl verify`; a self-signed certificate in one command; and `CA.pl`, the wrapper OpenSSL ships, with what it does by default that a server certificate needs otherwise."
minutes: 50
objectives:
  - Set up a CA's directory and config for `openssl ca`, with its key and self-signed certificate
  - Make a private key and a certificate signing request, and issue a certificate from it with chosen extensions and dates
  - Renew a certificate, revoke one with a reason, and publish a certificate revocation list
  - Check a certificate against a CRL with `openssl verify -crl_check`, from a file and from its distribution point
  - Make a self-signed certificate, and run a CA with `CA.pl`
sources:
  - title: "openssl-ca(1ssl)"
    url: https://docs.openssl.org/3.5/man1/openssl-ca/
  - title: "openssl-req(1ssl)"
    url: https://docs.openssl.org/3.5/man1/openssl-req/
  - title: "openssl-crl(1ssl)"
    url: https://docs.openssl.org/3.5/man1/openssl-crl/
  - title: "CA.pl(1ssl)"
    url: https://docs.openssl.org/3.5/man1/CA.pl/
  - title: "RFC 5280, section 5: CRL and CRL Extensions Profile"
    url: https://www.rfc-editor.org/rfc/rfc5280#section-5
resources:
  - title: "OpenSSL Cookbook: Creating a Private Certification Authority"
    url: https://www.feistyduck.com/library/openssl-cookbook/online/openssl-command-line/private-ca.html
    kind: book
    note: "A root and a subordinate CA with `openssl ca`, the config file line by line, and OCSP; the same shape as this lesson's."
  - title: "RFC 2986: PKCS #10, Certification Request Syntax"
    url: https://www.rfc-editor.org/rfc/rfc2986
    kind: spec
    note: "What a certificate signing request holds, and why it is signed with the key it asks a certificate for."
  - title: "Let's Encrypt: Ending OCSP Support in 2025"
    url: https://letsencrypt.org/2024/12/05/ending-ocsp/
    kind: article
    note: "Why the largest public CA moved from OCSP back to CRLs, and what browsers check instead."
  - title: "x509v3_config(5ssl)"
    url: https://docs.openssl.org/3.5/man5/x509v3_config/
    kind: reference
    note: "Every extension a config section can set, with its syntax: basicConstraints, keyUsage, crlDistributionPoints and the rest."
  - title: "smallstep step-ca"
    url: https://smallstep.com/docs/step-ca/
    kind: tool
    note: "A private CA run as a service, with ACME and short-lived certificates, for when a directory and `openssl ca` are no longer enough."
---

## What a CA keeps

A certificate authority is a key that signs, and a record of what it signed. `openssl ca` keeps that record in a directory: the lab's issuing CA is one.

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ sudo /usr/local/lib/lab/tls-lab

$ sudo ls -l /srv/ca/issuing /srv/ca/issuing/private
/srv/ca/issuing:
total 36
-rw-r--r-- 1 root root  644 Oct 31 23:24 ca.crt
-rw-r--r-- 1 root root    5 Oct 31 23:24 crlnumber
-rw-r--r-- 1 root root  144 Oct 31 23:24 index.txt
-rw-r--r-- 1 root root   20 Oct 31 23:24 index.txt.attr
-rw-r--r-- 1 root root   20 Oct 31 23:24 index.txt.attr.old
-rw-r--r-- 1 root root   72 Oct 31 23:24 index.txt.old
drwxr-xr-x 2 root root   80 Oct 31 23:24 newcerts
-rw-r--r-- 1 root root 1104 Oct 31 23:24 openssl.cnf
drwx------ 2 root root   60 Oct 31 23:24 private
-rw-r--r-- 1 root root   33 Oct 31 23:24 serial
-rw-r--r-- 1 root root   33 Oct 31 23:24 serial.old

/srv/ca/issuing/private:
total 4
-rw------- 1 root root 241 Oct 31 23:24 ca.key

$ sudo cat /srv/ca/issuing/index.txt
V	270129232404Z		C0CE5949AB31C41354ED814EB21C36CF	unknown	/CN=shop.test
V	270129232404Z		C0CE5949AB31C41354ED814EB21C36D0	unknown	/CN=blog.test
```

- **`private/ca.key`**, mode 600 in a directory of mode 700: the key. Whoever reads it can issue certificates every client of this CA trusts. Real CAs keep it in a hardware security module, which signs without ever letting the key out.
- **`ca.crt`**: the CA's certificate, signed by the root.
- **`index.txt`**: the database, one line per certificate issued, its fields separated by tabs: the status, **`V`** valid, **`R`** revoked or **`E`** expired; the expiry date as `YYMMDDHHMMSSZ`; the revocation date, empty here; the serial; a file name, always `unknown`; and the subject. **`index.txt.attr`** holds one setting, `unique_subject`, and each **`.old`** file is the copy from before the last certificate.
- **`serial`**: the next serial number, in hex, and **`crlnumber`** the next CRL's number.
- **`newcerts`**: a copy of each certificate issued, named by its serial.
- **`openssl.cnf`**: where each of these is, and the rules, which the next section writes.

## A CA of your own

A small CA for an office, in `~/lab/ca`. The directory first, with an empty database and a random first serial:

```console runnable
$ rm -rf ~/lab/ca; mkdir -p ~/lab/ca/newcerts ~/lab/ca/private ~/lab/ca/pub; cd ~/lab/ca; chmod 700 private

$ touch index.txt; openssl rand -hex 16 > serial; echo 1000 > crlnumber; cat serial
601ddadba71da858fb2af9a311448ba3
```

Then the config. Its sections are in brackets, and `openssl ca` reads the one that **`default_ca`** names:

```console runnable
$ cat > openssl.cnf <<'EOF'
> [ ca ]
> default_ca = office_ca
>
> [ office_ca ]
> dir              = $ENV::HOME/lab/ca
> database         = $dir/index.txt
> serial           = $dir/serial
> crlnumber        = $dir/crlnumber
> new_certs_dir    = $dir/newcerts
> certificate      = $dir/ca.crt
> private_key      = $dir/private/ca.key
> default_md       = sha256
> default_days     = 90
> default_crl_days = 7
> policy           = policy_loose
> copy_extensions  = copy
> unique_subject   = no
>
> [ policy_loose ]
> organizationName = optional
> commonName       = supplied
>
> [ ca_cert ]
> basicConstraints       = critical, CA:TRUE
> keyUsage               = critical, keyCertSign, cRLSign
> subjectKeyIdentifier   = hash
>
> [ server_cert ]
> basicConstraints       = critical, CA:FALSE
> keyUsage               = critical, digitalSignature
> extendedKeyUsage       = serverAuth
> subjectKeyIdentifier   = hash
> authorityKeyIdentifier = keyid
> crlDistributionPoints  = URI:http://shop.test:8080/office.crl
> EOF
```

- **`dir`**: the CA's directory. **`$ENV::HOME`** reads the variable `HOME`, and **`$dir`** the setting above, in the same section.
- **`default_days`** and **`default_crl_days`**: how long a certificate, and a CRL, is valid unless the command says otherwise.
- **`policy`**: which parts of a request's subject must be there, **`supplied`**, may be, **`optional`**, or must equal the CA's own, **`match`**. Parts not listed are dropped.
- **`copy_extensions = copy`**: extensions the request asks for, its SAN above all, go into the certificate, unless the section sets them already. **`copyall`** would let a request's `basicConstraints` replace the section's, and a request asking for `CA:TRUE` would become a CA.
- **`unique_subject = no`**: two valid certificates may have the same subject, as a renewal needs.
- **`[ ca_cert ]`** and **`[ server_cert ]`**: the extensions for the CA's own certificate and for the servers'; `-extensions` picks one. **`crlDistributionPoints`** tells clients where this CA's revocation list is.

The CA's key, and its certificate, which it signs itself: **`req -x509`** writes a certificate instead of a request:

```console runnable
$ openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out private/ca.key; ls -l private
total 4
-rw------- 1 learner learner 241 Oct 31 23:24 ca.key

$ openssl req -config openssl.cnf -new -x509 -key private/ca.key -out ca.crt -days 3650 -subj "/O=Office/CN=Office Root CA" -extensions ca_cert

$ openssl x509 -in ca.crt -noout -subject -issuer -dates -ext basicConstraints,keyUsage
subject=O=Office, CN=Office Root CA
issuer=O=Office, CN=Office Root CA
notBefore=Oct 31 23:24:04 2026 GMT
notAfter=Oct 28 23:24:04 2036 GMT
X509v3 Basic Constraints: critical
    CA:TRUE
X509v3 Key Usage: critical
    Certificate Sign, CRL Sign
```

- **`genpkey`**: a P-256 key, mode 600 as OpenSSL writes private keys.
- **`-days 3650`**: ten years. A root lives long, as every client has to be given it again when it changes.
- One CA, here, signs servers itself; the lab's has a root and an issuing CA under it, so the root's key can stay offline.

## A key and a request

A server's key is made where the server runs, and never leaves it. The CA gets a **certificate signing request**, CSR: the subject, the public key and the extensions wanted, signed with the private key:

```console runnable
$ openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out wiki.key

$ openssl req -new -key wiki.key -out wiki.csr -subj /CN=wiki.test -addext "subjectAltName=DNS:wiki.test,DNS:www.wiki.test"

$ openssl req -in wiki.csr -noout -text -verify | grep -v -E '^ {20}([0-9a-f]{2}:)+[0-9a-f]{0,2}$'
Certificate request self-signature verify OK
Certificate Request:
    Data:
        Version: 1 (0x0)
        Subject: CN=wiki.test
        Subject Public Key Info:
            Public Key Algorithm: id-ecPublicKey
                Public-Key: (256 bit)
                pub:
                ASN1 OID: prime256v1
                NIST CURVE: P-256
        Attributes:
            Requested Extensions:
                X509v3 Subject Alternative Name:
                    DNS:wiki.test, DNS:www.wiki.test
    Signature Algorithm: ecdsa-with-SHA256
    Signature Value:
        30:46:02:21:00:9a:a3:11:af:7a:c8:0b:31:5e:8b:11:43:89:
        4f:31:a5:e3:fe:53:0c:db:93:b0:ec:93:86:05:ad:39:ef:a5:
        ca:02:21:00:e7:43:82:b2:67:a3:24:2c:8c:a4:c9:6e:e9:ba:
        63:cb:b5:da:68:3f:3c:28:ef:fe:00:c9:08:37:e6:d4:ed:0d
```

- **`-subj`** sets the subject without questions; **`-addext`** asks for an extension, here the SAN.
- **`-verify`** checks the request's signature, **`self-signature verify OK`**: whoever made it holds the private key. A CA checks this before it signs.
- **`Requested Extensions`**: what the requester wants. The CA decides what it gets.

## Issuing

**`openssl ca`** signs a request by the config's rules. **`-extensions server_cert`** picks the section, **`-batch`** answers its questions yes, and **`-notext`** writes the certificate alone, without a text dump before it:

```console runnable
$ openssl ca -config openssl.cnf -batch -notext -extensions server_cert -in wiki.csr -out wiki.crt
Using configuration from openssl.cnf
Check that the request matches the signature
Signature ok
The Subject's Distinguished Name is as follows
commonName            :ASN.1 12:'wiki.test'
Certificate is to be certified until Jan 29 23:24:04 2027 GMT (90 days)

Write out database with 1 new entries
Database updated

$ cat index.txt; cat serial; ls newcerts
V	270129232404Z		601DDADBA71DA858FB2AF9A311448BA3	unknown	/CN=wiki.test
601DDADBA71DA858FB2AF9A311448BA4
601DDADBA71DA858FB2AF9A311448BA3.pem

$ openssl x509 -in wiki.crt -noout -subject -issuer -ext subjectAltName,crlDistributionPoints
subject=CN=wiki.test
issuer=O=Office, CN=Office Root CA
X509v3 CRL Distribution Points:
    Full Name:
      URI:http://shop.test:8080/office.crl

X509v3 Subject Alternative Name:
    DNS:wiki.test, DNS:www.wiki.test

$ openssl verify -CAfile ca.crt wiki.crt
wiki.crt: OK
```

- **`Signature ok`**: the request's own signature, as `req -verify` checked.
- **`The Subject's Distinguished Name`**: the subject after the policy, `CN` alone here.
- **`(90 days)`**: `default_days`.
- **`Write out database with 1 new entries`**: a new line in `index.txt`, the serial counted on by one, and a copy in `newcerts`.
- The SAN came from the request, by `copy_extensions`, and is added after the section's extensions; the CRL's address came from the section.

## Dates

**`-days`** sets how long; **`-startdate`** and **`-enddate`** set the two dates themselves, past ones too, to make an expired certificate to test with:

```console runnable
$ openssl ca -config openssl.cnf -batch -notext -extensions server_cert -in wiki.csr -out old.crt -startdate 20250101000000Z -enddate 20250401000000Z 2>&1 | tail -1
Database updated

$ openssl x509 -in old.crt -noout -dates; openssl verify -CAfile ca.crt old.crt
notBefore=Jan  1 00:00:00 2025 GMT
notAfter=Apr  1 00:00:00 2025 GMT
CN=wiki.test
error 10 at 0 depth lookup: certificate has expired
error old.crt: verification failed
```

**`error 10`**: the certificate has expired. The dates are part of what the CA signs: changing them on the server's side breaks the signature, so a certificate is renewed by issuing a new one.

## Renewing

A renewal is a new certificate: a new serial, new dates, and, best, a new key, so that a key copied long ago stops being of use:

```console runnable
$ openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out wiki2.key; openssl req -new -key wiki2.key -out wiki2.csr -subj /CN=wiki.test -addext "subjectAltName=DNS:wiki.test,DNS:www.wiki.test"

$ openssl ca -config openssl.cnf -batch -notext -extensions server_cert -in wiki2.csr -out wiki2.crt 2>&1 | tail -1
Database updated

$ cut -f1,4,6 index.txt
V	601DDADBA71DA858FB2AF9A311448BA3	/CN=wiki.test
V	601DDADBA71DA858FB2AF9A311448BA4	/CN=wiki.test
V	601DDADBA71DA858FB2AF9A311448BA5	/CN=wiki.test
```

Three certificates for `wiki.test`, by serial: the first, the expired one, and the renewal. `index.txt` still says `V` for the expired one; **`openssl ca -updatedb`** marks those `E`. The server moves to the new certificate and key, and the old certificate stays valid until it expires, unless the CA revokes it.

## Revoking

A CA **revokes** a certificate whose key may have leaked, or that is no longer wanted, and lists it in a **certificate revocation list**, CRL, which it signs:

```console runnable
$ openssl ca -config openssl.cnf -revoke wiki.crt -crl_reason superseded
Using configuration from openssl.cnf
Revoking Certificate 601DDADBA71DA858FB2AF9A311448BA3.
Database updated

$ cut -f1-4 index.txt | head -1
R	270129232404Z	261031232404Z,superseded	601DDADBA71DA858FB2AF9A311448BA3

$ openssl ca -config openssl.cnf -gencrl -out office.crl
Using configuration from openssl.cnf

$ openssl crl -in office.crl -noout -text | grep -v -E '^ {8}([0-9a-f]{2}:)+[0-9a-f]{0,2}$'
Certificate Revocation List (CRL):
        Version 2 (0x1)
        Signature Algorithm: ecdsa-with-SHA256
        Issuer: O=Office, CN=Office Root CA
        Last Update: Oct 31 23:24:04 2026 GMT
        Next Update: Nov  7 23:24:04 2026 GMT
        CRL extensions:
            X509v3 CRL Number:
                4096
Revoked Certificates:
    Serial Number: 601DDADBA71DA858FB2AF9A311448BA3
        Revocation Date: Oct 31 23:24:04 2026 GMT
        CRL entry extensions:
            X509v3 CRL Reason Code:
                Superseded
    Signature Algorithm: ecdsa-with-SHA256
    Signature Value:
```

- **`R`**, and the date and reason after the expiry. The reasons: `unspecified`, `keyCompromise`, `CACompromise`, `affiliationChanged`, `superseded`, `cessationOfOperation`, `certificateHold` and `removeFromCRL`.
- **`Last Update`** and **`Next Update`**: when the CRL was made, and when the next comes, `default_crl_days` later. A client holding a CRL past its Next Update treats it as stale, so a CA makes a new one well before, revoked certificates or not.
- **`CRL Number`**: `crlnumber`'s 1000, in hex, 4096; each CRL counts up.
- **`Revoked Certificates`**: each serial, its date and its reason. A certificate that has expired drops off the list, as no client would accept it anyway.

**`openssl verify -crl_check`** checks the leaf against a CRL:

```console runnable
$ openssl verify -crl_check -CAfile ca.crt -CRLfile office.crl wiki.crt wiki2.crt
CN=wiki.test
error 23 at 0 depth lookup: certificate revoked
error wiki.crt: verification failed
wiki2.crt: OK
```

**`error 23`**: revoked. `wiki2.crt`, the renewal, is fine.

## Publishing the list

Clients find the CRL at the address in the certificate's **CRL Distribution Points**. It is served over plain HTTP, as it is signed, and a client checking a server's certificate could not yet trust HTTPS; and in DER, as RFC 5280 asks. `python3 -m http.server` serves `pub` on port 8080, as you, with `-p User=`:

```console runnable
$ openssl crl -in office.crl -outform der -out pub/office.crl

$ sudo systemd-run --unit crl-web -p User=$USER -p WorkingDirectory=$HOME/lab/ca/pub python3 -m http.server 8080
Running as unit: crl-web.service; invocation ID: e528c84bd9f34a848e38e390354dd714

$ sleep 1; curl -sI http://shop.test:8080/office.crl | head -3
HTTP/1.0 200 OK
Server: SimpleHTTP/0.6 Python/3.14.4
Date: Sat, 31 Oct 2026 23:24:05 GMT

$ openssl verify -crl_check -crl_download -CAfile ca.crt wiki.crt wiki2.crt
CN=wiki.test
error 23 at 0 depth lookup: certificate revoked
error wiki.crt: verification failed
wiki2.crt: OK
```

- **`pub`**, a directory of its own: the web server reads nothing else, and not `private`.
- **`-crl_download`**: `openssl verify` fetches each certificate's CRL from its distribution point.

The other way to ask is **OCSP**, a server that answers for one certificate at a time. Let's Encrypt turned its OCSP off in August 2025 and went back to CRLs: each OCSP query told the CA which site its user visited. Browsers do not download CRLs on each connection either: they get compressed lists of revoked certificates from their makers, Firefox's CRLite and Chrome's CRLSets. Short lives, 90 days or less, do the rest.

## A self-signed certificate

For a test, a certificate that signs itself, with its key, in one command: **`req -x509 -newkey`**, and **`-noenc`** to leave the key unencrypted:

```console runnable
$ openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc -keyout dev.key -out dev.crt -days 30 -subj /CN=dev.test -addext "subjectAltName=DNS:dev.test,DNS:localhost"
-----

$ openssl x509 -in dev.crt -noout -subject -issuer -dates -ext basicConstraints,subjectAltName
subject=CN=dev.test
issuer=CN=dev.test
notBefore=Oct 31 23:24:05 2026 GMT
notAfter=Nov 30 23:24:05 2026 GMT
X509v3 Basic Constraints: critical
    CA:TRUE
X509v3 Subject Alternative Name:
    DNS:dev.test, DNS:localhost
```

- **`-----`**: `req` prints it, to stderr, once it has made the new key.
- **`subject`** and **`issuer`** are the same: nothing vouches for it, and every client refuses it until told to trust this one certificate, which *Certificate errors* does.
- **`CA:TRUE`**: `req -x509` adds the extensions of the system's `openssl.cnf` for a CA, `v3_ca`. Some clients refuse a CA certificate as a server's own; `-addext "basicConstraints=critical,CA:FALSE"` makes it a leaf.

## CA.pl

**`CA.pl`**, at `/usr/lib/ssl/misc/CA.pl`, is a Perl script OpenSSL ships, which runs the same commands with the system's `/usr/lib/ssl/openssl.cnf`, in a directory `demoCA` under the current one. It prints each command it runs between `====` lines, and its exit status after `==>`. **`-newca`** makes the CA, and asks first for an existing CA certificate's file, which `echo` answers with Enter; **`-extra-req`** passes options to `openssl req`. The `grep` drops the dots of RSA key generation:

```console runnable
$ rm -rf ~/lab/office; mkdir -p ~/lab/office; cd ~/lab/office

$ echo | /usr/lib/ssl/misc/CA.pl -newca -extra-req "-noenc -subj '/O=Office/CN=Office CA'" 2>&1 | grep -E 'mandatory|==>'
==> 0
The mandatory countryName field was missing
==> 256

$ rm -rf demoCA; echo | /usr/lib/ssl/misc/CA.pl -newca -extra-req "-noenc -subj '/C=GB/ST=London/O=Office/CN=Office CA'" 2>&1 | grep -v -E '^[.+*-]+$'
CA certificate filename (or enter to create)
Making CA certificate ...
====
openssl req -new -keyout ./demoCA/private/cakey.pem -out ./demoCA/careq.pem -noenc -subj /C=GB/ST=London/O=Office/CN=Office CA
==> 0
====
====
openssl ca -create_serial -out ./demoCA/cacert.pem -days 1095 -batch -keyfile ./demoCA/private/cakey.pem -selfsign -extensions v3_ca -infiles ./demoCA/careq.pem
Using configuration from /usr/lib/ssl/openssl.cnf
Check that the request matches the signature
Signature ok
Certificate Details:
        Serial Number:
            4e:04:e8:b5:54:d4:70:fb:88:86:78:9d:c2:39:fb:6d:2d:86:f5:42
        Validity
            Not Before: Oct 31 23:24:05 2026 GMT
            Not After : Oct 30 23:24:05 2029 GMT
        Subject:
            countryName               = GB
            stateOrProvinceName       = London
            organizationName          = Office
            commonName                = Office CA
        X509v3 extensions:
            X509v3 Subject Key Identifier:
                64:1D:59:EA:44:11:CE:99:1B:E2:99:8A:B0:7E:0C:C0:F8:1D:67:58
            X509v3 Authority Key Identifier:
                64:1D:59:EA:44:11:CE:99:1B:E2:99:8A:B0:7E:0C:C0:F8:1D:67:58
            X509v3 Basic Constraints: critical
                CA:TRUE
Certificate is to be certified until Oct 30 23:24:05 2029 GMT (1095 days)

Write out database with 1 new entries
Database updated
==> 0
====
CA certificate is in ./demoCA/cacert.pem
```

- The first try fails: the system's config signs the CA's own certificate under **`policy_match`**, which wants a country, a state and an organization, the same as the CA's.
- **`demoCA/private/cakey.pem`** is an RSA key, `req`'s default, and the CA is valid for **1095 days**, three years.

**`-newreq-nodes`** makes a key and a request, with no passphrase, in `newkey.pem` and `newreq.pem`, and **`-sign`** signs `newreq.pem` into `newcert.pem`, asking twice, which `printf` answers:

```console runnable
$ /usr/lib/ssl/misc/CA.pl -newreq-nodes -extra-req "-subj /CN=wiki.test -addext subjectAltName=DNS:wiki.test" 2>&1 | tail -1
Request is in newreq.pem, private key is in newkey.pem

$ printf 'y\ny\n' | /usr/lib/ssl/misc/CA.pl -sign 2>&1 | grep -E '^openssl|\[y/n\]|Signed|==>'
openssl ca -policy policy_anything -out newcert.pem -infiles newreq.pem
Sign the certificate? [y/n]:
1 out of 1 certificate requests certified, commit? [y/n]Write out database with 1 new entries
==> 0
Signed certificate is in newcert.pem

$ openssl x509 -in newcert.pem -noout -subject -issuer -ext subjectAltName,basicConstraints; head -1 newcert.pem
subject=CN=wiki.test
issuer=C=GB, ST=London, O=Office, CN=Office CA
X509v3 Basic Constraints:
    CA:FALSE
Certificate:

$ /usr/lib/ssl/misc/CA.pl -verify newcert.pem 2>&1 | grep OK
newcert.pem: OK
```

- **`-policy policy_anything`**: what it signs needs only a CN.
- No **SAN**: the system's config does not copy the request's extensions, so the certificate names `wiki.test` only in its CN, and browsers refuse it. A CA meant for servers needs its own config, with `copy_extensions` and a server section, as `~/lab/ca` has. `CA.pl` reads one from the variable **`OPENSSL_CONFIG`**, as `"-config FILE"`.
- **`Certificate:`**: `newcert.pem` starts with a text dump; the PEM follows it.

Revoking and the CRL work the same way, with the reason after the file:

```console runnable
$ /usr/lib/ssl/misc/CA.pl -revoke newcert.pem superseded 2>&1 | grep -E '^Revoking|==>'
Revoking Certificate 4E04E8B554D470FB8886789DC239FB6D2D86F543.
==> 0

$ /usr/lib/ssl/misc/CA.pl -crl 2>&1 | tail -1; openssl crl -in demoCA/crl/crl.pem -noout -nextupdate
Generated CRL is in ./demoCA/crl/crl.pem
nextUpdate=Nov 30 23:24:05 2026 GMT
```

`CA.pl` is for trying things; a CA that issues for real wants its own config and directory, and is often a service, such as `step-ca`, by now.

## Cleaning up

```console runnable
$ sudo systemctl stop crl-web; cd; rm -rf ~/lab/ca ~/lab/office
```

```mistakes
- **Leaving the CA's key readable.** Anyone who reads it can issue certificates every client of the CA trusts. `private` at 700, the key at 600, and offline for a root.
- **Setting `copy_extensions = copyall`.** A request's `basicConstraints = CA:TRUE` then replaces the section's, and the requester gets a CA. Use `copy`, with the section setting `basicConstraints` and `keyUsage`.
- **Forgetting the SAN in the request.** Without it, and without a section that adds one, the certificate names its host only in the CN, which clients ignore.
- **Renewing with the old key after a leak.** A new certificate for a leaked key is still a leaked key. Make a new key, and revoke the old certificate.
- **Revoking without a new CRL.** Clients see the list they have until its Next Update. Run `-gencrl` and publish it each time.
- **Letting the CRL go past its Next Update.** A stale CRL makes `-crl_check` fail for every certificate of the CA, `error 12`, CRL has expired. Make a new one on a timer, revocations or not.
- **Serving the CRL over HTTPS only.** A client checking a certificate cannot yet trust the connection it would fetch the list over. The list is signed: plain HTTP is right.
- **Leaving `unique_subject` at its default.** `yes` refuses a second valid certificate with the same subject, `There is already a certificate for`, so a renewal fails until the old one is revoked.
```

```quiz
id: ca-csr
question: "What does a certificate signing request hold?"
options:
  - text: "The subject, the public key and the extensions asked for, signed with the private key"
    correct: true
  - "The private key, encrypted for the CA"
  - "The CA's signature, which the server checks"
  - "The certificate chain the server will send"
explain: "The private key never leaves the server. The request's signature proves that whoever sent it holds the key it names."
```

```quiz
id: ca-extensions-section
question: "With `copy_extensions = copy`, a request asks for `subjectAltName=DNS:wiki.test` and `basicConstraints=CA:TRUE`, and the section in `-extensions` sets `basicConstraints = critical, CA:FALSE`. What does the certificate get?"
options:
  - text: "The SAN, and `CA:FALSE`: `copy` adds only what the section does not set"
    correct: true
  - "The SAN, and `CA:TRUE`, as the request asked"
  - "Neither of the request's extensions"
  - "Nothing: the request is refused"
explain: "`copy` copies a requested extension only if the section has none of that kind. `copyall` would let the request's `CA:TRUE` win."
```

```quiz
id: ca-index
question: "A line of `index.txt` starts with `R`. What does that mean?"
options:
  - text: "The certificate is revoked; the next fields hold its expiry, and its revocation date and reason"
    correct: true
  - "The certificate was renewed"
  - "The request was refused"
  - "The certificate is a root"
explain: "`V` is valid, `R` revoked and `E` expired. `-gencrl` lists every `R` that has not yet expired."
```

```quiz
id: ca-renew
question: "Why does renewing a certificate mean issuing a new one, rather than changing the old one's end date?"
options:
  - text: "The dates are part of what the CA signs; changing them breaks the signature"
    correct: true
  - "Certificates are read-only files"
  - "A certificate's end date is set by the client"
  - "Only roots can be renewed in place"
explain: "Everything in the `tbsCertificate`, the dates included, is under the signature. A renewal gets a new serial and new dates, and best a new key."
```

```quiz
id: ca-next-update
question: "A CRL's Next Update has passed, and no new one was made. What does `openssl verify -crl_check` say for the CA's certificates?"
options:
  - text: "It fails for all of them, as the CRL has expired"
    correct: true
  - "Nothing changes until a certificate is revoked"
  - "It skips the CRL and says OK"
  - "It fails only for the revoked ones"
explain: "A stale list cannot say what was revoked since. Clients treat it as missing, and a check that needs one fails, `error 12`."
```

```quiz
id: ca-crl-http
question: "Why is a CRL usually served over plain HTTP?"
options:
  - text: "It is signed by the CA, so it needs no channel to protect it, and a client checking a certificate cannot yet trust HTTPS"
    correct: true
  - "HTTPS cannot carry binary files"
  - "CRLs are secret, and HTTP hides them"
  - "Browsers fetch it before DNS works"
explain: "The CA's signature makes the list tamper-evident wherever it comes from. Fetching it over HTTPS could need the very check it is for."
```

```quiz
id: ca-self-signed
question: "What makes `openssl req -x509 -newkey ec ... -subj /CN=dev.test` different from `openssl req -new`?"
options:
  - text: "It writes a certificate signed with its own new key, instead of a request for a CA"
    correct: true
  - "It writes the key in DER"
  - "It sends the request to a CA"
  - "It makes a CA's directory"
explain: "`-x509` signs the request's contents with the key at once; subject and issuer are the same, and no CA vouches for it."
```

```quiz
id: ca-capl-san
question: "A certificate from `CA.pl -sign`, with the system's config, for a request that asked for a SAN, has no SAN. Why?"
options:
  - text: "The system's `openssl.cnf` does not copy requested extensions; its `copy_extensions` line is commented out"
    correct: true
  - "`CA.pl` cannot make EC keys"
  - "The request's signature failed"
  - "SANs are only for roots"
explain: "Without `copy_extensions`, `openssl ca` uses only the section's extensions. A CA for servers needs its own config, which `OPENSSL_CONFIG` points `CA.pl` to."
```

```task
id: ca-issue-intranet
title: A certificate from the issuing CA
goal: |
  In the lab machine, `tls-lab` has run. Issue a server certificate for `intranet.test` from the lab's issuing CA, `/srv/ca/issuing`, with its config and its `server_cert` extensions: make a key, `~/lab/intranet.key`, and a request for `intranet.test` that names both `intranet.test` and `www.intranet.test`, and write the certificate to `~/lab/intranet.crt`. Then put the certificate and the issuing CA's, in that order, in `~/lab/intranet.chain.crt`, as a server sends them.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; rm -f /home/learner/lab/intranet.key /home/learner/lab/intranet.csr /home/learner/lab/intranet.crt /home/learner/lab/intranet.chain.crt'
hints:
  - '`openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ~/lab/intranet.key` makes the key; `openssl req -new -key ... -subj /CN=intranet.test -addext "subjectAltName=DNS:intranet.test,DNS:www.intranet.test" -out ~/lab/intranet.csr` the request.'
  - 'The CA''s key is root''s: `sudo openssl ca -config /srv/ca/issuing/openssl.cnf -batch -notext -extensions server_cert -in ~/lab/intranet.csr -out ~/lab/intranet.crt`.'
  - '`cat ~/lab/intranet.crt /srv/ca/issuing/ca.crt > ~/lab/intranet.chain.crt`; `openssl verify -CAfile /srv/ca/root/ca.crt -untrusted /srv/ca/issuing/ca.crt ~/lab/intranet.crt` should say OK.'
checks:
  - name: intranet.crt chains to the lab's root through the issuing CA
    run: |
      lab run 'openssl verify -CAfile /srv/ca/root/ca.crt -untrusted /srv/ca/issuing/ca.crt /home/learner/lab/intranet.crt 2>&1'
    expect: "/home/learner/lab/intranet.crt: OK"
  - name: it names intranet.test and www.intranet.test, for servers
    run: |
      lab run 'for e in subjectAltName extendedKeyUsage; do openssl x509 -in /home/learner/lab/intranet.crt -noout -ext $e 2>/dev/null | grep -v X509v3; done | tr -s " \n" " "'
    expect: "DNS:intranet.test, DNS:www.intranet.test TLS Web Server Authentication"
  - name: intranet.key fits it
    run: |
      lab run 'a=$(openssl x509 -in /home/learner/lab/intranet.crt -noout -pubkey 2>/dev/null); b=$(openssl pkey -in /home/learner/lab/intranet.key -pubout 2>/dev/null); [ -n "$a" ] && [ "$a" = "$b" ] && echo fits'
    expect: fits
  - name: intranet.chain.crt holds the certificate, then the issuing CA's
    run: |
      lab run 'openssl crl2pkcs7 -nocrl -certfile /home/learner/lab/intranet.chain.crt 2>/dev/null | openssl pkcs7 -print_certs -noout 2>/dev/null | grep ^subject | tr "\n" " "'
    expect: "subject=CN=intranet.test subject=O=Lab, CN=Lab Issuing CA "
solution: |
  lab run 'cd /home/learner/lab; openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out intranet.key; openssl req -new -key intranet.key -subj /CN=intranet.test -addext "subjectAltName=DNS:intranet.test,DNS:www.intranet.test" -out intranet.csr; openssl ca -config /srv/ca/issuing/openssl.cnf -batch -notext -extensions server_cert -in intranet.csr -out intranet.crt; cat intranet.crt /srv/ca/issuing/ca.crt > intranet.chain.crt'
```

```task
id: ca-revoke-shop
title: A leaked key
goal: |
  In the lab machine, `shop.test`'s private key has leaked. Revoke its certificate, `/etc/ssl/lab/shop.test.crt`, in the issuing CA, `/srv/ca/issuing`, with the reason `keyCompromise`, and write a new CRL, in PEM, to `/srv/ca/issuing/crl.pem`. `blog.test`'s certificate must stay good.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; rm -f /srv/ca/issuing/crl.pem'
hints:
  - '`sudo openssl ca -config /srv/ca/issuing/openssl.cnf -revoke FILE -crl_reason keyCompromise` revokes.'
  - '`sudo openssl ca -config /srv/ca/issuing/openssl.cnf -gencrl -out /srv/ca/issuing/crl.pem` writes the list.'
  - '`openssl verify -crl_check -CAfile /srv/ca/root/ca.crt -untrusted /srv/ca/issuing/ca.crt -CRLfile /srv/ca/issuing/crl.pem /etc/ssl/lab/shop.test.crt` should say `certificate revoked`.'
checks:
  - name: the CA's database has shop.test revoked for keyCompromise
    run: |
      lab run 'awk -F "\t" "\$6 == \"/CN=shop.test\" {print \$1, \$3}" /srv/ca/issuing/index.txt | sed "s/ [0-9]*Z,/ /"'
    expect: R keyCompromise
  - name: with crl.pem, shop.test's certificate fails as revoked
    run: |
      lab run 'openssl verify -crl_check -CAfile /srv/ca/root/ca.crt -untrusted /srv/ca/issuing/ca.crt -CRLfile /srv/ca/issuing/crl.pem /etc/ssl/lab/shop.test.crt 2>&1 | grep -o "certificate revoked"'
    expect: certificate revoked
  - name: blog.test's still passes with it
    run: |
      lab run 'openssl verify -crl_check -CAfile /srv/ca/root/ca.crt -untrusted /srv/ca/issuing/ca.crt -CRLfile /srv/ca/issuing/crl.pem /etc/ssl/lab/blog.test.crt 2>&1'
    expect: "/etc/ssl/lab/blog.test.crt: OK"
solution: |
  lab run 'openssl ca -config /srv/ca/issuing/openssl.cnf -revoke /etc/ssl/lab/shop.test.crt -crl_reason keyCompromise; openssl ca -config /srv/ca/issuing/openssl.cnf -gencrl -out /srv/ca/issuing/crl.pem'
```

```task
id: ca-capl-office
title: An office CA with CA.pl
goal: |
  In `~/lab/office` in the lab machine, set up a CA with `CA.pl` whose certificate's subject is `C=GB, ST=London, O=Office, CN=Office CA`, with no passphrase on its key. Then make a key and a request for `printer.office.test`, with no passphrase, and sign it with that CA, so that the printer's certificate is in `~/lab/office/newcert.pem`.
setup: |
  lab stop
  lab run 'rm -rf /home/learner/lab/office; mkdir -p /home/learner/lab/office; chown learner:learner /home/learner/lab/office'
hints:
  - '`echo | /usr/lib/ssl/misc/CA.pl -newca -extra-req "-noenc -subj ''/C=GB/ST=London/O=Office/CN=Office CA''"`, in `~/lab/office`, makes the CA in `demoCA`; `echo` answers its first question.'
  - '`/usr/lib/ssl/misc/CA.pl -newreq-nodes -extra-req "-subj /CN=printer.office.test"` makes the key and the request.'
  - '`printf "y\ny\n" | /usr/lib/ssl/misc/CA.pl -sign` signs `newreq.pem` into `newcert.pem`, answering both questions.'
checks:
  - name: demoCA/cacert.pem is the Office CA, which signed itself
    run: |
      lab run 'openssl x509 -in /home/learner/lab/office/demoCA/cacert.pem -noout -subject -issuer 2>/dev/null | tr "\n" " "'
    expect: "subject=C=GB, ST=London, O=Office, CN=Office CA issuer=C=GB, ST=London, O=Office, CN=Office CA "
  - name: newcert.pem is printer.office.test's, from the Office CA
    run: |
      lab run 'cd /home/learner/lab/office && openssl x509 -in newcert.pem -noout -subject 2>/dev/null && openssl verify -CAfile demoCA/cacert.pem newcert.pem 2>&1'
    expect: |
      subject=CN=printer.office.test
      newcert.pem: OK
solution: |
  lab run 'cd /home/learner/lab/office; echo | /usr/lib/ssl/misc/CA.pl -newca -extra-req "-noenc -subj /C=GB/ST=London/O=Office/CN=Office\ CA" >/dev/null 2>&1; /usr/lib/ssl/misc/CA.pl -newreq-nodes -extra-req "-subj /CN=printer.office.test" >/dev/null 2>&1; printf "y\ny\n" | /usr/lib/ssl/misc/CA.pl -sign >/dev/null 2>&1'
```
