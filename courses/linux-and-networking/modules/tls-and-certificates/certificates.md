---
id: certificates
title: "Certificates"
summary: "What a certificate says and who vouches for it: `shop.test`'s certificate read whole with `openssl x509 -text`, and then field by field, the subject, the issuer, the dates, the serial and the public key; its extensions, the names in subjectAltName that clients check, what the key may be used for, and whether it may sign other certificates; the PEM and DER forms, and the ASN.1 inside; the chain from the leaf to the issuing CA to the root, followed by the key identifiers and checked with `openssl verify`; what a server sends, saved with `-showcerts`; a public root from the system's store; and keys matched to certificates, fingerprints, and PKCS#12 files."
minutes: 45
objectives:
  - Read a certificate's subject, issuer, validity, serial, public key and extensions with `openssl x509`
  - Say which names a certificate is valid for, from its subjectAltName, and check a name and a date with `-checkhost` and `-checkend`
  - Follow a chain from a leaf to its root by issuer and key identifier, and check it with `openssl verify -untrusted`
  - Convert a certificate between PEM, DER and PKCS#12, and tell the forms apart
  - Check that a private key belongs to a certificate, by its public key
sources:
  - title: "RFC 5280: Internet X.509 Public Key Infrastructure Certificate and CRL Profile"
    url: https://www.rfc-editor.org/rfc/rfc5280
  - title: "openssl-x509(1ssl)"
    url: https://docs.openssl.org/3.5/man1/openssl-x509/
  - title: "openssl-verify(1ssl)"
    url: https://docs.openssl.org/3.5/man1/openssl-verify/
  - title: "openssl-pkcs12(1ssl)"
    url: https://docs.openssl.org/3.5/man1/openssl-pkcs12/
  - title: "x509v3_config(5ssl)"
    url: https://docs.openssl.org/3.5/man5/x509v3_config/
resources:
  - title: "Let's Encrypt: Chains of Trust"
    url: https://letsencrypt.org/certificates/
    kind: docs
    note: "A public CA's roots and intermediates, which issues from which, and their key types; the same shape as this lab's two CAs."
  - title: "CA/Browser Forum: Baseline Requirements"
    url: https://cabforum.org/working-groups/server/baseline-requirements/
    kind: spec
    note: "The rules public CAs follow for server certificates: the names, the extensions, and how long one may be valid."
  - title: "A Layman's Guide to a Subset of ASN.1, BER, and DER"
    url: https://luca.ntop.org/Teaching/Appunti/asn1.html
    kind: article
    note: "The encoding a certificate is written in, tag by tag, with worked examples."
  - title: "RFC 7468: Textual Encodings of PKIX, PKCS, and CMS Structures"
    url: https://www.rfc-editor.org/rfc/rfc7468
    kind: spec
    note: "PEM as files carry it: the BEGIN and END lines and their labels."
  - title: "crt.sh: Certificate Search"
    url: https://crt.sh/
    kind: tool
    note: "Every certificate public CAs have logged for a domain, searchable by name; Certificate Transparency."
---

## A certificate

A **certificate** binds a public key to a name, and is signed by someone who vouches for the binding: a **certificate authority**, CA. A client that trusts the CA, and checks its signature, then knows that the key in the certificate belongs to `shop.test`; the handshake's **CertificateVerify**, from *The TLS handshake*, proves that the server holds the private key. The format is **X.509**, version 3, from 1996; RFC 5280 sets how the web uses it.

`tls-lab` made a certificate for `shop.test`. `openssl x509 -text` decodes it; the `grep` drops the lines of hex of the key, indented 20 spaces, and of the signature, indented 8:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ sudo /usr/local/lib/lab/tls-lab

$ openssl x509 -in /etc/ssl/lab/shop.test.crt -noout -text | grep -v -E '^ {8}( {12})?([0-9a-f]{2}:)+[0-9a-f]{0,2}$'
Certificate:
    Data:
        Version: 3 (0x2)
        Serial Number:
            e4:52:15:ff:af:c7:30:35:fb:8b:9c:80:0c:d1:2c:96
        Signature Algorithm: ecdsa-with-SHA256
        Issuer: O=Lab, CN=Lab Issuing CA
        Validity
            Not Before: Oct 31 23:13:54 2026 GMT
            Not After : Jan 29 23:13:54 2027 GMT
        Subject: CN=shop.test
        Subject Public Key Info:
            Public Key Algorithm: id-ecPublicKey
                Public-Key: (256 bit)
                pub:
                ASN1 OID: prime256v1
                NIST CURVE: P-256
        X509v3 extensions:
            X509v3 Basic Constraints: critical
                CA:FALSE
            X509v3 Key Usage: critical
                Digital Signature
            X509v3 Extended Key Usage:
                TLS Web Server Authentication
            X509v3 Subject Key Identifier:
                D9:BC:9B:36:90:AA:DF:DC:4D:EC:EB:49:09:92:B7:EA:FC:EB:82:EE
            X509v3 Authority Key Identifier:
                17:0D:BA:B6:D8:89:5E:5A:26:72:7B:E4:88:60:56:E5:55:54:92:1C
            X509v3 Subject Alternative Name:
                DNS:shop.test, DNS:www.shop.test
    Signature Algorithm: ecdsa-with-SHA256
    Signature Value:
```

- **`Version: 3 (0x2)`**: X.509 version 3, the one with extensions; the field counts from 0.
- **`Serial Number`**: a number the CA gives each certificate, unique among its own. Revocation, in *A certificate authority*, names certificates by it. Public CAs use at least 64 random bits.
- **`Signature Algorithm`** and **`Issuer`**: how, and by whom, it is signed. The issuer is a **distinguished name**, DN: here an organization, **`O`**, and a common name, **`CN`**.
- **`Validity`**: the two dates it is good between, in GMT. 90 days, as `tls-lab`'s issuing CA gives; public CAs may give at most 200 since March 2026, and 47 from 2029.
- **`Subject`**: whom it names, and **`Subject Public Key Info`**: the key, an EC key on the P-256 curve, whose hex the `grep` dropped.
- The **extensions**, below, and then the CA's **signature** over all of `Data`.

## The extensions

A certificate's extensions say what it is for. Each can be **critical**: a client that does not understand a critical one must reject the certificate.

- **Subject Alternative Name**, SAN: the names it is valid for, **`DNS:shop.test`** and **`DNS:www.shop.test`**. Clients check the name they connected to against these, and only these: the `CN` in the subject is ignored when there is a SAN, and modern clients require one. A **wildcard**, `DNS:*.shop.test`, covers one label, `www.shop.test` but neither `shop.test` nor `a.b.shop.test`. Addresses go in as `IP:192.168.10.1`.
- **Basic Constraints**, **`CA:FALSE`**: this certificate may not sign others. A CA's says `CA:TRUE`.
- **Key Usage**, **`Digital Signature`**: what the key may do, here sign, as TLS 1.3's CertificateVerify does. A CA's says `Certificate Sign, CRL Sign`.
- **Extended Key Usage**, **`TLS Web Server Authentication`**, `serverAuth`: what for. A client certificate, in *Mutual TLS*, has `clientAuth`.
- **Subject Key Identifier** and **Authority Key Identifier**: a hash of this certificate's key, and of its issuer's key, which tie the chain together, below.

`-ext` prints only some extensions, and the other options one field each:

```console runnable
$ openssl x509 -in /etc/ssl/lab/shop.test.crt -noout -subject -issuer -serial -dates
subject=CN=shop.test
issuer=O=Lab, CN=Lab Issuing CA
serial=E45215FFAFC73035FB8B9C800CD12C96
notBefore=Oct 31 23:13:54 2026 GMT
notAfter=Jan 29 23:13:54 2027 GMT

$ openssl x509 -in /etc/ssl/lab/shop.test.crt -noout -ext subjectAltName,extendedKeyUsage
X509v3 Extended Key Usage:
    TLS Web Server Authentication
X509v3 Subject Alternative Name:
    DNS:shop.test, DNS:www.shop.test
```

**`-checkhost`** tells whether a name matches, and **`-checkend N`** whether the certificate is still valid in N seconds; its exit status is 0 if so:

```console runnable
$ openssl x509 -in /etc/ssl/lab/shop.test.crt -noout -checkhost www.shop.test; openssl x509 -in /etc/ssl/lab/shop.test.crt -noout -checkhost blog.test
Hostname www.shop.test does match certificate
Hostname blog.test does NOT match certificate

$ openssl x509 -in /etc/ssl/lab/shop.test.crt -noout -checkend $((30 * 86400)); echo "exit $?"
Certificate will not expire
exit 0

$ openssl x509 -in /etc/ssl/lab/shop.test.crt -noout -checkend $((100 * 86400)); echo "exit $?"
Certificate will expire
exit 1
```

A script or a monitoring check runs `-checkend` on each certificate, and warns weeks before the date.

## The file

The file is **PEM**: base64 between two lines that name what it holds. Inside is **DER**, the binary form, which `-outform der` writes:

```console runnable
$ head -2 /etc/ssl/lab/shop.test.crt; tail -1 /etc/ssl/lab/shop.test.crt
-----BEGIN CERTIFICATE-----
MIIB1zCCAXygAwIBAgIRAORSFf+vxzA1+4ucgAzRLJYwCgYIKoZIzj0EAwIwJzEM
-----END CERTIFICATE-----

$ rm -rf ~/lab/certs; mkdir -p ~/lab/certs; cd ~/lab/certs

$ openssl x509 -in /etc/ssl/lab/shop.test.crt -outform der -out shop.der; ls -l shop.der /etc/ssl/lab/shop.test.crt
-rw-r--r-- 1 root    root    700 Oct 31 23:13 /etc/ssl/lab/shop.test.crt
-rw-rw-r-- 1 learner learner 475 Oct 31 23:13 shop.der

$ file shop.der /etc/ssl/lab/shop.test.crt
shop.der:                   Certificate, Version=3
/etc/ssl/lab/shop.test.crt: PEM certificate
```

- **PEM** files are text, so they paste into a config or a mail, and one file can hold several certificates, one after the other, as `shop.test.chain.crt` does. The labels say what each is: `CERTIFICATE`, `PRIVATE KEY`, `CERTIFICATE REQUEST`, `X509 CRL`.
- **DER** files hold one, in binary. Java and Windows use them often, as `.der` or `.cer`; `openssl x509 -inform der` reads one.
- The file names mean nothing to the tools: `.crt`, `.pem` and `.cer` are all used for both.

DER is **ASN.1**, a nested structure of typed fields, which **`openssl asn1parse`** shows:

```console runnable
$ openssl asn1parse -inform der -in shop.der -i | head -16
    0:d=0  hl=4 l= 471 cons: SEQUENCE
    4:d=1  hl=4 l= 380 cons:  SEQUENCE
    8:d=2  hl=2 l=   3 cons:   cont [ 0 ]
   10:d=3  hl=2 l=   1 prim:    INTEGER           :02
   13:d=2  hl=2 l=  17 prim:   INTEGER           :E45215FFAFC73035FB8B9C800CD12C96
   32:d=2  hl=2 l=  10 cons:   SEQUENCE
   34:d=3  hl=2 l=   8 prim:    OBJECT            :ecdsa-with-SHA256
   44:d=2  hl=2 l=  39 cons:   SEQUENCE
   46:d=3  hl=2 l=  12 cons:    SET
   48:d=4  hl=2 l=  10 cons:     SEQUENCE
   50:d=5  hl=2 l=   3 prim:      OBJECT            :organizationName
   55:d=5  hl=2 l=   3 prim:      UTF8STRING        :Lab
   60:d=3  hl=2 l=  23 cons:    SET
   62:d=4  hl=2 l=  21 cons:     SEQUENCE
   64:d=5  hl=2 l=   3 prim:      OBJECT            :commonName
   69:d=5  hl=2 l=  14 prim:      UTF8STRING        :Lab Issuing CA
```

- The outer **`SEQUENCE`**, at depth `d=0`, holds three things: the signed part, the **`tbsCertificate`**, "to be signed", at depth 1; the signature's algorithm; and the signature.
- Inside the signed part: the version, `02`, in a tagged field, **`cont [ 0 ]`**; the serial; the algorithm; and the issuer, a `SEQUENCE` of `SET`s, one for each part of the name, each part an **`OBJECT`**, an OID, and a string. The validity, subject, key and extensions follow.
- **`hl`** is the header's length and **`l`** the content's; the numbers on the left are byte offsets.

The CA signs the DER of the `tbsCertificate`, byte for byte, which is why DER has exactly one encoding for each value.

## The chain

```figure certificate-chain
```

`shop.test`'s issuer is the issuing CA, and the issuing CA's is the root, which signed itself:

```console runnable
$ openssl x509 -in /srv/ca/issuing/ca.crt -noout -subject -issuer -dates -ext basicConstraints,keyUsage,subjectKeyIdentifier,authorityKeyIdentifier
subject=O=Lab, CN=Lab Issuing CA
issuer=O=Lab, CN=Lab Root CA
notBefore=Oct 31 23:13:54 2026 GMT
notAfter=Oct 30 23:13:54 2031 GMT
X509v3 Basic Constraints: critical
    CA:TRUE, pathlen:0
X509v3 Key Usage: critical
    Certificate Sign, CRL Sign
X509v3 Subject Key Identifier:
    17:0D:BA:B6:D8:89:5E:5A:26:72:7B:E4:88:60:56:E5:55:54:92:1C
X509v3 Authority Key Identifier:
    12:19:5E:FD:A3:08:F8:9A:AB:6B:F8:88:76:FF:32:52:16:A4:A0:E3

$ openssl x509 -in /srv/ca/root/ca.crt -noout -subject -issuer -dates -ext basicConstraints,subjectKeyIdentifier,authorityKeyIdentifier
subject=O=Lab, CN=Lab Root CA
issuer=O=Lab, CN=Lab Root CA
notBefore=Oct 31 23:13:54 2026 GMT
notAfter=Oct 28 23:13:54 2036 GMT
X509v3 Subject Key Identifier:
    12:19:5E:FD:A3:08:F8:9A:AB:6B:F8:88:76:FF:32:52:16:A4:A0:E3
X509v3 Authority Key Identifier:
    12:19:5E:FD:A3:08:F8:9A:AB:6B:F8:88:76:FF:32:52:16:A4:A0:E3
X509v3 Basic Constraints: critical
    CA:TRUE
```

- The leaf's **Authority Key Identifier** is the issuing CA's **Subject Key Identifier**, and the issuing CA's AKI is the root's SKI: a client builds the chain by these, and by issuer name to subject name, and then checks each signature with the next certificate's key.
- **`CA:TRUE, pathlen:0`**: the issuing CA may sign certificates, but no CA certificates; the chain below it ends at a leaf.
- The **root** has the same subject and issuer, and its AKI is its own SKI: it is **self-signed**. Its signature proves nothing; it is trusted because it is in the client's trust store, put there on purpose. *Trust stores* is about how.
- The root is valid for ten years, the issuing CA for five, the leaf for 90 days. The root's key stays offline, and signs a new issuing CA now and then; the issuing CA's key signs every day.

**`openssl verify`** builds and checks the chain. `-CAfile` names what it trusts, and **`-untrusted`** the intermediates it may use to get there; **`-show_chain`** prints what it built:

```console runnable
$ openssl verify -show_chain -CAfile /srv/ca/root/ca.crt -untrusted /srv/ca/issuing/ca.crt /etc/ssl/lab/shop.test.crt
/etc/ssl/lab/shop.test.crt: OK
Chain:
depth=0: CN=shop.test (untrusted)
depth=1: O=Lab, CN=Lab Issuing CA (untrusted)
depth=2: O=Lab, CN=Lab Root CA

$ openssl verify -CAfile /srv/ca/root/ca.crt /etc/ssl/lab/shop.test.crt
CN=shop.test
error 20 at 0 depth lookup: unable to get local issuer certificate
error /etc/ssl/lab/shop.test.crt: verification failed
```

- **`(untrusted)`**: the leaf and the intermediate are only what the server sent; the root is the one certificate trusted for itself.
- **`error 20`**: without the issuing CA, nothing links the leaf to the root. A server that sends its leaf alone gives its clients this error, as *Certificate errors* shows.

## What a server sends

A server sends its leaf and the intermediates, not the root: the client has its own copy, and one from the server would prove nothing. **`-showcerts`** prints each certificate it sent, in PEM; `sed` keeps those, and `openssl crl2pkcs7` with `pkcs7 -print_certs` lists a file of several:

```console runnable
$ sudo systemd-run --unit tls-demo openssl s_server -accept 443 -cert /etc/ssl/lab/shop.test.crt -key /etc/ssl/lab/shop.test.key -cert_chain /srv/ca/issuing/ca.crt -www
Running as unit: tls-demo.service; invocation ID: b06757a4580b485ea28048bc5d328396

$ sleep 1; openssl s_client -connect shop.test:443 -servername shop.test -showcerts </dev/null 2>/dev/null | sed -n '/-----BEGIN/,/-----END/p' > sent.pem; grep -c BEGIN sent.pem
2

$ openssl crl2pkcs7 -nocrl -certfile sent.pem | openssl pkcs7 -print_certs -noout
subject=CN=shop.test
issuer=O=Lab, CN=Lab Issuing CA

subject=O=Lab, CN=Lab Issuing CA
issuer=O=Lab, CN=Lab Root CA

$ openssl x509 -in sent.pem -noout -subject
subject=CN=shop.test
```

- **`crl2pkcs7 -nocrl -certfile`** packs the certificates into a PKCS#7 structure, and **`pkcs7 -print_certs`** lists them: two ways round the fact below.
- **`openssl x509`** reads the first certificate of a file and ignores the rest, so `sent.pem` looks like the leaf alone.

## A public root

The system's store, in `/usr/share/ca-certificates/mozilla`, holds the roots Mozilla trusts. Let's Encrypt's main root:

```console runnable
$ openssl x509 -in /usr/share/ca-certificates/mozilla/ISRG_Root_X1.crt -noout -subject -issuer -dates -ext basicConstraints,keyUsage
subject=C=US, O=Internet Security Research Group, CN=ISRG Root X1
issuer=C=US, O=Internet Security Research Group, CN=ISRG Root X1
notBefore=Jun  4 11:04:38 2015 GMT
notAfter=Jun  4 11:04:38 2035 GMT
X509v3 Key Usage: critical
    Certificate Sign, CRL Sign
X509v3 Basic Constraints: critical
    CA:TRUE
```

The same shape as the lab's root: self-signed, `CA:TRUE`, twenty years long. It signs intermediates, which sign the certificates sites use, and a site's server sends its leaf and its intermediate, as `shop.test` does. *ACME* gets a certificate the way Let's Encrypt issues one.

## Keys and fingerprints

A private key belongs to a certificate when its public half is the certificate's key. Compare the two public keys, hashed; `shop.test.key` is root's, mode 600:

```console runnable
$ openssl x509 -in /etc/ssl/lab/shop.test.crt -noout -pubkey | openssl sha256
SHA2-256(stdin)= d7dff31de5ff9c86e8e7ad0d6b9ff9af9e7c0c1fef27860382ae09702c4296d9

$ sudo openssl pkey -in /etc/ssl/lab/shop.test.key -pubout | openssl sha256
SHA2-256(stdin)= d7dff31de5ff9c86e8e7ad0d6b9ff9af9e7c0c1fef27860382ae09702c4296d9

$ sudo openssl pkey -in /etc/ssl/lab/blog.test.key -pubout | openssl sha256
SHA2-256(stdin)= e6770358e4a86dd1d0ea1c3f5c2ffd6bc0db7633a0d2565ae2b4c3d5a2b50b0d
```

The same hash: the key fits. `blog.test`'s does not. A server given a key that does not fit its certificate refuses to start, as *TLS on web servers* shows.

A **fingerprint** is a hash of the whole certificate, in DER: the short way to say which certificate, when reading it out or pinning it:

```console runnable
$ openssl x509 -in /etc/ssl/lab/shop.test.crt -noout -fingerprint -sha256
sha256 Fingerprint=6A:56:63:FB:7F:E9:6B:77:85:FB:A0:9D:2E:5E:46:77:E0:DD:08:A6:F6:28:6D:A0:CC:B1:C7:97:D3:F9:3A:76

$ openssl sha256 shop.der
SHA2-256(shop.der)= 6a5663fb7fe96b7785fba09d2e5e4677e0dd08a6f6286da0ccb1c797d3f93a76
```

The same hash, from the DER file: a fingerprint is nothing more.

## PKCS#12

A **PKCS#12** file, `.p12` or `.pfx`, holds a certificate, its key and its chain in one file, under a password: Windows, Java and browsers import and export them. `-export` makes one; the key is root's, so `sudo` reads it:

```console runnable
$ sudo openssl pkcs12 -export -in /etc/ssl/lab/shop.test.crt -inkey /etc/ssl/lab/shop.test.key -certfile /srv/ca/issuing/ca.crt -name shop.test -passout pass:lab-p12 -out shop.p12; sudo chown $USER shop.p12

$ openssl pkcs12 -in shop.p12 -passin pass:lab-p12 -info -noout
MAC: sha256, Iteration 2048
MAC length: 32, salt length: 8
PKCS7 Encrypted data: PBES2, PBKDF2, AES-256-CBC, Iteration 2048, PRF hmacWithSHA256
Certificate bag
Certificate bag
PKCS7 Data
Shrouded Keybag: PBES2, PBKDF2, AES-256-CBC, Iteration 2048, PRF hmacWithSHA256
```

- **`MAC`**: a check over the whole file, from the password.
- **`PKCS7 Encrypted data`**, holding two **`Certificate bag`**s, the leaf and the issuing CA, and a **`Shrouded Keybag`**, the key, each encrypted with AES-256 under a key from the password.
- OpenSSL 3 writes AES; files from older tools use RC2 or 3DES, which it reads only with **`-legacy`**.

Back to PEM, one part at a time: **`-clcerts`** the leaf, **`-cacerts`** the chain, **`-nocerts`** the key, and **`-noenc`** leaves the key unencrypted:

```console runnable
$ openssl pkcs12 -in shop.p12 -passin pass:lab-p12 -clcerts -nokeys | openssl x509 -noout -subject
subject=CN=shop.test

$ openssl pkcs12 -in shop.p12 -passin pass:lab-p12 -cacerts -nokeys | openssl x509 -noout -subject
subject=O=Lab, CN=Lab Issuing CA

$ openssl pkcs12 -in shop.p12 -passin pass:lab-p12 -nocerts -noenc | grep -E '^(Bag|-----| +friendly)'
Bag Attributes
    friendlyName: shop.test
-----BEGIN PRIVATE KEY-----
-----END PRIVATE KEY-----
```

**`friendlyName`** is the `-name` given at export, what a browser lists the certificate as. Without `-noenc`, the key comes out encrypted under a new password, asked for at the terminal.

## Cleaning up

```console runnable
$ sudo systemctl stop tls-demo; cd; rm -rf ~/lab/certs
```

```mistakes
- **Checking the CN for the name.** Clients match the name against the subjectAltName, and ignore the CN when a SAN is there; a certificate with the right CN and no SAN fails in every browser.
- **Reading a chain file with `openssl x509`.** It shows the first certificate and says nothing of the rest. `grep -c BEGIN`, or `crl2pkcs7 -nocrl -certfile` with `pkcs7 -print_certs`, shows them all.
- **Taking a self-signed certificate's good signature as trust.** Anyone can make one for any name. A root is trusted because it is in the store, not because it signed itself.
- **Matching an EC key with `-modulus`.** That option is for RSA. Compare the public keys, `x509 -pubkey` and `pkey -pubout`, which works for every kind of key.
- **Feeding DER to a tool that expects PEM.** `unable to load certificate`: add `-inform der`, or convert with `x509 -outform pem`.
- **Reading the dates in local time.** They are GMT; a certificate that "expires tonight" may already have.
- **Opening an old PKCS#12 file without `-legacy`.** OpenSSL 3 refuses RC2 and 3DES, with an `unsupported` error; `-legacy` reads it.
- **Sending the root in the chain.** Clients use their own copy, so it costs bytes and proves nothing; send the leaf and the intermediates.
```

```quiz
id: certificates-san
question: "A certificate's subject is `CN=shop.test`, and its subjectAltName holds only `DNS:www.shop.test`. Is it valid for `https://shop.test/`?"
options:
  - text: "No: clients check the SAN alone when there is one, and `shop.test` is not in it"
    correct: true
  - "Yes, as the CN names it"
  - "Yes, as `www.shop.test` covers its parent domain"
  - "Only in TLS 1.2"
explain: "The CN is ignored when a SAN is present, and a name in the SAN covers only itself; `*.shop.test` would cover `www.shop.test` but not `shop.test` either."
```

```quiz
id: certificates-wildcard
question: "Which names does `DNS:*.shop.test` cover?"
options:
  - text: "`www.shop.test` and `api.shop.test`, but not `shop.test` or `a.b.shop.test`"
    correct: true
  - "`shop.test` and every name under it"
  - "Every name under it, at any depth"
  - "Only `www.shop.test`"
explain: "A wildcard stands for exactly one label, the leftmost; the bare domain needs its own name in the SAN."
```

```quiz
id: certificates-basic-constraints
question: "What does `Basic Constraints: critical, CA:TRUE, pathlen:0` allow?"
options:
  - text: "The certificate's key may sign certificates, but none that are CAs themselves"
    correct: true
  - "The certificate may be used for any server name"
  - "It may sign other CA certificates, to any depth"
  - "Nothing: `pathlen:0` turns `CA:TRUE` off"
explain: "`CA:TRUE` makes it a CA; `pathlen:0` says no CA certificate may follow it in a chain, so what it signs are leaves."
```

```quiz
id: certificates-aki
question: "How does a client find which certificate issued a leaf?"
options:
  - text: "By the leaf's issuer name and its Authority Key Identifier, which match the issuer's subject and Subject Key Identifier"
    correct: true
  - "By the leaf's serial number"
  - "By the leaf's fingerprint, which names its issuer"
  - "By the order of files in the trust store"
explain: "The issuer's name and key identifier point to the next certificate up; its key then checks the leaf's signature."
```

```quiz
id: certificates-untrusted
question: "`openssl verify -CAfile root.crt leaf.crt` says `error 20 ... unable to get local issuer certificate`, and with `-untrusted issuing.crt` it says `OK`. What does that show?"
options:
  - text: "The leaf was signed by the issuing CA, which the root signed; without the intermediate, nothing linked the leaf to the root"
    correct: true
  - "The leaf has expired"
  - "The root does not trust the leaf's name"
  - "The leaf is self-signed"
explain: "The chain needs every link. `-untrusted` supplies intermediates to build it, as a server's chain does; only the root is trusted for itself."
```

```quiz
id: certificates-x509-first
question: "`openssl x509 -in chain.crt -noout -subject` prints `subject=CN=shop.test`. What does the file hold?"
options:
  - text: "At least that certificate; `x509` reads only the first, so there may be more after it"
    correct: true
  - "Only the leaf, as `x509` would print every subject"
  - "Only the root"
  - "A private key and a certificate"
explain: "`x509` stops after the first certificate. `grep -c BEGIN`, or `pkcs7 -print_certs`, counts and lists them all."
```

```quiz
id: certificates-key-match
question: "How do you check that `server.key` belongs to `server.crt`?"
options:
  - text: "Compare `openssl x509 -in server.crt -noout -pubkey | openssl sha256` with `openssl pkey -in server.key -pubout | openssl sha256`"
    correct: true
  - "Compare their fingerprints"
  - "Check that both files have the same name and date"
  - "`openssl verify -CAfile server.key server.crt`"
explain: "The certificate holds the public key; a private key fits when its public half is the same. A fingerprint is of the whole certificate, which a key has none of."
```

```quiz
id: certificates-pkcs12
question: "What does a PKCS#12 file usually hold?"
options:
  - text: "A certificate, its private key and its chain, under a password"
    correct: true
  - "A certificate alone, in binary"
  - "A list of revoked certificates"
  - "The trust store's roots"
explain: "PKCS#12 bundles the parts a server or a person needs; `-clcerts`, `-cacerts` and `-nocerts` take them out again."
```

```task
id: certificates-which-key
title: Which key fits
goal: |
  In the lab machine, `tls-lab` has run. `~/lab/keys` holds three private keys, `a.key`, `b.key` and `c.key`, and one of them belongs to the certificate `/etc/ssl/lab/blog.test.crt`. Write that key's file name, for example `a.key`, to `~/lab/blog-key.txt`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; rm -rf /home/learner/lab/keys; mkdir -p /home/learner/lab/keys; cd /home/learner/lab/keys; openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out a.key; cp /etc/ssl/lab/blog.test.key b.key; openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out c.key; chown -R learner:learner /home/learner/lab/keys; chmod 600 a.key b.key c.key; rm -f /home/learner/lab/blog-key.txt'
hints:
  - 'A key fits a certificate when its public half is the certificate''s public key.'
  - '`openssl x509 -in /etc/ssl/lab/blog.test.crt -noout -pubkey | openssl sha256` hashes the certificate''s; `openssl pkey -in KEY -pubout | openssl sha256` a key''s.'
  - '`for k in ~/lab/keys/*.key; do echo "$k"; openssl pkey -in "$k" -pubout | openssl sha256; done`, and `echo b.key > ~/lab/blog-key.txt` with the one that matches.'
checks:
  - name: ~/lab/blog-key.txt names the key that fits blog.test's certificate
    run: |
      lab run 'cat /home/learner/lab/blog-key.txt'
    expect: b.key
solution: |
  lab run 'c=$(openssl x509 -in /etc/ssl/lab/blog.test.crt -noout -pubkey | openssl sha256); for k in a b c; do if [ "$(openssl pkey -in /home/learner/lab/keys/$k.key -pubout | openssl sha256)" = "$c" ]; then echo $k.key > /home/learner/lab/blog-key.txt; fi; done'
```

```task
id: certificates-unpack-p12
title: Unpack a PKCS#12 file
goal: |
  In the lab machine, `~/lab/office.p12` holds a certificate for `office.test`, its private key, and the CA that issued it, under the password `office-p12`. Write them out in PEM: the certificate alone to `~/lab/office.crt`, the key, unencrypted, to `~/lab/office.key`, and the CA's certificate to `~/lab/office-ca.crt`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab issue office.test; openssl pkcs12 -export -in /etc/ssl/lab/office.test.crt -inkey /etc/ssl/lab/office.test.key -certfile /srv/ca/issuing/ca.crt -name office.test -passout pass:office-p12 -out /home/learner/lab/office.p12; chown learner:learner /home/learner/lab/office.p12; rm -f /home/learner/lab/office.crt /home/learner/lab/office.key /home/learner/lab/office-ca.crt'
hints:
  - '`openssl pkcs12 -in ~/lab/office.p12 -passin pass:office-p12 -info -noout` shows what it holds.'
  - '`-clcerts -nokeys` writes the certificate alone, `-cacerts -nokeys` the CA''s, and `-nocerts -noenc` the key, unencrypted; `-out` names the file.'
  - '`openssl x509 -in ~/lab/office.crt -noout -subject` should say `CN=office.test`.'
checks:
  - name: office.crt is office.test's certificate
    run: |
      lab run 'openssl x509 -in /home/learner/lab/office.crt -noout -subject'
    expect: subject=CN=office.test
  - name: office.key is unencrypted and fits office.crt
    run: |
      lab run 'a=$(openssl x509 -in /home/learner/lab/office.crt -noout -pubkey 2>/dev/null); b=$(openssl pkey -in /home/learner/lab/office.key -passin pass: -pubout 2>/dev/null); [ -n "$a" ] && [ "$a" = "$b" ] && echo fits'
    expect: fits
  - name: office-ca.crt is the issuing CA's certificate
    run: |
      lab run 'openssl x509 -in /home/learner/lab/office-ca.crt -noout -subject'
    expect: subject=O=Lab, CN=Lab Issuing CA
solution: |
  lab run 'cd /home/learner/lab; openssl pkcs12 -in office.p12 -passin pass:office-p12 -clcerts -nokeys -out office.crt; openssl pkcs12 -in office.p12 -passin pass:office-p12 -nocerts -noenc -out office.key; openssl pkcs12 -in office.p12 -passin pass:office-p12 -cacerts -nokeys -out office-ca.crt'
```

```task
id: certificates-pick-one
title: The one that works
goal: |
  In the lab machine, `~/lab/api` holds four certificates, `a.crt` to `d.crt`, all meant for `api.shop.test`. Only one of them would work: it names `api.shop.test`, is valid today, and chains to the lab's root, `/srv/ca/root/ca.crt`, through the issuing CA, `/srv/ca/issuing/ca.crt`. Write its file name, for example `a.crt`, to `~/lab/api.txt`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; rm -rf /home/learner/lab/api; mkdir -p /home/learner/lab/api; START=20250101000000Z END=20250401000000Z /usr/local/lib/lab/tls-lab issue api.shop.test; cp /etc/ssl/lab/api.shop.test.crt /home/learner/lab/api/a.crt; /usr/local/lib/lab/tls-lab issue api.blog.test; cp /etc/ssl/lab/api.blog.test.crt /home/learner/lab/api/b.crt; openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc -keyout /dev/null -out /home/learner/lab/api/c.crt -days 30 -subj /CN=api.shop.test -addext subjectAltName=DNS:api.shop.test 2>/dev/null; /usr/local/lib/lab/tls-lab issue api.shop.test; cp /etc/ssl/lab/api.shop.test.crt /home/learner/lab/api/d.crt; chown -R learner:learner /home/learner/lab/api; rm -f /home/learner/lab/api.txt'
hints:
  - '`openssl x509 -in FILE -noout -subject -issuer -dates -ext subjectAltName` shows the names, the issuer and the dates.'
  - '`-checkhost api.shop.test` and `-checkend 0` check the name and the date; `openssl verify -CAfile /srv/ca/root/ca.crt -untrusted /srv/ca/issuing/ca.crt FILE` checks the chain, and the date too.'
  - '`for c in ~/lab/api/*.crt; do echo "$c"; openssl verify -CAfile /srv/ca/root/ca.crt -untrusted /srv/ca/issuing/ca.crt "$c"; openssl x509 -in "$c" -noout -checkhost api.shop.test; done`'
checks:
  - name: ~/lab/api.txt names the one certificate that works
    run: |
      lab run 'cat /home/learner/lab/api.txt'
    expect: d.crt
solution: |
  lab run 'cd /home/learner/lab/api; for c in a b c d; do if openssl verify -CAfile /srv/ca/root/ca.crt -untrusted /srv/ca/issuing/ca.crt $c.crt >/dev/null 2>&1 && openssl x509 -in $c.crt -noout -checkhost api.shop.test | grep -q "does match"; then echo $c.crt > /home/learner/lab/api.txt; fi; done'
```
