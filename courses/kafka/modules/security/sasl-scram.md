---
id: sasl-scram
title: SASL and SCRAM
summary: "SASL lets a client log in with a mechanism the broker offers. Store SCRAM-SHA-512 credentials in the metadata log with kafka-configs.sh, open a SASL_PLAINTEXT listener with its JAAS line, log in from Kafka's tools and from kcat, watch a wrong password fail, seed a user at format time with --add-scram, and know when PLAIN, OAUTHBEARER or Kerberos fit instead."
minutes: 40
objectives:
  - Create, describe, change and delete SCRAM credentials with `kafka-configs.sh`
  - Open a SASL listener with `sasl.enabled.mechanisms` and `listener.name.<name>.<mechanism>.sasl.jaas.config`
  - Write a client config with `security.protocol`, `sasl.mechanism` and `sasl.jaas.config`
  - Seed a SCRAM user at format time with `kafka-storage.sh format --add-scram` and find it in the bootstrap snapshot
  - Compare SCRAM with PLAIN, OAUTHBEARER and GSSAPI, and say why SASL belongs inside TLS
sources:
  - title: "Authentication using SASL"
    url: https://kafka.apache.org/44/security/authentication-using-sasl/
  - title: "Security overview"
    url: https://kafka.apache.org/44/security/security-overview/
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "ConfigCommand.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ConfigCommand.java
resources:
  - title: "RFC 5802: SCRAM"
    url: https://www.rfc-editor.org/rfc/rfc5802
    kind: spec
    note: The challenge-response exchange, and what the server stores instead of the password.
---

## SASL in one paragraph

**SASL** (Simple Authentication and Security Layer) is a framework: after the TCP connection (and, on `SASL_SSL`, the TLS handshake), the client and the broker run one **mechanism**, an exchange of messages that ends with the broker knowing the client's name, or refusing it. Kafka ships four ([security overview](https://kafka.apache.org/44/security/security-overview/)):

| Mechanism | Since | What the client proves |
| --- | --- | --- |
| `GSSAPI` | 0.9.0.0 | a Kerberos ticket |
| `PLAIN` | 0.10.0.0 | a username and password, sent as they are |
| `SCRAM-SHA-256`, `SCRAM-SHA-512` | 0.10.2.0 | knowledge of a password, by challenge and response |
| `OAUTHBEARER` | 2.0 | an OAuth 2 bearer token |

The name the mechanism ends with becomes the client's principal, `User:<name>`, which the next lesson's ACLs grant rights to.

## SCRAM

With **SCRAM** (Salted Challenge Response Authentication Mechanism, RFC 5802) the password never crosses the wire. The broker stores, per user and mechanism, a random salt, an iteration count and two keys derived from the password; the client proves it can derive the same keys from the password it holds. Kafka "stores SCRAM credentials in the metadata log", so they need no external user database and reach every broker by themselves. It supports only "the strong hash functions SHA-256 and SHA-512 with a minimum iteration count of 4096" ([SASL](https://kafka.apache.org/44/security/authentication-using-sasl/)).

Credentials are configs of the entity type `users`. Create two users, with lab passwords that say what they are:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --add-config 'SCRAM-SHA-512=[password=alice-secret]' --entity-type users --entity-name alice
Completed updating config for user alice.

$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --add-config 'SCRAM-SHA-512=[iterations=8192,password=bob-secret]' --entity-type users --entity-name bob
Completed updating config for user bob.

$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type users
SCRAM credential configs for user-principal 'bob' are SCRAM-SHA-512=iterations=8192
SCRAM credential configs for user-principal 'alice' are SCRAM-SHA-512=iterations=4096
```

- **`--alter --add-config 'SCRAM-SHA-512=[...]'`**: set the credential for one mechanism. The brackets keep the comma between `iterations` and `password` from splitting the value, and the single quotes keep the shell away from the brackets.
- **`iterations=8192`**: how many times the password is hashed; more is slower to check and slower to crack. Leave it out and it is 4096.
- **`--entity-type users --entity-name alice`**: the user. Users exist only through their credentials and quotas; there is no "create user" call.
- **`--describe`** prints the mechanism and iterations, never the keys. Without `--entity-name` it lists every user with a config, in no fixed order: here bob came first.

The request went in over `PLAINTEXT` on 9092 with no login: on a node without an authorizer anyone may change credentials. The next lesson turns that off.

## A SASL listener

The broker needs a `SASL_PLAINTEXT` listener on 9095, the mechanisms it offers there, and a JAAS line for each:

```sh runnable
pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
sed -i -e 's|^listeners=.*|listeners=PLAINTEXT://localhost:9092,CONTROLLER://localhost:9093,SASL_PLAINTEXT://localhost:9095|' \
  -e 's|^advertised\.listeners=.*|advertised.listeners=PLAINTEXT://localhost:9092,SASL_PLAINTEXT://localhost:9095|' \
  -e 's|^listener\.security\.protocol\.map=.*|listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT,SASL_PLAINTEXT:SASL_PLAINTEXT|' \
  /etc/kafka/server.properties
cat >> /etc/kafka/server.properties <<'EOF'
sasl.enabled.mechanisms=SCRAM-SHA-512
listener.name.sasl_plaintext.scram-sha-512.sasl.jaas.config=org.apache.kafka.common.security.scram.ScramLoginModule required;
EOF
/usr/local/lib/sandbox/start.d/kafka
```

- **`SASL_PLAINTEXT://localhost:9095`** and **`SASL_PLAINTEXT:SASL_PLAINTEXT`**: the listener and its protocol, named after it.
- **`sasl.enabled.mechanisms=SCRAM-SHA-512`**: the mechanisms the broker offers on its SASL listeners. The default is `GSSAPI`, which would want Kerberos; a broker can offer several, as in the docs' `GSSAPI,PLAIN,SCRAM-SHA-256,SCRAM-SHA-512,OAUTHBEARER`.
- **`listener.name.sasl_plaintext.scram-sha-512.sasl.jaas.config`**: the server side of the mechanism, as a JAAS (Java Authentication and Authorization Service) entry. The key is `listener.name.{listenerName}.{saslMechanism}.sasl.jaas.config`, both in lower case, and "only one login module may be specified". For SCRAM the server needs no options: users come from the metadata log. The older way, a `KafkaServer` section in a JAAS file passed with `-Djava.security.auth.login.config`, is still read after the property.
- Brokers talking to each other over SASL would add `sasl.mechanism.inter.broker.protocol=SCRAM-SHA-512` and a username and password in that listener's JAAS line, and controllers over SASL `sasl.mechanism.controller.protocol` (both default to `GSSAPI`). The lab's broker and controller traffic stays on `PLAINTEXT`.

```console runnable
$ kcat -b localhost:9095 -X security.protocol=SASL_PLAINTEXT -X sasl.mechanisms=SCRAM-SHA-512 -X sasl.username=alice -X sasl.password=alice-secret -L -m 10 | head -3
Metadata for all topics (from broker 1: sasl_plaintext://localhost:9095/1):
 1 brokers:
  broker 1 at localhost:9095 (controller)
```

kcat is built on librdkafka, whose names differ slightly from Java's: **`sasl.mechanisms`**, plural, and plain **`sasl.username`** and **`sasl.password`** instead of a JAAS line. The header now reads `sasl_plaintext://localhost:9095/1`: librdkafka puts the protocol in front of a broker's address when it is not plain `PLAINTEXT`. Logging in worked, or there would be no metadata.

## The client side

A Java client, which every Kafka tool is, needs three settings. Keep one file per user:

```console runnable
$ mkdir -p ~/lab/security && cd ~/lab/security

$ printf '%s\n' security.protocol=SASL_PLAINTEXT sasl.mechanism=SCRAM-SHA-512 'sasl.jaas.config=org.apache.kafka.common.security.scram.ScramLoginModule required username="alice" password="alice-secret";' > alice.properties

$ cat alice.properties
security.protocol=SASL_PLAINTEXT
sasl.mechanism=SCRAM-SHA-512
sasl.jaas.config=org.apache.kafka.common.security.scram.ScramLoginModule required username="alice" password="alice-secret";
```

- **`security.protocol=SASL_PLAINTEXT`**: the listener's protocol.
- **`sasl.mechanism=SCRAM-SHA-512`**: one mechanism, singular, which the broker must offer.
- **`sasl.jaas.config=... ScramLoginModule required username="alice" password="alice-secret";`**: the login module, the word `required`, the options in double quotes, and a closing semicolon that is part of the syntax.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9095 --command-config alice.properties --create --topic audit
Created topic audit.

$ printf 'login\nlogout\n' | kafka-console-producer.sh --bootstrap-server localhost:9095 --command-config alice.properties --topic audit

$ kafka-console-consumer.sh --bootstrap-server localhost:9095 --command-config alice.properties --topic audit --from-beginning --max-messages 2 --timeout-ms 15000 2>/dev/null
login
logout
```

Alice logged in on every connection. With no authorizer yet, logging in is all it takes: alice and an anonymous client on 9092 have the same rights.

## A wrong password

```console runnable
$ sed 's/alice-secret/wrong/' alice.properties > wrong.properties

$ kafka-topics.sh --bootstrap-server localhost:9095 --command-config wrong.properties --list 2>&1 | grep -o -m1 'Authentication failed during authentication due to invalid credentials with SASL mechanism SCRAM-SHA-512'
Authentication failed during authentication due to invalid credentials with SASL mechanism SCRAM-SHA-512
```

A `SaslAuthenticationException` is not retried, so the tool stops at once. The message never says whether the user or the password was wrong, so a client cannot probe for user names. The broker logs the failure too, with the client's address:

```console runnable
$ grep -m1 -o 'Failed authentication with /127.0.0.1 .*' /var/log/kafka/server.log
Failed authentication with /127.0.0.1 (channelId=127.0.0.1:9095-127.0.0.1:37384-4-5) (Authentication failed during authentication due to invalid credentials with SASL mechanism SCRAM-SHA-512) (org.apache.kafka.common.network.Selector)
```

The channel id is `localHost:localPort-remoteHost:remotePort-processorId-index`: the broker's address and port, the client's (an ephemeral port that changes every time), the broker network thread that took the connection, and a counter that keeps the id unique. The last part names the class that logged it.

## Changing and removing credentials

A new password is another `--alter --add-config`; it replaces the old one for new logins, while connections already open stay up until they close. `--delete-config` removes the credential, and bob can no longer log in:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --delete-config 'SCRAM-SHA-512' --entity-type users --entity-name bob
Completed updating config for user bob.

$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type users
SCRAM credential configs for user-principal 'alice' are SCRAM-SHA-512=iterations=4096
```

Open connections are not checked again unless the broker sets **`connections.max.reauth.ms`** (default 0, never). With a positive value, a client that does not re-authenticate within it is disconnected, so a removed user is cut off within that time.

## Users before the first start

A cluster where every listener needs a password has a first-login problem: someone must create the first user, and nobody can log in. KRaft solves it at format time: `kafka-storage.sh format --add-scram` writes the credential into the bootstrap records, before the node first starts. The lab's node is formatted already, so try it on a scratch directory, then decode what format wrote:

```console runnable
$ sed 's|^log\.dirs=.*|log.dirs=/home/learner/lab/security/fmt|' /etc/kafka/server.properties > fmt.properties

$ kafka-storage.sh format --standalone -t wZqzTJE7VMObpSxohC4XlA -c fmt.properties --add-scram 'SCRAM-SHA-512=[name="admin",password="admin-secret"]' | tail -1
Formatting dynamic metadata voter directory /home/learner/lab/security/fmt with metadata.version 4.4-IV2.

$ kafka-dump-log.sh --cluster-metadata-decoder --files fmt/__cluster_metadata-0/00000000000000000000-0000000000.checkpoint | grep -o '"type":"USER_SCRAM_CREDENTIAL_RECORD","version":[0-9]*,"data":{"name":"admin","mechanism":[0-9]*'
"type":"USER_SCRAM_CREDENTIAL_RECORD","version":0,"data":{"name":"admin","mechanism":2
```

- **`sed ... > fmt.properties`**: a copy of the node's config with `log.dirs` pointing at a new directory, so the real one is not touched. Nothing is started from it.
- **`format --standalone -t wZqzTJE7VMObpSxohC4XlA -c fmt.properties`**: the lab's cluster id and the copied config. The config finds its controllers through `controller.quorum.bootstrap.servers` and has no fixed `controller.quorum.voters`, so the quorum is dynamic, and `format` refuses to run until it is told how the quorum starts: `--standalone` (this node is the only voter), `--initial-controllers` (a list of voters) or `--no-initial-controllers` (join a quorum that exists). `tail -1` keeps the last line: it formatted a dynamic quorum's voter directory, at `metadata.version` `4.4-IV2`.
- **`--add-scram 'SCRAM-SHA-512=[name="admin",password="admin-secret"]'`**: the user's name goes inside the brackets here, since there is no `--entity-name`. It can be repeated, and takes `iterations=` too. `admin-secret` is a lab password, like every password in this module.
- **`kafka-dump-log.sh --cluster-metadata-decoder`** decodes the zero checkpoint [[installing-kafka]] looked at. It prints each record's `payload` as JSON, and among the feature levels and the voter there is now a `USER_SCRAM_CREDENTIAL_RECORD`, version 0, for `admin`. `grep -o` keeps the record's start, up to the `mechanism`: `2` is SCRAM-SHA-512, `1` SHA-256. The rest of its `data` follows on the same line: the `salt`, the derived `storedKey` and `serverKey`, and the `iterations`, the derived keys, not the password.

A real cluster formats every controller with the same `--add-scram` users, starts, and from then on creates users over an authenticated listener.

## SASL_SSL, and the other mechanisms

`SASL_PLAINTEXT` authenticates but sends every record in the clear, and with `PLAIN` the password as well. Production listeners are **`SASL_SSL`**: the SASL exchange runs inside TLS. The broker side combines the two lessons, here on a port 9096 the lab does not open:

```properties
listeners=...,SASL_SSL://kafka1.example.com:9096
listener.security.protocol.map=...,SASL_SSL:SASL_SSL
listener.name.sasl_ssl.scram-sha-512.sasl.jaas.config=org.apache.kafka.common.security.scram.ScramLoginModule required;
ssl.keystore.location=/etc/kafka/tls/broker.p12
ssl.keystore.type=PKCS12
ssl.keystore.password=...
```

and the client sets `security.protocol=SASL_SSL` with both a truststore and its SASL settings.

- **`PLAIN`** checks a username and password sent as they are. It "should be used only with SSL as transport layer". Out of the box the users are listed in the broker's JAAS line (`user_alice="alice-secret"`), which is for tests; production plugs in a callback handler (`sasl.server.callback.handler.class`) that checks a directory such as LDAP. Many managed services use PLAIN over TLS with API keys.
- **`OAUTHBEARER`** carries an OAuth 2 token from an identity provider. The default implementation "is only suitable for use in non-production Kafka installations"; production gives the broker `OAuthBearerValidatorCallbackHandler` and the clients a token retriever such as `ClientCredentialsJwtRetriever`, both pointed at a real OIDC provider, always over TLS, since a stolen token is as good as a password.
- **`GSSAPI`** is Kerberos, for sites that run it: the broker has a keytab, `sasl.kerberos.service.name=kafka`, and each client a ticket. The keytabs must be "readable by the operating system user who is starting kafka broker".
- **`SCRAM`** is the self-contained choice: no external system, credentials in the metadata log, nothing reusable on the wire. Delegation tokens, the last lesson, ride on it.

```mistakes
- **Leaving `sasl.enabled.mechanisms` at its default.** It is `GSSAPI`, and a SASL listener then wants Kerberos.
- **Writing the JAAS property with the listener name in capitals.** The key uses the lower-case name: `listener.name.sasl_plaintext...`.
- **Forgetting the semicolon at the end of `sasl.jaas.config`.** The JAAS parser refuses the line.
- **Using `sasl.mechanism` in kcat, or `sasl.mechanisms` in Java.** librdkafka's name is plural.
- **Running PLAIN or SCRAM over SASL_PLAINTEXT in production.** Anyone on the network reads the data, and with PLAIN the passwords.
- **Expecting a deleted user to be cut off at once.** Open connections stay until they close, unless `connections.max.reauth.ms` is set.
```

## Practice

```quiz
id: ss-scram-wire
question: What does a SCRAM client send the broker to prove who it is?
options:
  - Its password, in the clear
  - Its password, hashed with SHA-512
  - text: A proof derived from the password and the broker's challenge, which cannot be replayed
    correct: true
  - A Kerberos ticket
explain: The broker stores only a salt, an iteration count and derived keys.
```

```quiz
id: ss-store
question: Where does Kafka 4.4 keep SCRAM credentials?
options:
  - In a JAAS file on each broker
  - In ZooKeeper
  - text: In the cluster's metadata log
    correct: true
  - In the client's keystore
explain: So every broker and controller sees them without an external store.
```

```quiz
id: ss-first-user
question: Every listener of a new cluster will require SCRAM. How does the first user get created?
options:
  - With kafka-configs.sh over the SCRAM listener
  - text: At format time, with kafka-storage.sh format --add-scram
    correct: true
  - By putting the password in sasl.jaas.config on the broker
  - Kafka creates an admin user itself
explain: The credential goes into the bootstrap records before the first start.
```

```quiz
id: ss-plain
question: Why must PLAIN run on SASL_SSL?
options:
  - text: PLAIN sends the password as it is, so only TLS keeps it from the network
    correct: true
  - PLAIN needs a certificate
  - SASL_PLAINTEXT does not support PLAIN
  - PLAIN only works with Kerberos
explain: SCRAM does not send the password, but SASL_PLAINTEXT still exposes the data.
```

```task
id: ss-carol
title: A login for carol
goal: |
  The node has a `SASL_PLAINTEXT` listener on `localhost:9095` offering `SCRAM-SHA-512`. Create the user `carol` with the password `carol-secret` and 8192 iterations, write her client config to `/home/learner/lab/security/carol.properties`, and with it, over port 9095, create the topic `carol-notes`.
setup: |
  @include shared/security.sh
  lab_node sasl
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --delete-config SCRAM-SHA-512 --entity-type users --entity-name carol >/dev/null 2>&1 || true
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic carol-notes >/dev/null 2>&1 || true
  rm -f $D/carol.properties
folder: /home/learner/lab/security
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --alter --add-config 'SCRAM-SHA-512=[iterations=8192,password=carol-secret]' --entity-type users --entity-name carol`"
  - "The file needs `security.protocol=SASL_PLAINTEXT`, `sasl.mechanism=SCRAM-SHA-512` and a `sasl.jaas.config` line ending in `;`."
checks:
  - name: carol has a SCRAM-SHA-512 credential with 8192 iterations
    run: kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type users --entity-name carol 2>/dev/null
    expect: "SCRAM credential configs for user-principal 'carol' are SCRAM-SHA-512=iterations=8192"
  - name: carol.properties logs in on 9095
    run: timeout 25 kafka-topics.sh --bootstrap-server localhost:9095 --command-config /home/learner/lab/security/carol.properties --list 2>/dev/null | grep -x carol-notes
    expect: carol-notes
    within: 30
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --add-config 'SCRAM-SHA-512=[iterations=8192,password=carol-secret]' --entity-type users --entity-name carol
  printf '%s\n' security.protocol=SASL_PLAINTEXT sasl.mechanism=SCRAM-SHA-512 'sasl.jaas.config=org.apache.kafka.common.security.scram.ScramLoginModule required username="carol" password="carol-secret";' > ~/lab/security/carol.properties
  kafka-topics.sh --bootstrap-server localhost:9095 --command-config ~/lab/security/carol.properties --create --topic carol-notes
```
