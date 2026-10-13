---
id: mcp-catalog-and-toolkit
title: The MCP Catalog and Toolkit
summary: "MCP is how an AI application calls tools, and Docker runs each tool server in a container. Speak the protocol to a server by hand, pull the Docker MCP Catalog and read a server's entry, build profiles from catalog, image and file references, configure a server and limit its tools, share profiles and custom catalogs through a registry, and connect clients to a profile."
minutes: 35
objectives:
  - Explain what MCP clients, servers and tools are, and exchange JSON-RPC messages with a server over stdio
  - Pull the Docker MCP Catalog and read a server's entry, from its pinned image to its tools and metadata
  - Build a profile from catalog://, docker:// and file:// references, set a server's configuration and allow only some of its tools
  - Share profiles and custom catalogs as OCI artifacts, and connect clients to a profile
sources:
  - title: Docker MCP Catalog and Toolkit
    url: https://docs.docker.com/ai/mcp-catalog-and-toolkit/
  - title: Get started with Docker MCP Toolkit
    url: https://docs.docker.com/ai/mcp-catalog-and-toolkit/get-started/
  - title: Docker MCP Catalog
    url: https://docs.docker.com/ai/mcp-catalog-and-toolkit/catalog/
  - title: MCP Profiles
    url: https://docs.docker.com/ai/mcp-catalog-and-toolkit/profiles/
  - title: Docker MCP Toolkit
    url: https://docs.docker.com/ai/mcp-catalog-and-toolkit/toolkit/
  - title: Use MCP Toolkit from the CLI
    url: https://docs.docker.com/ai/mcp-catalog-and-toolkit/cli/
  - title: MCP Toolkit FAQs
    url: https://docs.docker.com/ai/mcp-catalog-and-toolkit/faqs/
resources:
  - title: "Model Context Protocol specification"
    url: https://modelcontextprotocol.io/specification/2025-06-18
    kind: spec
    note: "The messages this lesson sends by hand: initialize, tools/list, tools/call, and the stdio transport."
  - title: "docker/mcp-gateway"
    url: https://github.com/docker/mcp-gateway
    kind: tool
    note: "The source of the docker mcp plugin, and its release binaries for machines without Docker Desktop."
  - title: "Docker MCP Registry contributing guide"
    url: https://github.com/docker/mcp-registry/blob/main/CONTRIBUTING.md
    kind: guide
    note: "How a server gets into the Docker MCP Catalog."
  - title: "The Docker MCP Catalog on Docker Hub"
    url: https://hub.docker.com/mcp
    kind: docs
    note: "The same catalog as the CLI pulls, with a page per server."
---

## What MCP is

The Model Context Protocol, in the docs' words, "is an open protocol that standardizes how AI applications access external tools and data sources" (from the docs). Three roles:

- An **MCP client** lives inside an AI application: Claude Code, Cursor, VS Code, Gordon. It connects to servers and passes their tools to the model.
- An **MCP server** offers **tools**: functions with a name, a description and a JSON Schema for their arguments. It can also offer resources and prompts, which this lesson does not use.
- The **model** decides to call a tool. The client sends the call to the server, the server runs it, and the result goes back into the conversation.

The messages are JSON-RPC 2.0. With the **stdio** transport, the client starts the server as a process and writes one JSON message per line to its standard input; the server answers on its standard output. (The HTTP transport is in the next lesson.)

A server small enough to read whole is the best way in. This one has two tools: `shout` upper-cases a text, and `whoami` reports what its container was given. `server.py`:

```python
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
```

Read it from the loop down:

- A message with an `id` is a **request** and needs an answer with the same `id`. A message without one is a **notification**, answered by nobody.
- **`initialize`** opens the session. The server answers with the protocol version (it echoes the client's), its **capabilities** (`tools: {}` says "I have tools") and its name and version.
- **`tools/list`** returns each tool with its `inputSchema`, the JSON Schema the model fills in. `shout` requires a string `text`; `whoami` takes nothing.
- **`tools/call`** names a tool and its `arguments`. The result is a list of **content** items; a text item is `{"type": "text", "text": …}`.
- Anything else gets JSON-RPC's error `-32601`, "method not found".
- `flush=True` matters: without it Python holds the answer in a buffer, and the client waits forever.
- `whoami` reads two variables, `SHOUT_PREFIX` and `SHOUT_TOKEN` (it reports only the token's length), its user ID, and its network interfaces, keeping `lo` and `eth*`. These show what the toolkit puts into a server's container.

The `Dockerfile`:

```dockerfile
FROM python:3.13-alpine
COPY server.py /server.py
LABEL io.docker.server.metadata='{"name":"shout","title":"Shout","description":"Returns text in upper case","tools":[{"name":"shout","description":"Return the text in upper case"},{"name":"whoami","description":"Report what the container was given"}]}'
USER nobody
ENTRYPOINT ["python", "-u", "/server.py"]
```

The label `io.docker.server.metadata` describes the server for the toolkit. It is used later, when an image is added to a profile by its name. `USER nobody` runs the server without root; `-u` makes Python's output unbuffered as a second guard.

Build it and hold a whole session with a pipe: `initialize`, the `initialized` notification, `tools/list`, one call to each tool, and a method the server does not have:

```console runnable
$ docker build -q -t lab/shout-mcp:2 .
sha256:a65948ed5b563a2d102b240db75ec2696cd321307904abf786571b1b86bb9615
$ printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"sh","version":"1"}}}' '{"jsonrpc":"2.0","method":"notifications/initialized"}' '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"shout","arguments":{"text":"hello"}}}' '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"whoami","arguments":{}}}' '{"jsonrpc":"2.0","id":5,"method":"resources/list"}' | docker run --rm -i lab/shout-mcp:2
{"jsonrpc": "2.0", "id": 1, "result": {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "shout", "version": "1.0.0"}}}
{"jsonrpc": "2.0", "id": 2, "result": {"tools": [{"name": "shout", "description": "Return the text in upper case", "inputSchema": {"type": "object", "properties": {"text": {"type": "string"}}, "required": ["text"]}}, {"name": "whoami", "description": "Report what the container was given", "inputSchema": {"type": "object", "properties": {}}}]}}
{"jsonrpc": "2.0", "id": 3, "result": {"content": [{"type": "text", "text": "HELLO"}]}}
{"jsonrpc": "2.0", "id": 4, "result": {"content": [{"type": "text", "text": "{\"prefix\": \"\", \"token_length\": 0, \"user\": 65534, \"interfaces\": [\"eth0\", \"lo\"]}"}]}}
{"jsonrpc": "2.0", "id": 5, "error": {"code": -32601, "message": "method not found"}}
```

Six messages in, five answers out: the notification got none. `-i` keeps the container's standard input open, which is all the stdio transport needs. `whoami` ran as user 65534 (`nobody`) with `eth0`, the default bridge network's interface. Every MCP client does this same exchange; the rest of this lesson is Docker managing which servers a client gets and how their containers are started.

## What Docker adds

The docs name the problem: "Each server requires separate installation and configuration for every application you use. You run untrusted code directly on your machine, manage updates manually, and troubleshoot dependency conflicts yourself" (from the docs). Docker's answer is to set servers up once and connect every client to them, around "three concepts: catalogs, profiles, and clients" (from the docs):

- **Catalogs** list the servers you can use. Docker's has more than 300.
- **Profiles** are the servers you picked for a kind of work, with their settings.
- **Clients** connect to a profile through the **MCP Gateway**, which starts each server in a container.

```diagram mcp-toolkit
```

The same features come in two front ends:

- The **MCP Toolkit** in Docker Desktop: a beta feature, turned on under **Settings** > **Beta features** > **Enable Docker MCP Toolkit**, with **Catalog**, **Profiles**, **Clients** and **OAuth** views. The docs describe the interface of Desktop 4.62 and later.
- The **`docker mcp`** CLI plugin. Desktop ships it; on a machine without Desktop it comes from the releases of `docker/mcp-gateway` on GitHub, as a single binary put into a CLI plugin folder. The sandbox has it:

```console runnable
$ docker mcp version
v0.44.1
$ docker mcp --help
Docker MCP Toolkit's CLI - Manage your MCP servers and clients.

Usage: docker mcp [OPTIONS]

Flags:
  -v, --version   Print version information and quit

Available Commands:
  catalog     Manage MCP server OCI catalogs
  client      Manage MCP clients
  feature     Manage experimental features
  gateway     Manage the MCP Server gateway
  oauth       Manage OAuth app authorizations
  profile     Manage profiles
  secret      Manage secrets in the local OS Keychain
  server      Manage servers
  template    Manage starter profile templates
  tools       Manage tools
  version     Show the version information
```

Two of these need Docker Desktop. Secrets are kept by Desktop, and OAuth sign-ins go through Desktop's socket. In the sandbox, without Desktop:

```console runnable
$ docker mcp secret ls
docker pass has not been installed
$ echo s3cr3t | docker mcp secret set LAB_TOKEN
docker pass has not been installed
$ docker mcp oauth ls
Get "http://localhost/apps": dial unix /home/learner/.docker/desktop/tools.sock: connect: no such file or directory
```

`oauth` has two more subcommands beside `ls`, and both name an app rather than a server:
`docker mcp oauth authorize <app>`, which takes `--open-browser` to open the authorization URL for
you and `--scopes` to ask for particular scopes space-separated, and
`docker mcp oauth revoke <app>` to hand the grant back. They need the same `tools.sock` that `ls`
could not find here, so they are Desktop-side commands - the browser step happens on the machine
you sit at, which is why a remote or headless host cannot complete one.

`docker pass` is the secret store's own CLI plugin, which Desktop installs. Without it, a gateway reads secrets from a file instead, as the next lesson shows. The docs also note that "MCP Gateway as part of Docker AI Governance is an invite-only feature" (from the docs); the gateway in this module is the open one in the plugin.

```quiz
id: mcp-three-concepts
question: "Docker's MCP story is \"three concepts: catalogs, profiles, and clients\". Which one does a client actually talk to, and what starts the server?"
options:
  - text: "A client connects to a profile through the MCP Gateway, and the gateway starts each server in a container"
    correct: true
  - text: "A client connects to the catalog, which runs the servers it lists"
    why: "A catalog is a list of servers you *can* use - Docker's has more than 300. It runs nothing."
  - text: "A client connects straight to each server's container, with the profile supplying the addresses"
    why: "The gateway is the single endpoint; that is what removes per-client configuration."
  - text: "A client connects to the gateway, which reads the catalog directly; profiles are only a Desktop convenience"
    why: "A profile is the chosen set of servers with their settings, and it is what the gateway serves - `--profile` is a real flag on `gateway run`."
explain: "The problem being solved, in the docs' words: \"Each server requires separate installation and configuration for every application you use. You run untrusted code directly on your machine, manage updates manually, and troubleshoot dependency conflicts yourself.\" Set the servers up once, point every client at one gateway."
```

```quiz
id: mcp-desktop-only
question: "On a host without Docker Desktop, `docker mcp secret ls` answers `docker pass has not been installed` and `docker mcp oauth ls` cannot find `~/.docker/desktop/tools.sock`. What do these two have in common?"
options:
  - text: "Both are Desktop-side: secrets live in the store Desktop installs, and OAuth goes through Desktop's socket - so a gateway here reads its secrets from a file instead"
    correct: true
  - text: "Both need the `profiles` feature enabled first"
    why: "That feature gates `docker mcp profile` and the `--profile` flag, not secrets or OAuth."
  - text: "Both need a signed-in Docker account, which the sandbox lacks"
    why: "The errors name a missing plugin and a missing socket, not authentication."
  - text: "Both are invite-only parts of Docker AI Governance"
    why: "That note is about MCP Gateway as part of AI Governance. The gateway used here is the open one in the plugin."
explain: "`docker pass` is the secret store's own CLI plugin, which Desktop installs. OAuth is Desktop-side for a more fundamental reason: `oauth authorize <app>` has `--open-browser` and `--scopes`, and the browser step happens on the machine you sit at, so a remote or headless host cannot finish one."
```

### Features behind a flag

Some parts are switched on one by one:

```console runnable
$ docker mcp feature ls
Available experimental features:

  oauth-interceptor    disabled
                       Enable GitHub OAuth flow interception for automatic authentication

  mcp-oauth-dcr        enabled
                       Enable Dynamic Client Registration (DCR) for automatic OAuth client setup

  dynamic-tools        enabled
                       Enable internal MCP management tools (mcp-find, mcp-add, mcp-remove)

  tool-name-prefix     disabled
                       Prefix all tool names with server name to avoid conflicts

  use-embeddings       disabled
                       Enable vector similarity search for find-tools (requires OPENAI_API_KEY)

  profiles             disabled
                       Enable profile management tools (docker mcp profile <subcommand>)

$ docker mcp feature enable profiles
Feature 'profiles' enabled successfully.

This feature enables profile management tools.
When enabled, the cli provides commands for managing profiles:
  - docker mcp profile <subcommand> ...

This also enables the --profile flag for the docker mcp gateway run command.
```

- **`dynamic-tools`**, on by default, gives every gateway tools that search and add servers during a conversation (the next lesson).
- **`tool-name-prefix`** puts the server's name before every tool's, for two servers that both have a tool called `search`. Its message gives the example "'search' becomes 'github:search'"; v0.44.1 joins them with two underscores: `shout__shout`, `time__get_current_time`.
- **`mcp-oauth-dcr`** lets the toolkit register itself as an OAuth client with a remote server; **`oauth-interceptor`** catches GitHub's sign-in flow.
- **`use-embeddings`** searches the catalog by meaning rather than words, and needs an OpenAI key.
- **`profiles`** is off on a new install. Turn it on first; the message says it also gates `--profile` on `gateway run`.

```quiz
id: mcp-feature-flags
question: "`docker mcp profile ls` is not available on a fresh install. What turns it on, and what else does that change?"
options:
  - text: "`docker mcp feature enable profiles`, which also enables the `--profile` flag on `docker mcp gateway run`"
    correct: true
  - text: "Nothing: profiles are Desktop-only and the CLI never has them"
    why: "The feature message describes exactly the CLI commands it adds."
  - text: "Enabling `dynamic-tools`, which brings the management commands with it"
    why: "`dynamic-tools` is already on by default and adds in-conversation tools - mcp-find, mcp-add, mcp-remove - not the profile commands."
  - text: "Signing in, since profiles are stored in your Docker account"
    why: "The gate is a local experimental feature flag."
explain: "`docker mcp feature ls` lists the switches with their state. One of them is a good example of documentation drifting from a build: `tool-name-prefix`'s own message promises \"'search' becomes 'github:search'\", while v0.44.1 actually joins them with two underscores, as `shout__shout` and `time__get_current_time`."
```

## The Docker MCP Catalog

The catalog "is a curated collection of verified MCP servers, packaged as Docker images and distributed through Docker Hub" (from the docs). It includes, from the docs:

- **Verified servers**, "versioned with full provenance and SBOM metadata".
- **Partner tools** from companies such as New Relic, Stripe and Grafana.
- **Docker-built servers**: local servers "built and digitally signed by Docker".
- **Remote services**: cloud-hosted servers such as GitHub, Notion and Linear.

**Local** servers run as containers on your machine: "They work offline once downloaded and offer predictable performance and complete data privacy." **Remote** servers "run on the provider's infrastructure", and many sign in with OAuth, which the toolkit handles in your browser (from the docs). Browse it at hub.docker.com/mcp or in Desktop's **Catalog** view.

For the CLI, the catalog is itself an artifact in a registry, `mcp/docker-mcp-catalog`. A new install has none:

```console runnable
$ docker mcp catalog list
No catalogs found. Use `docker mcp catalog create` or `docker mcp catalog pull <oci-reference>` to create a catalog.
$ time docker mcp catalog pull mcp/docker-mcp-catalog
Catalog mcp/docker-mcp-catalog:latest pulled

real	0m2.911s
user	0m0.311s
sys	0m0.207s
$ docker mcp catalog list
Reference | Digest | Title
mcp/docker-mcp-catalog:latest	| 68b8daf2710e7af5f05b4c0a03c46a0f8fefee7b05d73bc488c00933c803bd62	| Docker MCP Catalog
$ docker mcp catalog show mcp/docker-mcp-catalog --format json | jq -c 'keys'
["digest","ref","servers","source","title"]
$ docker mcp catalog show mcp/docker-mcp-catalog --format json | jq '.servers | length'
314
```

Three seconds, because a catalog is one JSON document, not images: no server is downloaded yet. The digest identifies this version of the catalog. `show` prints it all; `--format` takes `json`, `yaml` or `human`, and `--yq` runs a yq expression on it:

```console runnable
$ docker mcp catalog show mcp/docker-mcp-catalog --yq '.servers[] | select(.snapshot.server.name == "time") | .snapshot.server.tools[].name'
convert_time
get_current_time
```

`server ls` lists every server, `server inspect` shows one:

```console runnable
$ docker mcp catalog server ls mcp/docker-mcp-catalog
Catalog: mcp/docker-mcp-catalog:latest
Title: Docker MCP Catalog
Servers (314):

  SQLite
    Title: SQLite (Archived)
    Description: Database interaction and business intelligence capabilities.
    Type: image
    Image: mcp/sqlite@sha256:efbc05ccace18df122f26b674bd1730c76ece716551df2b3961d519909c34696
    Tools: 6

  airtable-mcp-server
    Title: Airtable
…
$ docker mcp catalog server inspect mcp/docker-mcp-catalog time
type: image
image: mcp/time@sha256:9c46a918633fb474bf8035e3ee90ebac6bcf2b18ccb00679ac4c179cba0ebfcf
snapshot:
  server:
    name: time
    type: server
    image: mcp/time@sha256:9c46a918633fb474bf8035e3ee90ebac6bcf2b18ccb00679ac4c179cba0ebfcf
    description: Time and timezone conversion capabilities.
    title: Time (Reference)
    icon: https://avatars.githubusercontent.com/u/182288589?s=200&v=4
    readme: https://desktop.docker.com/mcp/catalog/v3/readme/time.md
    remote: {}
    tools:
    - name: convert_time
      description: Convert time between timezones
      arguments:
      - name: source_timezone
        type: string
        desc: Source IANA timezone name (e.g., 'America/New_York', 'Europe/London'). Use 'UTC' as local timezone if no source timezone provided by the user.
      - name: target_timezone
        type: string
        desc: Target IANA timezone name (e.g., 'Asia/Tokyo', 'America/San_Francisco'). Use 'UTC' as local timezone if no target timezone provided by the user.
      - name: time
        type: string
        desc: Time to convert in 24-hour format (HH:MM)
    - name: get_current_time
      description: Get current time in a specific timezones
      arguments:
      - name: timezone
        type: string
        desc: IANA timezone name (e.g., 'America/New_York', 'Europe/London'). Use 'UTC' as local timezone if no timezone provided by the user.
    metadata:
      pulls: 970938
      stars: 9
      githubStars: 90640
      category: devops
      tags:
      - time
      - devops
      license: Other
      owner: modelcontextprotocol
readmeContent: "# Time (Reference) MCP Server\n\nTime and timezone conversion capabilities.\n\n…
```

(The list is cut after the second server; the readme is cut after its first lines.) Field by field:

- **`type: image`**: a local server, run from an image. A remote server has its address under `remote` instead.
- **`image`** is pinned by digest, so everyone with this version of the catalog runs the same bytes.
- **`snapshot.server`** is what the catalog knows without running the server: the name used in references (`time`), a title, description, icon and readme.
- **`tools`** lists the tools and their arguments. A client can show these before a server ever starts.
- **`metadata`**: Docker Hub pulls and stars, the GitHub stars of the source, a category, tags, a license and the owner.

The name, `time`, is the **server ID**. The docs: "The name (for example, `playwright` or `github-official`) is the server ID to use in `catalog://` URIs" (from the docs).

`show` also takes `--pull` with `missing`, `never` (the default), `always`, `initial`, `exists` or a duration such as `1d`, meaning "pull again if the copy is older than this". The FAQ's advice for a catalog that is missing remote servers is `docker mcp catalog update`; v0.44.1 has no such subcommand and prints the `catalog` help. Pulling again does the update:

```console runnable
$ docker mcp catalog update
Docker MCP Toolkit's CLI - Manage your MCP servers and clients.

Usage: docker mcp catalog

Available Commands:
…
```

### How a server gets in, and how far to trust it

Servers are proposed as pull requests to `github.com/docker/mcp-registry`; once one is approved, the server "is available within 24 hours" in Desktop, the catalog and, for servers Docker builds, Docker Hub's `mcp` namespace (from the docs). From the FAQ, each Docker-built server carries a build attestation (built on Docker Build Cloud), source provenance and signed SBOMs, and a third-party server is pulled and built in a throwaway environment, tested for initialization and checked that its tools can be listed. The FAQ is also plain about the limits: "Docker's security measures currently represent a best-effort approach" (from the docs). The gateway checks the signatures of `mcp/` images before it runs them, as the next sections show.

### Where the state lives

```console runnable
$ ls -la ~/.docker/mcp
total 9628
drwxr-xr-x 3 learner learner    4096 Sep 29 02:34 .
drwxr-xr-x 8 learner learner    4096 Sep 29 02:33 ..
-rw------- 1 learner learner       0 Sep 29 02:33 .mcp-toolkit-migration.lock
drwxr-xr-x 2 learner learner    4096 Sep 29 02:34 catalogs
-rw-r--r-- 1 learner learner       0 Sep 29 02:33 config.yaml
-rw-r--r-- 1 learner learner 9842688 Sep 29 02:34 mcp-toolkit.db
-rw-r--r-- 1 learner learner       0 Sep 29 02:33 registry.yaml
-rw-r--r-- 1 learner learner       0 Sep 29 02:33 tools.yaml
```

- **`mcp-toolkit.db`** is an SQLite database (its first bytes read `SQLite format 3`) holding catalogs and profiles. It was 45 056 bytes on a new install and 4 943 872 after the one catalog pull; this listing is later, with more catalogs.
- **`catalogs/`** is where catalog and server files go; `file://` references must point inside it.
- **`config.yaml`**, **`registry.yaml`** and **`tools.yaml`** are the older, file-based setup: server settings, enabled servers and enabled tools. A gateway started without a profile reads them (the next lesson).
- **`.mcp-toolkit-migration.lock`** is a lock for the one-time move of an older setup into profiles.

## Profiles

"A profile is a named collection of MCP servers with their configurations and settings" (from the docs). The docs' picture: the catalog is a library of tools, profiles are "your toolboxes organized for different jobs". A "web-dev" profile might hold GitHub and Playwright; a "data-analysis" profile, spreadsheet and visualization servers.

When no profile is named, "Docker MCP uses a profile named `default`, or an empty configuration if a `default` profile does not exist" (from the docs), and an upgrade from an older toolkit moves the old setup into `default`.

### Creating one

```console runnable
$ docker mcp profile create --name 'Lab tools' --server catalog://mcp/docker-mcp-catalog/time
Created profile lab_tools with 1 servers
$ docker mcp profile remove lab-tools
profile lab-tools not found
```

The ID is made from the name: lower case, with `_` for the space, not `-`. Scripts should set it with `--id` rather than guess. Other flags of `create`: `--from-template` (below) and `--connect <client>`, which connects clients at the same time.

A server is named by a URI (the table is from the docs):

| Format | Source |
| --- | --- |
| `catalog://<catalog-ref>/<server-id>` | An OCI catalog |
| `docker://<image>:<tag>` | A Docker image |
| `https://<url>/v0/servers/<uuid>` | The MCP community registry |
| `file://<path>` | A local YAML or JSON file |

`catalog://mcp/docker-mcp-catalog/time` is the catalog `mcp/docker-mcp-catalog` and the server ID `time`. Several servers from one catalog can be joined with `+`: `catalog://mcp/docker-mcp-catalog/github+obsidian` (from the command's help).

```console runnable
$ docker mcp profile show lab_tools
version: 1
id: lab_tools
name: Lab tools
servers:
    - type: image
      secrets: default
      image: mcp/time@sha256:9c46a918633fb474bf8035e3ee90ebac6bcf2b18ccb00679ac4c179cba0ebfcf
      catalog_ref: mcp/docker-mcp-catalog:latest
      snapshot:
        server:
            name: time
            type: server
            image: mcp/time@sha256:9c46a918633fb474bf8035e3ee90ebac6bcf2b18ccb00679ac4c179cba0ebfcf
            description: Time and timezone conversion capabilities.
            title: Time (Reference)
            icon: https://avatars.githubusercontent.com/u/182288589?s=200&v=4
            readme: https://desktop.docker.com/mcp/catalog/v3/readme/time.md
            remote: {}
            tools:
                - name: convert_time
…
            metadata:
                pulls: 970938
…
secrets:
    default:
        provider: docker-desktop-store
```

(The tool arguments and metadata are cut; they are the catalog's.) What a profile records:

- **`version`**, **`id`**, **`name`**.
- For each server: its **`type`**, the **`image`** by digest, the **`catalog_ref`** it came from, and a **`snapshot`**, a copy of the catalog's entry. The profile keeps its own copy, with the image digest.
- **`secrets: default`** names the secrets provider for the server, defined at the bottom: **`docker-desktop-store`**, Desktop's store.

In JSON the field names change case: `catalog_ref` in YAML is `catalogRef` in JSON. A `jq` filter written from the YAML finds nothing:

```console runnable
$ docker mcp profile show lab_tools --format json | jq -c '{id, name, servers: [.servers[] | {type, image, catalog_ref, secrets}]}'
{"id":"lab_tools","name":"Lab tools","servers":[{"type":"image","image":"mcp/time@sha256:9c46a918633fb474bf8035e3ee90ebac6bcf2b18ccb00679ac4c179cba0ebfcf","catalog_ref":null,"secrets":"default"}]}
```

`--yq` works on the YAML names: `docker mcp profile show lab_tools --yq '.servers[].snapshot.server.tools[].name'` prints `convert_time` and `get_current_time`.

### Trying a profile from the terminal

`docker mcp tools` starts a gateway for one command and talks to it as a client would. `--gateway-arg=` passes a flag to that gateway:

```console runnable
$ docker mcp tools ls --gateway-arg=--profile=lab_tools
10 tools:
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
Tip: For tool details, use docker mcp tools inspect <tool-name>. To test the tool, use docker mcp tools call <tool-name>
$ docker mcp tools count --gateway-arg=--profile=lab_tools
10 tools
Tip: To see all available tools, use docker mcp tools ls
$ docker mcp tools inspect get_current_time --gateway-arg=--profile=lab_tools
Name: get_current_time
Description: Get current time in a specific timezones
Input schema: Complex schema (detailed inspection not yet implemented)
$ docker mcp tools call get_current_time timezone=Asia/Tokyo --gateway-arg=--profile=lab_tools
Tool call took: 1.050346709s
{
  "timezone": "Asia/Tokyo",
  "datetime": "2026-09-29T09:59:32+09:00",
  "is_dst": false
}
```

Two tools come from `time`; the other eight are the gateway's own, the `dynamic-tools` feature. `call` takes arguments as `name=value` pairs.

What happened underneath shows with `gateway run --dry-run`, which starts the gateway, lists the tools and stops before serving anyone. The first run on a new machine:

```console runnable
$ docker mcp gateway run --profile lab_tools --dry-run
- Reading profile configuration...
Warning: Failed to fetch secrets from secrets engine: secrets engine is not available: unavailable: dial unix /home/learner/.cache/docker-secrets-engine/engine.sock: connect: no such file or directory
  - Loading 1 catalog(s) for dynamic tools
    - Processing catalog 'mcp/docker-mcp-catalog:latest' with 314 servers
  - Total servers loaded from all catalogs: 314
- Configuration read in 162.638458ms
- Using images:
  - mcp/time@sha256:9c46a918633fb474bf8035e3ee90ebac6bcf2b18ccb00679ac4c179cba0ebfcf
- Verifying images [mcp/time]
> Images verified in 2.657821168s
> Images pulled in 29.063540514s
- Those servers are enabled: time
- Listing MCP tools...
  - Running mcp/time with [run --rm -i --init --security-opt no-new-privileges --cpus 1 --memory 2Gb --pull never -l docker-mcp=true -l docker-mcp-tool-type=mcp -l docker-mcp-name=time -l docker-mcp-transport=stdio]
  > time: (2 tools)
> 2 tools listed in 1.437258084s
- Adding internal tools (dynamic-tools feature enabled)
  > mcp-find: tool for finding MCP servers in the catalog
  > mcp-add: tool for adding MCP servers to the registry
  > mcp-remove: tool for removing MCP servers from the registry
  > code-mode: write code that calls other MCPs directly
  > mcp-exec: execute tools that exist in the current session
  > mcp-config-set: tool for setting configuration values for MCP servers
  > mcp-create-profile: tool for creating or updating profiles with current gateway state
  > mcp-activate-profile: tool for activating saved profiles
  > mcp-discover: prompt for learning about dynamic server management
- Starting OAuth provider loops...
! invalid config: empty credsStore
! No credential helper found
! Install a credential helper from: https://github.com/docker/docker-credential-helpers
! Then configure Docker to use it (see repo for platform-specific instructions)
- Using credential helper: docker-credential-notfound
- Watching for configuration updates...
> Initialized in 33.343626807s
Dry run mode enabled, not starting the server.
> Stop watching for updates
```

Line by line:

- **The secrets engine warning**: the gateway asks Desktop's secrets engine first. Without Desktop there is none, which is harmless here because `time` needs no secret.
- **Loading catalogs for dynamic tools**: `mcp-find` searches these 314 servers.
- **Using images, Verifying images**: the gateway checks the signature of each `mcp/` image before running it. `--verify-signatures` is on by default.
- **Images pulled in 29 s**: `mcp/time` is 360 MB. A later run found it in the Engine: `Images verified in 1.383381125s`, `Images pulled in 28.681625ms`.
- **`Running mcp/time with [run …]`**: the `docker run` flags every server gets:
  - `--rm -i`: removed when it exits, standard input open for stdio.
  - `--init`: a small init process as PID 1, which forwards signals and reaps children.
  - `--security-opt no-new-privileges`: no gaining privileges through setuid binaries.
  - `--cpus 1 --memory 2Gb`: one CPU and 2 GB, changed with the gateway's `--cpus` and `--memory`.
  - `--pull never`: the gateway pulled already.
  - `-l docker-mcp=…`: labels that mark the container as the gateway's, with the server's name and transport.
- **`time: (2 tools)`**: the gateway ran the server, sent `initialize` and `tools/list`, and let it exit. By default a server runs only while it is needed.
- **The credential helper lines**: for OAuth, the gateway looks for a Docker credential helper. The sandbox has none; Desktop sets one up.
- **Watching for configuration updates**: a running gateway reloads when the profile changes (`--watch`, on by default).

These are the docs' "active security" measures made concrete: "MCP tools are run in their own container. They are restricted to 1 CPU", "limited to 2 GB", and "By default, MCP Servers have no access to the host filesystem" (from the docs): no volume is mounted unless a server's entry asks for one.

### An image as a server

`docker://` adds an image by its name. The toolkit reads the image's `io.docker.server.metadata` label for the snapshot:

```console runnable
$ docker mcp profile create --name shouty --server docker://lab/shout-mcp:2
Created profile shouty with 1 servers
$ docker mcp profile show shouty
version: 1
id: shouty
name: shouty
servers:
    - type: image
      secrets: default
      image: lab/shout-mcp:2
      snapshot:
        server:
            name: shout
            type: server
            image: lab/shout-mcp:2
            description: Returns text in upper case
            title: Shout
            remote: {}
            tools:
                - name: shout
                  description: Return the text in upper case
                - name: whoami
                  description: Report what the container was given
secrets:
    default:
        provider: docker-desktop-store

$ docker mcp tools call shout text='docker mcp' --gateway-arg=--profile=shouty
Tool call took: 497.934833ms
DOCKER MCP
$ docker mcp tools call whoami --gateway-arg=--profile=shouty
{"prefix": "", "token_length": 0, "user": 65534, "interfaces": ["eth0", "lo"]}
```

A local tag is kept as it is, not turned into a digest. The label gave the name, title, description and tool list. With `docker://`, the server gets the gateway's defaults and nothing else: a network (`eth0`), no variables. Settings, secrets and network rules need an entry file.

### A server from an entry file

An entry file describes a server the way a catalog does. `~/.docker/mcp/catalogs/shout.yaml`:

```yaml
name: shout
title: Shout
type: server
description: Returns text in upper case
image: lab/shout-mcp:2
disableNetwork: true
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

- **`name`** is the server ID; **`type: server`** and **`image`** say what to run.
- **`disableNetwork: true`** starts the container with no network.
- **`env`** sets variables in the container. `{{shout.prefix}}` is a template: the value comes from the profile's configuration of the server `shout`, key `prefix`.
- **`config`** declares that configuration: an object named after the server, with a string property `prefix`. Desktop builds its settings form from this schema.

The file must be under `~/.docker/mcp/catalogs`:

```console runnable
$ docker mcp profile server add lab_tools --server file:///home/learner/dm/shout/shout-entry.yaml
invalid server value: local file path must resolve within Docker MCP catalogs directory
$ docker mcp profile server add lab_tools --server file://shout.yaml
Added 1 server(s) to profile lab_tools
$ docker mcp profile server ls --filter profile=lab_tools
PROFILE   | TYPE  | IDENTIFIER
lab_tools | image | shout     
lab_tools | image | time      
$ docker mcp tools call whoami --gateway-arg=--profile=lab_tools
Tool call took: 392.13425ms
{"prefix": "", "token_length": 0, "user": 65534, "interfaces": ["lo"]}
```

A relative `file://` path is resolved inside that folder. Now the server has only `lo`: `disableNetwork` became `--network none` on its `docker run` (the dry run shows it: `… -l docker-mcp-transport=stdio --network none`). The prefix is empty because nothing is configured yet.

### Configuring a server

`profile config` sets, reads and deletes configuration as `<server-id>.<key>=<value>`:

```console runnable
$ docker mcp profile config lab_tools --set 'shout.prefix=LAB: '
shout.prefix=LAB: 
$ docker mcp profile config lab_tools --get-all
shout.prefix=LAB: 
$ docker mcp profile config lab_tools --get-all --format json
{
  "shout.prefix": "LAB: "
}
$ docker mcp tools call shout text=hi --gateway-arg=--profile=lab_tools
Tool call took: 313.653458ms
LAB: HI
$ docker mcp profile show lab_tools --yq '.servers[] | select(.snapshot.server.name == "shout") | {"config": .config, "image": .image}'
config:
  prefix: 'LAB: '
image: lab/shout-mcp:2
```

The value is stored in the profile, under the server.

and the gateway now runs the server with `… --network none -e SHOUT_PREFIX`: the variable's name on the command line, its value handed to the container by the gateway, not written into the arguments. `--get <key>` reads one value and `--del <key>` removes it. A `--set` value may be JSON, for numbers, booleans, lists and objects. Which keys a server takes is up to the server: "Check the server's documentation or its entry in Docker Desktop under **MCP Toolkit** > **Catalog** > **Configuration**" (from the docs).

### Allowing only some tools

Every tool an agent can see is one it may call, and each tool's description takes room in the model's context. `profile tools` keeps an allowlist per server, with tools named `<server>.<tool>`:

```console runnable
$ docker mcp profile tools lab_tools --disable time.convert_time
Updated profile lab_tools: 0 tool(s) enabled, 1 tool(s) disabled
$ docker mcp profile show lab_tools --format json | jq -c '.servers[] | {name: .snapshot.server.name, tools}'
{"name":"time","tools":["get_current_time"]}
{"name":"shout","tools":null}
$ docker mcp tools count --gateway-arg=--profile=lab_tools
11 tools
$ docker mcp profile tools lab_tools --enable-all time
Enabled all tools for 1 server(s) in profile lab_tools
$ docker mcp profile show lab_tools --format json | jq -c '.servers[] | {name: .snapshot.server.name, tools}'
{"name":"time","tools":null}
{"name":"shout","tools":null}
```

`tools: null` means all of the server's tools. Disabling one turns the list into the tools that are left, here `get_current_time`. Eleven tools: one from `time`, two from `shout`, eight of the gateway's. `--enable` adds one tool, `--disable-all` hides a server's tools while keeping the server. In Desktop, a profile's **Tools** view does the same.

`profile server remove lab_tools --name shout` takes a server out; `profile remove <id>` deletes the whole profile, which the docs warn "can't be undone".

## Sharing profiles

### As a file

`export` writes the profile as JSON and `import` reads it back, for a profile kept in a repository next to the code (the docs suggest `.docker/mcp-profile.json`):

```console runnable
$ docker mcp profile export lab_tools /home/learner/dm/lab_tools.json && jq -c 'keys, [.servers[] | keys]' /home/learner/dm/lab_tools.json
Exported profile lab_tools to /home/learner/dm/lab_tools.json
["id","name","secrets","servers","version"]
[["catalogRef","image","secrets","snapshot","tools","type"],["config","image","secrets","snapshot","tools","type"]]
$ jq -c '.servers[] | {name: .snapshot.server.name, config}' /home/learner/dm/lab_tools.json
{"name":"time","config":null}
{"name":"shout","config":{"prefix":"LAB: "}}
$ docker mcp profile import /home/learner/dm/lab_tools.json
Imported profile lab_tools
```

The server configuration travels with the file. An import onto an ID that already exists went through without a prompt.

### Through a registry

`push` sends a profile to any OCI registry as an artifact, `pull` brings it back:

```console runnable
$ docker mcp profile push lab_tools localhost:5000/lab/profiles/lab_tools:v1
Pushed profile to localhost:5000/lab/profiles/lab_tools:v1@sha256:3bcdcd61dcde66f6201072db9c9c3c002dbb32c428fd75fac1afeb850808fd5c
$ crane manifest --insecure localhost:5000/lab/profiles/lab_tools:v1 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/vnd.docker.mcp.profile.v1+json",
  "config": {
    "mediaType": "application/vnd.oci.empty.v1+json",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2
  },
  "layers": [
    {
      "mediaType": "application/json",
      "digest": "sha256:8425e1f74967dda5e6c92e892d2115656665f7152e8ccd6bec4ebf0f272cd4c4",
      "size": 2427
    }
  ]
}
```

- **`artifactType`** says what this is: an MCP profile, version 1.
- **`config`** is the OCI empty descriptor: the two bytes `{}`, the same digest in every such artifact.
- The one **layer** is the profile as JSON, 2427 bytes. The server images are not in it; a gateway pulls them when it first runs the profile.

```console runnable
$ crane blob --insecure localhost:5000/lab/profiles/lab_tools@sha256:8425e1f74967dda5e6c92e892d2115656665f7152e8ccd6bec4ebf0f272cd4c4 | jq -c 'keys, .id, .name, [.servers[].snapshot.server.name], (.servers[] | select(.snapshot.server.name == "shout") | .config)'
["id","name","secrets","servers","version"]
"lab_tools"
"Lab tools"
["time","shout"]
{"prefix":"LAB: "}
$ docker mcp profile remove lab_tools && docker mcp profile pull localhost:5000/lab/profiles/lab_tools:v1 && docker mcp profile list
Removed profile lab_tools
Profile Lab tools imported as lab_tools
ID	Name
----	----
lab_tools	Lab tools
$ docker mcp profile config lab_tools --get-all
shout.prefix=LAB: 
```

The layer is the exported JSON, configuration included. What does not travel: "Credentials are not included for security reasons. Team members configure authentication credentials separately after pulling" (from the docs). The docs' team workflow: build and test a profile, push it with a version tag, share the reference, and each member pulls it and signs in to what needs OAuth.

### Starter templates

Templates are ready-made profiles:

```console runnable
$ docker mcp template list
ID	Title	Servers	Description
----	----	----	----
ai-coding	AI coding	context7, sequentialthinking	Write code faster with Context7 for codebase awareness and Sequential Thinking for structured problem-solving.
dev-workflow	Dev workflow	github-official, atlassian-remote	Automate your development cycle: open issues, write code, and update tickets with GitHub and Atlassian.
terminal-control	Terminal control	desktop-commander, filesystem	Run commands and scripts, manage files, and control your system directly from your AI client.
$ docker mcp template use ai-coding --name 'AI coding'
Pulling Docker MCP catalog...
Catalog mcp/docker-mcp-catalog:latest pulled
Created profile ai_coding with 2 servers
$ docker mcp profile list
ID	Name
----	----
lab_tools	Lab tools
ai_coding	AI coding
```

`template use` pulls the Docker catalog again first, so its servers are current. `profile create --from-template ai-coding` does the same.

## Custom catalogs

A custom catalog is a list of servers of your own choosing. From the docs, teams make one to:

- restrict which servers the organization approves;
- add private servers next to public ones;
- control which versions are used;
- limit what agents can discover with Dynamic MCP, whose `mcp-find` searches only the gateway's catalogs.

Catalogs are named by OCI references and are built with the CLI. There are two ways.

**Start from Docker's and edit it.** `catalog tag` copies a catalog under a new reference; `catalog server remove` and `add` edit the copy:

```console runnable
$ docker mcp catalog tag mcp/docker-mcp-catalog localhost:5000/lab/company:1
Tagged catalog mcp/docker-mcp-catalog:latest as localhost:5000/lab/company:1
$ docker mcp catalog server remove localhost:5000/lab/company:1 --name SQLite
Removed 1 server(s) from catalog 'localhost:5000/lab/company:1'
$ docker mcp catalog server add localhost:5000/lab/company:1 --server docker://lab/shout-mcp:2
Added 1 server(s) to catalog 'localhost:5000/lab/company:1'
$ docker mcp catalog show localhost:5000/lab/company:1 --format json | jq '.servers | length'
314
$ docker mcp catalog list
Reference | Digest | Title
localhost:5000/lab/company:1	| d781814e5d8f07788ffa3c34f53c939fe10ead9c6ab1414dabdb0570be61c422	| Docker MCP Catalog
mcp/docker-mcp-catalog:latest	| 68b8daf2710e7af5f05b4c0a03c46a0f8fefee7b05d73bc488c00933c803bd62	| Docker MCP Catalog
```

One out, one in: still 314. The copy keeps the original's title. Right after `tag` its digest was the original's, `68b8daf2…`; the edits gave it a new one. Nothing has reached the registry yet: `crane manifest` on the reference answers `MANIFEST_UNKNOWN`, because `tag` and the edits work on the local copy.

**Build one from scratch** with `catalog create`, from server references or from a profile:

```console runnable
$ docker mcp catalog create localhost:5000/lab/catalog:1 --title 'Lab catalog' --server docker://lab/shout-mcp:2 --server catalog://mcp/docker-mcp-catalog/time
Catalog localhost:5000/lab/catalog:1 created
$ docker mcp catalog server ls localhost:5000/lab/catalog:1
Catalog: localhost:5000/lab/catalog:1
Title: Lab catalog
Servers (2):

  shout
    Title: Shout
    Description: Returns text in upper case
    Type: image
    Image: lab/shout-mcp:2
    Tools: 2

  time
    Title: Time (Reference)
    Description: Time and timezone conversion capabilities.
    Type: image
    Image: mcp/time@sha256:9c46a918633fb474bf8035e3ee90ebac6bcf2b18ccb00679ac4c179cba0ebfcf
    Tools: 2

$ docker mcp catalog create localhost:5000/lab/team:1 --from-profile lab_tools --title 'Team tools'
Catalog localhost:5000/lab/team:1 created
$ docker mcp catalog server ls localhost:5000/lab/team:1
Catalog: localhost:5000/lab/team:1
Title: Team tools
Servers (2):

  shout
    Title: Shout
    Description: Returns text in upper case
    Type: image
    Image: lab/shout-mcp:2

  time
…
```

From the profile, `shout` has no `Tools:` line: its entry file lists no tools, and the label is read only for `docker://`. `create` also takes `--from-legacy-catalog <url>` (the JSON catalogs of older Desktop versions) and `--from-community-registry <hostname>` with `--exclude <name>`, which imports the servers of an MCP community registry such as `registry.modelcontextprotocol.io`.

**Distribute it** with `push`; teammates `pull` it, or import it in Desktop under **Catalog** > **Import catalog**:

```console runnable
$ docker mcp catalog push localhost:5000/lab/catalog:1
Pushed catalog to localhost:5000/lab/catalog:1@sha256:133327523f2f1877371101425815a0ec82130030466219f8ea0cc4246fce6cf6
$ crane manifest --insecure localhost:5000/lab/catalog:1 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/vnd.docker.mcp.catalog.v1+json",
  "config": {
    "mediaType": "application/vnd.oci.empty.v1+json",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2
  },
  "layers": [
    {
      "mediaType": "application/json",
      "digest": "sha256:d3974fe8dda663a4d9441914e29874582c715cb1001b93f5ff506768b9b65809",
      "size": 2317
    }
  ]
}
$ docker mcp catalog remove localhost:5000/lab/team:1 && docker mcp catalog pull localhost:5000/lab/team:1 && docker mcp catalog list
Removed catalog localhost:5000/lab/team:1
Catalog localhost:5000/lab/team:1 pulled
Reference | Digest | Title
localhost:5000/lab/team:1	| 3d8938de58f82029a305bec83faa8992313f1486836694e8d1feddcaf3166c03	| Team tools
mcp/docker-mcp-catalog:latest	| 68b8daf2710e7af5f05b4c0a03c46a0f8fefee7b05d73bc488c00933c803bd62	| Docker MCP Catalog
```

(The `team` catalog was pushed the same way before the round trip.) The same shape as a profile: an empty config and one JSON layer, `{"servers": [...], "title": ...}`, with an `artifactType` of its own. `catalog tag` also makes versions: `docker mcp catalog tag mcp/my-catalog:v1 mcp/my-catalog:v2` (from the command's help).

**Use it.** Servers in a custom catalog are added like any other, with `catalog://<catalog-ref>/<server-id>`. A gateway for that profile then searches both catalogs with its dynamic tools:

```console runnable
$ docker mcp profile create --name team --server catalog://localhost:5000/lab/team:1/shout
Created profile team with 1 servers
$ docker mcp gateway run --profile team --dry-run
- Reading profile configuration...
…
  - Loading 2 catalog(s) for dynamic tools
    - Processing catalog 'localhost:5000/lab/team:1' with 2 servers
    - Processing catalog 'mcp/docker-mcp-catalog:latest' with 314 servers
  - Total servers loaded from all catalogs: 315
…
- Those servers are enabled: shout
…
> 2 tools listed in 606.998333ms
```

(315: `shout` is in both.) The docs also show `docker mcp gateway run --catalog <oci-reference>`. In v0.44.1 that flag reads a catalog *file*; given the reference, the gateway enabled `shout` and found nothing to run:

```console runnable
$ docker mcp gateway run --catalog localhost:5000/lab/team:1 --servers shout --dry-run
- Reading configuration...
  - Reading catalog from [localhost:5000/lab/team:1]
…
- Those servers are enabled: shout
- Listing MCP tools...
> 0 tools listed in 39.334µs
…
```

No error, zero tools. Reach a pulled catalog's servers through a profile; catalog files for `--catalog` are in the next lesson.

## Connecting clients

In Desktop, **MCP Toolkit** > **Clients** lists the supported applications with a **Connect** button each. The CLI's `client connect` writes the same configuration. Without `--global` it writes the project's file, and the project is the Git repository you are in:

```console runnable
$ docker mcp client connect vscode --profile lab_tools
could not find root project root (use --global flag to update global configuration)
```

Inside a repository:

```console runnable
$ docker mcp client connect claude-code --profile lab_tools; cat .mcp.json
=== Project-wide MCP Configurations (/home/learner/dm/proj2) ===
 ● claude-code: connected
   MCP_DOCKER: Docker MCP Catalog (gateway server) (stdio)
 ● crush: disconnected
 ● cursor: no mcp configured
 ● kiro: no mcp configured
 ● vscode: no mcp configured
You might have to restart 'claude-code'.
Tip: Your client is now connected! Use docker mcp tools ls to see your available tools

{"mcpServers":{"MCP_DOCKER":{"command":"docker","args":["mcp","gateway","run","--profile","lab_tools"],"type":"stdio"}}}
$ docker mcp client connect cursor --profile lab_tools; cat .cursor/mcp.json
…
{"mcpServers":{"MCP_DOCKER":{"command":"docker","args":["mcp","gateway","run","--profile","lab_tools"]}}}
$ docker mcp client connect vscode --profile lab_tools; cat .vscode/mcp.json
…
{"servers":{"MCP_DOCKER":{"command":"docker","args":["mcp","gateway","run","--profile","lab_tools"],"type":"stdio"}}}
```

(The status list is repeated after each connect; the dots are green or red in a terminal.) Every client gets the same thing: one MCP server named **`MCP_DOCKER`** whose command is `docker mcp gateway run --profile lab_tools`, over stdio. Only the file and its shape differ: `.mcp.json` for Claude Code, `.cursor/mcp.json` for Cursor, `.vscode/mcp.json` with `servers` for VS Code. The client starts the gateway when it starts, and the gateway starts the profile's servers.

**connected** means the client's file in this project has `MCP_DOCKER`; the others show **disconnected** or **no mcp configured**. `client disconnect <client>` removes the entry and leaves the file with an empty list: `{"mcpServers":{}}`, or `{"servers":{}}` for VS Code. The supported clients in v0.44.1: claude-code, claude-desktop, cline, codex, continue, crush, cursor, gemini, goose, gordon, kiro, lmstudio, opencode, sema4, vscode and zed. `--global` works on the system-wide configuration instead; `client ls --global` prints it under `=== System-wide MCP Configurations ===`.

A project file names a profile on this machine, so the docs advise keeping it out of Git: `echo ".vscode/mcp.json" >> .gitignore`.

Any other client works with the same entry written by hand. The docs' generic one:

```json
{
  "servers": {
    "MCP_DOCKER": {
      "command": "docker",
      "args": ["mcp", "gateway", "run", "--profile", "web-dev"],
      "type": "stdio"
    }
  }
}
```

and Claude Desktop's, with `mcpServers` and no `type`. The docs' note for Mistral Vibe applies to any client with a start-up timeout: the gateway "takes approximately 15-25 seconds to start", so give it 60 seconds rather than a default of 10 (from the docs).

To check a connection, each client has its own way; for Claude Code, from the docs:

```console runnable
$ claude mcp list
Checking MCP server health...
MCP_DOCKER: docker mcp gateway run - ✓ Connected
```

## Credentials

- **OAuth**: for remote servers such as GitHub or Notion, you authorize in the browser from the server's **Configuration** tab in Desktop, and revoke in the **OAuth** view or with `docker mcp oauth revoke <app>`. "OAuth credentials are shared across all profiles" (from the docs): to use two GitHub accounts in two profiles, revoke and authorize again when switching.
- **Secrets** such as API keys: stored "securely in the Docker Desktop VM" since Desktop 4.43, managed with `docker mcp secret ls`, `set` and `rm` (from the docs).
- **Removing a server does not remove its credentials.** The FAQ: "Even if the container is deleted, credentials remain stored until you remove them manually" (from the docs).
- **Sharing leaves them behind.** Neither a pushed profile nor an exported one contains credentials.

```quiz
id: pulled-profile
question: "A teammate runs `docker mcp profile pull` on a profile you pushed, which has the GitHub server (signed in with OAuth) and a server with `prefix` set in its configuration. What do they get?"
options:
  - text: "The servers, pinned as in your profile, with their configuration and tool allowlist, but no credentials"
    correct: true
  - text: "Everything, including your GitHub sign-in, so it works at once"
    why: "Credentials are never part of a shared profile; they sign in themselves."
  - text: "Only the server names, resolved against their own copy of the Docker catalog"
    why: "The profile carries each server's snapshot and image digest, not only its name."
  - text: "The server images as well, since the profile is an OCI artifact"
    why: "The artifact is one JSON layer; the images are pulled when a gateway first runs the profile."
explain: "The layer is the exported profile: snapshots, config and tool lists. Credentials stay on the machine that has them."
```

```quiz
id: entry-file
question: "`docker mcp profile server add dev --server file:///srv/mcp/shout.yaml` fails with \"local file path must resolve within Docker MCP catalogs directory\". What fixes it?"
options:
  - text: "Put the file in ~/.docker/mcp/catalogs and add it as file://shout.yaml"
    correct: true
  - text: "Use file://./shout.yaml from the /srv/mcp folder"
    why: "Relative paths are resolved inside ~/.docker/mcp/catalogs, not the current folder."
  - text: "Use docker://shout.yaml"
    why: "docker:// names an image, not a file."
  - text: "Run the command as root"
    why: "The rule is about where the file is, not who reads it."
explain: "file:// references must resolve inside ~/.docker/mcp/catalogs."
```

```task
id: team-profile
title: A profile for the team
goal: |
  The image `lab/shout-mcp:2` is built, its entry file is `~/.docker/mcp/catalogs/shout.yaml`, the Docker MCP Catalog is pulled, and a registry without TLS listens on `localhost:5000`.

  1. Create a profile with the ID `team_tools` holding the catalog's `time` server and the `shout` server from its entry file.
  2. Allow only `time`'s `get_current_time` tool.
  3. Set `shout`'s `prefix` to `TEAM: ` (with the space).
  4. Push the profile to `localhost:5000/lab/profiles/team_tools:v1`.
hints:
  - "`--name team_tools` makes the ID `team_tools`; give `--server` twice, `catalog://mcp/docker-mcp-catalog/time` and `file://shout.yaml`."
  - "`docker mcp profile tools team_tools --disable time.convert_time`."
  - "`docker mcp profile config team_tools --set 'shout.prefix=TEAM: '` (quote it, for the space)."
  - "Try it before pushing: `docker mcp tools call shout text=ready --gateway-arg=--profile=team_tools`."
setup: |
  # an earlier swarm lesson leaves a SERVICE named registry publishing 5000 through the routing
  # mesh, and `docker rm` does not touch a service. Reproduced on node1: the run below then fails
  # with "Bind for 0.0.0.0:5000 failed: port is already allocated", the wait loop below is
  # satisfied by that foreign registry, and the task proceeds against someone else's repositories.
  docker service rm registry >/dev/null 2>&1
  docker rm -f -v registry >/dev/null 2>&1
  for i in $(seq 20); do ss -ltn 2>/dev/null | grep -q ':5000 ' || break; sleep 0.5; done
  docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  # every other registry setup in the course waits for /v2/ before anything pushes to it;
  # a push that starts too early fails in the solution, where no output is captured
  for i in $(seq 40); do curl -sf -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 0.5; done
  docker mcp profile remove team_tools >/dev/null 2>&1
  mkdir -p /home/learner/lab/shout /home/learner/.docker/mcp/catalogs
  rm -f /home/learner/lab/shout/trace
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
  cat > /home/learner/.docker/mcp/catalogs/shout.yaml <<'Y'
  name: shout
  title: Shout
  type: server
  description: Returns text in upper case
  image: lab/shout-mcp:2
  disableNetwork: true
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
  Y
  docker mcp feature enable profiles >/dev/null 2>&1
  # `docker mcp profile create --server catalog://mcp/docker-mcp-catalog/time` exits 1 with
  # "catalog mcp/docker-mcp-catalog:latest not found" when the catalog is absent, and then no
  # profile exists, nothing is pushed, and every later check reports a manifest error instead of
  # the cause. This pull reaches docker.io, so it can be refused or rate-limited; retry it, and
  # let the last attempt show its error rather than discarding it.
  for i in 1 2 3; do
    docker mcp catalog list 2>/dev/null | grep -q '^mcp/docker-mcp-catalog' && break
    docker mcp catalog pull mcp/docker-mcp-catalog >/dev/null 2>&1 || sleep 2
  done
  docker mcp catalog list 2>/dev/null | grep -q '^mcp/docker-mcp-catalog' || docker mcp catalog pull mcp/docker-mcp-catalog
  docker pull -q mcp/time@sha256:9c46a918633fb474bf8035e3ee90ebac6bcf2b18ccb00679ac4c179cba0ebfcf >/dev/null
checks:
  - name: The Docker MCP Catalog is present, which the servers are named from
    # When this is 0, `docker mcp profile create --server catalog://mcp/docker-mcp-catalog/time`
    # exits 1 with "catalog mcp/docker-mcp-catalog:latest not found", nothing is pushed, and every
    # check below reports MANIFEST_UNKNOWN instead of the reason. Measured on node1: the listing
    # prints a header and one row per catalog, so the count is 1.
    run: docker mcp catalog list 2>&1 | grep -c '^mcp/docker-mcp-catalog'
    expect: "1"
  - name: The registry holds an MCP profile
    run: |
      m=$(crane manifest --insecure localhost:5000/lab/profiles/team_tools:v1 2>&1)
      printf '%s\n' "$m" | jq -r .artifactType 2>/dev/null
      # MANIFEST_UNKNOWN says the tag is not there; it does not say whether the push ran at
      # all. Ask the registry what it does hold, so the next reader is not left guessing.
      #
      # Run 5 answered that: `{"repositories":[]}`, an entirely empty registry, with the catalog
      # precondition check PASSING - which disproved the missing-catalog cause this check was
      # built for. A standalone control then PASSED, so the task is sound and the failure needs a
      # loaded run. Two causes still fit an empty registry: the push failed, or the push never
      # ran, because `docker mcp` speaks JSON-RPC over stdio and solution lines are typed 250ms
      # apart into one shell - a command still running at that moment can swallow the next line.
      # Each solution line now records its own exit status, which separates the two without
      # changing how many lines there are to type.
      printf '%s\n' "$m" | jq -e .artifactType >/dev/null 2>&1 || { printf 'manifest: %s\n' "$m"; \
        curl -s --max-time 5 localhost:5000/v2/_catalog 2>&1 | head -c 400; echo; \
        curl -s --max-time 5 localhost:5000/v2/lab/profiles/team_tools/tags/list 2>&1 | head -c 200; echo; \
        echo "--- which of the five solution lines ran, and what each returned:"; \
        cat /home/learner/lab/shout/trace 2>/dev/null || echo "  (no trace at all, so not one line ran)"; }
    expect: application/vnd.docker.mcp.profile.v1+json
  - name: It holds shout and time
    run: |
      b=$(crane manifest --insecure localhost:5000/lab/profiles/team_tools:v1 | jq -r '.layers[0].digest')
      crane blob --insecure "localhost:5000/lab/profiles/team_tools@$b" | jq -r '[.servers[].snapshot.server.name] | sort | join(" ")'
    expect: shout time
  - name: Only get_current_time is allowed on time
    run: |
      b=$(crane manifest --insecure localhost:5000/lab/profiles/team_tools:v1 | jq -r '.layers[0].digest')
      crane blob --insecure "localhost:5000/lab/profiles/team_tools@$b" | jq -c '.servers[] | select(.snapshot.server.name == "time") | .tools'
    expect: '["get_current_time"]'
  - name: shout's prefix travels with the profile
    run: |
      b=$(crane manifest --insecure localhost:5000/lab/profiles/team_tools:v1 | jq -r '.layers[0].digest')
      crane blob --insecure "localhost:5000/lab/profiles/team_tools@$b" | jq -c '.servers[] | select(.snapshot.server.name == "shout") | .config'
    expect: '{"prefix":"TEAM: "}'
  - name: A call through the profile shouts with the prefix
    run: docker mcp tools call shout text=ready --gateway-arg=--profile=team_tools 2>&1 | tail -1
    expect: "TEAM: READY"
solution: |
  docker mcp profile create --name team_tools --server catalog://mcp/docker-mcp-catalog/time --server file://shout.yaml >> /home/learner/lab/shout/trace 2>&1; echo "1 create exit=$?" >> /home/learner/lab/shout/trace
  docker mcp profile tools team_tools --disable time.convert_time >> /home/learner/lab/shout/trace 2>&1; echo "2 tools exit=$?" >> /home/learner/lab/shout/trace
  docker mcp profile config team_tools --set 'shout.prefix=TEAM: ' >> /home/learner/lab/shout/trace 2>&1; echo "3 config exit=$?" >> /home/learner/lab/shout/trace
  docker mcp profile push team_tools localhost:5000/lab/profiles/team_tools:v1 >> /home/learner/lab/shout/trace 2>&1; echo "4 push exit=$?" >> /home/learner/lab/shout/trace
  docker mcp tools call shout text=ready --gateway-arg=--profile=team_tools >> /home/learner/lab/shout/trace 2>&1; echo "5 call exit=$?" >> /home/learner/lab/shout/trace
```

```task
id: approved-catalog
title: An approved catalog and a connected client
goal: |
  1. Create a catalog `localhost:5000/lab/approved:1` titled `Approved tools` with two servers: the image `lab/shout-mcp:2` and the Docker catalog's `time`. Push it.
  2. `~/lab/app` is a Git repository. Connect Claude Code there to the `team_tools` profile.
hints:
  - "`docker mcp catalog create <ref> --title '…' --server docker://… --server catalog://…`, then `docker mcp catalog push <ref>`."
  - "`docker mcp client connect claude-code --profile team_tools`, run from inside `~/lab/app`."
  - "`cat .mcp.json` shows what Claude Code will start."
setup: |
  docker start registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  # every other registry setup in the course waits for /v2/ before anything pushes to it;
  # a push that starts too early fails in the solution, where no output is captured
  for i in $(seq 40); do curl -sf -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 0.5; done
  docker image inspect lab/shout-mcp:2 >/dev/null 2>&1 || docker build -q -t lab/shout-mcp:2 /home/learner/lab/shout >/dev/null
  # `docker mcp profile create --server catalog://mcp/docker-mcp-catalog/time` exits 1 with
  # "catalog mcp/docker-mcp-catalog:latest not found" when the catalog is absent, and then no
  # profile exists, nothing is pushed, and every later check reports a manifest error instead of
  # the cause. This pull reaches docker.io, so it can be refused or rate-limited; retry it, and
  # let the last attempt show its error rather than discarding it.
  for i in 1 2 3; do
    docker mcp catalog list 2>/dev/null | grep -q '^mcp/docker-mcp-catalog' && break
    docker mcp catalog pull mcp/docker-mcp-catalog >/dev/null 2>&1 || sleep 2
  done
  docker mcp catalog list 2>/dev/null | grep -q '^mcp/docker-mcp-catalog' || docker mcp catalog pull mcp/docker-mcp-catalog
  docker mcp catalog remove localhost:5000/lab/approved:1 >/dev/null 2>&1
  rm -rf /home/learner/lab/app
  mkdir -p /home/learner/lab/app && cd /home/learner/lab/app && git init -q .
checks:
  - name: The Docker MCP Catalog is present, which the servers are named from
    # When this is 0, `docker mcp profile create --server catalog://mcp/docker-mcp-catalog/time`
    # exits 1 with "catalog mcp/docker-mcp-catalog:latest not found", nothing is pushed, and every
    # check below reports MANIFEST_UNKNOWN instead of the reason. Measured on node1: the listing
    # prints a header and one row per catalog, so the count is 1.
    run: docker mcp catalog list 2>&1 | grep -c '^mcp/docker-mcp-catalog'
    expect: "1"
  - name: The registry holds an MCP catalog
    run: |
      m=$(crane manifest --insecure localhost:5000/lab/approved:1 2>&1)
      printf '%s\n' "$m" | jq -r .artifactType 2>/dev/null
      printf '%s\n' "$m" | jq -e .artifactType >/dev/null 2>&1 || { printf 'manifest: %s\n' "$m"; \
        curl -s --max-time 5 localhost:5000/v2/_catalog 2>&1 | head -c 400; echo; \
        curl -s --max-time 5 localhost:5000/v2/lab/approved/tags/list 2>&1 | head -c 200; echo; }
    expect: application/vnd.docker.mcp.catalog.v1+json
  - name: Its title is Approved tools
    run: |
      b=$(crane manifest --insecure localhost:5000/lab/approved:1 | jq -r '.layers[0].digest')
      crane blob --insecure "localhost:5000/lab/approved@$b" | jq -r .title
    expect: Approved tools
  - name: It lists shout and time
    run: |
      b=$(crane manifest --insecure localhost:5000/lab/approved:1 | jq -r '.layers[0].digest')
      crane blob --insecure "localhost:5000/lab/approved@$b" | jq -r '[.servers[].snapshot.server.name] | sort | join(" ")'
    expect: shout time
  - name: Claude Code in ~/lab/app starts the gateway with team_tools
    run: jq -c .mcpServers.MCP_DOCKER.args /home/learner/lab/app/.mcp.json
    expect: '["mcp","gateway","run","--profile","team_tools"]'
solution: |
  docker mcp catalog create localhost:5000/lab/approved:1 --title 'Approved tools' --server docker://lab/shout-mcp:2 --server catalog://mcp/docker-mcp-catalog/time
  docker mcp catalog push localhost:5000/lab/approved:1
  cd /home/learner/lab/app && docker mcp client connect claude-code --profile team_tools
```

```mistakes Common mistakes
- **Guessing a profile's ID.** `--name 'Lab tools'` makes `lab_tools`, with an underscore. Set `--id` in scripts.
- **A `file://` path outside `~/.docker/mcp/catalogs`.** It is refused; relative paths are resolved inside that folder.
- **Filtering JSON with the YAML names.** `catalog_ref` is `catalogRef` in `--format json`; a wrong name gives `null`, not an error.
- **Expecting `docker://` to bring settings.** The label gives a name and a tool list; network rules, variables and configuration need an entry file.
- **Reading `tools: null` as "no tools".** It means all of them; an allowlist is a list.
- **Expecting a pushed profile to carry sign-ins.** Credentials never travel; each person authorizes OAuth and sets secrets.
- **`gateway run --catalog <oci-reference>` in v0.44.1.** It reads a file path and runs nothing, without an error. Use a profile with `catalog://` references.
- **`client connect` outside a Git repository.** It needs a project root, or `--global`.
- **Committing `.vscode/mcp.json` or `.mcp.json`.** They name a profile on your machine; add them to `.gitignore`.
```
