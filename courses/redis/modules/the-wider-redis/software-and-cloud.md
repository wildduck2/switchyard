---
id: software-and-cloud
title: Redis Software and Redis Cloud
summary: "Redis Ltd. sells Redis in two more forms: Redis Software, which you run on your own machines, and Redis Cloud, which it runs for you. Both run the same engine as this course, with a layer on top: clusters managed through an API and a web console, a proxy that hides sharding, replication across regions with conflict-free merging, and data tiered between memory and flash. See what each adds, and what changes for an application that moves to one."
minutes: 20
objectives:
  - Describe what Redis Software and Redis Cloud add to the open source server
  - Explain Active-Active databases, and the proxy and OSS cluster API connection modes
  - Name what to check before moving an application from open source Redis to a managed service
sources:
  - title: "Redis Software"
    url: https://redis.io/docs/latest/operate/rs/
  - title: "Redis Cloud"
    url: https://redis.io/docs/latest/operate/rc/
---

## The same engine, managed

Everything in this course runs on the open source server, on machines you run. **Redis Software**, formerly Redis Enterprise Software, is Redis Ltd.'s product for running Redis at scale on your own machines or Kubernetes, and **Redis Cloud** is the same as a managed service, on AWS, Google Cloud or Azure. Both run the Redis engine you know, with a management layer:

- **A cluster of nodes that hosts many databases.** You create a database through a web console or an API, with its memory limit, sharding, replication and persistence, and the cluster places its shards on nodes, moves them, and replaces failed ones.
- **A proxy.** By default, clients connect to one endpoint, and a proxy on each node routes each command to the right shard. To the client, a sharded database looks like a single server: no `MOVED`, no cluster client, and multi-key commands spanning shards are handled for it where possible. The **OSS cluster API** mode exposes the shards to cluster clients instead, as in the [[redirects-and-clients]] module, for lower latency.
- **Active-Active databases**: one database replicated across several regions, each accepting writes. Concurrent writes to the same key are merged with **conflict-free replicated data types**, CRDTs, rules that make every region reach the same value without coordination, such as adding concurrent increments to a counter.
- **Tiering**: keeping keys and hot values in memory and cold values on flash, to hold more data per machine.
- Role-based access built on ACLs, backups to object storage, metrics and alerts.

## What changes for an application

Most applications move without code changes, but check:

- **Commands.** A managed service may block some commands, such as `CONFIG`, `DEBUG`, `MODULE` or `KEYS`, or rename them, since the provider runs the server for you. Settings that `CONFIG SET` changed in this course become options in a console.
- **Connection mode.** Behind a proxy, use a plain client; with the OSS cluster API, a cluster client.
- **Active-Active semantics.** Writes in two regions merge rather than overwrite in order, so code that relies on "last write wins" between regions must be checked against the CRDT rules for each type.
- **Versions and licence.** The service's engine version decides which commands from this course exist.

Other providers offer managed Redis-compatible services, some running Redis under an agreement with Redis Ltd., such as Azure Managed Redis, others running Valkey since 2024. Each has its own list of supported commands and versions.

```quiz
id: sc-what
question: "What is the difference between Redis Software and Redis Cloud?"
options:
  - text: "Redis Software runs on your own machines; Redis Cloud is the same run as a managed service"
    correct: true
  - "Redis Cloud is the open source server"
  - "Redis Software has no clustering"
  - "They run different engines"
explain: "Both add a management layer on top of the Redis engine."
```

```quiz
id: sc-proxy
question: "What does the proxy of Redis Software and Redis Cloud change for a client?"
options:
  - text: "A sharded database looks like one server: no MOVED replies and no cluster client needed"
    correct: true
  - "Commands run faster than on any node"
  - "It encrypts data at rest"
  - "It adds new commands"
explain: "The OSS cluster API mode exposes the shards to cluster clients instead."
```

```quiz
id: sc-active-active
question: "In an Active-Active database, two regions increment the same counter at the same moment. What happens?"
options:
  - text: "Both increments count: CRDT rules merge concurrent writes the same way in every region"
    correct: true
  - "The later write wins"
  - "One region refuses the write"
  - "The key is deleted"
explain: "Each data type has its own merge rules."
```

```quiz
id: sc-move
question: "An application uses CONFIG SET and KEYS. What should you check before moving it to a managed service?"
options:
  - text: "Whether the service allows those commands: managed services often block or rename them"
    correct: true
  - "Nothing: every command works"
  - "Only the password"
  - "The RDB version only"
explain: "Settings become console options; KEYS is better replaced by SCAN anyway."
```
