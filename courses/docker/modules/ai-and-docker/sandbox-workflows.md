---
id: sandbox-workflows
title: Sandbox workflows
summary: "Work with Docker Sandboxes day to day. Register MCP servers on the host, with headers, OAuth and local commands, and give sandboxes a fixed or a searchable set. Reach a sandbox over SSH from a terminal, VS Code, Cursor, Claude Desktop, ChatGPT or T3 Code. Choose between direct, clone and worktree Git modes and sign commits with your host key. Publish ports and reach host services. Run sandboxes in CI, and share agent skills, including Docker's own, through one store."
minutes: 45
sandbox: none
objectives:
  - Register remote, header-authenticated, OAuth and local MCP servers with sbx mcp add, and read the checks and errors it prints
  - Choose static or dynamic MCP mode for a sandbox, attach a server to a running one, and name the gateway's built-in tools
  - Set up SSH access, explain every line of the managed config, and connect an editor or desktop app to a sandbox
  - Pick direct, clone or host-worktree mode for a task, fetch an agent's branches, and sign its commits with a host key
  - Publish sandbox ports, reach host services, script sandboxes for CI, and manage the shared skills store and Docker Skills
sources:
  - title: MCP gateway
    url: https://docs.docker.com/ai/sandboxes/mcp-gateway/
  - title: Editor and app integrations
    url: https://docs.docker.com/ai/sandboxes/integrations/
  - title: VS Code
    url: https://docs.docker.com/ai/sandboxes/integrations/vscode/
  - title: Cursor
    url: https://docs.docker.com/ai/sandboxes/integrations/cursor/
  - title: Claude Desktop
    url: https://docs.docker.com/ai/sandboxes/integrations/claude-desktop/
  - title: ChatGPT
    url: https://docs.docker.com/ai/sandboxes/integrations/chatgpt/
  - title: T3 Code
    url: https://docs.docker.com/ai/sandboxes/integrations/t3-code/
  - title: Workflow patterns
    url: https://docs.docker.com/ai/sandboxes/workflows/
  - title: Git workflows
    url: https://docs.docker.com/ai/sandboxes/workflows/git/
  - title: Local development
    url: https://docs.docker.com/ai/sandboxes/workflows/development/
  - title: Authenticate tools
    url: https://docs.docker.com/ai/sandboxes/workflows/authentication/
  - title: CI and headless
    url: https://docs.docker.com/ai/sandboxes/workflows/automation/
  - title: Agent skills
    url: https://docs.docker.com/ai/sandboxes/workflows/agent-skills/
  - title: Install Docker Skills
    url: https://docs.docker.com/ai/skills/install/
resources:
  - title: "sbx mcp reference"
    url: https://docs.docker.com/reference/cli/sbx/mcp/
    kind: reference
    note: "Every mcp subcommand and flag, generated from the CLI."
  - title: "docker/skills"
    url: https://github.com/docker/skills
    kind: tool
    note: "Docker's official agent skills, with a tag per release to pin."
  - title: "docker/sbx-kits-contrib"
    url: https://github.com/docker/sbx-kits-contrib
    kind: tool
    note: "Community kits, including git-ssh-sign and t3code."
  - title: "MCP authorization"
    url: https://modelcontextprotocol.io/specification/2025-06-18/basic/authorization
    kind: spec
    note: "Why an MCP client discovers protected-resource metadata and sends a resource indicator."
  - title: "ssh_config(5)"
    url: https://man.openbsd.org/ssh_config
    kind: reference
    note: "ProxyCommand, KnownHostsCommand, the %n and %H tokens, and every other directive in the managed block."
---

The last two lessons set a sandbox up. This one uses it: connecting tools through the MCP gateway, reaching the sandbox from your editor, moving code in and out with Git, running services, scripting it all for CI, and sharing agent skills. Local sandboxes need a machine with virtualization and a signed-in `sbx`, which Switchyard's nodes don't have, so this lesson has no sandbox. The captures come from `sbx` 0.46.0 on a Linux node without a sign-in; where a command needs one, you see the 401 it printed.

## The MCP gateway

Every sandbox gets its own **MCP gateway**, one MCP endpoint that the agent inside connects to. You register MCP servers once on the host with `sbx mcp`, and the gateway exposes them to sandboxes. The docs set this apart from configuring an MCP server in an agent directly: "With Docker Sandboxes, you register MCP servers once on the host, and the sandbox gateway exposes them to supported agents inside isolated sandboxes. That host-managed gateway provides a single path for credentials, explicit server loading, live updates, and organization governance" (from the docs).

It is not the MCP Toolkit from the earlier lessons: "You don't need the Docker Desktop MCP Toolkit to use `sbx mcp`, and MCP Toolkit server settings aren't shared with Docker Sandboxes" (from the docs).

The prerequisites (from the docs, shortened):

- A sign-in with `sbx login`.
- An agent that configures MCP when it starts: **Claude Code, Codex, Devin, Gemini, Kiro or OpenCode**. The other agents get no gateway wiring.
- For an OAuth server without Dynamic Client Registration, a client you registered with the provider.
- Docker on the host for servers that run as local containers.

The short version, from the docs:

```console
$ sbx mcp add notion --url https://mcp.notion.com/mcp
$ sbx mcp ls
NAME                 TYPE     URL/COMMAND
notion               remote   https://mcp.notion.com/mcp
$ sbx run claude --name mcp-demo --static-mcp notion
```

`add` records the server on the host; it does not attach it anywhere. `--static-mcp` on `run` or `create` loads it into that sandbox's gateway, and other sandboxes can reuse the same registration.

### What `--url` accepts

```console
$ sbx mcp add --help
Register an MCP server by name. The server is validated and its
specification is stored for use with sbx create/run --static-mcp.
…
The --url flag accepts four input formats; the type is auto-detected:

  - Remote MCP endpoint URL (https://host/mcp — talks MCP at the URL;
    OAuth metadata is discovered via RFC 9728/8414).
  - MCP community-registry URL (https://registry.modelcontextprotocol.io/v0/servers/<name>...)
    — fetches the registry envelope and resolves the OCI image.
  - Server-manifest URL (any URL returning a server.json or server.yaml
    body shaped like the MCP community-registry schema — GitHub raw URLs,
    internal HTTP servers, ad-hoc CDN links all work).
  - Docker Hardened Images (DHI) image ref (dhi.io/<name>:<tag> or
    dhi.io/<name>@sha256:... — the server.json manifest is extracted
    from the image's in-toto attestation via the OCI Referrers API).

Other image refs (inputs without "://" that are not dhi.io, e.g.
docker.io/foo:tag) are no longer accepted. Use a server manifest instead.
…
Usage:
  sbx mcp add <name> (--url <url> | --command <cmd>) [flags]
…
```

Four inputs, and an image reference is refused unless it is a hardened image:

```console
$ sbx mcp add bad --url docker.io/mcp/fetch:latest
error: --url "docker.io/mcp/fetch:latest" looks like an OCI image reference; image-ref input is no longer accepted except for dhi.io hardened images. Provide a URL to a server manifest (server.json or server.yaml), a remote MCP endpoint, or a dhi.io/<image>:<tag> reference
  try: sbx mcp add --help
[exit 1]
```

A DHI reference works because the image carries its own `server.json` in an in-toto attestation, the format the supply-chain lessons used for SBOMs and provenance, and `sbx` finds it through the OCI Referrers API. Server names may contain letters, numbers, dots, hyphens and underscores.

Where the server then runs depends on what you registered:

| You register | It runs | How |
|---|---|---|
| A remote endpoint URL | remotely | the gateway connects to it over HTTP |
| A registry or manifest URL with `--local` | on your host | `sbx` resolves the OCI image and starts it with `docker run` |
| `--command` and `--args` | on your host | `sbx` starts the command as a stdio process |

"Local stdio servers run on the host, not inside the sandbox. The agent inside the sandbox connects only to the MCP gateway" (from the docs).

### What `add` checks

`add` validates before it stores anything. For the lab, a tiny MCP server listened on the node's `127.0.0.1:8765`, and `sbx` ran in a container on the same network:

```console
$ sbx mcp add lab --url http://127.0.0.1:8765/mcp --header 'X-Api-Key: ${api-key}'
Resolving MCP server "lab"...
WARN: mcpruntime: manifest URL looks like it resolves to a private/metadata address; resolving anyway and recording the warning
WARN: mcpruntime: remote endpoint URL looks like it resolves to a private/metadata address; resolving anyway and recording the warning
WARN: oauth
WARN: mcpruntime: remote endpoint probe dialing a private/metadata address; proceeding anyway
error: query MCP gateway mode from sandboxd (is the daemon running and up to date?): get MCP gateway mode: request failed: 401 Unauthorized: user is not authenticated to Docker: no default account profile set: secret not found no valid user session found, please sign in to Docker to proceed
  try: sbx login
[exit 1]
```

(`WARN: oauth` is printed exactly like that.) Read it top to bottom:

1. `Resolving` is the CLI working out which of the four inputs it has.
2. The three `WARN` lines are the **SSRF guard**. `127.0.0.1` is a loopback address, so each step that touched it was flagged, and then went ahead.
3. The last step asks the daemon which gateway mode it uses, local or hosted. Without a sign-in that is a 401, so nothing was registered.

The lab server logged what `sbx` sent it before that 401. The last field is the `X-` and `Authorization` headers each request carried:

```text
POST /mcp initialize {}
GET /mcp
POST /mcp initialize {}
GET /.well-known/oauth-protected-resource/mcp
```

It sent an MCP `initialize`, tried a `GET` on the endpoint, sent `initialize` again, and looked for RFC 9728 **protected-resource metadata** at the well-known path with the endpoint's path appended (`/mcp` became `/.well-known/oauth-protected-resource/mcp`). That is OAuth discovery: a server that needs OAuth publishes there which authorization server issues its tokens. None of the requests carried the `X-Api-Key` header; the placeholder is for the gateway, later.

A server that can't be reached is not registered:

```console
$ sbx mcp add 'bad name' --url https://mcp.example.com/mcp
Resolving MCP server "bad name"...
ERROR: mcpruntime: remote endpoint unreachable during OAuth discovery
ERROR: mcpruntime: server discovery failed
error: server "bad name": discovery failed: OAuth discovery for https://mcp.example.com/mcp: connecting to server https://mcp.example.com/mcp: Post "https://mcp.example.com/mcp": dial tcp: lookup mcp.example.com on 127.0.0.11:53: no such host
[exit 1]
```

(`127.0.0.11` is Docker's embedded DNS server, because the lab node is itself a container.) The name has a space in it, which the docs' naming rule doesn't allow, and yet the network check came first.

When the endpoint answered `401` with a `WWW-Authenticate` header pointing to its metadata, `sbx` fetched that metadata and then stopped at the authorization server:

```console
$ sbx mcp add labauth --url http://127.0.0.1:8765/oauth-mcp --skip-ssrf-check --skip-auth
WARNING: --skip-ssrf-check suppresses the SSRF check for "labauth"; "http://127.0.0.1:8765/oauth-mcp" is resolved regardless of whether it looks like a private, loopback, or cloud-metadata address — only proceed if you trust this host.
Resolving MCP server "labauth"...
WARN: oauth
WARN: mcpruntime: remote endpoint probe dialing a private/metadata address; proceeding anyway
ERROR: mcpruntime: remote endpoint requires OAuth but discovery failed
ERROR: mcpruntime: server discovery failed
error: server "labauth": discovery failed: OAuth discovery for http://127.0.0.1:8765/oauth-mcp: fetching authorization server metadata from http://127.0.0.1:8765: building well-known URL: issuer URL must use https scheme
[exit 1]
```

An OAuth issuer must be `https`. `--skip-auth` skips the sign-in in a browser, not discovery. And `--skip-ssrf-check` replaced the manifest and URL warnings with one `WARNING`, though the probe line still showed.

### The SSRF guard

**SSRF**, server-side request forgery, is tricking a program into fetching a URL for you, usually an internal one: a cloud metadata service at `169.254.169.254`, an admin page on a private network. `sbx mcp add` fetches whatever URL you give it, and a manifest can name more URLs. The help explains why it warns rather than refuses:

```text
SSRF guard and --skip-ssrf-check:
  A --url whose host resolves to a private/RFC1918, loopback, link-local, or
  cloud-metadata address is fetched anyway, but flagged: the add proceeds and
  a warning naming the resolved address is printed (this protects against
  manifest URLs that reach internal services, cloud metadata, or
  DNS-rebinding targets by making them visible, not by blocking them). Some
  legitimate servers live on private networks (split-horizon DNS, internal
  load balancers, VPN-only endpoints, PrivateLink), so their public hostname
  resolves to a private address and the warning is expected noise for them.
  …
```

(From the help.) OAuth metadata discovery has its own guard with the same warn-and-go-on behavior, including redirects. `--skip-ssrf-check` turns both off for one `add`: "Use the flag only when you trust the MCP host, OAuth provider, and all metadata redirect destinations" (from the docs). The docs also name **DNS rebinding**: a hostname that resolves to a public address when checked and to an internal one when used. That is why a warning at `add` time is no promise about later.

### Headers and their secrets

Some servers want an API key in a header instead of OAuth. `--header` takes curl's `Name: value` form and can be repeated:

```console
$ sbx mcp add acme --url https://mcp.acme.com/mcp \
  --header 'Authorization: Bearer ${api-key}' \
  --header 'Accept: application/json, text/event-stream'
$ sbx secret set mcp:acme:api-key
```

(From the docs.) `${api-key}` is a **placeholder**. It stays in the registration as typed. When a sandbox connects, the gateway reads the secret `mcp:acme:api-key` from the host's store and puts its value in the header. The single quotes keep your shell from expanding `${api-key}`, and the placeholder names a stored secret, never an environment variable: "`${api-key}` reads `mcp:acme:api-key`, regardless of your shell environment" (from the docs). The pattern is always `mcp:<server>:<placeholder>`.

`add` enforces the rules before it connects anywhere:

```console
$ sbx mcp add bad --url https://mcp.example.com/mcp --header 'Authorization: Bearer abc'
error: --header: Authorization must reference a ${placeholder} resolved from the credential store, not a literal value (e.g. "Authorization: ${api-key}", stored with "sbx secret set mcp:<server>:<placeholder>")
  try: sbx mcp add --help
[exit 1]
$ sbx mcp add bad --url https://mcp.example.com/mcp --header 'Host: x'
error: --header "Host: x": header is controlled by the transport and cannot be set: "Host"
  try: sbx mcp add --help
[exit 1]
$ sbx mcp add bad --url https://mcp.example.com/mcp --header 'X-A: 1' --header 'X-A: 2'
error: --header "X-A: 2": header "X-A" is already set; give each header name once
  try: sbx mcp add --help
[exit 1]
$ sbx mcp add bad --command npx --args x --header 'X-Key: y'
error: --header is only valid with --url (remote endpoints); a --command host stdio server has no HTTP request to send headers on
  try: sbx mcp add --help
[exit 1]
```

- A credential header can't hold a literal value, so a key never sits in the registration file.
- Headers the transport owns are refused: the help lists "Host, Content-Length, Connection, Proxy-*, …".
- Each name once.
- Only a remote endpoint has HTTP requests to put headers on. A `--local` registration, or a `--url` that turns out to name a stdio image, fails for the same reason.

Storing the placeholder's secret, with a throwaway value:

```console
$ echo labkey-123 | sbx secret set mcp:lab:api-key
No keychain detected - this secret will be stored on disk, protected by file permissions rather than a password
Enter secret: Saved secret for service "mcp:lab:api-key" in scope "(global)"
A running gateway won't pick up this change on its own: a backend it already connected keeps the old value, and one it skipped because the secret was missing is not retried. Stop and restart the sandbox (or restart sandboxd) to apply it.
error: saved global secret but failed to apply it to existing sandboxes: list sandboxes for credential synchronization: list runtimes: request failed: 401 Unauthorized: …
[exit 1]
$ sbx secret ls
SCOPE      TYPE      NAME              SECRET
(global)   service   mcp:lab:api-key   (stored)
```

The value was saved; only the sync to sandboxes failed, as in the last lesson. The middle message is specific to MCP secrets and is the rotation rule: after you set, change or remove a header secret, restart the sandbox or `sandboxd`. Header secrets are global only (no `--sandbox`), and they need a stored value: "Header secrets require a stored value and don't support `--ref` or `--command` dynamic sources" (from the docs).

The store also keeps a record you never set, such as `mcp:acme:api-key:endpoint`. It "binds the secret to the registered server's URLs so the gateway can detect an endpoint change before sending the secret" (from the docs). If you re-register the name with another URL, the key is not sent to the new host until you set it again. `sbx mcp inspect acme` shows the header templates and whether each secret is set, never the values. `sbx mcp rm` keeps the header secrets and prints the `sbx secret rm` commands to delete them.

Header secrets are read from the local store, so only a gateway on your host can use them. "The hosted gateway rejects these registrations unless you supply `--oauth-authorization-server`, which routes the connection through the host" (from the docs). An explicit `Authorization` header also takes precedence over an OAuth token for the same server.

If a remote server stalls long streams, the troubleshooting page's fix is `--disable-http2`, which keeps the connection on HTTP/1.1:

```console
$ sbx mcp add acme --url https://mcp.acme.com/mcp --disable-http2
```

### Local stdio servers

Some servers speak MCP over stdin and stdout, with no HTTP at all. `sbx` starts them on the host in two ways.

From metadata, with `--local`: the registry entry or manifest must describe an **OCI package with stdio transport**, and `sbx` runs its image with Docker. "`sbx` doesn't launch non-OCI package types, such as `npm`, from metadata" (from the docs), and an entry with no OCI stdio package is rejected.

```console
$ sbx mcp add fetch --local \
  --url https://registry.modelcontextprotocol.io/v0/servers/fetch-mcp/versions/latest
$ sbx mcp add opine --local --url https://example.com/mcp/opine/server.yaml
```

From a command, with `--command`, `--args` (comma-separated) and optionally `--dir` for the working directory:

```console
$ sbx mcp add playwright --command npx --args @playwright/mcp@latest
$ sbx mcp add local-image-server --command docker --args "run,-i,--rm,your/image"
$ sbx mcp add local-fs --command node --args server.js --dir /srv/data
```

(From the docs.) `--dir` belongs to `--command` only:

```console
$ sbx mcp add bad --url https://mcp.example.com/mcp --dir /tmp
error: --dir is only valid with --command (host stdio servers)
  try: sbx mcp add --help
[exit 1]
```

`add` starts the command to validate it, so the executable must exist on the host. The lab container had no Docker CLI:

```console
$ sbx mcp add fetch --command docker --args 'run,-i,--rm,mcp/fetch'
Resolving MCP server "fetch"...
ERROR: mcpruntime: command not found
error: server "fetch": command not found: exec: "docker": executable file not found in $PATH
[exit 1]
```

Use metadata when a published definition fits, and `--command` for development, private servers or your own `docker run` flags. The help is blunt about what a command server is: "Local servers are for ad-hoc development only. They have no identity, no verifiable supply chain, and no sandboxing. The process runs with your host user's full permissions — it can read your filesystem, access your network, and call any API your user can." A container it starts has Docker's isolation on your host, not the sandbox's.

### OAuth servers

For a remote server that needs OAuth, `add` runs the authorization flow at once:

```console
$ sbx mcp add notion --url https://mcp.notion.com/mcp
Resolving MCP server "notion"...
Open this URL to authorize MCP server "notion":
https://api.notion.com/v1/oauth/authorize?...
MCP server "notion" authorized
MCP server "notion" registered (type: remote)
```

(From the docs.) The tokens stay on the host, in its credential store for the local gateway. `--skip-auth` registers without authorizing, and `--callback-port` fixes the port of the local listener the browser returns to, for providers that need the redirect URI registered in advance.

Discovery finds two things. The **authorization server** is the service that issues tokens. The **client** is the app asking for them, here `sbx`, which needs a client ID with that server. Many servers support **Dynamic Client Registration** (RFC 7591): `sbx` registers itself as a client, and you do nothing. When a server doesn't, you bring a client you registered with the provider:

| Server | What to pass |
|---|---|
| Publishes metadata and a registration endpoint | nothing |
| Publishes metadata, no registration endpoint (Slack's shape) | `--client-id`; "the add fails without it" (from the help) |
| Publishes no metadata (Gmail, per the help) | `--oauth-authorization-server` with a file or URL of RFC 8414 metadata, which must define `authorization_endpoint` and `token_endpoint`, plus `--client-id` unless that document has a `registration_endpoint` |

```console
$ sbx mcp add slack --url https://slack.example.com/mcp --client-id <CLIENT_ID>
$ sbx mcp add serverx --url https://mcp.serverx.example/mcp \
  --oauth-authorization-server ./serverx-authorization-server.json \
  --client-id <CLIENT_ID>
```

(From the docs.) These flags need `--url`.

A **confidential client** has a secret as well as an ID. There is no `--client-secret` flag, so the secret never lands in shell history or the registration. Store it first:

```console
$ sbx secret set mcp:slack:client_secret
$ sbx mcp add slack --url https://slack.example.com/mcp --client-id <CLIENT_ID>
```

Whether one is needed comes from the server's `token_endpoint_auth_methods_supported`. If the list doesn't include `none`, the server accepts only confidential clients, and without a stored secret "Registration still succeeds without one, but the add-time authorization is skipped; store the secret and run 'sbx mcp auth <server>' to finish" (from the help). The store also keeps `mcp:<server>:client_secret:identity`, which ties the secret to the client ID, issuer and token endpoint that first used it. Registering the same name against another client does not reuse it; `sbx secret rm mcp:<server>:client_secret:identity` lets a new identity claim it. Secrets stored by an older version as `mcp:<server>.client_secret`, with a dot, must be set again with the colon.

### Scopes and the resource

**Scopes** name what a token may do. `--scope`, repeated, records defaults on the registration, and `sbx mcp auth --scope` overrides them for one run. Unless you pass `--no-scope`, `sbx` requests the first set it finds, in this order (from the docs):

1. Scopes passed to `sbx mcp auth --scope`
2. Default scopes recorded by `sbx mcp add --scope`
3. Scopes that the protected resource says it requires
4. Whichever of `openid`, `email`, `profile` and `offline_access` the authorization server advertises

With none of these, the `scope` parameter is left out and the server applies its default grant. `--no-scope` does that on purpose, for one run, without changing the recorded defaults, and it can't be combined with `--scope`:

```console
$ sbx mcp add bad --url https://mcp.example.com/mcp --scope a --no-scope
error: --no-scope cannot be combined with --scope
  try: sbx mcp add --help
[exit 1]
```

A scope that neither the authorization server nor the resource advertises prints a warning and is still requested; the help's reason is that "a mismatch is often the server's own documentation gap, not a typo". Advertised is not granted either: a server can refuse an advertised scope at consent. After a refusal in local mode, `sbx` prints the requested, advertised and refused sets and a retry command without the refused ones, or with `--no-scope`, and never retries by itself. Scope values may be URNs or URLs, such as `https://www.fastmail.com/dev/mcp`, with no quoting.

The **resource indicator** (RFC 8707) names the server a token is for, so a token minted for one server can't be replayed at another. `sbx` normally derives it from the server's protected-resource metadata, or else from `--url`. `--resource` replaces that when it's wrong, "most often a server whose published identifier is its bare origin (https://api.example.com) while its endpoint has a path" (from the help). It must be an absolute URI with no fragment:

```console
$ sbx mcp add bad --url 'https://mcp.example.com/mcp' --resource 'https://api.example.com/mcp#frag'
error: --resource: resource indicator "https://api.example.com/mcp#frag" carries a fragment; RFC 8707 §2 forbids a fragment in a resource URI
  try: sbx mcp add --help
[exit 1]
```

It is sent verbatim, recorded on the registration, and used for every later authorization and refresh. There is no `sbx mcp auth --resource`, so changing it means `mcp rm` and `mcp add`. The hosted gateway doesn't send it yet for a plain remote; `add` warns when that applies.

### Managing authorizations

```console
$ sbx mcp auth notion                # authorize or reauthorize
$ sbx mcp auth status notion         # granted, default and supported scopes
$ sbx mcp auth status notion --json
$ sbx mcp auth rm notion             # drop the token, keep the registration
$ sbx mcp auth status --all
```

`auth` refreshes an expired token first and falls back to the browser only when refresh needs consent. `--all` applies `auth`, `auth status` or `auth rm` to every OAuth server, and `--verbose` prints polling progress. Status "collapses duplicate scope names and highlights granted scopes that weren't requested or are no longer in the supported set" (from the docs). These need a sign-in:

```console
$ sbx mcp auth status --all
error: query MCP gateway mode from sandboxd (is the daemon running and up to date?): get MCP gateway mode: request failed: 401 Unauthorized: …
  try: sbx login
[exit 1]
```

The agent can authorize too. For each OAuth server a sandbox exposes, the gateway adds a tool named `<server>-authorize`, such as `notion-authorize`. Until the server is authorized, that tool is the only one the server shows.

### Static or dynamic

Whether you pass `--static-mcp` when you create a sandbox sets its **MCP mode** for good, restarts included:

| | Static | Dynamic |
|---|---|---|
| How | `--static-mcp notion,linear` at creation | no `--static-mcp` |
| Loaded at start | the named servers | none |
| Agent can search and attach | no | yes, with `mcp-find` and `mcp-add` |
| New registrations | only through `sbx mcp load` | searchable at once |

```console
$ sbx run claude --name my-session --static-mcp notion,linear
$ sbx run claude --name my-session --static-mcp notion --static-mcp linear
```

Both forms build the same set, and every name must already be registered. Passing `--static-mcp` when you reattach doesn't replace the set; the help says it "is chosen once at creation time and cannot be changed when re-attaching".

To attach a registered server to a running sandbox, in either mode:

```console
$ sbx mcp load linear --sandbox my-session
MCP server "linear" loaded into sandbox "my-session" (live)
```

(From the docs.) "Connected agents see the new server's tools immediately via the standard MCP tools/list_changed notification — no agent restart required" (from the help). The server stays attached across restarts. `load` needs a sign-in:

```console
$ sbx mcp load nosuch --sandbox demo
error: add "nosuch" to sandbox "demo": add MCP gateway server: request failed: 401 Unauthorized: …
  try: sbx login
[exit 1]
```

With `--cloud`, `mcp load` takes a server name the cloud gateway knows and a sandbox name or `sbx_` ID, with no local registration; the cloud lesson covers it.

### The gateway's own tools

The gateway adds tools of its own to the agent's list, beside the servers' tools (from the docs):

| Tool | Does |
|---|---|
| `mcp-exec` | executes a tool by name through the gateway |
| `code-mode` | creates a temporary JavaScript tool that calls selected tools |
| `mcp-find` | searches the registered servers; dynamic mode only |
| `mcp-add` | attaches a registered server; dynamic mode only |
| `mcp-config-set` | sets per-session configuration for an attached server; dynamic mode only |
| `<server>-authorize` | starts OAuth for an exposed remote server |

Servers attached with `mcp-add` stay attached across restarts. A `code-mode` tool is shared by every client of that gateway and disappears when the gateway stops. Local stdio servers have no `-authorize` helper. Governance treats these separately: in MCP access policies, the built-in tools are `MCP::Primordial` resources with the `invokePrimordial` action, and server tools are `MCP::Tool` resources with `invokeTool`. The governance lesson writes such policies.

### Listing and removing

```console
$ sbx mcp ls                  # NAME, TYPE, URL/COMMAND; --json, -q
$ sbx mcp inspect notion      # details; --json
$ sbx mcp rm notion           # -f skips the prompt
```

For names that weren't registered, `inspect` and `rm` answered from the local store without a sign-in; `ls` asks the daemon for its mode and needed one. `rm` on an OAuth server deletes the token first, then the registration. A confidential client's secret and its identity record stay, for when you add the same client again, and `rm` prints the commands to remove them. `rm` fails for a name that isn't registered, even with `-f`:

```console
$ sbx mcp rm -f lab
error: MCP server "lab" not found
[exit 1]
```

A cleanup script checks `sbx mcp ls -q` first.

## SSH into a sandbox

Any tool that does remote development over SSH can work inside a sandbox. Your editor stays on the host; files, terminals and extensions run in the VM.

```console
$ sbx setup ssh --help
EXPERIMENTAL: this command may change or be removed in future releases.

Write a generated SSH config + known_hosts and include it from
~/.ssh/config so "ssh <name>.sbx" connects with no prompts. Named app instances
use "ssh <name>.sbx-<app>" instead. Re-run any time; it's idempotent.

No SSH client key is needed — authentication is handled by the daemon's Unix
socket (OS user boundary) combined with an active Docker login. Sign in first
(sbx login).

Usage:
  sbx setup ssh [flags]
  sbx setup ssh COMMAND
…
Available Commands:
  remove      Remove SSH client config for the current local app instance

Flags:
      --alias string   ssh_config Host pattern to write (default "*.sbx")
…
```

Setup worked without a sign-in; connecting needs one.

```console
$ sbx setup ssh
SSH ──────────────────────────────────────────────────────
Status       ● enabled · Docker login required
Access       *.sbx -> sandboxd.sock (no port · login-gated)

Connect ──────────────────────────────────────────────────────
Terminal     ssh <sandboxname>.sbx
File access  sftp <sandboxname>.sbx
Copy files   scp myfile.txt <sandboxname>.sbx:/path/to/workspace/

You can safely re-run sbx setup ssh to reconfigure

Notes ──────────────────────────────────────────────────────
- ssh was not found on PATH. The SSH config was written, but connecting requires an OpenSSH client.
```

`Access` is the whole design: hostnames matching `*.sbx` go to the daemon's socket, with no TCP port. `ssh`, `sftp` and `scp` all work, because they share the config. The note is the lab's: it had no OpenSSH client. macOS and most Linux distributions ship one; Windows needs the OpenSSH client installed.

### What it wrote

It touched two files. Your `~/.ssh/config` gets a marked block that only includes another file:

```console
$ cat ~/.ssh/config
# >>> Docker Sandboxes (managed: default) >>>
Include "/home/learner/.config/sandboxes/sandboxes/ssh/config"
# <<< Docker Sandboxes (managed: default) <<<
$ ls -la ~/.config/sandboxes/sandboxes/ssh/
…
-rw------- 1 root root 1120 Sep 29 03:49 config
-rw-r--r-- 1 root root   87 Sep 29 03:49 known_hosts
```

(`default` is the app instance; named instances get their own block and the `.sbx-<app>` suffix.) The included file:

```text
# ###########################################################################
#  This file is GENERATED by `sbx setup ssh` (Docker Sandboxes). DO NOT EDIT.
#  Your changes WILL be overwritten the next time `sbx setup ssh` runs.
# ###########################################################################
#
#  Included from ~/.ssh/config for Docker Sandboxes SSH access.
#
#  To change behavior, don't edit here:
#    * server-side options   ->  sbx settings set ssh.<key> <value>
#    * then regenerate       ->  sbx setup ssh
#    * unmanaged ssh options ->  add to ~/.ssh/config, outside the
#                                Docker Sandboxes Include block
# ###########################################################################

# >>> docker sandboxes (managed) >>>
Host *.sbx
    User _default_user_
    ProxyCommand "/opt/sbx/sbx" ssh proxy %n
    IdentityAgent none
    IdentityFile /dev/null
    IdentitiesOnly yes
    ControlMaster no
    ControlPath none
    UserKnownHostsFile "/home/learner/.config/sandboxes/sandboxes/ssh/known_hosts"
    StrictHostKeyChecking accept-new
# <<< docker sandboxes (managed) <<<
```

Line by line:

| Directive | Why |
|---|---|
| `Host *.sbx` | Applies to any hostname ending in `.sbx`. Apps don't list sandboxes from a wildcard, so you type `demo.sbx` yourself |
| `User _default_user_` | Tells the daemon to use the image's default user, so "your host username is never sent" (from the docs) |
| `ProxyCommand "/opt/sbx/sbx" ssh proxy %n` | Instead of opening TCP, `ssh` runs this and talks over its stdin and stdout. `%n` is the hostname as you typed it, from which `sbx ssh proxy` picks the sandbox |
| `IdentityAgent none`, `IdentityFile /dev/null`, `IdentitiesOnly yes` | Offers no keys and no agent: your real keys are never shown to the daemon |
| `ControlMaster no`, `ControlPath none` | Turns connection sharing off for these hosts |
| `UserKnownHostsFile …` | A known-hosts file of its own, so your main one is untouched |
| `StrictHostKeyChecking accept-new` | Accepts the first key and refuses a changed one |

The docs print an older shape of the block, straight in `~/.ssh/config`, with `UserKnownHostsFile "~/.ssh/sbx_known_hosts"`, `KnownHostsCommand "sbx" ssh known-hosts %H` and `StrictHostKeyChecking yes`. There, the key is fetched from the daemon on every connection, so "a rotated daemon key never triggers a host-key mismatch" (from the docs). 0.46.0 wrote what you see above. The known-hosts file holds one key for every sandbox, because SSH ends at the daemon:

```console
$ cat ~/.config/sandboxes/sandboxes/ssh/known_hosts
*.sbx ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKh+SWnXHA4r…
$ sbx ssh known-hosts demo.sbx
demo.sbx ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKh+SWnXHA4r…
```

(The keys are cut.) `sbx ssh known-hosts` printed the same key for a sandbox that doesn't exist. `sbx ssh proxy` is "Not intended to be run directly" (from the help), and `sbx ssh` alone is "a provisioning helper, not a connect command — sandboxd exposes SSH as an API" (from the help).

`--alias` changes the pattern, and `remove` takes it all out:

```console
$ sbx setup ssh --alias '*.lab'
…
Access       *.lab -> sandboxd.sock (no port · login-gated)
…
Terminal     ssh <sandboxname>.lab
…
$ sbx setup ssh remove
SSH configuration removed for the current app instance.
$ cat ~/.ssh/config
$ ls ~/.config/sandboxes/sandboxes/ssh/
```

Both came back empty: the block was all `~/.ssh/config` held, and the generated files were deleted. Edit your own SSH options outside the block; anything inside is regenerated.

### How a connection works

- `ssh demo.sbx` runs the `ProxyCommand`, which relays the SSH stream over the daemon's socket (a named pipe on Windows).
- The daemon accepts it "only while you have an active Docker login. Authentication is tied to your login, not to a stored key" (from the docs). The socket belongs to your user, which is the other half of the check.
- No SSH server runs in the sandbox. The sandbox must exist; if it is stopped, connecting starts it.
- Your environment variables are not passed in: "The daemon acknowledges SSH environment requests for compatibility but ignores their names and values" (from the docs). Set them with `-e` or an environment file.
- **Local port forwarding** works, but only to loopback addresses inside the sandbox (`localhost`, `127.0.0.0/8`, `::1`). The listener on your side binds where your client says. On `127.0.0.1` only your machine reaches it; on another address, other machines can.

```console
$ ssh -L 4321:127.0.0.1:4321 demo.sbx
```

That reaches a dev server bound to the sandbox's `127.0.0.1:4321`, which `sbx ports` can't: a published port needs the service to listen on every interface.

`rm` refuses a sandbox with an open SSH connection unless you pass `--force`, as the first sandbox lesson showed.

### Which folder you land in

A client connected to the sandbox may not open the workspace. "A remote folder picker might open at the sandbox user's home directory, `/home/agent`, while an interactive `ssh` shell might start in `/home/agent/workspace`" (from the docs). Pick the folder yourself: a mounted workspace is at its host path, such as `/Users/bob/src/my-project`, and a mountless sandbox's is `/home/agent/workspace`.

The docs' example sandbox for SSH is a shell sandbox:

```console
$ sbx create --name demo shell .
$ ssh demo.sbx
```

### Creating sandboxes on connect

Four settings, from the last lesson's table, let `ssh` make a sandbox that doesn't exist yet:

```console
$ sbx settings ls --no-trunc
…
Key:         ssh.autoCreate
Value:       false
Type:        bool
Source:      default
Restart:     yes
Description: Create a sandbox on SSH connect when it does not exist.

Key:         ssh.defaultAgent
Value:       shell
…
Description: Built-in agent used for SSH auto-created sandboxes.

Key:         ssh.defaultTemplate
Value:       
…
Description: Template image override for SSH auto-created sandboxes (agent default if empty).

Key:         ssh.workspaceRoot
Value:       
…
Description: Host directory holding SSH auto-created sandbox workspaces (empty = mount-less, container-internal).
…
```

With `ssh.autoCreate true` and a daemon restart, `ssh newbox.sbx` creates `newbox` with the `shell` agent. It is mountless unless `ssh.workspaceRoot` names a host directory to hold the workspaces.

### Editors and apps

Each of these connects to `<name>.sbx` like any SSH host. Check `ssh demo.sbx` in a terminal first.

**VS Code**, with the Remote - SSH extension (`ms-vscode-remote.remote-ssh`): run **Remote-SSH: Connect to Host...**, type `demo.sbx`, then pick the workspace folder. The first connection installs the VS Code server in the sandbox, so it is slow once. Two known problems (from the docs):

- An infinite reconnect loop on macOS with some versions. Set this in your user settings:

  ```json
  {
    "remote.SSH.useLocalServer": false
  }
  ```

- A `KnownHostsCommand` error or `Host key verification failed`, when VS Code has left duplicate or broken `Host *.sbx` blocks. Delete every block marked `docker sandboxes (managed)`, markers included, then run `sbx setup ssh` again.

**Cursor** is built on VS Code and connects the same way. Running the Cursor *agent* inside a sandbox is a different thing, the `cursor` agent from the first sandbox lesson.

**Claude Desktop** runs Claude Code on a remote machine over SSH. Use a sandbox made with the `claude` agent, because its template sets up Anthropic credentials and network access:

```console
$ sbx create --name demo claude .
```

In the environment drop-down, choose **+ Add SSH connection**, enter a name and `demo.sbx` as **SSH Host**, and leave **SSH Port** and **Identity File** empty; the managed config supplies them. The docs warn: "Connecting Claude Desktop to a sandbox over SSH transmits Anthropic credentials into the Claude Code process within the sandbox, reducing isolation guarantees." Unlike an agent started with `sbx run`, the real credential is inside the VM. The docs list two problems:

- The connection drops when the Anthropic token needs refreshing. Run `sbx run --name <sandbox-name>` on the host.
- On Windows, a timeout with `ProxyCommand error: spawn sh ENOENT` in the logs. Claude Desktop needs Git for Windows. Check `where.exe sh`, add `C:\Program Files\Git\bin` to your `Path` if needed, and restart the app.

**ChatGPT's** desktop app runs Codex over SSH, so the sandbox needs the `codex` command, which the `codex` template has:

```console
$ sbx create --name demo codex .
```

Add the connection under **Settings > Connections**. Codex asks for approvals on its own terms, apart from the sandbox. To stop the prompts, choose **Full access** in the chat's permissions menu; turning it on under **Settings > General** only adds the choice to that menu.

**T3 Code** treats the sandbox as an ordinary SSH host and starts its own server inside, which tunnels back to the app. That server needs `node-pty`, which "ships prebuilt binaries only for macOS and Windows" (from the docs), so on Linux it compiles and needs `make`, `python3` and a compiler. The `t3code` kit installs them and the `t3` package when the sandbox is created:

```console
$ sbx run claude --kit docker.io/sbx/t3code-kit:latest
```

For an existing sandbox, install the toolchain by hand. It lasts until the sandbox is recreated:

```console
$ sbx exec <sandbox> -- sudo apt-get update
$ sbx exec <sandbox> -- sudo DEBIAN_FRONTEND=noninteractive apt-get install -y g++ make python3
```

T3's error `Remote T3 server did not become ready on 127.0.0.1:3773` has two common causes, and the `npm WARN EBADENGINE` lines around it are noise. Install `t3` by hand to see the real one:

```console
$ sbx exec <sandbox> -- sh -lc \
  'rm -rf /tmp/t3probe && mkdir -p /tmp/t3probe && cd /tmp/t3probe \
   && npm init -y >/dev/null && npm install t3@latest 2>&1 | tail -40'
```

`make: g++: No such file or directory` and `Error 127` mean no compiler. `ENOSPC: no space left on device`, with no gyp output at all, means a full disk; check it with `sbx exec <sandbox> -- df -h /`. A sandbox can have both. The docs also cover `turn/setPermissionMode failed`: T3's default Full access maps to Claude's `bypassPermissions`, which a managed policy on your host can disable. Pick another mode for local threads. Threads in a sandbox aren't subject to the host's managed policy.

## Git workflows

The first sandbox lesson introduced the workspace modes. For Git they compare like this (from the docs):

| | Direct mode | Clone mode (`--clone`) | Host worktree |
|---|---|---|---|
| Branch management | You, on the host | Agent, inside the clone | You, on the host |
| Changes visible on host | Immediately | After fetch or agent push | Immediately |
| Agent can use Git | Yes | Yes | No |
| Parallelism | No | Multiple agents, one sandbox | One sandbox per parallel task |
| Mode fixed at create time | No | Yes | — |

### Direct mode

The agent edits your working tree, and you handle branches:

```console
$ git checkout -b feat/my-feature
$ sbx run claude
$ git diff
$ git add -p
$ git commit
$ git push -u origin feat/my-feature
```

Because the sandbox mounts the tree, checking out another branch on the host changes the files under the agent too. Direct mode suits one branch and close turn-by-turn work.

### Clone mode

The agent works in its own clone inside the sandbox. Your repository is at `/run/sandbox/source`, read-only. "The sandbox clone is not a Git worktree linked to your host checkout" (from the docs). One task:

```console
$ sbx run --clone claude .
```

Ask the agent to "Create a branch `feat/my-feature` and make the changes", then fetch it on the host:

```console
$ git fetch sandbox-<name>
$ git log sandbox-<name>/feat/my-feature
$ git diff main..sandbox-<name>/feat/my-feature
$ git checkout -b feat/my-feature sandbox-<name>/feat/my-feature
$ git push -u origin feat/my-feature
$ gh pr create
```

Or tell the agent to push and open the PR itself. It can, because the CLI copies your remotes, such as `origin` and `upstream`, into the clone. Local-path remotes, `file://` URLs and filesystem paths, are left out because the sandbox can't reach them.

`sandbox-<name>` is a remote on your host pointing to a **Git daemon** inside the sandbox, on an ephemeral port:

- `sbx stop` shuts the daemon down, and `git fetch sandbox-<name>` fails until the sandbox starts again.
- A restart gives the daemon a new port. The CLI rewrites the remote's URL in your `.git/config`, so fetching keeps working.
- `sbx rm` removes the sandbox, the daemon, its port and the remote. Fetch before you remove.

For **parallel tasks**, start one clone-mode sandbox, open the agent's agents view (Claude Code has one), and hand each task to its own background session. `--clone` makes the clone but doesn't separate the tasks from each other; branches do. If the agent doesn't make them on its own, the docs suggest a project instruction:

```markdown
Always start each task on its own git branch before making changes.
```

Then `git fetch sandbox-<name>` brings every branch home.

### A worktree on the host

A **Git worktree** is a second checkout of the same repository in another directory. Create one on the host and give it to the sandbox:

```console
$ git worktree add -b feat/my-feature ../my-feature-work
$ sbx run claude ../my-feature-work
```

The worktree's `.git` is a small file pointing back to the main repository's `.git` directory, which the sandbox doesn't mount. So the agent reads and writes files but "can't commit, branch, or check status" (from the docs). You commit from the host after reviewing:

```console
$ cd ../my-feature-work
$ git diff
$ git add -p && git commit
$ git push -u origin feat/my-feature
```

It gives branch isolation without clone mode's commitment at create time. Several worktrees with a sandbox each run tasks in parallel.

### Signed commits

The last lesson forwarded your SSH agent into sandboxes. The same agent signs commits, and "the private key never leaves your host" (from the docs). Load the key on the host:

```console
$ ssh-add ~/.ssh/id_ed25519
$ ssh-add -L
```

Inside the sandbox, point Git at the forwarded key itself, since your host's key path doesn't exist there:

```console
$ git config --global gpg.format ssh
$ git config --global user.signingkey "key::$(ssh-add -L | head -n 1)"
$ git commit -S -m "feat: my change"
```

`key::` followed by a public key tells Git to sign with whichever agent key matches it. The `git-ssh-sign` community kit in `docker/sbx-kits-contrib` applies this to every sandbox. When commits come out unsigned, the troubleshooting page goes through these checks:

- `sbx settings get ssh.agentForwardingEnabled` and `ssh.agentSocketPath`, with `sbx daemon restart` after changes.
- `The agent has no identities.` from `ssh-add -L` means forwarding works, but no key is loaded on the host.
- A signing key configured as a host path such as `/Users/me/.ssh/id_ed25519.pub` fails; use the `key::` form.
- A missing `ssh-keygen` needs a template with OpenSSH client tools.
- `git log --show-signature` asking for `gpg.ssh.allowedSignersFile` is only about local verification; the commit is signed.

## Developing inside a sandbox

The agent has `sudo`, so it installs packages, starts databases and runs test dependencies. They last as long as the sandbox. For setup you repeat, a template or kit does it every time; the next lesson builds kits. The sandbox also has a **private Docker daemon**: the agent can build images, run containers and use Compose. "Containers started by the agent never appear in your host's `docker ps`. When you remove the sandbox, all images, containers, and volumes inside it are deleted with it" (from the docs).

### Reaching a service in the sandbox

The first sandbox lesson published ports with `-p` at creation and `sbx ports` later, with two differences from `docker run -p`: loopback by default and `tcp4` by default. The rest of the rules (from the docs):

```console
$ sbx run --publish 8080:3000 --name my-sandbox claude
$ sbx ports my-sandbox --publish 8080:3000
$ open http://localhost:8080
$ sbx ports my-sandbox --publish 3000
$ sbx ports my-sandbox
$ sbx ports my-sandbox --unpublish 8080:3000
```

- The service must listen on every interface in the sandbox: `0.0.0.0` for IPv4, `[::]` for both. Most dev servers need a flag such as `--host 0.0.0.0`.
- `tcp4` on the host means `http://localhost:8080/` works whichever address your resolver picks for `localhost`.
- An IPv6 host address, such as `--publish [::1]:8080:3000`, defaults to `tcp6`. `/tcp` publishes both families and `/tcp6` only IPv6, and then the service must listen on `[::]`, "or a client arriving over `::1` has its connection accepted and then reset" (from the docs).
- Ports survive restarts of the sandbox and the daemon. An explicit host port is reused; one the system picked changes on every start. If an explicit port is taken at restart, the CLI or dashboard asks for another.
- `--unpublish 3000` removes every host port mapped to sandbox port 3000.
- Publishing on a stopped sandbox starts it.

### Reaching a service on your host

`127.0.0.1` inside the sandbox is the sandbox. Your host is `host.docker.internal`, as in Docker Desktop. The request still goes through the sandbox's proxy and its policy, and "The sandbox proxy translates `host.docker.internal` to `localhost` before forwarding the request, so you must add the `localhost` address with the specific port to your network policy allowlist" (from the docs):

```console
$ sbx policy allow network localhost:11434
$ curl http://host.docker.internal:11434
```

(Port 11434 is Ollama's.) The rule names `localhost`, the configuration in the sandbox names `host.docker.internal`.

## Tools that need credentials

The last lesson stored every kind of secret. The workflows docs put them to use:

- **`gh`**: `sbx secret set github --command 'gh auth token'`. The daemon runs `gh auth token` on the host and caches the result for 55 minutes, or on every use with `--refresh on-demand`. Inside, `gh pr create` and `gh issue list` just work, and "The token is never stored in plaintext inside the sandbox" (from the docs).
- **Registries**: Docker Hub reuses your `sbx` sign-in. Others need `sbx secret set --registry`: `--all-sandboxes` for pulling private templates and kits, and `-g` or a sandbox name when the agent runs `docker pull` or `docker push` inside.
- **1Password**: `sbx secret set github --ref 'op://Work/GitHub/token'`; the daemon runs `op read` on the host.
- **AWS Secrets Manager**: `--ref` with the secret's ARN; the daemon calls the service with the host's AWS CLI.

## Running sandboxes in CI

A CI runner has no browser for the sign-in. `sbx login` takes a Docker **personal access token** instead:

```console
$ sbx login --help
Sign in to Docker
…
Flags:
  -h, --help              help for login
      --password-stdin    Read password or access token from stdin
      --username string   Docker username for non-interactive login
…
$ echo "$DOCKER_PAT" | sbx login --username <your-docker-id> --password-stdin
```

The token needs at least **Read** scope. A job then creates the sandbox, works in it and removes it (from the docs):

```console
$ sbx create --name ci-task --clone claude .
$ sbx run --name ci-task  # attach and give instructions, or use sbx exec for one-off commands
$ git fetch sandbox-ci-task
$ sbx rm --force ci-task
```

The runner needs virtualization, like any machine running local sandboxes. For agent keys, either import the whole environment, or pass one value from the CI system's secret store:

```console
$ sbx secret import --all
```

```yaml
- run: sbx secret set anthropic -t "${{ secrets.ANTHROPIC_API_KEY }}"
```

`--force` overwrites an existing entry on import. `-t` puts the value on the command line; the docs use it in CI, where the value comes from the CI system's secret store. On your own machine, the prompt or stdin keeps it out of your history.

Scripts depend on exit codes. "Declining a removal or required-restart prompt returns a non-zero exit code" (from the docs), and a script without a terminal can't answer a prompt at all, so pass `--force` wherever there is one. Cleanup that must not fail checks first: `sbx mcp rm` fails for an unknown server even with `--force`, as you saw.

## Shared agent skills

An agent **skill** is a folder with a `SKILL.md`: instructions and supporting files that an agent loads when a task matches its description. `sbx` keeps skills in one **shared store** on the host, which survives sandbox removal and is linked into new sandboxes.

```console
$ sbx skills --help
EXPERIMENTAL: this command may change or be removed in future releases.

Manage skills available to agents in Docker Sandboxes.

Skills are shared across sandboxes by default: the store's entries are linked
into the agent's skills directory read-only, which stays writable so kits can
install skills beside them. Linking happens at container start, so editing an
existing skill is live through the link, while adding a store entry reaches a
running sandbox only on its next start. Removing one takes effect immediately:
the link in a running sandbox stops resolving at once, and the next start is
what clears the stale link away. Use --skills=off when creating a sandbox to
opt out, or --skills=readwrite to mount the store over that directory so the
sandbox's own writes are shared.

Usage:
  sbx skills COMMAND

Available Commands:
  add         Add skills from a Git repository
  import      Import skills from supported agent directories
  ls          List installed skills
  rm          Remove installed skills
  update      Update skills added from repositories
…
```

The timing matters: an edit to an existing skill shows at once, a new skill after the sandbox's next start, and a removal at once. Some agents also read skills only when a session starts, so start a new session after a change.

### Adding from a repository

`add` takes a Git URL, HTTPS or SSH, or GitHub's `owner/repository` shorthand, and clones it with the host's `git`:

```console
$ sbx skills add docker/skills --skill nosuchskill
error: git is not installed; it is required to add skills from a repository
[exit 1]
```

With `git` installed, a wrong name lists the right ones:

```console
$ sbx skills add docker/skills --skill nosuchskill
error: skill "nosuchskill" not found in repository; available skills: docker-agent-config, docker-agent-deploy, docker-agent-run, docker-build-strategies, docker-compose-patterns, docker-destructive-guardrails, docker-project-foundations, docker-sandboxes-env, docker-sandboxes-kits, docker-sandboxes-lifecycle, docker-sandboxes-network-credentials
  try: sbx skills add --help
[exit 1]
$ sbx skills add docker/skills
Adding skill "docker-agent-config"
Adding skill "docker-agent-deploy"
…
Adding skill "docker-sandboxes-network-credentials"
Added 11 skill(s) into /home/learner/.local/state/sandboxes/sandboxes/agent-skills
Note: sandboxes sharing skills read-only link store entries at start, so a newly added skill appears there after their next start; read-write sandboxes see it immediately. Agents may also scan skills only on startup.
```

No sign-in was needed. Without `--skill` every skill is added; `--skill` takes names repeated or comma-separated, and `-f` replaces existing ones without asking. The eleven are Docker's official skills, as of this capture.

### What the store holds

```console
$ sbx skills ls
SKILL                                  STORE
docker-agent-config                    /home/learner/.local/state/sandboxes/sandboxes/agent-skills
…
lab-greeting                           /home/learner/.local/state/sandboxes/sandboxes/agent-skills
$ sbx skills ls --json
{
  "store": "/home/learner/.local/state/sandboxes/sandboxes/agent-skills",
  "skills": [
    "docker-agent-config",
    …
    "lab-greeting"
  ]
}
```

`-q` prints names only. The store is a folder per skill. One of Docker's:

```console
$ cd ~/.local/state/sandboxes/sandboxes/agent-skills/docker-build-strategies && find . | sort
.
./SKILL.md
./agents
./agents/openai.yaml
./assets
./assets/Dockerfile.go
./assets/Dockerfile.nodejs
./assets/Dockerfile.python
./assets/dockerignore-example
./checks
./checks/verification.md
./references
./references/layer-caching.md
./references/multi-stage-builds.md
./scripts
./scripts/verify-build.sh
./skill.yaml
```

`SKILL.md` is what every agent reads, and its front matter's `description` decides when the agent loads it:

```text
---
name: docker-build-strategies
description: Use this skill when writing, reviewing, or optimizing Dockerfiles, even if the user just says their image is too large, their build is slow, or they need to harden a container for production. Covers multi-stage builds, layer caching, .dockerignore, non-root users, and image size optimization.
license: Apache-2.0
compatibility: Requires Docker 23.0+ (BuildKit default). On Docker 20.10–22.x, set DOCKER_BUILDKIT=1 before building.
---
```

The rest are the skill's own files. `references/` holds longer documents the agent reads when it needs them, `assets/` templates, `scripts/` tools it can run and `checks/` how to verify the result. `skill.yaml` is the repository's metadata: `owns`, `use_when`, `do_not_use_when` and `delegates_to`, which here hands Compose work to `docker-compose-patterns`.

Beside the store, `agent-skills-metadata/sources.json` remembers where each added skill came from:

```json
{
  "version": 1,
  "skills": {
    "docker-agent-run": {
      "repository": "https://github.com/docker/skills",
      "commit": "9409d298801263c70f21f8aa529708c48576f264"
    },
    …
  }
}
```

That record is what `update` uses:

```console
$ sbx skills update
Skill "docker-agent-config" is already up to date
…
Skill "docker-sandboxes-network-credentials" is already up to date
$ sbx skills update lab-greeting
error: skill "lab-greeting" was not installed from a repository; install it from a repository
  try: sbx skills add --help
[exit 1]
```

`update` with names updates just those. `lab-greeting` was imported, so it has no entry in `sources.json`.

`rm` asks first, and without a terminal it can't:

```console
$ sbx skills rm lab-notes
error: stdin is not a terminal; use --force to skip confirmation
  try: sbx skills rm --help
[exit 1]
$ sbx skills rm lab-notes --force
Removed skill "lab-notes"
```

### Importing from your host

If you already keep skills for an agent on your machine, `import` copies them in:

```console
$ sbx skills import --help
…
The following directories are checked in order:
  ~/.agents/skills
  ~/.claude/skills
  ~/.config/opencode/skills
  ~/.copilot/skills
  ~/.cursor/skills
  ~/.factory/skills

When the same skill appears in more than one directory, the first copy is used
and the others are skipped with a warning.

Importing a skill that is already installed replaces it completely, including
removing files that are no longer present. You will be prompted before a skill
is replaced; use --force to skip all prompts.

Symlinks at the top level are followed if they point to a directory. Symlinks
within skill folders and loose files at the top level are skipped.

Imported skills are available to Claude, Codex, Copilot, Cursor, Droid, and
OpenCode.
…
```

For the lab, `lab-greeting` went into `~/.agents/skills` and `~/.claude/skills`, and `lab-notes` into `~/.cursor/skills`:

```console
$ sbx skills import --dry-run
Would import skill "lab-greeting"
No skills directory found at /home/learner/.config/opencode/skills; nothing to import.
No skills directory found at /home/learner/.copilot/skills; nothing to import.
Would import skill "lab-notes"
No skills directory found at /home/learner/.factory/skills; nothing to import.
Dry run: 2 skill(s) would be imported into /home/learner/.local/state/sandboxes/sandboxes/agent-skills
Warning: skipping skill "lab-greeting" from /home/learner/.claude/skills: already imported from an earlier source
$ sbx skills import
Warning: skipping skill "lab-greeting" from /home/learner/.claude/skills: already imported from an earlier source
Importing skill "lab-greeting"
No skills directory found at /home/learner/.config/opencode/skills; nothing to import.
No skills directory found at /home/learner/.copilot/skills; nothing to import.
Importing skill "lab-notes"
No skills directory found at /home/learner/.factory/skills; nothing to import.
Imported 2 skill(s) into /home/learner/.local/state/sandboxes/sandboxes/agent-skills
Note: sandboxes sharing skills read-only link store entries at start, so a newly imported skill appears there after their next start; read-write sandboxes see it immediately. Agents may also scan skills only on startup.
```

The copy from `~/.agents/skills` won, as the help's order says. The docs' table puts `~/.claude/skills` first; 0.46.0 did not. Import again to copy changes from the host, since `update` won't. An import over a skill added from a repository cuts its link to the repository.

Inside a sandbox, the store appears where each agent looks (from the docs):

| Agent | Host source | Mounted in the sandbox at |
|---|---|---|
| Claude Code | `~/.claude/skills` | `/home/agent/.claude/skills` |
| Codex and Devin | `~/.agents/skills` | `/home/agent/.agents/skills` |
| Copilot | `~/.copilot/skills` | `/home/agent/.copilot/skills` |
| Cursor | `~/.cursor/skills` | `/home/agent/.cursor/skills` |
| Droid | `~/.factory/skills` | `/home/agent/.factory/skills` |

Every agent gets the whole store, whichever folder a skill came from. The store's own path:

| Platform | Shared store |
|---|---|
| macOS | `~/Library/Application Support/com.docker.sandboxes/sandboxes/agent-skills` |
| Linux | `~/.local/state/sandboxes/sandboxes/agent-skills`, or under `$XDG_STATE_HOME` |
| Windows | `%LOCALAPPDATA%\DockerSandboxes\sandboxes\state\agent-skills` |

`sbx reset` empties it.

### The mount mode

`--skills` on `run` or `create` picks how a sandbox gets the store, once, at creation:

- `readonly`, the default: the store's entries are linked into the agent's directory, read-only. The directory stays writable for kits.
- `readwrite`: the store is mounted over the directory, and the sandbox's writes change the store.
- `off`: no store.

```console
$ sbx run --skills=off claude
$ sbx settings set skills.defaultMode readonly
```

`skills.defaultMode` sets the default. Its description: "Default for an omitted --skills flag or sbx.yaml `skills:` key: "off", "readonly", or "readwrite". Applies to sandboxes created after the change; existing sandboxes' mounts are never retroactively changed." Changing the mode of a sandbox means recreating it.

The docs warn: "A sandbox with `readwrite` access can modify skills that other sandboxes load, including sandboxes with `readonly` access. Read-only access prevents writes from that sandbox but does not isolate it from changes to the store." A skill is an instruction the agent follows, so one agent could plant instructions for all the others. Keep `readwrite` for sandboxes you'd trust to edit your skills, and `off` for anything you want outside that circle.

## Docker Skills

`docker/skills` is Docker's own set: Dockerfiles, Compose, project setup, guarding destructive commands, Docker Agent and Sandboxes. Each client installs it its own way, and none needs another (from the docs):

| Client | Install |
|---|---|
| Claude Code | `/plugin marketplace add docker/skills`, then `/plugin install docker-skills@docker` |
| GitHub Copilot CLI | `copilot plugin marketplace add docker/skills`, then `copilot plugin install docker-skills@docker` |
| Cursor | a team marketplace imported from `https://github.com/docker/skills` by someone allowed to add one (Teams or Enterprise), then **Install** under **Customize** |
| Codex CLI | `codex plugin marketplace add docker/skills`, then install from `/plugins` and start a new session |
| Gemini CLI | `gemini extensions install https://github.com/docker/skills` |
| Google Antigravity | `npx skills add docker/skills --agent antigravity`, into the workspace's `.agents/skills/` |
| Other agents | `npx skills add docker/skills`, project-scoped, or `--global` for your user |
| Docker Sandboxes | `sbx skills add docker/skills` |
| Docker Agent | install with the skills CLI or copy them into its discovery paths, then `skills: true` in `agent.yaml` |

For Docker Agent, `skills: true` goes on the agent, and a list of names limits it (from the docs):

```yaml
agents:
  root:
    model: dmr/ai/qwen3
    instruction: Help with Docker development tasks.
    skills: true
    toolsets:
      - type: filesystem
```

For a fixed version, clone a tag and copy each folder under `skills/` whole, `SKILL.md` and all:

```console
$ git clone --branch vX.Y.Z --depth 1 https://github.com/docker/skills.git
```

Installed is not loaded. The plugin view, `npx skills list` or `sbx skills ls` show the files are there. To see whether the agent uses them, start a new session and ask for a matching task, such as "Review my Dockerfile for cache efficiency and non-root execution. Tell me which installed skill you loaded, and show its `SKILL.md` path" (from the docs), then compare what it quotes with the file. Update each install with the tool that owns it: the client for plugins, `npx skills update`, `sbx skills update`, or `sbx skills import` again and a restart for imported sandbox skills. A copied folder never updates; replace it whole with the next tag.

```quiz
id: header-secret-name
question: "You register `sbx mcp add tracker --url https://mcp.tracker.dev/mcp --header 'Authorization: Bearer ${token}'`. Which command stores the value the gateway will send?"
options:
  - text: "`sbx secret set mcp:tracker:token`"
    correct: true
  - text: "`export token=…` before starting the sandbox"
    why: "Placeholders name stored secrets, never environment variables."
  - text: "`sbx secret set tracker --ref 'op://Work/Tracker/token'`"
    why: "Header secrets need a stored value under the mcp:<server>:<placeholder> name, and don't take --ref or --command."
  - text: "`sbx secret set mcp:tracker:token --sandbox mysbx`"
    why: "Header secrets are global only."
explain: "The pattern is `mcp:<server>:<placeholder>`. After setting or rotating it, restart the sandbox or sandboxd; a connected gateway keeps the old value."
```

```quiz
id: static-load
question: "Sandbox `dev` was created with `--static-mcp notion`. You now register `linear` and want its tools in `dev` without losing the session. What do you run?"
options:
  - text: "`sbx mcp load linear --sandbox dev`"
    correct: true
  - text: "`sbx run --name dev --static-mcp notion,linear`"
    why: "The static set is fixed at creation; passing the flag on reattach doesn't change it."
  - text: "Nothing: the agent calls mcp-add"
    why: "Static mode doesn't expose mcp-find, mcp-add or mcp-config-set."
  - text: "Remove and recreate `dev`"
    why: "That works, but loses the session, and load does it live."
explain: "`mcp load` attaches a registered server to a running sandbox in either mode, and agents see the tools through tools/list_changed. The server stays attached across restarts."
```

```quiz
id: git-mode-choice
question: "You want two agents to work on two features at once in one sandbox, and nothing to change in your working tree until you review it. Which setup?"
options:
  - text: "One `--clone` sandbox, each task on its own branch, then `git fetch sandbox-<name>`"
    correct: true
  - text: "One direct-mode sandbox with two agent sessions"
    why: "Direct mode edits your working tree at once and has one branch."
  - text: "One host worktree for both tasks"
    why: "A worktree has one branch, and the agent there can't use Git at all."
  - text: "`--clone` alone keeps the two tasks apart"
    why: "It makes one clone; the tasks still need separate branches or worktrees inside it."
explain: "Clone mode keeps changes in the sandbox until you fetch. Branches keep the tasks apart; host worktrees would need one sandbox per task."
```

```quiz
id: loopback-service
question: "A dev server in sandbox `demo` listens only on 127.0.0.1:4321, and you can't change that. How do you open it in your browser?"
options:
  - text: "`ssh -L 4321:127.0.0.1:4321 demo.sbx`, then http://localhost:4321"
    correct: true
  - text: "`sbx ports demo --publish 4321`"
    why: "A published port reaches the sandbox's interface, so the service must listen on 0.0.0.0 or [::]."
  - text: "Open http://host.docker.internal:4321"
    why: "That name is for reaching the host from the sandbox, not the other way."
  - text: "Nothing works until the server binds 0.0.0.0"
    why: "SSH local forwarding reaches loopback addresses inside the sandbox."
explain: "The daemon accepts forwarded connections only to loopback addresses in the sandbox, which is exactly where this server listens."
```

```quiz
id: skill-refresh
question: "You imported `team-style` from ~/.claude/skills and have since edited it on the host. `sbx skills update team-style` fails. How do you get the new version into the store?"
options:
  - text: "Run `sbx skills import` again"
    correct: true
  - text: "`sbx skills update --force team-style`"
    why: "update has no --force, and imported skills have no repository to update from."
  - text: "Nothing; the store links to ~/.claude/skills"
    why: "import copies into the store; later host edits aren't seen."
  - text: "`sbx reset`"
    why: "That empties the store and much more."
explain: "Only skills added from a repository are recorded in sources.json, which update reads. An import replaces the stored copy completely."
```

```quiz
id: host-ollama
question: "An agent in a sandbox must call Ollama on your host at port 11434. Which pair of steps works?"
options:
  - text: "`sbx policy allow network localhost:11434`, and point the agent at http://host.docker.internal:11434"
    correct: true
  - text: "Point the agent at http://127.0.0.1:11434"
    why: "Inside the sandbox that is the sandbox itself."
  - text: "`sbx ports <name> --publish 11434`"
    why: "Publishing goes from host to sandbox, the opposite direction."
  - text: "`sbx policy allow network host.docker.internal:11434`"
    why: "The proxy translates the name to localhost first, so the rule must name localhost."
explain: "The request goes through the sandbox's proxy and policy like any other, after host.docker.internal becomes localhost."
```

## Practice

```checklist
id: sandbox-workflows
title: Work with your sandboxes
intro: "On a machine where local sandboxes run and you are signed in with `sbx login`. Remove what you add at the end."
items:
  - id: mcp-remote
    text: "Register a remote MCP server you use with `sbx mcp add`, finish its OAuth flow, and read `sbx mcp auth status NAME` for the granted scopes."
  - id: mcp-header
    text: "Register a server with a `--header` that references a placeholder, store the secret, and check `sbx mcp inspect NAME` shows the secret as set but not its value."
  - id: mcp-modes
    text: "Create one sandbox with `--static-mcp` and one without. Ask each agent which MCP tools it has, and find mcp-find in only one of them."
  - id: mcp-load
    text: "Register a second server while the static sandbox runs, `sbx mcp load` it, and confirm the agent sees its tools without restarting."
  - id: ssh
    text: "Run `sbx setup ssh`, read the included config file, and `ssh NAME.sbx`. Try `ssh NAME.sbx -- env` with a variable exported in your shell, and explain why it isn't there."
  - id: editor
    text: "Connect VS Code or Cursor to the sandbox, and open the workspace folder at its host path."
  - id: clone
    text: "Start a `--clone` sandbox on a repository, have the agent commit on a new branch, and fetch it with `git fetch sandbox-NAME`. Stop the sandbox and fetch again to see it fail."
  - id: worktree
    text: "Run a sandbox on a host worktree and ask the agent for `git status`. Explain the error."
  - id: signing
    text: "Configure `key::` signing inside a sandbox and make a signed commit; check it with `git log --show-signature` on the host."
  - id: ports
    text: "Start a server on 127.0.0.1 in a sandbox. Publish its port and fail to reach it, then reach it through `ssh -L`."
  - id: host-service
    text: "Run a server on your host, allow `localhost:PORT` in the policy, and curl it from the sandbox through host.docker.internal."
  - id: skills
    text: "`sbx skills add docker/skills --skill docker-build-strategies`, start a new agent session, and ask it which skill it loaded and where the SKILL.md is."
  - id: cleanup
    text: "Remove the sandboxes with `sbx rm --force`, the servers with `sbx mcp rm`, their secrets with the commands rm printed, and the skill with `sbx skills rm --force`."
```

```mistakes Common mistakes
- **Double quotes around a header placeholder.** Your shell expands `${api-key}` to nothing before `sbx` sees it; use single quotes.
- **Expecting a rotated header secret to apply at once.** A connected gateway keeps the old value; restart the sandbox or sandboxd.
- **Treating local MCP servers as sandboxed.** `--command` and `--local` servers run on your host with your permissions.
- **Silencing the SSRF guard by habit.** `--skip-ssrf-check` also drops the checks on OAuth metadata and its redirects.
- **Passing `--static-mcp` when reattaching.** The set is fixed at creation; use `sbx mcp load`.
- **Editing the managed SSH block.** `sbx setup ssh` overwrites it; put your own options outside it.
- **Binding an SSH forward to every interface.** `-L 0.0.0.0:…` lets other machines reach the sandbox's service.
- **Removing a clone-mode sandbox before fetching.** The clone and its branches go with it.
- **Giving the agent a host worktree and asking it to commit.** It has no Git there; commit from the host.
- **Signing with a key path inside the sandbox.** Host paths don't exist there; use `key::` and the forwarded agent.
- **Pointing a sandbox at 127.0.0.1 for a host service.** Use host.docker.internal and allow localhost:PORT.
- **Running `readwrite` skills in a sandbox you don't trust.** Its agent can rewrite the instructions every other sandbox loads.
```
