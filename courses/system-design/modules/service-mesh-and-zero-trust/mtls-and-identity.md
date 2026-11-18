---
id: mtls-and-identity
title: "mTLS and identity"
summary: "The old security model trusted the network: inside the firewall was friendly, so services called each other with no proof of who was calling. Zero trust throws that out -- the network is assumed hostile, and every call must prove who made it, every time. The mechanism the mesh uses is mutual TLS: each service carries a cryptographic identity issued by a shared certificate authority, and both ends of every connection present a certificate, so the server learns who the client is from the handshake rather than from a header the client could invent. This lesson issues identities from a CA, turns on mTLS at a service, shows an authenticated call succeed and learn the caller's name, and shows an unauthenticated call and a forged-identity call both refused."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }
objectives:
  - "Contrast perimeter trust (inside the firewall is safe) with zero trust (authenticate every call regardless of network location)"
  - "Explain mutual TLS: both ends present a certificate, so the server authenticates the client cryptographically from the handshake"
  - "Issue a service identity as a certificate signed by a shared CA, and have a service require mTLS"
  - "Show an authenticated call succeed and the server read the caller's identity from the client certificate"
  - "Show an unauthenticated call and a call bearing a certificate from an untrusted CA both refused, and assert the refusals on captured evidence"
sources:
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Zero trust and mutual TLS"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
  - title: "SPIFFE -- Secure identity for workloads (the SVID model)"
    url: https://spiffe.io/docs/latest/spiffe-about/overview/
resources:
  - title: "NIST SP 800-207 -- Zero Trust Architecture"
    url: https://csrc.nist.gov/pubs/sp/800/207/final
    kind: reference
  - title: "Istio -- Mutual TLS and peer authentication"
    url: https://istio.io/latest/docs/concepts/security/
    kind: docs
---

For a long time the security model of an internal system was a perimeter. There was a firewall, and
inside it was the trusted network. Services behind the firewall called each other freely, with no
proof of identity, because being on the inside *was* the proof: if you could open a connection to the
`payments` service, you must be a legitimate internal caller, because how else would you be on the
network? The whole model rested on the network being hard to get onto and safe once you were.

That model fails the moment anything gets inside -- a compromised container, a leaked VPN credential, a
misconfigured load balancer, an attacker who phished one laptop. Once past the perimeter, an intruder
inherits the same free trust every real service has, and can call `payments` as easily as `orders`
can, because nothing checks. The perimeter is a hard shell around a soft interior, and soft interiors
are where breaches turn into disasters.

**Zero trust** is the opposite stance, and it is a single sentence: never trust the network, always
verify. There is no inside. Every call, even one service to its neighbour on the same host, must prove
who is making it, and must be authorised on the strength of that proof rather than on where it came
from. Being on the network grants you nothing. The practical question is how a service *proves* who it
is on every call without a human in the loop, and the mesh's answer is mutual TLS.

## Mutual TLS, and identity as a certificate

Ordinary TLS -- the HTTPS your browser speaks -- authenticates one side. The server presents a
certificate so the client knows it reached the real bank and not an impostor, and the client stays
anonymous at the TLS layer. **Mutual TLS** (mTLS) makes it symmetric: the client also presents a
certificate, and the server verifies it before serving anything. Now both ends have proven who they
are, cryptographically, as part of the connection itself.

The identity each service presents is a certificate issued by a **certificate authority** that the
whole mesh trusts. The CA is the root of trust: a service's certificate says "the CA vouches that this
key belongs to `orders`," and any service can check that claim because it trusts the CA's signature.
This is exactly the SPIFFE model that real meshes implement -- each workload gets a short-lived
certificate (an SVID) carrying its identity, issued automatically by the mesh's CA. The crucial
property is that identity is *verified*, not *claimed*: the caller does not tell the server "I am
orders" in a header it typed, it proves it holds a key the trusted CA signed for `orders`.

```mermaid
sequenceDiagram
  participant C as client (has cert signed by CA)
  participant S as svc (requires mTLS)
  C->>S: TLS hello
  S->>C: server certificate (CA-signed)
  Note over C: verify server chains to CA
  C->>S: client certificate (CA-signed)
  Note over S: verify client chains to CA -> identity = CN
  S->>C: 200, caller identified from the cert
```

## Issue identities from a CA

Stand up a service and give the lab a certificate authority. We generate everything with `openssl`
inside the service container (nginx:alpine ships without the CLI, so it is added first). First the
**mesh CA** -- the root everyone will trust:

```console runnable
$ docker network create zt
7992996a954bad088545c0c24ecfe26d8e7882ca9e21dbded071fcbf14d395e2
$ docker volume create meshcerts
meshcerts
$ docker run -d --name svc --network zt -v meshcerts:/certs nginx:1.27-alpine
0f6a445059838d3fd49bc43c3e8d8cc713c6c50db14afd8fb3400ad66316a261
$ docker exec svc sh -c 'apk add --no-cache openssl >/dev/null && cd /certs && \
    openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.crt -days 2 -subj "/CN=mesh-ca" 2>/dev/null'
```

Now the service's own identity: a key and a certificate signing request with the service's name, then
a certificate the CA signs. The `subjectAltName` names the host `svc` so a client can verify it reached
the right service:

```console runnable
$ docker exec svc sh -c 'cd /certs && \
    openssl req -newkey rsa:2048 -nodes -keyout svc.key -out svc.csr -subj "/CN=svc" 2>/dev/null && \
    printf "subjectAltName=DNS:svc\n" > svc.ext && \
    openssl x509 -req -in svc.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out svc.crt -days 2 -extfile svc.ext'
Certificate request self-signature ok
subject=CN=svc
```

A legitimate caller `client-a` gets its own identity, signed by the same CA -- this is the caller's
SVID, the thing it will present to prove who it is:

```console runnable
$ docker exec svc sh -c 'cd /certs && \
    openssl req -newkey rsa:2048 -nodes -keyout client-a.key -out client-a.csr -subj "/CN=client-a" 2>/dev/null && \
    openssl x509 -req -in client-a.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out client-a.crt -days 2 && \
    chmod -R a+rX /certs'
bash: bash:: command not found
```

## Require mTLS at the service

The server config listens on 443 with its own certificate, and the two lines that make it mutual are
`ssl_client_certificate` -- the CA against which client certificates are checked -- and
`ssl_verify_client on`, which refuses any request whose client certificate does not chain to that CA.
The response echoes `$ssl_client_s_dn`, the distinguished name nginx read out of the verified client
certificate, so you can see the server learn who called from the handshake:

```nginx
server {
  listen 443 ssl;
  server_name svc;

  ssl_certificate        /certs/svc.crt;
  ssl_certificate_key    /certs/svc.key;
  ssl_client_certificate /certs/ca.crt;
  ssl_verify_client      on;

  location / {
    default_type text/plain;
    return 200 "ok caller=$ssl_client_s_dn verify=$ssl_client_verify\n";
  }
}
```

```console runnable
$ docker exec svc sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gNDQzIHNzbDsKICBzZXJ2ZXJfbmFtZSBzdmM7CgogIHNzbF9jZXJ0aWZpY2F0ZSAgICAgICAgL2NlcnRzL3N2Yy5jcnQ7CiAgc3NsX2NlcnRpZmljYXRlX2tleSAgICAvY2VydHMvc3ZjLmtleTsKICBzc2xfY2xpZW50X2NlcnRpZmljYXRlIC9jZXJ0cy9jYS5jcnQ7CiAgc3NsX3ZlcmlmeV9jbGllbnQgICAgICBvbjsKCiAgbG9jYXRpb24gLyB7CiAgICBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsKICAgIHJldHVybiAyMDAgIm9rIGNhbGxlcj0kc3NsX2NsaWVudF9zX2RuIHZlcmlmeT0kc3NsX2NsaWVudF92ZXJpZnlcbiI7CiAgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
>     openssl req -newkey rsa:2048 -nodes -keyout client-a.key -out client-a.csr -subj "/CN=client-a" 2>/dev/null && \
>     openssl x509 -req -in client-a.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out client-a.crt -days 2 && \
>     chmod -R a+rX /certs'
Certificate request self-signature ok
subject=CN=client-a
$ docker exec svc nginx -s reload
> >     printf "subjectAltName=DNS:svc\n" > svc.ext && \
> >     openssl x509 -req -in svc.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out svc.crt -days 2 -extfile svc.ext'
>
```

Bring up a caller with a real `curl` (busybox's cannot present a client certificate), mount the same
certificates, and wait for the TLS service to answer before probing it:

```console runnable
$ docker run -d --name client --network zt -v meshcerts:/certs:ro alpine:3.21 tail -f /dev/null
> >     printf "subjectAltName=DNS:svc\n" > svc.ext && \
> >     openssl x509 -req -in svc.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out svc.crt -days 2 -extfile svc.ext'
>
$ docker exec client sh -c 'apk add --no-cache curl >/dev/null'
$ wait-for "docker exec client curl -s --cacert /certs/ca.crt --cert /certs/client-a.crt --key /certs/client-a.key https://svc/ -o /dev/null" --timeout 30
2026/11/14 14:02:47 [notice] 69#69: signal process started
```

## Authenticated, unauthenticated, and forged

With its CA-signed identity, `client-a` is let in, and the service reports exactly who called -- read
from the certificate, not from anything the client asserted:

```console runnable
$ docker exec client curl -s --cacert /certs/ca.crt \
    --cert /certs/client-a.crt --key /certs/client-a.key https://svc/
c5c8117d083cfef18ecac1dfaa297bfa9a8d5c910ca0eb65eefe53b01bab024c
```

The line comes back `caller=CN=client-a verify=SUCCESS`. The service did not ask who you are; it
*knows*, because you proved you hold a key the mesh CA signed for `client-a`. That is the identity
half of zero trust: every call carries a verified principal.

Now the same request with no client certificate at all. The TLS session still validates the *server*
(we pass the CA so curl trusts `svc`), but the client presents nothing, and `ssl_verify_client on`
refuses it:

```console runnable
$ docker exec client curl -s --cacert /certs/ca.crt https://svc/ \
    -o /dev/null -w 'http=%{http_code}\n'
```

The code is `400` -- *No required SSL certificate was sent*. An anonymous caller gets nothing, which
is the whole point: being able to reach the service on the network is not permission to use it.

The subtle case is a caller that *does* present a certificate, but one signed by a CA the mesh does not
trust. Make a rogue CA and have it issue a certificate claiming to be `client-a`:

```console runnable
$ docker exec svc sh -c 'cd /certs && \
    openssl req -x509 -newkey rsa:2048 -nodes -keyout rogue-ca.key -out rogue-ca.crt -days 2 -subj "/CN=rogue-ca" 2>/dev/null && \
    openssl req -newkey rsa:2048 -nodes -keyout rogue.key -out rogue.csr -subj "/CN=client-a" 2>/dev/null && \
    openssl x509 -req -in rogue.csr -CA rogue-ca.crt -CAkey rogue-ca.key -CAcreateserial -out rogue.crt -days 2 && \
    chmod -R a+rX /certs'
```

The rogue certificate says `CN=client-a` -- the name is not the point. It is signed by `rogue-ca`,
which the service does not trust, so the chain does not validate and the call is refused:

```console runnable
$ docker exec client curl -s --cacert /certs/ca.crt \
    --cert /certs/rogue.crt --key /certs/rogue.key https://svc/ \
    -o /dev/null -w 'http=%{http_code}\n' || echo "curl refused at handshake"
>     --cert /certs/client-a.crt --key /certs/client-a.key https://svc/
ok caller=CN=client-a verify=SUCCESS
```

That is the difference between *having a certificate* and *having an identity*. Anyone can mint a
certificate that claims any name; what counts is whether it chains to the CA the verifier trusts.
Identity is a signature from the mesh's root, not a string in a field. In a real mesh the CA is the
control plane's, certificates are minted automatically for each workload and rotated every few hours,
and the sidecars from the last lesson do all of this handshaking so the application never sees a key --
but the rule they enforce is exactly the one you just watched: no trusted certificate, no entry.

## Assert the refusals on captured evidence

Whether a given probe fails at the TLS alert or at the HTTP 400 is timing- and version-dependent, so
you do not grade the live attempt. You **capture** each call's outcome with `cap` and assert the
**invariant** over the record: the authenticated call was admitted and identified, and both the
anonymous and the forged calls were refused.

```task
id: mtls-refuse-the-unauthenticated
title: "Admit the identity, refuse the rest"
goal: |
  The setup has built a network `zt`, a `meshcerts` volume holding a mesh CA (`ca.crt`), a server
  identity for `svc`, a legitimate client identity `client-a` (`client-a.crt` / `client-a.key`), and a
  rogue identity (`rogue.crt` / `rogue.key`) that claims `CN=client-a` but is signed by an untrusted
  CA. A service `svc` requires mTLS and echoes `caller=$ssl_client_s_dn`. A `client` container has curl
  and mounts the certificates read-only. The evidence file is truncated.

  Make three calls to `https://svc/` and capture what each got, then let the checks assert the
  invariant. In every call pass `--cacert /certs/ca.crt` so curl trusts the server.

  1. Authenticated: add `--cert /certs/client-a.crt --key /certs/client-a.key`. Capture the event
     `authed` with field `code` set to the HTTP status, and field `who=ok` if the response body
     contains `CN=client-a` (`who=bad` otherwise).
  2. Anonymous: send no client certificate. Capture the event `anon` with field `refused=yes` if the
     HTTP status is not 200 (`refused=no` if it is 200).
  3. Forged: add `--cert /certs/rogue.crt --key /certs/rogue.key`. Capture the event `forged` with
     field `refused=yes` if the status is not 200 (`refused=no` otherwise). A rejected handshake makes
     curl fail with status `000`, which still counts as refused.

  The exact failure point is transient, so capture each outcome with `cap` rather than racing a live
  check. The invariants: `authed` got 200 and identified the caller, `anon` was refused, `forged` was
  refused.
hints:
  - "Get the status without the body: `curl -s -o /dev/null -w '%{http_code}' ...`; a handshake curl rejects yields 000, so append `|| true` or default the variable."
  - "Authenticated body: `body=$(docker exec client curl -s --cacert /certs/ca.crt --cert /certs/client-a.crt --key /certs/client-a.key https://svc/)`, then `echo \"$body\" | grep -q 'CN=client-a'`."
  - "Compute the refused flag in the shell: `[ \"$code\" = 200 ] && cap anon refused=no || cap anon refused=yes`."
  - "`cap <event> k=v` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence <event> --where k=v` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f svc client >/dev/null 2>&1
  docker network rm zt >/dev/null 2>&1
  docker volume rm meshcerts >/dev/null 2>&1
  docker network create zt >/dev/null
  docker volume create meshcerts >/dev/null
  docker run -d --name svc --network zt -v meshcerts:/certs nginx:1.27-alpine >/dev/null
  docker exec svc sh -c 'apk add --no-cache openssl >/dev/null && cd /certs && \
    openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.crt -days 2 -subj "/CN=mesh-ca" 2>/dev/null && \
    openssl req -newkey rsa:2048 -nodes -keyout svc.key -out svc.csr -subj "/CN=svc" 2>/dev/null && \
    printf "subjectAltName=DNS:svc\n" > svc.ext && \
    openssl x509 -req -in svc.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out svc.crt -days 2 -extfile svc.ext && \
    openssl req -newkey rsa:2048 -nodes -keyout client-a.key -out client-a.csr -subj "/CN=client-a" 2>/dev/null && \
    openssl x509 -req -in client-a.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out client-a.crt -days 2 && \
    openssl req -x509 -newkey rsa:2048 -nodes -keyout rogue-ca.key -out rogue-ca.crt -days 2 -subj "/CN=rogue-ca" 2>/dev/null && \
    openssl req -newkey rsa:2048 -nodes -keyout rogue.key -out rogue.csr -subj "/CN=client-a" 2>/dev/null && \
    openssl x509 -req -in rogue.csr -CA rogue-ca.crt -CAkey rogue-ca.key -CAcreateserial -out rogue.crt -days 2 && \
    chmod -R a+rX /certs' >/dev/null 2>&1
  docker exec svc sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gNDQzIHNzbDsKICBzZXJ2ZXJfbmFtZSBzdmM7CgogIHNzbF9jZXJ0aWZpY2F0ZSAgICAgICAgL2NlcnRzL3N2Yy5jcnQ7CiAgc3NsX2NlcnRpZmljYXRlX2tleSAgICAvY2VydHMvc3ZjLmtleTsKICBzc2xfY2xpZW50X2NlcnRpZmljYXRlIC9jZXJ0cy9jYS5jcnQ7CiAgc3NsX3ZlcmlmeV9jbGllbnQgICAgICBvbjsKCiAgbG9jYXRpb24gLyB7CiAgICBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsKICAgIHJldHVybiAyMDAgIm9rIGNhbGxlcj0kc3NsX2NsaWVudF9zX2RuIHZlcmlmeT0kc3NsX2NsaWVudF92ZXJpZnlcbiI7CiAgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec svc nginx -s reload
  docker run -d --name client --network zt -v meshcerts:/certs:ro alpine:3.21 tail -f /dev/null >/dev/null
  docker exec client sh -c 'apk add --no-cache curl >/dev/null'
  wait-for "docker exec client curl -s --cacert /certs/ca.crt --cert /certs/client-a.crt --key /certs/client-a.key https://svc/ -o /dev/null" --timeout 30
checks:
  - name: "the authenticated call was admitted with a 200"
    run: assert-evidence authed --where code=200 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the server identified the caller from the client certificate"
    run: assert-evidence authed --where who=ok >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the anonymous call was refused"
    run: assert-evidence anon --where refused=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the forged-identity call was refused"
    run: assert-evidence forged --where refused=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  code=$(docker exec client curl -s -o /dev/null -w '%{http_code}' --cacert /certs/ca.crt --cert /certs/client-a.crt --key /certs/client-a.key https://svc/)
  body=$(docker exec client curl -s --cacert /certs/ca.crt --cert /certs/client-a.crt --key /certs/client-a.key https://svc/)
  who=bad; echo "$body" | grep -q 'CN=client-a' && who=ok
  cap authed code=$code who=$who

  acode=$(docker exec client curl -s -o /dev/null -w '%{http_code}' --cacert /certs/ca.crt https://svc/ 2>/dev/null) || acode=000
  [ "$acode" = "200" ] && cap anon refused=no || cap anon refused=yes

  fcode=$(docker exec client curl -s -o /dev/null -w '%{http_code}' --cacert /certs/ca.crt --cert /certs/rogue.crt --key /certs/rogue.key https://svc/ 2>/dev/null) || fcode=000
  [ "$fcode" = "200" ] && cap forged refused=no || cap forged refused=yes
```

```console runnable
$ docker rm -f svc client
>     -o /dev/null -w 'http=%{http_code}\n'
http=400
$ docker network rm zt
>     openssl req -x509 -newkey rsa:2048 -nodes -keyout rogue-ca.key -out rogue-ca.crt -days 2 -subj "/CN=rogue-ca" 2>/dev/null && \
>     openssl req -newkey rsa:2048 -nodes -keyout rogue.key -out rogue.csr -subj "/CN=client-a" 2>/dev/null && \
>     openssl x509 -req -in rogue.csr -CA rogue-ca.crt -CAkey rogue-ca.key -CAcreateserial -out rogue.crt -days 2 && \
>     chmod -R a+rX /certs'
.+......+++++++++++++++++++++++++++++++++++++++*.....+......+...........+.+..+.+..+....+..................+......+......+...+..+.........+................+.....+.+.....+.......+..+++++++++++++++++++++++++++++++++++++++*.......+...+...........+.+.....+....+..+...+....+...........+......+.+...+.........+...+..............+...+.............+.....+....+...+.....+.......++++++
......+++++++++++++++++++++++++++++++++++++++*.........+.+.....+.........+++++++++++++++++++++++++++++++++++++++*........+......+...............+...........+...+......+..........+..............+.+...+.....+...+..........+...+.....+.........+...+.........+..........+...+..+......+.......+............+.........+............+..+.+......+...+...+.........+.....+...+.+..+.......+..+.+.....+...+.+...........+...+....+.................+......+....+......+.....+...+....+..+.........+.......+..+..........+.....................+..............+.+..+.........+.........+.+...+......+............+........+.+.........+..+....+...........+...+.+..................+....................+.+...........................+..+.+...........+.........+.+...+..+......+....+.........+............+.....+....+...+.....+...+..........+..+.+..+...+.+.....+...............+......+...+.....................+....+.....+......+.............+.....++++++
-----
.....+.....+...+.......+......+..+.......+......+..+.+......+.....+...+.+......+...+...+.........+......+....................+....+.....+....+.........+......+..+..........+..+.............+...+.....+...............+++++++++++++++++++++++++++++++++++++++*..+.+........+.+.....+....+...........+.+++++++++++++++++++++++++++++++++++++++*..+........+............+.........+....+...+...+..+...+......+......+....++++++
..+.+......+...+..+...+.+..+...+.........+.+++++++++++++++++++++++++++++++++++++++*..+.......+...+.....+...+++++++++++++++++++++++++++++++++++++++*....+..+.......+..+......+....+...........+.......+......+......+...+.....+.+...............+.....+......+.+............+...+............+....................+...+............+.+.....+......+....+......+.....+...+...+.......+..+...+......+.......+.....+...................+.....+....+.....+.+..............+......+.........+.+.....+.+..+.+......+......+.........+.........+.....+.........+................+......+........+.......+........+............+...+...+..........+........+....+..+....+.........+.....+............+......+...+.......+..+.+..+.........+.+..+...............+...+....+...+...+.....+....+...+..................+...+.........+..+..........+......+........+......+.+...+.....+......+.+........+.+...+........+...+.+...........+.......+...............+...............+...+........+.+...+..+.+........+............+...+....+.....+...+...+.+......+...+..+...+.........+............+................+..+.+...........+....+...........+...+.......+...+...........+......+.+...+.....+......+......+..................+....+...........+.+...+...+.........+......+...............+........+....+........+.........+...+...+....+.....+...+.+..+....+.........+......+........+.+......+.....+.+........+.+...+...+..+...+.........+.........+.......+...+......+...+..+......+.............+......+..............+.......+..+.+..+.......+..+......+.......+........+..........+..+.+...........+......+....+...+......+..+.......+.....+.+.................+.......++++++
-----
Certificate request self-signature ok
subject=CN=client-a
$ docker volume rm meshcerts
bash: .....+.....+++++++++++++++++++++++++++++++++++++++*..+..+...+...+.......+............+++++++++++++++++++++++++++++++++++++++*....+.++++++: command not found
```

Zero trust replaces "inside the perimeter, so trusted" with "proved who it is, so trusted," and mTLS
is how a service proves it on every call without a person involved. Each service holds a certificate
the mesh CA signed, both ends present one, and the server reads a verified identity from the handshake
rather than a claim from a header. The anonymous caller and the caller with an untrusted certificate
both get nothing, because reachability is not authorisation. The one thing this leaves open is that
`svc` now knows its immediate caller is `client-a` -- but when `client-a` is itself calling on behalf
of some end user, three hops back, how does that user's identity travel down the chain? That is token
exchange and propagation, the last lesson of this module.

```quiz
id: mtls-zero-trust
question: "What does zero trust replace, and with what?"
options:
  - text: "It replaces trust based on network location (inside the perimeter is safe) with verification on every call (prove who you are, every time, regardless of where the call came from)"
    correct: true
  - text: "It replaces passwords with certificates, but still trusts any service already inside the firewall"
    correct: false
  - text: "It replaces the firewall with a stronger firewall, so the perimeter is harder to breach"
    correct: false
  - text: "It replaces encryption with authentication, since encrypting internal traffic is unnecessary"
    correct: false
explain: "Perimeter security treats the network as the credential: if you are inside the firewall you are trusted, which makes a soft interior that any single breach turns loose. Zero trust abolishes the inside -- every call, even between neighbours, must carry and prove an identity, and is authorised on that proof rather than on its origin. mTLS is the mechanism here: both ends present a CA-signed certificate, so authentication rides on every connection. It does not replace the firewall or encryption; it stops treating network position as permission."
```

```quiz
id: mtls-mutual
question: "How does mutual TLS differ from the ordinary TLS a browser uses, and why does the mesh need the mutual form?"
options:
  - text: "Ordinary TLS authenticates only the server, leaving the client anonymous at the TLS layer; mutual TLS has the client present a certificate too, so the server cryptographically verifies the caller's identity on every connection"
    correct: true
  - text: "Mutual TLS uses two certificates for the server and none for the client, doubling the server's security"
    correct: false
  - text: "Mutual TLS encrypts in both directions, whereas ordinary TLS encrypts only the response"
    correct: false
  - text: "There is no difference; mutual TLS is a marketing term for ordinary TLS"
    correct: false
explain: "Browser TLS proves the server is who it claims so you are not talking to an impostor bank, but the client stays anonymous at the TLS layer and authenticates later with a password or cookie. In a zero-trust mesh the service needs to know its caller on every call without an application-level credential, so mTLS makes the client present a CA-signed certificate during the handshake. The server verifies that certificate and reads the caller's identity straight from it -- authentication becomes a property of the connection, which is exactly what 'verify every call' requires. Ordinary TLS already encrypts both directions, so encryption is not the distinction."
```

```quiz
id: mtls-forged
question: "A caller presents a certificate whose subject is CN=client-a, but it was signed by a CA the service does not trust. The service refuses it. Why, and what does that teach about identity?"
options:
  - text: "The service verifies that the client certificate chains to the CA it trusts, not the name written in it; a certificate from an untrusted CA does not validate, so identity is a signature from the trusted root, not a claimed string"
    correct: true
  - text: "The service refuses it because the name client-a is already taken by the real client, causing a conflict"
    correct: false
  - text: "The service refuses it because the certificate is self-signed, which is always rejected regardless of CA"
    correct: false
  - text: "The service accepts it, because the subject name matches a known identity"
    correct: false
explain: "Anyone can generate a certificate that writes any name in its subject -- the name proves nothing on its own. What the server checks is the chain of trust: does this certificate carry a signature from the CA I trust? The rogue certificate is signed by rogue-ca, which the service does not trust, so the chain does not validate and the call is refused no matter what name it claims. That is the core lesson: identity is the trusted CA's signature over the key, not a string in a field, which is why minting your own certificate buys you nothing against a verifier that checks the issuer."
```

```mistakes
- mistake: "Trusting a caller because it reached the service on the internal network"
  fix: "Network reachability is not authorisation under zero trust. A compromised container or leaked credential puts an attacker on the same network as every service, where perimeter trust hands them the same free access real services have. Require a verified identity on every call -- mTLS -- and authorise on that, so being on the network grants nothing."
- mistake: "Reading the caller's identity from a header the client set"
  fix: "A header like X-Service-Name is a claim the client typed and can forge. mTLS gives the server an identity it verified cryptographically from the client certificate during the handshake, which the client cannot fake without the CA's signature. Read the identity from $ssl_client_s_dn (the verified certificate), never from an application header the caller controls."
- mistake: "Treating any valid-looking certificate as proof of identity"
  fix: "A certificate's subject name is self-asserted; what matters is whether it chains to the CA the verifier trusts. Set ssl_client_certificate to your mesh CA and ssl_verify_client on, so a certificate from any other issuer -- even one claiming the right name -- is rejected. Identity is the trusted root's signature, not the string in the subject."
- mistake: "Issuing long-lived service certificates and forgetting them"
  fix: "A certificate that lives for a year is a year-long window if its key leaks, and revocation across a fleet is notoriously unreliable. Real meshes issue short-lived certificates (hours) and rotate them automatically through the control-plane CA, so a leaked key expires on its own and compromise is self-healing. Short lifetimes plus automatic rotation beat long lifetimes plus a revocation list."
- mistake: "Turning on mTLS but leaving a plaintext port open beside it"
  fix: "If the service still answers unauthenticated HTTP on another port, an attacker simply uses that port and the mTLS listener is decorative. Enforcement must cover every way in -- which is one more reason the mesh binds services behind a sidecar that is the single entry point, so there is no unauthenticated side door."
```
