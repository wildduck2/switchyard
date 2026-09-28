---
id: securing-the-socket-with-tls
title: Protecting a remote daemon with TLS
summary: "Some tools cannot use SSH and need the daemon on a TCP port. Unprotected, that port gives root on the host to anyone who reaches it. Learn to make a small certificate authority, give the daemon a server certificate and each client its own, and connect with flags, variables or a context, reading the errors that each missing piece produces."
minutes: 16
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

```console
$ sandbox-dockerd logs 30 | grep -o 'msg="[^"]*"' | head -3
msg="Binding to an IP address without --tlsverify is deprecated. Startup is intentionally being slowed down to show this message"
msg="Please consider generating tls certificates with client validation to prevent exposing unauthenticated root access to your network"
msg="You can override this by explicitly specifying '--tls=false' or '--tlsverify=false'"
```

The daemon waits 15 seconds before it starts, and the log adds that support for it will be removed.

Two ways to reach a daemon safely from elsewhere:

- **SSH**, from the previous lesson: nothing new listens, and the accounts and keys you already manage decide who gets in. Prefer it.
- **Mutual TLS** on port 2376: the daemon proves who it is with a server certificate, and each client with a client certificate signed by a CA the daemon trusts. It suits tools that speak TCP but not SSH.

```diagram mutual-tls
One CA signs a server certificate for node2 and a client certificate for each client; each side checks the other's against the CA.
```

## A CA and two certificates

Everything here is made on node1 with openssl. The CA's key signs certificates, so it stays where you made it; node2 gets the CA's certificate, never its key.

```sh
mkdir -p /root/lab/tls && cd /root/lab/tls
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

Three details decide whether this works later:

- **`subjectAltName`** lists every name and address clients will use. A client that connects by IP to a certificate with only `DNS:node2` fails; add `IP:10.0.0.12` when you need it.
- **`extendedKeyUsage`** makes a certificate a server's or a client's. The daemon refuses the server certificate when a client offers it.
- **`keyUsage` on the CA.** The Docker docs' recipe leaves it out, and the Go client accepts that, but Python 3.13 and later reject such a CA: `CA cert does not include key usage extension`.

## The daemon's side

Copy the CA certificate and node2's certificate and key to node2, and tell the daemon to require client certificates:

```sh
ssh node2 mkdir -p /etc/docker/tls
scp ca.pem server-cert.pem server-key.pem node2:/etc/docker/tls/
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

## The client's side

The client needs the CA certificate, to trust node2, and its own certificate and key. Three ways to hand them over:

```sh
# flags, for one command
docker -H tcp://node2:2376 --tlsverify --tlscacert ca.pem --tlscert cert.pem --tlskey key.pem info

# variables; the files must be called ca.pem, cert.pem and key.pem,
# in DOCKER_CERT_PATH or ~/.docker
DOCKER_HOST=tcp://node2:2376 DOCKER_TLS_VERIFY=1 DOCKER_CERT_PATH=/root/lab/tls docker info

# a context, which copies the files into ~/.docker/contexts/tls
docker context create node2-tls \
  --docker "host=tcp://node2:2376,ca=/root/lab/tls/ca.pem,cert=/root/lab/tls/cert.pem,key=/root/lab/tls/key.pem"
```

Each missing piece has its own error, measured on your nodes:

| What is wrong | What the client says |
| --- | --- |
| No TLS on the client | `Client sent an HTTP request to an HTTPS server.` |
| No client certificate, or one from another CA | `remote error: tls: certificate required` |
| A name not in the server's certificate | `x509: cannot validate certificate for 172.21.0.3 because it doesn't contain any IP SANs` |
| The wrong CA certificate on the client | `x509: certificate signed by unknown authority` |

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
  Expose node2's daemon on **tcp port 2376** with mutual TLS. Make the CA in `/root/lab/tls` on node1, with its key in `ca-key.pem`, which must not be copied to node2. Then create a context named **node2-tls** on node1 that connects with a client certificate. node2's local socket must keep working.
hints:
  - "This lesson's openssl commands make every file you need."
  - "Add the TCP address to `hosts`, keep the Unix socket, set `tlsverify`, `tlscacert`, `tlscert` and `tlskey`, then `sandbox-dockerd restart` on node2."
  - "`curl -k https://node2:2376/_ping` should fail without a client certificate."
setup: |
  docker context use default >/dev/null 2>&1
  docker context rm -f node2-tls >/dev/null 2>&1
  rm -rf /root/lab/tls
  mkdir -p /root/lab/tls
  ssh node2 'sandbox-dockerd config-reset >/dev/null 2>&1; sandbox-dockerd start >/dev/null; rm -rf /etc/docker/tls'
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
    run: test -s /root/lab/tls/ca-key.pem && ssh node2 "grep -rlF '$(sed -n 2p /root/lab/tls/ca-key.pem)' /etc /root 2>/dev/null | wc -l"
    expect: "0"
solution: |
  cd /root/lab/tls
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
  ssh node2 mkdir -p /etc/docker/tls
  scp ca.pem server-cert.pem server-key.pem node2:/etc/docker/tls/
  ssh node2 'jq ". + {tlsverify: true, tlscacert: \"/etc/docker/tls/ca.pem\", tlscert: \"/etc/docker/tls/server-cert.pem\", tlskey: \"/etc/docker/tls/server-key.pem\"} | .hosts += [\"tcp://0.0.0.0:2376\"]" /etc/docker/daemon.json > /tmp/d.json && mv /tmp/d.json /etc/docker/daemon.json && sandbox-dockerd restart'
  docker context create node2-tls --docker "host=tcp://node2:2376,ca=/root/lab/tls/ca.pem,cert=/root/lab/tls/cert.pem,key=/root/lab/tls/key.pem"
```

```mistakes Common mistakes
- **TCP without `tlsverify`.** Encrypted or not, anyone who reaches the port controls the host.
- **Copying the CA's key to servers.** Whoever reads it can make client certificates the daemon accepts.
- **A server certificate without the name clients use.** Connections by IP or by another name fail verification; list every name in `subjectAltName`.
- **Dropping the Unix socket from `hosts`.** Local commands on the host stop working.
- **Long-lived client certificates shared by a team.** You cannot tell who connected, or shut out one person without replacing the CA.
```
