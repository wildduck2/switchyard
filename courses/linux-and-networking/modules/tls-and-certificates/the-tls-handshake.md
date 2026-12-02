---
id: the-tls-handshake
title: "The TLS handshake"
summary: "What happens before the first byte of HTTPS: a test server made with `openssl s_server`, and `openssl s_client` reading what it agrees on, the version, the cipher suite, the key exchange and the certificates; the messages of a TLS 1.3 handshake with `-msg` and `-trace`, and how TLS 1.2's differ; the cipher suites' names, the versions a modern OpenSSL refuses, and a server that will not agree; a capture of the handshake in `tcpdump`, read by `tshark` without the keys and then with the keys curl wrote to `SSLKEYLOGFILE`; and a session resumed with a ticket, which skips the certificate."
minutes: 50
objectives:
  - Connect to a TLS server with `openssl s_client`, and read the protocol version, cipher suite, key-exchange group, certificate chain and verification result it prints
  - Name the messages of a TLS 1.3 handshake, say which are encrypted, and how TLS 1.2's differ
  - Read a cipher suite's name, and test which versions and suites a server accepts with `-tls1_2`, `-tls1_3`, `-cipher` and `-ciphersuites`
  - Capture a handshake with `tcpdump`, and decrypt it in `tshark` with the keys from `SSLKEYLOGFILE`
  - Save a session with `-sess_out`, and resume it with `-sess_in`
sources:
  - title: "RFC 8446: The Transport Layer Security (TLS) Protocol Version 1.3"
    url: https://www.rfc-editor.org/rfc/rfc8446
  - title: "openssl-s_client(1ssl)"
    url: https://docs.openssl.org/3.5/man1/openssl-s_client/
  - title: "openssl-s_server(1ssl)"
    url: https://docs.openssl.org/3.5/man1/openssl-s_server/
  - title: "openssl-ciphers(1ssl)"
    url: https://docs.openssl.org/3.5/man1/openssl-ciphers/
  - title: "Wireshark Wiki: TLS"
    url: https://wiki.wireshark.org/TLS
  - title: "Everything curl: SSLKEYLOGFILE"
    url: https://everything.curl.dev/usingcurl/tls/sslkeylogfile.html
resources:
  - title: "The Illustrated TLS 1.3 Connection"
    url: https://tls13.xargs.org/
    kind: article
    note: "Every byte of one TLS 1.3 connection, record by record, with what each field means and how the keys are worked out."
  - title: "RFC 5246: The Transport Layer Security (TLS) Protocol Version 1.2"
    url: https://www.rfc-editor.org/rfc/rfc5246
    kind: spec
    note: "TLS 1.2, which servers still speak beside 1.3; its section 7.3 has the two-round-trip handshake."
  - title: "Mozilla: Server Side TLS"
    url: https://wiki.mozilla.org/Security/Server_Side_TLS
    kind: guide
    note: "Which versions and suites a server should offer, in three profiles, and why; *TLS on web servers* uses it."
  - title: "IETF draft: Post-quantum hybrid ECDHE-MLKEM Key Agreement for TLSv1.3"
    url: https://datatracker.ietf.org/doc/draft-ietf-tls-ecdhe-mlkem/
    kind: reference
    note: "X25519MLKEM768, the group OpenSSL 3.5 offers first: X25519 and ML-KEM-768 together."
  - title: "IETF draft: The SSLKEYLOGFILE Format for TLS"
    url: https://datatracker.ietf.org/doc/draft-ietf-tls-keylogfile/
    kind: reference
    note: "The lines curl and browsers write to `SSLKEYLOGFILE`, and what each secret opens."
---

## TLS in the lab machine

**TLS**, Transport Layer Security, puts a private, checked channel under a protocol that has none: HTTP becomes HTTPS, and IMAP, SMTP, LDAP and DNS have TLS forms too. It does three things. It **encrypts**, so a capture shows nothing of the request; it **authenticates** the server, with a certificate that a CA the client trusts has signed; and it **protects the data's integrity**, so a changed byte breaks the connection. Its first version was SSL, by Netscape, in 1995; TLS 1.0 followed in 1999, 1.2 in 2008, and 1.3 in 2018. SSL and TLS 1.0 and 1.1 are retired, and the name SSL lives on in `mod_ssl`, `ssl_certificate` and `/etc/ssl`.

This module's machine has a small PKI already made, by `tls-lab`: a root CA, an issuing CA under it, and certificates for `shop.test` and `blog.test`. *Certificates* and *A certificate authority* take them apart; this lesson uses them. `web-lab` makes the LAN, with the lab machine at 192.168.10.1 on `lan0` and `pc1` on it:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ sudo /usr/local/lib/lab/tls-lab

$ ls /etc/ssl/lab; grep shop.test /etc/hosts
blog.test.chain.crt  blog.test.crt  blog.test.key  shop.test.chain.crt  shop.test.crt  shop.test.key
192.168.10.1 shop.test www.shop.test blog.test acme.test

$ openssl version
OpenSSL 3.5.5 27 Jan 2026 (Library: OpenSSL 3.5.5 27 Jan 2026)
```

- **`shop.test.crt`** is the certificate, **`shop.test.key`** its private key, and **`shop.test.chain.crt`** the certificate with the issuing CA's after it, what a server sends. The root CA's certificate is `/srv/ca/root/ca.crt`: the machine does not trust it yet, so each command here names it.
- **OpenSSL** is the library that Apache, nginx, curl, Python and most of the system speak TLS with, and **`openssl`** its command, whose `s_client` and `s_server` are a TLS client and server for tests.

## A server to talk to

**`openssl s_server`** listens and answers TLS on a port. With `-www`, it answers each `GET` with a page about the connection. As a transient unit from `systemd-run`, it runs in the background, and stops with `systemctl stop`:

```console runnable
$ sudo systemd-run --unit tls-demo openssl s_server -accept 443 -cert /etc/ssl/lab/shop.test.crt -key /etc/ssl/lab/shop.test.key -cert_chain /srv/ca/issuing/ca.crt -www
Running as unit: tls-demo.service; invocation ID: 373950d57eef475e87c0362b99f59c84

$ sleep 1; ss -Hltn 'sport = :443'
LISTEN 0      4096   *:443 *:*
```

- **`-cert`** and **`-key`**: the certificate and its private key. `-cert` reads only the first certificate of its file, so the issuing CA's goes in **`-cert_chain`**: without it, a client gets the leaf alone and cannot reach the root.
- **`-www`** answers with a status page; **`-WWW`** would serve files from the current directory instead.
- **`sleep 1`**: `systemd-run` returns once the program has started, and the server needs a few milliseconds more to load its key and listen; a client that comes at once is refused. **`*:443`**: it listens on every address, IPv4 and IPv6.

## s_client

**`openssl s_client -connect HOST:PORT`** connects, does the handshake, prints what it learned, and then passes the terminal to the connection. `</dev/null` closes it at once. **`-servername`** sends the name the client wants, in **SNI**, Server Name Indication, which a server holding several sites picks the certificate by; and **`-CAfile`** names the root to check the certificate against. **`-brief`** prints the short form:

```console runnable
$ openssl s_client -connect shop.test:443 -servername shop.test -CAfile /srv/ca/root/ca.crt -brief </dev/null
Connecting to 192.168.10.1
CONNECTION ESTABLISHED
Protocol version: TLSv1.3
Ciphersuite: TLS_AES_256_GCM_SHA384
Peer certificate: CN=shop.test
Hash used: SHA256
Signature type: ecdsa_secp256r1_sha256
Verification: OK
Negotiated TLS1.3 group: X25519MLKEM768
DONE
```

- **`Protocol version`**: TLS 1.3, the newest both ends speak.
- **`Ciphersuite`**: the cipher that encrypts the data, AES-256 in GCM mode, with SHA-384 for the keys' derivation.
- **`Peer certificate`**: the server's certificate's subject. **`Hash used`** and **`Signature type`**: how the server signed the handshake with its key, ECDSA on the P-256 curve.
- **`Verification: OK`**: the chain reached the root in `-CAfile`, the dates are good, and nothing failed. Without `-CAfile`, the next lesson but one shows, it says why it failed, and connects all the same.
- **`Negotiated TLS1.3 group`**: the key exchange, **X25519MLKEM768**, a hybrid of X25519 and ML-KEM-768, a post-quantum algorithm: both have to be broken to read the connection. OpenSSL 3.5 offers it first.

Without `-brief`, it prints the whole chain the server sent, each certificate's check as it goes, and the session. The certificate itself, in PEM, is cut out here with `sed`:

```console runnable
$ openssl s_client -connect shop.test:443 -servername shop.test -CAfile /srv/ca/root/ca.crt </dev/null 2>&1 | sed '/-----BEGIN/,/-----END/d'
Connecting to 192.168.10.1
depth=2 O=Lab, CN=Lab Root CA
verify return:1
depth=1 O=Lab, CN=Lab Issuing CA
verify return:1
depth=0 CN=shop.test
verify return:1
CONNECTED(00000003)
---
Certificate chain
 0 s:CN=shop.test
   i:O=Lab, CN=Lab Issuing CA
   a:PKEY: EC, (prime256v1); sigalg: ecdsa-with-SHA256
   v:NotBefore: Oct 31 23:06:20 2026 GMT; NotAfter: Jan 29 23:06:20 2027 GMT
 1 s:O=Lab, CN=Lab Issuing CA
   i:O=Lab, CN=Lab Root CA
   a:PKEY: EC, (prime256v1); sigalg: ecdsa-with-SHA256
   v:NotBefore: Oct 31 23:06:20 2026 GMT; NotAfter: Oct 30 23:06:20 2031 GMT
---
Server certificate
subject=CN=shop.test
issuer=O=Lab, CN=Lab Issuing CA
---
No client certificate CA names sent
Peer signing digest: SHA256
Peer signature type: ecdsa_secp256r1_sha256
Negotiated TLS1.3 group: X25519MLKEM768
---
SSL handshake has read 2372 bytes and written 1631 bytes
Verification: OK
---
New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
Protocol: TLSv1.3
Server public key is 256 bit
This TLS version forbids renegotiation.
Compression: NONE
Expansion: NONE
No ALPN negotiated
Early data was not sent
Verify return code: 0 (ok)
---
DONE
```

- **`depth=2` to `depth=0`**: the check, from the root down. `verify return:1` is a good step; a bad one prints `verify error:num=` and its reason.
- **`Certificate chain`**: what the server sent, `0` the leaf and `1` the issuing CA. **`s:`** is the subject, **`i:`** the issuer, **`a:`** the key and signature algorithms, **`v:`** the validity. Each `i:` is the next `s:`; the root, `depth=2`, came from `-CAfile`, not from the server.
- **`No client certificate CA names sent`**: the server did not ask for a client certificate, which *Mutual TLS* does.
- **`SSL handshake has read 2372 bytes and written 1631 bytes`**: the ML-KEM key share makes the ClientHello large, about 1.2 kB of it.
- **`New`**: a full handshake; a resumed one says `Reused`. **`No ALPN negotiated`**: `s_client` offered no application protocol; curl offers `h2` and `http/1.1`.
- **`Verify return code: 0 (ok)`**: the same result as `Verification`, as a number.

## The messages

**`-msg`** prints each message as it is sent, `>>>`, or received, `<<<`. A request on stdin, with **`-quiet`**, keeps the connection open until the server has answered and closed, so the messages after the handshake come too. `grep -v` drops two kinds of line: **`RecordHeader`**, the five bytes before each record, and **`InnerContent`**, the byte inside each encrypted TLS 1.3 record that says what it really holds:

```console runnable
$ printf 'GET / HTTP/1.0\r\n\r\n' | openssl s_client -connect shop.test:443 -servername shop.test -CAfile /srv/ca/root/ca.crt -msg -quiet 2>&1 | grep -E '^(<<<|>>>)' | grep -v -E 'RecordHeader|InnerContent'
>>> TLS 1.3, Handshake [length 060a], ClientHello
<<< TLS 1.3, Handshake [length 04ba], ServerHello
<<< TLS 1.3, ChangeCipherSpec [length 0001]
<<< TLS 1.3, Handshake [length 0006], EncryptedExtensions
<<< TLS 1.3, Handshake [length 039f], Certificate
<<< TLS 1.3, Handshake [length 004e], CertificateVerify
<<< TLS 1.3, Handshake [length 0034], Finished
>>> TLS 1.3, ChangeCipherSpec [length 0001]
>>> TLS 1.3, Handshake [length 0034], Finished
<<< TLS 1.3, Handshake [length 00e9], NewSessionTicket
<<< TLS 1.3, Handshake [length 00e9], NewSessionTicket
<<< TLS 1.3, Alert [length 0002], warning close_notify
>>> TLS 1.3, Alert [length 0002], warning close_notify
```

```figure tls13-handshake
```

1. **ClientHello**, in the clear: the versions the client speaks, its cipher suites, the name it wants, and a **key share**, its half of a key exchange in the group it guesses the server will pick. The `TLS 1.3` at the start of each line is the version the connection uses, not a field of the message: the ClientHello lists its versions in an extension, `supported_versions`, below, and its old version field still says 1.2, for servers that know no better.
2. **ServerHello**, in the clear: the version, the suite, and the server's half of the key exchange. Both ends now have the same secret, and derive the keys from it.
3. **EncryptedExtensions**, **Certificate**, **CertificateVerify** and **Finished**, all encrypted: the server's other answers, its chain, a signature over the handshake with its private key, which proves it holds the key the certificate names, and a MAC over everything so far.
4. The client's **Finished**, and the request can follow at once: one round trip.
5. **NewSessionTicket**, twice, after the handshake: tickets to resume with, below.

The **ChangeCipherSpec** records mean nothing in TLS 1.3: they are sent so that middleboxes that know TLS 1.2 let the connection through. **`close_notify`**, from each side: the server closes after its answer, as HTTP/1.0 asks, and the client closes in turn. A connection that ends without it may have been cut short.

**`-trace`** decodes each message's fields. The ClientHello's suites, name, versions and key shares, and then what the ServerHello chose:

```console runnable
$ openssl s_client -connect shop.test:443 -servername shop.test -CAfile /srv/ca/root/ca.crt -trace </dev/null 2>&1 | grep -E 'cipher_suite|key_share|NamedGroup|server_name|supported_versions'
      cipher_suites (len=60)
        extension_type=server_name(0), length=14
        extension_type=supported_versions(43), length=5
        extension_type=key_share(51), length=1258
            NamedGroup: X25519MLKEM768 (4588)
            NamedGroup: ecdh_x25519 (29)
      cipher_suite {0x13, 0x02} TLS_AES_256_GCM_SHA384
        extension_type=supported_versions(43), length=2
        extension_type=key_share(51), length=1124
            NamedGroup: X25519MLKEM768 (4588)
```

- **`cipher_suites (len=60)`**: 60 bytes, 30 suites of two bytes each, TLS 1.3's and TLS 1.2's. The ServerHello's **`cipher_suite {0x13, 0x02}`** is the one it chose.
- **`server_name`**: SNI. **`supported_versions`**, 5 bytes: a length and two versions, 1.3 and 1.2; the ServerHello's, 2 bytes, holds the one chosen.
- **`key_share`**: the client sent two shares, X25519MLKEM768, 1258 bytes with its header, and plain X25519, so a server without ML-KEM can still answer in one round trip. The server's share, 1124 bytes, is in the group it chose.

A server that supports neither of the shares sent, but another group from the client's `supported_groups` list, answers with a **HelloRetryRequest**, and the handshake takes two round trips.

## TLS 1.2

**`-tls1_2`** allows TLS 1.2 alone:

```console runnable
$ openssl s_client -connect shop.test:443 -servername shop.test -CAfile /srv/ca/root/ca.crt -tls1_2 -msg </dev/null 2>&1 | grep -E '^(<<<|>>>)' | grep -v RecordHeader
>>> TLS 1.2, Handshake [length 00cc], ClientHello
<<< TLS 1.2, Handshake [length 0041], ServerHello
<<< TLS 1.2, Handshake [length 039a], Certificate
<<< TLS 1.2, Handshake [length 0074], ServerKeyExchange
<<< TLS 1.2, Handshake [length 0004], ServerHelloDone
>>> TLS 1.2, Handshake [length 0025], ClientKeyExchange
>>> TLS 1.2, ChangeCipherSpec [length 0001]
>>> TLS 1.2, Handshake [length 0010], Finished
<<< TLS 1.2, Handshake [length 00ba], NewSessionTicket
<<< TLS 1.2, Handshake [length 0010], Finished
>>> TLS 1.2, Alert [length 0002], warning close_notify

$ openssl s_client -connect shop.test:443 -servername shop.test -CAfile /srv/ca/root/ca.crt -tls1_2 -brief </dev/null 2>&1 | grep -E 'Protocol|Ciphersuite|Temp'
Protocol version: TLSv1.2
Ciphersuite: ECDHE-ECDSA-AES256-GCM-SHA384
Peer Temp Key: X25519, 253 bits
```

- The **Certificate** travels in the clear, so a capture shows which site a client visits, and its whole chain.
- The key exchange takes its own messages, **ServerKeyExchange** and **ClientKeyExchange**, after the server has chosen; the client's share is not in its hello. The client can send data only after the server's **Finished**: two round trips.
- **ChangeCipherSpec** is a real message in TLS 1.2: from here on, this side encrypts. `-msg` lists the client's; the server's, before its Finished, shows only as a `RecordHeader` line, which `grep -v` dropped, and a capture has both. The server's **NewSessionTicket** comes before it, in the clear.
- **`Peer Temp Key: X25519`**: the key exchange; TLS 1.2 has no ML-KEM.

TLS 1.2 is still safe with the right suites, and most servers speak both. TLS 1.3 also dropped what was weak in 1.2: RSA key transport, which had no forward secrecy, CBC ciphers, compression and renegotiation.

## Cipher suites

TLS 1.2's suite names hold four parts:

```console runnable
$ openssl ciphers -s -tls1_2 -v 'ECDHE+AESGCM:ECDHE+CHACHA20'
ECDHE-ECDSA-AES256-GCM-SHA384  TLSv1.2 Kx=ECDH     Au=ECDSA Enc=AESGCM(256)            Mac=AEAD
ECDHE-RSA-AES256-GCM-SHA384    TLSv1.2 Kx=ECDH     Au=RSA   Enc=AESGCM(256)            Mac=AEAD
ECDHE-ECDSA-AES128-GCM-SHA256  TLSv1.2 Kx=ECDH     Au=ECDSA Enc=AESGCM(128)            Mac=AEAD
ECDHE-RSA-AES128-GCM-SHA256    TLSv1.2 Kx=ECDH     Au=RSA   Enc=AESGCM(128)            Mac=AEAD
ECDHE-ECDSA-CHACHA20-POLY1305  TLSv1.2 Kx=ECDH     Au=ECDSA Enc=CHACHA20/POLY1305(256) Mac=AEAD
ECDHE-RSA-CHACHA20-POLY1305    TLSv1.2 Kx=ECDH     Au=RSA   Enc=CHACHA20/POLY1305(256) Mac=AEAD
```

- **`Kx`**, the key exchange: **ECDHE**, ephemeral elliptic-curve Diffie-Hellman, a new key pair each connection, as *Public-key cryptography* in [[cryptography]] showed, so a stolen server key cannot open old captures. That is **forward secrecy**. A suite without it, `AES256-GCM-SHA384`, sends the secret encrypted to the server's RSA key.
- **`Au`**, the authentication: the kind of key in the server's certificate, **ECDSA** or **RSA**. A server with one EC certificate can use only the `ECDSA` suites.
- **`Enc`**: the cipher, **AES-GCM** or **ChaCha20-Poly1305**, both **AEAD**, which encrypt and check integrity in one step, so `Mac=AEAD`. The old ones, `AES256-SHA` with **CBC**, carry a separate MAC and a history of attacks.
- The last part, **`SHA384`**, is the hash for the key derivation.

TLS 1.3's five suites name only the cipher and the hash, `TLS_AES_256_GCM_SHA384`, as the key exchange is always ephemeral and the authentication comes from the certificate. OpenSSL sets them with a separate option, **`-ciphersuites`**, and the TLS 1.2 list with **`-cipher`**. The `-www` page lists what both ends had in common:

```console runnable
$ curl -s --cacert /srv/ca/root/ca.crt https://shop.test/ | sed 's/<[^>]*>//g' | grep -A3 'Ciphers common'
Ciphers common between both SSL end points:
TLS_AES_256_GCM_SHA384     TLS_CHACHA20_POLY1305_SHA256 TLS_AES_128_GCM_SHA256
ECDHE-ECDSA-AES256-GCM-SHA384 ECDHE-RSA-AES256-GCM-SHA384 DHE-RSA-AES256-GCM-SHA384
ECDHE-ECDSA-CHACHA20-POLY1305 ECDHE-RSA-CHACHA20-POLY1305 DHE-RSA-CHACHA20-POLY1305
```

**The server picks**: from the client's list, by its own order or the client's, of the suites it has. Asking for one it does not have ends the handshake. Two of TLS 1.3's suites, with CCM, are off by default:

```console runnable
$ openssl s_client -connect shop.test:443 -servername shop.test -CAfile /srv/ca/root/ca.crt -ciphersuites TLS_AES_128_CCM_SHA256 -brief </dev/null 2>&1 | grep -o 'ssl/tls alert.*number 40'
ssl/tls alert handshake failure:../ssl/record/rec_layer_s3.c:918:SSL alert number 40

$ openssl s_client -connect shop.test:443 -servername shop.test -CAfile /srv/ca/root/ca.crt -tls1_3 -ciphersuites TLS_CHACHA20_POLY1305_SHA256 -brief </dev/null 2>&1 | grep -E 'Protocol|Ciphersuite'
Protocol version: TLSv1.3
Ciphersuite: TLS_CHACHA20_POLY1305_SHA256
```

**Alert 40**, `handshake_failure`, is the server's no: nothing in common. Older versions are refused before a byte is sent:

```console runnable
$ openssl s_client -connect shop.test:443 -tls1_1 -brief </dev/null 2>&1 | grep -o 'no protocols available'
no protocols available
```

OpenSSL 3's default **security level**, 2, rules out TLS 1.0 and 1.1, keys under 2048 bits of RSA, and SHA-1 signatures, in the client and the server alike.

## The handshake in a capture

`tcpdump` records the packets; `tshark`, Wireshark's command-line form, decodes them, as *Reading captures* in [[network-troubleshooting]] showed. A capture on `lan0` as `pc1` fetches the page, with **`SSLKEYLOGFILE`** set: curl, like browsers, then appends the secrets of each connection to that file.

```console runnable
$ sudo systemd-run --unit cap tcpdump --immediate-mode -i lan0 -U -w /tmp/shop.pcap port 443
Running as unit: cap.service; invocation ID: 0d172e9b038e455fb08a10452604d758

$ sleep 1; sudo ip netns exec pc1 env SSLKEYLOGFILE=/tmp/keys.log curl -s -o /dev/null --cacert /srv/ca/root/ca.crt https://shop.test/page

$ sudo systemctl stop cap; cut -c1-50 /tmp/keys.log
SERVER_HANDSHAKE_TRAFFIC_SECRET 573a79077644d2ffed
EXPORTER_SECRET 573a79077644d2ffede3929c6b06446893
SERVER_TRAFFIC_SECRET_0 573a79077644d2ffede3929c6b
CLIENT_HANDSHAKE_TRAFFIC_SECRET 573a79077644d2ffed
CLIENT_TRAFFIC_SECRET_0 573a79077644d2ffede3929c6b
```

- **`--immediate-mode`** hands each packet to `tcpdump` as it arrives; without it, the kernel passes them on in batches, and a capture stopped at once loses the last batch. **`-U`** writes each packet to the file as it comes. **`sleep 1`** gives `tcpdump` time to start.
- **`ip netns exec pc1`** runs curl in `pc1`, so its packets cross `lan0`; **`env SSLKEYLOGFILE=/tmp/keys.log`** sets the variable for curl alone.
- **`cut -c1-50`** shows the first 50 characters of each line: a secret's name, then the ClientHello's random, which ties it to its connection, and then the secret, cut off here. The handshake's keys and the data's, one each way, and **`EXPORTER_SECRET`**, which protocols on top of TLS can derive keys from.

`/tmp/keys.log` is root's, as curl ran under `sudo`, and `/tmp/shop.pcap` belongs to the user `tcpdump`: `tcpdump` gives up root once it has opened the interface, before it opens the file. Without the keys, `tshark` reads what was sent in the clear:

```console runnable
$ tshark -r /tmp/shop.pcap -Y tls 2>/dev/null
    4   0.003717 192.168.10.11 → 192.168.10.1 TLSv1.2 1635 Client Hello (SNI=shop.test)
    6   0.004277 192.168.10.1 → 192.168.10.11 TLSv1.3 2439 Server Hello, Change Cipher Spec, Application Data, Application Data, Application Data, Application Data
    8   0.005001 192.168.10.11 → 192.168.10.1 TLSv1.3 146 Change Cipher Spec, Application Data
    9   0.005116 192.168.10.1 → 192.168.10.11 TLSv1.3 321 Application Data
   10   0.005125 192.168.10.11 → 192.168.10.1 TLSv1.3 165 Application Data
   11   0.005158 192.168.10.1 → 192.168.10.11 TLSv1.3 321 Application Data
   13   0.005269 192.168.10.1 → 192.168.10.11 TLSv1.3 5552 Application Data
   15   0.005307 192.168.10.1 → 192.168.10.11 TLSv1.3 90 Application Data
   16   0.005371 192.168.10.11 → 192.168.10.1 TLSv1.3 90 Application Data
```

The ClientHello and ServerHello, and the name, `SNI=shop.test`, which every observer of the network reads. Everything after is **Application Data**: frame 6's four records are EncryptedExtensions, Certificate, CertificateVerify and Finished, and the request and the page look the same. The numbers skip the packets that hold no TLS, the TCP handshake and the bare ACKs, as `-Y tls` keeps only those that do. With **`-o tls.keylog_file:`**:

```console runnable
$ tshark -r /tmp/shop.pcap -o tls.keylog_file:/tmp/keys.log -Y 'tls or http' 2>/dev/null
    4   0.003717 192.168.10.11 → 192.168.10.1 TLSv1.2 1635 Client Hello (SNI=shop.test)
    6   0.004277 192.168.10.1 → 192.168.10.11 TLSv1.3 2439 Server Hello, Change Cipher Spec, Encrypted Extensions, Certificate, Certificate Verify, Finished
    8   0.005001 192.168.10.11 → 192.168.10.1 TLSv1.3 146 Change Cipher Spec, Finished
    9   0.005116 192.168.10.1 → 192.168.10.11 TLSv1.3 321 New Session Ticket
   10   0.005125 192.168.10.11 → 192.168.10.1 HTTP 165 GET /page HTTP/1.1
   11   0.005158 192.168.10.1 → 192.168.10.11 TLSv1.3 321 New Session Ticket
   13   0.005269 192.168.10.1 → 192.168.10.11 TLSv1.3 5552 [TLS segment of a reassembled PDU]
   16   0.005371 192.168.10.11 → 192.168.10.1 TLSv1.3 90 Alert (Level: Warning, Description: Close Notify)
```

The same packets, now with their messages, and the request, **`GET /page`**, which comes after the first ticket. Frame 13, 5552 bytes, is the page: `tshark` decrypts it, but keeps it as part of a message it is still collecting, and frame 15, the server's `close_notify`, with it. `tshark` labels the ClientHello `TLSv1.2` by its old version field.

The key log opens only the connections whose secrets it holds, and only for whoever has the file: keep it as private as a key, and unset the variable when the debugging is done.

## Resuming a session

The **NewSessionTicket** messages carry a ticket the client can show next time: the server finds the secret in it, and the handshake skips the certificate and its signature. **`-sess_out`** writes the session to a file; the tickets arrive after the handshake, so the client has to stay for a request:

```console runnable
$ printf 'GET / HTTP/1.0\r\n\r\n' | openssl s_client -connect shop.test:443 -servername shop.test -CAfile /srv/ca/root/ca.crt -sess_out /tmp/shop.sess -quiet >/dev/null 2>&1; ls -l /tmp/shop.sess
-rw-rw-r-- 1 learner learner 1198 Oct 31 23:06 /tmp/shop.sess

$ openssl sess_id -in /tmp/shop.sess -noout -text | grep -E 'Protocol|Cipher|lifetime|Timeout'
    Protocol  : TLSv1.3
    Cipher    : TLS_AES_256_GCM_SHA384
    TLS session ticket lifetime hint: 7200 (seconds)
    Timeout   : 7200 (sec)

$ printf 'GET / HTTP/1.0\r\n\r\n' | openssl s_client -connect shop.test:443 -servername shop.test -CAfile /srv/ca/root/ca.crt -sess_in /tmp/shop.sess -msg 2>&1 | grep -E '^(<<<|>>>).*Handshake|^Reused'
>>> TLS 1.3, Handshake [length 0719], ClientHello
<<< TLS 1.3, Handshake [length 04c0], ServerHello
<<< TLS 1.3, Handshake [length 0006], EncryptedExtensions
<<< TLS 1.3, Handshake [length 0034], Finished
>>> TLS 1.3, Handshake [length 0034], Finished
Reused, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
```

- With `</dev/null`, `s_client` closes before the tickets come, and **`-sess_out`** writes nothing. A request keeps it there.
- **`7200 (seconds)`**: the ticket is good for two hours. `s_server` makes a new ticket key each start, so a restarted server refuses old tickets, and the client does a full handshake.
- **`Reused`**: no Certificate or CertificateVerify this time. The key exchange still runs, so the new connection has forward secrecy too.

Browsers and curl keep sessions in memory the same way. TLS 1.3 can also send data in the ClientHello of a resumed connection, **0-RTT** or early data; a capture can replay it, so servers allow it only for requests that are safe to repeat, and `s_client` printed `Early data was not sent`.

## curl's view

`curl -v` prints the handshake as it goes:

```console runnable
$ curl -sv -o /dev/null --cacert /srv/ca/root/ca.crt https://shop.test/ 2>&1 | grep -E '^\* (TLS|SSL|ALPN|Server cert|  subject|  issuer|  SSL cert)'
* ALPN: curl offers h2,http/1.1
* TLSv1.3 (OUT), TLS handshake, Client hello (1):
* SSL Trust Anchors:
* TLSv1.3 (IN), TLS handshake, Server hello (2):
* TLSv1.3 (IN), TLS change cipher, Change cipher spec (1):
* TLSv1.3 (IN), TLS handshake, Encrypted Extensions (8):
* TLSv1.3 (IN), TLS handshake, Certificate (11):
* TLSv1.3 (IN), TLS handshake, CERT verify (15):
* TLSv1.3 (IN), TLS handshake, Finished (20):
* TLSv1.3 (OUT), TLS change cipher, Change cipher spec (1):
* TLSv1.3 (OUT), TLS handshake, Finished (20):
* SSL connection using TLSv1.3 / TLS_AES_256_GCM_SHA384 / X25519MLKEM768 / id-ecPublicKey
* ALPN: server did not agree on a protocol. Uses default.
* Server certificate:
*   subject: CN=shop.test
*   issuer: O=Lab; CN=Lab Issuing CA
*   subjectAltName: "shop.test" matches cert's "shop.test"
* SSL certificate verified via OpenSSL.
* TLSv1.3 (IN), TLS handshake, Newsession Ticket (4):
* TLSv1.3 (IN), TLS handshake, Newsession Ticket (4):
* TLSv1.3 (IN), TLS alert, close notify (256):
```

- The same messages, numbered by their type, and one line with the version, suite, group and key type.
- **`SSL Trust Anchors:`**: the CA certificates curl checks against, on lines below it that this `grep` leaves out; *Trust stores* reads them.
- **`subjectAltName: "shop.test" matches cert's "shop.test"`**: the name check, against the names in the certificate, which *Certificates* reads. **`SSL certificate verified via OpenSSL`**: the chain check.
- The two **`Newsession Ticket`** messages, and the server's **`close notify`**.

**ALPN**, Application-Layer Protocol Negotiation, is how a client and a server agree on HTTP/2 inside the handshake, as *HTTP/1.1, HTTP/2 and HTTP/3* in [[web-servers-and-proxies]] showed; `s_server` speaks none, so curl falls back to HTTP/1.1.

## Cleaning up

```console runnable
$ sudo systemctl stop tls-demo; rm -f /tmp/shop.sess; sudo rm -f /tmp/shop.pcap /tmp/keys.log
```

```mistakes
- **Leaving out `-servername`.** `s_client` sends the host of `-connect` as SNI when it is a name, and none for an address; a server with several sites then sends its default certificate, which may not be the one you meant to test.
- **Taking a connection for a trusted one.** `s_client` and `curl -k` connect after a failed check. Read `Verification:` or `Verify return code`, or add `-verify_return_error`.
- **Giving `s_server`, or a server, the leaf alone.** Clients that do not hold the intermediate cannot build the chain. `-cert_chain` in `s_server`; the chain file in Apache and nginx, as *TLS on web servers* sets up.
- **Setting TLS 1.3 suites with `-cipher`.** It sets TLS 1.2's list only; TLS 1.3's is `-ciphersuites`, and Apache and nginx have the same split.
- **Reading the `TLSv1.2` on a ClientHello as the version.** `tshark` labels it by its old version field, which a TLS 1.3 client still sets to 1.2 for old servers; the versions offered are in `supported_versions`, and the one chosen in the ServerHello.
- **Stopping a capture made without `--immediate-mode`.** The kernel hands `tcpdump` packets in batches, and the last batch is lost when it stops at once: the file holds no TLS, and `tshark` prints nothing.
- **Saving a session with `</dev/null`.** TLS 1.3's tickets come after the handshake; `-sess_out` needs the connection to stay for a request.
- **Leaving `SSLKEYLOGFILE` set.** Every later connection's secrets go to the file, and the file opens every capture of them.
```

```quiz
id: tls-handshake-encrypted
question: "In a TLS 1.3 handshake, which message is the first one encrypted?"
options:
  - text: "EncryptedExtensions, right after the ServerHello"
    correct: true
  - "The ClientHello, with the key share's secret"
  - "The client's Finished"
  - "The Certificate, while EncryptedExtensions is in the clear"
explain: "The ServerHello completes the key exchange, so both ends have the handshake keys from there on: EncryptedExtensions, Certificate, CertificateVerify and Finished are encrypted."
```

```quiz
id: tls-handshake-roundtrips
question: "Why can a TLS 1.3 client send its request after one round trip, where TLS 1.2 took two?"
options:
  - text: "It sends its key share in the ClientHello, before the server has chosen"
    correct: true
  - "TLS 1.3 sends no certificate"
  - "TLS 1.3 skips the server's Finished"
  - "The server sends the request's answer in the ServerHello"
explain: "In TLS 1.2 the key exchange followed the server's choice, in ServerKeyExchange and ClientKeyExchange. TLS 1.3's client guesses the group and sends its half at once."
```

```quiz
id: tls-handshake-sni
question: "A capture of an HTTPS connection, without any keys. What can a reader of it learn?"
options:
  - text: "The server's name, from SNI in the ClientHello, and the addresses, but not the path or the page"
    correct: true
  - "Nothing: TLS 1.3 encrypts the ClientHello"
  - "The path, as HTTP's request line goes before the handshake"
  - "The certificate and the path, as only the page is encrypted"
explain: "The ClientHello and ServerHello are in the clear, and SNI names the site. From the ServerHello on, TLS 1.3 encrypts everything, the certificate included."
```

```quiz
id: tls-handshake-suite
question: "What does `ECDHE-RSA-AES128-GCM-SHA256` tell about a TLS 1.2 connection?"
options:
  - text: "An ephemeral elliptic-curve key exchange, a server key of RSA, AES-128 in GCM, and SHA-256 for the key derivation"
    correct: true
  - "RSA encrypts the data, and ECDHE checks its integrity"
  - "A TLS 1.3 suite that also uses RSA"
  - "A suite without forward secrecy, as RSA carries the key"
explain: "The parts are the key exchange, the authentication, the cipher and the hash. ECDHE makes a new key pair each connection, which gives forward secrecy; RSA only signs."
```

```quiz
id: tls-handshake-ciphersuites
question: "Which `s_client` option chooses the TLS 1.3 suite to offer?"
options:
  - text: "`-ciphersuites TLS_CHACHA20_POLY1305_SHA256`"
    correct: true
  - "`-cipher TLS_CHACHA20_POLY1305_SHA256`"
  - "`-cipher CHACHA20 -tls1_3`"
  - "`-groups TLS_CHACHA20_POLY1305_SHA256`"
explain: "`-cipher` sets the TLS 1.2 list only. TLS 1.3's suites have an option of their own, and `-groups` sets the key-exchange groups."
```

```quiz
id: tls-handshake-alert40
question: "`s_client` ends with `ssl/tls alert handshake failure ... SSL alert number 40`. What happened?"
options:
  - text: "The server found nothing in common with what the client offered, a suite or a group, and refused"
    correct: true
  - "The certificate did not verify"
  - "The server is not listening on that port"
  - "The client's clock is wrong"
explain: "Alert 40, `handshake_failure`, is the server's answer when it cannot agree on parameters. A refused connection, or a bad certificate, gives other errors."
```

```quiz
id: tls-handshake-keylog
question: "A capture of curl's HTTPS request and the file curl wrote to `SSLKEYLOGFILE`. What does `tshark -o tls.keylog_file:keys.log` decrypt?"
options:
  - text: "The connections whose secrets are in the file: their certificates, requests and answers"
    correct: true
  - "Every TLS connection in the capture, with the server's key"
  - "Only the ClientHello and ServerHello"
  - "Nothing, as TLS 1.3 has forward secrecy"
explain: "Each line holds one connection's secrets, tied to it by the ClientHello's random. Forward secrecy protects a capture from a stolen server key, not from the connection's own secrets."
```

```quiz
id: tls-handshake-resume
question: "A session resumed with `-sess_in` shows `Reused`. Which messages does the server leave out?"
options:
  - text: "Certificate and CertificateVerify"
    correct: true
  - "ServerHello and Finished"
  - "EncryptedExtensions alone"
  - "None: only the key exchange is skipped"
explain: "The ticket holds a secret from the earlier connection, which proves both sides; the server sends ServerHello, EncryptedExtensions and Finished. The key exchange still runs."
```

```task
id: tls-handshake-tls13-only
title: A server for TLS 1.3 alone
goal: |
  In the lab machine, `web-lab` and `tls-lab` have run. Start a test server as a transient unit named `tls-blog`: `openssl s_server` on port 8443, with `blog.test`'s certificate and key and the issuing CA after it, answering with its `-www` page. It must speak TLS 1.3 alone, and only the suite `TLS_CHACHA20_POLY1305_SHA256`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab'
hints:
  - '`sudo systemd-run --unit tls-blog openssl s_server -accept 8443 ...`. The files are in `/etc/ssl/lab`, and the issuing CA is `/srv/ca/issuing/ca.crt`, for `-cert_chain`.'
  - '`-tls1_3` allows TLS 1.3 alone; `-ciphersuites` sets its suites.'
  - '`openssl s_client -connect blog.test:8443 -CAfile /srv/ca/root/ca.crt -brief </dev/null` should print the suite; with `-tls1_2` it should fail.'
checks:
  - name: blog.test:8443 speaks TLS 1.3 with ChaCha20, and its chain verifies
    run: |
      lab run 'for i in $(seq 20); do a=$(openssl s_client -connect blog.test:8443 -servername blog.test -CAfile /srv/ca/root/ca.crt -brief </dev/null 2>&1 | grep -E "^(Protocol version|Ciphersuite|Peer certificate|Verification):" | tr "\n" " "); [ -n "$a" ] && break; sleep 0.5; done; echo "$a"'
    expect: "Protocol version: TLSv1.3 Ciphersuite: TLS_CHACHA20_POLY1305_SHA256 Peer certificate: CN=blog.test Verification: OK "
  - name: TLS 1.2 is refused
    run: |
      lab run 'openssl s_client -connect blog.test:8443 -servername blog.test -tls1_2 -brief </dev/null 2>&1 | grep -c "^Protocol version"'
    expect: "0"
  - name: it runs as tls-blog.service
    run: |
      lab run 'systemctl is-active tls-blog'
    expect: active
solution: |
  lab run 'systemd-run --unit tls-blog openssl s_server -accept 8443 -cert /etc/ssl/lab/blog.test.crt -key /etc/ssl/lab/blog.test.key -cert_chain /srv/ca/issuing/ca.crt -tls1_3 -ciphersuites TLS_CHACHA20_POLY1305_SHA256 -www'
```

```task
id: tls-handshake-decrypt
title: Decrypt a request
goal: |
  In the lab machine, a test server answers HTTPS for `shop.test` on port 443. Capture, with `tcpdump` on `lan0`, `pc1` fetching `https://shop.test/order/42` with curl, into `~/lab/shop.pcap`, and keep that connection's secrets in `~/lab/keys.log`, so that `tshark` with the keys shows the request.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; systemd-run --unit tls-demo openssl s_server -accept 443 -cert /etc/ssl/lab/shop.test.crt -key /etc/ssl/lab/shop.test.key -cert_chain /srv/ca/issuing/ca.crt -www >/dev/null 2>&1; for i in $(seq 20); do ss -Hltn "sport = :443" | grep -q . && break; sleep 0.5; done; rm -f /home/learner/lab/shop.pcap /home/learner/lab/keys.log'
hints:
  - '`sudo systemd-run --unit cap tcpdump --immediate-mode -Z $USER -i lan0 -U -w /home/learner/lab/shop.pcap port 443` captures in the background, as you, since the user `tcpdump` cannot write in your home; `sudo systemctl stop cap` ends it.'
  - '`sudo ip netns exec pc1 env SSLKEYLOGFILE=/home/learner/lab/keys.log curl ...` runs curl in `pc1` with the variable set. It needs `--cacert /srv/ca/root/ca.crt`.'
  - '`tshark -r ~/lab/shop.pcap -o tls.keylog_file:/home/learner/lab/keys.log -Y http` should show the `GET`.'
checks:
  - name: the capture holds pc1's connection
    run: |
      lab run 'tshark -r /home/learner/lab/shop.pcap -Y "tls.handshake.type == 1 and ip.src == 192.168.10.11" -T fields -e tls.handshake.extensions_server_name 2>/dev/null | head -1'
    expect: shop.test
  - name: with the keys, tshark shows the request for /order/42
    run: |
      lab run 'tshark -r /home/learner/lab/shop.pcap -o tls.keylog_file:/home/learner/lab/keys.log -Y http.request -T fields -e http.request.uri 2>/dev/null | head -1'
    expect: /order/42
  - name: without them, it shows no request
    run: |
      lab run 'tshark -r /home/learner/lab/shop.pcap -Y http.request 2>/dev/null | wc -l'
    expect: "0"
solution: |
  lab run 'systemd-run --unit cap tcpdump --immediate-mode -Z learner -i lan0 -U -w /home/learner/lab/shop.pcap port 443 >/dev/null 2>&1; sleep 1; ip netns exec pc1 env SSLKEYLOGFILE=/home/learner/lab/keys.log curl -s -o /dev/null --cacert /srv/ca/root/ca.crt https://shop.test/order/42; sleep 1; systemctl stop cap'
```

```task
id: tls-handshake-old-server
title: What a server accepts
goal: |
  In the lab machine, a test server for `shop.test` listens on port 9443, and modern clients fail to agree with it on what they first offer. Find the one protocol version and the one cipher suite it accepts, and write them to `~/lab/tls.txt` on one line, as `s_client -brief` names them, separated by a space: for example `TLSv1.3 TLS_AES_128_GCM_SHA256`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; systemd-run --unit tls-old openssl s_server -accept 9443 -cert /etc/ssl/lab/shop.test.crt -key /etc/ssl/lab/shop.test.key -cert_chain /srv/ca/issuing/ca.crt -tls1_2 -cipher ECDHE-ECDSA-AES128-GCM-SHA256 -www >/dev/null 2>&1; for i in $(seq 20); do ss -Hltn "sport = :9443" | grep -q . && break; sleep 0.5; done; rm -f /home/learner/lab/tls.txt'
hints:
  - '`openssl s_client -connect shop.test:9443 -CAfile /srv/ca/root/ca.crt -brief </dev/null` prints `Protocol version` and `Ciphersuite` when it agrees.'
  - 'If it does not, try `-tls1_3` and `-tls1_2`, and for TLS 1.2 a few suites with `-cipher`; `openssl ciphers -s -tls1_2 -v` lists them. `curl -v` names what it agreed on too.'
  - '`echo "TLSv1.x SUITE" > ~/lab/tls.txt`.'
checks:
  - name: ~/lab/tls.txt names the version and the suite
    run: |
      lab run 'cat /home/learner/lab/tls.txt'
    expect: TLSv1.2 ECDHE-ECDSA-AES128-GCM-SHA256
solution: |
  lab run 'v=$(openssl s_client -connect shop.test:9443 -servername shop.test -CAfile /srv/ca/root/ca.crt -brief </dev/null 2>&1 | sed -n "s/^Protocol version: //p"); c=$(openssl s_client -connect shop.test:9443 -servername shop.test -CAfile /srv/ca/root/ca.crt -brief </dev/null 2>&1 | sed -n "s/^Ciphersuite: //p"); echo "$v $c" > /home/learner/lab/tls.txt'
```
