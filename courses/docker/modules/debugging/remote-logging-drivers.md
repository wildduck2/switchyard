---
id: remote-logging-drivers
title: Syslog, journald, GELF and Fluentd
summary: "Four drivers send every line to a log service instead of a file. This lesson points each one at a receiver that prints exactly what arrives: syslog in every format, facility and transport including TLS, journald's fields, GELF's compressed and chunked JSON, and Fluentd's msgpack records. Then it shows how docker logs still works through the dual logging cache, what that cache ignores, and what blocking and non-blocking delivery do when the receiver is slow or gone."
minutes: 50
objectives:
  - Send container logs to syslog over UDP, TCP, TLS and Unix sockets, and read the priority, timestamp, tag and PID of each message
  - Recognize the fields journald, GELF and Fluentd receive for each line, including partial lines and attributes
  - Choose the options that decide whether a container starts when the log service is down
  - Explain how docker logs reads a remote driver's lines, and when it cannot
  - Predict which lines are lost in blocking and non-blocking mode when the receiver is slow or stops
sources:
  - title: Syslog logging driver
    url: https://docs.docker.com/engine/logging/drivers/syslog/
  - title: Journald logging driver
    url: https://docs.docker.com/engine/logging/drivers/journald/
  - title: Graylog Extended Format logging driver
    url: https://docs.docker.com/engine/logging/drivers/gelf/
  - title: Fluentd logging driver
    url: https://docs.docker.com/engine/logging/drivers/fluentd/
  - title: Use docker logs with remote logging drivers
    url: https://docs.docker.com/engine/logging/dual-logging/
resources:
  - title: Moby logging drivers source
    url: https://github.com/moby/moby/tree/master/daemon/logger
    kind: tool
    note: "syslog, journald, gelf, fluentd, ring.go and loggerutils/cache: every default and error quoted in this lesson."
  - title: "RFC 5424: The Syslog Protocol"
    url: https://www.rfc-editor.org/rfc/rfc5424
    kind: spec
    note: "PRI, VERSION, TIMESTAMP, HOSTNAME, APP-NAME, PROCID and MSGID."
  - title: "RFC 5425: TLS Transport Mapping for Syslog"
    url: https://www.rfc-editor.org/rfc/rfc5425
    kind: spec
    note: "The octet-counting framing that tcp+tls with rfc5424 uses."
  - title: Journal native protocol
    url: https://systemd.io/JOURNAL_NATIVE_PROTOCOL/
    kind: spec
    note: "The KEY=value datagrams the journald driver sends."
  - title: GELF payload specification
    url: https://go2docs.graylog.org/current/getting_in_log_data/gelf.html
    kind: spec
    note: "Fields, compression and the chunk header."
  - title: Fluentd Forward protocol
    url: https://github.com/fluent/fluentd/wiki/Forward-Protocol-Specification-v1
    kind: spec
    note: "The Message mode, EventTime and the chunk and ack options."
---

## Who connects to the log service

The drivers in this lesson send each line to a log service. The connection is made by **the Docker daemon**, not by the container: the container still only writes to standard output and standard error. So an address such as `127.0.0.1` means the daemon's host, the container's own network does not matter, and a container with `--network none` can still ship its logs.

Each example here runs a small receiver on the daemon's host that prints exactly what arrives. `recv.py` appends every byte it receives to a file; its UDP part is:

```python
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
h, p = addr.rsplit(":", 1); s.bind((h, int(p)))
while True:
    f.write(s.recv(65536))
```

It is started in the background for each transport:

```sh runnable
python3 ~/recv.py udp 127.0.0.1:5514 /home/learner/lab/rl/udp.log &
python3 ~/recv.py tcp 127.0.0.1:5515 /home/learner/lab/rl/tcp.log &
python3 ~/recv.py unixgram /home/learner/lab/rl/log.sock /home/learner/lab/rl/unix.log &
```

On a real system, the receiver is rsyslog, syslog-ng, journald, Graylog, Fluentd or Fluent Bit. The bytes are the same.

## syslog

### Where it sends by default

Without `syslog-address`, the driver looks for a syslog daemon on the local machine, at `/dev/log`, `/var/run/syslog` or `/var/run/log` (from the source). This machine has none:

```console runnable
$ docker run --rm --log-driver syslog busybox:1.37 echo hi
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: Unix syslog delivery error

Run 'docker run --help' for more information
```

The container was created, but could not start: its logging driver could not connect.

### A message, part by part

With a UDP receiver on port 5514:

```console runnable
$ docker run --name s1 --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 busybox:1.37 sh -c "echo to stdout; echo to stderr >&2"
to stdout
to stderr
$ cat udp.log
<27>Sep 29 21:19:53 7c91243178cf[51]: to stderr
<30>Sep 29 21:19:53 7c91243178cf[51]: to stdout
$ hostname; pgrep -x dockerd
node1
51
$ docker inspect -f "{{.Id}}" s1 | cut -c1-12
7c91243178cf
```

Each line became one UDP datagram, one syslog message:

- **`<27>` and `<30>`** are the priority: facility × 8 + severity. The facility defaults to `daemon`, number 3. The severity is `info` (6) for standard output and `err` (3) for standard error (from the source). So 3 × 8 + 6 = 30, and 3 × 8 + 3 = 27.
- **`Sep 29 21:19:53`** is the time, without a year, in the daemon's time zone (UTC here). This default format is the "local Unix syslog format", which has no host name (from the docs).
- **`7c91243178cf`** is the tag: by default the container's short ID.
- **`[51]`** is a PID, but not the container's: it is **dockerd's**, as `pgrep` shows.
- Then the line, and a newline the driver adds.

The two streams are sent separately, so they can arrive in either order, as here.

### Formats

`syslog-format` chooses among three more formats:

```console runnable
$ docker run --rm --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt syslog-format=rfc3164 busybox:1.37 echo format rfc3164
format rfc3164
$ docker run --rm --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt syslog-format=rfc5424 busybox:1.37 echo format rfc5424
format rfc5424
$ docker run --rm --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt syslog-format=rfc5424micro busybox:1.37 echo format rfc5424micro
format rfc5424micro
$ cat udp.log
<30>Sep 29 21:19:54 node1 2f963dc9b529[51]: format rfc3164
<30>1 2026-09-29T21:19:54Z node1 0d94a4eb249a 51 0d94a4eb249a - format rfc5424
<30>1 2026-09-29T21:19:55.347271Z node1 5b4c92461eac 51 5b4c92461eac - format rfc5424micro
```

| `syslog-format` | Adds | Timestamp |
| --- | --- | --- |
| not set | nothing: `<PRI>TIME TAG[PID]: line` | `Sep 29 21:19:53`, seconds, no year |
| `rfc3164` | the host name, `node1` | the same |
| `rfc5424` | the version `1`, host name, APP-NAME, PROCID, MSGID and `-` | `2026-09-29T21:19:54Z`, seconds |
| `rfc5424micro` | the same | `2026-09-29T21:19:55.347271Z`, microseconds |

In the RFC 5424 lines, the fields after `<30>` are: `1` the version, the timestamp, `node1` the **daemon's** host name, `0d94a4eb249a` the APP-NAME, `51` the PROCID (dockerd again), `0d94a4eb249a` the MSGID, and `-` for no structured data. Docker puts the tag in both APP-NAME and MSGID, because (from the source) "rsyslog uses appname part of syslog message to fill in an %syslogtag% template attribute". A templated tag goes to both places:

```console runnable
$ docker run --rm --name tagme --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt syslog-format=rfc5424 --log-opt tag="{{.Name}}/{{.ImageName}}" busybox:1.37 echo tagged
tagged
```

```text
<30>1 2026-09-29T21:19:56Z node1 tagme/busybox:1.37 51 tagme/busybox:1.37 - tagged
```

Any value other than the four above fails when the container is created:

```console runnable
$ docker run --rm --log-driver syslog --log-opt syslog-format=json busybox:1.37 true
docker: Error response from daemon: Invalid syslog format

Run 'docker run --help' for more information
```

### Facilities

`syslog-facility` takes a name (`kern`, `user`, `mail`, `daemon`, `auth`, `syslog`, `lpr`, `news`, `uucp`, `cron`, `authpriv`, `ftp`, `local0` to `local7`) or a number from 0 to 23:

```console runnable
$ docker run --rm --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt syslog-facility=local0 busybox:1.37 sh -c 'echo facility local0; echo facility local0 err >&2'
facility local0
facility local0 err
$ docker run --rm --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt syslog-facility=kern busybox:1.37 sh -c 'echo facility kern; echo facility kern err >&2'
facility kern
facility kern err
$ docker run --rm --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt syslog-facility=23 busybox:1.37 sh -c 'echo facility 23; echo facility 23 err >&2'
facility 23 err
facility 23
```

```text
<131>Sep 29 21:19:56 a89c84a17c2b[51]: facility local0 err
<134>Sep 29 21:19:56 a89c84a17c2b[51]: facility local0
<3>Sep 29 21:19:56 e02bd3f78f0a[51]: facility kern err
<6>Sep 29 21:19:56 e02bd3f78f0a[51]: facility kern
<190>Sep 29 21:19:56 efa522606cf6[51]: facility 23
<187>Sep 29 21:19:56 efa522606cf6[51]: facility 23 err
```

`local0` is facility 16: 16 × 8 + 6 = 134 and 16 × 8 + 3 = 131. `kern` is 0, so the priority is the severity alone. `23` is `local7`: 184 + 6 = 190. A syslog server routes by these numbers, for example everything from `local0` to one file.

```console runnable
$ docker run --rm --log-driver syslog --log-opt syslog-facility=bogus busybox:1.37 true
docker: Error response from daemon: invalid syslog facility

Run 'docker run --help' for more information
```

### Empty lines, missing newlines and long lines

```console runnable
$ docker run --rm --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 busybox:1.37 sh -c "echo; echo after-empty; printf no-newline"

after-empty
no-newline$ od -c udp.log | head
0000000   <   3   0   >   S   e   p       2   9       2   1   :   1   9
0000020   :   5   7       7   b   4   c   4   b   6   8   5   8   f   3
0000040   [   5   1   ]   :       a   f   t   e   r   -   e   m   p   t
0000060   y  \n   <   3   0   >   S   e   p       2   9       2   1   :
0000100   1   9   :   5   7       7   b   4   c   4   b   6   8   5   8
0000120   f   3   [   5   1   ]   :       n   o   -   n   e   w   l   i
0000140   n   e  \n
0000143
```

(The `$` of the next prompt follows `no-newline` because the container printed no newline.) The empty line was not sent at all (from the source: `if len(msg.Line) == 0 { return nil }`), and `no-newline` got a `\n` from the driver, which ends every message with one.

A 20,000-character line is read in 16 KiB pieces, as in the previous lesson, and each piece becomes its own syslog message:

```console runnable
$ awk "{print length(\$0)}" udp.log
16422
3654
```

Each message is the 38-character header `<30>Sep 29 21:19:57 7b4c4b6858f3[51]: ` plus a piece: 38 + 16,384 = 16,422 and 38 + 3,616 = 3,654. Nothing in the messages says they belong together: syslog has no field for it.

### TCP and Unix sockets

`tcp://` keeps one connection open, and messages are separated only by their newline, even in RFC 5424 format:

```console runnable
$ docker run --rm --log-driver syslog --log-opt syslog-address=tcp://127.0.0.1:5515 busybox:1.37 sh -c "echo one; echo two"
one
two
$ docker run --rm --log-driver syslog --log-opt syslog-address=tcp://127.0.0.1:5515 --log-opt syslog-format=rfc5424 busybox:1.37 echo three
three
$ cat tcp.log
<30>Sep 29 21:20:00 2c63cfed72ff[51]: one
<30>Sep 29 21:20:00 2c63cfed72ff[51]: two
<30>1 2026-09-29T21:20:00Z node1 1c27e19202ef 51 1c27e19202ef - three
```

Unlike UDP, TCP must connect when the container starts. With nobody listening, the container does not start:

```console runnable
$ docker run --rm --log-driver syslog --log-opt syslog-address=tcp://127.0.0.1:5515 busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: dial tcp 127.0.0.1:5515: connect: connection refused

Run 'docker run --help' for more information
$ docker run --rm --log-driver syslog --log-opt syslog-address=udp://127.0.0.1 busybox:1.37 echo default port
default port
```

A UDP "connection" never fails, so the second container ran even though nobody listens on the default port, 514; its line was simply lost.

`unix://` and `unixgram://` name a socket file on the daemon's host (stream and datagram). The file must exist when the container is created:

```console runnable
$ docker run --rm --log-driver syslog --log-opt syslog-address=unixgram:///root/lab/rl/log.sock busybox:1.37 echo over unixgram
over unixgram
$ cat unix.log
<30>Sep 29 21:20:01 f6fb85fe910b[51]: over unixgram
$ docker run --rm --log-driver syslog --log-opt syslog-address=unix:///nope.sock busybox:1.37 true
docker: Error response from daemon: stat /nope.sock: no such file or directory

Run 'docker run --help' for more information
```

And with a receiver on `/dev/log`, the default from the start of this section works:

```console runnable
$ docker run --rm --log-driver syslog busybox:1.37 echo to dev log
to dev log
$ cat devlog.log
<30>Sep 29 21:20:02 0b67838f915b[51]: to dev log
```

### TLS

`tcp+tls://` encrypts the connection. This setup creates a certificate authority, a server certificate for `127.0.0.1` and a client certificate:

```console runnable
$ openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -days 1 -subj "/CN=lab-ca" 2>/dev/null
$ openssl req -newkey rsa:2048 -nodes -keyout srv.key -out srv.csr -subj "/CN=127.0.0.1" 2>/dev/null
$ printf "subjectAltName=IP:127.0.0.1\n" > srv.ext; openssl x509 -req -in srv.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out srv.pem -days 1 -extfile srv.ext 2>&1
Certificate request self-signature ok
subject=CN=127.0.0.1
$ openssl req -newkey rsa:2048 -nodes -keyout cli.key -out cli.csr -subj "/CN=docker-client" 2>/dev/null; openssl x509 -req -in cli.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out cli.pem -days 1 2>&1
Certificate request self-signature ok
subject=CN=docker-client
```

The receiver on port 6514 presents `srv.pem`. The daemon does not trust a CA it was not told about:

```console runnable
$ docker run --rm --log-driver syslog --log-opt syslog-address=tcp+tls://127.0.0.1:6514 busybox:1.37 echo no ca
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: tls: failed to verify certificate: x509: certificate signed by unknown authority

Run 'docker run --help' for more information
$ docker run --rm --log-driver syslog --log-opt syslog-address=tcp+tls://127.0.0.1:6514 --log-opt syslog-tls-ca-cert=/home/learner/lab/rl/tls/ca.pem busybox:1.37 sh -c "echo trusted one; echo trusted two"
trusted one
trusted two
$ docker run --rm --log-driver syslog --log-opt syslog-address=tcp+tls://127.0.0.1:6514 --log-opt syslog-tls-ca-cert=/home/learner/lab/rl/tls/ca.pem --log-opt syslog-format=rfc5424 busybox:1.37 sh -c "echo framed one; echo framed two"
framed one
framed two
```

```text
<30>Sep 29 21:20:55 9e1cc5834486[51]: trusted one
<30>Sep 29 21:20:55 9e1cc5834486[51]: trusted two
75 <30>1 2026-09-29T21:20:55Z node1 6884bbad5148 51 6884bbad5148 - framed one
75 <30>1 2026-09-29T21:20:55Z node1 6884bbad5148 51 6884bbad5148 - framed two
```

- `syslog-tls-ca-cert` is the CA file, read by the daemon, so the path is on the daemon's host.
- With `tcp+tls` **and** an RFC 5424 format, each message starts with its length in bytes and a space, `75 `: the octet counting of RFC 5425. Every other combination separates messages with the newline only (from the source).

`syslog-tls-skip-verify` turns verification off. The docs say "If set to `true`, TLS verification is skipped", but the driver only checks that the option is **present** (from the source: `_, skipVerify := cfg["syslog-tls-skip-verify"]`):

```console runnable
$ docker run --rm --log-driver syslog --log-opt syslog-address=tcp+tls://127.0.0.1:6514 --log-opt syslog-tls-skip-verify=true busybox:1.37 echo skip true
skip true
$ docker run --rm --log-driver syslog --log-opt syslog-address=tcp+tls://127.0.0.1:6514 --log-opt syslog-tls-skip-verify=false busybox:1.37 echo skip false
skip false
$ docker run --rm --log-driver syslog --log-opt syslog-address=tcp+tls://127.0.0.1:6514 --log-opt syslog-tls-skip-verify=nonsense busybox:1.37 echo skip nonsense
skip nonsense
```

```text
<30>Sep 29 21:20:56 3d35eace0467[51]: skip true
<30>Sep 29 21:20:56 0dbe7b17460c[51]: skip false
<30>Sep 29 21:20:56 921a78e4b8ec[51]: skip nonsense
```

None of these three had a CA, and all three connected: `=false` skips verification too. To verify, leave the option out.

A server that requires client certificates (mutual TLS) listens on port 6515. `syslog-tls-cert` and `syslog-tls-key` give the daemon one:

```console runnable
$ docker run --rm --log-driver syslog --log-opt syslog-address=tcp+tls://127.0.0.1:6515 --log-opt syslog-tls-ca-cert=/home/learner/lab/rl/tls/ca.pem busybox:1.37 echo no client cert; echo "exit $?"
no client cert
exit 0
$ docker run --rm --log-driver syslog --log-opt syslog-address=tcp+tls://127.0.0.1:6515 --log-opt syslog-tls-ca-cert=/home/learner/lab/rl/tls/ca.pem --log-opt syslog-tls-cert=/home/learner/lab/rl/tls/cli.pem --log-opt syslog-tls-key=/home/learner/lab/rl/tls/cli.key busybox:1.37 echo with client cert
with client cert
$ cat mtls.log
[tls error: [SSL: PEER_DID_NOT_RETURN_A_CERTIFICATE] peer did not return a certificate (_ssl.c:1082)]
[tls error: [SSL: PEER_DID_NOT_RETURN_A_CERTIFICATE] peer did not return a certificate (_ssl.c:1082)]
<30>Sep 29 21:20:58 540d7d34fecb[51]: with client cert
```

The first container started and exited 0, but the server refused the connection and `no client cert` never arrived. In TLS 1.3 the server checks the client certificate after the client considers the handshake done, so the daemon found out too late and wrote nothing to its own log. Test mutual TLS by looking at the server, not at the container. (`[tls error: …]` lines are what `recv.py` writes when a handshake fails.) A missing file fails at start:

```console runnable
$ docker run --rm --log-driver syslog --log-opt syslog-address=tcp+tls://127.0.0.1:6515 --log-opt syslog-tls-ca-cert=/home/learner/lab/rl/tls/nope.pem busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: could not read CA certificate "/home/learner/lab/rl/tls/nope.pem": open /home/learner/lab/rl/tls/nope.pem: no such file or directory

Run 'docker run --help' for more information
```

### Options and errors

| Option | Values |
| --- | --- |
| `syslog-address` | `udp://`, `tcp://`, `tcp+tls://` `host[:port]` (port 514 by default), `unix://path`, `unixgram://path` |
| `syslog-facility` | a facility name or 0 to 23; `daemon` by default |
| `syslog-format` | not set, `rfc3164`, `rfc5424`, `rfc5424micro` |
| `syslog-tls-ca-cert`, `syslog-tls-cert`, `syslog-tls-key` | files on the daemon's host |
| `syslog-tls-skip-verify` | skips verification whatever its value |
| `tag`, `labels`, `labels-regex`, `env`, `env-regex` | as in the previous lesson |

```console runnable
$ docker run --rm --log-driver syslog --log-opt syslog-address=http://127.0.0.1:5514 busybox:1.37 true
docker: Error response from daemon: unsupported scheme: 'http'

Run 'docker run --help' for more information
$ docker run --rm --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt max-size=1k busybox:1.37 true
docker: Error response from daemon: unknown log opt 'max-size' for syslog log driver

Run 'docker run --help' for more information
$ docker run --rm --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt labels=team busybox:1.37 true
$ docker create --name bogus --log-driver syslog --log-opt syslog-address=tcp://127.0.0.1:5515 busybox:1.37 true >/dev/null && echo created; docker start bogus; docker rm -f bogus >/dev/null
created
Error response from daemon: failed to create task for container: failed to initialize logging driver: dial tcp 127.0.0.1:5515: connect: connection refused
failed to start containers: bogus
```

The address, facility and format are checked at creation. The connection happens only at start, which is why `docker create` succeeded and `docker start` failed. `labels` is accepted, but the syslog message has no place for attributes: they reach only the local cache described below.

```quiz
id: syslog-pri
question: "A syslog server receives `<131>Sep 29 21:19:56 a89c84a17c2b[51]: failed`. Which facility, which stream, and what is 51?"
options:
  - text: "local0 (16 × 8 = 128), standard error (severity 3), and dockerd's PID"
    correct: true
  - text: "local3, standard output, and the container's PID"
    why: "131 = 16 × 8 + 3: facility 16 is local0, and severity 3 (err) is what Docker uses for standard error."
  - text: "daemon, standard error, and the container's PID"
    why: "daemon is facility 3, which would give 27; and the PID is always the daemon's."
  - text: "kern, standard output, and the line number"
    why: "kern is 0; the number in brackets is a process ID."
explain: "Priority = facility × 8 + severity. Docker sends info (6) for stdout and err (3) for stderr."
```

```quiz
id: skip-verify-false
question: "A container uses `syslog-address=tcp+tls://logs:6514` and `syslog-tls-skip-verify=false`, and no CA. The server's certificate is self-signed. What happens?"
options:
  - text: "It connects without verifying: the option skips verification whenever it is set"
    correct: true
  - text: "It fails with certificate signed by unknown authority"
    why: "That is what happens when the option is left out."
  - text: "The container is refused at creation because false is not allowed"
    why: "Any value is accepted; only the key's presence is checked."
  - text: "It falls back to plain TCP"
    why: "The driver never downgrades from TLS."
explain: "To verify, remove syslog-tls-skip-verify and give syslog-tls-ca-cert."
```

## journald

The `journald` driver writes to the systemd journal through its socket, `/run/systemd/journal/socket`. Without it:

```console runnable
$ docker run --rm --log-driver journald busybox:1.37 echo hi
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: journald is not enabled on this host

Run 'docker run --help' for more information
```

This sandbox has no systemd, so a Python program, `jrecv.py`, listens on that socket in its place. For each entry it prints the fields, **sorted by name**, and keeps the raw bytes of the last one. On a systemd host, `journalctl` shows the same fields.

```console runnable
$ ls -l /run/systemd/journal/socket | cut -c1-10
srwxr-xr-x
$ docker run --name j1 --log-driver journald busybox:1.37 sh -c "echo to stdout; echo to stderr >&2"
to stderr
to stdout
$ cat j.log
CONTAINER_ID=d2a163c78bd0
CONTAINER_ID_FULL=d2a163c78bd06845ac6e53088d03ab43e05a50e1c816b1d6c13382c6dbf6b2b3
CONTAINER_LOG_EPOCH=f5292b5dab20c9b705727a239473a11fdbfe7f42bb4f9056fbc4313f4f793e17
CONTAINER_LOG_ORDINAL=1
CONTAINER_NAME=j1
CONTAINER_TAG=d2a163c78bd0
IMAGE_NAME=busybox:1.37
MESSAGE=to stderr
PRIORITY=3
SYSLOG_IDENTIFIER=d2a163c78bd0
SYSLOG_TIMESTAMP=2026-09-29T21:23:47.580145923Z

CONTAINER_ID=d2a163c78bd0
CONTAINER_ID_FULL=d2a163c78bd06845ac6e53088d03ab43e05a50e1c816b1d6c13382c6dbf6b2b3
CONTAINER_LOG_EPOCH=f5292b5dab20c9b705727a239473a11fdbfe7f42bb4f9056fbc4313f4f793e17
CONTAINER_LOG_ORDINAL=2
CONTAINER_NAME=j1
CONTAINER_TAG=d2a163c78bd0
IMAGE_NAME=busybox:1.37
MESSAGE=to stdout
PRIORITY=6
SYSLOG_IDENTIFIER=d2a163c78bd0
SYSLOG_TIMESTAMP=2026-09-29T21:23:47.580288882Z

```

| Field | Value |
| --- | --- |
| `MESSAGE` | the line, without its newline |
| `PRIORITY` | `6` (info) for standard output, `3` (err) for standard error |
| `CONTAINER_ID`, `CONTAINER_ID_FULL` | the short and full container ID |
| `CONTAINER_NAME` | the name when the container started |
| `CONTAINER_TAG`, `SYSLOG_IDENTIFIER` | the tag, the short ID by default |
| `IMAGE_NAME` | the image as written in `docker run` |
| `SYSLOG_TIMESTAMP` | when Docker read the line, with nanoseconds |
| `CONTAINER_LOG_EPOCH` | a random ID for this start of the container (not in the docs) |
| `CONTAINER_LOG_ORDINAL` | the line's number within that epoch, from 1 (not in the docs) |

The epoch and ordinal let a reader put lines back in order, and tell restarts apart. Starting `j1` again gives a new epoch, and the ordinal starts over:

```console runnable
$ docker start -a j1 >/dev/null
to stderr
$ grep -E "^(CONTAINER_LOG_EPOCH|CONTAINER_LOG_ORDINAL|MESSAGE)=" j.log
CONTAINER_LOG_EPOCH=f6fadecd80b9caf3756dde6168c677e9d1936eb9c16b91ee75c60e6e16292177
CONTAINER_LOG_ORDINAL=1
MESSAGE=to stdout
CONTAINER_LOG_EPOCH=f6fadecd80b9caf3756dde6168c677e9d1936eb9c16b91ee75c60e6e16292177
CONTAINER_LOG_ORDINAL=2
MESSAGE=to stderr
```

(`-a` attached the container's output: standard output went to `/dev/null`, standard error to the screen.)

On the wire, each entry is one datagram of `KEY=value` lines, in no particular order (from the spec: the journal's native protocol):

```console runnable
$ od -c j.log.raw | head -30
0000000   P   R   I   O   R   I   T   Y   =   6  \n   M   E   S   S   A
0000020   G   E   =   t   o       s   t   d   o   u   t  \n   S   Y   S
0000040   L   O   G   _   I   D   E   N   T   I   F   I   E   R   =   d
0000060   2   a   1   6   3   c   7   8   b   d   0  \n   C   O   N   T
0000100   A   I   N   E   R   _   L   O   G   _   E   P   O   C   H   =
0000120   f   5   2   9   2   b   5   d   a   b   2   0   c   9   b   7
0000140   0   5   7   2   7   a   2   3   9   4   7   3   a   1   1   f
0000160   d   b   f   e   7   f   4   2   b   b   4   f   9   0   5   6
0000200   f   b   c   4   3   1   3   f   4   f   7   9   3   e   1   7
0000220  \n   C   O   N   T   A   I   N   E   R   _   N   A   M   E   =
0000240   j   1  \n   C   O   N   T   A   I   N   E   R   _   T   A   G
0000260   =   d   2   a   1   6   3   c   7   8   b   d   0  \n   S   Y
0000300   S   L   O   G   _   T   I   M   E   S   T   A   M   P   =   2
0000320   0   2   6   -   0   9   -   2   9   T   2   1   :   2   3   :
0000340   4   7   .   5   8   0   2   8   8   8   8   2   Z  \n   C   O
0000360   N   T   A   I   N   E   R   _   L   O   G   _   O   R   D   I
0000400   N   A   L   =   2  \n   I   M   A   G   E   _   N   A   M   E
0000420   =   b   u   s   y   b   o   x   :   1   .   3   7  \n   C   O
0000440   N   T   A   I   N   E   R   _   I   D   =   d   2   a   1   6
0000460   3   c   7   8   b   d   0  \n   C   O   N   T   A   I   N   E
0000500   R   _   I   D   _   F   U   L   L   =   d   2   a   1   6   3
0000520   c   7   8   b   d   0   6   8   4   5   a   c   6   e   5   3
0000540   0   8   8   d   0   3   a   b   4   3   e   0   5   a   5   0
0000560   e   1   c   8   1   6   b   1   d   6   c   1   3   3   8   2
0000600   c   6   d   b   f   6   b   2   b   3  \n
0000613
```

### Labels, variables and tags as fields

Journal field names may contain only upper-case letters, digits and underscores, and must not start with an underscore (from the source). Docker converts attribute names to fit:

```console runnable
$ docker run --rm --name j2 --log-driver journald --label com.example.team=web --log-opt labels=com.example.team -e my-var=1 -e _hidden=2 --log-opt env=my-var,_hidden --log-opt tag="{{.Name}}/{{.ImageName}}" busybox:1.37 echo labelled
labelled
$ cat j.log
COM_EXAMPLE_TEAM=web
CONTAINER_ID=7dd1c30a0ffd
CONTAINER_ID_FULL=7dd1c30a0ffd3650d8f648d256771a7b519d09c47d8bca46d6f7d4db62d9bcfb
CONTAINER_LOG_EPOCH=6d326df0d563c8078071115244bbf52d4dcf0fc7bc798f0ba61c5d7f082d7c3f
CONTAINER_LOG_ORDINAL=1
CONTAINER_NAME=j2
CONTAINER_TAG=j2/busybox:1.37
HIDDEN=2
IMAGE_NAME=busybox:1.37
MESSAGE=labelled
MY_VAR=1
PRIORITY=6
SYSLOG_IDENTIFIER=j2/busybox:1.37
SYSLOG_TIMESTAMP=2026-09-29T21:23:49.035536966Z

```

Lower case became upper case, `.` and `-` became `_`, and the leading `_` of `_hidden` was dropped. A journal field that started with `_` would claim to be a trusted field that only journald itself sets.

### Long lines

The 16 KiB pieces of a long line carry four `CONTAINER_PARTIAL_` fields, so a reader can join them:

```console runnable
$ docker run --rm --log-driver journald busybox:1.37 sh -c "head -c 20000 /dev/zero | tr \"\\0\" x; echo" > /dev/null
$ grep -E "^(CONTAINER_PARTIAL|MESSAGE)" j.log
CONTAINER_PARTIAL_ID=e335720f45d83f173304b1cf8ca3103a299fe69198c37330e1251771b553e159
CONTAINER_PARTIAL_LAST=false
CONTAINER_PARTIAL_MESSAGE=true
CONTAINER_PARTIAL_ORDINAL=1
MESSAGE=<16384 characters>
CONTAINER_PARTIAL_ID=e335720f45d83f173304b1cf8ca3103a299fe69198c37330e1251771b553e159
CONTAINER_PARTIAL_LAST=true
CONTAINER_PARTIAL_ORDINAL=2
MESSAGE=<3616 characters>
```

`CONTAINER_PARTIAL_MESSAGE=true` is set on every piece but the last; `_ID` is shared by the pieces of one line, `_ORDINAL` numbers them, and `_LAST` marks the end. (`jrecv.py` prints the length of values over 80 characters.)

### Reading the journal

The docs' commands, on a host with systemd (from the docs):

```sh
sudo journalctl CONTAINER_NAME=webserver
sudo journalctl -b CONTAINER_NAME=webserver
sudo journalctl -o json CONTAINER_NAME=webserver
sudo journalctl -b CONTAINER_NAME=webserver --all
```

`-b` limits to the current boot, `-o json` prints every field, and `--all` shows values that contain control characters: with `-t`, lines end with `\r`, which `journalctl` otherwise shows as `[10B blob data]` (from the docs).

`docker logs` can read the journal itself, but only in Engine builds made with systemd's library (from the source: `//go:build linux && cgo && !static_build && journald`), such as distribution packages. This sandbox runs a static `dockerd`, so it uses the local cache instead:

```console runnable
$ docker logs j1
to stdout
to stderr
$ sudo ls /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" j1)/ | grep -c cached
1
```

journald takes only the attribute options:

```console runnable
$ docker run --rm --log-driver journald --log-opt max-size=1m busybox:1.37 true
docker: Error response from daemon: unknown log opt 'max-size' for journald log driver

Run 'docker run --help' for more information
```

Rotation and retention are journald's job, in `journald.conf`.

## GELF

GELF, the Graylog Extended Log Format, sends each line as a JSON object, over UDP (compressed by default) or TCP. `gelfrecv.py` decompresses what arrives and prints it with its sizes: `[gzip 322 bytes, 447 bytes]` means 322 bytes on the wire and 447 bytes of JSON.

```console runnable
$ docker run --name g1 --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 busybox:1.37 sh -c "echo to stdout; echo to stderr >&2"
to stdout
to stderr
$ cat g.log
[gzip 322 bytes, 447 bytes]
{
  "_command": "sh -c echo to stdout; echo to stderr >&2",
  "_container_id": "9428812330fb0c0c319b871188c35b737ff0d21bbdc6570ff7bd4dc091cacba4",
  "_container_name": "g1",
  "_created": "2026-09-29T23:07:25.910427671Z",
  "_image_id": "sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e",
  "_image_name": "busybox:1.37",
  "_tag": "9428812330fb",
  "host": "node1",
  "level": 3,
  "short_message": "to stderr",
  "timestamp": 1790723246.73,
  "version": "1.1"
}
[gzip 317 bytes, 448 bytes]
{
  "_command": "sh -c echo to stdout; echo to stderr >&2",
  "_container_id": "9428812330fb0c0c319b871188c35b737ff0d21bbdc6570ff7bd4dc091cacba4",
  "_container_name": "g1",
  "_created": "2026-09-29T23:07:25.910427671Z",
  "_image_id": "sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e",
  "_image_name": "busybox:1.37",
  "_tag": "9428812330fb",
  "host": "node1",
  "level": 6,
  "short_message": "to stdout",
  "timestamp": 1790723246.728,
  "version": "1.1"
}
$ docker inspect -f "{{.Created}} {{.Image}}" g1
2026-09-29T23:07:25.910427671Z sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
```

- **`version`**, **`host`**, **`short_message`**, **`timestamp`** and **`level`** are GELF's own fields. `host` is the daemon's host name, `level` is 6 or 3 as in syslog, and `timestamp` is in seconds with **milliseconds** only (from the source), so `.73` is `.730`.
- The fields starting with `_` are additional fields: the full container and image IDs, the name, the command, the tag and the creation time, which `docker inspect` confirms.

### Compression and chunks

`gelf-compression-type` is `gzip` by default, or `zlib` or `none`:

```console runnable
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 --log-opt gelf-compression-type=zlib busybox:1.37 echo zlib
zlib
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 --log-opt gelf-compression-type=none busybox:1.37 echo none
none
$ grep "^\[" g.log
[zlib 291 bytes, 415 bytes]
[none 412 bytes, 412 bytes]
```

`gelf-compression-level` goes from `-1` to `9`. The docs say "Default value is 1 (BestSpeed)" and "Either `-1` or `0` disables compression". Only `0` does; `-1` is the compressor's own default level:

```console runnable
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 --log-opt gelf-compression-type=gzip --log-opt gelf-compression-level=9 busybox:1.37 echo level nine
level nine
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 --log-opt gelf-compression-level=0 busybox:1.37 echo level zero
level zero
$ grep "^\[" g.log
[gzip 302 bytes, 428 bytes]
[gzip 457 bytes, 429 bytes]
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 --log-opt gelf-compression-level=-1 busybox:1.37 echo level minus one
level minus one
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 --log-opt gelf-compression-level=1 busybox:1.37 echo level plus one
level plus one
$ grep "^\[" g.log
[gzip 305 bytes, 439 bytes]
[gzip 315 bytes, 437 bytes]
```

Level 0 still sends gzip, but stored without compression, so 457 bytes on the wire for 429 of JSON: worse than `none`. Level -1 compressed to 305. The docs recommend `none` because compression costs CPU; on a local network that is usually right.

A UDP datagram that is too large is split into **chunks** of at most 1,420 bytes, each with a 12-byte header: the magic bytes `1e 0f`, an 8-byte message ID, the chunk's number and the count. A 20,000-character line without compression:

```console runnable
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 --log-opt gelf-compression-type=none busybox:1.37 sh -c "head -c 20000 /dev/zero | tr \"\\0\" x; echo" > /dev/null
$ grep -E "^\[|short_message" g.log
[chunk 1 of 12, id f6f456e91952b6a4, 1420 bytes]
[chunk 2 of 12, id f6f456e91952b6a4, 1420 bytes]
[chunk 3 of 12, id f6f456e91952b6a4, 1420 bytes]
[chunk 4 of 12, id f6f456e91952b6a4, 1420 bytes]
[chunk 5 of 12, id f6f456e91952b6a4, 1420 bytes]
[chunk 6 of 12, id f6f456e91952b6a4, 1420 bytes]
[chunk 7 of 12, id f6f456e91952b6a4, 1420 bytes]
[chunk 8 of 12, id f6f456e91952b6a4, 1420 bytes]
[chunk 9 of 12, id f6f456e91952b6a4, 1420 bytes]
[chunk 10 of 12, id f6f456e91952b6a4, 1420 bytes]
[chunk 11 of 12, id f6f456e91952b6a4, 1420 bytes]
[chunk 12 of 12, id f6f456e91952b6a4, 1361 bytes]
[chunked none 16837 bytes, 16837 bytes]
  "short_message": "<16384 characters>",
[chunk 1 of 3, id 0554813ebb256b0c, 1420 bytes]
[chunk 2 of 3, id 0554813ebb256b0c, 1420 bytes]
[chunk 3 of 3, id 0554813ebb256b0c, 1265 bytes]
[chunked none 4069 bytes, 4069 bytes]
  "short_message": "<3616 characters>",
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 busybox:1.37 sh -c "head -c 20000 /dev/zero | tr \"\\0\" x; echo" > /dev/null
$ grep -E "^\[|short_message" g.log
[gzip 392 bytes, 16836 bytes]
  "short_message": "<3616 characters>",
```

```text
[gzip 392 bytes, 16836 bytes]
  "short_message": "<16384 characters>",
[gzip 363 bytes, 4068 bytes]
  "short_message": "<3616 characters>",
```

Each 16 KiB piece is its own GELF message, with no field saying they belong together. Chunking splits one message into datagrams; if one chunk is lost, the receiver drops the whole message. With gzip, 16,836 bytes of `x` shrank to 392 and needed no chunks.

### Attributes, empty lines and TTYs

```console runnable
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 --label team=web --label _private=yes --log-opt labels=team,_private -e REGION=eu --log-opt env=REGION --log-opt tag="{{.Name}}" --name g2 busybox:1.37 echo attributes
attributes
$ grep -E "\"_(team|private|REGION|tag)\"" g.log
  "_REGION": "eu",
  "_private": "yes",
  "_tag": "g2",
  "_team": "web",
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 busybox:1.37 sh -c "echo; echo after-empty"

after-empty
$ grep short_message g.log
  "short_message": "after-empty",
$ docker run -t --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 busybox:1.37 echo with a tty > /dev/null
$ grep short_message g.log
  "short_message": "with a tty\r",
```

- Attributes become additional fields: an `_` is added in front, unless the name already starts with one, so `_private` stays `_private`.
- The empty line was not sent (from the source, as in syslog).
- With `-t`, the terminal ends lines with `\r\n`; Docker strips the `\n`, and the `\r` stays in the message.

### TCP

Over TCP, each message is JSON followed by a null byte, and never compressed:

```console runnable
$ docker run --rm --log-driver gelf --log-opt gelf-address=tcp://127.0.0.1:12202 busybox:1.37 echo over tcp
over tcp
$ grep -E "^\[|short_message" gt.log
[tcp, null-terminated, 419 bytes]
  "short_message": "over tcp",
```

`gelf-tcp-max-reconnect` (3 by default) and `gelf-tcp-reconnect-delay` (1 second) control what happens when the connection drops (from the docs). As with syslog, TCP must connect at start, and UDP never fails:

```console runnable
$ docker run --rm --log-driver gelf --log-opt gelf-address=tcp://127.0.0.1:12202 busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: gelf: cannot connect to GELF endpoint: 127.0.0.1:12202 dial tcp 127.0.0.1:12202: connect: connection refused

Run 'docker run --help' for more information
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12299 busybox:1.37 echo nobody listens
nobody listens
```

### GELF errors

All of these fail at creation:

```console runnable
$ docker run --rm --log-driver gelf busybox:1.37 true
docker: Error response from daemon: gelf-address is a required parameter

Run 'docker run --help' for more information
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1 busybox:1.37 true
docker: Error response from daemon: gelf: please provide gelf-address as proto://host:port

Run 'docker run --help' for more information
$ docker run --rm --log-driver gelf --log-opt gelf-address=http://127.0.0.1:12201 busybox:1.37 true
docker: Error response from daemon: gelf: endpoint needs to be TCP or UDP

Run 'docker run --help' for more information
$ docker run --rm --log-driver gelf --log-opt gelf-address=tcp://127.0.0.1:12202 --log-opt gelf-compression-type=gzip busybox:1.37 true
docker: Error response from daemon: compression is only supported on UDP

Run 'docker run --help' for more information
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 --log-opt gelf-compression-type=brotli busybox:1.37 true
docker: Error response from daemon: unknown value "brotli" for log opt "gelf-compression-type" for gelf log driver

Run 'docker run --help' for more information
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 --log-opt gelf-compression-level=10 busybox:1.37 true
docker: Error response from daemon: unknown value "10" for log opt "gelf-compression-level" for gelf log driver

Run 'docker run --help' for more information
$ docker run --rm --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 --log-opt gelf-tcp-max-reconnect=3 busybox:1.37 true
docker: Error response from daemon: "gelf-tcp-max-reconnect" is only valid for TCP

Run 'docker run --help' for more information
```

Unlike syslog, GELF has no default address and no Unix sockets, and the port is required.

```quiz
id: gelf-level
question: "Which `gelf-compression-level` sends GELF messages over UDP without compressing them?"
options:
  - text: "None of them does it well: 0 still wraps each message in gzip, stored; use gelf-compression-type=none"
    correct: true
  - text: "-1"
    why: "-1 is the compressor's default level: a 439-byte message went out as 305 bytes."
  - text: "1"
    why: "1 is the fastest real compression."
  - text: "9"
    why: "9 is the strongest compression."
explain: "The docs say -1 or 0 disable compression; in practice -1 compresses and 0 makes messages larger."
```

## Fluentd

The `fluentd` driver speaks Fluentd's Forward protocol: msgpack-encoded arrays over TCP or a Unix socket. By default it connects to `127.0.0.1:24224`, and without a server the container does not start, unless `fluentd-async` is set:

```console runnable
$ docker run --rm --log-driver fluentd busybox:1.37 echo nobody listens
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: dial tcp 127.0.0.1:24224: connect: connection refused

Run 'docker run --help' for more information
$ docker run --rm --log-driver fluentd --log-opt fluentd-async=true busybox:1.37 echo async; echo "exit $?"
async
exit 0
```

With `fluentd-async=true`, the daemon connects in the background and buffers lines until it can (from the docs); this container exited before any server appeared, so its line went nowhere.

### What arrives

`fluentrecv.py` decodes each message and prints its three parts: the tag, the time, the record, and the option map when there is one:

```console runnable
$ docker run --name f1 --log-driver fluentd busybox:1.37 sh -c "echo to stdout; echo to stderr >&2"
to stderr
to stdout
$ cat f.log
tag=7b3c987e7198 time=1790723344 (147 bytes)
record={"container_id": "7b3c987e71989de1d3508d9276a8fee4cd71139725436a543085750fe76fdf7f", "container_name": "/f1", "log": "to stderr", "source": "stderr"}
option={}
tag=7b3c987e7198 time=1790723344 (147 bytes)
record={"container_id": "7b3c987e71989de1d3508d9276a8fee4cd71139725436a543085750fe76fdf7f", "container_name": "/f1", "log": "to stdout", "source": "stdout"}
option={}
```

- **The tag** is Fluentd's routing key, the short container ID by default.
- **The time** is whole seconds.
- **The record** has four fields: `container_id` (full), `container_name`, `source` (`stdout` or `stderr`) and `log`, the line. The name keeps Docker's internal leading slash, `/f1`, which the docs' table does not mention.
- **The option map** is empty.

`fluentd-sub-second-precision=true` sends the time as Fluentd's EventTime, seconds and nanoseconds:

```console runnable
$ docker run --rm --log-driver fluentd --log-opt fluentd-sub-second-precision=true busybox:1.37 echo precise
precise
$ cat f.log
tag=5e664d53ecdd time=EventTime(1790723345, 241520217) (161 bytes)
record={"container_id": "5e664d53ecdd89f4e17e99677a93cda88eaf01167d132eb10076bda6000a55f9", "container_name": "/ecstatic_kare", "log": "precise", "source": "stdout"}
option={}
```

`fluentd-request-ack=true` (not in the docs' list) asks the server to confirm each message: the option map carries a `chunk` ID, and the server must answer with `{"ack": "<same ID>"}`, which `fluentrecv.py` does:

```console runnable
$ docker run --rm --log-driver fluentd --log-opt fluentd-request-ack=true busybox:1.37 echo acked
acked
$ cat f.log
tag=a1e7def47b24 time=1790723346 (184 bytes)
record={"container_id": "a1e7def47b24da45d326dacd883043b6144c9ee392c604d70b72b5ea2619d55b", "container_name": "/great_jepsen", "log": "acked", "source": "stdout"}
option={"chunk": "EkW8agAAAACavnImyCQYGw=="}
```

### Tags, attributes and long lines

```console runnable
$ docker run --rm --name f2 --log-driver fluentd --log-opt tag="docker.{{.Name}}" --label team=web --log-opt labels=team -e team=from-env --log-opt env=team busybox:1.37 echo attributes
attributes
$ cat f.log
tag=docker.f2 time=1790723346 (159 bytes)
record={"container_id": "be11d6ed3ff7cfff86347cc2043e61ba5f3391614fb9b07df26adf990f5c81b8", "container_name": "/f2", "log": "attributes", "source": "stdout", "team": "from-env"}
option={}
$ docker run --rm --log-driver fluentd busybox:1.37 sh -c "head -c 20000 /dev/zero | tr \"\\0\" x; echo" > /dev/null
$ cat f.log
tag=544debfe9f2d time=1790723347 (16673 bytes)
record={"container_id": "544debfe9f2d5dd90a9038a9f11814467d349473901a2d0917110347e589265a", "container_name": "/objective_golick", "log": "<16384 characters>", "partial_id": "c1d8e5758239138b5fe09824b2e15429b4cee76f1307565f56b5f9f71c0aeff4", "partial_last": "false", "partial_message": "true", "partial_ordinal": "1", "source": "stdout"}
option={}
tag=544debfe9f2d time=1790723347 (3904 bytes)
record={"container_id": "544debfe9f2d5dd90a9038a9f11814467d349473901a2d0917110347e589265a", "container_name": "/objective_golick", "log": "<3616 characters>", "partial_id": "c1d8e5758239138b5fe09824b2e15429b4cee76f1307565f56b5f9f71c0aeff4", "partial_last": "true", "partial_message": "true", "partial_ordinal": "2", "source": "stdout"}
option={}
```

- The label `team=web` and the variable `team=from-env` collided, and the variable won, as the docs say. Attributes are added to the record under their own names.
- A long line's pieces carry `partial_message`, `partial_id`, `partial_ordinal` and `partial_last`, like journald's fields. Here `partial_message` is `true` on both pieces.

A Unix socket works too:

```console runnable
$ docker run --rm --log-driver fluentd --log-opt fluentd-address=unix:///root/lab/rl/fluent.sock busybox:1.37 echo over a unix socket
over a unix socket
$ cat fu.log
tag=3d770169b93f time=1790723348 (166 bytes)
record={"container_id": "3d770169b93fbaf7584a6d85fd4caf522222720afc130cfc558550f84fba6dba", "container_name": "/nifty_banzai", "log": "over a unix socket", "source": "stdout"}
option={}
```

### The docs' Fluentd, for real

The docs test the driver with Fluentd's own image and a configuration that prints everything it receives:

```console runnable
$ cat test.conf
<source>
  @type forward
</source>
<match *>
  @type stdout
</match>
$ docker pull -q fluent/fluentd:latest
docker.io/fluent/fluentd:latest
$ docker image ls fluent/fluentd:latest --format "{{.Repository}}:{{.Tag}} {{.Size}}"
fluent/fluentd:latest 309MB
$ docker run -d --name fluentd -p 24224:24224 -v /home/learner/lab/rl/fluentd/test.conf:/fluentd/etc/test.conf -e FLUENTD_CONF=test.conf fluent/fluentd:latest
2f0eacfffddc3a827f7144567c22aee71a453b29c09883e21e1e15a493e86847
$ docker logs fluentd 2>&1 | tail -4
2026-09-29 23:10:18 +0000 [info]: adding source type="forward"
2026-09-29 23:10:18 +0000 [info]: #0 starting fluentd worker pid=20 ppid=7 worker=0
2026-09-29 23:10:18 +0000 [info]: #0 listening port port=24224 bind="0.0.0.0"
2026-09-29 23:10:18 +0000 [info]: #0 fluentd worker is now running worker=0
```

- `<source> @type forward` listens for the Forward protocol on port 24224.
- `<match *>` sends matching events to `@type stdout`, Fluentd's own output, which `docker logs fluentd` reads.
- `-p 24224:24224` publishes the port on the host, where the daemon connects.

Three containers log to it:

```console runnable
$ docker run --rm --log-driver=fluentd busybox:1.37 sh -c "echo hello fluentd; echo oops >&2"
hello fluentd
oops
$ docker run --rm --log-driver=fluentd --log-opt tag="docker.{{.Name}}" --name web busybox:1.37 echo tagged line
tagged line
$ docker run --rm --log-driver=fluentd --log-opt fluentd-sub-second-precision=true busybox:1.37 echo sub-second
sub-second
$ docker logs fluentd 2>&1 | tail -4
2026-09-29 23:10:21.000000000 +0000 85b786104d9e: {"container_id":"85b786104d9e35897cbc4f8e91d2402bef279d00a38b11b8b06bbc84aa9c4cea","container_name":"/elastic_kapitsa","source":"stderr","log":"oops"}
2026-09-29 23:10:21.000000000 +0000 85b786104d9e: {"container_id":"85b786104d9e35897cbc4f8e91d2402bef279d00a38b11b8b06bbc84aa9c4cea","container_name":"/elastic_kapitsa","source":"stdout","log":"hello fluentd"}
2026-09-29 23:10:22 +0000 [warn]: #0 no patterns matched tag="docker.web"
2026-09-29 23:10:22.662544920 +0000 5c15949862a9: {"container_id":"5c15949862a96e910e4ccc4df15fe2f4d9bd58d11d91701d9e41ccd89d5a464f","container_name":"/eloquent_carson","source":"stdout","log":"sub-second"}
$ docker exec fluentd fluentd --version
fluentd 1.19.3
```

Each event prints as its time, its tag, and the record. The first container's times end in `.000000000`, whole seconds; the third's has nanoseconds. The second container's line **was dropped**: `*` in a Fluentd match pattern matches one part of a tag, and `docker.web` has two. The docs' own example tag, `docker.{{.ID}}`, would be dropped by the docs' own configuration. Use `<match docker.**>`, or `**` for everything.

### Fluentd options

| Option | Default | Values |
| --- | --- | --- |
| `fluentd-address` | `127.0.0.1:24224` | `host:port`, `tcp://host:port`, `unix:///path` |
| `fluentd-async` | `false` | a boolean; connect in the background and buffer |
| `fluentd-async-reconnect-interval` | not set | a Go duration from `100ms` to `10s` |
| `fluentd-buffer-limit` | 1,048,576 | the buffer size, such as `8m` |
| `fluentd-retry-wait` | `1s` | a Go duration |
| `fluentd-max-retries` | 2,147,483,647 | up to 2³¹ − 1 |
| `fluentd-sub-second-precision` | `false` | EventTime with nanoseconds |
| `fluentd-request-ack` | `false` | wait for the server's ack (not in the docs) |
| `fluentd-write-timeout`, `fluentd-read-timeout` | none | Go durations (the read timeout is not in the docs) |

Three rows disagree with the docs, and the errors show it:

```console runnable
$ docker run --rm --log-driver fluentd --log-opt fluentd-async=true --log-opt fluentd-async-reconnect-interval=500 busybox:1.37 true
docker: Error response from daemon: invalid value for fluentd-async-reconnect-interval: time: missing unit in duration "500"

Run 'docker run --help' for more information
$ docker run --rm --log-driver fluentd --log-opt fluentd-async=true --log-opt fluentd-async-reconnect-interval=50ms busybox:1.37 true
docker: Error response from daemon: invalid value for fluentd-async-reconnect-interval: value ("50ms") must be between 100ms and 10s

Run 'docker run --help' for more information
$ docker run --rm --log-driver fluentd --log-opt fluentd-retry-wait=1000 busybox:1.37 true
docker: Error response from daemon: time: missing unit in duration "1000"

Run 'docker run --help' for more information
$ docker run --rm --log-driver fluentd --log-opt fluentd-max-retries=4294967295 busybox:1.37 true
docker: Error response from daemon: invalid fluentd-max-retries: value out of range

Run 'docker run --help' for more information
```

- The docs say the reconnect interval is "in milliseconds"; it is a duration with a unit, `500ms`.
- `fluentd-retry-wait` also needs a unit, `1s`.
- The docs give the default number of retries as `4294967295` (2³² − 1); that value is refused, and the real default is 2³¹ − 1 (from the source: `math.MaxInt32`).

The other errors:

```console runnable
$ docker run --rm --log-driver fluentd --log-opt fluentd-address=udp://127.0.0.1:24224 busybox:1.37 true
docker: Error response from daemon: invalid fluentd-address (udp://127.0.0.1:24224): unsupported scheme: 'udp'

Run 'docker run --help' for more information
$ docker run --rm --log-driver fluentd --log-opt fluentd-address=127.0.0.1:70000 busybox:1.37 true
docker: Error response from daemon: invalid fluentd-address (127.0.0.1:70000): invalid port: strconv.ParseUint: parsing "70000": value out of range

Run 'docker run --help' for more information
$ docker run --rm --log-driver fluentd --log-opt fluentd-buffer-limit=lots busybox:1.37 true
docker: Error response from daemon: invalid size: 'lots'

Run 'docker run --help' for more information
$ docker run --rm --log-driver fluentd --log-opt fluentd-write-timeout=-1s busybox:1.37 true
docker: Error response from daemon: invalid value for fluentd-write-timeout: value must be a duration that is non-negative

Run 'docker run --help' for more information
$ docker run --rm --log-driver fluentd --log-opt fluentd-async=maybe busybox:1.37 true
docker: Error response from daemon: strconv.ParseBool: parsing "maybe": invalid syntax

Run 'docker run --help' for more information
$ docker run --rm --log-driver fluentd --log-opt fluentd-host=x busybox:1.37 true
docker: Error response from daemon: unknown log opt 'fluentd-host' for fluentd log driver

Run 'docker run --help' for more information
```

```quiz
id: fluentd-match
question: "Fluentd's configuration has `<match *>`, and containers log with `--log-opt tag=docker.{{.Name}}`. What does Fluentd do with their events?"
options:
  - text: "Drops them with the warning no patterns matched, because * matches a single tag part"
    correct: true
  - text: "Prints them: * matches every tag"
    why: "That is **; * stops at the dot."
  - text: "Refuses the connection"
    why: "The connection is accepted; routing happens per event."
  - text: "Prints them under the tag docker"
    why: "Fluentd never shortens a tag."
explain: "Use <match docker.**>, or ** to match everything."
```

## docker logs with a remote driver

None of the four drivers above can be read back by Docker (journald only in some builds). Instead, the Engine keeps a second copy of every line in a local file: the **dual logging cache**. The daemon logs when it turns the cache on for a container:

```console runnable
$ docker logs s1
to stderr
to stdout
$ sudo ls /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" s1)/
checkpoints
config.v2.json
container-cached.log
hostconfig.json
hostname
hosts
mounts
resolv.conf
resolv.conf.hash
$ sudo ls -l /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" s1)/container-cached.log | awk "{print \$1, \$5, \$9}" | sed "s|/var/lib/docker/containers/[0-9a-f]*/||"
-rw-r----- 74 container-cached.log
$ docker inspect -f "{{json .HostConfig.LogConfig}} [{{.LogPath}}]" s1
{"Type":"syslog","Config":{"syslog-address":"udp://127.0.0.1:5514"}} []
$ sudo sandbox-dockerd logs 40 | grep -i "does not support reads"
time="2026-09-29T21:19:53.610504093Z" level=info msg="Configured log driver does not support reads, enabling local file cache for container logs" container=7c91243178cfd8e26fd7ab5a1bd38b598787d781cf2b4613c77131def65eee07 driver=syslog
```

`container-cached.log` is written by the `local` driver, in its binary format: 74 bytes for two short lines. `LogPath` stays empty.

```diagram log-delivery
Each line goes to the driver first, then to the cache. The dashed ring buffers exist only in the modes shown.
```

The cache also keeps the attributes that syslog cannot send:

```console runnable
$ docker run -d --name c3 --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt labels=team --label team=web --log-opt tag=app busybox:1.37 sh -c "echo details; sleep 1d"
246d3a974184d4e839b675a2cd2b170362f3b1861e48524ae9200a1572634d94
$ docker logs --details c3
tag=app,team=web details
```

### The cache options

The docs list four options, the `local` driver's with a `cache-` prefix: `cache-disabled`, `cache-max-size` (`20m`), `cache-max-file` (`5`) and `cache-compress` (`true`). Only the first one does anything:

```console runnable
$ docker run -d --name c1 --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt cache-max-size=1k --log-opt cache-max-file=2 --log-opt cache-compress=false busybox:1.37 sh -c "i=0; while [ \$i -lt 200 ]; do i=\$((i+1)); echo line \$i; done; sleep 1d"
8b3403c8247c454e35ee56f41ef5b6677c37b9430700a45be610d3d0f30b04ee
$ sudo ls -l /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" c1)/ | grep cached | awk "{print \$5, \$9}"
7092 container-cached.log
$ docker logs c1 | wc -l
200
$ docker run --rm --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt cache-max-size=abc busybox:1.37 true
```

With `cache-max-size=1k` and two files, 200 lines should have rotated; instead one 7,092-byte file holds them all, and even `abc` is accepted. The cache is created with the container's own options, where the `local` driver looks for `max-size`, `max-file` and `compress` without the prefix (from the source: `WithLocalCache` passes `info` unchanged), and a remote driver refuses those. So the cache always uses the `local` defaults: 5 files of 20 MiB, compressed.

`cache-disabled` works:

```console runnable
$ docker run -d --name c2 --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt cache-disabled=true busybox:1.37 sh -c "echo not cached; sleep 1d"
69c45b686f741c28ecd060f798b8fedcf4ac4d88df8b6504a043f3a3627fb4ce
$ docker logs c2
Error response from daemon: configured logging driver does not support reading
$ sudo ls /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" c2)/ | grep -c cached
0
$ docker run --rm --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt cache-disabled=maybe busybox:1.37 true
docker: Error response from daemon: invalid value for option cache-disabled: maybe

Run 'docker run --help' for more information
$ docker run --rm --log-driver syslog --log-opt syslog-address=udp://127.0.0.1:5514 --log-opt cache-nope=1 busybox:1.37 true
docker: Error response from daemon: unknown log opt 'cache-nope' for syslog log driver

Run 'docker run --help' for more information
$ docker run --rm --log-driver json-file --log-opt cache-disabled=true busybox:1.37 echo json-file ignores it
json-file ignores it
```

Every driver accepts the `cache-` options; drivers that read their own files ignore them.

### Cache defaults in daemon.json

The docs' example sets a remote driver as the default and disables the cache. With syslog:

```json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"],
  "log-driver": "syslog",
  "log-opts": {
    "syslog-address": "udp://127.0.0.1:5514",
    "cache-disabled": "true"
  }
}
```

(`hosts` and `registry-mirrors` are this sandbox's own settings.) After a restart, the docs' step 2 runs:

```console runnable
$ docker info --format "{{.LoggingDriver}}"
syslog
$ docker run -d busybox:1.37 --name testlog top
cd3f00fa4abbc72f36ade0d3f6f0b45dbb0c4e8616f491df94410af9a0f4bd6e
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "--name": executable file not found in $PATH

Run 'docker run --help' for more information
$ docker ps -a --latest --format "{{.Status}} {{.Command}}"
Created "--name testlog top"
```

The docs' command puts `--name testlog` after the image, where it becomes the command. With the options in the right place:

```console runnable
$ docker run -d --name testlog busybox:1.37 top
acda9f1c7e5358afa5918f81e0576072e053ee14b519fac42491c7c4b4a52a60
$ docker logs testlog
Error response from daemon: configured logging driver does not support reading
$ docker inspect -f "{{json .HostConfig.LogConfig}}" testlog
{"Type":"syslog","Config":{"cache-disabled":"true","syslog-address":"udp://127.0.0.1:5514"}}
$ docker run -d --name jf --log-driver json-file busybox:1.37 echo json
48e0fbb9385b22a81e1c68b052f159d0e85bf826f028010c4f9dfcf3a090fcc6
$ docker inspect -f "{{json .HostConfig.LogConfig}}" jf
{"Type":"json-file","Config":{"cache-disabled":"true"}}
$ docker logs jf
json
$ docker run -d --name gl --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 busybox:1.37 echo gelf
381c6bfae496ba4fb9c85a2dface040e2c1cf638d8aac4abb13cc987cea80eb0
$ docker inspect -f "{{json .HostConfig.LogConfig}}" gl
{"Type":"gelf","Config":{"cache-disabled":"true","gelf-address":"udp://127.0.0.1:12201"}}
$ docker run -d --name glc --log-driver gelf --log-opt gelf-address=udp://127.0.0.1:12201 --log-opt cache-disabled=false busybox:1.37 echo gelf cached
d66371be04fb7766e74bdb9de24d074f5645a1f5bd68f98ff579bc8f1c6f8f21
$ docker logs glc
gelf cached
```

The previous lesson showed that daemon-wide options reach only containers of the default driver. The `cache-` options are the exception: they are copied into **every** new container (from the source: `MergeDefaultLogConfig`), so `gl`, a GELF container, got `cache-disabled` too. `json-file` ignores it, and a container's own `cache-disabled=false` wins.

## When the receiver is slow or gone

Every line goes through the cache wrapper in the diagram: the driver first, then the cache. Three facts from the source decide what is lost:

- A line the driver **fails** to send is not written to the cache either (the docs: "If a container using a logging driver or plugin that sends logs remotely has a network issue, no `write` to the local cache occurs").
- The cache has its own ring buffer of 1 MB unless `mode=blocking` is set explicitly, so it can drop lines when it cannot keep up.
- Errors go to the daemon's log as `Error writing log message`, at most 333 per second (from the source: "Rates based on journald defaults of 10,000 messages in 30s").

### Blocking

A server that reads only 4 KB every 10 ms (`recv.py slow`) stands in for a slow log service, and a container writes 200,000 lines of 72 characters as fast as it can:

```console runnable
$ docker run -d --name blk --log-driver syslog --log-opt syslog-address=tcp://127.0.0.1:5516 busybox:1.37 sh -c "yes 0123456789abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuvwxyz | head -n 200000; echo finished"
a9f9e4924e2c893cb3817214cfe40d7fba3ce2a94fa54969d47f9b58bbc4f6ce
$ docker inspect -f "{{.State.Status}}" blk
running
$ wc -l < slow.log
15342
$ docker logs blk | wc -l
50484
$ ss -tn "( dport = :5516 )"
State Recv-Q Send-Q  Local Address:Port  Peer Address:Port
ESTAB 0      3849728     127.0.0.1:40400    127.0.0.1:5516
```

Five seconds later the container is still running: in the default blocking mode, its writes wait for the driver. The server has 15,342 lines, but the cache already has 50,484. The difference, about 35,000 lines of 111 bytes, sits in the kernel's send buffer: `Send-Q` is 3,849,728 bytes. The driver counts a line as sent once the kernel accepts it.

Then the server dies. In this run:

```console runnable
$ docker inspect -f "{{.State.Status}}" blk
exited
$ docker logs blk | wc -l
Error response from daemon: dial tcp 127.0.0.1:5516: connect: connection refused
0
$ docker logs blk | wc -l
51021
$ docker logs blk | tail -1
0123456789abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuvwxyz
$ wc -l < slow3.log
16413
```

- Every line after the crash failed to send, fast, so the container ran to the end and exited. Those lines were not cached: the cache stops at 51,021, and `finished` is not in it.
- The 3.8 MB in the send buffer were lost too: the server received 16,413 lines in all.
- **`docker logs` on a stopped container starts the driver again**, which dials the server; with the server down, it fails, although the cache file is right there. The second `docker logs` ran after a plain TCP server was started on the port again.

Timing changes the details: in another run, the container was still running three seconds after the kill, and when a server listened again, the driver reconnected on its next line, so the rest of the lines, `finished` included, reached the new server; the cache then held 76,075 of the 200,001 lines, and the daemon logged 1,473 `Error writing log message` lines for the ones in between.

### Non-blocking

The same container, with `mode=non-blocking` and a 1 MB buffer:

```console runnable
$ docker run -d --name nb --log-driver syslog --log-opt syslog-address=tcp://127.0.0.1:5517 --log-opt mode=non-blocking --log-opt max-buffer-size=1m busybox:1.37 sh -c "yes 0123456789abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuvwxyz | head -n 200000; echo finished"
c4ce7f4766e6131601a5760b2e3763a0fe8c96ea0eb50d5e9aeb4ec6dbc63ebd
$ docker inspect -f "{{.State.Status}} {{.State.ExitCode}}" nb
exited 0
$ docker logs nb | wc -l
123890
$ docker logs nb | tail -1
finished
$ wc -l < slow2.log
53059
$ tail -1 slow2.log
<30>Sep 29 21:22:22 c4ce7f4766e6[51]: finished
$ grep -c finished slow2.log
1
```

- The container finished within three seconds: its writes never waited.
- The server received 53,059 lines once the buffer drained, `finished` among them: whatever did not fit in the 1 MB buffer while it was full was dropped, silently.
- The cache has 123,890 lines: its own ring buffer, also 1 MB, dropped lines too.

| | blocking (default) | non-blocking |
| --- | --- | --- |
| slow receiver | the application waits | lines are dropped when the buffer is full |
| receiver gone (TCP) | lines fail, are logged as errors and are not cached | the same, after the buffer |
| `docker logs` | complete up to the failures | can miss lines too |

```quiz
id: stopped-remote
question: "A container logged to `syslog-address=tcp://logs:514` and has exited. The syslog server is down. What does `docker logs` do?"
options:
  - text: "Fails with connection refused: it starts the driver again, which dials the server"
    correct: true
  - text: "Prints the cached lines, since the cache is a local file"
    why: "The cache is read through the driver wrapper, which must be created first."
  - text: "Prints nothing and exits 0"
    why: "It prints the daemon's error."
  - text: "Prints the lines the server never received"
    why: "Nothing is printed until the driver can be created."
explain: "For a running container, docker logs uses the driver already open; for a stopped one, it creates it again."
```

```quiz
id: cache-max-size
question: "A GELF container runs with `--log-opt cache-max-size=10m --log-opt cache-max-file=2`. How much can its dual logging cache hold?"
options:
  - text: "About 100 MiB: the cache ignores these options and uses the local driver's defaults, 5 files of 20 MiB"
    correct: true
  - text: "20 MB in two files"
    why: "That is what the docs promise, but the cache is built without the cache- prefixed values."
  - text: "Nothing: those options disable the cache"
    why: "Only cache-disabled does that."
  - text: "The run fails: GELF does not accept cache options"
    why: "Every driver accepts them."
explain: "Only cache-disabled has an effect."
```

```command
id: syslog-tls-cmd
question: "Run `nginx:alpine` in the background as `web`, sending logs to the syslog server `logs.example.com` on port 6514 over TLS, trusting the CA in `/etc/docker/logs-ca.pem`."
accept:
  - docker run -d --name web --log-driver syslog --log-opt syslog-address=tcp+tls://logs.example.com:6514 --log-opt syslog-tls-ca-cert=/etc/docker/logs-ca.pem nginx:alpine
  - docker run -d --name web --log-driver syslog --log-opt syslog-tls-ca-cert=/etc/docker/logs-ca.pem --log-opt syslog-address=tcp+tls://logs.example.com:6514 nginx:alpine
pattern: '^docker (container )?run -d --name web --log-driver[ =]syslog (--log-opt[ =]syslog-address=tcp\+tls://logs\.example\.com:6514 --log-opt[ =]syslog-tls-ca-cert=/etc/docker/logs-ca\.pem|--log-opt[ =]syslog-tls-ca-cert=/etc/docker/logs-ca\.pem --log-opt[ =]syslog-address=tcp\+tls://logs\.example\.com:6514) nginx:alpine$'
placeholder: docker run -d --name web …
```

## Practice

The tasks need no receiver: UDP never fails to connect, and `fluentd-async` connects in the background.

```task
id: syslog-rfc5424
title: Syslog in RFC 5424 format
goal: |
  Run `busybox` in the background as `sys-web`, running `sh -c 'while true; do echo tick; sleep 1; done'`, with the `syslog` driver:

  - to `udp://127.0.0.1:5514`
  - in the `rfc5424micro` format
  - with the facility `local3`
  - with the container's name as the tag, from a template

  Then read its last line with `docker logs`.
checks:
  - name: sys-web sends to UDP 5514 in rfc5424micro with local3
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "syslog-address"}} {{index .HostConfig.LogConfig.Config "syslog-format"}} {{index .HostConfig.LogConfig.Config "syslog-facility"}}' sys-web
    expect: syslog udp://127.0.0.1:5514 rfc5424micro local3
  - name: The tag is the name template
    run: docker inspect -f '{{index .HostConfig.LogConfig.Config "tag"}}' sys-web
    match: '^\{\{ ?\.Name ?\}\}$'
  - name: docker logs reads the cache
    run: sleep 2; docker logs -n 1 sys-web
    expect: tick
solution: |
  docker run -d --name sys-web --log-driver syslog \
    --log-opt syslog-address=udp://127.0.0.1:5514 \
    --log-opt syslog-format=rfc5424micro --log-opt syslog-facility=local3 \
    --log-opt tag='{{.Name}}' \
    busybox sh -c 'while true; do echo tick; sleep 1; done'
  docker logs -n 1 sys-web
```

```task
id: fluentd-async
title: A container that starts before Fluentd
goal: |
  No Fluentd runs on this machine. Run `busybox` in the background as `shipper`, running `sh -c 'echo started; sleep 1d'`, with the `fluentd` driver to `tcp://127.0.0.1:24224`, the tag `docker.<container name>` from a template, and whatever option lets it start anyway.
hints:
  - "Without it, the start fails with connection refused."
checks:
  - name: shipper is running
    run: docker inspect -f '{{.State.Running}}' shipper
    expect: "true"
  - name: It uses fluentd, async, to 127.0.0.1:24224
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "fluentd-address"}} {{index .HostConfig.LogConfig.Config "fluentd-async"}}' shipper
    expect: fluentd tcp://127.0.0.1:24224 true
  - name: The tag starts with docker. and uses the name
    run: docker inspect -f '{{index .HostConfig.LogConfig.Config "tag"}}' shipper
    match: '^docker\.\{\{ ?\.Name ?\}\}$'
  - name: docker logs shows the line from the cache
    run: docker logs shipper
    expect: started
solution: |
  docker run -d --name shipper --log-driver fluentd \
    --log-opt fluentd-address=tcp://127.0.0.1:24224 --log-opt fluentd-async=true \
    --log-opt tag='docker.{{.Name}}' \
    busybox sh -c 'echo started; sleep 1d'
```

```task
id: gelf-no-cache
title: GELF without a local copy
goal: |
  Run `busybox` in the background as `quiet`, running `sh -c 'echo secret-ish; sleep 1d'`, with the `gelf` driver to `udp://127.0.0.1:12201`, **without compression**, and with no local copy of its lines, so that `docker logs quiet` fails.
checks:
  - name: quiet sends uncompressed GELF over UDP
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "gelf-address"}} {{index .HostConfig.LogConfig.Config "gelf-compression-type"}}' quiet
    expect: gelf udp://127.0.0.1:12201 none
  - name: docker logs cannot read it
    run: docker logs quiet 2>&1 | grep -o 'does not support reading'
    expect: does not support reading
  - name: No cache file exists
    run: id=$(docker inspect -f '{{.Id}}' quiet) && sudo ls /var/lib/docker/containers/$id/ | grep -c cached
    expect: "0"
solution: |
  docker run -d --name quiet --log-driver gelf \
    --log-opt gelf-address=udp://127.0.0.1:12201 --log-opt gelf-compression-type=none \
    --log-opt cache-disabled=true \
    busybox sh -c 'echo secret-ish; sleep 1d'
```

```exercise
id: compose-remote-logging
title: Remote logging in Compose
prompt: |
  Write a Compose file for the project `remotelog` with two services:

  - `web`: `httpd:alpine`, logging to syslog at `udp://127.0.0.1:5514` in `rfc5424` format, with the tag `{{.Name}}`
  - `worker`: `busybox` running `sleep 1d`, logging to Fluentd at `127.0.0.1:24224` in the background (no Fluentd runs here)

  Remember that a Compose file needs `$$` for a literal `$`, but `{{` needs no escaping.
file: /home/learner/lab/m09/remotelog/compose.yaml
lang: yaml
starter: |
  name: remotelog
  services:
before: cd /home/learner/lab/m09/remotelog 2>/dev/null && docker compose down >/dev/null 2>&1; true
checks:
  - name: The project starts
    run: cd /home/learner/lab/m09/remotelog && docker compose up -d >/dev/null 2>&1 && echo started
    expect: started
  - name: web logs to syslog in rfc5424 with the name tag
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "syslog-address"}} {{index .HostConfig.LogConfig.Config "syslog-format"}} {{index .HostConfig.LogConfig.Config "tag"}}' remotelog-web-1
    expect: syslog udp://127.0.0.1:5514 rfc5424 {{.Name}}
  - name: worker logs to fluentd, async
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "fluentd-async"}} {{.State.Running}}' remotelog-worker-1
    expect: fluentd true true
solution: |
  name: remotelog
  services:
    web:
      image: httpd:alpine
      logging:
        driver: syslog
        options:
          syslog-address: "udp://127.0.0.1:5514"
          syslog-format: rfc5424
          tag: "{{.Name}}"
    worker:
      image: busybox
      command: ["sleep", "1d"]
      logging:
        driver: fluentd
        options:
          fluentd-address: "127.0.0.1:24224"
          fluentd-async: "true"
```

```mistakes Common mistakes
- **Thinking the container connects to the log service.** The daemon does, from the host: `127.0.0.1` is the host.
- **Using TCP or TLS without a running server.** The container does not start; UDP never fails, and silently loses lines instead.
- **Writing `syslog-tls-skip-verify=false`** to turn verification on. Any value skips it; leave the option out.
- **Checking mutual TLS by the container's exit code.** A missing client certificate loses the lines without an error.
- **Setting `gelf-compression-level=-1` to turn compression off.** Use `gelf-compression-type=none`.
- **Numbers without units** for `fluentd-retry-wait` and `fluentd-async-reconnect-interval`: they are durations, `1s` and `500ms`.
- **Routing Docker's tags with `<match *>` in Fluentd.** `docker.web` needs `docker.**`.
- **Relying on `cache-max-size`, `cache-max-file` and `cache-compress`.** They are accepted and ignored.
- **Expecting `docker logs` to work for a stopped container whose TCP log server is down.**
- **Choosing non-blocking mode and expecting every line.** It trades lines for the application's speed, in the driver and in the cache.
```
