---
id: licences-and-valkey
title: Licences and Valkey
summary: "Redis was BSD-licensed for fifteen years. In 2024, Redis 7.4 moved to two source-available licences, and the Linux Foundation forked Redis 7.2.4 as Valkey. In 2025, Redis 8 added the AGPLv3, an open source licence, as a third choice. Read the licence your own server ships with, and see what each choice means and how Valkey differs today."
minutes: 25
objectives:
  - Read the licence of an installed Redis from its package
  - Explain the 2024 change, the 2025 addition of AGPLv3, and what each licence asks of you
  - Describe Valkey, where it came from, and how it relates to Redis today
sources:
  - title: "Redis licenses"
    url: https://redis.io/legal/licenses/
  - title: "Redis open source community"
    url: https://redis.io/docs/latest/operate/oss_and_stack/
  - title: "Valkey"
    url: https://valkey.io/
---

## The licence on this machine

A Debian package carries the licence of what it installs, in `/usr/share/doc/<package>/copyright`. Read the server's:

```console runnable
$ redis-server --version
Redis server v=8.10.3 sha=00000000:1 malloc=jemalloc-5.3.0 bits=64 build=6d77dcbd14a06edb

$ dpkg -l redis-server | tail -1
hi  redis-server   6:8.10.3-1rl1~resolute1 arm64        Persistent key-value database with network interface

$ sed -n '8,14p' /usr/share/doc/redis-sentinel/copyright
License:
  Copyright (c) 2006-Present, Redis Ltd.
  All rights reserved.

  Licensed under your choice of (a) the Redis Source Available License 2.0
  (RSALv2); or (b) the Server Side Public License v1 (SSPLv1); or (c) the
  GNU Affero General Public License v3 (AGPLv3).

$ grep -c '^License: BSD' /usr/share/doc/redis-sentinel/copyright
11
```

Redis 8.10 is licensed under your choice of three licences: the Redis Source Available License 2.0 (RSALv2), the Server Side Public License v1 (SSPLv1), or the GNU Affero General Public License v3 (AGPLv3). The eleven `BSD` lines, and the `MIT` one, are for code from other projects bundled with Redis, which keeps its own licence.

## From BSD to three choices

- **2009 to 2024**: Redis, created by Salvatore Sanfilippo, was under the 3-clause **BSD** licence: use it, change it, sell services on it, with almost no conditions. Every version up to **7.2** stays under it.
- **March 2024**: from **Redis 7.4**, Redis Ltd. moved to a dual licence, **RSALv2 or SSPLv1**, neither approved by the Open Source Initiative. The stated reason was cloud providers selling Redis as a managed service while contributing little. Both licences let you run Redis for your own applications, but keep others from offering it as a service without a deal.
- **May 2025**: from **Redis 8.0**, the **AGPLv3**, an OSI-approved open source licence, was added as a third choice. Salvatore Sanfilippo had returned to the company at the end of 2024. Redis 8 also merged the modules of Redis Stack, the query engine, JSON, time series and the probabilistic types, into the server you've used all along, and added vector sets.

What each choice asks, in short. This is an overview, not legal advice:

- **AGPLv3**: you may use, change and redistribute Redis, but if you modify it and let users interact with it over a network, you must offer them your modified source. Using an unmodified Redis behind your application asks nothing.
- **RSALv2**: you may use and modify Redis, but not offer it to others as a managed database service, nor remove its licence notices.
- **SSPLv1**: like the AGPL, but offering Redis as a service requires releasing the source of the whole service stack around it, which in practice rules it out.

For most teams that run Redis behind their own applications, any of the three works.

## Valkey

A week after the 2024 change, the **Linux Foundation** forked the last BSD release, **Redis 7.2.4**, as **Valkey**, with maintainers who had worked on Redis and backing from cloud providers. Valkey keeps the BSD licence, and is the engine behind several managed services that used to run Redis.

The two have diverged since:

- Valkey keeps compatibility with Redis 7.2's commands and protocol, so clients and most applications work with both. `redis-cli` talks to Valkey, and Valkey ships its own `valkey-cli`.
- Each has added features of its own since the fork, Valkey through its 8 and 9 releases, with 9.1 in 2026, Redis through 7.4 and 8. Commands added after 7.2 on one side may not exist on the other, and their modules differ: Redis 8 builds in the query engine, JSON, time series, probabilistic types and vector sets.
- Data files are not always interchangeable across the newer versions: check the migration notes before moving an RDB from one to the other.

Everything in this course before the features marked as newer than 7.2 works on both. Features this course marks as from Redis 7.4 or 8 are Redis's own, and may be missing, or different, in Valkey.

```quiz
id: lv-current
question: "Under which licences is Redis 8 available?"
options:
  - "BSD only"
  - text: "Your choice of RSALv2, SSPLv1 or AGPLv3"
    correct: true
  - "SSPLv1 only"
  - "Apache 2.0"
explain: "AGPLv3 was added with Redis 8.0; 7.4 offered only RSALv2 or SSPLv1."
```

```quiz
id: lv-bsd
question: "Which Redis versions are under the BSD licence?"
options:
  - text: "Every version up to 7.2"
    correct: true
  - "Every version"
  - "Only 8.0 and later"
  - "None"
explain: "The change took effect with 7.4."
```

```quiz
id: lv-why
question: "What reason did Redis Ltd. give for the 2024 change?"
options:
  - text: "Cloud providers sold Redis as a managed service while contributing little"
    correct: true
  - "Security"
  - "Patent claims"
  - "To merge Redis Stack"
explain: "RSALv2 and SSPLv1 both restrict offering Redis as a service."
```

```quiz
id: lv-agpl
question: "You use an unmodified Redis 8 behind your web application, under the AGPLv3. What must you publish?"
options:
  - text: "Nothing: the AGPL's source requirement applies to modified versions offered over a network"
    correct: true
  - "Your application's source"
  - "Your Redis data"
  - "Your configuration"
explain: "Modifying Redis and offering it over a network would require offering your changes."
```

```quiz
id: lv-valkey
question: "What is Valkey?"
options:
  - text: "A BSD-licensed fork of Redis 7.2.4, run under the Linux Foundation"
    correct: true
  - "A Redis client"
  - "A Redis module"
  - "Redis Cloud's new name"
explain: "It keeps Redis 7.2's commands and protocol, and has diverged since."
```

```quiz
id: lv-compat
question: "Which of this course's features may be missing or different on Valkey?"
options:
  - text: "Those marked as from Redis 7.4 or 8, such as the built-in query engine, JSON and vector sets"
    correct: true
  - "Strings and lists"
  - "Replication"
  - "Pub/sub"
explain: "Features up to 7.2 are shared; each project has added its own since."
```

```task
id: lv-read
title: Read the licence
goal: |
  Write into `~/licence.txt` the line of `/usr/share/doc/redis-sentinel/copyright` that names the GNU Affero General Public License, exactly as it appears.
setup: |
  rm -f /home/learner/licence.txt
hints:
  - "`grep 'Affero' /usr/share/doc/redis-sentinel/copyright`."
checks:
  - name: the file holds the line
    run: '[ "$(cat ~/licence.txt)" = "$(grep Affero /usr/share/doc/redis-sentinel/copyright)" ] && grep -c Affero ~/licence.txt'
    expect: "1"
solution: |
  grep Affero /usr/share/doc/redis-sentinel/copyright > ~/licence.txt
```
