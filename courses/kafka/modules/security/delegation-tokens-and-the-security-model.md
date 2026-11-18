---
id: delegation-tokens-and-the-security-model
title: Delegation tokens and the security model
summary: "A delegation token is a short-lived credential a logged-in user hands to the workers of a job, so they never see the password. Turn tokens on with delegation.token.secret.key, create, use, describe, renew and expire one with kafka-delegation-tokens.sh, glance at per-user quotas, read what Kafka's security model leaves to the operator, Connect and Streams included, and compare how other platforms secure the same things."
minutes: 40
objectives:
  - Enable delegation tokens with `delegation.token.secret.key` and name their lifetime settings
  - Create, use, describe, renew and expire a token with `kafka-delegation-tokens.sh`
  - Explain which connections may ask for tokens and why
  - Set a per-user quota and say why quotas depend on authentication
  - Summarize the security model of the broker, Connect and Streams
  - Compare Kafka's security with RabbitMQ, NATS, Pulsar, Redpanda, Redis and the cloud services
sources:
  - title: "Authentication using SASL: delegation tokens"
    url: https://kafka.apache.org/44/security/authentication-using-sasl/
  - title: "DelegationTokenCommand.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/DelegationTokenCommand.java
  - title: "Errors.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/protocol/Errors.java
  - title: "Security model"
    url: https://kafka.apache.org/44/security/security-model/
  - title: "Security model: Kafka Connect"
    url: https://kafka.apache.org/44/security/security-model-connect/
  - title: "Security model: Kafka Streams"
    url: https://kafka.apache.org/44/security/security-model-streams/
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Multi-tenancy"
    url: https://kafka.apache.org/44/operations/multi-tenancy/
  - title: "Incorporating security features in a running cluster"
    url: https://kafka.apache.org/44/security/incorporating-security-features-in-a-running-cluster/
  - title: "RabbitMQ: authentication, authorisation, access control"
    url: https://www.rabbitmq.com/docs/access-control
  - title: "NATS: securing NATS"
    url: https://docs.nats.io/running-a-nats-service/configuration/securing_nats
  - title: "Pulsar: security overview"
    url: https://pulsar.apache.org/docs/next/security-overview/
  - title: "Redpanda: authentication (vendor documentation)"
    url: https://docs.redpanda.com/current/manage/security/authentication/
  - title: "Redpanda: role-based access control (vendor documentation)"
    url: https://docs.redpanda.com/current/manage/security/authorization/rbac/
  - title: "Redis: ACL"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/security/acl/
  - title: "Amazon MSK: IAM access control"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/iam-access-control.html
  - title: "Amazon MSK: configure clients for IAM access control"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/configure-clients-for-iam-access-control.html
  - title: "Kinesis Data Streams: controlling access with IAM"
    url: https://docs.aws.amazon.com/streams/latest/dev/controlling-access.html
  - title: "Pub/Sub: access control with IAM"
    url: https://docs.cloud.google.com/pubsub/docs/access-control
  - title: "Azure Event Hubs: authorize access"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/authorize-access-event-hubs
  - title: "Streams developer guide: security"
    url: https://kafka.apache.org/44/streams/developer-guide/security/
---

## Why tokens

A Spark or Flink job runs on dozens of workers, each a Kafka client. Giving every worker the job owner's password or Kerberos keytab spreads a long-lived secret across machines. A **delegation token** is the alternative: the owner logs in once, asks the brokers for a token, and hands the token to the workers. A token has an id and an HMAC, works as a SCRAM username and password, expires on its own, and can be renewed or cancelled without touching the owner's credential. "Delegation token authentication piggybacks on the current SASL/SCRAM authentication mechanism", so the listener must offer SCRAM ([SASL](https://kafka.apache.org/44/security/authentication-using-sasl/)).

## Turning tokens on

Users and a SCRAM listener, as before, and one more setting:

```sh runnable
mkdir -p ~/lab/security && cd ~/lab/security
for u in alice bob; do
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --add-config "SCRAM-SHA-512=[password=$u-secret]" --entity-type users --entity-name $u
  printf '%s\n' security.protocol=SASL_PLAINTEXT sasl.mechanism=SCRAM-SHA-512 "sasl.jaas.config=org.apache.kafka.common.security.scram.ScramLoginModule required username=\"$u\" password=\"$u-secret\";" > $u.properties
done
pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
sed -i -e 's|^listeners=.*|listeners=PLAINTEXT://localhost:9092,CONTROLLER://localhost:9093,SASL_PLAINTEXT://localhost:9095|' \
  -e 's|^advertised\.listeners=.*|advertised.listeners=PLAINTEXT://localhost:9092,SASL_PLAINTEXT://localhost:9095|' \
  -e 's|^listener\.security\.protocol\.map=.*|listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT,SASL_PLAINTEXT:SASL_PLAINTEXT|' \
  /etc/kafka/server.properties
cat >> /etc/kafka/server.properties <<'EOF'
sasl.enabled.mechanisms=SCRAM-SHA-512
listener.name.sasl_plaintext.scram-sha-512.sasl.jaas.config=org.apache.kafka.common.security.scram.ScramLoginModule required;
delegation.token.secret.key=lab-delegation-token-secret
EOF
/usr/local/lib/sandbox/start.d/kafka
```

**`delegation.token.secret.key`** is the secret the brokers sign tokens with, here a lab value. "The same secret key must be configured across all the brokers", and "the controllers must also be configured with the secret". It sits in `server.properties` as plain text, so a real one belongs behind a config provider. Unset or empty, tokens are off, and every token call fails with `DelegationTokenDisabledException: Delegation Token feature is not enabled.` Three more settings shape a token's life, all read-only ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)):

| Setting | Default | Meaning |
| --- | --- | --- |
| `delegation.token.expiry.time.ms` | 86400000 (1 day) | how long a token lives before it needs renewing |
| `delegation.token.max.lifetime.ms` | 604800000 (7 days) | the most it can live, however often renewed |
| `delegation.token.expiry.check.interval.ms` | 3600000 (1 hour) | how often brokers remove expired tokens |

## Who may ask

A token is issued to whoever asks, so the asker must have proved who they are with a real credential. The anonymous listener cannot. The tool insists on `--command-config`, so give it a file with nothing secret in it:

```console runnable
$ echo client.id=anonymous-asker > anon.properties

$ kafka-delegation-tokens.sh --bootstrap-server localhost:9092 --command-config anon.properties --create --max-life-time-period -1 2>&1 | grep -o -m1 'Delegation Token requests are not allowed[^.]*'
Delegation Token requests are not allowed on PLAINTEXT/1-way SSL channels and on delegation token authenticated channels
```

The error (`DELEGATION_TOKEN_REQUEST_NOT_ALLOWED`, code 64) lists the three channels that may not ask: `PLAINTEXT`, one-way TLS (both anonymous), and a connection that itself logged in with a token, so a token cannot breed more tokens.

## Creating one

Alice asks over the SCRAM listener, and names bob as a renewer:

```console runnable
$ kafka-delegation-tokens.sh --bootstrap-server localhost:9095 --command-config alice.properties --create --max-life-time-period -1 --renewer-principal User:bob > token.txt

$ cat token.txt
Calling create token operation with renewers :[User:bob] , max-life-time-period :-1
Created delegation token with tokenId : BPDDlcCMSJiiyHS2maxz4g

TOKENID         HMAC                           OWNER           REQUESTER       RENEWERS                  ISSUEDATE       EXPIRYDATE      MAXDATE        

BPDDlcCMSJiiyHS2maxz4g zRBcvI/gnNINj0kgmOXX1PUXjU+tPDxSYZwy4FCD2K6XSUj0kBSedPaRXQOmmwXzK0+srIENP5KFoJH60hxEXw== User:alice      User:alice      [User:bob]                2026-11-15T18:03 2026-11-16T18:03 2026-11-22T18:03
```

The tool first echoes the call, then the new token's id, then a table. It prints an empty line before the header and before every row, and pads the columns to fixed widths that a long HMAC overruns. The id, the HMAC and the dates differ on every run; this HMAC belonged to a lab token on a node that has since been reset.

- **`--create`** needs **`--max-life-time-period`**; `-1` means the broker's `delegation.token.max.lifetime.ms`. `--bootstrap-server` and `--command-config` are required for every action.
- **`--renewer-principal User:bob`**: who besides the owner may renew it; repeatable. `--owner-principal` would create a token for someone else, which needs the `CreateTokens` operation on that user.
- **`tokenId`**: the token's public name, used as the SCRAM username. **`HMAC`**: its secret, Base64, used as the password; the file holding it is as sensitive as a password.
- **`OWNER`** is whose rights the token carries, **`REQUESTER`** who asked. **`EXPIRYDATE`** is one day after issue, **`MAXDATE`** seven; dates are `yyyy-MM-dd'T'HH:mm`.

## Using it

The table's last line has the id and the HMAC. A client logs in with them through the SCRAM login module and `tokenauth="true"`:

```console runnable
$ id=$(awk '/^TOKENID/ {h=1; next} h && NF {print $1; exit}' token.txt); hmac=$(awk '/^TOKENID/ {h=1; next} h && NF {print $2; exit}' token.txt)

$ printf '%s\n' security.protocol=SASL_PLAINTEXT sasl.mechanism=SCRAM-SHA-512 "sasl.jaas.config=org.apache.kafka.common.security.scram.ScramLoginModule required username=\"$id\" password=\"$hmac\" tokenauth=\"true\";" > token.properties

$ kafka-topics.sh --bootstrap-server localhost:9095 --command-config token.properties --create --topic job-output
Created topic job-output.

$ kafka-delegation-tokens.sh --bootstrap-server localhost:9095 --command-config token.properties --create --max-life-time-period -1 2>&1 | grep -o -m1 'not allowed on [^.]*'
not allowed on PLAINTEXT/1-way SSL channels and on delegation token authenticated channels
```

- **`awk '/^TOKENID/ {h=1; next} h && NF {print $1; exit}'`** finds the header line, then prints the first column of the first non-empty line after it, and stops; the empty line the tool prints before each row is skipped by `NF`, the number of fields, which is 0 on an empty line. `$2` is the HMAC. The two shell variables live only in this terminal.
- **`tokenauth="true"`** tells the broker the username is a token id, checked against the tokens in the metadata log rather than the SCRAM users. The client is then `User:alice`, with alice's ACLs.
- The topic was created, so the token login worked. The second call shows the rule above: a token-authenticated connection cannot ask for tokens.

## Describing, renewing, expiring

```console runnable
$ kafka-delegation-tokens.sh --bootstrap-server localhost:9095 --command-config alice.properties --describe --owner-principal User:alice | grep -c "^$id "
1

$ kafka-delegation-tokens.sh --bootstrap-server localhost:9095 --command-config bob.properties --renew --renew-time-period -1 --hmac "$hmac" | tail -1
Completed renew operation. New expiry date : 2026-11-16T18:03

$ kafka-delegation-tokens.sh --bootstrap-server localhost:9095 --command-config alice.properties --expire --expiry-time-period -1 --hmac "$hmac" | tail -1
Completed expire operation. New expiry date : 2026-11-15T18:03

$ kafka-topics.sh --bootstrap-server localhost:9095 --command-config token.properties --list 2>&1 | grep -o -m1 'Authentication failed[^(]*'
Authentication failed during authentication due to invalid credentials with SASL mechanism SCRAM-SHA-512 
```

- **`--describe --owner-principal User:alice`** lists alice's tokens, in the same table as `--create`. `grep -c` counts the rows that start with this token's id, and there is one. On `--describe` the option names whose tokens to list; on `--create` it names who the new token is for.
- The owner has to be named even when alice asks about their own tokens. The tool's help says that without `--owner-principal` it lists "all the user-owned tokens and tokens where the user has Describe permissions". In fact the 4.4 tool then sends the broker an empty list of owners, and the broker answers an empty list with no tokens, so the same `grep -c` would print 0.
- **`--renew --renew-time-period -1 --hmac`**: bob, a renewer, sets the expiry to one `delegation.token.expiry.time.ms` from now, never past `MAXDATE`. The tool first echoes the call, HMAC included, so `tail -1` keeps only its last line, `Completed renew operation` with the new expiry date. Here the token was under a minute old, so the new date is the same minute as the old one; a workflow renews shortly before each expiry while the job runs.
- **`--expire --expiry-time-period -1`**: "the token will get invalidated immediately", so its new expiry date is now. A positive value would move its expiry to that many milliseconds from now instead. The tool ends with `Completed expire operation`, and the next login with the token fails like a wrong password: the broker gives the same message for every failed SCRAM login.

## Quotas need a name

Authentication also gives quotas something to hold on to. Kafka "supports different types of (per-user principal) client quotas", and "a client's quotas apply irrespective of which topics the client is writing to or reading from" ([multi-tenancy](https://kafka.apache.org/44/operations/multi-tenancy/)); without authentication every client is the same `ANONYMOUS`. A preview, which [[configuration-and-tuning]] covers in full:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --add-config 'producer_byte_rate=1048576,consumer_byte_rate=2097152' --entity-type users --entity-name alice
Completed updating config for user alice.

$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type users --entity-name alice
Quota configs for user-principal 'alice' are consumer_byte_rate=2097152.0, producer_byte_rate=1048576.0
SCRAM credential configs for user-principal 'alice' are SCRAM-SHA-512=iterations=4096
```

Alice may now produce 1 MiB/s and fetch 2 MiB/s per broker; above that the broker delays its responses. Quotas are stored as decimal numbers, hence the `.0`. Quotas and SCRAM credentials are both configs of the `users` entity, which is why one describe shows both, the quotas first.

## The security model

The broker's model, from the first lesson: security is off by default, the operator is trusted, and the operator secures the data plane, the Admin API and JMX separately, provides encryption at rest, and ships the authorizer log off the broker. It adds a few points about secrets and plugins ([security model](https://kafka.apache.org/44/security/security-model/)):

- **Plugins run with the broker's rights.** Authorizers, serializers, connectors, transforms and config providers: "Configuring one is equivalent to running its code, so only install and use plugins that you fully trust."
- **Secrets stay out of files under version control.** Use a `ConfigProvider` reference instead of the cleartext value, and set `allowed.paths` on file-based providers ([[configuration-and-tuning]] shows them). This lab's `ssl.keystore.password=changeit` is exactly what not to commit.
- **Dynamic passwords are not encrypted.** A keystore password set with `kafka-configs.sh` lands in the metadata log as it is: "In KRaft mode, Kafka stores sensitive data in records, and the data is not encrypted in Kafka" ([zk2kraft](https://kafka.apache.org/44/getting-started/zk2kraft/)). The `password.encoder.*` settings that encrypted them in ZooKeeper mode are gone in 4.x, so every node's `__cluster_metadata` directory, snapshots included, needs the same protection as the secrets in it.

**Kafka Connect** has its own surface ([Connect model](https://kafka.apache.org/44/security/security-model-connect/)):

- "The REST API is unauthenticated by default." Anyone who can reach port 8083 can create, change or delete connectors, so it stays on a management network or behind a proxy; `admin.listeners` separates the admin endpoints.
- A connector's config can override the worker's client settings, credentials included, and some overrides load classes (`sasl.jaas.config`, `sasl.login.class`). Such overrides "are by design a code-execution vector". `connector.client.config.override.policy` is `All` by default; the page recommends `Allowlist` (recommended since 4.2, and the default from 5.0) with only the keys you need.
- "A worker authenticates to Kafka as a single principal", so ACLs cannot tell its connectors apart: give each connector its own topic prefix, and teams that do not trust each other their own Connect cluster.

**Kafka Streams** is a library, so it "inherits the broker's authentication, authorization, and transport-encryption model" through the usual `ssl.*` and `sasl.*` settings ([Streams model](https://kafka.apache.org/44/security/security-model-streams/)). "A Streams application authenticates as a single principal", which needs ACLs on its source topics, on its internal repartition and changelog topics, "typically `<application.id>-*`" (a prefixed ACL), and on the consumer group `<application.id>`. Its state stores on local disk are not encrypted by Kafka.

**Securing a running cluster** is done in rolling restarts, one broker at a time, waiting for its replicas to rejoin the ISR before the next ([running cluster](https://kafka.apache.org/44/security/incorporating-security-features-in-a-running-cluster/)): open the secured listener beside PLAINTEXT, move the clients to it, move broker traffic with `security.inter.broker.protocol` (or `inter.broker.listener.name`) in a second bounce, and close PLAINTEXT in a third.

## How others do it

Every broker answers the same three questions: who is connecting, what may they do, and is the wire safe. They differ in where identities live and how fine the rules are.

| Platform | Identities | Authorization | Encryption |
| --- | --- | --- | --- |
| Kafka | SASL (SCRAM, PLAIN, OAUTHBEARER, Kerberos) or client certificates; delegation tokens | ACLs per principal on topics, groups, cluster, transactional IDs, literal or prefixed | TLS per listener; nothing at rest |
| RabbitMQ | internal users, or LDAP and HTTP backends, over PLAIN and AMQPLAIN; x.509 certificates through the EXTERNAL plugin; OAuth 2 tokens | per virtual host: three regexes, configure, write, read; topic permissions on routing keys | TLS |
| NATS | tokens, user/password, NKeys, decentralized JWTs (operator, account, user), auth callout | publish and subscribe permissions per subject; accounts isolate tenants | TLS, client certificates as identity |
| Pulsar | pluggable providers: mTLS, JWT, Athenz, Kerberos, OAuth 2, OIDC, basic | role-based, per tenant and namespace; superusers create tenants | TLS; end-to-end encryption by clients |
| Redpanda | SCRAM, PLAIN, mTLS; OIDC and Kerberos with an enterprise licence | Kafka ACLs; RBAC with an enterprise licence | TLS |
| Redis | users with passwords (`ACL SETUSER`) | commands, categories, key and channel patterns per user | TLS |
| MSK, Kinesis, Pub/Sub, Event Hubs | the cloud's IAM identities | IAM policies or roles on the cluster, stream, topic or hub | TLS; encryption at rest by the service (on Kinesis, once server-side encryption is turned on) |

- **RabbitMQ** scopes everything to a **virtual host**: a user needs permissions there, three regular expressions saying which resources it may configure, write to and read from, set with `rabbitmqctl set_permissions -p "custom-vhost" "username" ".*" ".*" ".*"`. A new user "must be granted permissions for one or more virtual hosts; otherwise its connections will be refused", and the default `guest` "can only connect over a loopback interface (`localhost`)" ([access control](https://www.rabbitmq.com/docs/access-control)). Kafka's nearest match to a vhost is a topic prefix with prefixed ACLs.
- **NATS** goes furthest from a central user list: in **decentralized auth** an operator signs accounts and accounts sign users, "the operator, account, and user trust chain, with nkeys and JWTs". "An account is an isolated tenant", with its own users and its own subjects, and "once admitted, a user can publish and subscribe only to the subjects you grant it" ([securing NATS](https://docs.nats.io/running-a-nats-service/configuration/securing_nats)).
- **Pulsar** configures "no encryption, authentication, or authorization" by default, like Kafka. Authentication providers map a client to a **role**; superusers create **tenants**, and a tenant's admin role manages namespaces and grants other roles. The docs warn that "if you only enable authentication, an authenticated role token can access all resources in the cluster" ([Pulsar security](https://pulsar.apache.org/docs/next/security-overview/)).
- **Redpanda** speaks the Kafka protocol, so Kafka clients configure SCRAM, PLAIN or mTLS the same way, and `rpk security user create` adds users. "By default, SCRAM users don't have any permissions in the cluster", and ACLs are Kafka's; its RBAC groups ACLs into roles. OIDC, Kerberos and role-based access control "require an enterprise license" ([authentication](https://docs.redpanda.com/current/manage/security/authentication/), [RBAC](https://docs.redpanda.com/current/manage/security/authorization/rbac/); vendor documentation).
- **Redis** ACLs restrict a connection's commands and keys: `ACL SETUSER alice on >p1pp0 ~cached:* +get` allows one command on one key pattern. New users start "off" with no rights ([Redis ACL](https://redis.io/docs/latest/operate/oss_and_stack/management/security/acl/)). The Redis course covers it.
- **The cloud services** replace users and ACLs with the cloud's IAM. Amazon MSK's IAM access control does "both authentication and authorization", Kafka clients log in with `sasl.mechanism=AWS_MSK_IAM` (or `OAUTHBEARER`) over `SASL_SSL` with Amazon's open-source login module, and for IAM identities "Apache Kafka ACLs have no effect" ([MSK IAM](https://docs.aws.amazon.com/msk/latest/developerguide/iam-access-control.html), [clients](https://docs.aws.amazon.com/msk/latest/developerguide/configure-clients-for-iam-access-control.html)). Kinesis grants `kinesis:PutRecord` or `kinesis:GetRecords` on a stream's ARN ([Kinesis IAM](https://docs.aws.amazon.com/streams/latest/dev/controlling-access.html)); Pub/Sub has roles such as `roles/pubsub.publisher` on a topic and `roles/pubsub.subscriber` on a subscription ([Pub/Sub IAM](https://docs.cloud.google.com/pubsub/docs/access-control)); Event Hubs takes Microsoft Entra ID tokens with Azure RBAC, or shared access signatures, which Microsoft ranks below Entra ID ([Event Hubs](https://learn.microsoft.com/en-us/azure/event-hubs/authorize-access-event-hubs)).

**When you would pick it:** Kafka's own SCRAM, mTLS and ACLs when you run the cluster and want no outside dependency; OAUTHBEARER or Kerberos when the company already has an identity provider or a realm; NATS's decentralized JWTs when many tenants must manage their own users without a central user list; Pulsar's tenants when multi-tenancy is the point of the cluster; a cloud service's IAM when everything else already lives in that cloud, so one policy system covers the streams and the rest.

```mistakes
- **Leaving `delegation.token.secret.key` different between brokers, or off the controllers.** Tokens signed by one are not accepted by the others.
- **Treating the HMAC as public.** It is the token's password.
- **Expecting a token to outlive `delegation.token.max.lifetime.ms`.** Renewing cannot push it past MAXDATE; a long job needs a new token.
- **Exposing the Connect REST API.** It is unauthenticated by default, and connector configs can run code.
- **Giving a Streams application ACLs on its input and output only.** It also needs its `<application.id>-` internal topics and its group.
```

## Practice

```quiz
id: dt-why
question: Why would a Spark job's driver hand its workers a delegation token instead of the job owner's password?
options:
  - Tokens are faster to check
  - text: The password stays in one place; the token expires by itself and can be cancelled alone
    correct: true
  - Workers cannot use SCRAM
  - Tokens bypass ACLs
explain: The token carries the owner's rights, for a limited time.
```

```quiz
id: dt-who
question: Over which connection can a client create a delegation token?
options:
  - A PLAINTEXT listener
  - A one-way TLS listener
  - A connection that logged in with a token
  - text: A connection authenticated with SASL (such as SCRAM) or a client certificate
    correct: true
explain: The other three are refused with DELEGATION_TOKEN_REQUEST_NOT_ALLOWED.
```

```quiz
id: dt-secret
question: What does `delegation.token.secret.key` do when unset?
options:
  - Kafka generates one
  - text: Delegation tokens are disabled
    correct: true
  - Tokens are unsigned
  - Every token expires at once
explain: Set it to the same value on every broker and controller.
```

```quiz
id: dt-connect
question: What does the Connect security model say about the REST API?
options:
  - It uses the workers' SASL credentials
  - It is read-only
  - text: It is unauthenticated by default, so it must be kept off untrusted networks
    correct: true
  - It is disabled unless admin.listeners is set
explain: Anyone who reaches it can create, change or delete connectors.
```

```quiz
id: dt-msk
question: An MSK cluster uses IAM access control. What happens to Kafka ACLs for IAM identities?
options:
  - They are checked after IAM
  - text: They have no effect; IAM policies decide
    correct: true
  - They replace IAM policies
  - They are converted into IAM policies
explain: MSK's docs say so; ACL APIs can still be called.
```

```task
id: dt-bob-token
title: A token for bob's job
goal: |
  Tokens are on and alice and bob are SCRAM users on 9095 (configs in `~/lab/security`). As `bob`, create a delegation token with `User:alice` as a renewer, then write a client config for that token to `/home/learner/lab/security/bob-token.properties`, so that a client using it logs in as bob on 9095.
setup: |
  @include shared/security.sh
  lab_node sasl tokens
  lab_user alice
  lab_user bob
  rm -f $D/bob-token.properties
folder: /home/learner/lab/security
hints:
  - "`kafka-delegation-tokens.sh --bootstrap-server localhost:9095 --command-config ~/lab/security/bob.properties --create --max-life-time-period -1 --renewer-principal User:alice > ~/lab/security/bob-token.txt`"
  - "The table's last row has the id (column 1) and the HMAC (column 2); mind the empty line the tool prints before each row. The JAAS line uses them as `username` and `password`, with `tokenauth=\"true\"`."
checks:
  - name: bob owns a token alice may renew
    run: kafka-delegation-tokens.sh --bootstrap-server localhost:9095 --command-config /home/learner/lab/security/bob.properties --describe --owner-principal User:bob 2>/dev/null | grep -c 'User:bob .*\[User:alice\]'
    match: '[1-9][0-9]*'
  - name: the config is a token login
    run: grep -c 'tokenauth="true"' /home/learner/lab/security/bob-token.properties
    expect: "1"
  - name: it logs in on 9095
    run: timeout 25 kafka-topics.sh --bootstrap-server localhost:9095 --command-config /home/learner/lab/security/bob-token.properties --list >/dev/null 2>&1 && echo ok
    expect: ok
    within: 30
solution: |
  kafka-delegation-tokens.sh --bootstrap-server localhost:9095 --command-config ~/lab/security/bob.properties --create --max-life-time-period -1 --renewer-principal User:alice > ~/lab/security/bob-token.txt
  id=$(awk '/^TOKENID/ {h=1; next} h && NF {print $1; exit}' ~/lab/security/bob-token.txt); hmac=$(awk '/^TOKENID/ {h=1; next} h && NF {print $2; exit}' ~/lab/security/bob-token.txt)
  printf '%s\n' security.protocol=SASL_PLAINTEXT sasl.mechanism=SCRAM-SHA-512 "sasl.jaas.config=org.apache.kafka.common.security.scram.ScramLoginModule required username=\"$id\" password=\"$hmac\" tokenauth=\"true\";" > ~/lab/security/bob-token.properties
```
