---
id: acme-and-pebble
title: "ACME, and Pebble as the lab's CA"
summary: "ACME (RFC 8555) lets a program ask a CA for a certificate with no person in the loop. An account key signs every request, an order lists the names, the CA hands out one challenge per name, and the client proves control over HTTP, DNS or TLS before it sends a CSR and downloads the chain. Learn the flow and the three challenges, then start Pebble, Let's Encrypt's test CA, and read its directory, nonces, errors, profiles and roots with curl and jq."
minutes: 40
objectives:
  - "Follow an ACME issuance from the directory to the download: nonces, the account, the order, authorizations, challenges, finalize and POST-as-GET"
  - "Compare http-01, dns-01 and tls-alpn-01: the port each needs, who can answer it, and why a wildcard needs DNS"
  - "Start Pebble with `nlab acme`, and trust its API with `--cacert` instead of the system store"
  - "Read Pebble's directory, a nonce, a problem document and its profiles with curl and jq"
  - "Fetch the root and intermediate Pebble made at start-up, and know they change at every start"
sources:
  - title: "RFC 8555: Automatic Certificate Management Environment (ACME)"
    url: https://datatracker.ietf.org/doc/html/rfc8555
  - title: "RFC 8737: ACME TLS Application-Layer Protocol Negotiation (ALPN) Challenge Extension"
    url: https://www.rfc-editor.org/rfc/rfc8737
  - title: "Pebble README"
    url: https://github.com/letsencrypt/pebble
  - title: "Pebble: wfe/wfe.go (directory, nonces, challenges per identifier)"
    url: https://github.com/letsencrypt/pebble/blob/main/wfe/wfe.go
  - title: "pebble-challtestsrv README"
    url: https://github.com/letsencrypt/pebble/blob/master/cmd/pebble-challtestsrv/README.md
  - title: "Let's Encrypt: Profiles"
    url: https://letsencrypt.org/docs/profiles/
  - title: "Let's Encrypt: From 90 to 45 (DNS-PERSIST-01)"
    url: https://letsencrypt.org/2025/12/02/from-90-to-45/
resources:
  - title: "RFC 7807: Problem Details for HTTP APIs"
    url: https://datatracker.ietf.org/doc/html/rfc7807
    kind: spec
    note: "The error format every ACME server answers with, and the `type`, `detail` and `status` fields you read below."
---

## Why a protocol

Before ACME, a certificate meant pasting a CSR into a CA's web form, answering an email sent to `admin@` the domain, downloading a zip and installing it by hand, once a year or two. Nobody did that every 45 days. ACME (Automatic Certificate Management Environment), written for Let's Encrypt and published as [RFC 8555](https://datatracker.ietf.org/doc/html/rfc8555) in 2019, turns the whole exchange into an HTTPS API that a program drives: the client in nginx, certbot, acme.sh, Caddy, Traefik. Other public CAs speak it too (acme.sh's default is ZeroSSL), and so do the private CAs from [the first lesson](certificate-authorities).

The client is configured with one URL, the CA's *directory*, and finds everything else there.

## The flow, from directory to certificate

1. **Directory.** `GET` the directory URL: a JSON object naming the other endpoints (`newNonce`, `newAccount`, `newOrder`, `revokeCert`, `keyChange`, and `renewalInfo` on servers with ARI).
2. **Nonce.** `HEAD newNonce` returns a `Replay-Nonce` header. Every `POST` carries a fresh nonce inside its signature, so a recorded request cannot be replayed; every answer to a `POST` brings the next nonce.
3. **Account.** The client makes an *account key* and `POST`s to `newAccount` with `termsOfServiceAgreed` and optional `contact` URLs (`mailto:`). The server answers with the account URL in `Location`. From then on every request is signed by that key and names the account URL as `kid`.
4. **Order.** `POST newOrder` with the identifiers, `{"type": "dns", "value": "shop.example.test"}`, and optionally a `profile`. The order comes back `pending`, with one *authorization* URL per name and a `finalize` URL.
5. **Authorizations and challenges.** Each authorization lists the challenges the CA accepts for that name, each with a `token`. The client builds the *key authorization*, `TOKEN.THUMBPRINT` (the token, a dot, and the base64url SHA-256 of its account public key), publishes it the way the challenge says, and `POST`s `{}` to the challenge URL: "I am ready".
6. **Validation.** The CA fetches the proof, often from several places on the internet. The challenge and then the authorization turn `valid`; when every authorization is valid, the order turns `ready`.
7. **Finalize.** The client makes the certificate's key (a different key from the account's), builds a CSR for the names, and `POST`s it to `finalize`. The order goes `processing`, then `valid` with a `certificate` URL.
8. **Download.** The certificate URL answers with `Content-Type: application/pem-certificate-chain`: the leaf, then the intermediates, exactly a `fullchain.pem`.

Every `POST` body is a JWS (JSON Web Signature), three base64url parts:

```text
{
  "protected": base64url({"alg": "ES256", "kid": "https://localhost:14000/my-account/1",
                          "nonce": "zLkWnF3uTqKD4l0qDdN9lQ", "url": "https://localhost:14000/order-plz"}),
  "payload":   base64url({"identifiers": [{"type": "dns", "value": "shop.example.test"}]}),
  "signature": "..."
}
```

- **`alg`**: the account key's signature algorithm (ES256 for an ECDSA P-256 key).
- **`kid`** or **`jwk`**: the account URL, or, on the very first `newAccount` request, the public key itself.
- **`nonce`** and **`url`**: the nonce being spent and the URL being called, both signed, so a request cannot be replayed or sent elsewhere.

Fetching an order, an authorization or the certificate is a *POST-as-GET*: a signed `POST` whose payload is the empty string. Those resources belong to an account, so even reading them proves who is asking. That is why you cannot drive ACME with plain curl, and why a client library does it for you.

## The three challenges

| | http-01 | dns-01 | tls-alpn-01 |
| --- | --- | --- | --- |
| The CA looks for | the key authorization at `http://NAME/.well-known/acme-challenge/TOKEN` | a TXT record at `_acme-challenge.NAME` holding the base64url SHA-256 of the key authorization | a self-signed certificate for NAME with an `acmeIdentifier` extension holding the SHA-256 of the key authorization, in a handshake that agreed ALPN `acme-tls/1` |
| Port on the server | 80 | none: the CA asks the name's DNS servers | 443 |
| Wildcards | no | yes | no |
| Who can answer | anything that serves port 80 or a file in its document root | anything holding credentials for the DNS zone | whatever terminates TLS on 443 |
| nginx's ACME module | yes (the default) | no | yes, since its 0.2.0 |

- **http-01** is the easy one. RFC 8555 §8.3 says the CA "SHOULD follow redirects when dereferencing the URL", so a port-80 server that redirects to HTTPS still passes as long as the redirect leads to the answer. It needs port 80 open to the world, and a server that is not the final hop (a CDN in front) must pass the path through.
- **dns-01** needs no port on the server at all, which makes it the one for machines that are not reachable from the internet and the only one for wildcards. The price is DNS API credentials on the machine, or a `CNAME` from `_acme-challenge` to a zone it may write.
- **tls-alpn-01** ([RFC 8737](https://www.rfc-editor.org/rfc/rfc8737)) runs inside a TLS handshake on 443: the CA offers only the ALPN protocol `acme-tls/1`, and the server must answer with the special certificate instead of its real one. Only the process that terminates TLS can do that, so it suits a server that owns 443 and has port 80 closed, and it fails behind anything that terminates TLS in front of it.

Wildcards: which challenges a CA accepts for a name is its policy. Pebble's code says it in a comment, "Authorizations for a wildcard identifier get DNS-based challenges to match Boulder/Let's Encrypt wildcard issuance policy". An order for `*.example.test` gets `dns-01` (and two newer DNS methods) and nothing else. Let's Encrypt [expects to add](https://letsencrypt.org/2025/12/02/from-90-to-45/) DNS-PERSIST-01 in 2026, a TXT record set once that names the CA and the account, so renewals need no DNS change at all.

## Pebble, the lab's CA

The lab cannot reach Let's Encrypt, and should not: every test would spend its rate limits. [Pebble](https://github.com/letsencrypt/pebble) is Let's Encrypt's own small ACME server for testing clients, and its README is blunt: "Pebble is **NOT INTENDED FOR PRODUCTION USE**." It keeps everything in memory, "will not support non-volatile storage or persistence between executions", and "will also randomize keys/certificates used for issuance". It also misbehaves on purpose where the RFC allows it, so clients that only work against Let's Encrypt's exact behaviour break here first.

Start it:

```console runnable
$ nlab acme
challtestsrv: DNS on 127.0.0.1:8053 answers 127.0.0.1 for every name, its API on http://127.0.0.1:8055
pebble: directory https://localhost:14000/dir (API certificate's root /etc/nlab/pebble/pebble.minica.pem), DNS on 127.0.0.1:8053, roots at https://localhost:15000/roots/0

$ nlab status
challtestsrv   8053 8053/udp 8055
pebble         14000 15000
```
<!-- capture: whether nlab acme prints the challtestsrv line too, and nlab status's exact columns -->

Two programs started:

- **`pebble-challtestsrv`**, a test DNS server on port 8053 that answers 127.0.0.1 for every name. Pebble asks it, not the real DNS, so when it validates `shop.example.test` it connects to this machine, to the nginx you are about to configure. The tool can also answer challenges itself; the lab turns those parts off, because nginx should answer them. Its API on 8055 can add records (`/add-a`, `/add-txt`), which is how a test harness would play a DNS provider for dns-01.
- **`pebble`**, the CA. ACME on 14000, and a management API on 15000 that is Pebble's own, not part of ACME.

`pebble` on the PATH is `/usr/local/bin/pebble`. Ubuntu also ships an unrelated program called `pebble` in `/usr/bin` (Canonical's service manager); `pebble -version` tells them apart:

```console runnable
$ command -v pebble; pebble -version
/usr/local/bin/pebble
Pebble version: v2.10.3
```
<!-- capture: the version string's format -->

The lab's configuration:

```console runnable
$ jq '.pebble | {listenAddress, managementListenAddress, httpPort, tlsPort, profiles}' /usr/local/lib/nlab/pebble-config.json
{
  "listenAddress": "127.0.0.1:14000",
  "managementListenAddress": "127.0.0.1:15000",
  "httpPort": 80,
  "tlsPort": 443,
  "profiles": {
    "default": {
      "description": "The profile you know and love",
      "validityPeriod": 7776000
    },
    "shortlived": {
      "description": "A short-lived cert profile, without actual enforcement",
      "validityPeriod": 518400
    }
  }
}
```

- **`listenAddress`** and **`managementListenAddress`**: the two APIs, on loopback only.
- **`httpPort: 80`** and **`tlsPort: 443`**: where Pebble's validator connects for http-01 and tls-alpn-01. A real CA always uses 80 and 443.
- **`profiles`**: the certificate profiles it offers, with lifetimes in seconds: 7776000 is 90 days, 518400 is 6 days. More on profiles below.

`nlab acme` also starts Pebble with three environment variables that the README documents, each turning off a deliberate nuisance:

```console runnable
$ tr '\0' '\n' < /proc/$(pgrep -x pebble)/environ | grep '^PEBBLE'
PEBBLE_VA_NOSLEEP=1
PEBBLE_WFE_NONCEREJECT=0
PEBBLE_AUTHZREUSE=0
```
<!-- capture: the order of the variables -->

- **`PEBBLE_VA_NOSLEEP=1`**: by default Pebble "will sleep a random number of seconds (from 0 to 15) between individual challenge validation attempts", so clients must poll instead of guessing. Off, issuance takes a second or two.
- **`PEBBLE_WFE_NONCEREJECT=0`**: by default "Pebble rejects 5% of all valid nonces as invalid", to make sure clients retry a `badNonce` error. Off, the logs stay clean.
- **`PEBBLE_AUTHZREUSE=0`**: by default "Pebble will reuse valid authorizations in new orders, if they exist, 50% of the time". Off, every order is validated again, so you see the challenge every time. Let's Encrypt does reuse authorizations, for up to 30 days in the `classic` profile, which is why a renewal there may skip the challenge.

`pgrep -x pebble` matches the process name exactly; `/proc/PID/environ` holds the variables separated by NUL bytes, which `tr` turns into lines. Pebble runs as the learner, so no `sudo` is needed.

## The directory, with curl

Pebble's API uses a certificate signed by a test CA, `pebble.minica.pem`, which is not in the trust store:

```console runnable
$ curl -sS -m 10 https://localhost:14000/dir
curl: (60) SSL certificate problem: unable to get local issuer certificate
```
<!-- capture: curl's error 60 in curl 8.18's wording -->

That is on purpose. The README: "Do not add the `pebble.minica.pem` CA to the system-wide trust store or to any production systems/codebases. The private key for this CA is intentionally made publicly available". Give the one client that needs it the file instead: `--cacert` for curl, `ssl_trusted_certificate` for nginx's module, `REQUESTS_CA_BUNDLE` for certbot, `--ca-bundle` for acme.sh.

```console runnable
$ curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:14000/dir | jq .
{
  "keyChange": "https://localhost:14000/rollover-account-key",
  "meta": {
    "caaIdentities": [
      "pebble.letsencrypt.org"
    ],
    "externalAccountRequired": false,
    "profiles": {
      "default": "The profile you know and love",
      "shortlived": "A short-lived cert profile, without actual enforcement"
    },
    "termsOfService": "data:text/plain,Do%20what%20thou%20wilt"
  },
  "newAccount": "https://localhost:14000/sign-me-up",
  "newNonce": "https://localhost:14000/nonce-plz",
  "newOrder": "https://localhost:14000/order-plz",
  "renewalInfo": "https://localhost:14000/draft-ietf-acme-ari-03/renewalInfo",
  "revokeCert": "https://localhost:14000/revoke-cert"
}
```

- **`--cacert FILE`**: trust this CA file for this request only, instead of the system store.
- **`jq .`**: pretty-print the JSON. Pebble sorts the keys.
- **`newAccount`**, **`newNonce`**, **`newOrder`**: the endpoints from the flow. Pebble's paths are silly on purpose (`sign-me-up`, `nonce-plz`) so a client that hard-codes Let's Encrypt's paths fails. A client knows only the directory URL.
- **`revokeCert`** and **`keyChange`**: revoke a certificate, and replace the account key.
- **`renewalInfo`**: ACME Renewal Information (ARI, RFC 9773), where the CA says when to renew each certificate. [The last lesson](renewal-and-lets-encrypt-changes) uses it.
- **`meta.caaIdentities`**: the name to put in a CAA DNS record to let this CA issue for a domain (`letsencrypt.org` for Let's Encrypt).
- **`meta.externalAccountRequired`**: `false`, so anyone may open an account. CAs that tie ACME accounts to a customer account set it `true` and want an External Account Binding key (the module's `external_account_key`, next lessons).
- **`meta.profiles`**: names and descriptions of the profiles a client may ask for.
- **`meta.termsOfService`**: the terms the client must agree to. Pebble's is a `data:` URL with the text inline.

### A nonce

```console runnable
$ curl -sS -m 10 -I --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:14000/nonce-plz
HTTP/2 200 
cache-control: public, max-age=0, no-cache
link: <https://localhost:14000/dir>;rel="index"
replay-nonce: fWm9GZbXjPkR4RrX3a7N0Q
date: Mon, 16 Nov 2026 10:04:11 GMT

```
<!-- capture: the nonce's length and the order of the headers; HTTP/2 because Go's TLS server offers h2 -->

- **`-I`**: a `HEAD` request, as the RFC says to fetch a nonce. A `HEAD` gets `200`; a `GET` gets `204 No Content`.
- **`replay-nonce`**: a value good for one signed request. Run the command again and it changes.
- **`link: <...>;rel="index"`**: every resource but the directory points back to it.
- **`cache-control: ... no-cache`**: nothing in between may cache a nonce.

### A problem document

Send a `POST` that is not a JWS:

```console runnable
$ curl -sS -m 10 -i --cacert /etc/nlab/pebble/pebble.minica.pem -d '{}' https://localhost:14000/order-plz
HTTP/2 415 
cache-control: public, max-age=0, no-cache
content-type: application/problem+json; charset=utf-8
link: <https://localhost:14000/dir>;rel="index"
replay-nonce: Ty2tCC0Y3Ui8B5bL0hb9pA
content-length: 149
date: Mon, 16 Nov 2026 10:04:30 GMT

{
   "type": "urn:ietf:params:acme:error:malformed",
   "detail": "Invalid Content-Type header on POST. Content-Type must be \"application/jose+json\"",
   "status": 415
}
```
<!-- capture: the problem type Pebble uses for a wrong Content-Type (malformed is expected), the header order and the length -->

- **`-d '{}'`**: curl sends a `POST` with `Content-Type: application/x-www-form-urlencoded`. ACME wants `application/jose+json`, so Pebble refuses with `415`.
- **`application/problem+json`**: the RFC 7807 error format every ACME server uses. **`type`** is a URN under `urn:ietf:params:acme:error:`, here `malformed`; others you will meet are `badNonce`, `rejectedIdentifier` (the CA will not issue for a name), `unauthorized` and `connection` (a challenge failed), `rateLimited` and `invalidProfile`. **`detail`** is for people. **`status`** repeats the HTTP status.
- **`replay-nonce`** came with the error: an answer to a `POST` always carries the next nonce, even a refusal.

Clients write these into their logs as `type: detail`. When nginx's module says `urn:ietf:params:acme:error:rejectedIdentifier: ...` in [the fourth lesson](acme-module-in-depth), this is what it read.

### Profiles

A profile is a named set of issuance rules the CA offers: lifetime, which extensions, how long a validation may be reused. [Let's Encrypt's](https://letsencrypt.org/docs/profiles/) are `classic` (the default, 90 days), `tlsserver` (45 days, fewer extensions) and `shortlived` (160 hours, about 6.7 days). Pebble's lab profiles stand in for them:

```console runnable
$ curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:14000/dir | jq -r '.meta.profiles | keys[]'
default
shortlived
```

- **`jq -r`**: raw strings, without quotes. **`.meta.profiles | keys[]`**: the object's keys, one per line, sorted.

One Pebble quirk to remember: an order that names no profile gets one picked at random, so a client that does not ask may get a 90-day or a 6-day certificate. The lab's lessons always name one.

## Pebble's roots change at every start

Pebble makes a new root and intermediate each time it starts, and keeps them only in memory. Its management API hands them out:

```console runnable
$ mkdir -p ~/lab/pebble && curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o ~/lab/pebble/root.pem https://localhost:15000/roots/0

$ openssl x509 -in ~/lab/pebble/root.pem -noout -subject -issuer -dates
subject=CN = Pebble Root CA 5d7b3f
issuer=CN = Pebble Root CA 5d7b3f
notBefore=Nov 16 10:02:40 2026 GMT
notAfter=Nov 16 10:02:40 2056 GMT

$ curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:15000/intermediates/0 | openssl x509 -noout -subject -issuer
subject=CN = Pebble Intermediate CA 2a91c4
issuer=CN = Pebble Root CA 5d7b3f
```
<!-- capture: the six hex digits in both names (random per start) and the 30-year root lifetime -->

- **`-o FILE`**: write the body to a file.
- **`/roots/0`** and **`/intermediates/0`**: the root and the intermediate that signs leaves. The `0` is the chain index; Pebble can be started with alternative roots (`PEBBLE_ALTERNATE_ROOTS`), which become `/roots/1` and so on.
- **The subject's six hex digits** are random. The issued chain is leaf plus intermediate; the root never travels, as with any CA.

Restart Pebble and fetch again:

```console runnable
$ nlab stop pebble; nlab acme
pebble: directory https://localhost:14000/dir (API certificate's root /etc/nlab/pebble/pebble.minica.pem), DNS on 127.0.0.1:8053, roots at https://localhost:15000/roots/0

$ curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:15000/roots/0 | openssl x509 -noout -subject
subject=CN = Pebble Root CA 81e0c2

$ openssl x509 -in ~/lab/pebble/root.pem -noout -subject
subject=CN = Pebble Root CA 5d7b3f
```
<!-- capture: what nlab stop pebble prints, and whether nlab acme repeats the challtestsrv line when the DNS is already running -->

The saved root is now an orphan: nothing Pebble issues from here on chains to it, and every account and order it knew is gone. Two habits follow for the rest of the module:

- **Fetch the root after Pebble starts**, every time you want to verify a Pebble certificate (`curl --cacert root.pem`, `openssl verify -CAfile`).
- **A client that saved state across a Pebble restart** holds an account URL Pebble no longer knows and certificates that chain to a dead root. A real CA never forgets, so clients rarely handle that well; when you restart Pebble, expect to clear a client's state too.

```mistakes
- **Adding `pebble.minica.pem` to the system trust store.** Its private key is public. Pass it to the one client that needs it.
- **Hard-coding ACME endpoint paths.** Only the directory URL is fixed; Pebble's odd paths exist to catch clients that assume Let's Encrypt's.
- **Expecting a wildcard over http-01 or tls-alpn-01.** CAs offer only DNS challenges for `*.` names.
- **Trusting a root you fetched before Pebble restarted.** It makes new ones at every start.
- **Leaving the profile to the CA in tests.** Pebble picks one at random when the order names none.
- **Running `/usr/bin/pebble`.** That is Canonical's service manager; the CA is `/usr/local/bin/pebble`.
```

## Practice

```quiz
id: ap-keyauth
question: "In http-01, what does the CA expect at `http://NAME/.well-known/acme-challenge/TOKEN`?"
options:
  - "The CSR"
  - "The account's public key"
  - text: "The key authorization: the token, a dot, and the base64url SHA-256 thumbprint of the account key"
    correct: true
  - "The certificate the CA will issue"
explain: "The token alone could be copied by anyone who saw the challenge; binding it to the account key's thumbprint proves the account asking is the one answering."
```

```quiz
id: ap-wildcard
question: "Which challenge can get a certificate for `*.example.test` from Let's Encrypt or Pebble?"
options:
  - "http-01"
  - "tls-alpn-01"
  - text: "dns-01"
    correct: true
  - "Any of them"
explain: "Wildcard authorizations get DNS challenges only. That is why nginx's ACME module, which does http-01 and tls-alpn-01, cannot get wildcards."
```

```quiz
id: ap-alpn-port
question: "A server has port 80 closed and terminates TLS itself on 443. Which challenge can it answer without DNS credentials?"
options:
  - "http-01"
  - text: "tls-alpn-01"
    correct: true
  - "dns-01"
  - "None"
explain: "tls-alpn-01 runs in a handshake on 443 that negotiates `acme-tls/1`. It needs the process that terminates TLS to answer, so it fails behind a TLS-terminating proxy."
```

```quiz
id: ap-post-as-get
question: "Why can you read Pebble's directory with plain curl but not an order?"
options:
  - "Orders are on the management port"
  - text: "Orders, authorizations and certificates are fetched with POST-as-GET, a request signed by the account key"
    correct: true
  - "curl cannot send POST requests"
  - "Orders are only in Pebble's log"
explain: "Everything that belongs to an account is read with a signed POST whose payload is empty."
```

```quiz
id: ap-nonce
question: "What is the `Replay-Nonce` header for?"
options:
  - "It identifies the account"
  - text: "A one-use value the client puts inside its next signed request, so a recorded request cannot be sent again"
    correct: true
  - "It tells the client how long to wait"
  - "It carries the CSR"
explain: "Each POST spends a nonce and its answer carries the next. A stale one gets a `badNonce` error, which a client must retry."
```

```quiz
id: ap-roots-change
question: "You saved Pebble's root yesterday and restarted Pebble this morning. A certificate nginx got from it this morning fails `openssl verify -CAfile` with yesterday's root. Why?"
options:
  - "The certificate expired"
  - text: "Pebble made a new root and intermediate when it started; the saved root signed nothing issued since"
    correct: true
  - "Pebble certificates cannot be verified with openssl"
  - "The intermediate is missing from the chain"
explain: "Fetch `https://localhost:15000/roots/0` again after every start."
```

```task
id: ap-roots
title: Save the roots Pebble issues from now
goal: |
  Pebble is running (the setup starts it if needed). Save the root it is issuing from right now to `/home/learner/lab/pebble/root.pem`, and its intermediate to `/home/learner/lab/pebble/intermediate.pem`, fetched from its management API with curl trusting only Pebble's API root (`/etc/nlab/pebble/pebble.minica.pem`).
hints:
  - "The management API is on port 15000: `/roots/0` and `/intermediates/0`."
  - "`curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o FILE URL`"
  - "If Pebble restarted since you saved them, fetch them again."
setup: |
  curl -sS -m 5 -o /dev/null --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:14000/dir 2>/dev/null || nlab acme > /dev/null 2>&1
  mkdir -p /home/learner/lab/pebble
checks:
  - name: root.pem is the root Pebble uses now
    run: |
      a=$(curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:15000/roots/0 2>&1 | openssl x509 -noout -fingerprint -sha256 2>&1); b=$(openssl x509 -in /home/learner/lab/pebble/root.pem -noout -fingerprint -sha256 2>&1); [ "$a" = "$b" ] && echo same || echo "differs: live $a, file $b"
    expect: "same"
  - name: root.pem signed itself
    run: |
      f=/home/learner/lab/pebble/root.pem; s=$(openssl x509 -in $f -noout -subject -nameopt compat 2>&1 | cut -d= -f2-); i=$(openssl x509 -in $f -noout -issuer -nameopt compat 2>&1 | cut -d= -f2-); [ -n "$s" ] && [ "$s" = "$i" ] && echo self-signed || echo "subject $s, issuer $i"
    expect: "self-signed"
  - name: intermediate.pem is the intermediate Pebble uses now
    run: |
      a=$(curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:15000/intermediates/0 2>&1 | openssl x509 -noout -fingerprint -sha256 2>&1); b=$(openssl x509 -in /home/learner/lab/pebble/intermediate.pem -noout -fingerprint -sha256 2>&1); [ "$a" = "$b" ] && echo same || echo "differs: live $a, file $b"
    expect: "same"
  - name: The intermediate chains to the root
    run: openssl verify -CAfile /home/learner/lab/pebble/root.pem /home/learner/lab/pebble/intermediate.pem 2>&1
    expect: "/home/learner/lab/pebble/intermediate.pem: OK"
solution: |
  mkdir -p ~/lab/pebble
  curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o ~/lab/pebble/root.pem https://localhost:15000/roots/0
  curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o ~/lab/pebble/intermediate.pem https://localhost:15000/intermediates/0
```

```task
id: ap-directory
title: Read the directory
goal: |
  Pebble is running. Save its directory, fetched from `https://localhost:14000/dir` with curl trusting only `/etc/nlab/pebble/pebble.minica.pem`, to `/home/learner/lab/pebble/dir.json`. Then write the names of the profiles it offers, one per line, to `/home/learner/lab/pebble/profiles.txt`, using jq on that file.
hints:
  - "`curl -sS -m 10 --cacert ... -o ~/lab/pebble/dir.json https://localhost:14000/dir`"
  - "`jq -r '.meta.profiles | keys[]' FILE` prints the names."
setup: |
  curl -sS -m 5 -o /dev/null --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:14000/dir 2>/dev/null || nlab acme > /dev/null 2>&1
  mkdir -p /home/learner/lab/pebble
checks:
  - name: dir.json is Pebble's directory
    run: jq -r '.newOrder' /home/learner/lab/pebble/dir.json 2>&1
    expect: "https://localhost:14000/order-plz"
  - name: It names the renewalInfo endpoint
    run: jq -r '.renewalInfo' /home/learner/lab/pebble/dir.json 2>&1
    match: '^https://localhost:14000/.*renewalInfo$'
  - name: profiles.txt lists the profiles, one per line
    run: paste -sd, /home/learner/lab/pebble/profiles.txt 2>&1
    expect: "default,shortlived"
solution: |
  mkdir -p ~/lab/pebble
  curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o ~/lab/pebble/dir.json https://localhost:14000/dir
  jq -r '.meta.profiles | keys[]' ~/lab/pebble/dir.json > ~/lab/pebble/profiles.txt
```
