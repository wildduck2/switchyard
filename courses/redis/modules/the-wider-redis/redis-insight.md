---
id: redis-insight
title: Redis Insight and Redis for VS Code
summary: "Redis Insight is Redis Ltd.'s free desktop application for working with Redis through a window instead of a terminal: browse and edit keys, run commands with help and autocomplete, analyze memory, read the slow log, watch commands live, and build search queries. Redis for VS Code brings a lighter version into the editor. See what each tool does, and which redis-cli command from this course each feature stands for."
minutes: 20
objectives:
  - Describe what Redis Insight offers, and the commands behind each of its tools
  - Connect Redis Insight to a server safely, with a user that may run what it needs
  - Describe Redis for VS Code
sources:
  - title: "Redis Insight"
    url: https://redis.io/docs/latest/develop/tools/insight/
  - title: "Install Redis Insight"
    url: https://redis.io/docs/latest/operate/redisinsight/
  - title: "Redis for VS Code"
    url: https://redis.io/docs/latest/develop/tools/redis-for-vscode/
---

## A window onto Redis

This course works in a terminal, so you see every command. **Redis Insight** does the same work through a graphical application, for Windows, macOS and Linux, or as a Docker image served in a browser. It's free to use, and its source is on GitHub under the SSPL. It's not installed in this lab, which has no graphical desktop; here is what it does, and the commands you already know behind each part.

- **Databases.** Connect to any Redis by address, port, user and password, TLS included: a single server, a Sentinel group, or a cluster. It also finds local servers, and databases in Redis Software and Redis Cloud.
- **Browser.** Lists keys, grouped by prefix as a tree, with their type, TTL and size, and lets you view and edit every type, JSON included, formatted as text, JSON, hexadecimal and more. Behind it: `SCAN`, `TYPE`, `TTL`, `MEMORY USAGE`, and each type's commands. **Bulk actions** delete every key matching a filter.
- **CLI and Workbench.** A built-in command line with help for every command, and the Workbench, an editor with autocomplete, including the fields of your search indexes, and results drawn as tables or charts.
- **Search.** A workspace for the query engine: browse indexes, create them from data, build queries, and run `FT.PROFILE` and `FT.EXPLAIN` on them, as the search modules of this course did by hand.
- **Analysis tools.** **Database analysis** scans up to 10000 keys and reports memory by type and prefix, the biggest keys and those without a TTL, like `redis-cli --memkeys`. **Slow Log** shows `SLOWLOG GET`, and sets its threshold. **Profiler** streams commands live, which is `MONITOR`, with its cost, as the [[observability]] module warned.
- **Streams.** Browse a stream's entries, its consumer groups and pending messages, and acknowledge or claim them: `XRANGE`, `XINFO`, `XPENDING`, `XACK` and `XCLAIM`.
- **Redis Copilot**, an AI assistant that answers questions about Redis and builds queries from plain language, after signing in.

## Connecting safely

Redis Insight is a client like any other: everything the [[security-and-acls]] module said applies. Give it its own ACL user, with a password, over TLS when it crosses a network. The docs note that the user must be able to run `INFO`. A read-only user, such as `+@read` with a few admin commands, keeps a mistaken click in the Browser from deleting data, and running the Profiler or a database analysis on a busy production server costs it as `MONITOR` and `SCAN` would.

## Redis for VS Code

**Redis for VS Code** is an extension for the Visual Studio Code editor, published by Redis. After connecting to a database, it lists keys, lets you view, add, change and delete them, for strings, hashes, lists, sets, sorted sets and JSON, and opens a command line in the editor. It suits developers who want to look at their data next to their code, without the full application.

```quiz
id: ri-what
question: "What is Redis Insight?"
options:
  - text: "A free graphical application to browse data, run commands and analyze a Redis server"
    correct: true
  - "A Redis module"
  - "A managed service"
  - "A benchmarking tool"
explain: "It runs on Windows, macOS and Linux, or in Docker."
```

```quiz
id: ri-profiler
question: "Which command does Redis Insight's Profiler stand for, and what does that mean on a busy server?"
options:
  - text: "MONITOR: every command streamed live, which costs the server throughput"
    correct: true
  - "SLOWLOG GET: free"
  - "INFO: free"
  - "SCAN: blocking"
explain: "Use it for short sessions, as with MONITOR."
```

```quiz
id: ri-analysis
question: "What does Redis Insight's database analysis do on a server with a million keys?"
options:
  - text: "Scans up to 10000 keys and extrapolates its report on memory by type and prefix"
    correct: true
  - "Reads every key with KEYS"
  - "Runs MEMORY DOCTOR only"
  - "Nothing until the server is idle"
explain: "Like redis-cli --memkeys, it adds load while it scans."
```

```quiz
id: ri-user
question: "How should Redis Insight connect to a production server?"
options:
  - text: "With its own ACL user and password, over TLS across networks, read-only where it can be"
    correct: true
  - "As the default user with no password"
  - "Only through SSH"
  - "With rename-command"
explain: "Its user must be able to run INFO."
```

```quiz
id: ri-vscode
question: "What does Redis for VS Code offer?"
options:
  - text: "Viewing and editing keys and a command line, inside the VS Code editor"
    correct: true
  - "A Redis server for VS Code"
  - "A debugger for Lua scripts"
  - "Database analysis and the profiler"
explain: "It's a lighter tool than Redis Insight, next to your code."
```
