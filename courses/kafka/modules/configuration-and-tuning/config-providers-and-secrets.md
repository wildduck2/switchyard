---
id: config-providers-and-secrets
title: Config providers and secrets
summary: "A Kafka config can hold a reference instead of a value: ${file:path:key}, ${dir:path:file} or ${env:NAME}, resolved by a config provider when the client, broker or Connect worker reads its settings. Use the three providers Kafka ships to keep a value out of a properties file, restrict what each may read, and know where providers are used in practice: broker passwords, client credentials and connector secrets that the Connect REST API would otherwise show."
minutes: 30
objectives:
  - Declare a config provider with `config.providers`, `config.providers.<alias>.class` and `config.providers.<alias>.param.*`
  - Reference values with the `${alias:path:key}` syntax of FileConfigProvider and DirectoryConfigProvider and the `${alias:NAME}` syntax of EnvVarConfigProvider
  - Restrict providers with `allowed.paths` and `allowlist.pattern`, and say what happens to a reference outside them
  - Say where providers are resolved (clients, brokers, Connect workers) and what the `org.apache.kafka.automatic.config.providers` system property controls
sources:
  - title: "Configuration providers"
    url: https://kafka.apache.org/44/configuration/configuration-providers/
  - title: "System properties: org.apache.kafka.automatic.config.providers"
    url: https://kafka.apache.org/44/configuration/system-properties/
  - title: "Broker configs: config.providers"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "FileConfigProvider.java, 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/config/provider/FileConfigProvider.java
resources:
  - title: "KIP-297: Externalizing secrets for Connect configurations"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-297%3A+Externalizing+Secrets+for+Connect+Configurations
    kind: spec
    note: Where config providers came from, and why Connect needed them first.
  - title: "KIP-421: Automatically resolve external configurations"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-421%3A+Automatically+resolve+external+configurations.
    kind: spec
    note: The change that made every Kafka config, not just Connect's, resolve provider references.
---

## Values that should not be in the file

A client that logs in to a secured cluster ([[security]]) needs a password in its properties. A connector that reads a database ([[change-data-capture]]) needs the database's. A broker with TLS needs its keystore password. Written as plain values, they end up in files that are copied, committed, attached to tickets and, for connectors, returned by the Connect REST API to anyone who can call it.

A **config provider** lets a setting hold a reference instead: `${provider:path:key}`. When the client, broker or worker builds its configuration, it asks the named provider for the value and uses the answer; the file holds only the reference. The configuration providers page puts the purpose plainly: "load configuration data from external sources. This might include sensitive information, such as passwords, API keys, or other credentials" ([configuration providers](https://kafka.apache.org/44/configuration/configuration-providers/)).

A provider is declared in the same configuration that uses it:

```properties
config.providers=file
config.providers.file.class=org.apache.kafka.common.config.provider.FileConfigProvider
config.providers.file.param.allowed.paths=/etc/kafka/secrets
```

- **`config.providers`** is a comma-separated list of aliases, names you choose. The alias is the first part of every reference.
- **`config.providers.<alias>.class`** is the class that implements the `ConfigProvider` interface. Kafka ships three; anything else (a vault, a cloud secrets manager) is a jar on the classpath.
- **`config.providers.<alias>.param.<name>`** passes a parameter to that provider.

The three that ship with Kafka:

| Class (in `org.apache.kafka.common.config.provider`) | Reference | Reads | Restricted by |
| --- | --- | --- | --- |
| `FileConfigProvider` | `${alias:/path/to/file.properties:key}` | one key of a properties file | `allowed.paths` |
| `DirectoryConfigProvider` | `${alias:/path/to/dir:filename}` | a whole file in a directory, the file's content is the value | `allowed.paths` |
| `EnvVarConfigProvider` | `${alias:NAME}` | an environment variable of the process | `allowlist.pattern`, a regular expression on names |

The directory form fits secrets mounted the Kubernetes way, one file per key; the environment form fits containers that receive secrets as variables.

## A file provider in a client

The lab has no secret to protect until [[security]], so make the mechanism visible with a setting you can see from outside: the consumer's `group.id`. Keep it in a separate file, readable only by you:

```sh runnable
mkdir -p ~/lab/secrets
printf 'group=billing-reader\n' > ~/lab/secrets/app.properties
chmod 600 ~/lab/secrets/app.properties
cat > ~/lab/client.properties <<'EOF'
config.providers=file
config.providers.file.class=org.apache.kafka.common.config.provider.FileConfigProvider
config.providers.file.param.allowed.paths=/home/learner/lab/secrets
group.id=${file:/home/learner/lab/secrets/app.properties:group}
auto.offset.reset=earliest
EOF
```

- **`printf ... > app.properties`** writes the "secret" as an ordinary properties line, `group=billing-reader`. `chmod 600` makes it readable by its owner only; the client runs as you, so it can still read it.
- **`<<'EOF'`** with the quotes keeps the shell from touching `${...}`: the reference goes into the file as written.
- **`allowed.paths=/home/learner/lab/secrets`** lets this provider read files under that directory and nothing else.
- **`group.id=${file:...:group}`**: the provider alias, the file, and the key in it.

Now give the consumer the file with `--command-config`, and see which group it joined:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic invoices
Created topic invoices.

$ printf 'inv-1\ninv-2\ninv-3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic invoices

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic invoices --command-config ~/lab/client.properties --max-messages 3 --timeout-ms 20000
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
inv-1
inv-2
inv-3
Processed a total of 3 messages

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list
billing-reader

$ grep -c billing-reader ~/lab/client.properties
0
```

- **The first line** is the console consumer's notice, printed on every start: it uses the classic group protocol unless told otherwise, and [[rebalancing]] covers the new one. It has nothing to do with the provider.
- **`--max-messages 3 --timeout-ms 20000`** stops after three records, or after 20 seconds without one, whichever comes first.
- **`billing-reader`** is the resolved value: the consumer joined that group and committed its offsets under it when it closed. The properties file never contained the name, as `grep -c` shows.

Nothing in the console consumer knows about providers. The resolving happens in the consumer's configuration class, which every Kafka client, broker and worker shares: when the settings contain `config.providers`, references are replaced before any setting is read.

## An environment provider

`EnvVarConfigProvider` reads the process's environment. Put the variable in front of the one command that needs it, rather than exporting it into your shell:

```sh runnable
cat > ~/lab/env-client.properties <<'EOF'
config.providers=env
config.providers.env.class=org.apache.kafka.common.config.provider.EnvVarConfigProvider
config.providers.env.param.allowlist.pattern=^APP_.*
group.id=${env:APP_GROUP}
auto.offset.reset=earliest
EOF
```

```console runnable
$ APP_GROUP=audit-reader kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic invoices --command-config ~/lab/env-client.properties --max-messages 3 --timeout-ms 20000 2>/dev/null
inv-1
inv-2
inv-3

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list | sort
audit-reader
billing-reader
```

- **`APP_GROUP=audit-reader kafka-console-consumer.sh ...`** sets the variable for that command only. The start script passes the environment on to the Java process.
- **`allowlist.pattern=^APP_.*`** lets the provider read only variables whose names start with `APP_`. A reference to `${env:HOME}` would not be resolved, as the next section explains.
- **`2>/dev/null`** hides the notice and the "Processed" line, which go to stderr.

## What a provider refuses

A reference outside `allowed.paths` is not an error that stops the client. The 4.4 `FileConfigProvider` logs a warning, "The path {} is not allowed to be accessed", and returns no data; the reference is then left in the value as written, so the setting holds the literal text `${file:...}`. A missing key behaves the same. A file that cannot be read, a misspelt file name for instance, is different: the provider throws a `ConfigException`, "Could not read properties from file", and the client does not start. In the other two cases the client starts with a wrong value rather than failing, so the mistake shows up later, as a login failure or, here, a group with a strange name. When a provider-backed client misbehaves, look for that warning in its log first.

`allowed.paths` is worth setting even when you trust the file. Without it, a provider can read any file the process can, and anyone who can put a config in front of the process, a connector config sent to the Connect REST API for instance, can make it read `/etc/passwd` into a setting. That was CVE-2024-31141. Since 3.8, the JVM system property `org.apache.kafka.automatic.config.providers` decides which provider classes a client may load from its own settings: by default "all built-in ConfigProviders are enabled", and `-Dorg.apache.kafka.automatic.config.providers=none` turns them all off ([system properties](https://kafka.apache.org/44/configuration/system-properties/)). Set it, through `KAFKA_OPTS`, for any process that accepts configuration from people you do not fully trust.

## On the broker and in Connect

The same lines work in `server.properties`. A broker's TLS keystore password, for example:

```properties
config.providers=file
config.providers.file.class=org.apache.kafka.common.config.provider.FileConfigProvider
config.providers.file.param.allowed.paths=/etc/kafka/secrets
ssl.keystore.password=${file:/etc/kafka/secrets/tls.properties:keystore.password}
```

`server.properties` can then be kept in version control, and `/etc/kafka/secrets` managed by whatever manages secrets. `kafka-configs.sh` never prints a password-type value anyway: it shows `sensitive=true` and the value as `null`.

Kafka Connect is where providers matter most, and where they started (KIP-297). The worker's configuration declares the providers; each connector's configuration uses references:

```properties
database.user=${file:/etc/kafka-connect/secrets/db.properties:user}
database.password=${file:/etc/kafka-connect/secrets/db.properties:password}
```

The Connect REST API returns connector configurations as they were submitted, so `GET /connectors/<name>/config` shows the reference, not the password, while the task that runs gets the real value ([[kafka-connect]]). That is the reason to use a provider for every connector secret, even on a cluster where the files are safe.

```mistakes
- **Writing the reference with double quotes in a heredoc or `echo`.** The shell replaces `${...}` with an empty string before Kafka sees it; quote with `'...'` or `<<'EOF'`.
- **Forgetting `config.providers` in the same configuration.** Without it, `${file:...}` is just text, and the setting holds it literally.
- **Expecting a refused path or a missing key to stop the client.** It starts with the unresolved text; check its log for the provider's warning.
- **Leaving `allowed.paths` unset.** The provider can then read any file the process can.
- **Ending a DirectoryConfigProvider file with a newline you did not mean.** The whole file content is the value.
- **Exporting secrets into a shell to use EnvVarConfigProvider.** Prefix the one command that needs it, or let the container runtime set it.
```

## Practice

```quiz
id: cp-syntax
question: "A client's properties declare `config.providers=vault` and use `sasl.jaas.config=${vault:kafka/app:jaas}`. What is `vault`?"
options:
  - A Kafka built-in keyword
  - text: The alias that the configuration gave to a provider class with config.providers.vault.class
    correct: true
  - The name of a topic holding secrets
  - An environment variable
explain: Aliases are chosen in config.providers; the class behind each one is set separately.
```

```quiz
id: cp-which
question: Secrets are mounted into a container as a directory with one file per secret, each file holding only the value. Which built-in provider fits?
options:
  - FileConfigProvider
  - text: DirectoryConfigProvider
    correct: true
  - EnvVarConfigProvider
  - None; a custom provider is needed
explain: DirectoryConfigProvider takes `${alias:/dir:filename}` and returns the file's whole content.
```

```quiz
id: cp-outside
question: "A FileConfigProvider has `allowed.paths=/etc/kafka/secrets`, and a setting references `${file:/home/app/creds.properties:password}`. What happens?"
options:
  - The client fails to start with a ConfigException
  - The provider reads the file anyway, since the process can
  - text: The provider logs a warning and returns nothing, and the setting keeps the reference as literal text
    correct: true
  - The setting becomes an empty string
explain: The path is refused quietly. The client starts with a wrong value, which is why its log is the first place to look.
```

```quiz
id: cp-connect
question: Why use a config provider for a connector's database password even when the worker's disk is well protected?
options:
  - Connectors cannot read plain passwords
  - text: The Connect REST API returns connector configurations as submitted, so without a provider anyone who can call it sees the password
    correct: true
  - Providers encrypt the password in the metadata log
  - It makes the connector faster
explain: With a reference, the API shows `${file:...}` while the running task receives the value.
```

```task
id: cp-directory
title: A group name from a mounted secret
goal: |
  Make a consumer join the group `reports-reader` without that name appearing in its properties file:

  - Put the value `reports-reader` (no newline) in the file `~/lab/secrets/reports/group`.
  - Write `~/lab/reports.properties` that declares a `DirectoryConfigProvider` and sets `group.id` from that file with a `${...}` reference, and `auto.offset.reset=earliest`.
  - Read the two records of the topic `sales` with the console consumer and that file.
setup: |
  mkdir -p /home/learner/lab
  rm -rf /home/learner/lab/secrets/reports /home/learner/lab/reports.properties
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group reports-reader >/dev/null 2>&1 || true
  t=sales
  opts="--partitions 1"
  @include shared/fresh-topic.sh
  printf 'sale-1\nsale-2\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic sales 2>/dev/null
hints:
  - "`printf 'reports-reader' > ~/lab/secrets/reports/group` writes the value without a newline."
  - "The class is `org.apache.kafka.common.config.provider.DirectoryConfigProvider`, and the reference is `${dir:/home/learner/lab/secrets/reports:group}` when the alias is `dir`."
  - "Write the properties file with `printf '%s\\n' 'line one' 'line two' > file`: single quotes keep `${...}` as it is."
  - "`kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sales --command-config ~/lab/reports.properties --max-messages 2 --timeout-ms 20000`"
checks:
  - name: the secret file holds the group name
    run: cat /home/learner/lab/secrets/reports/group
    expect: reports-reader
  - name: reports.properties declares a DirectoryConfigProvider
    run: grep -E '^config\.providers\.[A-Za-z0-9_-]+\.class=org\.apache\.kafka\.common\.config\.provider\.DirectoryConfigProvider$' /home/learner/lab/reports.properties | wc -l | tr -d ' '
    expect: "1"
  - name: group.id is a reference, and the name itself is not in the file
    run: "grep -E '^group\\.id=\\$\\{[A-Za-z0-9_-]+:/home/learner/lab/secrets/reports/?:group\\}$' /home/learner/lab/reports.properties >/dev/null && ! grep -q reports-reader /home/learner/lab/reports.properties && echo ok"
    expect: ok
  - name: the group reports-reader exists
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -x reports-reader
    expect: reports-reader
    within: 30
solution: |
  mkdir -p ~/lab/secrets/reports
  printf 'reports-reader' > ~/lab/secrets/reports/group
  printf '%s\n' 'config.providers=dir' 'config.providers.dir.class=org.apache.kafka.common.config.provider.DirectoryConfigProvider' 'group.id=${dir:/home/learner/lab/secrets/reports:group}' 'auto.offset.reset=earliest' > ~/lab/reports.properties
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sales --command-config ~/lab/reports.properties --max-messages 2 --timeout-ms 20000
```
