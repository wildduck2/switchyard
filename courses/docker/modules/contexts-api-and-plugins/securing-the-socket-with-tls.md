---
id: securing-the-socket-with-tls
title: Protecting a remote daemon with TLS
summary: "Some tools cannot use SSH and need the daemon on a TCP port. Unprotected, that port gives root on the host to anyone who reaches it. Learn to make a small certificate authority, give the daemon a server certificate and each client its own, and connect with flags, variables or a context, reading the errors that each missing piece produces."
minutes: 34
objectives:
  - Explain what an unprotected TCP socket exposes, and when SSH is the simpler choice
  - Create a CA, a server certificate and a client certificate with openssl
  - Configure the daemon for mutual TLS and connect to it with flags, environment variables and a context
sources:
  - title: Protect the Docker daemon socket
    url: https://docs.docker.com/engine/security/protect-access/
  - title: Configure remote access for Docker daemon
    url: https://docs.docker.com/engine/daemon/remote-access/
resources:
  - title: "openssl-x509(1)"
    url: https://docs.openssl.org/master/man1/openssl-x509/
    kind: reference
    note: "Signing requests with a CA and adding extensions."
  - title: Docker daemon attack surface
    url: https://docs.docker.com/engine/security/#docker-daemon-attack-surface
    kind: docs
    note: "Why access to the API is access to the host."
---

## A TCP socket is root on the network

The Engine API can listen on TCP as well as on its Unix socket: `-H tcp://0.0.0.0:2375`, or `"hosts"` in daemon.json. Without TLS, anyone who reaches that port can do what the docker group can, which [[engine-administration]] showed is root on the host, without a password. Scanners look for port 2375 on the internet all day.

Engine 29 still allows it, reluctantly:

```console runnable
$ sandbox-dockerd logs 30 | grep -o 'msg="[^"]*"' | head -3
msg="Binding to an IP address without --tlsverify is deprecated. Startup is intentionally being slowed down to show this message"
msg="Please consider generating tls certificates with client validation to prevent exposing unauthenticated root access to your network"
msg="You can override this by explicitly specifying '--tls=false' or '--tlsverify=false'"
```

The daemon waits 15 seconds before it starts, and the log adds that support for it will be removed.

"Slowed down" is measurable, and so is the threat in the notice. Restarting node2's daemon twice,
once configured for mutual TLS and once with a plain TCP address:

```sh
# with tlsverify and tcp://0.0.0.0:2376 in daemon.json
time sudo sandbox-dockerd restart
# with tcp://0.0.0.0:2375 and no tlsverify
time sudo sandbox-dockerd restart
sandbox-dockerd logs 40 | grep -o 'msg="[^"]*"' | grep -i deprecat
```

```console
restart with tlsverify took 4s
restart with tcp and NO tls took 20s
msg="[DEPRECATION NOTICE]: API is accessible on http://0.0.0.0:2375 without encryption.\n         Access to the remote API is equivalent to root access on the host. Refer\n         to the 'Docker daemon attack surface' section in the documentation for\n         more information: https://docs.docker.com/go/attack-surface/\nIn future versions this will be a hard failure preventing the daemon from starting! Learn more at: https://docs.docker.com/go/api-security/"
```

Four seconds against twenty, on the same daemon with the same storage: the sixteen-second
difference is the deliberate delay. It is a design choice worth recognising - the daemon cannot
refuse to start without breaking existing setups, so it makes the configuration annoying instead
and says why.

The last sentence of the notice is the part to plan around: *In future versions this will be a hard
failure preventing the daemon from starting!* A host configured this way is not just insecure, it
is scheduled to stop booting its daemon.

Two ways to reach a daemon safely from elsewhere:

- **SSH**, from the previous lesson: nothing new listens, and the accounts and keys you already manage decide who gets in. Prefer it.
- **Mutual TLS** on port 2376: the daemon proves who it is with a server certificate, and each client with a client certificate signed by a CA the daemon trusts. It suits tools that speak TCP but not SSH.

```diagram mutual-tls
One CA signs a server certificate for node2 and a client certificate for each client; each side checks the other's against the CA.
```

```quiz
id: tls-startup-delay
question: "The same daemon restarts in 4 seconds configured for mutual TLS on 2376, and 20 seconds with a plain `tcp://0.0.0.0:2375`. What is the extra sixteen seconds?"
options:
  - text: "A deliberate delay the daemon adds so the deprecation notice is noticed: \"Startup is intentionally being slowed down to show this message\""
    correct: true
  - text: "The cost of binding a second address, which TLS avoids by reusing the socket"
    why: "Both configurations bind a TCP address. Binding is not what takes sixteen seconds."
  - text: "Certificate parsing, which the TLS run does once and caches"
    why: "The TLS run is the *fast* one. The slow run has no certificates to parse."
  - text: "A scan for other daemons on the port, done only when TLS is off"
    why: "No such scan exists; the daemon's own log says what the pause is for."
explain: "The daemon cannot refuse to start without breaking existing setups, so it makes the configuration annoying and says why - and `--tls=false` explicitly overrides the slowdown. The notice's last sentence is the part to plan around: \"In future versions this will be a hard failure preventing the daemon from starting!\""
```

## A CA and two certificates

Everything here is made on node1 with openssl. The CA's key signs certificates, so it stays where you made it; node2 gets the CA's certificate, never its key.

```sh runnable
mkdir -p /home/learner/lab/tls && cd /home/learner/lab/tls
# the CA: a key, and a certificate that may sign others
openssl genrsa -out ca-key.pem 4096
openssl req -new -x509 -days 365 -sha256 -key ca-key.pem -out ca.pem -subj "/CN=lab CA" \
  -addext "keyUsage=critical,keyCertSign,cRLSign"
# node2's server certificate, valid for the name clients use
openssl genrsa -out server-key.pem 4096
openssl req -new -sha256 -key server-key.pem -out server.csr -subj "/CN=node2"
printf 'subjectAltName = DNS:node2\nextendedKeyUsage = serverAuth\n' > server.cnf
openssl x509 -req -days 365 -sha256 -in server.csr -CA ca.pem -CAkey ca-key.pem \
  -CAcreateserial -out server-cert.pem -extfile server.cnf
# a client certificate
openssl genrsa -out key.pem 4096
openssl req -new -sha256 -key key.pem -out client.csr -subj "/CN=node1"
echo 'extendedKeyUsage = clientAuth' > client.cnf
openssl x509 -req -days 365 -sha256 -in client.csr -CA ca.pem -CAkey ca-key.pem \
  -CAcreateserial -out cert.pem -extfile client.cnf
chmod 0400 ca-key.pem server-key.pem key.pem
```

That leaves six files, three of them keys that nothing else may read:

```console runnable
$ ls -l *.pem
-r--------   3272   ca-key.pem
-rw-r--r--   1822   ca.pem
-rw-r--r--   1801   cert.pem
-r--------   3272   key.pem
-rw-r--r--   1826   server-cert.pem
-r--------   3272   server-key.pem
```

The three certificates differ only in their extensions, and those extensions are the whole design. Read them back rather than trusting the recipe:

```console runnable
$ for f in ca server-cert cert; do openssl x509 -in $f.pem -noout -subject -issuer \
    -ext keyUsage,extendedKeyUsage,subjectAltName,basicConstraints; done
subject=CN=lab CA
issuer=CN=lab CA
X509v3 Basic Constraints: critical
    CA:TRUE
X509v3 Key Usage: critical
    Certificate Sign, CRL Sign
subject=CN=node2
issuer=CN=lab CA
X509v3 Subject Alternative Name:
    DNS:node2
X509v3 Extended Key Usage:
    TLS Web Server Authentication
subject=CN=node1
issuer=CN=lab CA
X509v3 Extended Key Usage:
    TLS Web Client Authentication
```

The CA is its own issuer - that is what self-signed means - and it is the only one of the three with `CA:TRUE`. The other two share an issuer, `CN=lab CA`, and differ in one line: `TLS Web Server Authentication` against `TLS Web Client Authentication`. Only node2's carries a `subjectAltName`.

Three details decide whether this works later:

- **`subjectAltName`** lists every name and address clients will use. A client that connects by IP to a certificate with only `DNS:node2` fails; add `IP:10.0.0.12` when you need it.
- **`extendedKeyUsage`** makes a certificate a server's or a client's. The daemon refuses the server certificate when a client offers it.
- **`keyUsage` on the CA.** The Docker docs' recipe leaves it out, and the Go client accepts that, but Python 3.13 and later reject such a CA: `CA cert does not include key usage extension`.

The middle one is easy to check, and so are the daemon's other refusals. With node2 configured for
mutual TLS, these are the four ways to get it wrong:

```sh runnable
curl -sk --max-time 5 -o /dev/null https://node2:2376/_ping; echo "curl exit: $?"
docker -H tcp://node2:2376 info -f '{{.Name}}'
docker -H tcp://node2:2376 --tlsverify --tlscacert ca.pem --tlscert server-cert.pem --tlskey server-key.pem info
docker -H tcp://node2:2376 --tlsverify --tlscacert ca.pem --tlscert other-cert.pem --tlskey other-key.pem info
```

```console
curl exit: 56
Error response from daemon: Client sent an HTTP request to an HTTPS server.
the server probably has client authentication (--tlsverify) enabled; check your TLS client certification settings: Get "https://node2:2376/v1.56/info": remote error: tls: bad certificate
error during connect: Get "https://node2:2376/v1.56/info": remote error: tls: certificate required
```

Read them as four different failures, because they are:

- **No client certificate**, with `curl -k` skipping verification of the server: exit `56`, which
  curl uses for a failure receiving data. The handshake got far enough for the server to ask for a
  certificate and then end the connection.
- **No TLS at all.** `Client sent an HTTP request to an HTTPS server` - the daemon is speaking TLS
  on that port and the client sent plaintext.
- **The server's own certificate offered as a client certificate.** `remote error: tls: bad
  certificate`, sent by the *server*, is the daemon rejecting it: that certificate carries
  `extendedKeyUsage = serverAuth`, so it cannot act as a client even though the CA signed it and
  the key matches. This is the bullet above, measured.
- **A certificate from a different CA.** `tls: certificate required` - from the daemon's point of
  view no acceptable certificate was offered at all, because the one presented was not signed by
  the CA it was told to trust.

Every one of these is the daemon refusing a connection, which is what hardening looks like from the
outside: a short, unhelpful-looking error and no access.

```quiz
id: tls-eku-server-as-client
question: "A client offers node2's own `server-cert.pem` and `server-key.pem` as its client certificate. The CA signed it and the key matches, yet the daemon answers `remote error: tls: bad certificate`. Why?"
options:
  - text: "That certificate carries `extendedKeyUsage = serverAuth`, so it is not valid as a client certificate however correctly it was signed"
    correct: true
  - text: "A certificate may only be used by the host named in its CN, and the CN is node2"
    why: "The name is checked against what the *client* connects to, not against who presents a client certificate."
  - text: "The server will not accept a copy of its own certificate, as a loop-prevention measure"
    why: "There is no such rule. Any certificate with `clientAuth` signed by the trusted CA is accepted, including one made on the same machine."
  - text: "The key was `chmod 0400`, so the client could not read it"
    why: "An unreadable key gives a local error before any handshake, not a refusal from the server."
explain: "Three fields decide whether this setup works: `extendedKeyUsage` separates server certificates from client ones, `subjectAltName` must list every name *or address* clients use - a client connecting by IP to a `DNS:node2`-only certificate fails - and `keyUsage` on the CA, which Docker's own recipe omits and Python 3.13 rejects with `CA cert does not include key usage extension`."
```

## The daemon's side

Copy the CA certificate and node2's certificate and key to node2, and tell the daemon to require client certificates. `/etc/docker` belongs to root, so the files land in your home on node2 first, and `sudo` moves them in and hands them to root:

```sh runnable
scp ca.pem server-cert.pem server-key.pem node2:
ssh node2 'sudo mkdir -p /etc/docker/tls && sudo mv ca.pem server-cert.pem server-key.pem /etc/docker/tls/ && sudo chown root:root /etc/docker/tls/*'
```

```json
{
  "hosts": ["unix:///var/run/docker.sock", "tcp://0.0.0.0:2376"],
  "registry-mirrors": ["http://mirror:5000"],
  "tlsverify": true,
  "tlscacert": "/etc/docker/tls/ca.pem",
  "tlscert": "/etc/docker/tls/server-cert.pem",
  "tlskey": "/etc/docker/tls/server-key.pem"
}
```

Keep the Unix socket in `hosts`, or local commands on node2 stop working. `tlsverify` is the setting that matters: `tls` alone encrypts but accepts any client. On a systemd host, the `-H fd://` in `docker.service` conflicts with `hosts`, as [[engine-administration]] showed, so set the TCP address in a drop-in instead. Then restart node2's daemon.

```quiz
id: tls-certificate-required
question: "Two of the four failures in this lesson differ by one word: `tls: bad certificate` and `tls: certificate required`. What distinguishes them?"
options:
  - text: "`bad certificate` means a certificate was offered and rejected on its contents; `certificate required` means nothing acceptable was offered at all, which is what a certificate from the wrong CA looks like to the daemon"
    correct: true
  - text: "`bad certificate` comes from the client and `certificate required` from the server"
    why: "Both are `remote error:` - sent by the server. That prefix is how you can tell."
  - text: "`certificate required` means the daemon has `tlsverify` off and wants it on"
    why: "With `tlsverify` off the daemon would accept the connection. The demand for a certificate is `tlsverify` working."
  - text: "They are the same refusal, reported differently by different client versions"
    why: "They are produced by two different client configurations against one daemon in this lesson."
explain: "A certificate signed by an untrusted CA cannot be evaluated against the CA the daemon was told to trust, so from the daemon's side the client presented nothing usable. `curl -k` with no certificate at all ends differently again, as exit 56, because the server asks and then closes."
```

## The client's side

The client needs the CA certificate, to trust node2, and its own certificate and key. Three ways to hand them over:

```sh
# flags, for one command
docker -H tcp://node2:2376 --tlsverify --tlscacert ca.pem --tlscert cert.pem --tlskey key.pem info

# variables; the files must be called ca.pem, cert.pem and key.pem,
# in DOCKER_CERT_PATH or ~/.docker
DOCKER_HOST=tcp://node2:2376 DOCKER_TLS_VERIFY=1 DOCKER_CERT_PATH=/home/learner/lab/tls docker info

# a context, which copies the files into ~/.docker/contexts/tls
docker context create node2-tls \
  --docker "host=tcp://node2:2376,ca=/home/learner/lab/tls/ca.pem,cert=/home/learner/lab/tls/cert.pem,key=/home/learner/lab/tls/key.pem"
```

All three work, and the lesson is more convincing once you have seen the successful call rather
than only the failures:

```sh runnable
docker --context node2-tls info -f 'Name={{.Name}} ServerVersion={{.ServerVersion}} Containers={{.Containers}} Driver={{.Driver}}'
docker -H tcp://node2:2376 --tlsverify --tlscacert ca.pem --tlscert cert.pem --tlskey key.pem info -f '{{.Name}}'
DOCKER_HOST=tcp://node2:2376 DOCKER_TLS_VERIFY=1 DOCKER_CERT_PATH=/home/learner/lab/tls docker info -f '{{.Name}}'
```

```console
Name=node2 ServerVersion=29.8.1 Containers=2 Driver=overlayfs
node2
node2
```

```console runnable
$ docker context ls --format '{{.Name}}  {{.DockerEndpoint}}'
default  unix:///var/run/docker.sock
node2-tls  tcp://node2:2376
$ docker context inspect node2-tls -f '{{json .Endpoints.docker}}'
{"Host":"tcp://node2:2376","SkipTLSVerify":false}
$ find ~/.docker/contexts/tls -type f
~/.docker/contexts/tls/9b90b955ae84.../docker/ca.pem
~/.docker/contexts/tls/9b90b955ae84.../docker/key.pem
~/.docker/contexts/tls/9b90b955ae84.../docker/cert.pem
```

The three files were **copied** there, not referenced - `md5sum` of the original `ca.pem` and the stored one gives one hash for both - so `~/lab/tls` can be moved or deleted and the context keeps working. The directory is named for a hash of the context's name, and `docker context rm node2-tls` takes the copies with it. Since those copies include a key that is root on node2, `~/.docker` deserves the same care as the lab directory.

`Name=node2` is the whole point: this is node1's CLI reporting node2's daemon, over a socket that
is open to the network and still refuses everyone without a certificate from the right CA. The
three forms are interchangeable - the context is only a stored copy of the same four values, which
is why it is worth preferring for anything you will type twice.

Each missing piece has its own error, measured on your nodes:

| What is wrong | What the client says |
| --- | --- |
| No TLS on the client | `Client sent an HTTP request to an HTTPS server.` |
| No client certificate, or one from another CA | `remote error: tls: certificate required` |
| A name not in the server's certificate | `x509: cannot validate certificate for 172.21.0.3 because it doesn't contain any IP SANs` |
| The wrong CA certificate on the client | `x509: certificate signed by unknown authority` |

The last two are worth seeing whole, because the first half of each line is the same and the diagnosis is in the tail:

```console runnable
$ docker -H tcp://172.19.0.4:2376 --tlsverify --tlscacert ca.pem --tlscert cert.pem --tlskey key.pem info
error during connect: Get "https://172.19.0.4:2376/v1.56/info": tls: failed to verify certificate: x509: cannot validate certificate for 172.19.0.4 because it doesn't contain any IP SANs
$ docker -H tcp://node2:2376 --tlsverify --tlscacert other/ca.pem --tlscert cert.pem --tlskey key.pem info
error during connect: Get "https://node2:2376/v1.56/info": tls: failed to verify certificate: x509: certificate signed by unknown authority
```

Both say `tls: failed to verify certificate`, and both are the *client* refusing - no `remote error:` prefix, so node2 never got a say. The first is the `subjectAltName` bullet from earlier, reached by connecting to the same daemon by address instead of by name: `DNS:node2` does not cover `172.19.0.4`, and the phrase to recognise is `doesn't contain any IP SANs`. The second is a client holding the wrong CA certificate, which is the mirror image of the `tls: certificate required` case above - there the daemon could not place the client's certificate, here the client cannot place the daemon's.

```quiz
id: tls-files
question: "Which files belong on node2 for mutual TLS?"
options:
  - text: "`ca.pem`"
    correct: true
  - text: "`server-cert.pem` and `server-key.pem`"
    correct: true
  - text: "`ca-key.pem`"
    why: "Whoever has the CA's key can sign client certificates that node2 accepts. It stays with you."
  - text: "`cert.pem` and `key.pem`"
    why: "Those are a client's identity. A copy on node2 would let anyone there connect as that client."
explain: "The daemon needs its own certificate and key, and the CA certificate to check clients against."
```

```quiz
id: tls-vs-tlsverify
question: "node2's daemon.json has `\"tls\": true` with its certificate and key, but no `tlsverify`. What does that protect?"
options:
  - text: "The traffic is encrypted, but any client can connect and control the daemon"
    correct: true
  - text: "Only clients with a certificate from the CA can connect"
    why: "That is tlsverify. tls alone does not ask clients for anything."
  - text: "Nothing, because tls needs tlsverify to start"
    why: "The daemon starts, and encrypts, but checks no one."
explain: "Access control comes from tlsverify and tlscacert."
```

A client certificate is a key to root on node2 for as long as it is valid. Keep lifetimes short, one certificate per person or tool so you know who connected, and the CA's key offline. The daemon has no way to revoke a single certificate: replacing the CA is the only way to shut out one that leaked.

## Practice

```task
id: tls-node2
title: node2 over mutual TLS
goal: |
  Expose node2's daemon on **tcp port 2376** with mutual TLS. Make the CA in `~/lab/tls` on node1, with its key in `ca-key.pem`, which must not be copied to node2. Then create a context named **node2-tls** on node1 that connects with a client certificate. node2's local socket must keep working.
hints:
  - "This lesson's openssl commands make every file you need."
  - "Add the TCP address to `hosts`, keep the Unix socket, set `tlsverify`, `tlscacert`, `tlscert` and `tlskey`, then `sudo sandbox-dockerd restart` on node2."
  - "`curl -k https://node2:2376/_ping` should fail without a client certificate."
setup: |
  docker context use default >/dev/null 2>&1
  docker context rm -f node2-tls >/dev/null 2>&1
  rm -rf /home/learner/lab/tls
  mkdir -p /home/learner/lab/tls
  ssh node2 'sudo sandbox-dockerd config-reset >/dev/null 2>&1; sudo sandbox-dockerd start >/dev/null; sudo rm -rf /etc/docker/tls'
checks:
  - name: node2 listens on 2376 and refuses clients without a certificate
    run: curl -sk --max-time 5 -o /dev/null https://node2:2376/_ping; echo $?
    expect: "56"
  - name: The node2-tls context reaches node2 over TLS
    run: docker context inspect node2-tls -f '{{.Endpoints.docker.Host}}' && docker --context node2-tls info -f '{{.Name}}'
    match: 'tcp://node2:2376\s+node2'
  - name: node2's local socket still works
    node: 2
    run: docker info -f '{{.Name}}'
    expect: node2
  - name: The CA's key is on node1 and nowhere on node2
    run: test -s /home/learner/lab/tls/ca-key.pem && ssh node2 "sudo grep -rlF '$(sed -n 2p /home/learner/lab/tls/ca-key.pem)' /etc /home/learner 2>/dev/null | wc -l"
    expect: "0"
solution: |
  cd /home/learner/lab/tls
  openssl genrsa -out ca-key.pem 4096
  openssl req -new -x509 -days 365 -sha256 -key ca-key.pem -out ca.pem -subj "/CN=lab CA" -addext "keyUsage=critical,keyCertSign,cRLSign"
  openssl genrsa -out server-key.pem 4096
  openssl req -new -sha256 -key server-key.pem -out server.csr -subj "/CN=node2"
  printf 'subjectAltName = DNS:node2\nextendedKeyUsage = serverAuth\n' > server.cnf
  openssl x509 -req -days 365 -sha256 -in server.csr -CA ca.pem -CAkey ca-key.pem -CAcreateserial -out server-cert.pem -extfile server.cnf
  openssl genrsa -out key.pem 4096
  openssl req -new -sha256 -key key.pem -out client.csr -subj "/CN=node1"
  echo 'extendedKeyUsage = clientAuth' > client.cnf
  openssl x509 -req -days 365 -sha256 -in client.csr -CA ca.pem -CAkey ca-key.pem -CAcreateserial -out cert.pem -extfile client.cnf
  scp ca.pem server-cert.pem server-key.pem node2:
  ssh node2 'sudo mkdir -p /etc/docker/tls && sudo mv ca.pem server-cert.pem server-key.pem /etc/docker/tls/ && sudo chown root:root /etc/docker/tls/*'
  ssh node2 'jq ". + {tlsverify: true, tlscacert: \"/etc/docker/tls/ca.pem\", tlscert: \"/etc/docker/tls/server-cert.pem\", tlskey: \"/etc/docker/tls/server-key.pem\"} | .hosts += [\"tcp://0.0.0.0:2376\"]" /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart'
  docker context create node2-tls --docker "host=tcp://node2:2376,ca=/home/learner/lab/tls/ca.pem,cert=/home/learner/lab/tls/cert.pem,key=/home/learner/lab/tls/key.pem"
```

```mistakes Common mistakes
- **TCP without `tlsverify`.** Encrypted or not, anyone who reaches the port controls the host.
- **Copying the CA's key to servers.** Whoever reads it can make client certificates the daemon accepts.
- **A server certificate without the name clients use.** Connections by IP or by another name fail verification; list every name in `subjectAltName`.
- **Dropping the Unix socket from `hosts`.** Local commands on the host stop working.
- **Long-lived client certificates shared by a team.** You cannot tell who connected, or shut out one person without replacing the CA.
```
