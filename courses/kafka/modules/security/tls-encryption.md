---
id: tls-encryption
title: TLS encryption
summary: "Make a private certificate authority with openssl, a broker keystore and a truststore in PKCS12 with keytool, open an SSL listener on 9094, check it with openssl s_client, and talk to it with Kafka's tools through a client config. Then see the two failures every TLS setup meets: an untrusted certificate and a hostname that does not match."
minutes: 40
objectives:
  - Create a CA, a broker key pair, a signing request and a signed certificate with `openssl` and `keytool`
  - Build a PKCS12 keystore and truststore and read them with `keytool -list`
  - Configure an SSL listener with the `ssl.*` broker settings and restart the node
  - Check the listener with `openssl s_client` and use it with `--command-config`
  - Explain hostname verification and read the errors of an untrusted or mismatched certificate
sources:
  - title: "Encryption and authentication using SSL"
    url: https://kafka.apache.org/44/security/encryption-and-authentication-using-ssl/
  - title: "Listener configuration"
    url: https://kafka.apache.org/44/security/listener-configuration/
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
resources:
  - title: "keytool"
    url: https://docs.oracle.com/en/java/javase/25/docs/specs/man/keytool.html
    kind: reference
    note: Every keytool command and option, for the JDK the node runs.
  - title: "openssl-s_client"
    url: https://docs.openssl.org/3.0/man1/openssl-s_client/
    kind: reference
    note: The TLS test client used to check a listener.
---

## What TLS gives a Kafka connection

On an `SSL` listener every byte between client and broker is encrypted, and the client checks the broker's certificate, so it knows it talks to the real broker and not to something in between. With the default `ssl.client.auth=none` the broker does not ask the client for a certificate, so the client is still `User:ANONYMOUS`; asking for one is mutual TLS, a later lesson.

A broker needs two files ([SSL](https://kafka.apache.org/44/security/encryption-and-authentication-using-ssl/)):

- a **keystore**: its private key and its certificate, signed by a certificate authority (CA);
- a **truststore**: the CA certificates it trusts, used to check certificates presented to it (by clients with mutual TLS, by other brokers on an SSL inter-broker listener).

A client needs a truststore with the CA that signed the broker's certificate. The docs show both as JKS files, Java's old format; Kafka also reads PKCS12, the standard format and keytool's default since Java 9, and PEM files. The lab uses PKCS12.

## A private CA

A production cluster gets its certificates from the company's CA. The lab makes one with `openssl`:

```console runnable
$ mkdir -p ~/lab/security && cd ~/lab/security

$ openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.crt -days 30 -subj '/CN=Lab CA'
.+.........+++++++++++++++++++++++++++++++++++++++*..+++++++++++++++++++++++++++++++++++++++*.+...+...+...............+....+...+...+..+............+......+...+.+.....+.+.....+...+.+..............+......+.+..+...............+......+.........+.+..+....+......+........+.+........+......+.+.....+......+...+............+............+............+....+.........+...+...+..+....+.........+.....+..........+..............+...+...+...................+..+.+...+..+.......+........+.......+...............+...+..+.............+...............+.........+.....+....+..+...+....+..+.+..+...+.......+.....................+..+...+.+......+.................+...+....+.....+..........+......+...+.........+.....+.......+.........+.....+.+...+...+..+............+.+...+......+......+........................+...+..+....+..+.............+...........+...+..........+...........+....+..+...+............+...+...+.......+...+............+..+.............+..+..........+........+..........+..................+..+.+...........+.+...............+..+.......+.........+..............+...+.......+..+.........+....+......+..+...+....+...........+......+.+...+..+..........+..+......+.......+........+....+............+........................+......+........+.......+......+..+.......+..............+.+.........+..+.........+.+...+.........++++++
...+.+...+..+............+.......+.........+.........+......+......+.....+....+..+...+................+++++++++++++++++++++++++++++++++++++++*.........+.+........+...+...+....+++++++++++++++++++++++++++++++++++++++*.+...+........+...+.........................+.....+....+.....+......+.........+...............+...+..........+..+.......+...........++++++
-----

$ openssl x509 -in ca.crt -noout -subject -issuer -ext basicConstraints
subject=CN=Lab CA
issuer=CN=Lab CA
X509v3 Basic Constraints: critical
    CA:TRUE
```

The rows of dots and plus signs are openssl's progress while it searches for the two large primes of the key, and the dashes end it; they differ on every run and are not an error.

- **`openssl req -x509`** makes a self-signed certificate instead of a signing request; a CA's own certificate signs itself.
- **`-newkey rsa:2048 -nodes -keyout ca.key`**: a new 2048-bit RSA key, written unencrypted (`-nodes`, "no DES") to `ca.key`. A real CA key is kept encrypted and offline: whoever has it can mint certificates every client trusts.
- **`-out ca.crt -days 30 -subj '/CN=Lab CA'`**: the certificate, valid 30 days, with the subject `CN=Lab CA`.
- **`openssl x509 -noout -subject -issuer -ext basicConstraints`** prints fields of it. Subject and issuer are the same, which is what self-signed means, and `CA:TRUE` marks it as allowed to sign other certificates.

## The broker's keystore

keytool generates the broker's key pair inside a new keystore, then writes a **certificate signing request** (CSR) for the CA:

```console runnable
$ keytool -genkeypair -alias broker -keyalg RSA -keysize 2048 -validity 30 -dname CN=localhost -ext SAN=DNS:localhost -keystore broker.p12 -storetype PKCS12 -storepass changeit
Generating 2048-bit RSA key pair and self-signed certificate (SHA384withRSA) with a validity of 30 days
	for: CN=localhost

$ keytool -certreq -alias broker -keystore broker.p12 -storepass changeit -ext SAN=DNS:localhost -file broker.csr
```

keytool says what it made: a 2048-bit RSA key pair and a self-signed certificate for `CN=localhost`, valid 30 days, signed with `SHA384withRSA`, the JDK 25 default for RSA keys of that size. `-certreq` prints nothing; it writes `broker.csr`.

- **`-genkeypair -alias broker`**: a key pair stored under the name `broker`, at first with a self-signed certificate.
- **`-dname CN=localhost`**: the certificate's subject, its distinguished name.
- **`-ext SAN=DNS:localhost`**: a **subject alternative name** (SAN), given to both commands. Clients check the host they connect to against the SANs; the docs note that checking the CN instead "has been deprecated since 2000". A real broker lists its DNS name, and any IP addresses clients use: `SAN=DNS:kafka1.example.com,IP:192.0.2.11`.
- **`-keystore broker.p12 -storetype PKCS12 -storepass changeit`**: the file, its format and its password. `changeit` is a lab password, the JDK's well-known default, and never one for a real store. A PKCS12 store protects its key with the store password, so `ssl.key.password` below is the same value.
- **`-certreq -file broker.csr`**: a request carrying the public key, the subject and the SAN, signed by the private key, which never leaves the keystore. `-certreq` copies no extensions from the key pair's self-signed certificate, so a SAN gets into the request only through `-certreq`'s own `-ext`. That is why `-ext SAN=DNS:localhost` appears twice. On `-genkeypair` it goes into the self-signed certificate, which the signed one replaces below. On `-certreq` it goes into `broker.csr`, and from there into the certificate the CA issues. Leave it off `-certreq` and the broker's certificate has no SAN at all; the last section of this lesson shows what that costs.

The CA signs it, and the result goes back into the keystore, after the CA's own certificate so keytool can build the chain:

```console runnable
$ openssl x509 -req -in broker.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -copy_extensions copy -out broker.crt
Certificate request self-signature ok
subject=CN=localhost

$ keytool -importcert -alias ca -file ca.crt -keystore broker.p12 -storepass changeit -noprompt
Certificate was added to keystore

$ keytool -importcert -alias broker -file broker.crt -keystore broker.p12 -storepass changeit
Certificate reply was installed in keystore
```

- **`openssl x509 -req -in broker.csr -CA ca.crt -CAkey ca.key`** signs the request with the CA's key. `-CAcreateserial` keeps the serial numbers it hands out in `ca.srl`. `Certificate request self-signature ok` means openssl checked the request's own signature, proof that the sender holds the private key; `subject=CN=localhost` names the certificate it issued.
- **`-copy_extensions copy`** carries the request's extensions over into the certificate, so `broker.crt` gets the SAN `DNS:localhost` from `broker.csr`. Without it the signed certificate has no SAN, whatever the request held. `openssl x509` has the option since OpenSSL 3.0; the docs, written for older versions, sign with `openssl ca` and `copy_extensions = copy` in its config file instead.
- **`-importcert -alias ca -noprompt`** adds the CA as a trusted entry without asking: `Certificate was added to keystore`. **`-importcert -alias broker`** replaces the self-signed certificate under the key with the signed one, a "certificate reply": `Certificate reply was installed in keystore`.

The truststore holds only the CA certificate. Clients and the broker both use one like it, and it "does not contain any sensitive information", so it needs no protection:

```console runnable
$ keytool -importcert -alias ca -file ca.crt -keystore truststore.p12 -storetype PKCS12 -storepass changeit -noprompt
Certificate was added to keystore

$ keytool -list -keystore broker.p12 -storepass changeit
Keystore type: PKCS12
Keystore provider: SUN

Your keystore contains 2 entries

broker, Nov 15, 2026, PrivateKeyEntry, 
Certificate fingerprint (SHA-256): 31:6F:EB:C8:5F:67:CE:B7:64:C8:C7:E3:1F:6A:F1:32:E9:F0:80:82:6F:D4:B2:5A:7F:89:AC:CD:63:09:05:56
ca, Nov 15, 2026, trustedCertEntry, 
Certificate fingerprint (SHA-256): 38:98:AF:01:2F:EA:A1:C2:D9:C3:A5:3D:B0:02:D2:91:47:A2:B1:26:C1:34:DD:E7:73:DC:9A:92:D6:F0:F1:EC
```

`SUN` is the JDK's built-in provider that reads the file. Each entry shows its alias, the day it was added and its kind: `PrivateKeyEntry` is a key with its certificate chain, `trustedCertEntry` a certificate the store trusts. The fingerprints and dates differ on every run.

## The SSL listener

The broker gets a third listener, `SSL` on 9094, and the `ssl.*` settings that point at the two files. `PLAINTEXT` stays on 9092:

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
EOF
/usr/local/lib/sandbox/start.d/kafka
```

- **`SSL:SSL`** in the map: the listener named `SSL` uses the protocol `SSL`.
- **`ssl.keystore.type`** and **`ssl.truststore.type`**: the default is `JKS`, so PKCS12 files need saying. `PEM` is the third type, with the key and certificates in `ssl.keystore.key`, `ssl.keystore.certificate.chain` and `ssl.truststore.certificates` instead of files.
- **`ssl.keystore.location`**, **`ssl.keystore.password`**, **`ssl.key.password`**: the keystore, its password and its key's password.
- **`ssl.truststore.location`**, **`ssl.truststore.password`**: the truststore. Its password is "technically optional but highly recommended", as it guards the file's integrity.
- These settings apply to every SSL listener. To give one listener its own, prefix them with its name in lower case: `listener.name.ssl.ssl.keystore.location=...`. The lesson on mutual TLS uses this.
- The heredoc `<<'EOF'` appends the lines as written; the quotes stop the shell from expanding anything in them.

Settings the lab leaves at their defaults: **`ssl.enabled.protocols=TLSv1.2,TLSv1.3`** and **`ssl.protocol=TLSv1.3`** (the docs' example still lists TLSv1.1 and TLSv1, which a current JVM refuses anyway), **`ssl.cipher.suites`** empty, meaning the JVM's, and **`ssl.client.auth=none`**.

The broker logs each listener it opens. `server.log` keeps the lines of every start since this lesson began (the reset empties `/var/log/kafka`), so `sort -u` keeps one of each:

```console runnable
$ grep -o 'Created data-plane acceptor and processors for endpoint : ListenerName([A-Z_]*)' /var/log/kafka/server.log | sort -u
Created data-plane acceptor and processors for endpoint : ListenerName(CONTROLLER)
Created data-plane acceptor and processors for endpoint : ListenerName(PLAINTEXT)
Created data-plane acceptor and processors for endpoint : ListenerName(SSL)
```

The controller's listener has a line of its own, worded the same: the combined node's controller runs its own socket server. An acceptor takes new connections on the port, and processors are the network threads that read and write them.

## Checking it with openssl s_client

`openssl s_client` is a TLS client that prints what the server presented. Give it the CA, so it can verify the chain:

```console runnable
$ openssl s_client -connect localhost:9094 -CAfile ca.crt -verify_hostname localhost < /dev/null 2>/dev/null | grep -E '^(subject|issuer)=|^New,|Verify return code'
subject=CN=localhost
issuer=CN=Lab CA
New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
Verify return code: 0 (ok)
```

- **`-connect localhost:9094`**: the SSL listener. **`-CAfile ca.crt`**: trust this CA. **`-verify_hostname localhost`**: also check the name, as a Kafka client does.
- **`< /dev/null`** ends the session right after the handshake. `2>/dev/null` drops the chain dump on stderr.
- **`subject=CN=localhost`** and **`issuer=CN=Lab CA`**: the broker presented the signed certificate. **`TLSv1.3`** and **`TLS_AES_256_GCM_SHA384`**: the protocol and cipher suite negotiated. **`Verify return code: 0 (ok)`**: the chain checked out, and `localhost` matched the certificate's SAN. The docs' version of this check uses `-tls1`, from the days before TLS 1.2, which a current JVM no longer offers.

The docs put it this way: "If the certificate does not show up or if there are any other error messages then your keystore is not setup properly."

## A client over TLS

Kafka's tools take client settings with `--command-config`. An SSL client needs the protocol and a truststore:

```console runnable
$ printf '%s\n' security.protocol=SSL ssl.truststore.type=PKCS12 ssl.truststore.location=/home/learner/lab/security/truststore.p12 ssl.truststore.password=changeit > client-ssl.properties

$ kafka-topics.sh --bootstrap-server localhost:9094 --command-config client-ssl.properties --create --topic secure-orders --partitions 3
Created topic secure-orders.

$ printf 'o-1\no-2\no-3\n' | kafka-console-producer.sh --bootstrap-server localhost:9094 --command-config client-ssl.properties --topic secure-orders

$ kafka-console-consumer.sh --bootstrap-server localhost:9094 --command-config client-ssl.properties --topic secure-orders --from-beginning --max-messages 3 --timeout-ms 15000 2>/dev/null | sort
o-1
o-2
o-3
```

- **`printf '%s\n' ...`** writes one setting per line. **`security.protocol=SSL`** is what makes the client speak TLS; without it, it would send plaintext to a TLS port and get nowhere.
- **`--command-config`** is the same option on `kafka-topics.sh`, `kafka-acls.sh`, the console producer and consumer and the other tools. The console tools took the name in 4.2 (KIP-1147); older material shows `--producer.config` and `--consumer.config`, deprecated since then and due to be removed in 5.0.
- The producer prints nothing: with its input from a pipe it shows no `>` prompts.
- The consumer stops after three records or 15 seconds, whichever comes first, and its notices on stderr go to `/dev/null`. One of them is the line every console consumer prints first, `The consumer rebalance protocol (KIP-848) is production-ready!`: a notice, not an error, saying the tool still uses the classic group protocol unless told otherwise ([[rebalancing]] covers the new one). `sort`, because three partitions do not keep one order between them.

The data on disk is not encrypted: TLS protects the wire only. The same records read through `PLAINTEXT` on 9092 come back the same, and the segment files hold them in the clear.

## When the client does not trust the broker

Leave the truststore out and the JVM's default CAs are used, which do not include the lab's. The handshake fails, and the admin client stops at once, since an authentication error is not retried:

```console runnable
$ echo security.protocol=SSL > no-trust.properties

$ kafka-topics.sh --bootstrap-server localhost:9094 --command-config no-trust.properties --list 2>&1 | grep -o -m1 'SSL handshake failed\|PKIX path building failed'
SSL handshake failed
```

`SSL handshake failed` comes first, in the client's log line about the failed connection. The cause further down the trace is `PKIX path building failed ... unable to find valid certification path to requested target`: Java could not chain the broker's certificate to anything it trusts.

## When the name does not match

**Hostname verification** is on by default for clients and between brokers since Kafka 2.0 (`ssl.endpoint.identification.algorithm=https`). The client compares the host it dialled with the certificate's SANs. The broker's certificate has one, `DNS:localhost`, so dialling `127.0.0.1`, the same socket, fails:

```console runnable
$ kafka-topics.sh --bootstrap-server 127.0.0.1:9094 --command-config client-ssl.properties --list 2>&1 | grep -m3 'SSL handshake failed\|subject alternative'
[2026-11-15 18:02:32,987] ERROR [AdminClient clientId=adminclient-1] Connection to node -1 (/127.0.0.1:9094) failed authentication due to: SSL handshake failed (org.apache.kafka.clients.NetworkClient)
org.apache.kafka.common.errors.SslAuthenticationException: SSL handshake failed
Caused by: javax.net.ssl.SSLHandshakeException: (certificate_unknown) No subject alternative names matching IP address 127.0.0.1 found
```

`grep -m3` keeps the first three matching lines of the trace:

- **`ERROR [AdminClient clientId=adminclient-1] Connection to node -1 (/127.0.0.1:9094) failed authentication due to: SSL handshake failed`**: the admin client's log line. Node `-1` is the bootstrap address, whose broker id the client does not know yet.
- **`SslAuthenticationException: SSL handshake failed`**: the exception the tool stops with, an authentication error, so not retried.
- **`Caused by: ... (certificate_unknown) No subject alternative names matching IP address 127.0.0.1 found`**: the cause. The client dialled an IP address, so Java looks for an IP entry among the certificate's SANs. It finds only `DNS:localhost`, and an IP address matches only an IP entry with the same address. `certificate_unknown` is the TLS alert the client sends the broker as it gives up.

Dialling `localhost` works because the name matches the SAN's `DNS:localhost`. A certificate with no SAN at all would pass for `localhost` too, through a fallback: for a host name, Java checks the certificate's CN when the certificate has no DNS name in its SANs, the check the docs call deprecated. For an IP address there is no such fallback, and the cause would read `No subject alternative names present`. That is how a certificate signed without its SAN goes unnoticed: it works for the name in its CN, and fails only when a client dials another name or an address.

The fix is a certificate with every name and address clients use, here `SAN=DNS:localhost,IP:127.0.0.1`, put in the request with `-ext` on `keytool -certreq` and copied by `-copy_extensions copy`. The docs show how to turn the check off, an empty `ssl.endpoint.identification.algorithm=`, but without it anyone holding any certificate from the same CA can pose as the broker.

```mistakes
- **Signing without the SAN.** `keytool -certreq` puts a SAN in the request only when given `-ext` itself, and `openssl x509 -req` drops the request's extensions unless told to copy them. The certificate still passes for the name in its CN, so the gap shows only when a client dials another name or an address, and that client then refuses the broker.
- **Forgetting `security.protocol=SSL` in the client.** The client talks plaintext to a TLS port, and waits until its timeout.
- **Turning off hostname verification to make an error go away.** Fix the certificate instead.
- **Leaving the keystore type at JKS for a PKCS12 file.** Set `ssl.keystore.type` and `ssl.truststore.type`.
- **Thinking TLS encrypts the data at rest.** It protects the network only.
- **Letting certificates expire.** A listener's keystore can be swapped on a running broker with `kafka-configs.sh --entity-type brokers --entity-name 1 --alter`, using the listener-prefixed names such as `listener.name.ssl.ssl.keystore.location` (the unprefixed ones are ignored as dynamic configs), but someone has to do it in time.
```

## Practice

```quiz
id: te-truststore
question: What does a client's truststore hold?
options:
  - The client's private key
  - The broker's private key
  - text: The CA certificates the client trusts, to check the broker's certificate
    correct: true
  - The passwords of every user
explain: It holds no secrets; the keystore is what must be protected.
```

```quiz
id: te-san
question: A broker's certificate has `SAN=DNS:kafka1.internal`. A client bootstraps with `192.0.2.11:9094`, the broker's IP. What happens?
options:
  - It connects; the IP belongs to the broker
  - text: The handshake fails hostname verification, as the IP is not in the SANs
    correct: true
  - The broker sends another certificate
  - The connection falls back to PLAINTEXT
explain: Add IP:192.0.2.11 to the SANs, or use the DNS name.
```

```quiz
id: te-principal
question: On an SSL listener with `ssl.client.auth=none`, which principal does a client get?
options:
  - The CN of the broker's certificate
  - text: User:ANONYMOUS
    correct: true
  - The client's IP
  - The truststore's alias
explain: The broker never asked who the client is; only mutual TLS gives the client a name.
```

```quiz
id: te-reply
question: Why is the CA certificate imported into the broker's keystore before the signed broker certificate?
options:
  - text: So that keytool can build the chain from the certificate reply to a trusted root
    correct: true
  - Because the CA key is stored there
  - Because Kafka reads only the first entry
  - It is not needed
explain: keytool refuses a reply it cannot chain to a certificate it already trusts.
```

```task
id: te-payments
title: Payments over TLS
goal: |
  The lab CA and the broker's files are ready in `~/lab/security` (`ca.crt`, `broker.p12`, `truststore.p12`, with the lab password `changeit`). Open an `SSL` listener on `localhost:9094` with them, keeping `PLAINTEXT` on 9092. Then write a client config `/home/learner/lab/security/client-ssl.properties` that trusts the lab CA, and with it, over port 9094, create the topic `payments` with 2 partitions.
setup: |
  @include shared/security.sh
  lab_tls
  rm -f $D/client-ssl.properties
  lab_node
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic payments >/dev/null 2>&1 || true
folder: /home/learner/lab/security
hints:
  - "The listener: `listeners`, `advertised.listeners` and the map gain `SSL://localhost:9094` and `SSL:SSL`; append the seven `ssl.*` lines of the lesson; restart."
  - "The client config: `security.protocol=SSL` and the three `ssl.truststore.*` settings for `truststore.p12`."
  - "`kafka-topics.sh --bootstrap-server localhost:9094 --command-config ~/lab/security/client-ssl.properties --create --topic payments --partitions 2`"
checks:
  - name: the SSL listener presents the broker certificate
    run: |
      timeout 10 openssl s_client -connect localhost:9094 -CAfile /home/learner/lab/security/ca.crt -verify_hostname localhost < /dev/null 2>/dev/null | grep -o 'Verify return code: 0 (ok)'
    expect: "Verify return code: 0 (ok)"
    within: 60
  - name: the client config works over 9094
    run: timeout 25 kafka-topics.sh --bootstrap-server localhost:9094 --command-config /home/learner/lab/security/client-ssl.properties --list 2>/dev/null | grep -x payments
    expect: payments
    within: 30
  - name: payments has 2 partitions
    run: |
      kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic payments 2>/dev/null | grep -o 'PartitionCount: [0-9]*'
    expect: "PartitionCount: 2"
solution: |
  pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
  i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
  sed -i -e 's|^listeners=.*|listeners=PLAINTEXT://localhost:9092,CONTROLLER://localhost:9093,SSL://localhost:9094|' -e 's|^advertised\.listeners=.*|advertised.listeners=PLAINTEXT://localhost:9092,SSL://localhost:9094|' -e 's|^listener\.security\.protocol\.map=.*|listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT,SSL:SSL|' /etc/kafka/server.properties
  printf '%s\n' ssl.keystore.type=PKCS12 ssl.keystore.location=/home/learner/lab/security/broker.p12 ssl.keystore.password=changeit ssl.key.password=changeit ssl.truststore.type=PKCS12 ssl.truststore.location=/home/learner/lab/security/truststore.p12 ssl.truststore.password=changeit >> /etc/kafka/server.properties
  /usr/local/lib/sandbox/start.d/kafka
  printf '%s\n' security.protocol=SSL ssl.truststore.type=PKCS12 ssl.truststore.location=/home/learner/lab/security/truststore.p12 ssl.truststore.password=changeit > ~/lab/security/client-ssl.properties
  kafka-topics.sh --bootstrap-server localhost:9094 --command-config ~/lab/security/client-ssl.properties --create --topic payments --partitions 2
```
