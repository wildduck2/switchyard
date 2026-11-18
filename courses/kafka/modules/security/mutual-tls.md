---
id: mutual-tls
title: Mutual TLS and principals
summary: "With ssl.client.auth=required the broker asks every client for a certificate signed by a CA it trusts, and the certificate's distinguished name becomes the client's principal. Issue a client certificate, see a client without one refused, watch an ACL for User:alice miss the principal User:CN=alice,OU=apps,O=Lab, and fix it with ssl.principal.mapping.rules."
minutes: 35
objectives:
  - Issue a client certificate from the lab CA and put it in a PKCS12 keystore
  - Require client certificates on one listener with `listener.name.<name>.ssl.client.auth`
  - Tell `none`, `requested` and `required` apart
  - Read the principal a certificate produces in the authorizer log
  - Map distinguished names to short names with `ssl.principal.mapping.rules`
sources:
  - title: "Encryption and authentication using SSL"
    url: https://kafka.apache.org/44/security/encryption-and-authentication-using-ssl/
  - title: "Authorization and ACLs"
    url: https://kafka.apache.org/44/security/authorization-and-acls/
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
---

## The lab CA again

Every lesson starts from an empty `~/lab`, so make the CA, the broker's keystore and the truststore again, the TLS lesson's commands in one block, with keytool's chatter sent to `/dev/null`. The broker's request again carries `-ext SAN=DNS:localhost`, and `-copy_extensions copy` puts that SAN in its certificate, so clients that dial `localhost` match it. `changeit` is again a lab password:

```sh runnable
mkdir -p ~/lab/security && cd ~/lab/security
openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.crt -days 30 -subj '/CN=Lab CA' 2>/dev/null
keytool -genkeypair -alias broker -keyalg RSA -keysize 2048 -validity 30 -dname CN=localhost -ext SAN=DNS:localhost -keystore broker.p12 -storetype PKCS12 -storepass changeit > /dev/null 2>&1
keytool -certreq -alias broker -keystore broker.p12 -storepass changeit -ext SAN=DNS:localhost -file broker.csr
openssl x509 -req -in broker.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -copy_extensions copy -out broker.crt 2>/dev/null
keytool -importcert -alias ca -file ca.crt -keystore broker.p12 -storepass changeit -noprompt > /dev/null
keytool -importcert -alias broker -file broker.crt -keystore broker.p12 -storepass changeit > /dev/null
keytool -importcert -alias ca -file ca.crt -keystore truststore.p12 -storetype PKCS12 -storepass changeit -noprompt > /dev/null
```

## A certificate for a client

With mutual TLS the client has a keystore too, made the same way. Its subject names the client; there is no SAN, as nobody connects to a client:

```console runnable
$ keytool -genkeypair -alias alice -keyalg RSA -keysize 2048 -validity 30 -dname 'CN=alice,OU=apps,O=Lab' -keystore alice.p12 -storetype PKCS12 -storepass changeit 2>&1 | tail -1
	for: CN=alice, OU=apps, O=Lab

$ keytool -certreq -alias alice -keystore alice.p12 -storepass changeit -file alice.csr

$ openssl x509 -req -in alice.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -out alice.crt 2>/dev/null

$ keytool -importcert -alias ca -file ca.crt -keystore alice.p12 -storepass changeit -noprompt
Certificate was added to keystore

$ keytool -importcert -alias alice -file alice.crt -keystore alice.p12 -storepass changeit
Certificate reply was installed in keystore

$ openssl x509 -in alice.crt -noout -subject -issuer
subject=O=Lab, OU=apps, CN=alice
issuer=CN=Lab CA
```

The **distinguished name** (DN) `CN=alice,OU=apps,O=Lab` has a common name, an organizational unit and an organization. The two tools print it differently. keytool writes it most specific part first, `CN=alice, OU=apps, O=Lab`, as it was given. openssl prints the parts in the order the certificate stores them, most general first: `O=Lab, OU=apps, CN=alice`. Java hands Kafka the RFC 2253 form, most specific first and without spaces: `CN=alice,OU=apps,O=Lab`. `tail -1` kept only keytool's `for:` line, and the signing step's `2>/dev/null` hid both of openssl's lines, `Certificate request self-signature ok` and the subject, which it writes to stderr.

## Requiring certificates on one listener

`ssl.client.auth` takes three values ([SSL](https://kafka.apache.org/44/security/encryption-and-authentication-using-ssl/)):

- **`none`** (the default): no client certificate; the client is `ANONYMOUS`.
- **`requested`**: the broker asks, and a client without one "can still connect". The docs discourage it, "as it provides a false sense of security".
- **`required`**: a client without a certificate the broker's truststore trusts is refused at the end of the handshake.

Prefixed with a listener name, it applies to that listener only. Restart the node with an SSL listener that requires certificates, and the authorizer of the last lesson:

```sh runnable
pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
sed -i -e 's|^listeners=.*|listeners=PLAINTEXT://localhost:9092,CONTROLLER://localhost:9093,SSL://localhost:9094|' \
  -e 's|^advertised\.listeners=.*|advertised.listeners=PLAINTEXT://localhost:9092,SSL://localhost:9094|' \
  -e 's|^listener\.security\.protocol\.map=.*|listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT,SSL:SSL|' \
  /etc/kafka/server.properties
cat >> /etc/kafka/server.properties <<'EOF'
ssl.keystore.type=PKCS12
ssl.keystore.location=/home/learner/lab/security/broker.p12
ssl.keystore.password=changeit
ssl.key.password=changeit
ssl.truststore.type=PKCS12
ssl.truststore.location=/home/learner/lab/security/truststore.p12
ssl.truststore.password=changeit
listener.name.ssl.ssl.client.auth=required
authorizer.class.name=org.apache.kafka.metadata.authorizer.StandardAuthorizer
super.users=User:ANONYMOUS
EOF
/usr/local/lib/sandbox/start.d/kafka
```

- **`listener.name.ssl.ssl.client.auth=required`**: the listener `SSL` (lower-cased in the key) requires a client certificate. The broker's truststore is what it checks them against, which is why the broker has one.
- The rest is the TLS lesson's listener and the ACL lesson's authorizer. `ANONYMOUS` stays a super user for 9092 and the controller; on 9094 nobody is anonymous any more.

A client that only trusts the broker, as in the TLS lesson, is now refused, though not with the words the TLS lesson saw:

```console runnable
$ printf '%s\n' security.protocol=SSL ssl.truststore.type=PKCS12 ssl.truststore.location=/home/learner/lab/security/truststore.p12 ssl.truststore.password=changeit > one-way.properties

$ kafka-topics.sh --bootstrap-server localhost:9094 --command-config one-way.properties --list 2>&1 | grep -o -m1 'SSL handshake failed\|Failed to process post-handshake messages'
Failed to process post-handshake messages
```

The grep looks for either phrase, and what the tool printed is `Failed to process post-handshake messages`, not `SSL handshake failed`. In TLS 1.3 the client sends its (empty) certificate and finishes its half of the handshake before the broker has checked anything. The broker's refusal, a `certificate_required` alert, reaches the client afterwards, and Kafka reports it as `SslAuthenticationException: Failed to process post-handshake messages`. It is still an authentication error, so the tool gives up at once rather than retrying. `openssl s_client` without a certificate shows the same from outside: the connection ends in an alert.

## The principal is the DN

A client config with both stores:

```console runnable
$ printf '%s\n' security.protocol=SSL ssl.truststore.type=PKCS12 ssl.truststore.location=/home/learner/lab/security/truststore.p12 ssl.truststore.password=changeit ssl.keystore.type=PKCS12 ssl.keystore.location=/home/learner/lab/security/alice.p12 ssl.keystore.password=changeit ssl.key.password=changeit > alice-tls.properties

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ledger
Created topic ledger.

$ kafka-acls.sh --bootstrap-server localhost:9092 --add --allow-principal User:alice --producer --topic ledger > /dev/null
```

The three `ssl.keystore.*` settings and `ssl.key.password` are the client's half of the handshake. Alice has an ACL; write as alice over mutual TLS:

```console runnable
$ echo l-1 | timeout 60 kafka-console-producer.sh --bootstrap-server localhost:9094 --command-config alice-tls.properties --topic ledger 2>&1 | grep -o -m1 'TopicAuthorizationException: [^(]*'
TopicAuthorizationException: Not authorized to access topics: [ledger]

$ grep -m1 -o 'Principal = User:CN=[^ ]* is Denied' /var/log/kafka/kafka-authorizer.log
Principal = User:CN=alice,OU=apps,O=Lab is Denied
```

The handshake worked, and the authorizer denied a user called `CN=alice,OU=apps,O=Lab`. By default the principal of a certificate is its whole DN, which the ACL for `User:alice` does not match. An ACL for `'User:CN=alice,OU=apps,O=Lab'` would, and some sites write ACLs that way; most map the DN to a short name.

## Mapping DNs to names

**`ssl.principal.mapping.rules`** is a list of rules tried in order; the first that matches gives the name ([ACLs](https://kafka.apache.org/44/security/authorization-and-acls/)):

- **`RULE:pattern/replacement/`** matches the DN against a Java regular expression and rewrites it, with `$1`, `$2` for the groups. A trailing `L` or `U` (`/L`, `/U`) lowers or raises the case of the result.
- **`DEFAULT`** keeps the whole DN, and is the setting's default.

The docs' example maps `CN=serviceuser,OU=ServiceUsers,O=Unknown,L=Unknown,ST=Unknown,C=Unknown` to `serviceuser` and `CN=adminUser,OU=Admin,O=...,L=...,ST=...,C=...` to `adminuser@admin`:

```properties
ssl.principal.mapping.rules=RULE:^CN=(.*?),OU=ServiceUsers.*$/$1/,RULE:^CN=(.*?),OU=(.*?),O=(.*?),L=(.*?),ST=(.*?),C=(.*?)$/$1@$2/L,RULE:^.*[Cc][Nn]=([a-zA-Z0-9.]*).*$/$1/L,DEFAULT
```

The lab's clients are all in `OU=apps,O=Lab`; take the CN of those, and keep the full DN of anything else. The setting is read-only, so restart:

```sh runnable
pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
echo 'ssl.principal.mapping.rules=RULE:^CN=([^,]+),OU=apps,O=Lab$/$1/,DEFAULT' >> /etc/kafka/server.properties
/usr/local/lib/sandbox/start.d/kafka
```

`^CN=([^,]+),OU=apps,O=Lab$` captures the CN, everything up to the first comma, of a DN that is exactly that shape; `/$1/` replaces the DN with it. The single quotes keep the shell from reading `$1`. A DN of another shape falls through to `DEFAULT`.

```console runnable
$ printf 'l-1\nl-2\n' | kafka-console-producer.sh --bootstrap-server localhost:9094 --command-config alice-tls.properties --topic ledger

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --from-beginning --max-messages 2 --timeout-ms 15000 2>/dev/null
l-1
l-2
```

The same certificate is `User:alice` now, and the ACL matches. The rules apply to the default principal builder only: a custom **`principal.builder.class`** ignores them, and in KRaft it must also implement `KafkaPrincipalSerde`, so a broker can forward the principal to the controller.

## Certificates as identity

Mutual TLS puts identity in the PKI: issuing a certificate creates a user, and nothing in Kafka has to change. That is its strength and its cost:

- **Revocation.** Kafka has no setting for revocation lists; a stolen certificate works until it expires, unless the JVM is set up for CRL or OCSP checks. Short-lived certificates, renewed automatically, are the usual answer.
- **Rotation.** The broker's own keystore can be replaced on a running broker with `kafka-configs.sh --entity-type brokers --entity-name 1 --alter`, as the settings are per-broker. A dynamic change must use the listener-prefixed name, such as `listener.name.ssl.ssl.keystore.location`; the broker ignores the unprefixed one. Clients restart with new files.
- **Everything in one place.** Encryption and authentication come from the same handshake, with no passwords to store. Service meshes and Kubernetes operators (Strimzi, for example) issue such certificates per application.

```mistakes
- **Writing ACLs for `User:alice` while clients authenticate with certificates.** The principal is the full DN until a mapping rule says otherwise; read it in the authorizer log.
- **Using `requested` and believing clients are authenticated.** A client without a certificate still connects, as ANONYMOUS.
- **Setting `ssl.client.auth=required` globally when only one listener should require it.** Prefix it with `listener.name.<name>.`.
- **A mapping rule that matches too much.** `RULE:^.*CN=([^,]*).*$/$1/` gives `alice` to a certificate from any CA the broker trusts; anchor the rule on the OU and O you issue.
- **Forgetting that the broker's truststore decides who is let in.** Every CA in it can mint clients.
```

## Practice

```quiz
id: mt-default-principal
question: A client authenticates with mutual TLS using a certificate for `CN=app7,OU=apps,O=Lab`, and the broker has no mapping rules. What is its principal?
options:
  - User:app7
  - User:ANONYMOUS
  - text: User:CN=app7,OU=apps,O=Lab
    correct: true
  - User:Lab
explain: DEFAULT keeps the whole distinguished name.
```

```quiz
id: mt-requested
question: What does `ssl.client.auth=requested` do with a client that has no certificate?
options:
  - Refuses it
  - text: Lets it connect as ANONYMOUS
    correct: true
  - Asks it for a password
  - Gives it the broker's principal
explain: That is why the docs call it a false sense of security.
```

```quiz
id: mt-rule
question: "With `ssl.principal.mapping.rules=RULE:^CN=([^,]+),OU=apps,O=Lab$/$1/U,DEFAULT`, what principal does `CN=bob,OU=apps,O=Lab` get?"
options:
  - User:bob
  - text: User:BOB
    correct: true
  - User:CN=bob,OU=apps,O=Lab
  - User:apps
explain: "`/U` raises the result to upper case."
```

```task
id: mt-bob
title: Make bob's ACL match
goal: |
  The node's SSL listener on 9094 requires client certificates, and bob has a certificate for `CN=bob,OU=apps,O=Lab` (their client config is `~/lab/security/bob-tls.properties`). An administrator granted `User:bob` read access to the topic `ledger` in the group `auditors`, yet bob's consumer is denied. Add a principal mapping rule (the broker setting `ssl.principal.mapping.rules`, not a listener-prefixed one) so that bob's certificate becomes `User:bob` and other certificates keep their full DN, restart the node, then read the three records of `ledger` as bob over port 9094 in the group `auditors` and save them, one per line, to `/home/learner/lab/security/ledger.txt`.
setup: |
  @include shared/security.sh
  lab_tls
  lab_client bob
  printf '%s\n' security.protocol=SSL ssl.truststore.type=PKCS12 "ssl.truststore.location=$D/truststore.p12" ssl.truststore.password=changeit ssl.keystore.type=PKCS12 "ssl.keystore.location=$D/bob.p12" ssl.keystore.password=changeit ssl.key.password=changeit > $D/bob-tls.properties
  rm -f $D/ledger.txt
  lab_node ssl mtls acl
  ctopic ledger
  printf 'l-1\nl-2\nl-3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ledger >/dev/null 2>&1
  kafka-acls.sh --bootstrap-server localhost:9092 --add --allow-principal User:bob --consumer --topic ledger --group auditors >/dev/null 2>&1
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group auditors >/dev/null 2>&1 || true
folder: /home/learner/lab/security
hints:
  - "Read the denied principal: `grep 'is Denied' /var/log/kafka/kafka-authorizer.log | tail -1`."
  - "`ssl.principal.mapping.rules=RULE:^CN=([^,]+),OU=apps,O=Lab$/$1/,DEFAULT`, appended to `/etc/kafka/server.properties` in single quotes; then stop, wait and start the node."
  - "`kafka-console-consumer.sh --bootstrap-server localhost:9094 --command-config ~/lab/security/bob-tls.properties --topic ledger --group auditors --from-beginning --max-messages 3 --timeout-ms 20000`"
checks:
  - name: the node runs with a mapping rule
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all 2>/dev/null | grep -c '^ *ssl\.principal\.mapping\.rules=RULE:'
    expect: "1"
    within: 60
  - name: ledger.txt holds the three records
    run: sort /home/learner/lab/security/ledger.txt
    expect: |
      l-1
      l-2
      l-3
  - name: bob's group committed offsets
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group auditors 2>/dev/null | awk '$2 == "ledger" {print $1, $2, $4}'
    expect: auditors ledger 3
solution: |
  pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
  i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
  echo 'ssl.principal.mapping.rules=RULE:^CN=([^,]+),OU=apps,O=Lab$/$1/,DEFAULT' >> /etc/kafka/server.properties
  /usr/local/lib/sandbox/start.d/kafka
  kafka-console-consumer.sh --bootstrap-server localhost:9094 --command-config ~/lab/security/bob-tls.properties --topic ledger --group auditors --from-beginning --max-messages 3 --timeout-ms 20000 2>/dev/null > ~/lab/security/ledger.txt
```
