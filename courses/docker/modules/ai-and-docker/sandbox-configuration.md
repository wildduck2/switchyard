---
id: sandbox-configuration
title: Configuring sandboxes
summary: "Configure Docker Sandboxes from the host. Store service, dynamic, custom and registry secrets that a proxy injects without the value entering the VM, and find where each one lives. Approve kit credentials with bindings and forward an SSH agent. Read and change the host settings and predict their effective value. Describe a whole sandbox in an sbxenv.yaml with arguments, workspaces, secrets, host commands and ports, and read its plan. Then choose the model an agent talks to, pass a GPU through, and route pulls and traffic through a registry mirror and an upstream proxy."
minutes: 45
sandbox: none
objectives:
  - Explain how the host proxy injects a credential, and store service, dynamic, imported, custom and registry secrets at the right scope
  - Find where secrets, bindings and settings are kept, list and remove them, and read the errors sbx prints when it cannot sync them to sandboxes
  - Read, set and unset host settings, and predict the effective value from the environment variable, the override and the default
  - Write an sbxenv.yaml with arguments, workspaces, secrets, bindings, host commands and ports, and read what sbx env plan shows for it
  - Choose the model and provider an agent uses, pass a GPU through, and configure a registry mirror and an upstream proxy for each kind of traffic
sources:
  - title: Configuration
    url: https://docs.docker.com/ai/sandboxes/configuration/
  - title: Credentials
    url: https://docs.docker.com/ai/sandboxes/configuration/credentials/
  - title: Settings
    url: https://docs.docker.com/ai/sandboxes/configuration/settings/
  - title: Environment files
    url: https://docs.docker.com/ai/sandboxes/configuration/environment-files/
  - title: Models
    url: https://docs.docker.com/ai/sandboxes/configuration/models/
  - title: GPU passthrough
    url: https://docs.docker.com/ai/sandboxes/configuration/gpu-passthrough/
  - title: Registry mirror
    url: https://docs.docker.com/ai/sandboxes/configuration/registry-mirror/
  - title: Upstream proxy
    url: https://docs.docker.com/ai/sandboxes/configuration/upstream-proxy/
resources:
  - title: "sbx secret reference"
    url: https://docs.docker.com/reference/cli/sbx/secret/
    kind: reference
    note: "Every secret subcommand and flag, generated from the CLI."
  - title: "sbx env run reference"
    url: https://docs.docker.com/reference/cli/sbx/env/run/
    kind: reference
    note: "The environment commands and their flags."
  - title: "The credential capability"
    url: https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/capabilities/com.docker.sandbox/credential@1.md
    kind: spec
    note: "How a v3 kit declares a service, its API key and OAuth fields, and where the proxy injects them."
  - title: "llmman providers"
    url: https://github.com/llmmanorg/llmman/blob/main/docs/providers.md
    kind: docs
    note: "The hosted providers the bundled model service can forward to, with each one's API-key variable."
  - title: "Authentication workflows"
    url: https://docs.docker.com/ai/sandboxes/workflows/authentication/
    kind: guide
    note: "Sourcing agent credentials from 1Password and AWS Secrets Manager, step by step."
---

## Where configuration lives

The last lesson started sandboxes with flags. Everything a flag does lasts for one sandbox. What you set up once for every sandbox lives in four places on the host:

| Place | What it holds | Command or file | Scope |
|---|---|---|---|
| Secrets | API keys, tokens, registry passwords, and commands or vault references that produce them | `sbx secret` | Global, or one sandbox |
| Credential bindings | Which credential mechanisms and domains you approved for a kit | `~/.config/sbx/credentials.yaml` | Global |
| Settings | Host-wide behavior: clipboard, kit sources, disk sizes, proxies, mirrors | `sbx settings` | Every local sandbox |
| Environment files | A whole sandbox: agent, workspaces, variables, secrets, ports, host commands | `sbxenv.yaml` and `sbx env` | One project |

None of these live inside a sandbox. The VM gets placeholders, mounts and variables; the values stay on your machine.

Every capture in this lesson comes from `sbx` v0.46.0 in a lab container on a Linux arm64 node, as in the last lesson. It has no KVM and no Docker sign-in, so no sandbox runs there, but secrets, settings and environment plans work, and the lesson shows what they print. Where a command also tried to reach sandboxes, it printed a `401 Unauthorized`; the lesson says what that means each time.

## How a credential reaches an agent

An agent calls its model provider over HTTPS. The request leaves the VM through the **host proxy** from the last lesson, and the proxy does three things (from the docs):

> When a sandbox makes an outbound request, the host-side proxy decides three things: whether the request **matches** a service the kit (or built-in agent) declares, what **header** to write, and what **value** to inject. The kit declares the match and the header; you provide the value on the host. For proxy-managed credentials, the real value never enters the sandbox — the agent sees only a sentinel like `proxy-managed`.

So Claude Code inside a sandbox sees `ANTHROPIC_API_KEY=proxy-managed`. It sends that to `api.anthropic.com`. The proxy recognizes the domain as the `anthropic` service, replaces the header with the key from your keychain, and forwards the request. A process that reads every variable and file in the VM finds only the sentinel.

A kit can opt out for OAuth with `passthrough: true`, which "sends the real token response into the sandbox and reduces credential isolation" (from the docs).

There are four ways to give the proxy a value (from the docs, shortened):

| Form | What it is | Use it when |
|---|---|---|
| Stored secret (`sbx secret set`) | A value or a dynamic source in your OS keychain, keyed by service | The default for any built-in or kit-declared service |
| Custom secret (`sbx secret set-custom`) | A value keyed to a domain and an environment variable | The agent checks the variable's format, or the secret travels in a request body |
| OAuth | A sign-in flow on the host; the token never enters the sandbox | The agent supports it: Claude Code, Codex, Cursor, Droid |
| Registry credential (`sbx secret set --registry`) | Authentication for pulling images and kits | Templates or kits in a private registry |

When more than one source has a value for the same service, the stored secret wins. Giving a value and approving its use are separate steps: **credential bindings** record what you approved, not the value.

For agents that talk to several providers, such as OpenCode and Docker Agent, "the proxy selects credentials based on the API endpoint being called" (from the docs).

## Stored secrets

### The commands

`sbx secret --help` explains the two kinds (from the help):

```console
$ sbx secret --help
Manage stored secrets for sandbox environments.

SERVICE SECRETS (e.g. "github", "anthropic", "openai")
  When a sandbox starts, the proxy uses stored secrets to authenticate API
  requests on behalf of the agent. The secret is never exposed directly.
  Scoped globally (shared across all sandboxes) or to a specific sandbox.

REGISTRY SECRETS (e.g. "ghcr.io", "myregistry.azurecr.io")
  Used to pull private template images and kit artifacts before sandbox
  creation. Unlike service secrets, registry credentials are host-only by
  default. They are not injected into sandboxes unless --all-sandboxes or
  --sandbox is set (the credential never enters the sandbox filesystem).
  Use "sbx secret set --registry <host> --password-stdin" to store them.

Usage:
  sbx secret COMMAND

Available Commands:
  import      Import secrets detected in host environment variables
  ls          List stored secrets
  rm          Remove a secret
  set         Create or update a secret
  set-custom  (Experimental) Create or update a custom secret
…
```

The global flags `--cloud` and `-D` are cut; every `sbx` help ends with them.

### Built-in services

A **service** is a name the proxy knows: which domains get the credential and which variables `sbx secret import` reads. The help of `sbx secret set` lists the names it accepts:

```text
Available services: anthropic, copilot, cursor, devin, droid, github, google, groq, mistral, nebius, openai, openrouter, xai
```

The docs table covers eleven of them (from the docs):

| Service | Variables | Domains the proxy injects into |
|---|---|---|
| `anthropic` | `ANTHROPIC_API_KEY` | `api.anthropic.com`, `console.anthropic.com`, `claude.ai`, `mcp-proxy.anthropic.com` |
| `cursor` | `CURSOR_API_KEY` | `api2.cursor.sh`, `api3.cursor.sh`, `repo42.cursor.sh`, `cursor.com` |
| `droid` | `FACTORY_API_KEY` | `api.factory.ai`, `app.factory.ai`, `relay.factory.ai` |
| `github` | `GH_TOKEN`, `GITHUB_TOKEN` | `api.github.com`, `github.com`, `raw.githubusercontent.com`, `gist.github.com`, `copilot.github.com`, `api.githubcopilot.com` |
| `google` | `GEMINI_API_KEY`, `GOOGLE_API_KEY` | `generativelanguage.googleapis.com`, `oauth2.googleapis.com`, `aiplatform.googleapis.com`, `vertexai.googleapis.com` |
| `groq` | `GROQ_API_KEY` | `api.groq.com` |
| `mistral` | `MISTRAL_API_KEY` | `api.mistral.ai` |
| `nebius` | `NEBIUS_API_KEY` | `api.studio.nebius.com`, `api.tokenfactory.nebius.com` |
| `openai` | `OPENAI_API_KEY` | `api.openai.com`, `openai.com`, `chatgpt.com`, `www.chatgpt.com` |
| `openrouter` | `OPENROUTER_API_KEY` | `openrouter.ai` |
| `xai` | `XAI_API_KEY` | `api.x.ai` |

`copilot` and `devin` are in the help's list but not in the table; they belong to the Copilot and Devin agents.

A kit can declare its own service, such as `my-service`, and you store its value the same way, with `sbx secret set my-service`. There is no registration step; the kit's declaration and your secret meet on the name. The kits lesson shows the declaration.

### Storing a value

```console
$ sbx secret set anthropic
```

With no other flag, this prompts for the value; with no service either, a prompt lets you pick one. The help shows the other ways in:

```text
  # Non-interactive via stdin (e.g., from a secret manager or env var)
  echo "$ANTHROPIC_API_KEY" | sbx secret set anthropic

  # Start OpenAI OAuth flow and store global OAuth tokens
  sbx secret set openai --oauth
```

The flags of `sbx secret set`, in full (from the help):

```text
Flags:
      --all-sandboxes                   Inject registry credentials into every sandbox (requires --registry)
      --command string                  Use a command's standard output as the secret value
  -f, --force                           Overwrite an existing secret when --token is used
  -h, --help                            help for set
      --no-verify                       Skip checking the --ref or --command source when storing it
      --oauth                           Start OAuth flow and store OAuth tokens (openai/global only) With --cloud: openai or anthropic, stored only in the cloud (never the local secrets-engine)
      --password-stdin                  Read registry password or token from stdin (use with --registry)
      --ref string                      Use a 1Password op:// reference or AWS Secrets Manager ARN as the secret source
      --refresh string                  Secret refresh policy: on-demand or after a duration (default: 55m)
      --registry string                 Registry hostname for pull credentials (e.g. ghcr.io)
      --registry-auth-endpoint string   Trusted HTTPS auth endpoint for a cross-host registry realm
      --sandbox string                  Scope the secret to one sandbox instead of its default scope
      --show-error                      Show resolver standard error if the initial check fails (may contain secrets)
  -t, --token string                    Secret value (less secure: visible in shell history)
      --username string                 Registry username (use with --registry; omit for token-only auth)
```

- **`-t`/`--token`** puts the value on the command line, so it lands in your shell history and in the process list. Use the prompt or stdin.
- **`--oauth`** runs the sign-in flow on the host for `openai`, the only service it supports locally. Codex uses it; Claude Code signs in with `/login` inside the sandbox.
- **`--sandbox NAME`** scopes the secret to one sandbox. Service secrets are global by default. A sandbox-scoped secret wins over the global one, and removing it brings the global one back.

Adding, changing or removing a service secret "takes effect in existing local sandboxes without a restart, including secrets configured with `--command` or `--ref`" (from the docs).

### Where the value is kept

The store depends on the OS (from the docs):

- **macOS**: the system Keychain.
- **Windows**: the Windows Credential Manager.
- **Linux**: the Secret Service of the desktop keyring, such as GNOME Keyring or KDE Wallet. The Ubuntu package depends on GNOME Keyring.

A Linux host with no Secret Service, such as a headless server, some WSL setups or this lab container, falls back to files. Every `set` in the lab printed this first:

```text
No keychain detected - this secret will be stored on disk, protected by file permissions rather than a password
```

The files are under `$XDG_CONFIG_HOME/com.docker.sandboxes`, which is `~/.config/com.docker.sandboxes` when the variable is unset. After storing three service secrets, one registry credential and two custom secrets, the lab had this (shortened to one entry of each kind):

```console
$ ls -la ~/.config/com.docker.sandboxes
total 16
drwx------ 4 root root 4096 Sep 29 03:40 .
drwx------ 4 root root 4096 Sep 29 03:40 ..
drwx------ 3 root root 4096 Sep 29 03:40 com.docker.sandboxes
drwx------ 3 root root 4096 Sep 29 03:40 com.docker.sandboxes-auth
$ find ~/.config/com.docker.sandboxes -maxdepth 4
/home/learner/.config/com.docker.sandboxes
/home/learner/.config/com.docker.sandboxes/com.docker.sandboxes
/home/learner/.config/com.docker.sandboxes/com.docker.sandboxes/sandboxes
/home/learner/.config/com.docker.sandboxes/com.docker.sandboxes/sandboxes/.posixage.lock
/home/learner/.config/com.docker.sandboxes/com.docker.sandboxes/sandboxes/ZG9ja2VyL3NhbmRib3gvY3JlZGVudGlhbHMvXy9vcGVuYWk=
/home/learner/.config/com.docker.sandboxes/com.docker.sandboxes/sandboxes/ZG9ja2VyL3NhbmRib3gvY3JlZGVudGlhbHMvXy9vcGVuYWk=/secretpass
/home/learner/.config/com.docker.sandboxes/com.docker.sandboxes/sandboxes/ZG9ja2VyL3NhbmRib3gvY3JlZGVudGlhbHMvXy9vcGVuYWk=/metadata.json
…
/home/learner/.config/com.docker.sandboxes/com.docker.sandboxes-auth
/home/learner/.config/com.docker.sandboxes/com.docker.sandboxes-auth/sandboxes-auth
/home/learner/.config/com.docker.sandboxes/com.docker.sandboxes-auth/sandboxes-auth/.posixage.lock
```

- Every directory is **`drwx------`**, mode `0700`: only the owner can enter it. "Any user or process that can read the file can retrieve the stored credentials, so treat the directory as sensitive" (from the docs).
- Each secret is a directory with a **`secretpass`** file and a **`metadata.json`**.
- The directory names are base64. `ZG9ja2VyL3NhbmRib3gvY3JlZGVudGlhbHMvXy9vcGVuYWk=` decodes to `docker/sandbox/credentials/_/openai`. The registry credential decodes to `docker/sandbox/credentials/_/registry:registry.example.com`, and a custom secret to `docker/sandbox/custom-secrets/_/…`, ending in its placeholder, base64 again. All six were global or host-only, and all had `_` in the same position.

If a Secret Service starts later, new secrets go to the keychain again. Prefer a keychain where one exists: it controls access per application, and a file only per user.

### Dynamic sources

A **dynamic source** stores how to get the value instead of the value. `sbx` resolves it on the host when the proxy needs it; the sandbox still sees only the sentinel.

- **`--ref`** takes a 1Password reference, `op://Vault/Item/field`, or an AWS Secrets Manager ARN. The `op` or `aws` CLI must be installed and signed in on the host. Set `OP_ACCOUNT` or `AWS_PROFILE` when you run `sbx secret set` to pin an account or profile; `sbx` uses it every time it resolves.
- **`--command`** runs a command through your shell and uses its standard output, trimmed.

```console
$ sbx secret set github --command 'gh auth token'
$ sbx secret set anthropic --ref 'op://Work/Anthropic/credential' --refresh 30m
```

`sbx` checks the source when you store it. In the lab, a command that works:

```console
$ sbx secret set openai --command 'echo sk-lab-not-real'
No keychain detected - this secret will be stored on disk, protected by file permissions rather than a password
Verified: command resolved successfully.
Saved command secret for service "openai" in scope "(global)"
error: saved global secret but failed to apply it to existing sandboxes: list sandboxes for credential synchronization: list runtimes: request failed: 401 Unauthorized: user is not authenticated to Docker: no default account profile set: secret not found no valid user session found, please sign in to Docker to proceed; rerun the original secret set command after restoring access to sandboxd
  try: sbx login
[exit 1]
```

- **`Verified`**: the command ran and printed something.
- **`Saved command secret … in scope "(global)"`**: the command is stored, not its output.
- **The `error:`** is the second step. After saving, `sbx` asks the daemon to push the change into every existing sandbox, and listing sandboxes needs a sign-in. The secret is saved; the exit code 1 is about the sync. With a sign-in and no sandboxes, this step has nothing to do.

A command that fails is refused, and its error output is hidden unless you ask:

```console
$ sbx secret set anthropic --command 'false'
error: verify command failed (exit_status): command: exit status 1; use --no-verify to store without resolving now
  try: sbx secret set --help
[exit 1]
$ sbx secret set anthropic --command 'echo oops >&2; exit 3' --show-error
error: verify command failed (exit_status): command: exit status 3 resolver stderr: oops; use --no-verify to store without resolving now
  try: sbx secret set --help
[exit 1]
$ sbx secret set anthropic --command 'false' --no-verify --refresh on-demand
Saved command secret for service "anthropic" in scope "(global)"
…
```

The keychain notice is cut from these three, and the sync error from the last.

- **`--show-error`** adds `resolver stderr: oops`. It is off by default because a vault tool's error output "can contain sensitive information" (from the docs). You cannot combine it with `--no-verify`.
- **`--no-verify`** stores a source that cannot resolve now, for example because you will sign in to `op` later.
- **`--refresh`** sets how long a resolved value is cached: 55 minutes by default, any duration, or `on-demand` to resolve on every use.

`--ref` and `--command` exclude each other and cannot be combined with `--token`, `--oauth` or `--registry`.

A command secret **runs from a fresh temporary directory on the host**, not from your project. The help is blunt about why (from the help):

```text
Command secrets run from a fresh temporary directory on the host during
verification and refresh. The host temporary directory must be absolute and must
remain outside writable sandbox mounts. Relative references such as ./helper or
cat token no longer resolve against the project or daemon working directory. Use an absolute
helper path outside shared workspaces. sbx does not copy helpers, inspect their
dependencies, or confine their execution. Helpers and any code or configuration
they load must remain outside writable sandbox mounts.
```

The command runs on your host, as you, whenever the proxy needs the value. If the helper lived in the workspace, the agent could rewrite it and get its code run on your machine. Keep helpers in an absolute path outside every mount, and don't put a secret in the command text: the daemon stores and replays it.

### Importing from your shell

`sbx secret import` reads the variables in the services table from the shell you run it in. In the lab, with two keys set on the `docker exec` command line:

```console
$ OPENAI_API_KEY=sk-lab GROQ_API_KEY=gsk-lab sbx secret import --dry-run
Would import groq from GROQ_API_KEY (last 4: -lab)
Would import openai from OPENAI_API_KEY (last 4: -lab)
$ OPENAI_API_KEY=sk-lab GROQ_API_KEY=gsk-lab sbx secret import --all
✓ Imported groq from GROQ_API_KEY (last 4: -lab)
✓ Imported openai from OPENAI_API_KEY (last 4: -lab)

Imported 2 secret(s).
```

The keychain notice is cut from both.

- **No flag** walks each detected variable with a Y/n prompt and the last four characters.
- **`--dry-run`** shows what it would do and writes nothing.
- **`--all`** imports without prompts, but skips a service whose stored value differs.
- **`--force`** overwrites.

A second run, with `openai` now stored as `sk-lab` and the shell holding `sk-lab2` (stderr hidden):

```console
$ OPENAI_API_KEY=sk-lab2 sbx secret import --all
Skipped openai: stored value differs from env (last 4: stored=-lab, env=lab2). Re-run with --force to overwrite.

Imported 0 secrets (1 skipped).
$ OPENAI_API_KEY=sk-lab2 sbx secret import --dry-run
Would overwrite openai: stored last 4 -lab → env OPENAI_API_KEY last 4 lab2
$ OPENAI_API_KEY=sk-lab2 sbx secret import openai --force
✓ Updated openai from OPENAI_API_KEY (last 4: lab2)

Imported 1 secret(s).
```

One case is not protected. In the first run, `openai` already held the command secret from the last section, and `--all` imported over it without a word; a repeat of that test gave the same `Imported`. `--all` treated the command secret as nothing to skip. Check `sbx secret ls` before importing over a dynamic source.
- **A service name**, such as `sbx secret import openai`, imports one.

The help adds a rule the docs don't state: services that already have an OAuth token are skipped, because "the OAuth token takes precedence at runtime so any api-key import would never be used" (from the help).

### Listing and removing

```console
$ sbx secret ls
SCOPE         TYPE       NAME                   SECRET
(global)      service    anthropic              (stored)
(global)      service    groq                   (stored)
(global)      service    openai                 (stored)
(host only)   registry   registry.example.com   ********

CUSTOM SECRETS
SCOPE      TARGETS           ENV       PLACEHOLDER               SECRET
(global)   api.example.com   API_KEY   sbx-cs-jr4utEHFGDUkGl3A   labval**
[exit 0]
```

- **SCOPE**: `(global)`, `(host only)` for a registry credential that stays on the host, or a sandbox name.
- **TYPE**: `service` or `registry`. Custom secrets have their own table.
- **SECRET**: `(stored)` for these, which in the lab were a command, a command and an import; `********` for the registry token. The docs' example shows a stored GitHub token as `gho_GCaw4o****...****43qy`, its first ten and last four characters.
- **The custom secret's SECRET** is `labval**` for the value `labvalue`: its first six characters. A short value is almost readable in this list; anyone who can run `sbx secret ls` as you sees it.

The listing flags: `-g` for global only, `--sandbox NAME`, `--service NAME`, `-q` for names only and `--json`:

```console
$ sbx secret ls -q
anthropic
groq
openai
sbx-cs-jr4utEHFGDUkGl3A
registry.example.com
$ sbx secret ls --json
{
  "secrets": [
    {
      "scope": "global",
      "type": "service",
      "name": "anthropic",
      "secret": "(stored)"
    },
…
    {
      "scope": "host-only",
      "type": "registry",
      "name": "registry.example.com",
      "secret": "********"
    }
  ],
  "custom_secrets": [
    {
      "scope": "global",
      "targets": [
        "api.example.com"
      ],
      "env": "API_KEY",
      "placeholder": "sbx-cs-jr4utEHFGDUkGl3A",
      "secret": "labval**"
    }
  ],
  "shadowed_services": [],
  "env_only_count": 0
}
```

Two records are cut. `-q` names custom secrets by their placeholder. The JSON adds two fields the table hides: `shadowed_services` and `env_only_count`. Both were empty or zero in the lab, and neither the help nor the docs describe them.

`sbx secret rm` asks before deleting, and cannot ask without a terminal:

```console
$ sbx secret rm openai
SCOPE      SERVICE   SECRET
(global)   openai    ******
error: stdin is not a terminal; use --force to skip confirmation
[exit 1]
$ sbx secret rm openai -f
SCOPE      SERVICE   SECRET
(global)   openai    ******
Deleted secret for service "openai" in scope "(global)"
error: failed to revoke global secret from sandboxes: …
       failed to reload daemon OAuth state (retry sbx secret rm "openai" --force): …
  try: sbx login && sbx secret rm --force -- openai
[exit 1]
```

The two 401 messages are cut to `…`. The secret is deleted; the revoke from running sandboxes needs a sign-in, as the save did. Its aliases are `remove`, `delete` and `unset`. The other forms (from the help):

- `sbx secret rm openai --sandbox my-sandbox` removes a sandbox-scoped secret.
- `sbx secret rm --placeholder VALUE` removes a custom secret.
- `sbx secret rm --registry ghcr.io -f` removes the host-only and all-sandboxes entries of a registry; add `--all-sandboxes` to remove only the second.
- `sbx secret rm --all` removes "every stored secret across every scope (service secrets, custom secrets, OAuth tokens, and registry credentials)".

`sbx reset` also deletes every stored secret.

### MCP secrets

Records whose names start with `mcp:` belong to the MCP gateway of a later lesson: OAuth client secrets and custom header values for MCP servers. They appear in `sbx secret ls`, stay on the host, and are never injected into sandboxes; the gateway uses them to connect to servers for the agent.

### GitHub and SSH

The `github` service is what makes `gh` work inside a sandbox. Resolve it from your host's GitHub CLI, so it refreshes when `gh` does:

```console
$ sbx secret set github --command 'gh auth token'
```

Git over SSH uses your **SSH agent** instead. Forwarding is on by default: when `SSH_AUTH_SOCK` is set in the shell that creates, starts or joins a sandbox, `sbx` forwards that agent into the VM and sets `SSH_AUTH_SOCK` there. "Processes inside the sandbox can request signatures from the forwarded agent, but they can't read or copy a private key" (from the docs). Commit signing with SSH keys works the same way, if the key is loaded in the host's agent.

Two settings control it; both need a daemon restart:

```console
$ sbx settings set ssh.agentSocketPath "$SSH_AUTH_SOCK"
$ sbx settings set ssh.agentForwardingEnabled false
$ sbx daemon restart
```

The first pins one socket, such as the 1Password agent's, for every sandbox; it stores the path, not the variable. The second turns forwarding off. Outbound SSH still passes the network policy.

## Custom secrets

A service secret goes into a header the kit names. Two cases don't fit: an agent that checks the format of its key variable when it starts, and a key that travels in a request body. For those, `sbx secret set-custom` (experimental) keys the secret to hosts and a variable instead (from the help):

```text
Custom secrets work via a placeholder: the sandbox sees the placeholder value
instead of the real secret. When the sandbox makes an outbound request to the
target host, the proxy replaces the placeholder with the real secret in the
request headers — the secret never enters the sandbox directly.
```

The docs are wider than the help: the proxy replaces the placeholder "anywhere in the request". In the lab:

```console
$ sbx secret set-custom --host api.example.com --env API_KEY --value labvalue
No keychain detected - this secret will be stored on disk, protected by file permissions rather than a password
Saved custom secret placeholder "sbx-cs-jr4utEHFGDUkGl3A" for target "api.example.com" env "API_KEY" in scope "(global)"
Generated placeholder: sbx-cs-jr4utEHFGDUkGl3A
You may need to update environment variable API_KEY inside existing sandboxes to "sbx-cs-jr4utEHFGDUkGl3A" (the placeholder value).
error: saved custom secret but failed to apply global updates to running sandboxes: …
  try: sbx login
[exit 1]
```

- **`--host`** is the domain whose requests get the real value. Repeat it for several. `*` matches one label and `**` any number, so `*.example.com` covers `api.example.com` and `**.example.com` also covers `v2.api.example.com`. IP addresses work too.
- **`--env`** is the variable that holds the placeholder inside the sandbox.
- **The placeholder** is `sbx-cs-` and 16 random characters. New sandboxes get it in `API_KEY`; existing ones may need it set by hand, as the message says.
- **`--placeholder`** chooses the shape, for an agent that checks it. `{rand}` becomes random characters:

```console
$ sbx secret set-custom --host '*.example.org' --env ORG_KEY --placeholder lab-{rand} --value orgvalue
Saved custom secret placeholder "lab-X1LRKafEPQn3X5NQ" for target "*.example.org" env "ORG_KEY" in scope "(global)"
…
```

- **`--value`** is the secret itself, visible in shell history like `--token`. `--ref` and `--command` work as for service secrets, but a custom secret resolves **on demand** by default; `--refresh` with a duration caches it.
- **`--sandbox`** scopes it to one sandbox.
- **With `--cloud`**, `--host` takes exact names only, and the cloud proxy sets a header instead of replacing a placeholder: `--header` (default `Authorization`), `--format` (default `Bearer %s`) and `--name`.

The docs' example is private npm packages from GitHub Packages. The `github` service doesn't cover `npm.pkg.github.com`, so add a custom secret for it:

```console
$ sbx secret set-custom \
    --sandbox my-sandbox \
    --host npm.pkg.github.com \
    --env NODE_AUTH_TOKEN \
    --command 'gh auth token'
```

Then, inside the sandbox, point npm at the variable in the project's `.npmrc`, and keep `${NODE_AUTH_TOKEN}` literal so npm reads it:

```ini
@my-org:registry=https://npm.pkg.github.com
//npm.pkg.github.com/:_authToken=${NODE_AUTH_TOKEN}
```

npm sends the placeholder to `npm.pkg.github.com`, and the proxy swaps in the token. For an existing sandbox, set `NODE_AUTH_TOKEN` to the printed placeholder with `sbx run -e` or in `/etc/sandbox-persistent.sh`.

Prefer service secrets when a kit declares the service: the kit handles the wiring, and you only give the value.

## Credential bindings

A secret is a value. A **binding** is your approval that a kit may use it, and where. Bindings live in `~/.config/sbx/credentials.yaml` (`%APPDATA%\sbx\credentials.yaml` on Windows):

```yaml
bindings:
  anthropic:
    apiKey:
      domains: [api.anthropic.com]
  github:
    apiKey:
      domains: [api.github.com, github.com]
```

- Each key is a service name.
- **`apiKey`** approves injecting the service's stored key.
- **`oauth`** approves the service's OAuth flow; its domains include the token endpoint and the kit's resource hosts.
- **`domains`** records the domains you approved. When a kit asks for one outside the list, `sbx` asks again.

The file holds no credential. Declining writes no entry at all. The lab had no `~/.config/sbx` yet, because no kit had asked.

**Third-party kits need a binding** for every credential they use, whatever their schema version. The built-in kits shipped with `sbx` don't. A third-party v2 kit that extends a built-in agent needs your approval for the credentials it inherits.

The first time a third-party kit needs a credential, `sbx` walks you through it: pick a stored value or type one, approve the domains, and it writes the entry. Without a terminal (CI, or `--detached`) there is nobody to ask (from the docs):

> In `sbx`, the sandbox starts with the credential withheld when no binding exists. For a required credential, `sbx` prints a warning rather than failing sandbox creation.

So an unattended run can start without the key it needs. Run the kit once interactively, or write `credentials.yaml` before the unattended run.

A binding gates whether a kit can use a credential; the kit's injection rules and the network policy still limit which requests carry it.

## Registry credentials

Templates and kits can come from private registries, and agents can push images. `sbx secret set --registry` stores registry logins at one of three scopes (from the help):

```text
- By default, credentials are used for template and kit pulls on the host.
  They are never injected into a sandbox.
- With --all-sandboxes, credentials are used for host pulls and injected by
  the proxy into every new sandbox's registry login. The credentials never
  enter the sandbox.
- With --sandbox, credentials are injected into the specified sandbox only.
```

In the lab, a host-only token:

```console
$ echo labtoken | sbx secret set --registry registry.example.com --password-stdin
No keychain detected - this secret will be stored on disk, protected by file permissions rather than a password
Saved registry secret for "registry.example.com" in scope "(host only)" (username: (token-only)).
[exit 0]
$ echo labtoken | sbx secret set --registry registry.example.com --username lab --password-stdin
No keychain detected - this secret will be stored on disk, protected by file permissions rather than a password
error: registry secret already exists for "registry.example.com" in scope "(host only)"; rerun with -f to overwrite
[exit 1]
```

- **`--password-stdin`** reads the token from a pipe, so it stays out of history: `gh auth token | sbx secret set --registry ghcr.io --password-stdin`.
- **`--username`**: without it the credential is **token-only**, which GHCR and GitLab accept. ACR with an admin account needs one.
- **A second `set`** for the same registry and scope is refused without `-f`.
- This save needed no sandbox sync, so it exited 0.

Store `--all-sandboxes` credentials before creating sandboxes: "Existing sandboxes don't pick up all-sandboxes registry credentials added later" (from the docs). Add one to an existing sandbox with `--sandbox` instead. Prefer `--sandbox` in general; it limits which agents can push.

Docker Hub needs none of this: `sbx` uses your `sbx login` session. `sbx kit pull` and `push` for v2 kits use these credentials for other registries, and fall back to the Docker credential store, so a `docker login` works too. V3 kits are published with Buildx, which uses `docker login`.

### A separate authentication host

A registry's `401` answer names where to get a token, the `realm` of its `WWW-Authenticate: Bearer` header. When that is another host, such as a self-hosted GitLab registry at `registry.example.com` whose realm is `https://gitlab.example.com/jwt/auth`, tell the proxy to trust it:

```console
$ echo "$GITLAB_PAT" | sbx secret set --sandbox my-app \
    --registry registry.example.com \
    --username "$GITLAB_USER" \
    --registry-auth-endpoint https://gitlab.example.com/jwt/auth \
    --password-stdin
```

The advertised realm must use HTTPS and match the host and path exactly: `/jwt/auth/`, with a slash, is not covered. The URL can't carry credentials, a query or a fragment. Without the flag, the proxy accepts only endpoints on the registry's own host and built-in pairs such as Docker Hub's authentication host.

## Settings

### Reading them

`sbx settings` reads and writes through the daemon, and starts it if needed. The table, from the lab with one override set:

```console
$ sbx settings ls
KEY                                         VALUE                              TYPE     SOURCE     RESTART   DESCRIPTION
claude.remoteControl                        false                              bool     default              Allow Claude Code's /remote-control channel to …
clipboard.imagePaste                        false                              bool     default              Allow sandboxed agents to read the host clipboa…
diagnostics.autoUpload                                                         string   default              Tri-state consent for automatic diagnostics bun…
diagnostics.autoUploadErrorCooldownInDays   1                                  int      default              Minimum days between automatic diagnostics uplo…
env.rememberHostCommands                    false                              bool     default              Let an approval of an environment's host comman…
kit.allowExtractedAgents                    true                               bool     default              Admit the pinned kit references that replace fo…
kit.allowLocalKits                          true                               bool     default              Allow installing kits from local directories or…
kit.allowedSources                          ["docker.io/","localhost:5000/l…   json     override             JSON array of allowed kit source prefixes (e.g.…
kit.ignoreTransparencyLog                   false                              bool     default              Verify keyless kit signatures without requiring…
kit.requireSignature                        false                              bool     default              Require a valid signature from a trusted signer…
kit.trustedSigners                          [{"identityRegexp":"^.*@docker\…   json     default              JSON array of trusted signer policies (key-base…
mcp.forceLocalGateway                       false                              bool     default    yes       Force the local MCP gateway even when entitled …
model.providers                             {}                                 json     default              JSON object of inference endpoints for `sbx run…
no_proxy                                                                       string   default    yes       No-proxy exception list for sandbox, daemon, an…
no_proxy.daemon                                                                string   default    yes       No-proxy exception list for daemon and supporte…
no_proxy.sandbox                                                               string   default    yes       No-proxy exception list for sandbox egress only…
platform.allowExperimentalFeatures          true                               bool     default              Allow experimental features.
platform.images.registryMirror                                                 string   default              Registry mirror host for Docker Hub-resolving t…
platform.images.useDHI                      false                              bool     default              Use Docker Hardened Image (DHI) equivalents (dh…
proxy                                                                          string   default    yes       Upstream proxy for sandbox, daemon, and support…
proxy.daemon                                                                   string   default    yes       Upstream proxy for daemon and supported CLI hos…
proxy.integratedAuth                        false                              bool     default    yes       Enable integrated NTLM/Kerberos authentication …
proxy.sandbox                                                                  string   default    yes       Upstream proxy for sandbox egress only (overrid…
sandbox.disk.dockerVolume                   10g                                string   default              Size of a sandbox's /var/lib/docker volume (min…
skills.defaultMode                          readonly                           string   default              Default for an omitted --skills flag or sbx.yam…
ssh.agentForwardingEnabled                  true                               bool     default    yes       Allow clients to forward an SSH agent into sand…
ssh.agentSocketPath                                                            string   default    yes       Optional fixed host SSH agent socket path. Empt…
ssh.autoCreate                              false                              bool     default    yes       Create a sandbox on SSH connect when it does no…
ssh.defaultAgent                            shell                              string   default    yes       Built-in agent used for SSH auto-created sandbo…
ssh.defaultTemplate                                                            string   default    yes       Template image override for SSH auto-created sa…
ssh.workspaceRoot                                                              string   default    yes       Host directory holding SSH auto-created sandbox…
tls.allowNegativeSerial                     false                              bool     default    yes       Accept server certificates with a negative seri…

Some fields were truncated; use --no-trunc or --json to see them in full.

RESTART=yes: existing daemon-side consumers require `sbx daemon restart`. Supported CLI clients and new sandboxes use their current proxy settings immediately.
```

- **KEY**: dotted names, grouped by prefix.
- **VALUE**: the effective value. An empty cell is an empty string.
- **TYPE**: `bool`, `int`, `string` or `json`; `set` parses the value by it.
- **SOURCE**: `default`, `override` (written by `sbx settings set`) or `envvar`.
- **RESTART**: `yes` means existing daemon-side users of the setting keep the old value until `sbx daemon restart`.
- **`platform.allowExperimentalFeatures`** is `true` by default in v0.46.0. The docs' examples still set it to `true` before experimental features.

`--no-trunc` prints one block per setting instead, and `--json` prints full records:

```console
$ sbx settings ls --no-trunc
Key:         claude.remoteControl
Value:       false
Type:        bool
Source:      default
Description: Allow Claude Code's /remote-control channel to authenticate with its own session token instead of the host credential.
…
$ sbx settings get clipboard.imagePaste
false
$ sbx settings get clipboard.imagePaste --json
{
  "default": false,
  "description": "Allow sandboxed agents to read the host clipboard for image paste (Ctrl+V).",
  "env_var": "DOCKER_SANDBOXES_CLIPBOARD_IMAGE_PASTE",
  "key": "clipboard.imagePaste",
  "source": "default",
  "type": "bool",
  "value": false
}
```

`get` without `--json` prints only the value, ready for a script. The record adds the **default** and the **environment variable** that can override the setting, where it has one. The two flags of `list` exclude each other.

In the lab, `sbx settings ls --json 2>&1 | jq` failed with `jq: parse error: Invalid numeric literal at line 1, column 5`. The `2>&1` was the cause:

```console
$ sbx settings ls --json 2>&1 | head -2
WARN: analytics: failed to get machine ID: getting machine id: machineid: no machine-id found
[
```

The container has no `/etc/machine-id`, so `sbx` warns on standard error, and `2>&1` put the warning in front of the JSON; jq stopped at `WARN:`. The JSON itself is on standard output. When the daemon isn't running, `Starting sandboxd daemon...` is printed first too, as it was at the top of the table above (cut there). Pipe only standard output into jq.

### Changing them

```console
$ sbx settings set sandbox.disk.dockerVolume 20g
Setting "sandbox.disk.dockerVolume" updated: value=20g source=override
[exit 0]
$ sbx settings set ssh.agentForwardingEnabled false
Setting "ssh.agentForwardingEnabled" updated: value=false source=override
This setting takes effect only after a daemon restart: run `sbx daemon restart`.
[exit 0]
$ sbx settings unset ssh.agentForwardingEnabled
This setting takes effect only after a daemon restart: run `sbx daemon restart`.
Override for "ssh.agentForwardingEnabled" removed; setting now evaluates from env var or default.
[exit 0]
```

Values are checked twice, by the CLI and by the daemon:

```console
$ sbx settings set clipboard.imagePaste maybe
error: parse value for "clipboard.imagePaste": expected bool (true/false), got "maybe"
  try: sbx settings set --help
[exit 1]
$ sbx settings set no.such.key 1
error: setting "no.such.key" is not defined
  try: sbx settings list
[exit 1]
$ sbx settings set sandbox.disk.dockerVolume 100k
error: request failed: 400 Bad Request: value for "sandbox.disk.dockerVolume": size "100k" must be at least 512 MiB
[exit 1]
```

The first two have no `request failed`; the third is the daemon's `400 Bad Request`, from a check of the size's minimum.

Rules for `set` (from the docs):

- **JSON values replace the whole value.** `sbx settings set kit.allowedSources '["docker.io/","github.com/myorg/"]'` drops any source you don't list. Quote JSON so the shell passes it intact.
- **Setting a value equal to the default** removes the override.
- **Most changes apply within about five seconds.** `RESTART=yes` settings need a daemon restart, and some settings only apply when a sandbox is created: a new disk size or template default doesn't touch existing sandboxes.

One more: `set` accepts keys the table doesn't list. The models section below enables `feature.model`, which isn't in `sbx settings ls`, and the lab accepted it:

```console
$ sbx settings set feature.model true
Setting "feature.model" updated: value={"enabled":true,"variant":"","variantPayload":""} source=override
[exit 0]
```

It is stored as a feature flag object, not a boolean.

### Which value wins

For each setting, the first that exists wins (from the docs):

1. The setting's **environment variable**
2. A **user override** from `sbx settings set`
3. The built-in **default**

The environment variable is read by the **daemon**, when it starts. In the lab, setting it only for the CLI changed nothing:

```console
$ DOCKER_SANDBOXES_CLIPBOARD_IMAGE_PASTE=true sbx settings get clipboard.imagePaste
false
```

After stopping the daemon and starting it again with the variable set:

```console
$ sbx settings ls | grep -E '^(KEY|clipboard)'
KEY                                         VALUE                              TYPE     SOURCE    RESTART   DESCRIPTION
clipboard.imagePaste                        true                               bool     envvar              Allow sandboxed agents to read the host clipboa…
$ sbx settings set clipboard.imagePaste false
Setting "clipboard.imagePaste" updated: value=true source=envvar
DOCKER_SANDBOXES_CLIPBOARD_IMAGE_PASTE is set and takes precedence, so the effective value is unchanged; unset it for this change to take effect.
[exit 0]
$ sbx settings unset clipboard.imagePaste
Override for "clipboard.imagePaste" removed; setting now evaluates from env var or default.
[exit 0]
```

- **SOURCE `envvar`**: the daemon's environment set it.
- **`set` still stored `false`** as the override, and said the effective value stays `true`.
- **`unset`** removes the override, never the variable.

To go back, unset the variable in your shell and run `sbx daemon restart` from that shell. Some CLI commands read settings locally with their own environment, so the docs advise keeping the CLI's and the daemon's environments the same, or using overrides, which need no exports.

### The settings, by group

Each setting, its default, and what it does (from the docs and the table):

| Setting | Default | What it does |
|---|---|---|
| `clipboard.imagePaste` | `false` | Lets agents read images from the host clipboard with `Ctrl+V`. Text paste doesn't need it. Applies to running sandboxes. Variable `DOCKER_SANDBOXES_CLIPBOARD_IMAGE_PASTE` |
| `claude.remoteControl` | `false` | Lets Claude Code's `/remote-control` connection use its own session token instead of having the proxy replace it. Variable `DOCKER_SANDBOXES_CLAUDE_REMOTE_CONTROL` |
| `env.rememberHostCommands` | `false` | Remembers your approval of an environment file's host commands until they change |
| `ssh.agentForwardingEnabled` | `true` | Forwards the host's SSH agent. Restart |
| `ssh.agentSocketPath` | empty | A fixed agent socket for every sandbox; empty uses each client's `SSH_AUTH_SOCK`. Restart |
| `ssh.autoCreate`, `ssh.defaultAgent`, `ssh.defaultTemplate`, `ssh.workspaceRoot` | `false`, `shell`, empty, empty | Sandboxes created on an SSH connection; the workflows lesson covers them. Restart |
| `platform.images.registryMirror` | empty | A mirror for Docker Hub pulls. See below |
| `platform.images.useDHI` | `false` | Uses Docker Hardened Image templates: `docker/sandbox-templates:claude-code-docker` becomes `dhi/sbx-templates:claude-code-docker`, same tag. An explicit `--template` or kit image wins. Variable `DOCKER_SANDBOXES_USE_DHI` |
| `sandbox.disk.dockerVolume` | `10g` | The size of each new sandbox's `/var/lib/docker` volume, at least 512 MiB. `DOCKER_SANDBOXES_DOCKER_SIZE=30g sbx create …` overrides it for one sandbox |
| `kit.allowedSources` | `["docker.io/"]` | Prefixes remote kits must match, on a path boundary: `github.com/myorg/` doesn't allow `github.com/myorg-other/`. `["*"]` allows any. Variable `DOCKER_SANDBOXES_KIT_ALLOWED_SOURCES` |
| `kit.allowLocalKits` | `true` | Allows kits from local directories and ZIP files. Variable `DOCKER_SANDBOXES_KIT_ALLOW_LOCAL` |
| `kit.allowExtractedAgents` | `true` | Admits the pinned kits of agents that used to ship inside `sbx`, outside the allowlist and signature rules. Variable `DOCKER_SANDBOXES_KIT_ALLOW_EXTRACTED_AGENTS` |
| `kit.requireSignature` | `false` | Rejects unsigned kits and kits not signed by a trusted signer. ZIP kits are always rejected. Variable `DOCKER_SANDBOXES_KIT_REQUIRE_SIGNATURE` |
| `kit.trustedSigners` | Docker employees | Keyless identities with their issuer, or public keys. The default trusts `@docker.com` identities attested by Google. Variable `DOCKER_SANDBOXES_KIT_TRUSTED_SIGNERS` |
| `kit.ignoreTransparencyLog` | `false` | Accepts keyless signatures made with `--tlog-upload=false`, which must carry a timestamp authority's timestamp. Variable `DOCKER_SANDBOXES_KIT_IGNORE_TLOG` |
| `mcp.forceLocalGateway` | `false` | Uses the local MCP gateway when your account would use the SaaS one. Restart |
| `diagnostics.autoUpload` | empty | `yes`, `no`, or empty for no decision (prompts, never uploads) |
| `diagnostics.autoUploadErrorCooldownInDays` | `1` | At most one automatic upload per this many days, across all errors |
| `proxy`, `proxy.sandbox`, `proxy.daemon`, `no_proxy`, `no_proxy.sandbox`, `no_proxy.daemon`, `proxy.integratedAuth` | empty, `false` | The upstream proxy. See below |
| `tls.allowNegativeSerial` | `false` | Accepts certificates with negative serial numbers from a TLS-inspecting proxy. It doesn't make an untrusted CA trusted. Variable `DOCKER_SANDBOXES_TLS_ALLOW_NEGATIVE_SERIAL`. Restart |
| `skills.defaultMode` | `readonly` | The shared agent skills mount when `--skills` is omitted: `readonly`, `readwrite` or `off`. Existing sandboxes keep theirs |
| `model.providers` | `{}` | Your own inference endpoints. See below |
| `platform.allowExperimentalFeatures` | `true` | Allows experimental features |

The kit settings come back in the kits lesson, where you sign and verify one.

## Environment files

### One file for a whole sandbox

Flags, secrets and ports for a project are a lot to repeat. An **environment file**, `sbxenv.yaml`, declares them once; commit it, and everyone on the project gets the same sandbox. `sbx env` is experimental.

Keep the file **outside** the directories it mounts, beside the project:

```text
web-app-env/
├── sbxenv.yaml
└── web-app/
```

If the file were inside the workspace, the agent could edit what your next `sbx env run` applies, host commands included. `sbx` mounts the file read-only into the sandbox, and the docs say to keep it outside direct-mounted workspaces, or directly in a workspace root.

The lab's file:

```yaml
schemaVersion: "1"
name: web-app
agent: shell
workspace: ./web-app
args:
  channel:
    default: stable
    enum: [stable, beta]
env:
  NODE_ENV: test
  RELEASE_CHANNEL: ${{ env.args.channel }}
sandboxOptions:
  cpus: 2
  memory: 4g
ports:
  - sandbox: 3000
    host: 3000
```

### The commands

| Command | What it does |
|---|---|
| `sbx env plan [PATH...]` | Shows what applying would change; changes, approves and records nothing |
| `sbx env run [PATH...]` | Applies the approved plan, creates the sandbox if needed, and attaches. Later runs attach to the existing one |
| `sbx env create [PATH...]` | Applies and creates without attaching |
| `sbx env exec [PATH...] -- COMMAND` | Runs a command in the existing sandbox, starting it if stopped; runs no host commands |
| `sbx env rm [PATH...]` | Shows a destroy plan, then removes the sandbox and what it provisioned |

**PATH** is a directory, which means `sbxenv.yaml` in it and no other name, or a file. With no PATH, `sbx` reads `sbxenv.yaml` in the current directory. The help warns that a hidden `.sbxenv.yaml` in a project "was once read as a directory's own environment too, so a project still holding one now reads as having none" (from the help).

`--name` on any `sbx env` command overrides the name. Use the same name, and the same file paths, on every command for that sandbox, or `sbx env rm` won't find it.

Flags shared by the commands (from `sbx env plan --help`):

```text
      --clone                       Override workspace.clone in sbxenv.yaml (see 'sbx create --clone')
      --env-arg stringArray         (Experimental) Value for an argument the environment file declares, as name=value (can be repeated)
      --env-args-file stringArray   (Experimental) File of name=value environment arguments, one per line (can be repeated); --env-arg overrides
  -h, --help                        help for plan
      --kit-arg stringArray         (Experimental) Value for an argument a kit declares, as name=value for every kit or kit.name=value for one (can be repeated); overrides the args a kits: entry pins in sbxenv.yaml
      --kit-args-file stringArray   (Experimental) File of name=value kit arguments, one per line (can be repeated); --kit-arg overrides
      --name string                 Name for the sandbox, overriding 'name:' in sbxenv.yaml and the derived <agent>-<directory> (every 'sbx env' command addressing this environment needs the same value)
      --skip-host-commands          Plan without the host lifecycle commands the environment declares
```

`run` and `create` add `-y`/`--auto-approve`, and `run` adds `-d`/`--detached`. `rm` has no `--clone` or kit flags, and adds `-f`/`--force` and `--prune-bindings` ("Also remove this environment's bindings from the global credentials.yaml"). `exec` takes the flags of `docker exec`: `-it`, `-e`, `--env-file`, `-u`, `-w`, `--privileged`, and a `-d` marked "not supported". Its usage is `sbx env exec [flags] [PATH...] -- COMMAND [ARG...]`; without `--`, every argument is the command, as in the help's `sbx env exec go test ./...`.

### Reading a plan

`sbx env plan` works without a sign-in, so the lab could run it:

```console
$ sbx env plan ./envlab
── LOAD ENVIRONMENT
   reading environment file…
     /work/envlab/sbxenv.yaml
   ✓ environment loaded
── ENVIRONMENT PLAN
   web-app

   workspace:  (present, not recorded as applied, needs your approval)
     path: /work/envlab/web-app

   env:
+    NODE_ENV: test
+    RELEASE_CHANNEL: stable

+  sandbox:
+    name: web-app
+    agent: shell
+    sandboxOptions:
+      memory: 4g
+      cpus: 2

   ports:
+    - sandbox: 3000
+      protocol: tcp4
+      host: 3000

   Plan: + 4 to add, ~ 0 to change, - 0 to destroy.
   ✓ not approved yet; applying asks once
[exit 0]
```

- **LOAD ENVIRONMENT** lists every file read, with absolute paths.
- **`web-app`** is the environment's name.
- **`workspace:`** is the directory to mount, resolved from the file's own directory. `present` means it exists; `not recorded as applied, needs your approval` means this machine has never applied it.
- **`+` lines** are what will be added. `~` would be a change and `-` a removal.
- **`RELEASE_CHANNEL: stable`** is the argument's default, substituted.
- **`protocol: tcp4`** is the port's default protocol, filled in.
- **`not approved yet; applying asks once`**: `run` or `create` will show this plan and ask.

The plan compares the file with what this environment last applied and with what exists on the host, and omits what is unchanged and approved. So a second `plan` after a `run` shows only what moved.

### Arguments

Values that change between uses are **arguments**. Each needs exactly one of `default` or `required: true`, and can have a `description`, an `enum` or a `pattern` (a Go RE2 regular expression matched against the whole value; not with `enum`). Refer to one as `${{ env.args.NAME }}` in any value, but not in field names or inside `args` itself.

The lab tried each rule:

```console
$ sbx env plan ./envlab --env-arg channel=nightly
error: /work/envlab/sbxenv.yaml rejected a value: channel ("nightly" is not one of "stable", "beta"); its args: block declares what this argument accepts
  try: sbx env --help
[exit 1]
```

With a second file, `envlab3.yaml`, that declares a required `endpoint` and a `cpus` with `default: "2"` and `pattern: "[1-9][0-9]*"`:

```console
$ sbx env plan ./envlab3.yaml
error: /work/envlab3.yaml requires an argument: endpoint (API endpoint); supply it and re-run: --env-arg endpoint=<value>
  try: sbx env --help
[exit 1]
$ sbx env plan ./envlab3.yaml --env-arg endpoint=https://api.example.com --env-arg cpus=0
error: /work/envlab3.yaml rejected a value: cpus ("0" does not match pattern "[1-9][0-9]*"); its args: block declares what this argument accepts
  try: sbx env --help
[exit 1]
```

An **arguments file** has one `NAME=VALUE` per line, with `#` comments. Values are read literally and can contain `=`:

```text
# lab.args
endpoint=https://api.example.com/v1?a=b
cpus=3
```

```console
$ sbx env plan ./envlab3.yaml --env-args-file lab.args
…
   env:
+    API_ENDPOINT: https://api.example.com/v1?a=b

+  sandbox:
+    name: argslab
+    agent: shell
+    sandboxOptions:
+      cpus: 3
…
$ sbx env plan ./envlab3.yaml --env-args-file lab.args --env-arg cpus=8
…
+    sandboxOptions:
+      cpus: 8
…
```

The load lines and the plan summary are cut. Later argument files win over earlier ones, and `--env-arg` wins over every file.

`cpus: ${{ env.args.cpus }}` is unquoted in the file, so after substitution YAML reads `3` as an integer, which `cpus` needs. Quote a reference to keep it a string.

### What is expanded, and what is not

Three expressions are expanded, and nothing else:

- **`${{ env.args.NAME }}`**, an argument.
- **`${{ env.projectDir }}`**, the absolute project directory: where you run the command, or the directory of the first PATH (a file's directory if the PATH is a file).
- **`${{ env.fileDir }}`**, the absolute directory of the file the reference is written in. A shared file uses it to find scripts beside it.

The lab put two tricky values in `env`:

```yaml
env:
  LITERAL: $PATH:/opt/bin
  ESCAPED: $${{ env.args.channel }}
```

and the plan showed:

```text
+    ESCAPED: ${{ env.args.channel }}
+    LITERAL: $PATH:/opt/bin
```

`$PATH` is not expanded from your shell: "a `$` is literal text" (from the help). `$${{ … }}` produces the literal text `${{ … }}`. A substituted value is never expanded a second time.

### Merging files

Several PATHs merge in order, like Compose's `-f`: "Nested mappings merge by key, lists concatenate, and values from later files replace earlier scalar values" (from the docs). The lab's `envlab2/sbxenv.yaml` declares more fields, and a `local.sbxenv.yaml` beside it, kept out of Git, holds personal values:

```yaml
env:
  LOG_LEVEL: debug
sandboxOptions:
  memory: 12g
```

The merged plan, compared with the first file alone:

```console
$ sbx env plan ./envlab2/sbxenv.yaml ./envlab2/local.sbxenv.yaml
── LOAD ENVIRONMENT
   merging 2 environment files, each overriding the one before…
     /work/envlab2/sbxenv.yaml
     /work/envlab2/local.sbxenv.yaml
   ✓ environment loaded
…
   env:
+    ESCAPED: ${{ env.args.channel }}
+    LITERAL: $PATH:/opt/bin
+    LOG_LEVEL: debug
+    NODE_ENV: development

+  sandbox:
+    name: web-app
+    agent: shell
+    sandboxOptions:
+      memory: 12g
+      cpus: 4
…
   Plan: + 10 to add, ~ 0 to change, - 0 to destroy.
```

`env` merged by key: both variables are there. `memory` is a scalar, so `12g` from the later file won, and `cpus: 4` from the first stayed. Lists such as `ports` and `mcp.servers` concatenate, so "an entry declared in both appears twice" (from the help).

### Your own defaults

`~/.sbxenv.yaml` is a base layer under every project, merged only when you give **no** PATH:

```yaml
schemaVersion: "1"
agent: shell
workspace: ${{ env.projectDir }}
```

In the lab, from an empty directory `/work/proj`:

```console
$ cd /work/proj && sbx env plan
── LOAD ENVIRONMENT
   reading environment file…
     /home/learner/.sbxenv.yaml
   ✓ environment loaded
── ENVIRONMENT PLAN
   shell-proj

   workspace:  (present, not recorded as applied, needs your approval)
     path: /work/proj

+  sandbox:
+    name: shell-proj
+    agent: shell

   Plan: + 1 to add, ~ 0 to change, - 0 to destroy.
   ✓ not approved yet; applying asks once
[exit 0]
```

The name is **derived**: `<agent>-<directory basename>`, so `shell-proj`. The home file has two rules, and the lab broke each:

```console
$ cd /work/proj && sbx env plan
error: invalid /home/learner/.sbxenv.yaml: "name" is not allowed in a user-level environment file; .sbxenv.yaml is merged beneath every project, and "name" identifies a single one (to keep describing one project, move the file to that project's sbxenv.yaml)
  try: sbx env --help
[exit 1]
$ cd /work/proj && sbx env plan
error: invalid /home/learner/.sbxenv.yaml: "workspace" in a user-level environment file must be rooted at ${{ env.projectDir }}, which resolves to each invocation's project directory — write "workspace: ${{ env.projectDir }}" to mount each project's own directory (any other path names one directory and would mount it under every project; to keep describing one project, move the file to that project's sbxenv.yaml)
  try: sbx env --help
[exit 1]
```

The first run had `name: all` added; the second had `workspace: /work`. A subdirectory such as `${{ env.projectDir }}/src` is allowed. One trap from the help: changing the home file's `agent:` changes every derived name, "leaving sandboxes created under the previous name for "sbx env rm" to miss" (from the help).

### The fields

The top level (from the docs):

| Field | Required | Default | What it is |
|---|---|---|---|
| `schemaVersion` | Yes | | `"1"`, the only supported value |
| `name` | No | `<agent>-<workspace basename>` | The sandbox name; `--name` overrides it |
| `agent` | Yes | | A built-in agent or an agent kit's name |
| `args` | No | | Arguments, above |
| `kits` | No | | Kits to install at creation |
| `workspace` | No | No mount | The primary workspace |
| `additionalWorkspaces` | No | | More directories to mount |
| `env` | No | | Variables for the sandbox |
| `sandboxOptions` | No | | Creation options |
| `secrets` | No | | Credentials to provision |
| `bindings` | No | | Credential approvals |
| `registries` | No | | Registry pull credentials |
| `mcp` | No | | MCP servers |
| `ports` | No | | Published ports |
| `lifecycle` | No | | Host commands |

The file is checked strictly. Three broken files from the lab:

```console
$ sbx env plan ./envlab4.yaml
error: invalid /work/envlab4.yaml: unsupported schemaVersion "2" (supported: 1)
$ sbx env plan ./envlab5.yaml
error: /work/envlab5.yaml:3:1: unknown field "bogus"
$ sbx env plan ./envlab6.yaml
error: invalid /work/envlab6.yaml: secret "openai": must specify only one of 'value', 'ref', or 'command'
```

Each also printed `try: sbx env --help` and exited 1. An unknown field names its line and column.

**`workspace`** is a path string, or an object with `path` and `clone: true` for a private clone like `sbx create --clone`; `--clone` or `--clone=false` overrides it once. Relative paths resolve from the declaring file's directory, so `workspace: .` mounts the file's own directory. Omit it for a mountless sandbox. With no `name` and no mount, the sandbox is named after the project directory, "so an environment that mounts nothing is still the same sandbox every time" (from the help).

**`additionalWorkspaces`** is a list of `path` and `readOnly`. They mount after the primary one, and directly even when the primary is a clone. The multi-repository example from the docs:

```yaml
schemaVersion: "1"
name: web-platform
agent: codex
workspace: ./web-app
additionalWorkspaces:
  - path: ./shared-components
  - path: ./architecture-docs
    readOnly: true
```

The agent starts in `web-app`, can change `shared-components`, and can read `architecture-docs`. The lab's plan shows an extra workspace like this:

```text
   additionalWorkspaces:
     - path: /work/envlab2/docs  (present, not recorded as applied, needs your approval)
       readOnly: true
```

**`sandboxOptions`** (from the docs):

| Field | Default | What it is |
|---|---|---|
| `template` | | A custom template image |
| `memory` | | Such as `8g` or `512m` |
| `cpus` | `0` | `0` means the host default: all CPUs, capped at 16 on Linux arm64 hosts. A larger explicit count is allowed, up to the host's |
| `pullPolicy` | `always` | `always`, `missing` or `never` for the template |
| `profile` | | A governance profile |
| `skills` | Daemon default | `off`, `readonly` or `readwrite` for the shared skills store |
| `display` | `false` | A display socket for graphical apps |
| `gpu` | `false` | GPU passthrough, below |
| `usb` | | USB device selectors to pass through |

**`kits`** takes local directories, ZIP archives, OCI references, and Git URLs starting `git+https://` or `git+ssh://`. An explicit relative path (`.`, `..`, `./…`, `../…`, or a name ending in `.zip`) resolves from the declaring file's directory; a bare `kits/tool` is a registry reference. An object entry passes arguments:

```yaml
kits:
  - source: ./kits/tool
    args:
      version: ${{ env.args.channel }}
```

Remote sources must match `kit.allowedSources`. Pin Git kits with a `ref` URL parameter, and OCI kits with an immutable tag or a digest. The kits lesson builds one.

**`secrets`** maps service names to one of `value`, `ref` or `command`, stored at the **sandbox's scope** when the environment is created. The lab's file:

```yaml
secrets:
  openai:
    value: sk-lab-not-real
  github:
    command: echo gh-lab-not-real
    refresh: 30m
```

and its plan:

```text
   secrets:
+    github:
+      command: echo gh-lab-not-real
+      workdir: fresh host temporary directory
+      refresh: 30m
+    openai:
+      value: sha256:b2f5582267e5af96cd7bbe6f2db1b81fe78170d9c285505823a8457750a98142
```

A literal value shows as its SHA-256; `printf 'sk-lab-not-real' | shasum -a 256` prints the same digest. The digest shows a change without printing the value, but anyone who can read the file reads the value, so "Use a vault URI with `ref` or obtain the value at runtime with `command`" (from the docs). Commands show in full, with `workdir: fresh host temporary directory`, the rule from before. The other fields:

- **`snapshot: true`** resolves a `ref` or `command` once on the host after approval and stores the result as a literal. It never refreshes; recreate the environment to rotate it. It can't set `refresh` or `noVerify`. Cloud environments need it for dynamic sources.
- **`refresh`**, **`noVerify`**: as the CLI flags.
- **`backend`**: `sdk` or `cli`, how a `ref` is resolved.

**`bindings`** approves domains per service, merged into the global `credentials.yaml`. The plan showed `domains: api.github.com` for the lab's GitHub binding.

**`registries`** maps a registry host to a `secret`, and optionally a `username`, each a `value`, `ref` or `command`:

```yaml
registries:
  ghcr.io:
    secret:
      command: gh auth token
```

**`mcp.servers`** registers servers with the MCP gateway: `name`, and one of `url` or `command` with `args`. Registrations are host-wide and outlive `sbx env rm`.

**`ports`** publishes at creation: `sandbox` (required), `host` (ephemeral if omitted), `protocol` (`tcp`, `tcp4`, `tcp6`, `udp`, `udp4`, `udp6`; `tcp4` by default) and `hostIP` (loopback by default). Set `protocol: tcp` for both IPv4 and IPv6, and leave `hostIP` unset, because an explicit address binds one family. If a port can't be published, creation fails and the new sandbox is removed. Ports a kit exposes that you don't list get ephemeral host ports.

### Host commands

**`lifecycle`** runs commands **on your host, as you**, around the sandbox's life:

```yaml
lifecycle:
  initialize:
    - name: Prepare workspace
      command: test -d web-app || mkdir web-app
      timeout: 1m
  postCreate:
    - command: echo created
```

The lab's plan for them:

```text
   lifecycle:
     initialize:
+      - command: test -d web-app || mkdir web-app
+        workdir: /work/envlab2
+        timeout: 1m
+        name: Prepare workspace
+        envFiles:
+          - /work/envlab2/sbxenv.yaml
     postCreate:
+      - command: echo created
+        workdir: /work/envlab2
+        envFiles:
+          - /work/envlab2/sbxenv.yaml

   Plan: + 9 to add, ~ 0 to change, - 0 to destroy.

   this plan runs commands on this machine, outside the sandbox, with your own privileges
```

- **`initialize`** runs before anything else on every `create` and every `run`, even one that only attaches, so it can make the workspace the sandbox mounts. Make it safe to run twice.
- **`postCreate`** runs once, after a new sandbox is created, before `run` attaches.
- **`preRemove`** runs after you approve a removal and before anything is deleted. A failure is a warning, so a broken teardown can't make an environment unremovable. But if the commands add something, such as a stored credential, the removal stops, because `sbx` rebuilds the destroy plan and it no longer matches what you approved.
- Commands in a phase run in order and stop at the first failure. `sbx env exec` runs none.
- **`workdir`** defaults to the project directory; the plan shows it resolved. **`timeout`** caps a command, such as `90s`. **`name`** labels it in the output.
- **`envFiles`** in the plan lists the files the command came from; with two files merged, it listed both.

Each command gets `SBX_LIFECYCLE_PHASE`, `SBX_ENV_FILE`, `SBX_ENV_FILES`, `SBX_ENV_DIR`, `SBX_SANDBOX_NAME`, `SBX_AGENT` and `SBX_WORKSPACE`, plus the `sbx` process's own environment. It does **not** get the file's `env` values or resolved secrets.

A plan with host commands, or with a secret `command`, asks for approval **every time**, even when nothing changed; the last line of the plan above is the warning. `--auto-approve` approves one invocation, `--skip-host-commands` skips them, and `sbx settings set env.rememberHostCommands true` remembers an approval until the commands change.

### Approving, updating and removing

`create`, `run` and `rm` show their plan and ask. An interactive approval is recorded in the `sbx` state directory. A plan with no host commands then applies silently on later runs, until the file changes or a resource goes missing. `--auto-approve` approves one invocation and records nothing.

`sbx env run` on an existing sandbox applies new `env` values to the new agent session and reconciles MCP servers. Everything else (workspaces, kits, ports, secrets, bindings, `sandboxOptions`) applies only when the sandbox is created. To change them, `sbx env rm`, then run again.

`sbx env rm` builds its destroy plan from what exists: the sandbox, and every credential at its scope, including ones the file no longer declares. It removes only what the plan names. Bindings stay unless you pass `--prune-bindings`, which deletes the **whole** global binding of every service the file declares, even if other sandboxes use it. MCP registrations stay.

If creation fails, secrets are already provisioned, and bindings and MCP registrations may be too, because they happen first. Run `sbx env rm` with the same paths to remove the secrets.

For automation, the docs pair the same committed file with three commands:

```console
$ sbx env create --auto-approve
$ sbx env exec -- npm test
$ sbx env rm --force
```

`--force` approves the destroy plan and removes the sandbox even when it is in use, such as with an open SSH connection. The runner must have the tools and sign-ins that `ref` and `command` secrets need.

### Cloud environments

`sbx --cloud env` uses a file for a cloud sandbox (from the docs, shortened):

```yaml
schemaVersion: "1"
name: cloud-project
agent: shell
env:
  PROJECT_NAME: example
sandboxOptions:
  cpus: 2
  memory: 4g
```

```console
$ sbx --cloud env plan ./cloud.sbxenv.yaml
$ sbx --cloud env run --detached ./cloud.sbxenv.yaml
$ sbx --cloud env exec ./cloud.sbxenv.yaml -- printenv PROJECT_NAME
$ sbx --cloud env rm ./cloud.sbxenv.yaml
```

A cloud file cannot have `workspace`, `additionalWorkspaces`, clone options, `ports`, `registries` or MCP servers, nor GPU, USB, display, skills, templates or governance profiles; these are rejected before anything runs. Resource limits must match a cloud size. Secrets must be literal or `snapshot: true`. Lifecycle commands still run on your machine. Changes to secrets and bindings need a new sandbox. An interrupted create can be retried with the same file within 23 hours. The cloud lesson covers the rest.

## The model an agent uses

Agents call a hosted provider by default. `sbx run --model` points the built-in `claude`, `codex` and `opencode` agents at another model, local or hosted. It is experimental, and doesn't work with cloud sandboxes or v3 kits.

The docs enable it with two settings:

```console
$ sbx settings set platform.allowExperimentalFeatures true
$ sbx settings set feature.model true
```

In v0.46.0 the first is already `true`, and the second is the hidden feature flag the lab set earlier. `sbx run --help` doesn't list `--model`, but the flag exists:

```console
$ sbx run --bogus shell
error: unknown flag: --bogus
  try: sbx run --help
$ sbx run --model gemma4 shell
error: global network policy has not been initialized
  try: sbx policy init <allow-all|balanced|deny-all>
```

An unknown flag stops at parsing; `--model` got past it, to the missing network policy. `--gpu` did the same without its feature flag, so these hidden flags are always parsed; whether they are honored without the feature flag, the lab could not test.

### The bundled model service

The docs describe **`llmman`**, "a model management tool installed alongside `sbx`". The daemon starts it on the host and stops it with the daemon; it serves local models and forwards requests to hosted providers. It downloads its llama.cpp runtime at first start, keeps running after a sandbox exits, and shares its model store and loaded models across sandboxes. On Linux it first tries Docker or Podman to run the inference server in a container, then a downloaded binary, then `llama-server` on the `PATH`. The v0.46.0 Linux arm64 archive of the last lesson has no `llmman` file, and a search of the lab container after the daemon started found none, so check what your platform's release ships.

### Choosing a provider

| `--provider` | Where the model runs |
|---|---|
| Omitted, or `llmman` | A local model that `llmman` manages |
| `ollama` | Your existing Ollama, at `localhost:11434`; `sbx` doesn't install or start it |
| A hosted provider ID, such as `openai` or `anthropic` | That provider, through `llmman` |
| An ID from `model.providers` | Your own endpoint |

```console
$ sbx run --model gemma4 claude
$ sbx run --model gemma4 --provider ollama claude
$ sbx daemon restart
$ sbx run --provider openai --model gpt-5-nano codex
```

- A **local** model is a GGUF reference or short name, downloaded if needed. It runs on the host, so its memory and CPU are outside the sandbox's limits.
- A **hosted** provider needs its key in the environment of the shell that starts the daemon, because `llmman` inherits the daemon's environment. Export `OPENAI_API_KEY`, then `sbx daemon restart` from that shell; exporting it where you run `sbx run` does nothing to a running service. Secrets from `sbx secret set` are not given to `llmman`.
- To run a model with Docker Model Runner instead, the docs point to the guide "Run Claude Code in a Docker Sandbox with Docker Model Runner".

### Your own endpoint

`model.providers` is a JSON object of endpoints, keyed by provider ID. Check it first, because `set` replaces the whole object:

```console
$ sbx settings get model.providers
$ sbx settings set model.providers '{"company":{"url":"https://inference.example.com/v1","wire":"openai","apiKeyEnv":"COMPANY_API_KEY"}}'
$ sbx run --provider company --model <MODEL_NAME> claude
```

| Field | What it is |
|---|---|
| `url` | The base URL, usually ending in `/v1`, without `/chat/completions` or `/messages` |
| `wire` | The endpoint's API: `openai` (default) or `anthropic`. It describes the endpoint, whatever agent you run |
| `apiKeyEnv` | The host variable that holds the key; omit it for an endpoint without one |
| `name` | A display name; the ID by default |

The endpoint must be reachable from the host, and the key follows the same rule: export it and restart the daemon.

### Changing and overflowing

`sbx run --name NAME --model MODEL --provider ID` changes an existing sandbox's model. It recreates the sandbox's container; the workspace and kit volumes stay.

A small local model can hand requests that don't fit its context to a bigger one:

```console
$ sbx run --model gemma4 \
    --overflow-provider openai --overflow-model gpt-5-nano claude
```

Both overflow flags are required, and the local model must use `llmman`, not Ollama or a hosted provider. Requests that fit stay local; the rest go to the provider, with their contents, and cost money there.

## GPU passthrough

A sandbox's own kernel can't use your host's GPU driver. **GPU passthrough** (experimental) hands the whole GPU to the VM with **VFIO**, "a Linux feature that assigns a PCI device directly to a virtual machine" (from the docs). The host's driver lets go of the device and the sandbox drives the hardware itself.

The requirements are narrow:

- An **x86_64 Linux** host, not Arm, with an **NVIDIA** GPU that nothing else uses: a headless host, or a second GPU.
- **IOMMU** on in the BIOS, and the `iommufd` and `vfio_pci` modules loaded with `sudo modprobe -a iommufd vfio_pci`.
- A **driver bundle**: the `nvidia` and `nvidia-uvm` modules built for the sandbox's guest kernel, with NVIDIA's libraries and firmware, as an EROFS image at `/usr/libexec/nerdbox-nvidia-bundle.erofs`. `sbx` doesn't ship it.

Turn the flag on:

```console
$ sbx settings set platform.allowExperimentalFeatures true
$ sbx settings set feature.sandbox-gpu true
```

Each release publishes `nerdbox-nvidia-modules-x86_64.zip` with `nvidia.ko`, `nvidia-uvm.ko`, a `VERSION` file naming the driver they were built against, and a build script. The script runs a `linux/amd64` container that downloads the matching driver from `download.nvidia.com` and writes the bundle:

```console
$ curl -fSLO https://github.com/docker/sbx-releases/releases/latest/download/nerdbox-nvidia-modules-x86_64.zip
$ unzip nerdbox-nvidia-modules-x86_64.zip -d nvidia-modules
$ cd nvidia-modules
$ sudo ./prepare-nvidia-bundle.sh
```

`OUTPUT` changes where the bundle goes, and `ACCEPT_NVIDIA_LICENSE=1` accepts the license without a prompt, for CI. If the script can't write the path, it leaves the bundle in the current directory and prints the `install` command. A bundle built elsewhere is copied to `/usr/libexec` on the GPU host.

Then:

```console
$ sbx create --gpu claude .
$ sbx run --gpu claude
```

The flag counts at creation; on a reattach it does nothing. Each `sbx` release has its own guest kernel, so after every upgrade download the new archive and build the bundle again. If GPU workloads fail after an upgrade, that is why. If the script says a file was `not found in the driver download`, check the download, or adjust `DRIVER_LIB_FAMILIES` in the script for a driver that names a library differently.

## A registry mirror

Organizations often route Docker Hub pulls through their own registry. `platform.images.registryMirror` sends template and OCI kit pulls there:

```console
$ sbx settings set platform.images.registryMirror registry.example.com
$ sbx settings set platform.images.registryMirror registry.example.com/docker-remote
```

Give a host, a port if needed, and a path prefix if the mirror keeps Docker Hub content under one; no `https://`. Only references that resolve to Docker Hub are redirected, keeping their path, tag and digest; references to other registries are unchanged. If the mirror needs a login, store a registry credential for its host.

Docker **inside** the sandbox uses the mirror too, but only for some values (from the docs):

| Mirror setting | Template and kit pulls | Docker pulls inside the sandbox |
|---|---|---|
| `registry.example.com` | Mirrored | Mirrored |
| `registry.example.com:5000` | Mirrored | Mirrored |
| `registry.example.com/docker-remote` | Mirrored | Not mirrored |
| `localhost:5000` or `127.0.0.1` | Mirrored | Not mirrored |

- **Loopback** inside the sandbox means the sandbox itself, so it would point the sandbox's Engine at nothing.
- **A path prefix** means something else to Docker Engine's `registry-mirrors`, so it is left out.
- The sandbox's Engine talks to the mirror over **HTTPS**, so the sandbox must trust its certificate. An internal CA goes in with a kit, in the kits lesson.

Template and kit pulls use a change at once. A sandbox keeps the Engine mirror it was created with; recreate it to change that. `sbx settings unset platform.images.registryMirror`, or an empty value, turns mirroring off.

## An upstream proxy

The network policy decides **which** destinations a sandbox may reach. An **upstream proxy** is the corporate proxy that allowed traffic goes **through** to get there. It is experimental. `sbx` has two kinds of traffic, proxied separately:

- **Sandbox traffic**: everything from inside sandboxes.
- **Daemon traffic**: the daemon's own requests, such as image pulls, telemetry and feature flags. `sbx login` and `sbx diagnose --upload` use this scope too.

By default both use the **OS proxy settings**, PAC file included, and go direct if there are none. On macOS and Windows `sbx` follows changes live, so a VPN or network switch needs no restart.

### Setting one

```console
$ sbx settings set proxy http://proxy.corp:3128           # both kinds
$ sbx settings set proxy.sandbox socks5://proxy.corp:1080  # sandbox traffic only
$ sbx settings set proxy.daemon direct                     # daemon traffic only
```

A value is one of these (from the docs):

| Value | Meaning |
|---|---|
| unset | Fall back to the wider scope, then environment variables, then the OS proxy |
| `http://host:port`, `https://host:port` | An HTTP or HTTPS proxy |
| `socks5://host:port`, `socks5h://host:port` | A SOCKS5 proxy. `socks5` resolves names locally first; `socks5h` lets the proxy resolve them |
| `pac+http://host/proxy.pac`, `pac+https://…`, `file:///path/proxy.pac` | A PAC file |
| `system` | Force the OS proxy |
| `direct` | Force no proxy |

**Exclusions** use the same scopes, as a comma-separated list of hosts, domain suffixes, IPs or CIDR ranges, or `*` for everything:

```console
$ sbx settings set no_proxy "*.internal.corp,10.0.0.0/8"
$ sbx settings set no_proxy.sandbox "*.svc.cluster.local"
$ sbx settings set no_proxy.daemon "registry.internal"
```

A scoped list **replaces** the shared one for its scope; it doesn't add to it. Copy any shared entries it still needs. An exclusion grants no access: the request must still pass the network policy.

### Which proxy wins

For each kind of traffic, the first match (from the docs):

1. The scoped value: `proxy.sandbox` or `DOCKER_SANDBOXES_PROXY` for sandbox traffic, `proxy.daemon` for daemon traffic
2. The `proxy` setting
3. `HTTP_PROXY` or `HTTPS_PROXY` from the shell
4. The OS proxy (the default)
5. Direct

So with `proxy` set to a shared proxy and `proxy.sandbox` set to `direct`, sandboxes go direct and the daemon uses the proxy. `HTTP_PROXY`, `HTTPS_PROXY` and `NO_PROXY` keep old setups working; `DOCKER_SANDBOXES_PROXY` and `DOCKER_SANDBOXES_NO_PROXY` are the environment forms of the sandbox scope and never touch daemon traffic.

### When a change applies

- **Sandbox scope** is read when a sandbox's network proxy is created: new sandboxes get the change. Existing ones keep their proxy until `sbx daemon restart`; restarting the sandbox isn't enough.
- **Daemon scope** is read once, when the daemon starts.
- **CLI requests** such as `sbx login` read daemon-scoped settings on every call.
- **`DOCKER_SANDBOXES_*` variables** are read from the daemon's environment at start, so they need a restart, and they override stored settings until you unset them and restart.

This is why every proxy row in the settings table says `RESTART yes`.

### Proxy authentication

Put Basic credentials in the URL, `http://user:pass@host:port` or `socks5://user:pass@host:port`; this works everywhere. On Windows, a proxy that accepts only NTLM or Kerberos can use your Windows sign-in:

```console
$ sbx settings set proxy.integratedAuth true
```

It covers both kinds of traffic, prefers Negotiate over NTLM, and has no effect on macOS or Linux. The authentication happens on the host, after the network policy, so no credential enters the sandbox.

A TLS-inspecting proxy re-signs HTTPS with its own CA. The sandbox must trust that CA (the troubleshooting table of the last lesson), and if the proxy issues certificates with negative serial numbers, `tls.allowNegativeSerial` accepts them.

```quiz
id: settings-precedence
question: "The daemon was started from a shell with `DOCKER_SANDBOXES_CLIPBOARD_IMAGE_PASTE=true`. You run `sbx settings set clipboard.imagePaste false`. What is the effective value, and what makes it false?"
options:
  - text: "Still true; unset the variable in the shell and restart the daemon from it"
    correct: true
  - text: "False at once; an override beats the environment"
    why: "The environment variable comes first; `set` stores the override and says the effective value is unchanged."
  - text: "False after `sbx settings unset clipboard.imagePaste`"
    why: "unset removes only the override, never the variable."
  - text: "False if you run the next command with the variable unset"
    why: "The daemon read the variable when it started; the CLI's own environment doesn't change it."
explain: "Environment variable, then override, then default. The daemon inherits its environment at start, so only a restart without the variable brings the stored override back."
```

```quiz
id: custom-or-service
question: "A coding tool in the sandbox refuses to start unless `ACME_KEY` looks like `acme_` followed by 16 characters, and sends it in an `X-Acme-Key` header to api.acme.dev. No kit declares the service. How do you give it the key without the key entering the VM?"
options:
  - text: "`sbx secret set-custom --host api.acme.dev --env ACME_KEY --placeholder 'acme_{rand}'` with the value from a command or reference"
    correct: true
  - text: "`sbx secret set acme`"
    why: "acme isn't a built-in service and no kit declares it, so the proxy has no rule for its domain or header."
  - text: "`sbx run -e ACME_KEY=<the key>`"
    why: "That puts the real key into the sandbox's environment."
  - text: "Put the key in the workspace's .env file"
    why: "Every file in the workspace is readable inside the sandbox."
explain: "A custom secret gives the sandbox a placeholder in the shape the tool expects, and the proxy replaces it in requests to that host. `{rand}` fills 16 random characters, as the lab's `lab-X1LRKafEPQn3X5NQ` shows."
```

```quiz
id: env-update
question: "A sandbox made with `sbx env run` is running. You add a second entry to `ports` and change `NODE_ENV` in sbxenv.yaml, then run `sbx env run` again. What changes?"
options:
  - text: "The new agent session gets the new NODE_ENV; the port needs `sbx env rm` and a new run"
    correct: true
  - text: "Both apply; run reconciles the whole file"
    why: "Only env values and MCP servers are reconciled on an existing sandbox."
  - text: "Nothing; the sandbox must be removed for any change"
    why: "Updated env values apply to the next agent session."
  - text: "The port is published, NODE_ENV waits for a restart"
    why: "It's the other way round: ports apply only at creation."
explain: "Workspaces, kits, ports, secrets, bindings and sandboxOptions are applied when the sandbox is created. `sbx ports` can publish a port now, outside the file."
```

```quiz
id: registry-scope
question: "Only the sandbox `release` should push images to ghcr.io, and it already exists. Which command?"
options:
  - text: "`gh auth token | sbx secret set --sandbox release --registry ghcr.io --password-stdin`"
    correct: true
  - text: "`gh auth token | sbx secret set --registry ghcr.io --password-stdin`"
    why: "With no scope flag the credential is host-only: used for template and kit pulls, never inside a sandbox."
  - text: "`gh auth token | sbx secret set --all-sandboxes --registry ghcr.io --password-stdin`"
    why: "It would reach every new sandbox, and existing sandboxes don't pick up all-sandboxes credentials added later."
  - text: "`sbx secret set github`"
    why: "The github service covers GitHub's API domains, not registry logins to ghcr.io."
explain: "A sandbox-scoped registry credential is injected by the proxy into that sandbox's registry logins only, and never written to its filesystem."
```

```quiz
id: no-proxy-scope
question: "`no_proxy` is `registry.internal,10.0.0.0/8`. You set `no_proxy.sandbox` to `*.svc.cluster.local`. Which destinations does sandbox traffic send directly?"
options:
  - text: "Only *.svc.cluster.local"
    correct: true
  - text: "All three"
    why: "A non-empty scoped list replaces the shared one for its scope; it doesn't append."
  - text: "registry.internal and 10.0.0.0/8"
    why: "The scoped list wins for sandbox traffic."
  - text: "None until the sandbox restarts"
    why: "Existing sandboxes need a daemon restart; new ones use it at once, and either way the list is the scoped one."
explain: "Copy the shared entries sandboxes still need into `no_proxy.sandbox`. Daemon traffic keeps using `no_proxy`."
```

## Practice

```checklist
id: sandbox-config
title: Configure your sandboxes
intro: "On a machine where local sandboxes run and you are signed in with `sbx login`. Use throwaway values where a real key isn't needed, and remove everything at the end."
items:
  - id: settings
    text: "Run `sbx settings ls`, find every setting with RESTART yes, and read one with `sbx settings get KEY --json`."
  - id: precedence
    text: "Set `clipboard.imagePaste` with `sbx settings set`, then export `DOCKER_SANDBOXES_CLIPBOARD_IMAGE_PASTE` with the opposite value, restart the daemon from that shell, and explain the SOURCE column. Undo both."
  - id: import
    text: "Export a fake `GROQ_API_KEY`, run `sbx secret import --dry-run`, then `sbx secret ls`, and explain why nothing was stored."
  - id: command-secret
    text: "Store `github` with `--command 'gh auth token'`, start `sbx run shell`, and run `gh auth status` and `printenv | grep -i token` inside. Explain what you see."
  - id: verify
    text: "Try `sbx secret set anthropic --command 'false'`, then again with `--show-error`, then with `--no-verify`, and remove it."
  - id: custom
    text: "Add a custom secret for a host you control with `--placeholder test-{rand}`. In a new sandbox, print the variable, send it to that host with curl, and check what the server received."
  - id: registry
    text: "Store a host-only registry credential and a sandbox-scoped one for the same registry, read `sbx secret ls`, and remove each with the matching `rm` flags."
  - id: ssh
    text: "With a key in your host agent, run `ssh-add -l` inside a sandbox. Set `ssh.agentForwardingEnabled false`, restart the daemon, and run it again."
  - id: envfile
    text: "Write an sbxenv.yaml beside a project with an argument, two variables, a port and an `initialize` command. Run `sbx env plan`, then `sbx env create`, `sbx env exec -- printenv`, and `sbx env plan` again."
  - id: merge
    text: "Add a local file that changes memory and adds a variable, plan both files together, and explain which values won."
  - id: rm
    text: "Run `sbx env rm`, read the destroy plan, approve it, and check with `sbx secret ls` and `sbx ls` that nothing it provisioned is left."
```

```mistakes Common mistakes
- **Passing a key with `--token` or `--value`.** It lands in shell history and the process list; use the prompt, stdin, `--ref` or `--command`.
- **Keeping a secret helper in the workspace.** Command secrets run on your host, from a temporary directory; a helper the agent can edit is code it can run as you.
- **Reading the exit code of `secret set` as failure.** Without a sign-in, the value is saved and only the sync to sandboxes fails; read the message.
- **Exporting a settings variable in the CLI's shell.** The daemon reads its environment at start; restart it from that shell.
- **Replacing a JSON setting with one entry.** `kit.allowedSources`, `kit.trustedSigners` and `model.providers` are replaced whole; read them first.
- **Putting sbxenv.yaml inside the workspace.** The agent could change the host commands your next run approves.
- **Expecting `sbx env run` to apply every change.** Only `env` and MCP servers update in place; the rest needs `sbx env rm` and a new run.
- **Pruning bindings casually.** `--prune-bindings` deletes the whole global binding of each declared service, for every sandbox.
- **Adding `--all-sandboxes` registry credentials after creating sandboxes.** Existing sandboxes never see them; use `--sandbox`.
- **Expecting a scoped `no_proxy` to add to the shared list.** It replaces it.
```
