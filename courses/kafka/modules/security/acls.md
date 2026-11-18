---
id: acls
title: Authorization with ACLs
summary: "Authentication says who a client is; the authorizer decides what it may do. Turn on KRaft's StandardAuthorizer with a super user, watch a produce fail with TopicAuthorizationException and the denial land in the authorizer log, then grant, list, deny and remove rights with kafka-acls.sh, by literal name and by prefix, with the producer and consumer shortcuts."
minutes: 40
objectives:
  - Turn on `StandardAuthorizer` with `authorizer.class.name` and `super.users`, and explain `allow.everyone.if.no.acl.found`
  - Read a denied request in `kafka-authorizer.log`
  - Add, list and remove ACLs with `kafka-acls.sh`, with `--producer`, `--consumer` and single operations
  - Use prefixed patterns, deny rules and `--resource-pattern-type match`
  - Map the requests a producer and a consumer send to the operations and resources they need
sources:
  - title: "Authorization and ACLs"
    url: https://kafka.apache.org/44/security/authorization-and-acls/
  - title: "Multi-tenancy"
    url: https://kafka.apache.org/44/operations/multi-tenancy/
  - title: "Security model"
    url: https://kafka.apache.org/44/security/security-model/
  - title: "AclCommand.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/AclCommand.java
  - title: "StandardAuthorizerData.java"
    url: https://raw.githubusercontent.com/apache/kafka/trunk/metadata/src/main/java/org/apache/kafka/metadata/authorizer/StandardAuthorizerData.java
  - title: "log4j2.yaml (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/config/log4j2.yaml
---

## Two users and a SASL listener

This lesson needs a SCRAM listener and two users like the previous one's, and the reset took them away. Create alice and bob again, each with a lab password and a client config:

```sh runnable
mkdir -p ~/lab/security && cd ~/lab/security
for u in alice bob; do
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --add-config "SCRAM-SHA-512=[password=$u-secret]" --entity-type users --entity-name $u
  printf '%s\n' security.protocol=SASL_PLAINTEXT sasl.mechanism=SCRAM-SHA-512 "sasl.jaas.config=org.apache.kafka.common.security.scram.ScramLoginModule required username=\"$u\" password=\"$u-secret\";" > $u.properties
done
```

The loop runs the same two commands for each name; `$u` is the user, and `\"` puts a double quote inside the double-quoted JAAS line.

## Turning on the authorizer

Without an authorizer every request is allowed. KRaft's is **`StandardAuthorizer`**, which keeps ACLs in the metadata log, so every broker and controller has them. It is set "on all nodes (brokers, controllers, or combined nodes)" ([ACLs](https://kafka.apache.org/44/security/authorization-and-acls/)). Restart the node with the SASL listener and the authorizer:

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
authorizer.class.name=org.apache.kafka.metadata.authorizer.StandardAuthorizer
super.users=User:ANONYMOUS
EOF
/usr/local/lib/sandbox/start.d/kafka
```

- **`authorizer.class.name=org.apache.kafka.metadata.authorizer.StandardAuthorizer`**: the authorizer class (default empty, none). It is read-only: a restart applies it. A custom one implements `org.apache.kafka.server.authorizer.Authorizer`.
- **`super.users=User:ANONYMOUS`**: principals every check allows, separated by semicolons, since a certificate's name can contain commas: `super.users=User:Bob;User:Alice`. `User` is case-sensitive.

Why ANONYMOUS? The node talks to its own controller over the `PLAINTEXT` controller listener. The broker forwards admin requests to the controller in an `Envelope`, and the controller "first authorizes the `Envelope` request using the authenticated broker principal", then the request inside it with the client's principal. On `PLAINTEXT` that principal is `ANONYMOUS`, so it must be a super user or the node cannot work. It also keeps 9092 open to the lab's tools and checks. In production the controller and inter-broker listeners use SSL or SASL, `super.users` names the brokers' and the administrators' principals, and there is no anonymous listener at all.

The default for everyone else is no: when no ACL matches a resource, only super users may use it. **`allow.everyone.if.no.acl.found=true`** reverses that for resources that have no ACL at all; the docs keep it for development, tests and phased rollouts, and production keeps the default `false`.

## A denied produce

As the anonymous super user, create a topic; then try to write to it as alice:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders
Created topic orders.

$ echo o-1 | timeout 60 kafka-console-producer.sh --bootstrap-server localhost:9095 --command-config alice.properties --topic orders 2>&1 | grep -o -m1 'TopicAuthorizationException: [^(]*'
TopicAuthorizationException: Not authorized to access topics: [orders]
```

Alice logged in, so authentication passed; the authorizer refused the request. `timeout 60` stops the producer if it keeps waiting. Errors on the wire carry a code (`TOPIC_AUTHORIZATION_FAILED` is 29, `GROUP_AUTHORIZATION_FAILED` 30, `CLUSTER_AUTHORIZATION_FAILED` 31), and the client turns them into these exceptions.

Every denial is written to the **authorizer log**, `kafka-authorizer.log` beside `server.log`. Kafka's Log4j 2 config sends the logger `kafka.authorizer.logger` there at `INFO`, with `additivity: false` so it appears nowhere else. Denials are logged at `INFO`, allowed requests only at `DEBUG`:

```console runnable
$ grep -m1 -o 'Principal = User:alice is Denied.*' /var/log/kafka/kafka-authorizer.log
Principal = User:alice is Denied operation = DESCRIBE from host = 127.0.0.1 on resource = Topic:LITERAL:orders for request = Metadata with resourceRefCount = 1 based on rule DefaultDeny (kafka.authorizer.logger)
```

The line reads left to right: the **principal**, the decision, the **operation** (`DESCRIBE`: may the client know the topic exists), the client's **host**, the **resource** as type, pattern type and name, the **request** that asked (`Metadata`, the producer's first call), how many times the request named the resource, and the **rule** that decided. `DefaultDeny` is "no ACL matched"; `MatchingAcl(acl=...)` names an ACL, and `SuperUser` a super user. `(kafka.authorizer.logger)` at the end is the logger's name. The security model asks that in regulated environments this log be shipped "to durable, append-only storage off-broker", since "there is no built-in tamper-evident audit trail".

## Granting with kafka-acls.sh

An **ACL** is a principal, a host, an operation, allow or deny, on a resource pattern. The producer shortcut adds what a producer needs on a topic:

```console runnable
$ kafka-acls.sh --bootstrap-server localhost:9092 --add --allow-principal User:alice --producer --topic orders
Adding ACLs for resource `ResourcePattern(resourceType=TOPIC, name=orders, patternType=LITERAL)`: 
 	(principal=User:alice, host=*, operation=WRITE, permissionType=ALLOW)
	(principal=User:alice, host=*, operation=DESCRIBE, permissionType=ALLOW)
	(principal=User:alice, host=*, operation=CREATE, permissionType=ALLOW)
```

The tool prints the ACLs it adds and stops; `--list`, below, shows what a resource has in all.

- **`--add`**, **`--remove`**, **`--list`**: the action. **`--bootstrap-server`** reaches a broker; `--bootstrap-controller` reaches a controller instead. `--command-config` passes client settings, for a secured cluster.
- **`--allow-principal User:alice`**: who. **`--allow-host`** would limit it to an IP address (not a host name); with a principal given and no host, it is `*`.
- **`--producer`**: `WRITE`, `DESCRIBE` and `CREATE` on the topic, plus `WRITE` and `DESCRIBE` on a transactional ID when `--transactional-id` is given. `--idempotent` adds `IDEMPOTENT_WRITE` on the cluster, which no longer matters: since KIP-679 a producer with `WRITE` on any topic may get an idempotent producer id, which is why alice's idempotent console producer below needs nothing more.
- **`--topic orders`**: the resource. The others are `--group`, `--cluster`, `--transactional-id`, `--delegation-token` and `--user-principal`.

Alice can now produce; read it back as the super user:

```console runnable
$ printf 'o-1\no-2\n' | kafka-console-producer.sh --bootstrap-server localhost:9095 --command-config alice.properties --topic orders

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --from-beginning --max-messages 2 --timeout-ms 15000 2>/dev/null
o-1
o-2
```

## A consumer needs a group too

Give bob only the topic, and try to read in a group:

```console runnable
$ kafka-acls.sh --bootstrap-server localhost:9092 --add --allow-principal User:bob --operation Read --operation Describe --topic orders > /dev/null

$ kafka-console-consumer.sh --bootstrap-server localhost:9095 --command-config bob.properties --topic orders --group billing --from-beginning --timeout-ms 15000 2>&1 | grep -o -m1 'GroupAuthorizationException: [^(]*'
GroupAuthorizationException: Not authorized to access group: billing
```

`--operation` can be repeated; operations are case-insensitive. Joining a group and committing offsets need `READ` on the group; fetching needs `READ` on the topic, and committing an offset checks the group first, then the topic. Add the group:

```console runnable
$ kafka-acls.sh --bootstrap-server localhost:9092 --add --allow-principal User:bob --operation Read --group billing > /dev/null

$ kafka-console-consumer.sh --bootstrap-server localhost:9095 --command-config bob.properties --topic orders --group billing --from-beginning --max-messages 2 --timeout-ms 15000 2>/dev/null
o-1
o-2
```

`--consumer --topic orders --group billing` adds the same three ACLs in one go: `READ` and `DESCRIBE` on the topic and `READ` on the group, which is why `--consumer` needs `--group`.

## What each request needs

The docs map every request to the operations it needs. The ones applications meet:

| Request | Needs |
| --- | --- |
| `Produce` | `WRITE` on the topic; `WRITE` on the transactional ID for a transactional producer |
| `Fetch` (a consumer) | `READ` on the topic; a follower replica needs `CLUSTER_ACTION` on the cluster |
| `Metadata` | `DESCRIBE` on each topic it names (`CREATE` too, if it auto-creates) |
| `JoinGroup`, `Heartbeat`, `OffsetCommit` | `READ` on the group; `OffsetCommit` also `READ` on the topic |
| `CreateTopics` | `CREATE` on the cluster, or on the topic |
| `DescribeConfigs` | `DESCRIBE_CONFIGS` on the cluster (broker configs) or the topic |
| `CreateAcls`, `AlterUserScramCredentials` | `ALTER` on the cluster |

The docs list the operations `Read`, `Write`, `Create`, `Delete`, `Alter`, `Describe`, `ClusterAction`, `DescribeConfigs`, `AlterConfigs`, `IdempotentWrite`, `CreateTokens`, `DescribeTokens` and `All`, on six resource types: `Topic`, `Group`, `Cluster`, `TransactionalId`, `DelegationToken` and `User`. The 4.4 code has one more, `TwoPhaseCommit` (KIP-939), for transactional producers that take part in an outside two-phase commit.

## Listing and removing

```console runnable
$ kafka-acls.sh --bootstrap-server localhost:9092 --list --topic orders
Current ACLs for resource `ResourcePattern(resourceType=TOPIC, name=orders, patternType=LITERAL)`:
	(principal=User:bob, host=*, operation=DESCRIBE, permissionType=ALLOW)
	(principal=User:alice, host=*, operation=WRITE, permissionType=ALLOW)
	(principal=User:alice, host=*, operation=CREATE, permissionType=ALLOW)
	(principal=User:bob, host=*, operation=READ, permissionType=ALLOW)
	(principal=User:alice, host=*, operation=DESCRIBE, permissionType=ALLOW)

$ kafka-acls.sh --bootstrap-server localhost:9092 --list --principal User:bob | grep -c 'principal=User:bob'
3
```

`--list` on a resource shows the ACLs on exactly that pattern, in no fixed order; `--principal` filters by who, across every resource. Bob has three: `READ` and `DESCRIBE` on `orders` and `READ` on the group `billing`. Removing takes the same arguments as adding, and asks "Are you sure ...? (y/n)" unless given `--force`, which a script always passes:

```console runnable
$ kafka-acls.sh --bootstrap-server localhost:9092 --remove --force --allow-principal User:alice --operation Create --topic orders

$ kafka-acls.sh --bootstrap-server localhost:9092 --list --topic orders | grep -c 'User:alice'
2
```

`--remove --force` prints nothing, and alice keeps `WRITE` and `DESCRIBE` on `orders`.

## Prefixes, and what a client can see

Naming topics by team and granting by prefix keeps the ACL list short, the pattern the multi-tenancy page recommends ([multi-tenancy](https://kafka.apache.org/44/operations/multi-tenancy/)). Let alice produce to every topic whose name starts with `shop.`, and create them:

```console runnable
$ kafka-acls.sh --bootstrap-server localhost:9092 --add --allow-principal User:alice --producer --topic shop. --resource-pattern-type prefixed > /dev/null

$ kafka-topics.sh --bootstrap-server localhost:9095 --command-config alice.properties --create --topic shop.carts
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic shop.carts.

$ kafka-topics.sh --bootstrap-server localhost:9095 --command-config alice.properties --create --topic billing.refunds 2>&1 | grep -o -m1 'TopicAuthorizationException: [^(]*'
TopicAuthorizationException: Authorization failed.

$ kafka-topics.sh --bootstrap-server localhost:9095 --command-config alice.properties --list
orders
shop.carts

$ kafka-acls.sh --bootstrap-server localhost:9092 --list --topic shop.carts --resource-pattern-type match | grep -o 'name=[^,]*, patternType=[A-Z]*'
name=shop., patternType=PREFIXED
```

- **`--resource-pattern-type prefixed --topic shop.`**: every topic whose name starts with `shop.`. The type is `literal` by default; `--topic '*'` (quoted for the shell) is the wildcard, every topic.
- The **`WARNING`** comes with any topic name that has a period or an underscore: metric names turn `.` into `_`, so `shop.carts` and `shop_carts` would collide. It is harmless here, and the topic is created.
- **`billing.refunds`** is refused with `Authorization failed.`, the short message a `CreateTopics` refusal carries, rather than a list of topics.
- Alice's **`--list`** shows only the topics she may describe, `orders` (her `DESCRIBE` from `--producer`) and `shop.carts`: a client does not even learn that the others exist.
- **`--resource-pattern-type match`** on `--list` shows every pattern that applies to one name: literal, prefixed and wildcard. For `shop.carts` there is only the prefixed one.

## Deny wins

A `DENY` ACL beats any `ALLOW`. Deny bob reading `orders` from anywhere, try, and take the rule away again:

```console runnable
$ kafka-acls.sh --bootstrap-server localhost:9092 --add --deny-principal User:bob --operation Read --topic orders > /dev/null

$ kafka-console-consumer.sh --bootstrap-server localhost:9095 --command-config bob.properties --topic orders --group billing --from-beginning --timeout-ms 15000 2>&1 | grep -o -m1 'TopicAuthorizationException: [^(]*'
TopicAuthorizationException: Not authorized to access topics: [orders]

$ kafka-acls.sh --bootstrap-server localhost:9092 --remove --force --deny-principal User:bob --operation Read --topic orders
```

Bob kept his `ALLOW` for `READ` the whole time, and the read was refused all the same. The docs' example of a deny rule lets every user read a topic and shuts out one user from one address: `--allow-principal User:'*' --allow-host '*' --deny-principal User:BadBob --deny-host 198.51.100.3 --operation Read --topic Test-topic`. Deny rules are for exceptions; the default is already deny.

ACLs live in the metadata log like topics and SCRAM users, so they survive a restart; the sandbox's reset restores the data directory, which is why every lesson starts with none.

```mistakes
- **Turning on the authorizer without a super user.** The brokers' own requests are denied and nothing works; set `super.users` to the brokers' principals first.
- **Making `User:ANONYMOUS` a super user outside a lab.** Every client on a PLAINTEXT listener, and every one-way TLS client, then has every right.
- **Granting a consumer the topic but not the group.** It fails with `GroupAuthorizationException`.
- **Running `--remove` from a script without `--force`.** It waits for a y/n answer.
- **Using `allow.everyone.if.no.acl.found=true` to make errors go away.** Every topic without ACLs is then open to everyone.
- **Separating super users with commas.** The separator is `;`, because certificate names contain commas.
```

## Practice

```quiz
id: ac-default
question: The StandardAuthorizer is on, `allow.everyone.if.no.acl.found` is at its default, and the topic `metrics` has no ACLs. Who may read it?
options:
  - Everyone
  - Every authenticated user
  - text: Only super users
    correct: true
  - Nobody
explain: No matching ACL means deny, except for super users.
```

```quiz
id: ac-consumer
question: Which ACLs does a consumer in the group `g1` reading the topic `t1` need?
options:
  - WRITE on t1
  - READ on t1 only
  - text: READ (and DESCRIBE) on t1, and READ on the group g1
    correct: true
  - READ on the cluster
explain: '`--consumer --topic t1 --group g1` adds exactly these.'
```

```quiz
id: ac-deny
question: User:bob has ALLOW READ on `orders` and DENY READ on `orders`. What happens when bob reads?
options:
  - The ALLOW wins, as it was added first
  - text: The read is denied; DENY always wins
    correct: true
  - The newest ACL wins
  - The authorizer logs a conflict and allows it
explain: Deny rules are checked before allow rules.
```

```quiz
id: ac-prefix
question: Which ACL lets User:jane produce to `team-a.orders` and `team-a.refunds` and any future `team-a.` topic?
options:
  - text: "`--add --allow-principal User:jane --producer --topic team-a. --resource-pattern-type prefixed`"
    correct: true
  - "`--add --allow-principal User:jane --producer --topic 'team-a.*'`"
  - "`--add --allow-principal User:jane --producer --topic '*'`"
  - "`--add --allow-principal User:jane --producer --topic team-a`"
explain: "A literal `team-a.*` is a topic with an asterisk in its name; `*` alone is every topic."
```

```task
id: ac-invoices
title: Invoices for two services
goal: |
  The node runs the StandardAuthorizer, with alice and bob as SCRAM users on 9095 (their configs are in `~/lab/security`). On the topic `invoices`, let `User:alice` produce, and let `User:bob` consume in the group `accounts`. Bob must not be able to write to `invoices`.
setup: |
  @include shared/security.sh
  lab_node sasl acl
  lab_user alice
  lab_user bob
  kafka-acls.sh --bootstrap-server localhost:9092 --remove --force --topic invoices >/dev/null 2>&1 || true
  kafka-acls.sh --bootstrap-server localhost:9092 --remove --force --group accounts >/dev/null 2>&1 || true
  ctopic invoices
folder: /home/learner/lab/security
hints:
  - "`kafka-acls.sh --bootstrap-server localhost:9092 --add --allow-principal User:alice --producer --topic invoices`"
  - "`--consumer` needs `--group accounts` as well as `--topic invoices`."
checks:
  - name: alice may write to invoices
    run: kafka-acls.sh --bootstrap-server localhost:9092 --list --topic invoices 2>/dev/null | grep -o 'principal=User:alice, host=\*, operation=WRITE, permissionType=ALLOW'
    expect: "principal=User:alice, host=*, operation=WRITE, permissionType=ALLOW"
  - name: bob may read invoices
    run: kafka-acls.sh --bootstrap-server localhost:9092 --list --topic invoices 2>/dev/null | grep -o 'principal=User:bob, host=\*, operation=READ, permissionType=ALLOW'
    expect: "principal=User:bob, host=*, operation=READ, permissionType=ALLOW"
  - name: bob may read the group accounts
    run: kafka-acls.sh --bootstrap-server localhost:9092 --list --group accounts 2>/dev/null | grep -o 'principal=User:bob, host=\*, operation=READ, permissionType=ALLOW'
    expect: "principal=User:bob, host=*, operation=READ, permissionType=ALLOW"
  - name: bob has no WRITE or ALL on invoices
    run: kafka-acls.sh --bootstrap-server localhost:9092 --list --topic invoices 2>/dev/null | grep -c 'principal=User:bob, host=[^,]*, operation=\(WRITE\|ALL\), permissionType=ALLOW'
    expect: "0"
solution: |
  kafka-acls.sh --bootstrap-server localhost:9092 --add --allow-principal User:alice --producer --topic invoices
  kafka-acls.sh --bootstrap-server localhost:9092 --add --allow-principal User:bob --consumer --topic invoices --group accounts
```

```task
id: ac-shop
title: A prefix for the shop team
goal: |
  With one ACL rule set on a prefix (not one per topic), let `User:alice` produce to, and create, every topic whose name starts with `shop.`, including ones that do not exist yet.
setup: |
  @include shared/security.sh
  lab_node sasl acl
  lab_user alice
  kafka-acls.sh --bootstrap-server localhost:9092 --remove --force --topic shop. --resource-pattern-type prefixed >/dev/null 2>&1 || true
folder: /home/learner/lab/security
hints:
  - "`--resource-pattern-type prefixed --topic shop.` with `--producer`."
checks:
  - name: a prefixed pattern shop. exists
    run: kafka-acls.sh --bootstrap-server localhost:9092 --list --topic shop. --resource-pattern-type prefixed 2>/dev/null | grep -o 'name=shop\., patternType=PREFIXED'
    expect: "name=shop., patternType=PREFIXED"
  - name: alice may write and create under it
    run: kafka-acls.sh --bootstrap-server localhost:9092 --list --topic shop. --resource-pattern-type prefixed 2>/dev/null | grep -o 'principal=User:alice, host=\*, operation=\(WRITE\|CREATE\), permissionType=ALLOW' | sort
    expect: |
      principal=User:alice, host=*, operation=CREATE, permissionType=ALLOW
      principal=User:alice, host=*, operation=WRITE, permissionType=ALLOW
solution: |
  kafka-acls.sh --bootstrap-server localhost:9092 --add --allow-principal User:alice --producer --topic shop. --resource-pattern-type prefixed
```
