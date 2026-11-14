---
id: tls
title: TLS
summary: "Encrypt every connection with TLS. Make a certificate authority and a server certificate with openssl, start a server that only speaks TLS, and connect with redis-cli's --tls options. See what happens to a plain client, to one that doesn't trust the CA, and to one without a client certificate, then make client certificates optional and look at the session openssl negotiated."
minutes: 40
objectives:
  - Make a CA and a server certificate with the server's names in its subject alternative names
  - Run a server on a TLS port only, and connect to it with --tls, --cacert, --cert and --key
  - Explain tls-auth-clients, and what --insecure gives up
  - Name the settings that encrypt replication and the cluster bus
sources:
  - title: "TLS"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/security/encryption/
---

## Why TLS

Redis speaks plain text by default: passwords, keys and values cross the network as anyone on the path can read them. On a network you don't fully trust, between data centers, or wherever a rule asks for it, use **TLS**, which encrypts the connection and proves to the client that it reached the right server. A server certificate does the proving: it names the server and is signed by a **certificate authority**, a CA, that the client trusts.

## A certificate authority of your own

In production, certificates come from your organisation's CA. In this lab, make one with `openssl`. First the CA: a private key, and a certificate it signs itself:

```console runnable
$ rlab stop

$ rm -rf ~/lab/tls && mkdir -p ~/lab/tls && cd ~/lab/tls

$ openssl genrsa -out ca.key 2048 2> /dev/null

$ openssl req -x509 -new -key ca.key -sha256 -days 30 -subj '/CN=Lab CA' -out ca.crt
```

Then the server's key, a certificate request, and the certificate the CA signs from it. A client checks that the name it connected to is in the certificate's **subject alternative names**, so list every name clients use: here `localhost` and `127.0.0.1`:

```console runnable
$ openssl genrsa -out redis.key 2048 2> /dev/null

$ openssl req -new -key redis.key -subj '/CN=localhost' -out redis.csr

$ printf 'subjectAltName=DNS:localhost,IP:127.0.0.1\n' > san.ext

$ openssl x509 -req -in redis.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -sha256 -extfile san.ext -out redis.crt
Certificate request self-signature ok
subject=CN=localhost

$ openssl x509 -in redis.crt -noout -subject -issuer -ext subjectAltName
subject=CN=localhost
issuer=CN=Lab CA
X509v3 Subject Alternative Name: 
    DNS:localhost, IP Address:127.0.0.1

$ ls
ca.crt	ca.key	ca.srl	redis.crt  redis.csr  redis.key  san.ext
```

`ca.key` signs certificates: anyone who has it can make a server your clients will trust, so in real life it never leaves the CA. `redis.key` stays on the server, readable only by it. `ca.srl` is the serial number counter of the CA.

## A server that speaks TLS

`tls-port` opens a TLS port, and `port 0` closes the plain one, so the server only speaks TLS. It needs its certificate and key, and `tls-ca-cert-file`, the CA it trusts for client certificates:

```console runnable
$ rlab server 6400 --port 0 --tls-port 6401 --tls-cert-file ~/lab/tls/redis.crt --tls-key-file ~/lab/tls/redis.key --tls-ca-cert-file ~/lab/tls/ca.crt
server 6400

$ ss -ltn | grep -c ':640[01] '
2

$ grep 'Ready to accept' /var/lib/rlab/6400/log | cut -d ' ' -f 5-
01:11:17.879 * Ready to accept connections tls
```

Only 6401 listens, twice: on IPv4 and IPv6. A plain-text client can't talk to it:

```console runnable
$ redis-cli -p 6401 PING
Error: Connection reset by peer
```

`--tls` makes redis-cli speak TLS, and `--cacert` names the CA it trusts to sign the server's certificate. That's not enough yet:

```console runnable
$ redis-cli -p 6401 --tls --cacert ~/lab/tls/ca.crt PING
Error: Server closed the connection
```

`tls-auth-clients yes`, the default, makes the server ask every client for a certificate of its own, signed by the CA in `tls-ca-cert-file`. That's **mutual TLS**: each side proves who it is. Make a client certificate, and connect with it:

```console runnable
$ openssl genrsa -out app.key 2048 2> /dev/null

$ openssl req -new -key app.key -subj '/CN=app' -out app.csr

$ openssl x509 -req -in app.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -out app.crt 2> /dev/null

$ redis-cli -p 6401 --tls --cacert ~/lab/tls/ca.crt --cert ~/lab/tls/app.crt --key ~/lab/tls/app.key PING
PONG
```

## What the server saw

Each refused connection left a line in the server's log:

```console runnable
$ grep 'Error accepting' /var/lib/rlab/6400/log | sed 's/.*SSL routines::/SSL routines::/'
SSL routines::wrong version number (addr=127.0.0.1:34972 laddr=127.0.0.1:6401)
SSL routines::peer did not return a certificate (addr=127.0.0.1:34978 laddr=127.0.0.1:6401)
```

`wrong version number` is the plain-text client, whose bytes aren't a TLS handshake, and `peer did not return a certificate` the TLS client without a certificate.

## Client certificates optional

When clients log in with passwords, and only the encryption and the server's identity matter, make client certificates optional. The function `rtls` saves typing the four options of a client with a certificate:

```console runnable
$ rtls() { redis-cli -p 6401 --tls --cacert ~/lab/tls/ca.crt --cert ~/lab/tls/app.crt --key ~/lab/tls/app.key "$@"; }

$ rtls CONFIG GET tls-auth-clients
1) "tls-auth-clients"
2) "yes"

$ rtls CONFIG SET tls-auth-clients optional
OK

$ redis-cli -p 6401 --tls --cacert ~/lab/tls/ca.crt PING
PONG
```

A client must still trust the server's CA. Without `--cacert`, redis-cli checks the server's certificate against the system's CAs, which don't know the lab's CA. `--insecure` skips the check: the connection is encrypted, but the client can't tell whether it reached your server or an impostor, so never use it outside a test:

```console runnable
$ redis-cli -p 6401 --tls PING
Could not connect to Redis at 127.0.0.1:6401: SSL_connect failed: certificate verify failed

$ redis-cli -p 6401 --tls --insecure PING
PONG
```

## The session

`openssl s_client` opens a TLS connection by hand, and shows what was agreed:

```console runnable
$ openssl s_client -connect 127.0.0.1:6401 -CAfile ~/lab/tls/ca.crt < /dev/null 2> /dev/null | grep -E 'Protocol|Cipher is|Verify return'
New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
Protocol: TLSv1.3
Verify return code: 0 (ok)

$ rtls CONFIG GET tls-protocols
1) "tls-protocols"
2) ""

$ cd ~ && rlab stop
```

TLS 1.3, with an AES-256 cipher, and the server's certificate verified against the lab's CA. An empty `tls-protocols` allows TLS 1.2 and 1.3; set it to `TLSv1.3` to refuse older clients.

## Replication and the cluster bus

A TLS port covers clients. Two more settings cover the server's own connections:

- `tls-replication yes` makes a replica connect to its primary's TLS port, over TLS. A primary with `port 0` can only be replicated that way.
- `tls-cluster yes` makes the cluster bus use TLS, so gossip and failover votes are encrypted too.

Both use the node's own certificate and key, and the CA in `tls-ca-cert-file`, as server and as client.

```quiz
id: tls-san
question: "Why does the server certificate list localhost and 127.0.0.1 as subject alternative names?"
options:
  - "To encrypt both"
  - text: "A client checks that the name it connected to is in the certificate, so it must list every name clients use"
    correct: true
  - "The CA requires two names"
  - "For the cluster bus"
explain: "A client that connects to a name the certificate doesn't list refuses the server."
```

```quiz
id: tls-port0
question: "What does --port 0 --tls-port 6401 do?"
options:
  - "Picks a random plain port"
  - text: "Closes the plain-text port, so the server only speaks TLS, on 6401"
    correct: true
  - "Opens both 0 and 6401"
  - "Turns TLS off"
explain: "A plain client gets its connection closed."
```

```quiz
id: tls-mutual
question: "With tls-auth-clients yes, the default, what does a client need?"
options:
  - "Only the CA certificate"
  - text: "Its own certificate and key, signed by the CA in tls-ca-cert-file, besides trusting the server's CA"
    correct: true
  - "A password"
  - "Nothing more than --tls"
explain: "That's mutual TLS. optional makes the client certificate optional."
```

```quiz
id: tls-insecure
question: "What does redis-cli --insecure give up?"
options:
  - "Encryption"
  - text: "Checking the server's certificate, so it can't tell your server from an impostor"
    correct: true
  - "The password"
  - "Nothing"
explain: "The connection is still encrypted. Use it only in tests."
```

```quiz
id: tls-ca-key
question: "Which file must never leave the CA?"
options:
  - "ca.crt"
  - text: "ca.key: whoever has it can make certificates your clients trust"
    correct: true
  - "redis.crt"
  - "ca.srl"
explain: "ca.crt is public: clients need it to verify the server."
```

```quiz
id: tls-replication
question: "Clients use TLS, but replicas still replicate in plain text. Which setting fixes that?"
options:
  - "tls-auth-clients"
  - text: "tls-replication yes"
    correct: true
  - "tls-cluster yes"
  - "tls-protocols"
explain: "tls-cluster does the same for the cluster bus."
```

```task
id: tls-connect
title: Connect over TLS
goal: |
  A server on this machine only speaks TLS, on port 6401. It asks clients for a certificate. The CA's certificate, and a client certificate and key it signed, are in `~/certs`: `ca.crt`, `app.crt` and `app.key`. Read the key `secret` from it, and write its value into `~/secret.txt`.
setup: |
  rlab stop > /dev/null 2>&1
  rm -rf /home/learner/certs && mkdir -p /home/learner/certs && cd /home/learner/certs
  openssl genrsa -out ca.key 2048 2> /dev/null
  openssl req -x509 -new -key ca.key -sha256 -days 30 -subj '/CN=Lab CA' -out ca.crt
  openssl genrsa -out redis.key 2048 2> /dev/null
  openssl req -new -key redis.key -subj '/CN=localhost' -out redis.csr
  printf 'subjectAltName=DNS:localhost,IP:127.0.0.1\n' > san.ext
  openssl x509 -req -in redis.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -sha256 -extfile san.ext -out redis.crt 2> /dev/null
  openssl genrsa -out app.key 2048 2> /dev/null
  openssl req -new -key app.key -subj '/CN=app' -out app.csr
  openssl x509 -req -in app.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -out app.crt 2> /dev/null
  rlab server 6400 --port 0 --tls-port 6401 --tls-cert-file /home/learner/certs/redis.crt --tls-key-file /home/learner/certs/redis.key --tls-ca-cert-file /home/learner/certs/ca.crt > /dev/null
  redis-cli -p 6401 --tls --cacert ca.crt --cert app.crt --key app.key SET secret "over the wire" > /dev/null
  rm -f /home/learner/secret.txt
hints:
  - "`--tls --cacert ~/certs/ca.crt` makes redis-cli speak TLS and trust the CA."
  - "`--cert ~/certs/app.crt --key ~/certs/app.key` gives it a client certificate."
checks:
  - name: the file holds the value
    run: cat ~/secret.txt
    expect: over the wire
solution: |
  redis-cli -p 6401 --tls --cacert ~/certs/ca.crt --cert ~/certs/app.crt --key ~/certs/app.key GET secret > ~/secret.txt
```
