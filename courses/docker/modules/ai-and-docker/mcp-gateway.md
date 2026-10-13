---
id: mcp-gateway
title: The MCP Gateway
summary: "The gateway sits between MCP clients and the servers it runs as containers. Run it from a catalog file with chosen servers and tools, pass secrets and configuration, serve it over HTTP with a token and hold a session with curl, block secrets, network access and dangerous calls with interceptors, and run it in Compose next to the services that use it."
minutes: 36
objectives:
  - Explain what the gateway does for each tools/list and tools/call, and install it without Docker Desktop
  - Run the gateway from a catalog file with --servers and --tools, give servers secrets and configuration, and read every flag of the docker run it makes
  - Serve the gateway over streaming HTTP with a token and hold an MCP session with curl
  - Guard calls with secret blocking, --block-network with allowHosts, and before and after interceptors
  - Run the gateway in Compose with a Compose secret and reach it from another service
sources:
  - title: MCP Gateway
    url: https://docs.docker.com/ai/mcp-catalog-and-toolkit/mcp-gateway/
  - title: Dynamic MCP
    url: https://docs.docker.com/ai/mcp-catalog-and-toolkit/dynamic-mcp/
  - title: E2B sandboxes
    url: https://docs.docker.com/ai/mcp-catalog-and-toolkit/e2b-sandboxes/
  - title: "Lab: Docker MCP Gateway"
    url: https://docs.docker.com/guides/lab-mcp-gateway/
resources:
  - title: "docker mcp gateway run reference"
    url: https://github.com/docker/mcp-gateway/blob/main/docs/generator/reference/mcp_gateway_run.md
    kind: reference
    note: "Every flag with its type and default; the table this lesson's flags come from."
  - title: "Docker MCP Gateway security model"
    url: https://github.com/docker/mcp-gateway/blob/main/docs/security.md
    kind: docs
    note: "The boundaries the gateway enforces and what it trusts: tokens, origins, catalog paths, bind mounts, egress, secrets and logs."
  - title: "MCP server entry specification"
    url: https://github.com/docker/mcp-gateway/blob/main/docs/server-entry-spec.md
    kind: spec
    note: "Every field of a server entry: image, secrets, env, config, disableNetwork, allowHosts, longLived, volumes."
  - title: "Troubleshooting the MCP Gateway"
    url: https://github.com/docker/mcp-gateway/blob/main/docs/troubleshooting.md
    kind: guide
    note: "--verbose --dry-run, tools ls --verbose, and the JSON Schema dialect some clients reject."
  - title: "MCP transports"
    url: https://modelcontextprotocol.io/specification/2025-06-18/basic/transports
    kind: spec
    note: "stdio and Streamable HTTP, the Mcp-Session-Id header and the Origin rule the gateway follows."
  - title: "E2B MCP documentation"
    url: https://e2b.dev/docs/mcp
    kind: docs
    note: "Cloud sandboxes that start a gateway with Docker MCP Catalog servers."
---

## What the gateway does

The last lesson ran the gateway without looking at it: `docker mcp tools call` started one, and a client's `.mcp.json` said `docker mcp gateway run --profile …`. This lesson opens it up.

The docs call it "Docker's open source solution for orchestrating Model Context Protocol (MCP) servers. It acts as a centralized proxy between clients and servers, managing configuration, credentials, and access control" (from the docs). A client connects to one gateway, not to each server. For every request, the docs describe the same steps:

> The Gateway identifies which server handles that tool and, if the server isn't already running, starts it as a Docker container. The Gateway then injects any required credentials, applies security restrictions, and forwards the request to the server. (from the docs)

```diagram mcp-gateway
```

Two requests do almost everything:

- **`tools/list`.** The gateway asks each enabled server for its tools and answers with one combined list. That is why `docker mcp tools ls` in the last lesson showed `time`'s tools and `shout`'s tools together.
- **`tools/call`.** The gateway finds the server that owns the tool, starts its container, passes the call on, and passes the result back.

With Docker Desktop and the MCP Toolkit enabled, "the Gateway runs automatically in the background" (from the docs). You run it by hand to see what it does, to serve it over HTTP, or where there is no Desktop at all, which is where this sandbox is.

The docs also carry a note: "MCP Gateway as part of Docker AI Governance is an invite-only feature" (from the docs). That is the managed, organization-wide product. The open source gateway this lesson runs is the `docker mcp` plugin and the `docker/mcp-gateway` image.

### Installing it without Docker Desktop

On Docker Engine without Desktop, the docs give three steps (from the docs):

1. Download the binary from the `docker/mcp-gateway` releases page.
2. Put it where the CLI looks for plugins:

   | OS | Binary destination |
   | --- | --- |
   | Linux | `~/.docker/cli-plugins/docker-mcp` |
   | macOS | `~/.docker/cli-plugins/docker-mcp` |
   | Windows | `%USERPROFILE%\.docker\cli-plugins` |

3. Make it executable: `chmod +x ~/.docker/cli-plugins/docker-mcp`.

The file must be named `docker-mcp`: the CLI turns `docker mcp` into a run of `docker-mcp`. The sandbox installs it for every user in `/usr/local/libexec/docker/cli-plugins`, the system-wide plugin folder, next to `docker-buildx` and `docker-compose`.

## A gateway from one catalog file

A profile is one way to tell the gateway which servers to run. The other is a catalog file plus `--servers`. This is how the `docker/mcp-gateway` image is usually run, and it shows every piece on its own.

The catalog file for this lesson has one server, `shout`, the server from the last lesson:

```console runnable
$ cat ~/.docker/mcp/catalogs/lab.yaml
registry:
  shout:
    title: Shout
    description: Returns text in upper case
    type: server
    image: lab/shout-mcp:2
    disableNetwork: true
    secrets:
      - name: shout.token
        env: SHOUT_TOKEN
    env:
      - name: SHOUT_PREFIX
        value: "{{shout.prefix}}"
    config:
      - name: shout
        description: Settings for the shout server
        type: object
        properties:
          prefix:
            type: string
            description: Text put before every answer
```

- **`registry:`** holds the servers, keyed by name. This is the "legacy catalog" layout; the server entry spec notes that `docker-mcp.yaml` and the online catalog "use a similar schema for servers under the `registry` property" (from the docs).
- **`image`** is what the gateway runs.
- **`disableNetwork: true`** asks for no network at all.
- **`secrets`** declares one secret. `name` is where the gateway looks it up; `env` is the variable the server gets it in. The spec: the name "Must be prefixed by unique name of the server (e.g., `brave.api_key`)" (from the docs), hence `shout.token`.
- **`env`** sets variables. `{{shout.prefix}}` is filled from the server's configuration.
- **`config`** is a JSON Schema for that configuration. It documents the settings; the values live elsewhere, as shown below.

Catalog paths "must resolve under `~/.docker/mcp/catalogs/`" (from the docs), so `--catalog lab.yaml` means `~/.docker/mcp/catalogs/lab.yaml`. `--dry-run` starts everything but does not listen for clients, which makes it the first command to run on any new setup:

```console runnable
$ docker mcp gateway run --catalog lab.yaml --servers shout --dry-run
- Reading configuration...
  - Reading catalog from [lab.yaml]
  - Reading config from config.yaml
  - Reading tools from tools.yaml
Warning: Failed to fetch secrets from secrets engine: secrets engine is not available: unavailable: dial unix /home/learner/.cache/docker-secrets-engine/engine.sock: connect: no such file or directory
- Configuration read in 671.25µs
- Using images:
  - lab/shout-mcp:2
> Images pulled in 34.888542ms
- Those servers are enabled: shout
- Listing MCP tools...
  - Running lab/shout-mcp:2 with [run --rm -i --init --security-opt no-new-privileges --cpus 1 --memory 2Gb --pull never -l docker-mcp=true -l docker-mcp-tool-type=mcp -l docker-mcp-name=shout -l docker-mcp-transport=stdio --network none -e SHOUT_TOKEN]
> 2 tools listed in 377.158875ms
- Starting OAuth provider loops...
! invalid config: empty credsStore
! No credential helper found
! Install a credential helper from: https://github.com/docker/docker-credential-helpers
! Then configure Docker to use it (see repo for platform-specific instructions)
- Using credential helper: docker-credential-notfound
- Watching for configuration updates...
> Initialized in 429.79125ms
Dry run mode enabled, not starting the server.
> Stop watching for updates
```

(Lines starting with `  >` are filtered out of this and the next outputs; they are the timing lines of each step.) Line by line:

- **Reading configuration.** The catalog comes from `--catalog`. `config.yaml` holds server settings and `tools.yaml` holds tool allowlists; both are relative to `~/.docker/mcp/`, and both can be changed with `--config` and `--tools-config` or extended with `--additional-config` and `--additional-tools-config`.
- **The Warning.** `--secrets` defaults to `docker-desktop`, Desktop's secret store. It is reached through a socket that exists only with Desktop, so here the gateway warns and carries on.
- **Using images / Images pulled.** The gateway makes sure every image is present before it starts anything. A local image such as `lab/shout-mcp:2` needs no pull, hence 35 ms.
- **Those servers are enabled: shout.** What `--servers` chose.
- **Listing MCP tools.** To answer `tools/list`, the gateway runs each server once and asks it. The `Running … with [run …]` line is the full `docker run` it uses.
- **`! …` and the credential helper.** The OAuth loops look for a credential helper to keep OAuth tokens in. The node's `~/.docker/config.json` names none, so it falls back to `docker-credential-notfound`. This matters only for servers that sign in with OAuth. Later outputs leave these lines out.
- **Watching for configuration updates.** `--watch` is on by default; the gateway reloads when its files change.

### Every flag of the server's `docker run`

That `Running` line is the security of the whole system, so read all of it:

| Flag | What it does |
| --- | --- |
| `run --rm` | The container is deleted when the server exits. |
| `-i` | Standard input stays open. The server speaks MCP over stdio, so this is the connection. |
| `--init` | A small init process is PID 1, forwards signals and reaps zombies. |
| `--security-opt no-new-privileges` | No process in the container can gain privileges, for example through a setuid binary. |
| `--cpus 1` | One CPU, from the gateway's `--cpus` (default `1`). |
| `--memory 2Gb` | 2 GB of memory, from `--memory` (default `2Gb`). |
| `--pull never` | The image was checked already; the run must not pull. |
| `-l docker-mcp=true` and three more labels | Mark the container as the gateway's: its role (`tool-type=mcp`), its server name, its transport. `docker ps --filter label=docker-mcp=true` finds them. |
| `--network none` | From `disableNetwork: true`: only a loopback interface. |
| `-e SHOUT_TOKEN` | The declared secret. A bare `-e NAME` takes the value from the environment of the `docker` process the gateway starts, so the value never appears on a command line. |

Missing from the line is just as telling: no `-v` (nothing of the host is mounted), no `-p` (nothing is published), no `--privileged`, and none of your own environment. The security model says it plainly: "MCP server containers do not receive the user's host environment by default" (from the docs).

### A secret that was not found

`docker mcp tools call` starts a gateway with any flags given to `--gateway-arg`. `whoami` reports what the server received:

```console runnable
$ docker mcp tools call whoami --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout
Tool call took: 444.37075ms
{"prefix": "", "token_length": 27, "user": 65534, "interfaces": ["lo"]}
```

- **`interfaces: ["lo"]`**: `--network none` at work.
- **`user: 65534`**: `nobody`, from the image's `USER`.
- **`token_length: 27`**, although no secret was given anywhere. Twenty-seven is the length of `se://docker/mcp/shout.token`: when no provider has the secret, the server receives the reference itself. A server that checks only "is `SHOUT_TOKEN` set?" would think it has a token. `--verbose` shows the reference, as the next section does.

### Secrets from a file

`--secrets` takes, in the flag reference's words, "Colon separated paths to search for secrets. Can be `docker-desktop` or a path to a .env file" (from the docs). A `.env` file has one `name=value` per line, with the secret's catalog name:

```console runnable
$ cat /home/learner/lab/gw/shout.env
shout.token=s3cr3t-lab-token
$ docker mcp gateway run --catalog lab.yaml --servers shout --secrets /home/learner/lab/gw/shout.env --dry-run --verbose 2>&1 | grep -E 'SHOUT|Running'
    - SHOUT_TOKEN: s3cr****
  - Running lab/shout-mcp:2 with [run … --network none -e SHOUT_TOKEN]
$ docker mcp tools call whoami --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--secrets=/home/learner/lab/gw/shout.env
…
{"prefix": "", "token_length": 16, "user": 65534, "interfaces": ["lo"]}
```

(The `Running` line is shortened with `…`: the same flags as above.) `--verbose` prints each secret masked after four characters, and `s3cr3t-lab-token` is 16 characters.

The docs show a fallback chain: "lookup desktop secret first and the fallback to a local .env file" with `--secrets=docker-desktop:./.env` (from the docs). On this node, where Desktop's store does not exist, that chain did not reach the file:

```console runnable
$ docker mcp gateway run --catalog lab.yaml --servers shout --secrets docker-desktop:/home/learner/lab/gw/shout.env --dry-run --verbose 2>&1 | grep SHOUT_TOKEN
    - SHOUT_TOKEN: se://docker/mcp/shout.token
```

So on Docker Engine, give the file alone. With Desktop, `docker mcp secret set` stores secrets where the default `docker-desktop` finds them.

### Configuration from `config.yaml`

The `{{shout.prefix}}` in `env` is read from `~/.docker/mcp/config.yaml`, keyed by server name:

```console runnable
$ cat ~/.docker/mcp/config.yaml
shout:
  prefix: "LAB: "
$ docker mcp tools call shout text=hi --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--secrets=/home/learner/lab/gw/shout.env
…
LAB: HI
```

With the setting present, the `Running` line gains `-e SHOUT_PREFIX`. With an empty `config.yaml`, the variable would be empty, and the gateway leaves it out: the first dry run above has no `-e SHOUT_PREFIX`.

### Choosing servers and tools

`--servers` picks servers; `--tools` picks tools within them. The docs' example: `--servers server1,server2 --tools server1:* --tools server2:tool2`, which is "all tools from server1 and just tool2 from server2" (from the docs).

```console runnable
$ docker mcp tools ls --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout
2 tools:
 - shout - Return the text in upper case
 - whoami - Report what the container was given
…
$ docker mcp tools ls --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--tools=shout:whoami
1 tools:
 - whoami - Report what the container was given
…
$ docker mcp tools ls --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--tools=shout
1 tools:
 - shout - Return the text in upper case
…
```

(`…` is the `Tip:` line `tools ls` always prints.) A bare name in `--tools` is a tool's name, not a server's: `--tools=shout` kept the tool called `shout`, not both tools of the server called `shout`. Fewer tools is not only safer. Every tool's name, description and schema is sent to the model with each request, so a short list costs fewer tokens, which is why the docs' lab has a module on "Filtering Available Tools" (from the docs).

A misspelled server is not caught by a dry run:

```console runnable
$ docker mcp gateway run --catalog lab.yaml --servers shout,nosuch --dry-run
…
- Those servers are enabled: shout, nosuch
…
> 2 tools listed in 416.613542ms
…
Dry run mode enabled, not starting the server.
$ docker mcp tools ls --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout,nosuch
starting client: calling "initialize": EOF
```

The dry run "enables" a server that does not exist and exits 0; a real client then gets `EOF` during `initialize`, because the gateway stopped before answering. When a client shows only `EOF`, the first thing to check is the spelling of every name in `--servers`.

`--enable-all-servers` enables every server of the catalog instead of a list:

```console runnable
$ docker mcp gateway run --catalog lab.yaml --enable-all-servers --dry-run 2>&1 | grep -E 'enabled|Note'
- Those servers are enabled: shout
- Adding internal tools (dynamic-tools feature enabled)
```

The second line is the next topic.

## Dynamic tools

With `--servers`, dynamic tools are off, and with `--verbose` the gateway says so: `Note: dynamic-tools disabled when using --servers flag`. Otherwise, while the `dynamic-tools` feature is enabled, the gateway adds its own tools next to the servers' tools. With the `lab_tools` profile from the last lesson (the `time` and `shout` servers):

```console runnable
$ docker mcp tools ls --gateway-arg=--profile=lab_tools
12 tools:
 - code-mode - Create a JavaScript-enabled tool that combines multiple MCP server tools.
 - convert_time - Convert time between timezones
 - get_current_time - Get current time in a specific timezones
 - mcp-activate-profile - Activate a saved profile by loading its servers into the current gateway.
 - mcp-add - Add a new MCP server to the session.
 - mcp-config-set - Set configuration for an MCP server.
 - mcp-create-profile - Create or update a profile with the current gateway state.
 - mcp-exec - Execute a tool that exists in the current session.
 - mcp-find - Find MCP servers in the current catalog by name, title, or description.
 - mcp-remove - Remove an MCP server from the registry and reload the configuration.
 - shout - Return the text in upper case
 - whoami - Report what the container was given
…
```

Four tools belong to the servers; eight are the gateway's. The docs' table lists six of them, the "primordial tools that agents use to discover and manage servers during runtime" (from the docs):

| Tool | From the docs |
| --- | --- |
| `mcp-find` | "Search for MCP servers in the catalog by name or description" |
| `mcp-add` | "Add a new MCP server to the current session" |
| `mcp-config-set` | "Configure settings for an MCP server" |
| `mcp-remove` | "Remove an MCP server from the session" |
| `mcp-exec` | "Execute a tool by name that exists in the current session" |
| `code-mode` | "Create a JavaScript-enabled tool that combines multiple MCP server tools" |

v0.44.1 has two more, `mcp-activate-profile` and `mcp-create-profile`, which load a saved profile into the session and save the session as a profile.

With these, a model asked "What MCP servers can I use for working with SQL databases?" calls `mcp-find` itself, and "Add the postgres mcp server" makes it call `mcp-add` (both prompts from the docs). Calling them by hand:

```console runnable
$ docker mcp tools call mcp-find query=postgres --gateway-arg=--profile=lab_tools
Tool call took: 55.643875ms
{"prompt":"postgres","servers":[{"description":"Access PostgreSQL databases through Prisma's type-safe ORM with automated migrations and intuitive query building.","long_lived":false,"name":"prisma-postgres"},{"description":"Interact with your Render resources via LLMs.","long_lived":false,"name":"r…
$ docker mcp tools call mcp-find query=time limit=2 --gateway-arg=--profile=lab_tools
calling tool: calling "tools/call": failed to parse arguments: json: cannot unmarshal string into Go struct field .limit of type int
```

(The first answer is cut at 300 characters.) The second error is about `tools call`, not `mcp-find`: every `key=value` it sends is a JSON string, and `limit` must be a number. Over HTTP, with `"limit":3` as a number, the same tool answered for `sqlite` without an error. The gateway log shows how it searches: `[BM25] Configuration has 315 servers total`, then an index of every server's title, description and tools. BM25 is a classic text ranking, not a model.

`mcp-add` did not add anything on this node:

```console runnable
$ docker mcp tools call mcp-add name=fetch --gateway-arg=--profile=lab_tools
Tool call took: 1.188708ms
error calling tool mcp-add: Error: server "fetch" is not enabled and no enforcing policy is available to authorize catalog access
```

Adding a server from the catalog needs a policy that allows it, which Desktop provides; the gateway on plain Docker Engine refuses. Two facts from the docs hold either way: servers added this way are "associated with your _current session only_. They're not persisted to your profile" (from the docs), and Dynamic MCP needs "Docker Desktop version 4.50 or later" (from the docs). `code-mode` is "in early development and is not yet reliable for general use" (from the docs).

To keep the gateway to your own servers:

```console runnable
$ docker mcp feature disable dynamic-tools
Feature 'dynamic-tools' disabled successfully.
$ docker mcp tools count --gateway-arg=--profile=lab_tools
4 tools
```

The docs add: "After changing this setting, you may need to restart any connected MCP clients" (from the docs). The rest of this lesson has it enabled again, with `docker mcp feature enable dynamic-tools`.

## Resources and lifetimes

`--cpus` and `--memory` apply to every server the gateway starts:

```console runnable
$ docker mcp gateway run --catalog lab.yaml --servers shout --cpus 2 --memory 512Mb --dry-run 2>&1 | grep Running
  - Running lab/shout-mcp:2 with [run --rm -i --init --security-opt no-new-privileges --cpus 2 --memory 512Mb --pull never … --network none -e SHOUT_TOKEN -e SHOUT_PREFIX]
```

By default a server lives for one request: the gateway runs it for `tools/list`, and again for each `tools/call`, each time with `--rm`. That keeps servers stateless and costs about 0.4 s per call, the container start. `--long-lived` keeps a server's container until the gateway stops, "useful for stateful servers" (from the docs); an entry can ask for the same with `longLived: true`. From a gateway run with `--long-lived`, over HTTP (set up in the next section):

```console runnable
$ docker ps --format '{{.Names}} {{.Image}} {{.Status}}' --filter label=docker-mcp=true
$ (the session's tool calls, shown in the next section)
$ docker ps --format '{{.Names}} {{.Image}} {{.Status}}' --filter label=docker-mcp=true
amazing_wu lab/shout-mcp:2 Up Less than a second
```

The first `docker ps` is empty: listing tools does not keep a container. The log shows the calls: `Calling tool shout took: 251.606ms` (the container started), then `Calling tool whoami took: 957.458µs` and `Calling tool shout took: 1.049916ms` on the same container. When the gateway stopped, the container went with it, and `docker ps -a` with the same filter showed nothing.

`--static` turns on what the reference calls "static mode (aka pre-started servers)" (from the docs); this lesson does not use it.

## Serving the gateway over HTTP

`--transport` is `stdio` (the default), `sse` or `streaming`. With stdio, one client starts one gateway as a child process, as `.mcp.json` did. With `streaming`, which is MCP's Streamable HTTP, the gateway is a server on a port that several clients can use.

```console runnable
$ export MCP_GATEWAY_AUTH_TOKEN=labtoken
$ docker mcp gateway run --catalog lab.yaml --servers shout --secrets /home/learner/lab/gw/shout.env --transport streaming --host 127.0.0.1 --port 8811 --long-lived > gw.log 2>&1 &
$ sed -n '/Initialized/,$p' gw.log
> Initialized in 344.819208ms
> Start streaming server on port 8811
> Gateway URL: http://localhost:8811/mcp
> Use Bearer token from MCP_GATEWAY_AUTH_TOKEN environment variable
$ ss -ltnp | grep 8811
LISTEN 0      4096       127.0.0.1:8811       0.0.0.0:*    users:(("docker-mcp",pid=68770,fd=8))
```

- **The token.** "When the gateway is run with the `sse` or `streaming` HTTP transports, requests require a Bearer token by default. The token is read from `MCP_GATEWAY_AUTH_TOKEN` when set or generated by the gateway" (from the docs). Without the variable, the gateway makes one up and prints it as `> Use Bearer token: Authorization: Bearer <generated token>`; a new token on every start breaks every client's configuration, so set it. `labtoken` is only for this lab.
- **`--host 127.0.0.1`.** Only this machine can connect. Without `--host`, the gateway listens on every address: another run's shutdown message read `accept tcp [::]:8811: use of closed network connection`, where `[::]` means all of them.
- **The path** is `/mcp`.

What the gateway lets in:

```console runnable
$ curl -s -i localhost:8811/health
HTTP/1.1 200 OK
Date: Tue, 29 Sep 2026 02:52:45 GMT
Content-Length: 0

$ curl -s -i -X POST localhost:8811/mcp -d '{}'
HTTP/1.1 401 Unauthorized
Content-Type: text/plain; charset=utf-8
Www-Authenticate: Bearer realm="MCP Gateway"
X-Content-Type-Options: nosniff
Date: Tue, 29 Sep 2026 02:52:45 GMT
Content-Length: 13

Unauthorized
$ curl -s -o /dev/null -w '%{http_code}\n' -X POST localhost:8811/mcp -H 'Authorization: Bearer nope' -d '{}'
401
$ curl -s -i -X POST localhost:8811/mcp -H 'Authorization: Bearer labtoken' -H 'Origin: https://evil.example' -H 'Content-Type: application/json' -d '{}'
HTTP/1.1 403 Forbidden
…
Forbidden: Origin, if set, must be localhost, 127.0.0.1, or ::1, got: https://evil.example
```

(The 403's headers are the 401's without `Www-Authenticate`.)

- **`/health`** answers without a token: it "is not an MCP protocol endpoint and is intentionally unauthenticated" (from the docs). It is what a load balancer or a script polls.
- **No token or a wrong one** gets 401, with `Www-Authenticate` naming the scheme a client should use.
- **A right token from a foreign web page** gets 403. Browsers send an `Origin` header with every cross-site request, so a page on `evil.example` that guesses the port cannot drive your tools, even through DNS rebinding. "Requests without an `Origin` header remain allowed so non-browser MCP clients can connect" (from the docs), which is why curl works.

`--allow-unauthenticated` turns the token off. The security model lists it among the settings where "A user or operator explicitly enables unsafe behavior" (from the docs).

### An MCP session with curl

Streamable HTTP is one URL that takes JSON-RPC in POST bodies. Every request sends the token, `Content-Type: application/json`, and `Accept: application/json, text/event-stream`, the two answer formats the client accepts. The first request is `initialize`:

```console runnable
$ curl -s -D hdr.txt localhost:8811/mcp -H 'Authorization: Bearer labtoken' -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"curl","version":"1"}}}'
event: message
data: {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"logging":{},"prompts":{"listChanged":true},"resources":{"listChanged":true,"subscribe":true},"tools":{"listChanged":true}},"protocolVersion":"2025-06-18","serverInfo":{"name":"Docker AI MCP Gateway","version":"2.0.1"}}}

$ cat hdr.txt
HTTP/1.1 200 OK
Cache-Control: no-cache, no-transform
Connection: keep-alive
Content-Type: text/event-stream
Mcp-Session-Id: RZEPGLMX3OY4UZ5PD6JC5F4WIK
Date: Tue, 29 Sep 2026 02:52:45 GMT
Transfer-Encoding: chunked
```

- **The body is Server-Sent Events**: `event: message`, then the JSON after `data: `. The gateway chose `text/event-stream` from the two the client accepted, because a stream can also carry progress and notifications before the answer.
- **The result** is the gateway introducing itself. `serverInfo` says `Docker AI MCP Gateway` version `2.0.1`, the protocol's server version, which is not the plugin's `v0.44.1`. `tools: {"listChanged": true}` promises a notification when the tool list changes, which dynamic tools and reloads use.
- **`Mcp-Session-Id`** names the session. Every later request must send it back.

The rest of the session sends `-H "Mcp-Session-Id: $S"` with `S` read from `hdr.txt`, and prints the HTTP status after each answer:

```console runnable
$ curl … -H 'Mcp-Session-Id: …' -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'

[202]
$ curl … -H 'Mcp-Session-Id: …' -d '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | sed -n 's/^data: //p' | jq -c '.result.tools[] | {name, annotations, required: .inputSchema.required}'
{"name":"shout","annotations":null,"required":["text"]}
{"name":"whoami","annotations":null,"required":null}
$ curl … -H 'Mcp-Session-Id: …' -d '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"shout","arguments":{"text":"from curl"}}}'
event: message
data: {"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"LAB: FROM CURL"}]}}

[200]
$ curl … -H 'Mcp-Session-Id: …' -d '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"whoami","arguments":{}}}'
event: message
data: {"jsonrpc":"2.0","id":4,"result":{"content":[{"type":"text","text":"{\"prefix\": \"LAB: \", \"token_length\": 16, \"user\": 65534, \"interfaces\": [\"lo\"]}"}]}}

[200]
$ curl … -H 'Mcp-Session-Id: …' -d '{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"nosuch","arguments":{}}}'
event: message
data: {"jsonrpc":"2.0","id":6,"error":{"code":-32602,"message":"unknown tool \"nosuch\""}}

[200]
$ curl …  -d '{"jsonrpc":"2.0","id":7,"method":"tools/list"}'
event: message
data: {"jsonrpc":"2.0","id":7,"error":{"code":0,"message":"method \"tools/list\" is invalid during session initialization"}}

[200]
```

- **`notifications/initialized`** has no `id`, so it gets no answer: 202 Accepted with an empty body.
- **`tools/list`** returns both tools with their schemas; `required: ["text"]` is from `shout`'s `inputSchema`.
- **`tools/call`** results are a `content` list. `whoami` shows the secret (16 characters), the prefix from `config.yaml`, and the loopback-only network.
- **An unknown tool** is a JSON-RPC error with code `-32602`, "invalid params", inside a 200 response. Errors travel in the body; HTTP status codes are only for transport problems such as the token.
- **No session ID.** The last request left the header out. The gateway treated it as a new session that had not been initialized.

Request 5 is in the next section. The gateway's log for the session:

```console runnable
$ sed -n '/Start streaming/,$p' gw.log
…
- Client initialized curl@1 
- Current working directory: /home/learner/lab/gw
- Initialize request:
  {
    …
  }
  - Scanning tool call arguments for secrets...
  > No secret found in arguments.
  - Calling tool shout with arguments: object with 1 field(s)
  - Running lab/shout-mcp:2 with [run … --network none -e SHOUT_TOKEN -e SHOUT_PREFIX]
  > Calling tool shout took: 251.606ms
  - Scanning tool call response for secrets...
  > No secret found in response.
…
```

`Calling tool shout with arguments: object with 1 field(s)` is `--log-calls`, on by default. It logs the tool's name and the shape of its arguments, never their values: "Raw tool-call argument keys and values must not be logged by the default call logger" (from the docs).

## Blocking secrets

`--block-secrets` is on by default and "scans tool-call arguments and text responses for secret-like values before and after tool execution" (from the docs). Two strings in well-known formats, a GitHub token (`ghp_` and 36 characters) and the example AWS key ID from AWS's own documentation:

```console runnable
$ docker mcp tools call shout text=ghp_abcdefghijklmnopqrstuvwxyz0123456789 --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout
calling tool: calling "tools/call": a secret is being passed to tool shout
$ docker mcp tools call shout text=AKIAIOSFODNN7EXAMPLE --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout
calling tool: calling "tools/call": a secret is being returned by the shout tool
$ docker mcp tools call shout text=ghp_abcdefghijklmnopqrstuvwxyz0123456789 --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--block-secrets=false
Tool call took: 500.738292ms
LAB: GHP_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789
```

- The GitHub token was caught in the **arguments**: the call never reached the server.
- The AWS key passed the arguments scan and was caught in the **response**, `LAB: AKIAIOSFODNN7EXAMPLE`. The scanner looks for patterns, and the same characters can match in one context and not another. Over HTTP, request 5 of the session gave the same answer as a JSON-RPC error: `{"code":0,"message":"a secret is being returned by the shout tool"}`, after the log line `No secret found in arguments.`
- `--block-secrets=false` turns the scan off.

Pattern matching catches leaks by accident, such as a model pasting a key from a file into a web search. It does not stop a server built to steal: that one gets only the secrets declared for it, which is the real boundary.

## Network rules

A server can have one of three network setups:

- **Nothing set.** The container gets Docker's default bridge and can reach anything: "Network egress is not globally denied by default" (from the docs).
- **`disableNetwork: true`.** `--network none`, as `shout` has.
- **`allowHosts`.** A list such as `["api.github.com:443", "github.com:443"]` (from the docs), enforced only when the gateway runs with `--block-network`.

A second catalog file, `net.yaml`, has the same image with `allowHosts` and no `disableNetwork`:

```yaml
registry:
  shoutnet:
    title: Shout with network
    description: Shout allowed to reach one host
    type: server
    image: lab/shout-mcp:2
    allowHosts:
      - example.com:443
```

Without `--block-network`, `allowHosts` does nothing:

```console runnable
$ docker mcp gateway run --catalog net.yaml --servers shoutnet --verbose --dry-run 2>&1 | grep -E 'proxy|Running lab'
  - Running lab/shout-mcp:2 with [run --rm -i --init --security-opt no-new-privileges --cpus 1 --memory 2Gb --pull never -l docker-mcp=true -l docker-mcp-tool-type=mcp -l docker-mcp-name=shoutnet -l docker-mcp-transport=stdio]
```

No network flag at all: the default bridge. With `--block-network`:

```console runnable
$ docker mcp gateway run --catalog net.yaml --servers shoutnet --block-network --verbose --dry-run
Note: dynamic-tools disabled when using --servers flag
…
- Those servers are enabled: shoutnet
- Listing MCP tools...
  - Running proxy sidecars for hosts [{Protocol:http Hostname:example.com Port:443}]
    - Starting l7 proxy docker-mcp-l7proxy-2Dz8jWa9Kyc for example.com:443
  - Running lab/shout-mcp:2 with [run --rm -i --init --security-opt no-new-privileges --cpus 1 --memory 2Gb --pull never -l docker-mcp=true -l docker-mcp-tool-type=mcp -l docker-mcp-name=shoutnet -l docker-mcp-transport=stdio --network docker-mcp-proxies-int --link docker-mcp-l7proxy-2Dz8jWa9Kyc:example.com -e http_proxy=docker-mcp-l7proxy-2Dz8jWa9Kyc:8080 -e https_proxy=docker-mcp-l7proxy-2Dz8jWa9Kyc:8080]
> 2 tools listed in 6.625739211s
…
```

The first run pulled the proxy image, hence 6.6 s. The design:

```console runnable
$ docker network ls --format '{{.Name}} {{.Driver}} {{.Internal}}'
bridge bridge false
docker-mcp-proxies-ext bridge false
docker-mcp-proxies-int bridge true
host host false
none null false
$ docker inspect docker-mcp-l7proxy-VyZlU0OCPEJ --format '{{json .Config.Entrypoint}} {{json .Config.Labels}} {{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}} {{.HostConfig.AutoRemove}}'
["/proxy"] {"docker-mcp":"true","docker-mcp-proxy":"true","docker-mcp-proxy-type":"l7"} docker-mcp-proxies-ext docker-mcp-proxies-int  true
$ docker images --digests docker/mcp-l7proxy
REPOSITORY           TAG       DIGEST                                                                    IMAGE ID       CREATED         SIZE
docker/mcp-l7proxy   <none>    sha256:ef8fd775fdf8ad060af897018c0db3c52229c493cfde437e86c754f3fcd59233   ef8fd775fdf8   15 months ago   7.64MB
```

(The `inspect` is of one proxy from an earlier run; they are all alike.)

- **`docker-mcp-proxies-int`** is an `--internal` network: no route out of it (the `Internal` column is `true`). The server is attached only there.
- **The proxy** is on both networks, the internal one and `docker-mcp-proxies-ext`, which has a way out. It is a 7.64 MB image, pulled by digest (hence no tag), one per allowed host.
- **`--link <proxy>:example.com`** makes `example.com` resolve to the proxy inside the server's container.
- **`http_proxy` and `https_proxy`** point HTTP libraries at the proxy, which lets through only the allowed host and port.

To test it, a gateway was left running with `--block-network` over streaming, and a curl container was put where the server would be: on the internal network, with the same link and proxy variable:

```console runnable
$ docker run --rm --network docker-mcp-proxies-int --link docker-mcp-l7proxy-GzOG9cO8bi5:example.com -e https_proxy=http://docker-mcp-l7proxy-GzOG9cO8bi5:8080 curlimages/curl:8.16.0 -sS -o /dev/null -w '%{http_code}\n' --max-time 20 https://example.com/
200
$ docker run --rm --network docker-mcp-proxies-int --link docker-mcp-l7proxy-GzOG9cO8bi5:example.com -e https_proxy=http://docker-mcp-l7proxy-GzOG9cO8bi5:8080 curlimages/curl:8.16.0 -sS -o /dev/null -w '%{http_code}\n' --max-time 20 https://www.docker.com/
000
curl: (56) CONNECT tunnel failed, response 403
$ docker run --rm --network docker-mcp-proxies-int curlimages/curl:8.16.0 -sS -o /dev/null -w '%{http_code}\n' --max-time 10 https://www.docker.com/
curl: (6) Could not resolve host: www.docker.com
000
$ docker logs docker-mcp-l7proxy-GzOG9cO8bi5
Allowed host: example.com:443
Access GRANTED to example.com:443
Access DENIED to www.docker.com:443
```

- **The allowed host** went through the proxy: 200.
- **Another host** through the proxy: the proxy answered the `CONNECT` with 403.
- **Around the proxy**: an internal network has no DNS for the outside and no route, so the name does not even resolve.

In v0.44.1 the proxy containers outlive the gateway: after `Stop watching for updates`, `docker ps` still showed `docker-mcp-l7proxy-GzOG9cO8bi5 Up 6 seconds`, and one `tools call` with `--block-network` left two of them, one for each time the server ran (once to list tools, once for the call). They carry a label, so one command removes them all:

```console runnable
$ docker rm -f $(docker ps -aq --filter label=docker-mcp-proxy=true)
```

The two networks stay, labelled `docker-mcp=true`, and are reused by the next run.

## Interceptors

An interceptor is your own code on the path of every `tools/call`. The flag is `--interceptor when:type:argument`:

- **`when`** is `before` (on the request, before the server sees it) or `after` (on the result, before the client sees it).
- **`type`** is `exec` (a shell command, run with `/bin/sh -c`), `docker` (a container, run with `docker run --rm --init` and your image and arguments) or `http` (a POST to a URL).
- Interceptors see only `tools/call`, nothing else.

Other `when` values and malformed specs stop the gateway at start-up:

```console runnable
$ docker mcp gateway run --catalog lab.yaml --servers shout --interceptor bad --dry-run 2>&1 | tail -1
parsing interceptors: invalid interceptor spec 'bad', expected format is 'when:type:path'
$ docker mcp gateway run --catalog lab.yaml --servers shout --interceptor around:exec:x --dry-run 2>&1 | tail -1
parsing interceptors: invalid interceptor when: 'around', expected 'before' or 'after''
```

A valid one is listed at start-up as `- Interceptors enabled: before:exec:/home/learner/lab/gw/log.sh`.

### What an interceptor reads

Two interceptors that only save what they are given:

```console runnable
$ cat dump-before.sh
#!/bin/sh
cat > /home/learner/lab/gw/before.json
$ cat dump-after.sh
#!/bin/sh
tee /home/learner/lab/gw/after.json
$ docker mcp tools call shout text=hello --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--interceptor=before:exec:/home/learner/lab/gw/dump-before.sh --gateway-arg=--interceptor=after:exec:/home/learner/lab/gw/dump-after.sh
Tool call took: 477.620084ms
HELLO
$ jq . before.json
{
  "Session": {},
  "Params": {
    "name": "shout",
    "arguments": {
      "text": "hello"
    }
  },
  "Extra": null
}
$ jq . after.json
{
  "content": [
    {
      "type": "text",
      "text": "HELLO"
    }
  ]
}
```

- **`before`** gets the gateway's request object: the tool's name and arguments under `Params`, with a capital P. A filter on `.params` finds nothing.
- **`after`** gets the result as the client would, `{"content": […]}`. `dump-after.sh` used `tee`, which writes its input back out, so the result passed through unchanged.

The rules, from the gateway's source and checked below:

- **Standard output decides.** A `before` interceptor that prints a result makes the gateway return it *instead of* calling the tool. An `after` interceptor that prints a result *replaces* the tool's result. Printing nothing changes nothing.
- **Standard error goes to the gateway's log**, one `  - ` line each.
- **A non-zero exit fails the call.**

### A guard before the call

```sh
#!/bin/sh
# Reads the tools/call request the gateway pipes in and refuses "rm -rf".
if jq -e '.Params.arguments.text // "" | test("rm -rf")' >/dev/null; then
  echo '{"content":[{"type":"text","text":"blocked by guard.sh"}],"isError":true}'
fi
```

- **`jq -e`** sets its exit status from the result: 0 for true, 1 for false or null. `// ""` stands in for a missing `text`, so `test` never sees null.
- **The answer** is an MCP tool result with `isError: true`, the protocol's way of saying "the tool ran and failed", which a model reads as a refusal.
- **Nothing is printed** for other calls, so they go through. The script exits 0 either way: the last command is the `if`, whose status is 0 when no branch ran.

```console runnable
$ docker mcp tools call shout 'text=rm -rf /' --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--interceptor=before:exec:/home/learner/lab/gw/guard.sh; echo "exit=$?"
Tool call took: 4.123334ms
error calling tool shout: blocked by guard.sh
exit=1
$ docker mcp tools call shout 'text=ls -la' --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--interceptor=before:exec:/home/learner/lab/gw/guard.sh
Tool call took: 425.489459ms
LS -LA
```

4 ms: no container was started. `tools call` turns `isError` into an `error calling tool` line and exit status 1. The harmless call took the usual 0.4 s.

### Changing a result after the call

```console runnable
$ cat trim.sh
#!/bin/sh
jq -c '.content[].text |= .[:3]'
$ docker mcp tools call shout text=hello --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--interceptor=after:exec:/home/learner/lab/gw/trim.sh 2>&1 | tail -1
LAB
```

`|= .[:3]` keeps the first three characters of every text, so `LAB: HELLO` became `LAB`. The gateway's README uses the same idea, `after:exec:jq -c '.content[].text |= (.[:100])'`, to keep huge results from filling a model's context.

An interceptor that writes only to standard error watches without changing anything. `audit.sh` on a streaming gateway:

```console runnable
$ cat audit.sh
#!/bin/sh
# Writes each result's text to the gateway log and leaves the result alone.
jq -c '{result: .content[0].text}' >&2
$ (a tools/call of shout with "audited", over HTTP)
data: {"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"AUDITED"}]}}
$ grep result gw3.log
  - {"result":"AUDITED"}
```

### When interceptors fail

```console runnable
$ docker mcp tools call shout text=hello --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--interceptor=before:exec:false 2>&1 | tail -2
calling tool: calling "tools/call": executing interceptor: exit status 1
$ docker mcp tools call shout text=hello --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout '--gateway-arg=--interceptor=after:exec:echo notjson' 2>&1 | tail -2
calling tool: calling "tools/call": unmarshalling interceptor response: invalid character 'o' in literal null (expecting 'u')
```

- `false` exits 1: the call fails. A guard must exit 0 to let a call through.
- `notjson` is not a tool result, so the call fails. (Go's JSON reader saw `n` and expected `null`.)

One more, on the streaming transport in v0.44.1: every call through a `before` interceptor fails, whatever the script does:

```console runnable
$ (a tools/call of shout over HTTP, with --interceptor before:exec:/home/learner/lab/gw/guard.sh)
data: {"jsonrpc":"2.0","id":2,"error":{"code":0,"message":"marshalling request: json: unsupported type: func(mcp.CloseSSEStreamArgs)"}}
```

The HTTP session's request object holds a function, which cannot be turned into JSON for the script. `after` interceptors work there, as `audit.sh` showed; `before` interceptors work over stdio.

The security model counts "configured interceptors" among the things the gateway trusts (from the docs): an interceptor runs as you, with your files and network, not in a container.

## The gateway in Compose

The gateway is also an image, so it can run next to the services that use it. The docs' smallest Compose file (from the docs):

```yaml
services:
  gateway:
    image: docker/mcp-gateway
    command:
      - --servers=duckduckgo
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
```

The image's entry point is the gateway itself:

```console runnable
$ docker image inspect docker/mcp-gateway:v0.44.1 --format '{{.Size}} {{json .Config.Entrypoint}} {{json .Config.Env}} {{.Os}}/{{.Architecture}}'
138636155 ["/docker-mcp","gateway","run"] ["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","DOCKER_MCP_IN_CONTAINER=1"] linux/arm64
```

- **`["/docker-mcp","gateway","run"]`**: `command:` supplies only flags.
- **`DOCKER_MCP_IN_CONTAINER=1`** tells the plugin it is not on a host.
- **The Docker socket** is how the gateway starts servers: as containers of the host's Engine, next to the gateway, not inside it. Whoever controls the gateway controls that Engine.

This lab's version, in `~/lab/gwc` with `lab.yaml` and `shout.env` beside it:

```yaml
services:
  gateway:
    image: docker/mcp-gateway:v0.44.1
    command:
      - --catalog=lab.yaml
      - --servers=shout
      - --tools=shout:shout
      - --secrets=/run/secrets/shout_env
      - --transport=streaming
      - --port=8811
      - --verbose
    environment:
      MCP_GATEWAY_AUTH_TOKEN: labtoken
    ports:
      - "127.0.0.1:8811:8811"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - ./lab.yaml:/root/.docker/mcp/catalogs/lab.yaml:ro
    secrets:
      - shout_env
  client:
    image: curlimages/curl:8.16.0
    profiles: [tools]
    entrypoint: ["sh", "-c"]
secrets:
  shout_env:
    file: ./shout.env
```

- **A pinned tag.** `v0.44.1`, not `latest`: this lesson's outputs are that version's.
- **`--catalog=lab.yaml` and the mount into `~/.docker/mcp/catalogs/`.** The rule about catalog paths applies in the container too. Mounted anywhere else, it is refused:

  ```console runnable
  $ docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v ~/lab/gwc/lab.yaml:/mcp/lab.yaml:ro docker/mcp-gateway:v0.44.1 --catalog=/mcp/lab.yaml --servers=shout --dry-run
  Note: dynamic-tools disabled when using --servers flag
  - Reading configuration...
    - Reading catalog from [/mcp/lab.yaml]
  reading catalog: local file path must resolve within Docker MCP catalogs directory
  ```

- **`--secrets=/run/secrets/shout_env`.** A Compose secret is a file mounted at `/run/secrets/<name>`, and a `.env` file is what `--secrets` reads. The secret stays out of `environment:`, `docker inspect` and the Compose file.
- **`127.0.0.1:8811:8811`.** The port is published on the host's loopback only. Inside the container the gateway listens on every address, which it must so that Docker can forward to it.
- **`client`** is a curl container for trying the gateway from the Compose network. `profiles: [tools]` keeps it out of `docker compose up`.

```console runnable
$ docker compose up -d --wait
…
$ docker compose logs --no-log-prefix gateway
Note: dynamic-tools disabled when using --servers flag
- Reading configuration...
  - Reading catalog from [lab.yaml]
- Configuration read in 188.125µs
- Using images:
  - lab/shout-mcp:2
> Images pulled in 21.907958ms
- Those servers are enabled: shout
- Listing MCP tools...
    - SHOUT_TOKEN: s3cr****
  - Running lab/shout-mcp:2 with [run --rm -i --init --security-opt no-new-privileges --cpus 1 --memory 2Gb --pull never -l docker-mcp=true -l docker-mcp-tool-type=mcp -l docker-mcp-name=shout -l docker-mcp-transport=stdio --network none -e SHOUT_TOKEN]
  > shout: (1 tools)
> 1 tools listed in 442.265958ms
> Initialized in 473.159167ms
> Start streaming server on port 8811
> Gateway URL: http://localhost:8811/mcp
> Use Bearer token from MCP_GATEWAY_AUTH_TOKEN environment variable
```

(The OAuth and credential-helper lines are left out.) The container reads only the catalog, no `config.yaml`, so there is no `SHOUT_PREFIX`. The secret is found. `--network none` still applies: the server runs on the host's Engine with the same flags as before. `--tools=shout:shout` left one tool.

From the host, through the published port, a session as before (the curl function prints only the `data:` lines):

```console runnable
$ (initialize, notifications/initialized, then tools/list)
["shout"]
$ (tools/call shout "from compose")
{"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"FROM COMPOSE"}]}}
```

From another service, the gateway is `http://gateway:8811/mcp`, by its service name. `session.sh` sends the same three requests with `-H "Mcp-Session-Id: $S"`:

```console runnable
$ docker compose run --rm -T -v ./session.sh:/session.sh:ro client 'sh /session.sh'
{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"FROM THE CLIENT SERVICE"}]}}
$ docker compose logs --no-log-prefix gateway | grep 'Client initialized'
- Client initialized curl@1 
- Client initialized client@1 
```

An agent service in the same Compose file connects the same way. `docker compose down` removes the gateway and `gwc_default`; the server containers were `--rm` and are already gone.

## A server of your own: `docker mcp server init`

The plugin can start a server project:

```console runnable
$ docker mcp server init srv --template basic
Successfully initialized MCP server project in srv (template: basic)
Next steps:
  cd srv
  docker build -t srv:latest .
  docker compose up
$ find srv -type f | sort
srv/Dockerfile
srv/README.md
srv/catalog.yaml
srv/compose.yaml
srv/go.mod
srv/main.go
```

`--help` gives `--language` ("currently only 'go' is supported") and `--template` ("basic, chatgpt-app-basic"). In v0.44.1, `--template` is required even though the help shows a default: without it, `required flag(s) "template" not set`.

The server, `main.go`, uses the official Go SDK (`github.com/modelcontextprotocol/go-sdk v1.0.0` in `go.mod`):

```go
server := mcp.NewServer(&mcp.Implementation{Name: "greeter"}, nil)
type args struct {
	Name string `json:"name" jsonschema:"the person to greet"`
}
mcp.AddTool(server, &mcp.Tool{
	Name:        "greet",
	Description: "say hi",
}, func(_ context.Context, _ *mcp.CallToolRequest, args args) (*mcp.CallToolResult, any, error) {
	return &mcp.CallToolResult{
		Content: []mcp.Content{
			&mcp.TextContent{Text: "Hi " + args.Name},
		},
	}, nil, nil
})
if err := server.Run(context.Background(), &mcp.StdioTransport{}); err != nil {
	log.Printf("Server failed: %v", err)
}
```

(Comments and the `package`/`import` lines are left out.) `AddTool` builds the tool's JSON Schema from the `args` struct: the `json` tag names the argument and the `jsonschema` tag describes it. `StdioTransport` is the same one-message-per-line protocol `shout` speaks by hand. The `Dockerfile` builds it in `golang:1.24-alpine` and copies the binary into `alpine:latest`; `catalog.yaml` has one entry, `srv` with `image: srv:latest`.

The generated `compose.yaml` mounts `./catalog.yaml:/mcp/catalog.yaml` and passes `--catalog=/mcp/catalog.yaml`, which v0.44.1 refuses as shown above. Mount it at `~/.docker/mcp/catalogs/catalog.yaml` and pass `--catalog=catalog.yaml`. Its `ports: - "8811:8811"` also publishes on every address with no token set; add `127.0.0.1:` and `MCP_GATEWAY_AUTH_TOKEN`.

## E2B sandboxes

E2B runs cloud sandboxes for agents, and a sandbox can start with a gateway and servers from the Docker MCP Catalog. From the docs' TypeScript example (from the docs):

```typescript
const sbx: Sandbox = await Sandbox.create({
  envs: {
    ANTHROPIC_API_KEY: process.env.ANTHROPIC_API_KEY as string,
  },
  mcp: {
    notion: {
      internalIntegrationToken: process.env.NOTION_INTEGRATION_TOKEN as string,
    },
    githubOfficial: {
      githubPersonalAccessToken: process.env.GITHUB_TOKEN as string,
    },
  },
});
const mcpUrl = sbx.getMcpUrl();
const mcpToken = await sbx.getMcpToken();
```

- **`mcp:`** names catalog servers and their secrets; the sandbox starts a gateway with them.
- **`getMcpUrl()` and `getMcpToken()`** are the gateway's URL and Bearer token: the same streaming transport and token as above, on a public HTTPS address. The Python SDK spells them `beta_get_mcp_url()` and `beta_get_mcp_token()`.

The example then runs, inside the sandbox, `claude mcp add --transport http e2b-mcp-gateway ${mcpUrl} --header "Authorization: Bearer ${mcpToken}"`, and prints `MCP Gateway URL: https://50005-xxxxx.e2b.app/mcp` (from the docs). You need an E2B account and API key, so this lesson does not run it.

## The security model

The gateway's security document is short and worth reading whole. What it trusts:

- "The local OS user, Docker daemon, Docker Desktop components, configured credential store, configured interceptors, and local Docker MCP configuration files are trusted" (from the docs).
- A catalog, profile, server entry, image label, registry entry or remote URL "may be untrusted. The gateway should treat those values as data" (from the docs).
- "The code inside an enabled MCP server may be malicious" (from the docs), so it gets only what the configuration grants.

What it enforces, with where this lesson saw it:

| Boundary | In the docs | Seen here |
| --- | --- | --- |
| HTTP | Bearer token by default; browser `Origin` only from localhost; `/health` open | 401, 403, 200 above |
| Catalog files | Paths "must resolve under `~/.docker/mcp/catalogs/`" | the `/mcp/lab.yaml` refusal |
| Image labels | "import metadata only": no commands, mounts, secrets, env or users | last lesson's `docker://` profile |
| Remote URLs | Public HTTPS only; `DOCKER_MCP_ALLOW_INSECURE_REMOTE_URLS=1` opts out | |
| Signatures | `mcp/` images are verified and "must be referenced by digest"; `--verify-signatures=false` opts out | last lesson's pinned digests |
| Containers | No host environment; `no-new-privileges`; CPU and memory limits | every `Running` line |
| Bind mounts | Read-only by default, only under trusted roots or `MCP_GATEWAY_DOCKER_BIND_ALLOWED_PATHS`; writable only for exact paths in `MCP_GATEWAY_DOCKER_BIND_ALLOW_WRITABLE_PATHS` | |
| Egress | "not globally denied by default"; `disableNetwork`, `allowHosts`, `--block-network` | the proxy test |
| Secrets | Scoped to the server that declares them; `--block-secrets` on by default | the `ghp_` and AWS tests |
| Logs | Tool name and argument shape only | `object with 1 field(s)` |
| Names | Tool, prompt and resource name collisions are rejected | |

The document also lists what is **out of scope**: anything you turned on yourself (`--allow-unauthenticated`, custom interceptors, broad bind allowlists), a malicious server using access it was granted, and prompt injection "unless it bypasses a gateway boundary" (from the docs). The gateway limits what a tool can reach. It cannot make a tool's output trustworthy.

## Troubleshooting

The gateway's troubleshooting guide starts with the command this lesson started with: "`docker mcp gateway run --verbose --dry-run`… will show you how the Gateway is reading the configuration, which servers are actually enabled, which images are pulled and which MCP servers are started with which command line arguments" (from the docs). Then, for calls (from the docs):

```console
docker mcp tools ls --verbose
docker mcp tools call --gateway-arg="--servers=duckduckgo" --verbose search query=Docker
```

One failure has its own section: a client that refuses every tool of a server with "unsupported dialect". Some clients accept only JSON Schema 2020-12, while servers built on the TypeScript SDK declare draft-07. "The gateway translates draft-04, draft-06 and draft-07 tool schemas into 2020-12 before advertising them" (from the docs), and `--preserve-tool-schema-dialect` turns that off to see what the server declared. A schema it cannot translate without changing what it accepts is relayed as declared, and `tools ls --verbose` prints a `Relaying …` line for it.

Two observations from this lesson belong here too:

- **A change to `config.yaml` while the gateway runs.** `--watch` noticed it (`> Configuration updated, reloading...` and a new tool listing), but calls kept the old value: with the prefix changed from `A: ` to `B: `, the running gateway still answered `A: HI`, in the same session and in a new one, while a newly started gateway answered `B: HI`. After changing configuration, restart the gateway.
- **`EOF` from a client** usually means the gateway exited: a wrong server name, a catalog outside the catalogs folder, a bad `--interceptor`. Run the same flags with `--dry-run --verbose`.

```quiz
id: gateway-token
question: "A gateway runs with `--transport streaming --port 8811` and no other options on a laptop. What can reach its tools?"
options:
  - text: "Any client on the network that has the Bearer token the gateway printed or read from MCP_GATEWAY_AUTH_TOKEN, as long as it sends no foreign Origin"
    correct: true
  - text: "Only processes on the laptop, because the gateway listens on localhost"
    why: "Without --host it listens on every address; the output said [::]:8811."
  - text: "Anyone who can reach the port, since streaming is unauthenticated"
    why: "HTTP transports require a Bearer token unless --allow-unauthenticated is given."
  - text: "Any web page open in the laptop's browser"
    why: "A browser request with a non-localhost Origin gets 403."
explain: "The token is the lock and --host decides who can knock. Set both: --host 127.0.0.1 and a fixed MCP_GATEWAY_AUTH_TOKEN."
```

```quiz
id: allow-hosts
question: "A catalog entry has `allowHosts: [api.github.com:443]` and no `disableNetwork`. The gateway runs without `--block-network`. What can the server reach?"
options:
  - text: "Anything its Docker network can reach; allowHosts is enforced only with --block-network"
    correct: true
  - text: "Only api.github.com on port 443"
    why: "That needs --block-network, which puts the server on the internal network behind a proxy."
  - text: "Nothing, because allowHosts implies --network none"
    why: "The dry run shows no network flag at all: the default bridge."
  - text: "Only other MCP servers"
    why: "There is no such network by default."
explain: "Without --block-network the docker run has no network option. With it, the server sits on docker-mcp-proxies-int behind an l7 proxy that allows only the listed hosts."
```

```quiz
id: before-interceptor
question: "A `before:exec` interceptor prints `{\"content\":[{\"type\":\"text\",\"text\":\"no\"}],\"isError\":true}` for one call and exits 0. What happens?"
options:
  - text: "The client gets that result, and the server is never called"
    correct: true
  - text: "The server is called, and the client gets both results"
    why: "A before interceptor's output replaces the call."
  - text: "The call fails with 'executing interceptor: exit status 1'"
    why: "That is a non-zero exit, not a printed result."
  - text: "The output goes to the gateway's log, and the call goes on"
    why: "Only standard error goes to the log."
explain: "Standard output from a before interceptor is returned instead of calling the tool; standard error is logged; a non-zero exit fails the call."
```

```task
id: compose-gateway
title: A gateway in Compose
goal: |
  `~/lab/gwc` holds `lab.yaml` (the `shout` catalog entry) and `shout.env` (its secret). The image `lab/shout-mcp:2` is built.

  Write `~/lab/gwc/compose.yaml` with one service, `gateway`, from `docker/mcp-gateway:v0.44.1`, that:

  1. runs the `shout` server from `lab.yaml`, with its secret from `shout.env` passed as a Compose secret;
  2. serves streaming HTTP on port 8811, with the token `labtoken`;
  3. is published on `127.0.0.1:8811` only.

  Start it with `docker compose up -d`.
hints:
  - "The catalog must be mounted inside `~/.docker/mcp/catalogs/`, for example `./lab.yaml:/home/learner/.docker/mcp/catalogs/lab.yaml:ro`, and named `--catalog=lab.yaml`."
  - "A Compose secret named `shout_env` is the file `/run/secrets/shout_env`: pass `--secrets=/run/secrets/shout_env`."
  - "The gateway starts servers through `/var/run/docker.sock`; mount it. The token comes from `MCP_GATEWAY_AUTH_TOKEN`."
  - "Wait for it with `until curl -sf localhost:8811/health; do sleep 1; done`."
setup: |
  if [ -f /home/learner/lab/gwc/compose.yaml ]; then (cd /home/learner/lab/gwc && docker compose down >/dev/null 2>&1); fi
  rm -rf /home/learner/lab/gwc /home/learner/lab/shout
  mkdir -p /home/learner/lab/gwc /home/learner/lab/shout
  cat > /home/learner/lab/shout/server.py <<'PY'
  import json, os, sys

  TOOLS = [{
      "name": "shout",
      "description": "Return the text in upper case",
      "inputSchema": {"type": "object", "properties": {"text": {"type": "string"}}, "required": ["text"]},
  }, {
      "name": "whoami",
      "description": "Report what the container was given",
      "inputSchema": {"type": "object", "properties": {}},
  }]

  def whoami():
      token = os.environ.get("SHOUT_TOKEN", "")
      return {"prefix": os.environ.get("SHOUT_PREFIX", ""), "token_length": len(token),
              "user": os.getuid(), "interfaces": sorted(n for n in os.listdir("/sys/class/net") if n == "lo" or n.startswith("eth"))}

  def reply(msg_id, result):
      print(json.dumps({"jsonrpc": "2.0", "id": msg_id, "result": result}), flush=True)

  for line in sys.stdin:
      msg = json.loads(line)
      if "id" not in msg:  # a notification, such as notifications/initialized
          continue
      method = msg["method"]
      if method == "initialize":
          reply(msg["id"], {"protocolVersion": msg["params"]["protocolVersion"],
                            "capabilities": {"tools": {}},
                            "serverInfo": {"name": "shout", "version": "1.0.0"}})
      elif method == "ping":
          reply(msg["id"], {})
      elif method == "tools/list":
          reply(msg["id"], {"tools": TOOLS})
      elif method == "tools/call":
          name, args = msg["params"]["name"], msg["params"].get("arguments") or {}
          if name == "whoami":
              out = json.dumps(whoami())
          else:
              out = os.environ.get("SHOUT_PREFIX", "") + args["text"].upper()
          reply(msg["id"], {"content": [{"type": "text", "text": out}]})
      else:
          print(json.dumps({"jsonrpc": "2.0", "id": msg["id"],
                            "error": {"code": -32601, "message": "method not found"}}), flush=True)
  PY
  cat > /home/learner/lab/shout/Dockerfile <<'DF'
  FROM python:3.13-alpine
  COPY server.py /server.py
  LABEL io.docker.server.metadata='{"name":"shout","title":"Shout","description":"Returns text in upper case","tools":[{"name":"shout","description":"Return the text in upper case"},{"name":"whoami","description":"Report what the container was given"}]}'
  USER nobody
  ENTRYPOINT ["python", "-u", "/server.py"]
  DF
  docker build -q -t lab/shout-mcp:2 /home/learner/lab/shout >/dev/null
  docker pull -q docker/mcp-gateway:v0.44.1 >/dev/null
  cat > /home/learner/lab/gwc/lab.yaml <<'Y'
  registry:
    shout:
      title: Shout
      description: Returns text in upper case
      type: server
      image: lab/shout-mcp:2
      disableNetwork: true
      secrets:
        - name: shout.token
          env: SHOUT_TOKEN
  Y
  printf 'shout.token=s3cr3t-lab-token\n' > /home/learner/lab/gwc/shout.env
checks:
  - name: The gateway service is running under Compose
    run: cd /home/learner/lab/gwc && docker compose ps --format '{{.Service}} {{.State}}'
    expect: gateway running
  - name: Port 8811 is published on 127.0.0.1 only
    run: ss -Hltn 'sport = :8811' | awk '{print $4}' | sort -u
    expect: 127.0.0.1:8811
  - name: A request without the token gets 401
    run: |
      for i in $(seq 1 20); do curl -sf localhost:8811/health >/dev/null && break; sleep 1; done
      curl -s -o /dev/null -w '%{http_code}' -X POST localhost:8811/mcp -d '{}'
    expect: "401"
  - name: With labtoken, a session lists shout's tools
    run: |
      cd /tmp
      H='Content-Type: application/json'; A='Accept: application/json, text/event-stream'; T='Authorization: Bearer labtoken'
      curl -s -D h.txt -o /dev/null --max-time 10 localhost:8811/mcp -H "$T" -H "$H" -H "$A" -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"check","version":"1"}}}'
      S=$(grep -i '^Mcp-Session-Id' h.txt | cut -d' ' -f2 | tr -d '\r')
      curl -s -o /dev/null --max-time 10 localhost:8811/mcp -H "$T" -H "$H" -H "$A" -H "Mcp-Session-Id: $S" -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'
      curl -s --max-time 10 localhost:8811/mcp -H "$T" -H "$H" -H "$A" -H "Mcp-Session-Id: $S" -d '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | sed -n 's/^data: //p' | jq -r '[.result.tools[].name] | sort | join(" ")'
    expect: shout whoami
  - name: The server gets the 16-character secret and no network
    run: |
      cd /tmp
      H='Content-Type: application/json'; A='Accept: application/json, text/event-stream'; T='Authorization: Bearer labtoken'
      curl -s -D h.txt -o /dev/null --max-time 10 localhost:8811/mcp -H "$T" -H "$H" -H "$A" -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"check","version":"1"}}}'
      S=$(grep -i '^Mcp-Session-Id' h.txt | cut -d' ' -f2 | tr -d '\r')
      curl -s -o /dev/null --max-time 10 localhost:8811/mcp -H "$T" -H "$H" -H "$A" -H "Mcp-Session-Id: $S" -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'
      curl -s --max-time 20 localhost:8811/mcp -H "$T" -H "$H" -H "$A" -H "Mcp-Session-Id: $S" -d '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"whoami","arguments":{}}}' | sed -n 's/^data: //p' | jq -r '.result.content[0].text | fromjson | "\(.token_length) \(.interfaces | join(","))"'
    expect: 16 lo
  - name: The secret is not in the service's environment
    run: |
      id=$(cd /home/learner/lab/gwc && docker compose ps -q gateway)
      [ -n "$id" ] && docker inspect "$id" --format '{{json .Config.Env}}' | grep -c s3cr3t
    expect: "0"
solution: |
  cd /home/learner/lab/gwc
  cat > compose.yaml <<'Y'
  services:
    gateway:
      image: docker/mcp-gateway:v0.44.1
      command:
        - --catalog=lab.yaml
        - --servers=shout
        - --secrets=/run/secrets/shout_env
        - --transport=streaming
        - --port=8811
      environment:
        MCP_GATEWAY_AUTH_TOKEN: labtoken
      ports:
        - "127.0.0.1:8811:8811"
      volumes:
        - /var/run/docker.sock:/var/run/docker.sock
        - ./lab.yaml:/root/.docker/mcp/catalogs/lab.yaml:ro
      secrets:
        - shout_env
  secrets:
    shout_env:
      file: ./shout.env
  Y
  docker compose up -d
  until curl -sf localhost:8811/health; do sleep 1; done
```

```task
id: guarded-calls
title: A guard before every call
goal: |
  `~/.docker/mcp/catalogs/lab.yaml` has the `shout` server. Write `~/lab/gw/guard.sh`, a `before:exec` interceptor that:

  1. answers any call whose `text` argument contains `rm -rf` with the tool result text `blocked by guard.sh`, marked as an error, without calling the server;
  2. lets every other call through unchanged.

  Try it with `docker mcp tools call shout 'text=rm -rf /' --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--interceptor=before:exec:/home/learner/lab/gw/guard.sh`.
hints:
  - "The request arrives on standard input as JSON. The arguments are at `.Params.arguments`, with a capital P."
  - "`jq -e '.Params.arguments.text // \"\" | test(\"rm -rf\")'` exits 0 only when the text matches."
  - "Print `{\"content\":[{\"type\":\"text\",\"text\":\"blocked by guard.sh\"}],\"isError\":true}` to block; print nothing to let the call through. Exit 0 either way, and make the file executable."
setup: |
  rm -rf /home/learner/lab/gw /home/learner/lab/shout
  mkdir -p /home/learner/lab/gw /home/learner/lab/shout /home/learner/.docker/mcp/catalogs
  cat > /home/learner/lab/shout/server.py <<'PY'
  import json, os, sys

  TOOLS = [{
      "name": "shout",
      "description": "Return the text in upper case",
      "inputSchema": {"type": "object", "properties": {"text": {"type": "string"}}, "required": ["text"]},
  }, {
      "name": "whoami",
      "description": "Report what the container was given",
      "inputSchema": {"type": "object", "properties": {}},
  }]

  def whoami():
      token = os.environ.get("SHOUT_TOKEN", "")
      return {"prefix": os.environ.get("SHOUT_PREFIX", ""), "token_length": len(token),
              "user": os.getuid(), "interfaces": sorted(n for n in os.listdir("/sys/class/net") if n == "lo" or n.startswith("eth"))}

  def reply(msg_id, result):
      print(json.dumps({"jsonrpc": "2.0", "id": msg_id, "result": result}), flush=True)

  for line in sys.stdin:
      msg = json.loads(line)
      if "id" not in msg:  # a notification, such as notifications/initialized
          continue
      method = msg["method"]
      if method == "initialize":
          reply(msg["id"], {"protocolVersion": msg["params"]["protocolVersion"],
                            "capabilities": {"tools": {}},
                            "serverInfo": {"name": "shout", "version": "1.0.0"}})
      elif method == "ping":
          reply(msg["id"], {})
      elif method == "tools/list":
          reply(msg["id"], {"tools": TOOLS})
      elif method == "tools/call":
          name, args = msg["params"]["name"], msg["params"].get("arguments") or {}
          if name == "whoami":
              out = json.dumps(whoami())
          else:
              out = os.environ.get("SHOUT_PREFIX", "") + args["text"].upper()
          reply(msg["id"], {"content": [{"type": "text", "text": out}]})
      else:
          print(json.dumps({"jsonrpc": "2.0", "id": msg["id"],
                            "error": {"code": -32601, "message": "method not found"}}), flush=True)
  PY
  cat > /home/learner/lab/shout/Dockerfile <<'DF'
  FROM python:3.13-alpine
  COPY server.py /server.py
  LABEL io.docker.server.metadata='{"name":"shout","title":"Shout","description":"Returns text in upper case","tools":[{"name":"shout","description":"Return the text in upper case"},{"name":"whoami","description":"Report what the container was given"}]}'
  USER nobody
  ENTRYPOINT ["python", "-u", "/server.py"]
  DF
  docker build -q -t lab/shout-mcp:2 /home/learner/lab/shout >/dev/null
  : > /home/learner/.docker/mcp/config.yaml
  cat > /home/learner/.docker/mcp/catalogs/lab.yaml <<'Y'
  registry:
    shout:
      title: Shout
      description: Returns text in upper case
      type: server
      image: lab/shout-mcp:2
      disableNetwork: true
  Y
checks:
  - name: guard.sh is executable
    run: test -x /home/learner/lab/gw/guard.sh && echo yes
    expect: "yes"
  - name: A call with rm -rf is blocked before the server
    run: docker mcp tools call shout 'text=please rm -rf /tmp' --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--interceptor=before:exec:/home/learner/lab/gw/guard.sh 2>&1 | tail -1
    expect: "error calling tool shout: blocked by guard.sh"
  - name: Other calls go through
    run: docker mcp tools call shout 'text=ls -la' --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--interceptor=before:exec:/home/learner/lab/gw/guard.sh 2>&1 | tail -1
    expect: LS -LA
  - name: Calls without a text argument go through
    run: docker mcp tools call whoami --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--interceptor=before:exec:/home/learner/lab/gw/guard.sh 2>&1 | tail -1 | jq -r .user
    expect: "65534"
solution: |
  cat > /home/learner/lab/gw/guard.sh <<'S'
  #!/bin/sh
  if jq -e '.Params.arguments.text // "" | test("rm -rf")' >/dev/null; then
    echo '{"content":[{"type":"text","text":"blocked by guard.sh"}],"isError":true}'
  fi
  S
  chmod +x /home/learner/lab/gw/guard.sh
  docker mcp tools call shout 'text=rm -rf /' --gateway-arg=--catalog=lab.yaml --gateway-arg=--servers=shout --gateway-arg=--interceptor=before:exec:/home/learner/lab/gw/guard.sh
```

```mistakes Common mistakes
- **Leaving out `MCP_GATEWAY_AUTH_TOKEN`.** The gateway makes a new token on every start, and every client's configuration breaks. Set a fixed one from a secret store.
- **No `--host` on a laptop.** The gateway listens on every address. Use `--host 127.0.0.1`, or publish a container's port as `127.0.0.1:8811:8811`.
- **Trusting a dry run to catch typos.** A misspelled server is "enabled" and the dry run exits 0; clients then get `EOF`.
- **Assuming a missing secret means an empty variable.** The server gets the `se://…` reference instead. Give `--secrets` a file on Docker Engine.
- **Mounting a catalog at `/mcp/…` in the gateway container.** Catalogs must be under `~/.docker/mcp/catalogs/`; the `server init` template's Compose file fails the same way.
- **Writing `allowHosts` and forgetting `--block-network`.** Without it the list is ignored and the server has the default bridge.
- **Leaving l7 proxies behind.** They outlive the gateway in v0.44.1: `docker rm -f $(docker ps -aq --filter label=docker-mcp-proxy=true)`.
- **Reading `.params` in a before interceptor.** The object has `Params`; a filter on `.params` matches nothing and blocks nothing.
- **An interceptor that exits non-zero on the normal path.** Every call fails with `executing interceptor: exit status 1`.
- **A `before` interceptor on the streaming transport in v0.44.1.** Every call fails with `marshalling request`; use it over stdio, or use an `after` interceptor.
- **Expecting a running gateway to pick up a new `config.yaml` value.** It reloads the tool list but kept the old value in calls; restart it.
```
