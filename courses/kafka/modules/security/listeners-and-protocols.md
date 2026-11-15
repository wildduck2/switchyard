---
id: listeners-and-protocols
title: Listeners and security protocols
summary: "A broker accepts connections on listeners, each a name, a host and a port, and each mapped to one of four security protocols. Read the lab node's five listener settings, see how advertised.listeners decides where clients go after the first connection, add a listener of your own, and learn why the lab is PLAINTEXT and production is not."
minutes: 30
objectives:
  - Read `listeners`, `advertised.listeners`, `listener.security.protocol.map`, `inter.broker.listener.name` and `controller.listener.names` on a running node
  - Name the four security protocols and what each one gives
  - Explain how a client bootstraps and why the advertised address must be reachable
  - Add a named listener to the node and restart it
  - Say what Kafka's security model trusts and why the lab runs without security
sources:
  - title: "Security overview"
    url: https://kafka.apache.org/44/security/security-overview/
  - title: "Listener configuration"
    url: https://kafka.apache.org/44/security/listener-configuration/
  - title: "Security model"
    url: https://kafka.apache.org/44/security/security-model/
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
---

## Where a broker listens

Every connection to a broker arrives on a **listener**: a name, a host and a port, written `NAME://host:port`. A broker has at least one, and each listener is mapped to a **security protocol** that decides whether the connection is encrypted and how the client proves who it is ([listener configuration](https://kafka.apache.org/44/security/listener-configuration/)).

The lab's node has five settings about listeners. Read them in its configuration:

```console runnable
$ grep -E '^(listeners|advertised\.listeners|listener\.security\.protocol\.map|inter\.broker\.listener\.name|controller\.listener\.names)=' /etc/kafka/server.properties
listeners=PLAINTEXT://localhost:9092,CONTROLLER://localhost:9093
advertised.listeners=PLAINTEXT://localhost:9092
controller.listener.names=CONTROLLER
listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
inter.broker.listener.name=PLAINTEXT
```

- **`listeners`**: the sockets the node opens. `PLAINTEXT://localhost:9092` is the one clients use; `CONTROLLER://localhost:9093` is the KRaft controller's, since this node is both a broker and a controller. `localhost` means the node only answers on the loopback interface; `0.0.0.0` would bind every interface.
- **`advertised.listeners`**: the addresses the broker tells clients to use, listener by listener. The controller listener is not in it: clients never talk to it.
- **`controller.listener.names`**: which listeners are the controller's. The controller accepts requests from brokers and other controllers on them. It "cannot be set to the same value as the inter-broker listener".
- **`listener.security.protocol.map`**: listener name to security protocol. Here both listeners are `PLAINTEXT`. A name is only a label, so two listeners can share a protocol and still have separate settings.
- **`inter.broker.listener.name`**: the listener brokers use to talk to each other, mostly replication. With one broker it carries nothing, but it must name a listener the node has.

The broker reports the values it runs with too, each with where it came from:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all | grep -E '^ *(listeners|advertised\.listeners|listener\.security\.protocol\.map)='
  advertised.listeners=PLAINTEXT://localhost:9092 sensitive=false synonyms={STATIC_BROKER_CONFIG:advertised.listeners=PLAINTEXT://localhost:9092}
  listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT sensitive=false synonyms={STATIC_BROKER_CONFIG:listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT, DEFAULT_CONFIG:listener.security.protocol.map=SASL_SSL:SASL_SSL,PLAINTEXT:PLAINTEXT,SSL:SSL,SASL_PLAINTEXT:SASL_PLAINTEXT}
  listeners=PLAINTEXT://localhost:9092,CONTROLLER://localhost:9093 sensitive=false synonyms={STATIC_BROKER_CONFIG:listeners=PLAINTEXT://localhost:9092,CONTROLLER://localhost:9093, DEFAULT_CONFIG:listeners=PLAINTEXT://:9092}
```

The tool lists the settings in alphabetical order. `STATIC_BROKER_CONFIG` is the properties file, and `DEFAULT_CONFIG` is what Kafka would use without it. The protocol map's default maps each protocol to a listener of the same name, so `listeners=SSL://...` works without a map. The default for `listeners` is `PLAINTEXT://:9092`, where the empty host means every interface. The broker configs page lists `advertised.listeners`, `inter.broker.listener.name` and `controller.listener.names` as **read-only**, so changing them means a restart. `listeners` and the map are **per-broker**, so Kafka can add a listener to a running broker with `kafka-configs.sh --alter`. Since `advertised.listeners` is read-only in that table, this lesson edits the file and restarts.

## The four security protocols

| Protocol | Encrypted | How the client is identified |
| --- | --- | --- |
| `PLAINTEXT` | no | not at all: every client is `User:ANONYMOUS` |
| `SSL` | yes, TLS | by its certificate when the broker asks for one (mutual TLS), else `ANONYMOUS` |
| `SASL_PLAINTEXT` | no | by a SASL mechanism: SCRAM, PLAIN, OAUTHBEARER or GSSAPI (Kerberos) |
| `SASL_SSL` | yes, TLS | by a SASL mechanism, inside TLS |

Kafka calls its TLS support "SSL" in every setting name, though by default it speaks only TLS 1.2 and 1.3 (`ssl.enabled.protocols=TLSv1.2,TLSv1.3`). The security overview lists what Kafka offers: authentication of clients, brokers and tools with SSL or SASL, encryption in transit with SSL, authorization of reads and writes, and a pluggable authorizer. It is all optional: "non-secured clusters are supported", and a cluster can mix authenticated, unauthenticated, encrypted and plain clients on different listeners. TLS costs CPU, and the overview warns of "a performance degradation when SSL is enabled", which depends on the CPU and the JVM ([security overview](https://kafka.apache.org/44/security/security-overview/)).

The listener is also what the network sees, so ports are the usual way to tell them apart:

```console runnable
$ ss -ltn | grep -E ':909[0-9] '
LISTEN 0      50     [::ffff:127.0.0.1]:9093             *:*   
LISTEN 0      50     [::ffff:127.0.0.1]:9092             *:*   
```

Java opens IPv6 sockets that also accept IPv4, so the loopback address `127.0.0.1` shows in its IPv4-mapped form, `[::ffff:127.0.0.1]`. The `50` is the listen backlog, how many connections may wait to be accepted, Kafka's `socket.listen.backlog.size`.

## Bootstrapping, and what advertised means

A client is given one or more `--bootstrap-server` addresses. It connects to one, asks for **metadata** (the brokers, the topics, which broker leads each partition), and from then on connects to the brokers at the addresses that metadata names. Those are the **advertised** addresses, for the same listener name the client came in on. kcat prints the metadata it received:

```console runnable
$ kcat -b localhost:9092 -L -m 10 | head -3
Metadata for all topics (from broker 1: localhost:9092/1):
 1 brokers:
  broker 1 at localhost:9092 (controller)
```

`-L` lists metadata, `-m 10` gives up after 10 seconds. `from broker 1: localhost:9092/1` names the broker that answered, by the address kcat used and its node id. `broker 1 at localhost:9092` is the advertised address of the `PLAINTEXT` listener. `(controller)` marks the broker the metadata names as controller; in KRaft a broker reports a broker there, as the real controller is not reachable by clients.

To see why advertised addresses matter, add a third listener, `REPORTS` on port 9097, and advertise it wrongly, at `192.0.2.10`, an address reserved for documentation that no machine has. This is the classic mistake of a broker in a container or behind NAT, advertising an address only it can reach. Stop the node, change three lines, start it:

```sh runnable
pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
sed -i -e 's|^listeners=.*|listeners=PLAINTEXT://localhost:9092,CONTROLLER://localhost:9093,REPORTS://localhost:9097|' \
  -e 's|^advertised\.listeners=.*|advertised.listeners=PLAINTEXT://localhost:9092,REPORTS://192.0.2.10:9097|' \
  -e 's|^listener\.security\.protocol\.map=.*|listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT,REPORTS:PLAINTEXT|' \
  /etc/kafka/server.properties
/usr/local/lib/sandbox/start.d/kafka
```

- **`pkill -f 'kafka\.Kafka /etc/kafka/server.properties'`** sends the node's Java process SIGTERM, and Kafka shuts down cleanly. `-f` matches against the whole command line; the `\.` is a literal dot.
- The **loop** waits until the process is gone, and gives up after 60 tries a second apart, so a process that never exits cannot hang the lab. `[.]` matches a dot but not the pattern's own text, so `pgrep` does not find the shell running it.
- **`sed -i -e 's|^key=.*|key=value|'`** replaces each whole line in place. `|` is the delimiter, since the values contain `/`.
- **`REPORTS:PLAINTEXT`**: a new name needs a protocol in the map. A listener with no entry stops the broker at start with an error saying no security protocol is defined for it.
- **`/usr/local/lib/sandbox/start.d/kafka`** starts the node as the sandbox does and returns when it answers on 9092. The sandbox restores the original configuration at the next lesson.

The new port listens, and kcat reaches it, yet it fails:

```console runnable
$ ss -ltn | grep -c ':9097 '
1

$ kcat -b localhost:9097 -L -m 10 | head -3
% ERROR: Failed to acquire metadata: Local: Broker transport failure (Are the brokers reachable? Also try increasing the metadata timeout with -m <timeout>?)
```

kcat came in on `REPORTS`, so the broker's first metadata answer gave it the `REPORTS` address of broker 1, `192.0.2.10:9097`. Since version 2.10, librdkafka, the library kcat is built on, drops every broker the metadata does not name. That includes the bootstrap connection to `localhost:9097`, so the `-L` request lost its connection and kcat ends with `Broker transport failure` without printing anything. Every request after the first metadata answer goes to `192.0.2.10`, which never answers. A Java admin client with a 10-second deadline shows the same from Kafka's side:

```console runnable
$ mkdir -p ~/lab/security

$ printf 'default.api.timeout.ms=10000\nrequest.timeout.ms=5000\n' > ~/lab/security/short.properties

$ kafka-topics.sh --bootstrap-server localhost:9097 --command-config ~/lab/security/short.properties --list 2>&1 | grep -o -m1 'TimeoutException: [^.]*'
TimeoutException: Timed out waiting to send the call
```

`default.api.timeout.ms` bounds each admin call (the default is 60 s), and `--command-config` passes a file of client settings to any of Kafka's tools; the rest of this module puts security settings there. `Timed out waiting to send the call` means the admin client had the metadata and queued its `listTopics` call for broker 1 at `192.0.2.10:9097`, but never got a connection to send it on before the 10 seconds ran out. The cure is to advertise an address the clients can reach, here `localhost:9097`. The task below does that for another listener.

Brokers in Docker, Kubernetes or a cloud network usually need two client listeners: an internal one advertised with the internal name and an external one advertised with the public name, each on its own port. This is why listener names exist at all. Clients connect to whatever the broker advertises, so the security model says to "Treat `advertised.listeners` as part of the security configuration" ([security model](https://kafka.apache.org/44/security/security-model/)).

## The controller listener

`CONTROLLER` on 9093 speaks the KRaft protocol to brokers and other controllers. Admin tools reach it only with `--bootstrap-controller`, for the few calls a controller answers, such as the quorum's status:

```console runnable
$ kafka-metadata-quorum.sh --bootstrap-controller localhost:9093 describe --status | head -3
ClusterId:              wZqzTJE7VMObpSxohC4XlA
LeaderId:               1
LeaderEpoch:            2
```

The cluster id is the one the node was formatted with, and `LeaderId: 1` is the node itself, the quorum's only voter. The epoch goes up with every election, so it differs after restarts.

Clients never get the controller's address, and the security model says to "never expose the controller listener to client networks". A broker forwards admin requests that need the controller (creating topics, ACLs, SCRAM users) over the first listener in `controller.listener.names`, so in production that listener is secured as well, and the broker's principal is trusted there.

## Why the lab is PLAINTEXT

The security model puts it plainly: "Security is off by default." A new cluster accepts unauthenticated `PLAINTEXT` connections and authorizes nothing. It also assumes "a trusted operator": anyone with a shell on a broker, or with its disks, can read every topic and rewrite the ACLs. It lists what the operator must do ([security model](https://kafka.apache.org/44/security/security-model/)):

- configure authentication, authorization and encryption before a cluster meets an untrusted network;
- bind external listeners to the intended interfaces only;
- secure the data plane, the Admin API and JMX separately;
- provide encryption at rest (filesystem or disk encryption, message-level encryption, or a remote storage tier that encrypts), as Kafka writes data in the clear;
- ship the authorizer's audit log, `kafka.authorizer.logger`, off the broker.

The lab node listens only on `localhost`, in a machine of its own, so every earlier module used `PLAINTEXT` and no passwords. This module keeps `PLAINTEXT` on 9092, so that the sandbox's own checks and the other tools still work, and adds secured listeners beside it: SSL on 9094, SASL_PLAINTEXT on 9095. That is also how a real cluster is secured without downtime ([incorporating security](https://kafka.apache.org/44/security/incorporating-security-features-in-a-running-cluster/)): add the secured listener in one rolling restart, move the clients to it, move broker traffic to it in a second rolling restart, and remove `PLAINTEXT` in a third, waiting after each broker for its replicas to rejoin the ISR.

```mistakes
- **Advertising an address clients cannot reach.** The first connection works, so the client looks connected, then every call after it times out (`Timed out waiting to send the call`), and kcat cannot even list the metadata. Check the addresses in `advertised.listeners`.
- **Adding a listener name without a protocol.** A name that is neither in `listener.security.protocol.map` nor a protocol's own name stops the broker at start.
- **Binding to `0.0.0.0` and advertising it.** `0.0.0.0` is valid in `listeners`, never in `advertised.listeners`: it is not an address a client can connect to.
- **Exposing the controller listener.** Clients never need it; firewall it to brokers and controllers.
- **Taking PLAINTEXT on localhost as a model.** It is safe here because nothing else can reach the port.
```

## Practice

```quiz
id: lp-advertised
question: A broker has `listeners=CLIENT://0.0.0.0:9092` and `advertised.listeners=CLIENT://10.0.0.5:9092`. A laptop bootstraps with `broker.example.com:9092` and then hangs. What is the likeliest cause?
options:
  - The laptop needs the controller's address
  - text: The metadata tells it to use 10.0.0.5:9092, an address it cannot reach
    correct: true
  - The listener is bound to 0.0.0.0
  - The protocol map is missing
explain: After bootstrapping, a client connects to the advertised address of the listener it came in on.
```

```quiz
id: lp-protocols
question: Which security protocol encrypts the connection and authenticates the client with a username and password?
options:
  - PLAINTEXT
  - SSL
  - SASL_PLAINTEXT
  - text: SASL_SSL
    correct: true
explain: SASL_SSL runs a SASL mechanism inside TLS. SASL_PLAINTEXT authenticates but does not encrypt.
```

```quiz
id: lp-map
question: Why does `listener.security.protocol.map` exist, when a listener could be named after its protocol?
options:
  - text: So that several listeners can use the same protocol, each with its own name and settings
    correct: true
  - Because names are required by KRaft
  - To set the port of each listener
  - To choose the inter-broker listener
explain: For example INTERNAL:SSL and EXTERNAL:SSL, with different certificates through listener.name.<name>.* settings.
```

```quiz
id: lp-anonymous
question: Which principal does a client get on a PLAINTEXT listener?
options:
  - Its client.id
  - Its IP address
  - text: User:ANONYMOUS
    correct: true
  - None; the request is refused
explain: PLAINTEXT carries no identity. The ACL lesson relies on this.
```

```task
id: lp-partners
title: A listener for partners
goal: |
  Add a listener to the lab's node, named `PARTNERS`, on `localhost:9098`, using the `PLAINTEXT` protocol and advertised as `localhost:9098`, so that a client bootstrapping on 9098 is told to use 9098. Keep the `PLAINTEXT` listener on 9092 and the controller on 9093 as they are, and leave the node running. Preparing the task puts the node back to its first configuration, without the `REPORTS` listener from above.
setup: |
  @include shared/security.sh
  lab_node
hints:
  - "Three lines change: `listeners`, `advertised.listeners` and `listener.security.protocol.map` (add `PARTNERS:PLAINTEXT`)."
  - "Stop with `pkill -f 'kafka\\.Kafka /etc/kafka/server.properties'`, wait until `pgrep` finds nothing, edit with `sed -i`, start with `/usr/local/lib/sandbox/start.d/kafka`."
  - "Check with `kcat -b localhost:9098 -L -m 10 | head -3`."
checks:
  - name: the metadata on 9098 names localhost:9098
    run: kcat -b localhost:9098 -L -m 10 2>/dev/null | grep -o 'broker 1 at [^ ]*'
    expect: broker 1 at localhost:9098
    within: 60
  - name: the PLAINTEXT listener on 9092 still works
    run: kcat -b localhost:9092 -L -m 10 2>/dev/null | grep -o 'broker 1 at [^ ]*'
    expect: broker 1 at localhost:9092
    within: 30
  - name: PARTNERS is mapped to PLAINTEXT
    run: grep -o 'PARTNERS:PLAINTEXT' /etc/kafka/server.properties | head -1
    expect: PARTNERS:PLAINTEXT
solution: |
  pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
  i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
  sed -i -e 's|^listeners=.*|listeners=PLAINTEXT://localhost:9092,CONTROLLER://localhost:9093,PARTNERS://localhost:9098|' -e 's|^advertised\.listeners=.*|advertised.listeners=PLAINTEXT://localhost:9092,PARTNERS://localhost:9098|' -e 's|^listener\.security\.protocol\.map=.*|listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT,PARTNERS:PLAINTEXT|' /etc/kafka/server.properties
  /usr/local/lib/sandbox/start.d/kafka
```
